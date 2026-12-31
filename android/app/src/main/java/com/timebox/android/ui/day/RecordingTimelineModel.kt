package com.timebox.android.ui.day

import com.timebox.android.data.identityText
import com.timebox.android.data.activityPrimaryIdentity
import com.timebox.android.data.remote.PlannedRecordingDto
import java.time.Instant
import java.time.Duration

internal data class RecordingTimelineModel(
    val start: Instant, val end: Instant, val first: Instant, val last: Instant,
    val before: List<RecordingPiece>, val after: List<RecordingPiece>,
)

/** Presentation of the server's frozen interval; never evaluates the current clock. */
internal fun recordingTimelineModel(
    preview: PlannedRecordingDto,
    replacementTitle: String = activityPrimaryIdentity(preview.replacement.name, null, null),
    draft: ClosedRange<Instant>? = null,
): RecordingTimelineModel {
    val original = Instant.parse(preview.startAt)..Instant.parse(preview.endAt)
    val start = draft?.start ?: original.start
    val end = draft?.endInclusive ?: original.endInclusive
    val last = maxOf(original.endInclusive, preview.conflicts.mapNotNull { it.endAt?.let(Instant::parse) }.maxOrNull() ?: end)
        .let { if (preview.conflicts.any { row -> row.endAt == null }) it.plusSeconds(900) else it }
    val before = preview.conflicts.map { row ->
        RecordingPiece(row.identityText(), Instant.parse(row.startAt), row.endAt?.let(Instant::parse) ?: last, running = row.endAt == null)
    }.sortedBy { it.start }
    val after = buildList {
        before.forEach { row ->
            if (row.end <= start || row.start >= end) {
                add(row)
                return@forEach
            }
            if (row.start < start) add(row.copy(end = start, running = false))
            if (row.end > end || row.running) add(row.copy(start = end))
        }
        add(RecordingPiece(replacementTitle, start, end, fresh = true))
    }.sortedBy { it.start }
    return RecordingTimelineModel(start, end, minOf(original.start, before.minOfOrNull { it.start } ?: start), last, before, after)
}

internal fun RecordingTimelineModel.suggestion(): ClosedRange<Instant>? {
    val row = before.singleOrNull()?.takeUnless { it.running } ?: return null
    return when {
        row.start <= start && row.end > start && row.end < end -> row.end..end
        row.end >= end && row.start < end && row.start > start -> start..row.start
        else -> null
    }
}

internal fun resizeRecording(bounds: ClosedRange<Instant>, range: ClosedRange<Instant>, top: Boolean, minutes: Float): ClosedRange<Instant> {
    val delta = snapToBlockInteractionStep(minutes) * 60L
    val minimum = minOf(Duration.ofMinutes(5), Duration.between(range.start, range.endInclusive))
    return if (top) range.start.plusSeconds(delta).coerceIn(bounds.start, range.endInclusive.minus(minimum))..range.endInclusive
    else range.start..range.endInclusive.plusSeconds(delta).coerceIn(range.start.plus(minimum), bounds.endInclusive)
}

internal fun recordingDuration(seconds: Long) = when {
    seconds < 60 -> "<1 min"
    seconds == 3600L -> "1 hour"
    else -> "${seconds / 60} min"
}
