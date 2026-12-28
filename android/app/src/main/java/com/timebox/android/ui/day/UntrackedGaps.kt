package com.timebox.android.ui.day

import com.timebox.android.data.Day
import com.timebox.android.data.Lane

/** Minimum interval considered for App Activity review. */
internal const val MIN_UNTRACKED_GAP_MINUTES = 15

/** A stretch of a Day with no Actual Block, as minutes past midnight. */
internal data class UntrackedGap(val startMinute: Int, val endMinute: Int) {
    val minutes: Int get() = endMinute - startMinute
}

/**
 * The Day's Untracked Gaps: stretches of at least [MIN_UNTRACKED_GAP_MINUTES] after its first
 * Actual Block and before the latest Actual Block's end or, on Today, [nowMinute]. Future dates,
 * and the time before the first Actual Block, never have one.
 */
internal fun untrackedGaps(day: Day, nowMinute: Int?): List<UntrackedGap> {
    if (day.date > day.today) return emptyList()
    val blocks = day.lane(Lane.Actual)
        .map { it.startMinute to displayedBlockEndMinute(it, day, nowMinute) }
        .sortedBy { it.first }
    if (blocks.isEmpty()) return emptyList()
    val gaps = mutableListOf<UntrackedGap>()
    var cursor = blocks.first().first
    for ((start, end) in blocks) {
        if (start - cursor >= MIN_UNTRACKED_GAP_MINUTES) gaps += UntrackedGap(cursor, start)
        cursor = maxOf(cursor, end)
    }
    if (day.date == day.today && nowMinute != null && nowMinute - cursor >= MIN_UNTRACKED_GAP_MINUTES) {
        gaps += UntrackedGap(cursor, minOf(nowMinute, day.visibleEnd))
    }
    return gaps
}
