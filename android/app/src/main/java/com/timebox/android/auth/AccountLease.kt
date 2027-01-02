package com.timebox.android.auth

import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Call
import okhttp3.HttpUrl
import okhttp3.Interceptor
import okhttp3.OkHttpClient
import okhttp3.Response
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.io.IOException
import java.util.UUID
import java.util.concurrent.atomic.AtomicReference
import java.util.concurrent.locks.ReentrantLock
import kotlin.concurrent.withLock

internal class AccountRequestInterrupted : IOException("Account verification interrupted the request.")

internal class AccountLease(
    val accountId: UUID,
    private val origin: HttpUrl,
    initialBearer: AccountBearer,
    private val now: () -> Long,
    private val refresh: (AccountLease) -> Unit,
    private val denied: (AccountLease) -> Unit,
    private val rejected: (AccountLease) -> Unit = denied,
) {
    @Volatile var installation: String? = null
    @Volatile var revokeBody: String? = null
    @Volatile var analytics = false
    private val bearer = AtomicReference<AccountBearer?>(initialBearer)
    private val refreshLock = ReentrantLock()
    @Volatile private var paused = false
    @Volatile var accessRevision = 0L
        private set
    val active: Boolean get() = !paused && bearer.get() != null

    val client: OkHttpClient = accountHttpClient()
        .addInterceptor(::authenticate)
        .withAddressFallback()
        .addNetworkInterceptor { chain ->
            verifyOrigin(chain.request().url)
            ensureActive(chain.call())
            chain.proceed(chain.request())
        }
        .build()

    fun close() {
        val previous = bearer.getAndSet(null) ?: return
        revokeBody?.let { body ->
            val request = okhttp3.Request.Builder().url(origin.newBuilder().addPathSegments("assistant/delivery").build())
                .header("Authorization", "Bearer ${previous.token}").header("X-Timebox-Platform", "android")
                .header("X-Timebox-Protocol", "activity-online-v1")
                .post(body.toRequestBody("application/json".toMediaType())).build()
            accountHttpClient().build().newCall(request).enqueue(object : okhttp3.Callback {
                override fun onFailure(call: Call, e: IOException) {}
                override fun onResponse(call: Call, response: Response) { response.close() }
            })
        }
        client.dispatcher.cancelAll()
        client.connectionPool.evictAll()
    }

    fun pause() {
        paused = true
        client.dispatcher.cancelAll()
    }

    fun renew(value: AccountBearer) {
        bearer.updateAndGet { current -> current?.let { value } }
        if (paused) accessRevision++
        paused = false
    }

    private fun authenticate(chain: Interceptor.Chain): Response {
        val request = chain.request().newBuilder().removeHeader("X-API-Key")
            .header("X-Timebox-Platform", "android")
            .apply { installation?.let { header("X-Timebox-Installation", it) } }.build()
        val call = chain.call()
        verifyOrigin(request.url)
        val initial = getBearer(call)
        val response = chain.proceed(request.newBuilder().header("Authorization", "Bearer ${initial.token}").build())
        if (response.code != 401 || request.body?.isOneShot() == true || request.body?.isDuplex() == true) {
            return validate(call, response, initial)
        }

        response.close()
        val replacement = getBearer(call, initial)
        val retried = chain.proceed(request.newBuilder().header("Authorization", "Bearer ${replacement.token}").build())
        return validate(call, retried, replacement)
    }

    private fun getBearer(call: Call, rejected: AccountBearer? = null): AccountBearer = refreshLock.withLock {
        ensureActive(call)
        val current = bearer.get() ?: throw closedAccountLease()
        if (current === rejected || now() >= current.expiresAt) refresh(this)
        ensureActive(call)
        bearer.get() ?: throw closedAccountLease()
    }

    private fun ensureActive(call: Call) {
        if (bearer.get() == null) throw closedAccountLease()
        if (paused || call.isCanceled()) throw AccountRequestInterrupted()
    }

    private fun verifyOrigin(url: HttpUrl) {
        if (url.scheme != origin.scheme || url.host != origin.host || url.port != origin.port ||
            url.username.isNotEmpty() || url.password.isNotEmpty()
        ) throw IOException("The planner request is outside the Flowbox server origin.")
    }

    private fun validate(call: Call, response: Response, sent: AccountBearer): Response {
        if (sent === bearer.get() && !call.isCanceled()) {
            if (response.code == 401) rejected(this)
            if (response.code == 403) {
                val detail = runCatching {
                    Json.parseToJsonElement(response.peekBody(4096).string()).jsonObject["detail"]?.jsonPrimitive?.content
                }.getOrNull()
                if (detail == "Access denied" || detail == "Account pending deletion") denied(this)
            }
        }
        if (active && !call.isCanceled()) return response
        response.close()
        if (bearer.get() == null) throw closedAccountLease()
        throw AccountRequestInterrupted()
    }
}
