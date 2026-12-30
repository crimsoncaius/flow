package com.timebox.android.ui.day

import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp
import com.timebox.android.data.Lane
import com.timebox.android.data.TaskType
import com.timebox.android.ui.components.SheetHelp
import com.timebox.android.ui.components.SheetSecondary
import com.timebox.android.ui.components.SheetPrimary
import com.timebox.android.ui.components.SheetTextField
import com.timebox.android.ui.components.TimeboxSheet
import com.timebox.android.ui.elapsedDuration
import com.timebox.android.ui.theme.TimeboxTheme
import java.time.Duration
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter

/** Past-time entry; recording time never implies Task Completion. */
@Composable
internal fun LogTimeForm(
    start: ActivityTimeValue, end: ActivityTimeValue, zone: ZoneId,
    taskTypes: List<TaskType>, selectedTypeId: Int?, query: String,
    name: String, note: String, saving: Boolean, error: String?,
    onStart: (ActivityTimeValue) -> Unit, onEnd: (ActivityTimeValue) -> Unit,
    onQuery: (String) -> Unit, onChooseType: (TaskType) -> Unit, onCreateType: (String) -> Unit,
    onName: (String) -> Unit, onNote: (String) -> Unit, onSave: () -> Unit, onDismiss: () -> Unit,
    pendingPath: String? = null,
    fromAppActivity: Boolean = false,
    linkedTaskId: Int? = null,
    changed: Boolean = false,
    onOpenTimeline: (() -> Unit)? = null,
) {
    val colors = TimeboxTheme.colors
    val range = runCatching {
        val duration = Duration.between(start.resolve(zone), end.resolve(zone))
        require(!duration.isNegative && !duration.isZero) { "End must be after start." }
        duration.toMinutes()
    }
    val minutes = range.getOrNull()
    val date = runCatching { LocalDateTime.parse(start.local).format(DateTimeFormatter.ofPattern("EEE d MMM")) }.getOrNull()
    TimeboxSheet(
        lane = Lane.Actual,
        kicker = "Actual block · New",
        title = "Log time",
        subtitle = listOfNotNull(date, zone.id).joinToString(" · "),
        meta = if (onOpenTimeline == null) minutes?.let(::elapsedDuration) else null,
        onDismiss = onDismiss,
        busy = saving,
        confirmDiscard = changed,
        secondary = SheetSecondary.None,
        primary = when {
            saving -> SheetPrimary.Disabled("Saving…")
            minutes == null -> SheetPrimary.Disabled("Choose a valid time range")
            else -> SheetPrimary.Action("Create", onSave)
        },
    ) {
        AppActivityEvidence(
            start, end, zone, fromAppActivity, taskTypes,
            allowSuggestion = !saving && selectedTypeId == null && pendingPath == null && query.isBlank(),
            choose = onChooseType,
        )
        if (onOpenTimeline != null) {
            val clock = DateTimeFormatter.ofPattern("HH:mm")
            val rangeText = "${LocalDateTime.parse(start.local).format(clock)} – ${LocalDateTime.parse(end.local).format(clock)}"
            TimelineEditTimeButton(listOfNotNull(rangeText, minutes?.let(::elapsedDuration)).joinToString(" · "), !saving, onOpenTimeline)
        } else Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Box(Modifier.weight(1f)) { ActivityTimeField("Start", start, zone, compact = true, actual = true, enabled = !saving, onChange = onStart) }
            Box(Modifier.weight(1f)) { ActivityTimeField("End", end, zone, compact = true, actual = true, enabled = !saving, onChange = onEnd) }
        }
        range.exceptionOrNull()?.let { SheetHelp(it.message ?: "Choose a valid time range.", color = colors.error) }
        if (linkedTaskId == null) SheetTextField(name, onName, "Name", placeholder = "Add a name", enabled = !saving, fieldModifier = Modifier.testTag("log-name-input"))
        TaskTypePicker(
            taskTypes, query, onQuery, selectedTypeId, onChooseType, onCreateType,
            rowLabel = "Task Type", pendingPath = pendingPath, automatic = true,
            recommendationName = name, recommendationEnabled = !saving,
        )
        BlockNoteField(note, onNote, enabled = !saving, lines = 2)
        error?.let { Text(it, style = TimeboxTheme.type.bodySmall, color = colors.error) }
    }
}
