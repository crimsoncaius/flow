package com.timebox.android.ui.day

import com.timebox.android.data.Day
import com.timebox.android.data.Lane
import com.timebox.android.data.MIN_ACTUAL_BLOCK_MINUTES
import com.timebox.android.data.MIN_PLANNED_BLOCK_MINUTES
import com.timebox.android.data.SLOT_MINUTES
import com.timebox.android.ui.planning.PlanningDraftPlacement
import java.time.Instant
import java.time.ZoneId
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.floor

internal const val NO_NEARBY_BLOCK_SPACE = "No available space in this day"

/** Resolves a drag within the configured day without changing duration or other placements. */
internal fun nearestPlanningDragStart(
    day: Day,
    drafts: List<PlanningDraftPlacement>,
    movingTaskId: Int?,
    intendedStart: Int,
    durationMinutes: Int,
): Int? {
    val occupied = (
        day.lane(Lane.Planned).map { it.startMinute to it.endMinute } +
            drafts.filter { it.date == day.date && it.taskId != movingTaskId }
                .map { it.startMinute to it.endMinute }
        )
    return nearestAvailableBlockStart(occupied, intendedStart, durationMinutes, day.visibleStart, day.visibleEnd)
}

/** The start nearest [intendedStart] for a new Actual Block, before now and clear of recorded time. */
internal fun nearestActualStart(day: Day, intendedStart: Int, durationMinutes: Int): Int? = nearestAvailableBlockStart(
    day.lane(Lane.Actual).map { it.startMinute to it.endMinute }, intendedStart, durationMinutes,
    day.visibleStart, actualPlacementEnd(day), MIN_ACTUAL_BLOCK_MINUTES,
)

internal fun Day.isFutureActualTap(lane: Lane, tappedMinute: Float): Boolean =
    lane == Lane.Actual && (date > today ||
        (date == today && nowMinuteAt()?.let { tappedMinute.toInt() > it } == true))

internal fun timelineTapDraft(
    day: Day,
    lane: Lane,
    tappedMinute: Float,
    drafts: List<PlanningDraftPlacement> = emptyList(),
): Draft? {
    val latest = if (lane == Lane.Actual) actualPlacementEnd(day) else day.visibleEnd
    if (tappedMinute >= day.visibleStart && tappedMinute < latest) {
        val actuals = day.actualBlocks.associateBy { it.actualBlock.id }
        val zone = ZoneId.of(day.timezone)
        fun position(instant: Instant): Double {
            val time = instant.atZone(zone)
            return when {
                time.toLocalDate() < day.date -> day.visibleStart.toDouble()
                time.toLocalDate() > day.date -> day.visibleEnd.toDouble()
                else -> time.toLocalTime().toNanoOfDay() / 60_000_000_000.0
            }
        }
        val occupied = day.lane(lane).map { block ->
            val actual = if (lane == Lane.Actual) actuals[block.actualBlockId ?: block.id]?.actualBlock else null
            val start = actual?.startAt?.let(::position) ?: block.startPosition ?: block.startMinute.toDouble()
            val end = if (actual == null) block.endPosition ?: block.endMinute.toDouble()
                else actual.endAt?.let(::position) ?: latest.toDouble()
            start to end
        } + drafts.filter { lane == Lane.Planned && it.date == day.date }
            .map { it.startMinute.toDouble() to it.endMinute.toDouble() }
        if (occupied.none { (start, end) -> tappedMinute >= start && tappedMinute < end }) {
            val before = occupied.filter { it.second <= tappedMinute }.maxOfOrNull { it.second }
            val after = occupied.filter { it.first > tappedMinute }.minOfOrNull { it.first }
            val gapStart = maxOf(day.visibleStart.toDouble(), before ?: day.visibleStart.toDouble())
            val gapEnd = minOf(latest.toDouble(), after ?: latest.toDouble())
            val start = ceil(gapStart).toInt()
            val end = floor(gapEnd).toInt()
            if (gapEnd - gapStart < SLOT_MINUTES && end - start >= BLOCK_INTERACTION_STEP_MINUTES) {
                return Draft(day.date, lane, start, end)
            }
        }
    }

    val intendedStart = initialBlockStart(tappedMinute, day.visibleStart, day.visibleEnd)
    val start = when (lane) {
        Lane.Planned -> nearestPlanningDragStart(day, drafts, null, intendedStart, SLOT_MINUTES)
        Lane.Actual -> nearestActualStart(day, intendedStart, SLOT_MINUTES)
    } ?: return null
    return Draft(day.date, lane, start, start + SLOT_MINUTES)
}

/** The start nearest [intendedStart] where [durationMinutes] fit between [occupied] inside the window, later on ties. */
internal fun nearestAvailableBlockStart(
    occupied: List<Pair<Int, Int>>,
    intendedStart: Int,
    durationMinutes: Int,
    windowStart: Int,
    windowEnd: Int,
    minimumDuration: Int = MIN_PLANNED_BLOCK_MINUTES,
): Int? {
    if (durationMinutes < minimumDuration ||
        durationMinutes > windowEnd - windowStart
    ) return null

    val sortedOccupied = occupied.sortedBy { it.first }

    var nearest: Int? = null
    var gapStart = windowStart
    fun considerGap(gapEnd: Int) {
        if (gapEnd - gapStart < durationMinutes) return
        val candidate = intendedStart.coerceIn(gapStart, gapEnd - durationMinutes)
        val previous = nearest
        if (previous == null || abs(candidate - intendedStart) < abs(previous - intendedStart) ||
            (abs(candidate - intendedStart) == abs(previous - intendedStart) && candidate > previous)
        ) nearest = candidate
    }
    for ((start, end) in sortedOccupied) {
        if (end <= windowStart || start >= windowEnd) continue
        considerGap(start)
        gapStart = maxOf(gapStart, end)
    }
    considerGap(windowEnd)
    return nearest
}

/** Bounds of the existing gap; a planning draft's resize stops at its first neighbour. */
internal fun blockResizeBounds(
    day: Day,
    start: Int,
    end: Int,
    drafts: List<PlanningDraftPlacement> = emptyList(),
    movingTaskId: Int? = null,
): Pair<Int, Int> {
    val occupied = day.lane(Lane.Planned).map { it.startMinute to it.endMinute } +
        drafts.filter { it.date == day.date && it.taskId != movingTaskId }
            .map { it.startMinute to it.endMinute }
    val lower = maxOf(day.visibleStart, occupied.filter { it.second <= start }.maxOfOrNull { it.second } ?: day.visibleStart)
    val upper = minOf(day.visibleEnd, occupied.filter { it.first >= end }.minOfOrNull { it.first } ?: day.visibleEnd)
    return lower to upper
}

/** Use the shared server clock, including elapsed time since the Day was fetched. */
internal fun actualPlacementEnd(day: Day): Int = when {
    day.date < day.today -> day.visibleEnd
    day.date > day.today -> 0
    else -> minOf(day.visibleEnd, day.nowMinuteAt() ?: 0)
}
