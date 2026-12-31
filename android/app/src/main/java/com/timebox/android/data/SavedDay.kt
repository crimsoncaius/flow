package com.timebox.android.data

import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

internal data class SavedDay(
    val day: Day,
    val actualAwaitingSync: Boolean,
)

internal fun BattlePlanDiskState.savedDay(
    date: LocalDate, zone: ZoneId, now: Instant, pendingTracking: Boolean,
    elapsedRealtime: () -> Long = android.os.SystemClock::elapsedRealtime,
): SavedDay? {
    if (tasks?.timezone != zone.id || revision == null || capturedAt == null) return null
    val confirmed = days.singleOrNull { it.date == date.toString() } ?: return null
    val projected = project(now).days[date.toString()] ?: return null
    if (ZoneId.of(confirmed.meta.timezone) != zone || ZoneId.of(projected.meta.timezone) != zone) return null
    val day = projected.copy(actualBlocks = confirmed.actualBlocks).toModel(elapsedRealtime)
    val unresolvedActual = confirmed.timeBlocks.any { it.lane == Lane.Actual.wire } && confirmed.actualBlocks.isEmpty()
    val running = confirmed.actualBlocks.any { it.actualBlock.endAt == null }
    val minute = now.atZone(zone).toLocalTime().toSecondOfDay() / 60
    return SavedDay(day.copy(today = date, serverNowMinute = minute), pendingTracking || unresolvedActual || running)
}
