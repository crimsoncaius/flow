package com.timebox.android.ui.day

import com.timebox.android.data.*
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.timebox.android.data.remote.PlannedRecordingDto
import com.timebox.android.ui.components.SheetHelp
import com.timebox.android.ui.components.SheetPrimary
import com.timebox.android.ui.components.TimeboxSheet
import com.timebox.android.ui.theme.TimeboxShapes
import com.timebox.android.ui.theme.TimeboxTheme
import java.time.Duration
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter

@Composable
fun RecordingPreview(
    preview: PlannedRecordingDto,
    timezone: String,
    busy: Boolean,
    onConfirm: (ClosedRange<Instant>?) -> Unit,
    onCancel: () -> Unit,
    error: String? = null,
    plannedBlock: TimeBlock? = null,
) {
    if (com.timebox.android.BuildConfig.RECORDING_PROTOTYPE) {
        RecordingPreviewStudy(preview, timezone, onCancel)
        return
    }
    val colors = TimeboxTheme.colors
    val type = TimeboxTheme.type
    val zone = ZoneId.of(timezone)
    val title = activityPrimaryIdentity(preview.replacement.name, plannedBlock?.task?.title, plannedBlock?.taskTypeName)
    val bounds = Instant.parse(preview.startAt)..Instant.parse(preview.endAt)
    var range by remember(preview.fingerprint) { mutableStateOf(bounds) }
    var dragging by remember(preview.fingerprint) { mutableStateOf<Boolean?>(null) }
    val model = recordingTimelineModel(preview, title, range)
    val start = model.start
    val end = model.end
    fun time(at: Instant) = recordingClock(at, bounds.start, zone)
    var details by remember(preview.fingerprint) { mutableStateOf(false) }
    val affected = preview.conflicts.filter { Instant.parse(it.startAt) < end && (it.endAt == null || Instant.parse(it.endAt) > start) }
    val changedDetails = affected.filter { it.primaryIdentity() != title || it.note != preview.replacement.note }
    val replaced = replacedRecordingSeconds(preview, start, end)
    val duration = recordingDuration(Duration.between(start, end).seconds)
    val confirm = { onConfirm(range.takeUnless { it == bounds }) }
    TimeboxSheet(
        lane = Lane.Actual,
        kicker = "Record from plan",
        title = title,
        subtitle = "Planned ${time(bounds.start)} – ${time(bounds.endInclusive)}",
        onDismiss = onCancel,
        busy = busy,
        fillBody = true,
        primary = when {
            busy -> SheetPrimary.Disabled("Recording…")
            affected.isEmpty() -> SheetPrimary.Action("Record $duration", confirm)
            else -> SheetPrimary.Action("Record and replace ${recordingDuration(replaced)}", confirm)
        },
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            error?.let { Text(it, style = type.bodySmall, color = colors.error, modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite }) }
            if (preview.stale) Text("Records changed. Review this updated preview before confirming again.", style = type.bodySmall, color = colors.error,
                modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite })
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.heightIn(min = 48.dp)) {
                Text(when (dragging) {
                    true -> "Adjusting start time"
                    false -> "Adjusting end time"
                    null -> "Drag either edge of $title to adjust its time."
                }, Modifier.weight(1f), style = type.bodySmall, color = colors.onVariant)
                if (range != bounds) TextButton(onClick = { range = bounds }, enabled = !busy) { Text("Reset") }
            }
            RecordingTimeline(model.before, model.after, model.first, model.last, start, end, false, zone,
                bounds = bounds, enabled = !busy, onResize = { range = it }, onDrag = { dragging = it })
            Text("${time(start)} – ${time(end)} · $duration", style = type.label, color = colors.actual)
            if (affected.isNotEmpty()) {
                affected.sortedBy { it.startAt }.forEach { row ->
                    val a = Instant.parse(row.startAt)
                    val b = row.endAt?.let(Instant::parse)
                    val from = maxOf(a, start)
                    val until = minOf(b ?: end, end)
                    val keeps = listOfNotNull(
                        if (a < start) "Keeps ${time(a)} – ${time(start)}." else null,
                        if (b != null && b > end) "Keeps ${time(end)} – ${time(b)}." else null,
                        if (b == null) "Tracking stays on from ${time(end)}." else null,
                    )
                    val amount = recordingDuration(Duration.between(from, until).seconds)
                    Column(Modifier.fillMaxWidth().clip(TimeboxShapes.card).background(colors.warnSurface).padding(12.dp),
                        verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Text("Replace $amount of ${row.primaryIdentity()}", style = type.label, color = colors.warn)
                        Text((listOf("${time(from)} – ${time(until)} becomes $title.") + keeps).joinToString(" "), style = type.bodySmall)
                    }
                }
            } else {
                val kept = preview.conflicts.singleOrNull()?.let { "${it.primaryIdentity()} stays unchanged." }
                Text(kept ?: "No recorded time changes.", style = type.label)
                Text("$title will be recorded from ${time(start)} to ${time(end)}.", style = type.bodySmall)
            }
            if (changedDetails.isNotEmpty()) {
                TextButton(onClick = { details = !details }, contentPadding = PaddingValues(0.dp)) {
                    Text(if (details) "Hide details" else "Review name and note changes ›", style = type.bodySmall, color = colors.actual)
                }
                if (details) Column(Modifier.fillMaxWidth().clip(TimeboxShapes.card).background(colors.low).padding(12.dp), verticalArrangement = Arrangement.spacedBy(5.dp)) {
                    changedDetails.forEach { row ->
                        Text("Existing: ${row.identityText()}", style = type.label)
                        Text("${time(Instant.parse(row.startAt))} – ${row.endAt?.let { time(Instant.parse(it)) } ?: "Running"}", style = type.monoSmall, color = colors.onVariant)
                        Text(row.note ?: "No note", style = type.bodySmall)
                    }
                    Text("After: $title", style = type.label)
                    Text(preview.replacement.note ?: "No note", style = type.bodySmall)
                    Text("Kept time retains its original details.", style = type.bodySmall, color = colors.onVariant)
                }
            }
            model.suggestion()?.let { suggestion ->
                val label = if (suggestion.start != start) "Start at ${time(suggestion.start)}" else "End at ${time(suggestion.endInclusive)}"
                OutlinedButton(onClick = { range = suggestion }, enabled = !busy, modifier = Modifier.fillMaxWidth()) {
                    Text("$label and keep ${preview.conflicts.single().primaryIdentity()}", color = colors.actual)
                }
            }
            SheetHelp("Your plan and task completion stay unchanged.")
        }
    }
}

/** Seconds of recorded time the preview overwrites, clipped to its interval. */
private fun replacedRecordingSeconds(preview: PlannedRecordingDto, start: Instant, end: Instant): Long {
    return preview.conflicts.sumOf { row ->
        val a = maxOf(Instant.parse(row.startAt), start)
        val b = minOf(row.endAt?.let(Instant::parse) ?: end, end)
        Duration.between(a, b).seconds.coerceAtLeast(0)
    }
}

internal fun replacedRecordingMinutes(preview: PlannedRecordingDto) = (replacedRecordingSeconds(preview, Instant.parse(preview.startAt), Instant.parse(preview.endAt)) + 30) / 60

/** Minute precision; the date appears only when [at] falls on another day than [reference]. */
internal fun recordingClock(at: Instant, reference: Instant, zone: ZoneId): String {
    val sameDay = at.atZone(zone).toLocalDate() == reference.atZone(zone).toLocalDate()
    return DateTimeFormatter.ofPattern(if (sameDay) "HH:mm" else "d MMM HH:mm").withZone(zone).format(at)
}
