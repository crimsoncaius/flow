package com.timebox.android.auth

import android.content.Context
import com.timebox.android.BuildConfig
import com.timebox.android.data.SavedDay
import com.timebox.android.data.plannerAccountStorage
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import java.io.IOException
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.util.UUID

internal sealed interface AccountAuthState {
    val lease: AccountLease? get() = null

    data class Checking(override val lease: AccountLease? = null, val verification: AccountVerification? = null) : AccountAuthState
    data class SignedOut(val message: String? = null) : AccountAuthState
    data object WaitingForBrowser : AccountAuthState
    data object PendingDeletion : AccountAuthState
    data object RecoveryNeedsSignIn : AccountAuthState
    // Each failure must restart the retry timer even if Compose skips the intervening Checking state.
    class Retry(
        val message: String,
        override val lease: AccountLease?,
        val retryAfter: Long? = null,
        val verification: AccountVerification? = null,
        val waitingForUnlock: Boolean = false,
        val temporary: Boolean = false,
    ) : AccountAuthState
    data object EraseFailed : AccountAuthState
    data class Active(override val lease: AccountLease) : AccountAuthState
}

internal data class SavedDayFrame(val verification: AccountVerification, val saved: SavedDay)

internal class AccountAuth(
    private val scope: CoroutineScope,
    private val store: AccountAuthStore,
    private val http: AccountAuthHttp,
    private val io: CoroutineDispatcher,
    private val main: CoroutineDispatcher,
    private val now: () -> Long,
    private val timezone: () -> String,
    private val onAccountDiscarded: (UUID, Boolean) -> Unit = { _, _ -> },
    private val clock: () -> AccountClock = { AccountClock(now(), 0, -1) },
    private val unlocked: () -> Boolean = { true },
    private val readSavedDay: ((UUID, LocalDate, ZoneId, Instant) -> SavedDay?)? = null,
) {
    constructor(context: Context, scope: CoroutineScope, onAccountDiscarded: (UUID, Boolean) -> Unit) : this(
        scope,
        KeystoreAccountAuthStore(context.applicationContext, BuildConfig.SUPABASE_PROJECT, BuildConfig.DEFAULT_BASE_URL),
        AccountProvider.configuredHttp(),
        Dispatchers.IO,
        Dispatchers.Main.immediate,
        System::currentTimeMillis,
        { ZoneId.systemDefault().id },
        onAccountDiscarded,
        context::accountClock,
        context::accountUnlocked,
        if (BuildConfig.SAVED_DAY_PREVIEW) { account, date, zone, instant ->
            context.plannerAccountStorage(account, existingOnly = true).use { it.readSavedDay(date, zone, instant) }
        } else null,
    )

    private class Run {
        val calls = AccountAuthCalls()
        var attempt: StoredAccountAuth.BrowserAttempt? = null
        var credential: StoredAccountAuth.Credential? = null
        var grant: AccountGrant? = null
        var admissionPending = false
        var lease: AccountLease? = null
        var openingPlanner = false
        var previewReading = false
        var erasing: StoredAccountAuth.Erasing? = null
        var discardMessage: String? = null

        fun close() {
            lease?.close()
            calls.close()
            lease = null
            grant = null
            credential = null
            attempt = null
        }
    }

    private val lock = Any()
    private val savedReaderLock = Any()
    private val mutableState = MutableStateFlow<AccountAuthState>(AccountAuthState.Checking())
    val state: StateFlow<AccountAuthState> = mutableState.asStateFlow()
    private val mutableSavedDay = MutableStateFlow<SavedDayFrame?>(null)
    val savedDay = mutableSavedDay.asStateFlow()
    private val loaded = CompletableDeferred<Unit>()
    private var restoreStarted = false
    private var current = Run()

    fun restore() {
        val run = synchronized(lock) {
            if (restoreStarted) return
            restoreStarted = true
            current
        }
        scope.launch(io) {
            val found = try {
                synchronized(lock) { load(run) }
            } catch (_: IOException) {
                synchronized(lock) {
                    if (current === run) mutableState.value = AccountAuthState.Retry(AccountAuthFailure.UNAVAILABLE.text, null)
                }
                false
            } finally {
                loaded.complete(Unit)
            }
            if (!found) return@launch
            refreshSavedDay()
            perform(run) { verifyWithRetry(run) }
        }
    }

    private suspend fun verifyWithRetry(run: Run) {
        try {
            verify(run)
        } catch (failure: TemporaryAuthFailure) {
            if ((failure.retryAfterMillis ?: 0L) > 500L) throw failure
            delay(500L)
            // verify rechecks ownership and reuses a grant still awaiting admission.
            verify(run)
        }
    }

    fun retry() = retry(null)

    fun retryWhenAvailable(expected: AccountAuthState.Retry) = retry(expected)

    private fun retry(expected: AccountAuthState.Retry?) {
        val run = synchronized(lock) {
            val retry = state.value as? AccountAuthState.Retry ?: return
            if (expected != null && (expected !== retry || !retry.temporary || !unlocked())) return
            if (retry.retryAfter?.let { clock().elapsed < it } == true) return
            mutableState.value = AccountAuthState.Checking(current.lease, retry.verification)
            current
        }
        scope.launch(io) {
            perform(run) {
                val available = synchronized(lock) { run.credential != null || load(run) }
                if (available) {
                    refreshSavedDay()
                    verify(run)
                }
            }
        }
    }

    fun onUnlock() {
        if ((state.value as? AccountAuthState.Retry)?.waitingForUnlock == true && unlocked()) retry()
    }

    fun refreshSavedDay() {
        val read = readSavedDay ?: return
        val (run, credential) = synchronized(lock) {
            if (state.value !is AccountAuthState.Checking && state.value !is AccountAuthState.Retry) return
            if (current.lease != null || current.openingPlanner || current.previewReading) return
            current to (current.credential ?: return)
        }
        val account = credential.accountId ?: return
        val verification = credential.verification ?: return
        val reading = clock()
        val eligibility = verification.eligibility(reading)
        if (eligibility == null || !unlocked()) return
        if (mutableSavedDay.value?.let { it.verification == verification && it.saved.day.date == eligibility.date } == true) return
        synchronized(lock) {
            if (current !== run || run.previewReading || run.openingPlanner || run.lease != null) return
            run.previewReading = true
        }
        scope.launch(io) {
            try {
                val day = synchronized(savedReaderLock) {
                    if (synchronized(lock) { current !== run || run.openingPlanner || run.lease != null ||
                            run.credential?.verification != verification }) return@launch
                    runCatching { read(account, eligibility.date, ZoneId.of(verification.timezone), Instant.ofEpochMilli(reading.wall)) }.getOrNull()
                } ?: return@launch
                synchronized(lock) {
                    if (current === run && !run.openingPlanner && run.lease == null &&
                        run.credential?.verification == verification && unlocked() &&
                        verification.eligibility(clock())?.date == eligibility.date
                    ) mutableSavedDay.value = SavedDayFrame(verification, day)
                }
            } finally {
                synchronized(lock) { run.previewReading = false }
            }
        }
    }

    fun previewEligibility(verification: AccountVerification): AccountVerification.Eligibility? =
        verification.takeIf { unlocked() }?.eligibility(clock())

    fun retryAfter(state: AccountAuthState.Retry): Long =
        (state.retryAfter?.minus(clock().elapsed) ?: 0L).coerceAtLeast(0L)

    fun signInWith(exchange: (AccountAuthHttp, AccountAuthCalls, () -> Long) -> AccountGrant) {
        val run = synchronized(lock) {
            if (state.value !is AccountAuthState.SignedOut) return
            mutableState.value = AccountAuthState.Checking()
            current
        }
        scope.launch(io) { perform(run) { admit(run, exchange(http, run.calls, now)) } }
    }

    fun beginSignIn(onUrl: (String) -> Unit) {
        val run = synchronized(lock) {
            if (state.value !is AccountAuthState.SignedOut && state.value != AccountAuthState.WaitingForBrowser) return
            mutableState.value = AccountAuthState.Checking()
            current
        }
        scope.launch(io) {
            val attempt = try {
                synchronized(lock) {
                    if (run !== current) return@launch
                    val pending = AccountSignIn.start(now())
                    store.write(pending)
                    run.attempt = pending
                    mutableState.value = AccountAuthState.WaitingForBrowser
                    pending
                }
            } catch (_: IOException) {
                discard(run, AccountAuthFailure.SIGN_IN_FAILED.text)
                return@launch
            }
            val url = http.authorize(attempt)
            withContext(main) {
                if (synchronized(lock) { run === current && run.attempt === attempt }) onUrl(url)
            }
        }
    }

    fun receiveCallback(rawUrl: String?) {
        if (rawUrl == null) return
        restore()
        val run = synchronized(lock) { current }
        scope.launch(io) {
            loaded.await()
            perform(run) {
                val (code, verifier) = synchronized(lock) {
                    if (run !== current || state.value != AccountAuthState.WaitingForBrowser) return@perform
                    val attempt = run.attempt ?: return@perform
                    when (val callback = AccountSignIn.receive(attempt, rawUrl, now())) {
                        AccountCallback.Ignored -> return@perform
                        AccountCallback.Expired -> {
                            discard(run, expiredMessage)
                            return@perform
                        }
                        AccountCallback.ProviderError -> throw AccountAuthException(AccountAuthFailure.SIGN_IN_FAILED)
                        is AccountCallback.Code -> {
                            run.attempt = null
                            mutableState.value = AccountAuthState.Checking()
                            store.clear()
                            callback.value to attempt.verifier
                        }
                    }
                }
                admit(run, http.exchange(run.calls, code, verifier, now))
            }
        }
    }

    fun browserUnavailable() {
        val run = synchronized(lock) {
            if (state.value != AccountAuthState.WaitingForBrowser) return
            mutableState.value = AccountAuthState.Checking()
            current
        }
        scope.launch(io) { discard(run, "No browser is available for Google sign-in.") }
    }

    fun recover() {
        val (run, grant) = synchronized(lock) {
            if (state.value != AccountAuthState.PendingDeletion) return
            mutableState.value = AccountAuthState.Checking()
            current to checkNotNull(current.grant)
        }
        scope.launch(io) {
            perform(run) {
                http.recover(run.calls, grant)
                admit(run, grant)
            }
        }
    }

    fun signOut() {
        synchronized(lock) { discard(current, null, logout = true) }
    }

    fun retryErase() {
        synchronized(lock) {
            if (state.value != AccountAuthState.EraseFailed) return
            finishErase(current)
        }
    }

    fun consumeSavedDay(frame: SavedDayFrame) {
        mutableSavedDay.compareAndSet(frame, null)
    }

    private fun load(run: Run): Boolean {
        if (run !== current) return false
        if (!unlocked()) {
            mutableState.value = AccountAuthState.Retry("Unlock this device to check sign-in.", null, waitingForUnlock = true)
            return false
        }
        when (val saved = store.read()) {
            null -> mutableState.value = AccountAuthState.SignedOut()
            is StoredAccountAuth.BrowserAttempt -> {
                if (AccountSignIn.expired(saved, now())) {
                    discard(run, expiredMessage)
                } else {
                    run.attempt = saved
                    mutableState.value = AccountAuthState.WaitingForBrowser
                }
            }
            is StoredAccountAuth.Credential -> {
                run.credential = saved
                return true
            }
            is StoredAccountAuth.Erasing -> {
                run.erasing = saved
                finishErase(run, markerPersisted = true)
            }
        }
        return false
    }

    private fun verify(run: Run, recheckAccess: Boolean = false) {
        val (remembered, reusable) = synchronized(lock) {
            ensureCurrent(run)
            val credential = checkNotNull(run.credential)
            // Only a pending admission or an explicit access check can reuse a grant.
            // A failed rotation must never put the previously rejected bearer back on the wire.
            credential to run.grant?.takeIf { (run.admissionPending || recheckAccess) && now() < it.bearer.expiresAt }
        }
        val grant = reusable ?: http.refresh(run.calls, remembered.refreshToken, now)
        admit(run, grant)
    }

    private fun admit(run: Run, grant: AccountGrant) {
        synchronized(lock) {
            ensureCurrent(run)
            val previous = run.credential
            val credential = StoredAccountAuth.Credential(grant.refreshToken, previous?.accountId?.toString(), previous?.verification)
            run.grant = grant
            run.admissionPending = true
            run.credential = credential
            store.write(credential)
        }
        val (account, zone, analytics) = http.admit(run.calls, grant, timezone())
        synchronized(lock) {
            ensureCurrent(run)
            val expected = run.credential?.accountId
            if (expected != null && expected != account) throw AccountAuthException(AccountAuthFailure.ACCOUNT_CHANGED)
            val verification = AccountVerification(zone, clock())
            val credential = StoredAccountAuth.Credential(grant.refreshToken, account.toString(), verification)
            store.write(credential)
            run.credential = credential
            run.openingPlanner = true
            if (mutableSavedDay.value?.let { it.verification.timezone != zone.id ||
                    previewEligibility(it.verification)?.date != it.saved.day.date } == true) mutableSavedDay.value = null
        }
        awaitSavedDayReader()
        synchronized(lock) {
            ensureCurrent(run)
            run.admissionPending = false
            val lease = run.lease
            if (lease != null) {
                lease.analytics = analytics
                lease.renew(grant.bearer)
                mutableState.value = AccountAuthState.Active(lease)
            } else {
                val admitted = AccountLease(
                    account, http.planner, grant.bearer, now, ::refreshLease,
                    denied = { recheckLease(it, verifyDenial = true) },
                    rejected = { recheckLease(it, verifyDenial = false) },
                )
                admitted.analytics = analytics
                run.lease = admitted
                mutableState.value = AccountAuthState.Active(admitted)
            }
            run.openingPlanner = false
        }
    }

    private fun awaitSavedDayReader() = synchronized(savedReaderLock) { Unit }

    private fun recheckLease(lease: AccountLease, verifyDenial: Boolean) {
        val run = synchronized(lock) {
            if (current.lease !== lease || !lease.active) return
            lease.pause()
            invalidatePreview(current)
            if (verifyDenial) {
                mutableState.value = AccountAuthState.Checking(lease)
            } else {
                current.grant = null
                mutableState.value = AccountAuthState.Retry(AccountAuthFailure.UNVERIFIED.text, lease)
            }
            current
        }
        if (verifyDenial) scope.launch(io) { perform(run) { verify(run, recheckAccess = true) } }
    }

    private fun refreshLease(lease: AccountLease) {
        val run = synchronized(lock) {
            if (current.lease !== lease || !lease.active) throw closedAccountLease()
            current
        }
        // The synchronous OkHttp interceptor holds the renewal lock across both
        // attempts so concurrent requests never rotate the same token twice.
        val failure = perform(run) { runBlocking { verifyWithRetry(run) } }
        if (failure != null) throw AccountAuthException(failure)
    }

    private inline fun perform(run: Run, work: () -> Unit): AccountAuthFailure? = try {
        work()
        null
    } catch (error: IOException) {
        val failure = (error as? AccountAuthException)?.failure ?: AccountAuthFailure.UNAVAILABLE
        synchronized(lock) {
            if (run === current) {
                if (failure == AccountAuthFailure.PENDING_DELETION) {
                    run.lease?.close()
                    run.lease = null
                    invalidatePreview(run)
                    mutableState.value = AccountAuthState.PendingDeletion
                } else if (failure == AccountAuthFailure.RECENT_SIGN_IN && run.grant != null) {
                    invalidatePreview(run)
                    mutableState.value = AccountAuthState.RecoveryNeedsSignIn
                } else if (failure.discard || run.credential == null) {
                    if (run.credential == null && state.value is AccountAuthState.Checking && run.erasing == null &&
                        failure == AccountAuthFailure.UNAVAILABLE) {
                        mutableState.value = AccountAuthState.Retry(failure.text, null)
                    } else discard(run, failure.text)
                } else {
                    run.lease?.pause()
                    if (failure == AccountAuthFailure.UNVERIFIED) {
                        run.grant = null
                        invalidatePreview(run)
                    }
                    val retry = (error as? TemporaryAuthFailure)?.retryAfterMillis?.let { clock().elapsed + it }
                    mutableState.value = AccountAuthState.Retry(failure.text, run.lease, retry,
                        run.credential?.verification?.takeIf { readSavedDay != null },
                        temporary = error is TemporaryAuthFailure)
                }
            }
        }
        failure
    }

    private fun invalidatePreview(run: Run) {
        mutableSavedDay.value = null
        val credential = run.credential ?: return
        if (credential.verification == null) return
        val unverified = credential.copy(verification = null)
        run.credential = unverified
        if (runCatching { store.write(unverified) }.isFailure) {
            runCatching { store.blockPreview() }
        }
    }

    private fun discard(run: Run, message: String?, logout: Boolean = false) = synchronized(lock) {
        if (run !== current) return@synchronized
        val token = run.grant?.bearer?.token?.takeIf { logout }
        val erasing = run.erasing ?: StoredAccountAuth.Erasing(run.credential?.accountId?.toString(), discardPending = logout)
        run.close()
        mutableSavedDay.value = null
        val replacement = Run().also {
            it.erasing = erasing
            it.discardMessage = message
        }
        current = replacement
        restoreStarted = true
        finishErase(replacement, token)
    }

    private fun finishErase(run: Run, token: String? = null, markerPersisted: Boolean = false) {
        mutableState.value = AccountAuthState.Checking()
        val marker = checkNotNull(run.erasing)
        if (!markerPersisted && runCatching { store.write(marker) }.isFailure) {
            mutableState.value = AccountAuthState.EraseFailed
            return
        }
        scope.launch(io) {
            val erased = runCatching {
                synchronized(savedReaderLock) {
                    marker.account?.let { onAccountDiscarded(UUID.fromString(it), marker.discardPending) }
                }
                store.clear()
            }.isSuccess
            synchronized(lock) {
                if (run !== current) return@launch
                if (erased) {
                    current = Run()
                    mutableState.value = AccountAuthState.SignedOut(run.discardMessage)
                } else {
                    mutableState.value = AccountAuthState.EraseFailed
                }
            }
            loaded.complete(Unit)
            if (erased && token != null) runCatching { http.signOut(token) }
        }
    }

    private fun ensureCurrent(run: Run) {
        if (run !== current) throw closedAccountLease()
    }

    private companion object {
        const val expiredMessage = "Google sign-in expired. Try again."
    }
}
