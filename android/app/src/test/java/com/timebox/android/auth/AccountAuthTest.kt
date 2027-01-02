package com.timebox.android.auth

import com.timebox.android.data.ActivityRepository
import com.timebox.android.data.ActivityStorage
import com.timebox.android.data.Day
import com.timebox.android.data.RepositoryActivityTransport
import com.timebox.android.data.TimeboxRepository
import com.timebox.android.data.remote.ApiFactory
import com.timebox.android.data.SavedDay
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.Dns
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import okio.Buffer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.IOException
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Proxy
import java.net.ServerSocket
import java.net.SocketException
import java.security.MessageDigest
import java.time.Duration
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.util.Base64
import java.util.UUID
import java.util.concurrent.ConcurrentLinkedQueue
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit.SECONDS
import java.util.concurrent.atomic.AtomicInteger

@OptIn(ExperimentalCoroutinesApi::class)
class AccountAuthTest {
    @Test fun `the review server requires a configured Google provider`() {
        assertThrows(IllegalArgumentException::class.java) { AccountAuthHttp(reviewOrigin, null, null) }
    }

    @Test fun `only the exact persisted callback exchanges the code once`() = checkPersistedCallback("")

    @Test fun `a bare trailing hash also exchanges the code once`() = checkPersistedCallback("#")

    private fun checkPersistedCallback(fragment: String) = runTest {
        val fixture = Fixture(this)
        val original = fixture.auth()
        original.restore()
        runCurrent()
        val authorize = authorize(original)
        assertEquals("https://$project.supabase.co/auth/v1/authorize", authorize.toString().substringBefore('?'))
        assertEquals("google", authorize.queryParameter("provider"))
        assertEquals("s256", authorize.queryParameter("code_challenge_method"))
        val redirect = checkNotNull(authorize.queryParameter("redirect_to"))
        val host = com.timebox.android.BuildConfig.CALLBACK_HOST
        val origin = if (host.isEmpty()) "com.timebox.authproof://oauth" else "https://$host"
        assertTrue(redirect.matches(Regex("${Regex.escape(origin)}/callback/[A-Za-z0-9_-]{22}")))

        val restarted = fixture.auth()
        restarted.restore()
        listOf(
            "com.timebox.authproof://another@oauth/callback/${redirect.substringAfterLast('/')}?code=good-code",
            "https://wrong.example/callback/${redirect.substringAfterLast('/')}?code=good-code",
            "http://$host/callback/${redirect.substringAfterLast('/')}?code=good-code",
            "$redirect/other?code=good-code",
            "$redirect?code=good-code&code=duplicate$fragment",
            "$redirect?code=good-code#fragment",
            "$redirect?code=good-code#%20",
            "$redirect?code=good-code%23",
            "${redirect.substringBeforeLast('/')}/another-attempt?code=good-code$fragment",
        ).forEach(restarted::receiveCallback)
        runCurrent()
        assertEquals(AccountAuthState.WaitingForBrowser, restarted.state.value)

        fixture.token("pkce", "auth_code", "good-code", "first") { body ->
            val verifier = body.getValue("code_verifier").jsonPrimitive.content
            assertTrue(verifier.matches(Regex("[A-Za-z0-9_-]{43}")))
            val hash = MessageDigest.getInstance("SHA-256").digest(verifier.toByteArray())
            assertEquals(authorize.queryParameter("code_challenge"), Base64.getUrlEncoder().withoutPadding().encodeToString(hash))
        }
        fixture.admit("first", analytics = true)
        restarted.receiveCallback("$redirect?code=good-code$fragment")
        restarted.receiveCallback("$redirect?code=good-code$fragment")
        runCurrent()
        assertEquals(account, restarted.lease().accountId)
        assertTrue(restarted.lease().analytics)
        assertEquals("refresh-first", fixture.saved().refreshToken)
        assertEquals(account, fixture.saved().accountId)

        fixture.logout("first")
        val lease = restarted.lease()
        restarted.signOut()
        assertFalse(lease.active)
        runCurrent()
        assertEquals(AccountAuthState.SignedOut(), restarted.state.value)
        assertNull(fixture.store.value)
        val afterLogout = fixture.auth()
        afterLogout.receiveCallback("$redirect?code=good-code$fragment")
        runCurrent()
        assertEquals(AccountAuthState.SignedOut(), afterLogout.state.value)
        fixture.assertFinished()
    }

    @Test fun `provider denial with mirrored fragment ends the attempt without an exchange`() = runTest {
        val fixture = Fixture(this)
        val auth = fixture.auth()
        auth.restore()
        runCurrent()
        val redirect = authorize(auth).queryParameter("redirect_to")
        auth.receiveCallback("$redirect?error=access_denied&error_description=Declined#error=access_denied&sb=")
        runCurrent()
        assertEquals(AccountAuthState.SignedOut(AccountAuthFailure.SIGN_IN_FAILED.text), auth.state.value)
        assertNull(fixture.store.value)
        auth.receiveCallback("$redirect?code=late")
        runCurrent()
        fixture.assertFinished()
    }

    @Test fun `browser callback expires after ten minutes even after a restart`() = runTest {
        val fixture = Fixture(this)
        val original = fixture.auth()
        original.restore()
        runCurrent()
        val redirect = authorize(original).queryParameter("redirect_to")
        fixture.now += 10 * 60 * 1000L
        val restarted = fixture.auth()
        restarted.receiveCallback("$redirect?code=expired-code")
        runCurrent()
        assertTrue(restarted.state.value is AccountAuthState.SignedOut)
        assertNull(fixture.store.value)
        fixture.assertFinished()
    }

    @Test fun `launch retries admission once without showing retry or rotating again`() = runTest {
        val fixture = Fixture(this)
        fixture.remember()
        fixture.token("refresh_token", "refresh_token", "refresh-old", "rotated")
        fixture.admit("rotated", 503)
        fixture.admit("rotated")
        val auth = fixture.auth()
        auth.restore()
        runCurrent()
        assertTrue(auth.state.value is AccountAuthState.Checking)
        advanceUntilIdle()
        assertEquals(account, auth.lease().accountId)
        fixture.assertFinished()
    }

    @Test fun `saved Day opens before retry and temporary admission failures do not extend access`() = runTest {
        val fixture = Fixture(this)
        val zone = ZoneId.of("Asia/Singapore")
        val prior = AccountVerification(zone, AccountClock(1_000, 1_000, 1))
        fixture.remember(prior)
        fixture.token("refresh_token", "refresh_token", "refresh-old", "rotated")
        fixture.admit("rotated", 503)
        fixture.admit("rotated", 503)
        val auth = fixture.auth(read = { owner, date, savedZone, instant ->
            assertEquals(account, owner)
            assertEquals(zone, savedZone)
            assertEquals(instant.atZone(zone).toLocalDate(), date)
            SavedDay(Day(date, emptyList(), timezone = zone.id, today = date, serverNowMinute = null,
                elapsedRealtime = { 0L }), false)
        })
        auth.restore()
        runCurrent()
        assertTrue(auth.state.value is AccountAuthState.Checking)
        assertTrue(auth.savedDay.value != null)
        advanceUntilIdle()
        assertTrue(auth.state.value is AccountAuthState.Retry)
        assertEquals(prior, fixture.saved().verification)
        assertEquals("refresh-rotated", fixture.saved().refreshToken)
        // Compose can miss Checking entirely when the next 503 arrives before the next frame.
        val firstFailure = auth.state.value
        fixture.admit("rotated", 503)
        auth.retry()
        runCurrent()
        assertTrue(auth.state.value is AccountAuthState.Retry)
        assertFalse(firstFailure == auth.state.value)
        assertEquals(prior, fixture.saved().verification)
        assertTrue(auth.savedDay.value != null)
        fixture.admit("rotated")
        auth.retry()
        runCurrent()
        assertEquals(account, auth.lease().accountId)
        assertEquals(fixture.now, fixture.saved().verification?.verifiedAt)
        fixture.assertFinished()
    }

    @Test fun `expiry, restart and clock divergence close saved access`() {
        val start = Instant.parse("2026-12-01T15:59:00Z").toEpochMilli()
        val verification = AccountVerification(ZoneId.of("Asia/Singapore"), AccountClock(start, 0, 1))
        val minute = Duration.ofMinutes(1).toMillis()
        val expires = Duration.ofHours(72).toMillis()
        assertEquals(LocalDate.of(2026, 12, 1), verification.eligibility(AccountClock(start, 0, 1))?.date)
        assertEquals(minute, verification.eligibility(AccountClock(start, 0, 1))?.recheckIn)
        assertEquals(LocalDate.of(2026, 12, 2), verification.eligibility(AccountClock(start + minute, minute, 1))?.date)
        assertNull(verification.eligibility(AccountClock(start + expires, expires, 1)))
        assertNull(verification.eligibility(AccountClock(start + minute, minute, 2)))
        assertNull(verification.eligibility(AccountClock(start + 1L, minute, 1)))
    }

    @Test fun `a locked launch verifies automatically after unlock only once`() = runTest {
        val fixture = Fixture(this)
        fixture.remember()
        var unlocked = false
        val auth = fixture.auth(unlocked = { unlocked })
        auth.restore()
        runCurrent()
        auth.onUnlock()
        runCurrent()
        assertTrue((auth.state.value as AccountAuthState.Retry).waitingForUnlock)
        assertNull(auth.savedDay.value)
        fixture.token("refresh_token", "refresh_token", "refresh-old", "first")
        fixture.admit("first")
        unlocked = true
        auth.onUnlock()
        auth.onUnlock()
        runCurrent()
        assertEquals(account, auth.lease().accountId)
        fixture.assertFinished()
    }

    @Test fun `startup resumes interrupted erasure before verification or account access`() = runTest {
        val fixture = Fixture(this)
        val marker = StoredAccountAuth.Erasing(account.toString(), discardPending = true)
        fixture.store.write(marker)
        val first = fixture.auth(discard = { _, _ -> throw IOException("Disk unavailable") })
        first.restore()
        runCurrent()
        assertEquals(AccountAuthState.EraseFailed, first.state.value)
        assertEquals(marker, fixture.store.read())
        val discarded = mutableListOf<UUID>()
        val restarted = fixture.auth(discard = { owner, pending ->
            assertTrue(pending)
            discarded.add(owner)
        })
        restarted.restore()
        runCurrent()
        assertEquals(listOf(account), discarded)
        assertEquals(AccountAuthState.SignedOut(), restarted.state.value)
        assertNull(fixture.store.read())
        fixture.assertFinished()
    }

    @Test fun `launch stops after two failed refresh requests and manual retry still works`() = runTest {
        val fixture = Fixture(this)
        fixture.remember()
        fixture.reply { throw IOException("Connection lost") }
        fixture.reply { Reply(503) }
        val auth = fixture.auth()
        auth.restore()
        advanceUntilIdle()
        assertTrue(auth.state.value is AccountAuthState.Retry)
        fixture.token("refresh_token", "refresh_token", "refresh-old", "rotated")
        fixture.admit("rotated")
        auth.retry()
        advanceUntilIdle()
        assertEquals(account, auth.lease().accountId)
        fixture.assertFinished()
    }

    @Test fun `ambiguous admission keeps the credential and retries without reusing the rejected grant`() = runTest {
        val fixture = Fixture(this)
        fixture.remember()
        fixture.token("refresh_token", "refresh_token", "refresh-old", "rotated")
        fixture.admit("rotated", 401)
        val original = fixture.auth()
        original.restore()
        runCurrent()
        val refusal = original.state.value as AccountAuthState.Retry
        assertFalse(refusal.temporary)
        original.retryWhenAvailable(refusal)
        runCurrent()
        assertTrue(original.state.value === refusal)
        assertEquals("refresh-rotated", fixture.saved().refreshToken)
        assertEquals(account, fixture.saved().accountId)

        fixture.token("refresh_token", "refresh_token", "refresh-rotated", "retried")
        fixture.admit("retried", 503)
        original.retry()
        original.retry()
        runCurrent()
        assertTrue(original.state.value is AccountAuthState.Retry)

        fixture.token("refresh_token", "refresh_token", "refresh-retried", "after-restart")
        fixture.admit("after-restart")
        val restarted = fixture.auth()
        restarted.restore()
        runCurrent()
        assertEquals(account, restarted.lease().accountId)
        assertEquals("refresh-after-restart", fixture.saved().refreshToken)
        fixture.assertFinished()
    }

    @Test fun `uninvited and mismatched accounts or invalid refresh are discarded`() = runTest {
        val fixture = Fixture(this)
        val denied = fixture.auth()
        denied.restore()
        runCurrent()
        val redirect = authorize(denied).queryParameter("redirect_to")
        fixture.token("pkce", "auth_code", "denied-code", "denied")
        fixture.admit("denied", 403)
        denied.receiveCallback("$redirect?code=denied-code")
        runCurrent()
        assertTrue(denied.state.value is AccountAuthState.SignedOut)
        assertNull(fixture.store.value)

        fixture.remember()
        fixture.token("refresh_token", "refresh_token", "refresh-old", "mismatched")
        fixture.admit("mismatched", admittedAccount = UUID.fromString("1a1a1a1a-1a1a-4a1a-8a1a-1a1a1a1a1a1a"))
        val mismatched = fixture.auth()
        mismatched.restore()
        runCurrent()
        assertTrue(mismatched.state.value is AccountAuthState.SignedOut)
        assertNull(fixture.store.value)

        fixture.remember()
        fixture.reply { request ->
            assertEquals("refresh_token", request.url.queryParameter("grant_type"))
            Reply(400, """{"error_code":"refresh_token_not_found"}""")
        }
        val invalid = fixture.auth()
        invalid.restore()
        runCurrent()
        assertTrue(invalid.state.value is AccountAuthState.SignedOut)
        assertNull(fixture.store.value)
        fixture.assertFinished()
    }

    @Test fun `pending deletion cannot open a planner until explicit recovery and readmission`() = runTest {
        val fixture = Fixture(this)
        fixture.remember()
        fixture.token("refresh_token", "refresh_token", "refresh-old", "first")
        fixture.reply { Reply(403, """{"detail":"Account pending deletion"}""") }
        val auth = fixture.auth()
        auth.restore()
        runCurrent()
        assertEquals(AccountAuthState.PendingDeletion, auth.state.value)
        assertNull(auth.state.value.lease)
        fixture.reply { request ->
            assertEquals("/account/recover", request.url.encodedPath)
            assertEquals("POST", request.method)
            assertEquals("Bearer access-first", request.header("Authorization"))
            assertNull(request.header("X-API-Key"))
            Reply(204)
        }
        fixture.admit("first")
        auth.recover()
        auth.recover()
        runCurrent()
        assertEquals(account, auth.lease().accountId)
        fixture.assertFinished()
    }

    @Test fun `stale recovery requires a fresh sign in and keeps protected work`() = runTest {
        val fixture = Fixture(this)
        fixture.remember()
        fixture.token("refresh_token", "refresh_token", "refresh-old", "first")
        fixture.reply { Reply(403, """{"detail":"Account pending deletion"}""") }
        fixture.reply { Reply(428) }
        val auth = fixture.auth()
        auth.restore()
        runCurrent()
        auth.recover()
        runCurrent()
        assertEquals(AccountAuthState.RecoveryNeedsSignIn, auth.state.value)
        assertEquals(account, fixture.saved().accountId)
        assertNull(fixture.saved().verification)
        fixture.assertFinished()
    }

    @Test fun `concurrent planner 401 responses admit a single replacement before retry`() = runTest {
        val firstRequests = CountDownLatch(2)
        val received = ConcurrentLinkedQueue<String>()
        PlannerServer { _, authorization ->
            received.add(authorization)
            if (authorization == "Bearer access-first") {
                firstRequests.countDown()
                check(firstRequests.await(5, SECONDS))
                401
            } else 200
        }.use { planner ->
            val fixture = Fixture(this, planner.origin)
            val auth = fixture.restoreActive()
            fixture.token("refresh_token", "refresh_token", "refresh-first", "rotated")
            fixture.admit("rotated")
            val lease = auth.lease()
            val callers = Executors.newFixedThreadPool(2)
            try {
                val requests = List(2) { callers.submit<Int> { lease.get(planner.origin) } }
                requests.forEach { assertEquals(200, it.get(5, SECONDS).toInt()) }
            } finally {
                callers.shutdownNow()
            }
            assertEquals(listOf("Bearer access-first", "Bearer access-first", "Bearer access-rotated", "Bearer access-rotated"), received.toList())
            assertTrue(auth.lease() === lease)
            assertEquals("refresh-rotated", fixture.saved().refreshToken)
            fixture.assertFinished()
        }
    }

    @Test fun `renewal silently retries a temporary failure at either step`() = runTest {
        PlannerServer { _, authorization -> if (authorization == "Bearer access-first") 401 else 200 }.use { planner ->
            for (failRotation in listOf(true, false)) {
                val fixture = Fixture(this, planner.origin)
                val auth = fixture.restoreActive()
                val lease = auth.lease()
                if (failRotation) fixture.reply { throw java.net.UnknownHostException("offline") }
                fixture.token("refresh_token", "refresh_token", "refresh-first", "rotated")
                if (!failRotation) fixture.admit("rotated", 503)
                fixture.admit("rotated")
                assertEquals(200, lease.get(planner.origin))
                assertTrue(auth.lease() === lease)
                assertEquals(0L, lease.accessRevision)
                fixture.assertFinished()
            }
        }
    }

    @Test fun `reconnect without saved Day respects backoff and ignores stale events`() = runTest {
        val fixture = Fixture(this)
        fixture.remember()
        fixture.reply { Reply(503, retryAfter = "3") }
        val auth = fixture.auth()
        auth.restore()
        advanceUntilIdle()
        val first = auth.state.value as AccountAuthState.Retry
        assertTrue(first.temporary)
        assertNull(first.verification)
        auth.retryWhenAvailable(first)
        runCurrent()
        assertTrue(auth.state.value === first)
        fixture.now += 3000
        fixture.reply { Reply(503) }
        auth.retryWhenAvailable(first)
        runCurrent()
        val second = auth.state.value as AccountAuthState.Retry
        auth.retryWhenAvailable(first)
        runCurrent()
        assertTrue(auth.state.value === second)
        fixture.token("refresh_token", "refresh_token", "refresh-old", "next")
        fixture.admit("next")
        auth.retryWhenAvailable(second)
        runCurrent()
        assertTrue(auth.lease().active)
        fixture.assertFinished()
    }

    @Test fun `retry rotates a rejected bearer again when the first refresh failed`() = runTest {
        PlannerServer { _, authorization -> if (authorization == "Bearer access-first") 401 else 200 }.use { planner ->
            val fixture = Fixture(this, planner.origin)
            val auth = fixture.restoreActive()
            val lease = auth.lease()
            repeat(2) { fixture.reply { Reply(503) } }
            assertThrows(IOException::class.java) { lease.get(planner.origin) }
            assertTrue(auth.state.value is AccountAuthState.Retry)

            fixture.token("refresh_token", "refresh_token", "refresh-first", "next")
            fixture.admit("next")
            auth.retry()
            runCurrent()
            assertTrue(auth.lease() === lease)
            assertEquals(200, lease.get(planner.origin))
            fixture.assertFinished()
        }
    }

    @Test fun `activity interrupted by two 401s does not show a closed session on readmission`() = runTest {
        val snapshot = """{"cursor":1,"server_at":"2027-01-02T02:00:00Z","reporting_timezone":"UTC","current":null,"records":[]}"""
        val requests = AtomicInteger()
        PlannerServer(body = snapshot) { _, _ -> if (requests.incrementAndGet() in 2..3) 401 else 200 }.use { planner ->
            val fixture = Fixture(this, planner.origin)
            val auth = fixture.restoreActive()
            val lease = auth.lease()
            val api = ApiFactory.forAccount(planner.origin.toString(), lease.client)
            val repository = ActivityRepository(RepositoryActivityTransport(TimeboxRepository(api), lease), object : ActivityStorage {
                override fun load(): String? = null
                override fun save(value: String) = Unit
            }, monotonicTime = { 0L }, retainSnapshot = false)
            repository.refresh()
            val before = checkNotNull(repository.state.value.snapshot)
            fixture.token("refresh_token", "refresh_token", "refresh-first", "second")
            fixture.admit("second")
            repository.refresh()
            assertTrue(auth.state.value is AccountAuthState.Retry)
            assertFalse(lease.active)
            assertFalse(repository.state.value.offline)
            assertNull(repository.state.value.error)
            // A foreground poll can also start before the UI observes the pause.
            repository.refresh()
            assertEquals(3, requests.get())

            fixture.token("refresh_token", "refresh_token", "refresh-second", "third")
            fixture.admit("third")
            auth.retry()
            runCurrent()
            assertTrue(auth.lease() === lease && lease.active)
            val resumed = repository.state.value
            assertEquals(before, resumed.snapshot)
            assertFalse(resumed.offline || resumed.refreshing)
            assertNull(resumed.error)
            repository.refresh()
            assertEquals(4, requests.get())
            fixture.assertFinished()
        }
    }

    @Test fun `late cancellation after renewal is distinct from a new network failure`() = runTest {
        val fixture = Fixture(this)
        val lease = fixture.restoreActive().lease()
        var interrupt = true
        val client = lease.client.newBuilder().addInterceptor {
            if (interrupt) {
                lease.pause()
                lease.renew(AccountBearer("replacement", Long.MAX_VALUE))
                interrupt = false
            }
            throw IOException("Connection reset")
        }.build()
        val api = ApiFactory.forAccount(reviewOrigin.toString(), client)
        val transport = RepositoryActivityTransport(TimeboxRepository(api), lease)
        assertTrue(runCatching { transport.read() }.exceptionOrNull() is AccountRequestInterrupted)
        assertTrue(lease.active)
        assertEquals("Connection reset", runCatching { transport.read() }.exceptionOrNull()?.message)
    }

    @Test fun `an operation refusal does not close the account`() = runTest {
        PlannerServer { _, _ -> 403 }.use { planner ->
            val fixture = Fixture(this, planner.origin)
            val auth = fixture.restoreActive()
            assertEquals(403, auth.lease().get(planner.origin))
            assertTrue(auth.lease().active)
            assertEquals(account, fixture.saved().accountId)
            fixture.assertFinished()
        }
    }

    @Test fun `account denial pauses access before requiring new sign in`() = runTest {
        PlannerServer(body = """{"detail":"Access denied"}""") { _, _ -> 403 }.use { planner ->
            val fixture = Fixture(this, planner.origin)
            val auth = fixture.restoreActive()
            val lease = auth.lease()
            fixture.admit("first", 403)
            assertThrows(IOException::class.java) { lease.get(planner.origin) }
            assertFalse(lease.active)
            runCurrent()
            assertTrue(auth.state.value is AccountAuthState.SignedOut)
            assertNull(fixture.store.value)
            fixture.assertFinished()
        }
    }

    @Test fun `expired bearer stays off the wire while admission is unavailable`() = runTest {
        val received = ConcurrentLinkedQueue<String>()
        PlannerServer { _, authorization ->
            received.add(authorization)
            200
        }.use { planner ->
            val fixture = Fixture(this, planner.origin)
            val auth = fixture.restoreActive()
            val oldLease = auth.lease()
            fixture.now += 3600 * 1000L
            fixture.token("refresh_token", "refresh_token", "refresh-first", "rotated")
            repeat(2) { fixture.admit("rotated", 503) }
            assertThrows(IOException::class.java) { oldLease.get(planner.origin) }
            assertTrue(auth.state.value is AccountAuthState.Retry)
            assertTrue(auth.state.value.lease === oldLease)
            assertFalse(oldLease.active)
            assertThrows(IOException::class.java) { oldLease.get(planner.origin) }
            assertTrue(received.isEmpty())

            fixture.admit("rotated")
            auth.retry()
            assertTrue(auth.state.value.lease === oldLease)
            assertThrows(IOException::class.java) { oldLease.get(planner.origin) }
            runCurrent()
            assertTrue(auth.lease() === oldLease)
            assertEquals(200, auth.lease().get(planner.origin))
            assertEquals(listOf("Bearer access-rotated"), received.toList())
            fixture.assertFinished()
        }
    }

    @Test fun `a paused planner is discarded if retry admits a different account`() = runTest {
        val fixture = Fixture(this)
        val auth = fixture.restoreActive()
        val lease = auth.lease()
        fixture.now += 3600 * 1000L
        fixture.token("refresh_token", "refresh_token", "refresh-first", "rotated")
        repeat(2) { fixture.admit("rotated", 503) }
        assertThrows(IOException::class.java) { lease.get(reviewOrigin) }
        assertTrue(auth.state.value.lease === lease)
        fixture.admit("rotated", admittedAccount = UUID.randomUUID())
        auth.retry()
        runCurrent()
        assertTrue(auth.state.value is AccountAuthState.SignedOut)
        assertNull(auth.state.value.lease)
        assertNull(fixture.store.value)
        assertFalse(lease.active)
        fixture.assertFinished()
    }

    @Test fun `sign out cancels a running planner request and rejects the closed client`() = runTest {
        val started = CountDownLatch(1)
        val release = CountDownLatch(1)
        val plannerCalls = AtomicInteger()
        PlannerServer { _, _ ->
            plannerCalls.incrementAndGet()
            started.countDown()
            check(release.await(5, SECONDS))
            200
        }.use { planner ->
            val fixture = Fixture(this, planner.origin)
            val auth = fixture.restoreActive()
            val lease = auth.lease()
            val callers = Executors.newSingleThreadExecutor()
            try {
                val request = callers.submit<IOException> { assertThrows(IOException::class.java) { lease.get(planner.origin) } }
                assertTrue(started.await(5, SECONDS))
                fixture.logout("first")
                auth.signOut()
                assertFalse(lease.active)
                request.get(5, SECONDS)
                assertThrows(IOException::class.java) { lease.get(planner.origin) }
                runCurrent()
                assertNull(fixture.store.value)
                assertEquals(1, plannerCalls.get())
                fixture.assertFinished()
            } finally {
                release.countDown()
                callers.shutdownNow()
            }
        }
    }

    @Test fun `late refresh after sign out cannot restore the credential or send a planner request`() = runTest {
        val fixture = Fixture(this)
        val auth = fixture.restoreActive()
        val oldLease = auth.lease()
        val started = CountDownLatch(1)
        val release = CountDownLatch(1)
        fixture.now += 3600 * 1000L
        fixture.token("refresh_token", "refresh_token", "refresh-first", "late") {
            started.countDown()
            check(release.await(5, SECONDS))
        }
        val callers = Executors.newSingleThreadExecutor()
        try {
            val request = callers.submit<IOException> { assertThrows(IOException::class.java) { oldLease.get(reviewOrigin) } }
            assertTrue(started.await(5, SECONDS))
            fixture.logout("first")
            auth.signOut()
            runCurrent()
            release.countDown()
            request.get(5, SECONDS)
            assertEquals(AccountAuthState.SignedOut(), auth.state.value)
            assertNull(fixture.store.value)
            fixture.assertFinished()
        } finally {
            release.countDown()
            callers.shutdownNow()
        }
    }

    @Test fun `admission tries another address before sending but never replays a lost reply`() {
        for (dropReply in listOf(false, true)) {
            val sent = AtomicInteger()
            PlannerServer(body = """{"account_id":"$account","timezone":"UTC"}""") { _, _ ->
                if (sent.incrementAndGet() == 1 && dropReply) null else 200
            }.use { planner ->
                val origin = planner.origin.newBuilder().host("planner.test").build()
                val client = accountAuthClient().newBuilder().proxy(Proxy.NO_PROXY).dns(object : Dns {
                    override fun lookup(hostname: String): List<InetAddress> {
                        check(hostname == "planner.test")
                        val local = InetAddress.getByName("127.0.0.1")
                        return listOf(if (dropReply) local else InetAddress.getByName("::1"), local)
                    }
                }).build()
                val http = AccountAuthHttp(origin, project, publishableKey, client)
                val grant = AccountGrant(AccountBearer("synthetic", Long.MAX_VALUE), "unused")
                fun admit() = http.admit(AccountAuthCalls(), grant, "UTC")
                if (dropReply) assertThrows(TemporaryAuthFailure::class.java) { admit() }
                else assertEquals(account, admit().accountId)
                assertEquals(1, sent.get())
            }
        }
    }

    @Test fun `planner bearer stays on its origin and redirects are returned unfollowed`() = runTest {
        val paths = ConcurrentLinkedQueue<String>()
        PlannerServer("/redirect-target") { path, authorization ->
            paths.add(path)
            assertEquals("Bearer access-first", authorization)
            307
        }.use { planner ->
            val fixture = Fixture(this, planner.origin)
            val lease = fixture.restoreActive().lease()
            val otherOrigin = planner.origin.newBuilder().host("localhost").build()
            assertThrows(IOException::class.java) { lease.get(otherOrigin) }
            val urls = listOf(planner.origin, planner.origin.newBuilder().addPathSegment("test").build())
            urls.forEach { assertEquals(307, lease.get(it)) }
            assertEquals(listOf("/", "/test"), paths.toList())
            fixture.assertFinished()
        }
    }

    private fun AccountAuth.lease() = (state.value as AccountAuthState.Active).lease

    private fun AccountLease.get(url: HttpUrl): Int = client.newCall(Request.Builder().url(url).build()).execute().use { it.code }

    private fun TestScope.authorize(auth: AccountAuth): HttpUrl {
        var url: String? = null
        auth.beginSignIn { url = it }
        runCurrent()
        return checkNotNull(url).toHttpUrl()
    }

    private class Fixture(private val scope: TestScope, private val planner: HttpUrl = reviewOrigin) {
        val store = MemoryStore()
        var now = 50_000L
        private val replies = ConcurrentLinkedQueue<(Request) -> Reply>()
        private val dispatcher = StandardTestDispatcher(scope.testScheduler)
        private val server = accountHttpClient().addInterceptor { chain ->
            val request = chain.request()
            val response = checkNotNull(replies.poll()) { "Unexpected auth request ${request.url.encodedPath}" }(request)
            Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(response.code).message("Test response")
                .apply { response.retryAfter?.let { header("Retry-After", it) } }
                .body(response.body.toResponseBody()).build()
        }.build()

        fun auth(
            read: ((UUID, LocalDate, ZoneId, Instant) -> SavedDay?)? = null,
            discard: (UUID, Boolean) -> Unit = { _, _ -> },
            unlocked: () -> Boolean = { true },
        ) = AccountAuth(scope, store, AccountAuthHttp(planner, project, publishableKey, server), dispatcher, dispatcher,
            { now }, { "Asia/Singapore" }, discard, { AccountClock(now, now, 1) }, unlocked, read)

        fun restoreActive(): AccountAuth {
            remember()
            token("refresh_token", "refresh_token", "refresh-old", "first")
            admit("first")
            return auth().also { auth ->
                auth.restore()
                scope.runCurrent()
            }
        }

        fun remember(verification: AccountVerification? = null) =
            store.write(StoredAccountAuth.Credential("refresh-old", account.toString(), verification))

        fun saved() = store.value as StoredAccountAuth.Credential

        fun reply(action: (Request) -> Reply) {
            replies.add(action)
        }

        fun token(grant: String, field: String, value: String, label: String, check: (JsonObject) -> Unit = {}) {
            reply { request ->
                assertEquals("https://$project.supabase.co/auth/v1/token?grant_type=$grant", request.url.toString())
                assertEquals(publishableKey, request.header("apikey"))
                assertNull(request.header("Authorization"))
                val json = Json.parseToJsonElement(request.bodyText()).jsonObject
                assertEquals(value, json.getValue(field).jsonPrimitive.content)
                check(json)
                Reply(200, """{"access_token":"access-$label","refresh_token":"refresh-$label","expires_in":3600,"token_type":"bearer"}""")
            }
        }

        fun admit(label: String, status: Int = 200, admittedAccount: UUID = account, analytics: Boolean = false) {
            reply { request ->
                assertEquals(planner.newBuilder().addPathSegments("auth/session").build(), request.url)
                assertEquals("POST", request.method)
                assertEquals("Bearer access-$label", request.header("Authorization"))
                assertNull(request.header("apikey"))
                assertEquals("Asia/Singapore", Json.parseToJsonElement(request.bodyText()).jsonObject.getValue("timezone").jsonPrimitive.content)
                when (status) {
                    200 -> Reply(status, """{"account_id":"$admittedAccount","analytics":$analytics,"timezone":"Asia/Singapore"}""")
                    403 -> Reply(status, """{"detail":"Access denied"}""")
                    else -> Reply(status)
                }
            }
        }

        fun logout(label: String) {
            reply { request ->
                assertEquals("https://$project.supabase.co/auth/v1/logout?scope=local", request.url.toString())
                assertEquals("POST", request.method)
                assertEquals("Bearer access-$label", request.header("Authorization"))
                Reply(204)
            }
        }

        fun assertFinished() = assertTrue(replies.isEmpty())

        private fun Request.bodyText(): String = Buffer().also { checkNotNull(body).writeTo(it) }.readUtf8()
    }

    private class MemoryStore : AccountAuthStore {
        @Volatile var value: StoredAccountAuth? = null
        override fun read() = value
        override fun write(value: StoredAccountAuth) {
            this.value = value
        }
        override fun clear() {
            value = null
        }
    }

    private class Reply(val code: Int, val body: String = "{}", val retryAfter: String? = null)

    private class PlannerServer(redirect: String? = null, body: String = "", respond: (String, String) -> Int?) : AutoCloseable {
        private val executor = Executors.newCachedThreadPool()
        private val server = ServerSocket().apply { bind(InetSocketAddress("127.0.0.1", 0)) }
        val origin = "http://127.0.0.1:${server.localPort}/".toHttpUrl()

        init {
            executor.execute {
                while (!server.isClosed) {
                    val socket = try {
                        server.accept()
                    } catch (_: SocketException) {
                        break
                    }
                    executor.execute {
                        socket.use { connection ->
                            connection.soTimeout = 5000
                            val reader = connection.getInputStream().bufferedReader()
                            val path = reader.readLine().split(' ')[1]
                            val headers = generateSequence(reader::readLine).takeWhile(String::isNotEmpty).toList()
                            val size = headers.firstOrNull { it.startsWith("Content-Length:", ignoreCase = true) }
                                ?.substringAfter(':')?.trim()?.toInt() ?: 0
                            repeat(size) { check(reader.read() >= 0) }
                            val authorization = headers.firstOrNull { it.startsWith("Authorization:", ignoreCase = true) }
                                ?.substringAfter(':')?.trim().orEmpty()
                            val status = respond(path, authorization) ?: return@use
                            val location = redirect?.let { "Location: $it\r\n" }.orEmpty()
                            val reply = "HTTP/1.1 $status Test response\r\nContent-Length: ${body.toByteArray().size}\r\nConnection: close\r\n$location\r\n$body"
                            connection.getOutputStream().apply { write(reply.toByteArray()); flush() }
                        }
                    }
                }
            }
        }

        override fun close() {
            server.close()
            executor.shutdownNow()
        }
    }

    private companion object {
        const val project = "abcdefghijklmnopqrst"
        const val publishableKey = "sb_publishable_fake"
        val reviewOrigin = "http://10.0.2.2:18053/".toHttpUrl()
        val account = UUID.fromString("66374fce-0764-4084-94e4-4342581caf2b")
    }
}
