package com.timebox.android.auth

import android.app.KeyguardManager
import android.content.Context
import android.os.SystemClock
import android.os.UserManager
import android.provider.Settings
import kotlinx.serialization.Serializable
import java.time.Duration
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

internal data class AccountClock(val wall: Long, val elapsed: Long, val boot: Int)

internal fun Context.accountClock(): AccountClock = AccountClock(
    System.currentTimeMillis(), SystemClock.elapsedRealtime(),
    Settings.Global.getInt(contentResolver, Settings.Global.BOOT_COUNT, -1),
)

internal fun Context.accountUnlocked(): Boolean =
    getSystemService(UserManager::class.java).isUserUnlocked &&
        !getSystemService(KeyguardManager::class.java).isDeviceLocked

@Serializable
internal data class AccountVerification(
    val timezone: String,
    val verifiedAt: Long,
    val elapsed: Long,
    val boot: Int,
) {
    constructor(timezone: ZoneId, clock: AccountClock) : this(timezone.id, clock.wall, clock.elapsed, clock.boot)

    fun eligibility(clock: AccountClock): Eligibility? {
        if (boot < 0 || clock.boot != boot || clock.elapsed < elapsed || clock.wall < verifiedAt) return null
        val age = clock.elapsed - elapsed
        val wallAge = clock.wall - verifiedAt
        val remaining = window - maxOf(age, wallAge)
        if (remaining <= 0 || kotlin.math.abs(wallAge - age) > clockTolerance) return null
        val zone = runCatching { ZoneId.of(timezone) }.getOrNull() ?: return null
        val instant = Instant.ofEpochMilli(clock.wall)
        val zoned = instant.atZone(zone)
        val nextDate = zoned.toLocalDate().plusDays(1).atStartOfDay(zone).toInstant()
        return Eligibility(zoned.toLocalDate(), minOf(remaining, Duration.between(instant, nextDate).toMillis()))
    }

    data class Eligibility(val date: LocalDate, val recheckIn: Long)

    companion object {
        private val window = Duration.ofHours(72).toMillis()
        private const val clockTolerance = 5_000L
    }
}
