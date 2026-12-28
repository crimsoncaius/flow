package com.timebox.android.ui.day

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.ui.semantics.Role
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import com.timebox.android.ui.components.SheetTextField
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.timebox.android.data.Lane
import com.timebox.android.data.BattleTask
import com.timebox.android.data.flattenBattleTasks
import com.timebox.android.ui.calendar.CalendarTaskPicker
import com.timebox.android.ui.rememberRepository
import com.timebox.android.data.TaskType
import com.timebox.android.ui.components.CardLink
import com.timebox.android.ui.components.SheetPrimary
import com.timebox.android.ui.components.TimeboxSheet
import com.timebox.android.ui.components.TimeboxDialog
import com.timebox.android.ui.components.DialogTone
import com.timebox.android.data.activityIdentityText
import com.timebox.android.data.identityText
import com.timebox.android.data.parseActivityInstant
import com.timebox.android.data.remote.ActivityPlanDto
import com.timebox.android.data.remote.ActualBlockDto
import com.timebox.android.ui.theme.TimeboxShapes
import com.timebox.android.ui.theme.TimeboxTheme
import java.time.Duration
import java.time.Instant
import java.time.ZoneId

/** Earlier-start support for [StartTrackingSheet]; absent when the server cannot replace history on Start. */
internal class StartHistory(
    val records: List<ActualBlockDto>,
    val plans: List<ActivityPlanDto>,
    val now: Instant,
    val zone: ZoneId,
    val timing: ActivityTimeValue?,
    val onTimingChange: (ActivityTimeValue?) -> Unit,
    val loadPlanTitles: suspend (java.time.LocalDate) -> Map<Int, String> = { emptyMap() },
)

/**
 * Review a planned or unplanned activity. Recording begins on confirm.
 * With [history], "Started earlier?" reveals the switch timeline; a prefilled earlier start opens it expanded.
 */
@Composable
internal fun StartTrackingSheet(
    taskTypes: List<TaskType>,
    selectedType: TaskType?,
    onTypeChange: (TaskType) -> Unit,
    name: String,
    onNameChange: (String) -> Unit,
    enabled: Boolean,
    busy: Boolean,
    error: String?,
    onDismiss: () -> Unit,
    onConfirm: () -> Unit,
    onCreateType: (String) -> Unit = {},
    typeError: String? = null,
    onTypeQueryChange: () -> Unit = {},
    history: StartHistory?,
    plan: ActivityPlanDto?,
    linked: Boolean,
    zone: ZoneId,
    taskId: Int?,
    onTaskChange: (BattleTask?) -> Unit,
    note: String,
    onNoteChange: (String) -> Unit,
) {
    val type = TimeboxTheme.type
    val colors = TimeboxTheme.colors
    var expanded by remember { mutableStateOf(history?.timing != null) }
    val earlier = history?.let { h -> h.timing?.resolve(h.zone)?.takeIf { it < h.now } }
    val affected = if (plan != null && earlier != null && history != null) {
        history.records.filter { (it.endAt?.let(::parseActivityInstant) ?: history.now) > earlier }
    } else emptyList()
    var replacing by remember(earlier, affected) { mutableStateOf(false) }
    TimeboxSheet(
        lane = Lane.Actual,
        kicker = "Activity tracking",
        title = "Start tracking",
        onDismiss = onDismiss,
        busy = busy,
        primary = when {
            busy -> SheetPrimary.Disabled("Starting…")
            selectedType == null && name.isBlank() && taskId == null -> SheetPrimary.Disabled("Enter a name or choose a type")
            !enabled -> SheetPrimary.Disabled("Tracking unavailable")
            plan != null -> SheetPrimary.Action(
                if (earlier == null) "Start tracking now" else "Start tracking from ${switchTimeLabel(earlier, zone)}"
            ) {
                if (affected.isEmpty()) onConfirm() else replacing = true
            }
            earlier != null -> SheetPrimary.Action("Start at ${switchTimeLabel(earlier, zone)}", onConfirm)
            else -> SheetPrimary.Action("Start now", onConfirm)
        },
    ) {
        val tasks = if (plan?.taskId == null) emptyList() else {
            val repository = rememberRepository()
            produceState(emptyList<BattleTask>(), repository) {
                value = repository.listBattleTasks().getOrNull()?.items.orEmpty().flattenBattleTasks()
            }.value
        }
        val taskTitle = tasks.find { it.id == taskId }?.title ?: plan?.taskTitle.takeIf { taskId == plan?.taskId }
        val taskPicker: @Composable () -> Unit = {
            CalendarTaskPicker(tasks, taskId, !busy, taskTitle) { id -> onTaskChange(tasks.find { it.id == id }) }
        }
        ActivitySelectionFields(taskTypes, selectedType, onTypeChange, name, onNameChange, busy, onCreateType, typeError,
            onTypeQueryChange, typeReadOnly = plan != null, linkedTask = if (taskId == null) null else taskPicker) {
            if (plan != null) {
                val from = switchTimeLabel(parseActivityInstant(plan.startAt), zone)
                val until = switchTimeLabel(parseActivityInstant(plan.endAt), zone)
                Text(if (linked) "Planned · $from – $until" else "Separate activity · Plan unchanged",
                    color = if (linked) colors.planned else colors.onVariant,
                    style = type.bodySmall, modifier = Modifier.padding(bottom = 10.dp))
            }
        }
        if (plan != null) {
            SheetTextField(note, onNoteChange, "Note", optional = true, placeholder = "Add a note",
                enabled = !busy, singleLine = false, minLines = 2, fieldModifier = Modifier.testTag("activity-start-note"))
            if (plan.taskId != null && taskId == null) taskPicker()
            if (history != null) {
                PlannedStartTime(plan, history, taskTypes, activityIdentityText(name, taskTitle, selectedType?.name),
                    affected, expanded, enabled && !busy) { expanded = it }
            }
        } else if (history != null) {
            StartTime(history, taskTypes, activityIdentityText(name, null, selectedType?.name), expanded, enabled && !busy) { expanded = true }
        }
        error?.let {
            Text(it, color = TimeboxTheme.colors.error, style = type.bodySmall,
                modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite })
        }
    }
    if (replacing && earlier != null) TimeboxDialog(
        lane = Lane.Actual, tone = DialogTone.Destructive,
        title = "Replace recorded time from the selected start?",
        body = startImpact(affected, earlier, switchTimeLabel(earlier, zone), 0),
        onDismiss = { replacing = false },
        primary = SheetPrimary.Action("Replace and track") { replacing = false; onConfirm() },
        busy = busy,
    )
}

@Composable
internal fun StartTime(history: StartHistory, taskTypes: List<TaskType>, next: String, expanded: Boolean, enabled: Boolean, onExpand: () -> Unit) {
    val colors = TimeboxTheme.colors
    val type = TimeboxTheme.type
    val selected = minOf(history.timing?.resolve(history.zone) ?: history.now, history.now)
    val label = switchTimeLabel(selected, history.zone)
    if (expanded) {
        SwitchActivityTimeline(
            currentId = -1, start = history.now, records = history.records, plans = history.plans, taskTypes = taskTypes,
            nextActivity = next, selected = selected, now = history.now, zone = history.zone, enabled = enabled,
            onSelect = { at -> history.onTimingChange(at?.takeIf { it < history.now }?.let { ActivityTimeValue.from(it, history.zone) }) },
            loadPlanTitles = history.loadPlanTitles, allowHistory = true, starting = true,
        )
    } else {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
            Text("Starts", Modifier.weight(1f), style = type.label, color = colors.onVariant)
            Text("Now · $label", style = type.label)
            CardLink("Started earlier?", Lane.Actual, onExpand, enabled = enabled)
        }
    }
    if (selected < history.now) {
        val affected = history.records.filter { (it.endAt?.let(::parseActivityInstant) ?: history.now) > selected }
        val covered = affected.sumOf { Duration.between(maxOf(selected, parseActivityInstant(it.startAt)), it.endAt?.let(::parseActivityInstant) ?: history.now).toMinutes() }
        val gap = Duration.between(selected, history.now).toMinutes() - covered
        Surface(color = colors.low, shape = TimeboxShapes.group) {
            Column(Modifier.fillMaxWidth().padding(14.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text("AFTER THIS CHANGE · $label", style = type.kicker, color = colors.onVariant)
                Text(next, style = type.sectionTitle)
                Text(startImpact(affected, selected, label, gap), style = type.bodySmall, color = colors.onVariant)
                Text("You can Undo.", style = type.bodySmall, color = colors.onVariant)
            }
        }
    }
}

internal fun startImpact(affected: List<ActualBlockDto>, selected: Instant, label: String, gapMinutes: Long): String {
    val changes = affected.joinToString(" ") { record ->
        if (parseActivityInstant(record.startAt) >= selected) "${record.identityText()} is replaced entirely." else "${record.identityText()} ends at $label."
    }
    val filled = if (gapMinutes > 0) "$gapMinutes min of unrecorded time filled." else ""
    return listOf(changes, filled).filter { it.isNotEmpty() }.joinToString(" ").ifEmpty { "Starts at $label." }
}

@Composable
private fun PlannedStartTime(
    plan: ActivityPlanDto, history: StartHistory, types: List<TaskType>, next: String,
    affected: List<ActualBlockDto>, custom: Boolean, enabled: Boolean, expand: (Boolean) -> Unit,
) {
    val from = parseActivityInstant(plan.startAt)
    val minutes = Duration.between(from, history.now).toMinutes()
    val at = history.timing?.resolve(history.zone)
    fun label(time: Instant) = switchTimeLabel(time, history.zone)
    Column {
        PlannedStartChoice("Now", label(history.now), !custom && at == null, enabled) {
            expand(false); history.onTimingChange(null)
        }
        if (minutes > 0) {
            PlannedStartChoice("Planned start", "${label(from)} · $minutes min ago", !custom && at == from, enabled) {
                expand(false); history.onTimingChange(ActivityTimeValue.from(from, history.zone))
            }
        }
        PlannedStartChoice("Choose a time", if (custom && at != null) label(at) else "", custom, enabled) { expand(true) }
    }
    if (custom) {
        StartTime(history, types, next, true, enabled) {}
    } else if (at != null) {
        val summary = if (affected.isNotEmpty()) startImpact(affected, at, label(at), 0)
            else "$minutes min will be recorded."
        Text(summary, style = TimeboxTheme.type.bodySmall, color = TimeboxTheme.colors.onVariant)
    }
}

@Composable
private fun PlannedStartChoice(title: String, detail: String, selected: Boolean, enabled: Boolean, choose: () -> Unit) {
    val colors = TimeboxTheme.colors
    HorizontalDivider(color = colors.hairline)
    Row(Modifier.fillMaxWidth().heightIn(min = 52.dp).selectable(selected, enabled, Role.RadioButton, choose),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        RadioButton(selected, onClick = null, colors = RadioButtonDefaults.colors(selectedColor = colors.actual))
        Text(title, Modifier.weight(1f), style = TimeboxTheme.type.label, color = if (selected) colors.actual else colors.on)
        Text(detail, style = TimeboxTheme.type.bodySmall, color = colors.onVariant)
    }
}
