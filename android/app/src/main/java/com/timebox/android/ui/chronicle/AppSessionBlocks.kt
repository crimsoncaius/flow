package com.timebox.android.ui.chronicle

import java.time.ZoneId

private const val ShortSessionMillis = 120_000L

internal enum class UsagePeriod(val label: String) {
    Night("Night"), Morning("Morning"), Afternoon("Afternoon"), Evening("Evening"),
}

internal class AppSessionBlock(val sessions: List<AppSession>) {
    val startMillis = sessions.first().startMillis
    val endMillis = sessions.last().endMillis
    val durationMillis = sessions.sumOf { it.durationMillis }
    val appDurations = sessions.groupingBy { it.packageName }.fold(0L) { millis, session ->
        millis + session.durationMillis
    }
    val primaryApp = sessions.first().packageName.takeIf { name ->
        name == sessions.last().packageName && appDurations.getValue(name) >= durationMillis - durationMillis / 5
    }
}

internal fun appSessionBlocks(sessions: List<AppSession>, zone: ZoneId): Map<UsagePeriod, List<AppSessionBlock>> =
    sessions.groupBy { UsagePeriod.entries[sessionMinute(it.startMillis, zone) / 360] }
        .entries.reversed().associate { (period, rows) -> period to groupSessions(rows) }

private fun groupSessions(sessions: List<AppSession>): List<AppSessionBlock> {
    val related = mutableListOf<List<AppSession>>()
    var index = 0
    while (index < sessions.size) {
        val start = index++
        val owner = sessions[start].packageName
        while (index < sessions.size && sessions[index - 1].isNear(sessions[index])) {
            val next = sessions[index]
            val after = sessions.getOrNull(index + 1)
            if (next.packageName == owner) index++
            else if (next.isShort && after?.packageName == owner && next.isNear(after)) index += 2
            else break
        }
        related.add(sessions.subList(start, index))
    }

    return buildList {
        var pending = mutableListOf<AppSession>()
        for (rows in related) {
            if (rows.all { it.isShort }) {
                if (pending.lastOrNull()?.isNear(rows.first()) == false) {
                    add(AppSessionBlock(pending))
                    pending = mutableListOf()
                }
                pending.addAll(rows)
            } else {
                if (pending.isNotEmpty()) add(AppSessionBlock(pending))
                pending = mutableListOf()
                add(AppSessionBlock(rows))
            }
        }
        if (pending.isNotEmpty()) add(AppSessionBlock(pending))
    }.asReversed()
}

private val AppSession.isShort get() = durationMillis < ShortSessionMillis

private fun AppSession.isNear(next: AppSession) = next.startMillis - endMillis <= ShortSessionMillis
