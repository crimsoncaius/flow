package com.timebox.android.ui.day

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ArrowOutward
import androidx.compose.material3.Icon
import androidx.compose.material3.TextButton
import com.timebox.android.ui.calendar.CalendarEventLink
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.sp
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Checkbox
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.foundation.background
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp
import com.timebox.android.data.ActualBlock
import com.timebox.android.data.Day
import com.timebox.android.data.Lane
import com.timebox.android.data.TaskType
import com.timebox.android.data.TimeBlock
import com.timebox.android.ui.components.CardLink
import com.timebox.android.ui.components.LinkedTaskRow
import com.timebox.android.ui.components.RelatedCard
import com.timebox.android.ui.components.SheetField
import com.timebox.android.ui.components.SheetHelp
import com.timebox.android.ui.components.SheetOutlinedButton
import com.timebox.android.ui.components.SheetSecondary
import com.timebox.android.ui.components.SheetPrimary
import com.timebox.android.ui.components.SheetProperty
import com.timebox.android.ui.components.SheetTextField
import com.timebox.android.ui.components.SheetValueField
import com.timebox.android.ui.components.DialogTone
import com.timebox.android.ui.components.TimeboxDialog
import com.timebox.android.ui.components.TimeboxSheet
import com.timebox.android.ui.components.TimeChip
import com.timebox.android.ui.components.TimeboxTimePicker
import com.timebox.android.ui.components.shortDuration
import com.timebox.android.ui.calendar.GoogleEventMove
import com.timebox.android.ui.elapsedDuration
import com.timebox.android.ui.hhmm
import com.timebox.android.ui.theme.TimeboxShapes
import com.timebox.android.ui.theme.TimeboxTheme
import java.time.Duration
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import com.timebox.android.data.ReportingTime
import com.timebox.android.ui.components.SkippedTimeProblem
import java.time.ZoneId
import java.time.format.DateTimeFormatter

/**
 * The Planned Block sheet, for a saved block or a new one. Every edit stays in the sheet until
 * Save (or Create); dismissing an edit asks before discarding it. Actual blocks open [ActivityActualEditor].
 *
 * @param onChangeTimes records the time fields' values; dragging on the timeline saves on its own.
 */
@Composable
internal fun BlockSheet(
    state: DayUiState,
    onDismiss: () -> Unit,
    onChooseType: (TaskType) -> Unit,
    onTypeQueryChange: (String) -> Unit,
    onCreateType: (String) -> Unit,
    onNameChange: (String) -> Unit,
    onNoteChange: (String) -> Unit,
    onCreateDraft: () -> Unit,
    onDelete: () -> Unit,
    onConfirmTaskCompletion: () -> Unit,
    onReopenTask: () -> Unit,
    onOpenLinkedTask: (Int) -> Unit,
    allowComplete: Boolean = true,
    onChangeTimes: (Int, Int) -> Unit = { _, _ -> },
    onRecordPlanned: () -> Unit = {},
    onOpenActual: (Int) -> Unit = {},
    onUndoRecording: () -> Unit = {},
    onSave: () -> Unit = {},
    onOpenGoogleSettings: () -> Unit = {},
    onGoogleMoveChanged: (String?) -> Unit = {},
    actualEdit: ActualBlockEdit? = null,
    onOpenTimeline: (() -> Unit)? = null,
    onOpenDetails: (() -> Unit)? = null,
    onDockHeight: (androidx.compose.ui.unit.Dp) -> Unit = {},
    timelinePreview: ColumnSpan? = null,
) {
    if (state.sheetLane == Lane.Actual) {
        ActivityActualEditor(
            state, onDismiss, onOpenLinkedTask = onOpenLinkedTask, onOpenPlanned = onOpenActual,
            draft = actualEdit, onOpenTimeline = onOpenTimeline, onOpenDetails = onOpenDetails,
            timelinePreview = timelinePreview, onDockHeight = onDockHeight,
        )
        return
    }
    val colors = TimeboxTheme.colors
    val isDraft = state.draft != null
    val block = state.selectedBlock
    val label = state.sheetDay?.takeIf { state.sheetEnd > state.sheetStart }?.let { plannedLabel(it, block, state.sheetStart, state.sheetEnd) }
        ?.takeIf { it.explanation != null }
    val range = label?.range ?: "${hhmm(state.sheetStart)} – ${hhmm(state.sheetEnd)}"
    val timesError = plannedTimesError(block, state.sheetDay, state.sheetStart, state.sheetEnd)
    val zone = ZoneId.of(state.sheetDay?.timezone ?: "UTC")
    val changed = if (isDraft) state.startInput != null || state.endInput != null ||
        state.nameInput.isNotEmpty() || state.noteInput.isNotEmpty() ||
        state.draft?.taskTypeId != null || state.draft?.pendingTypePath != null
    else state.plannedSheetChanged
    val base = columnMinute(state.sheetDate, 0)
    val span = ColumnSpan(base + state.sheetStart, base + state.sheetEnd)
    val readout = timelineReadout(span, state.sheetDate, label)
    val exactFields: @Composable () -> Unit = {
        PlannedTimeFields(state.sheetStart, state.sheetEnd, label, state.sheetDate, zone, !state.saving, onChangeTimes)
    }
    val dock = if (onOpenDetails != null || onOpenTimeline != null) {
        val linkedId = block?.taskId ?: state.draft?.taskId
        val linked = block?.task?.title ?: linkedId?.let { id -> state.readyTasks.find { it.id == id }?.title ?: "Task" }
        TimelineDock(
            state.nameInput.takeIf { linked == null }, onNameChange,
            readout = timelinePreview?.let { span ->
                val label = state.sheetDay?.let { plannedLabel(it, block, span.start - base, span.end - base) }
                timelineReadout(span, state.sheetDate, label)
            } ?: readout,
            creating = isDraft, dragging = timelinePreview != null,
            expand = onOpenDetails, collapse = onOpenTimeline,
            onHeight = onDockHeight,
            problem = timesError, linkedTask = linked,
            editTime = { start, dismiss ->
                PlannedTimePicker(start, state.sheetStart, state.sheetEnd, state.sheetDate, zone, onChangeTimes, dismiss)
            },
        )
    } else null
    var deleting by remember(state.selected) { mutableStateOf(false) }

    BlockEditorSheet(
        dock = dock, lane = Lane.Planned,
        kicker = sheetKicker(if (isDraft) "Planned block · New" else "Planned block", state.sheetDate, state.date),
        title = range.takeIf { !isDraft && onOpenTimeline == null },
        compactHeader = block?.googleCalendar != null,
        meta = if (onOpenTimeline == null) elapsedDuration((label?.minutes ?: (state.sheetEnd - state.sheetStart)).toLong().coerceAtLeast(0)) else null,
        onDismiss = onDismiss,
        busy = state.saving,
        confirmDiscard = changed,
        secondary = when {
            isDraft || block == null -> SheetSecondary.None
            block.googleCalendar?.frozen == false -> SheetSecondary.Action("Exclude from Day", { deleting = true })
            else -> SheetSecondary.DeleteBlock { deleting = true }
        },
        primary = when {
            isDraft && timesError != null -> SheetPrimary.Disabled("Fix the times to save")
            isDraft -> if (state.saving) SheetPrimary.Disabled("Creating…") else SheetPrimary.Action("Create", onCreateDraft)
            state.saving -> SheetPrimary.Disabled("Saving…")
            timesError != null -> SheetPrimary.Disabled("Fix the times to save")
            !state.plannedSheetChanged -> SheetPrimary.Disabled("Save")
            else -> SheetPrimary.Action("Save", onSave)
        },
    ) {
        if (block?.googleCalendar != null) {
            GoogleEventSummary(block.task?.title ?: block.name, block.googleCalendar.url)
        }
        label?.explanation?.let { SheetHelp(it) }
        if (block?.googleCalendar == null) {
            if (dock == null) exactFields()
        }
        timesError?.let { SheetHelp(it, color = colors.error) }
        if (block != null) {
            if (block.googleCalendar != null) {
                GoogleEventMove(block, ZoneId.of(state.sheetDay?.timezone ?: "UTC"), !state.saving && allowComplete,
                    onOpenGoogleSettings, onGoogleMoveChanged)
            }
            val now = produceState(Instant.now()) {
                while (true) { kotlinx.coroutines.delay(1000); value = Instant.now() }
            }.value
            PlannedRecordingCards(
                block = block,
                day = state.sheetDay,
                now = now,
                timesEdited = state.sheetStart != block.startMinute || state.sheetEnd != block.endMinute,
                saving = state.saving,
                error = state.recordingError,
                onRecord = onRecordPlanned,
                onOpenActual = onOpenActual,
            )
            block.task?.let { task ->
                SheetField("Task") {
                    LinkedTaskRow(task.title, "Linked to this block", onOpen = { onOpenLinkedTask(task.id) })
                }
            }
        }
        if (block?.googleCalendar != null) {
            Text(
                "ONLY IN FLOW", Modifier.padding(top = 8.dp).semantics { heading() },
                style = TimeboxTheme.type.laneLabel, color = colors.onVariant,
            )
        } else if (state.draft?.taskId != null) {
            state.readyTasks.find { it.id == state.draft.taskId }?.let { task ->
                LinkedTaskRow(task.title, "Linked to this block", onOpen = { onOpenLinkedTask(task.id) })
            }
        } else if (dock == null && block?.taskId == null) SheetTextField(
            state.nameInput, onNameChange, "Name", placeholder = "Add a name",
            fieldModifier = Modifier.testTag("block-name-input"),
        )
        val linkedId = block?.taskId ?: state.draft?.taskId
        if (linkedId != null) {
            val typeName = block?.taskTypeName
                ?: state.readyTasks.find { it.id == linkedId }?.taskType?.name
                ?: "unspecified"
            SheetProperty("Task Type", typeName, onClick = null)
            if (block?.task?.isReadOnly != true) {
                androidx.compose.material3.TextButton(
                    onClick = { onOpenLinkedTask(linkedId) }, enabled = !state.saving,
                ) { Text("Edit on task") }
            }
        } else TaskTypePicker(
            rowLabel = "Task Type",
            pendingPath = state.draft?.pendingTypePath ?: block?.takeIf { block ->
                // The path was saved with the block but has no catalog entry until it syncs.
                block.id < 0 && state.typeInput == null && state.taskTypes.none { it.name == block.taskTypeName }
            }?.taskTypeName,
            automatic = block == null, recommendationName = state.nameInput, recommendationEnabled = !state.saving,
            taskTypes = state.taskTypes,
            query = state.typeQuery,
            onQueryChange = onTypeQueryChange,
            selectedTypeId = state.typeInput ?: block?.taskTypeId ?: state.draft?.taskTypeId,
            onChoose = onChooseType,
            onCreate = onCreateType,
        )
        BlockNoteField(state.noteInput, onNoteChange, enabled = !state.saving, lines = 3)
        block?.task?.let { task ->
            Row(
                Modifier.fillMaxWidth().clip(TimeboxShapes.card).background(colors.low)
                    .padding(horizontal = 12.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Column(Modifier.weight(1f)) {
                    Text("Task completed", style = TimeboxTheme.type.label)
                    Text(
                        if (task.isReadOnly) "Inactive tasks are read-only."
                        else "No further work remains for this task.",
                        style = TimeboxTheme.type.bodySmall,
                        color = colors.onVariant,
                    )
                }
                Checkbox(
                    checked = task.status == com.timebox.android.data.TaskStatus.Completed,
                    enabled = !task.isReadOnly && !state.saving,
                    onCheckedChange = { completed ->
                        if (completed) onConfirmTaskCompletion() else onReopenTask()
                    },
                )
            }
        }
    }

    if (deleting && block != null) TimeboxDialog(
        lane = Lane.Planned,
        kicker = "Planned block",
        title = if (block.googleCalendar != null && !block.googleCalendar.frozen) "Leave this meeting out?" else "Delete planned block ${hhmm(block.startMinute)} – ${hhmm(block.endMinute)}?",
        body = if (block.googleCalendar != null) "The Flow plan is removed. The Google event and recorded activity stay unchanged." else "The plan is removed. Recorded time is unchanged.",
        onDismiss = { deleting = false },
        tone = DialogTone.Destructive,
        primary = SheetPrimary.Action(if (block.googleCalendar != null && !block.googleCalendar.frozen) "Leave out" else "Delete block") { deleting = false; onDelete() },
    )
}

@Composable
private fun GoogleEventSummary(name: String?, url: String?) {
    val colors = TimeboxTheme.colors
    Column {
        Text(
            name?.takeIf { it.isNotBlank() } ?: "Busy",
            Modifier.semantics { heading() },
            style = TimeboxTheme.type.screenTitle.copy(fontSize = 25.sp, fontWeight = FontWeight.Medium),
        )
        if (url.isNullOrBlank()) {
            SheetHelp("Google Calendar", Modifier.padding(top = 6.dp), color = colors.onVariant)
        } else {
            CalendarEventLink(url) { open ->
                TextButton(onClick = open, contentPadding = PaddingValues(0.dp)) {
                    Text("Google Calendar", style = TimeboxTheme.type.button, color = colors.planned)
                    Icon(Icons.Default.ArrowOutward, contentDescription = "Open source event",
                        modifier = Modifier.padding(start = 4.dp).size(16.dp), tint = colors.planned)
                }
            }
        }
    }
}

/** Why the Planned sheet's typed times cannot be saved, or null when they can. */
internal fun plannedTimesError(block: TimeBlock?, day: Day?, start: Int, end: Int): String? = when {
    end <= start -> "End must be after start."
    day != null && (start < day.visibleStart || end > day.visibleEnd) -> "Choose times within this day."
    day?.lane(block?.lane ?: Lane.Planned)?.any { it.id != block?.id && start < it.endMinute && end > it.startMinute } == true ->
        "This time overlaps another block."
    else -> null
}

internal fun plannedTimeProblem(day: LocalDate, zone: ZoneId, minute: Int): String? {
    // End at 00:00 is minute 1440 on the plan, midnight of the following date.
    val local = day.atStartOfDay().plusMinutes(minute.toLong())
    return if (ReportingTime.candidates(local, zone).isEmpty()) SkippedTimeProblem else null
}

@Composable
private fun PlannedTimeFields(
    start: Int, end: Int, label: DayClockLabel?, day: LocalDate, zone: ZoneId,
    enabled: Boolean, onChange: (Int, Int) -> Unit,
) {
    // null when closed; true while choosing the start, false while choosing the end.
    var pickingStart by remember { mutableStateOf<Boolean?>(null) }
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        SheetValueField("Start", hhmm(start) + label?.startMark.orEmpty(), { pickingStart = true }, Modifier.weight(1f), enabled, contentDescription = "Start time")
        SheetValueField("End", hhmm(end) + label?.endMark.orEmpty(), { pickingStart = false }, Modifier.weight(1f), enabled, contentDescription = "End time")
    }
    pickingStart?.let { isStart ->
        PlannedTimePicker(isStart, start, end, day, zone, onChange) { pickingStart = null }
    }
}

@Composable
private fun PlannedTimePicker(
    isStart: Boolean, start: Int, end: Int, day: LocalDate, zone: ZoneId,
    onChange: (Int, Int) -> Unit, dismiss: () -> Unit,
) {
    // The end of day is stored as 1440 and chosen as 00:00.
    fun endMinute(time: LocalTime) = (time.hour * 60 + time.minute).let { if (it == 0) 1440 else it }
    val at = if (isStart) start.coerceIn(0, 1439) else end % 1440
    TimeboxTimePicker(
        kicker = if (isStart) "Planned · Start" else "Planned · End",
        initial = LocalTime.of(at / 60, at % 60),
        lane = Lane.Planned,
        subtitle = if (isStart) "Ends ${hhmm(end)}" else "Starts ${hhmm(start)}",
        meta = { time ->
            val length = if (isStart) end - (time.hour * 60 + time.minute) else endMinute(time) - start
            if (length > 0) elapsedDuration(length.toLong()) else null
        },
        problem = { plannedTimeProblem(day, zone, if (isStart) it.hour * 60 + it.minute else endMinute(it)) },
        chips = if (isStart) emptyList() else plannedEndChips(start),
        onConfirm = { time ->
            dismiss()
            if (isStart) onChange(time.hour * 60 + time.minute, end) else onChange(start, endMinute(time))
        },
        onDismiss = dismiss,
    )
}

/** Common lengths after [start], as end times that still fall within the day. */
internal fun plannedEndChips(start: Int): List<TimeChip> = listOf(30, 45, 60, 90, 120).mapNotNull { length ->
    (start + length).takeIf { it <= 1440 }?.let { TimeChip(shortDuration(length.toLong()), LocalTime.of(it / 60 % 24, it % 60)) }
}

/** Recorded time that belongs to this plan, as related cards, and the action that records it. */
@Composable
private fun PlannedRecordingCards(
    block: TimeBlock,
    day: Day?,
    now: Instant,
    timesEdited: Boolean,
    saving: Boolean,
    error: String?,
    onRecord: () -> Unit,
    onOpenActual: (Int) -> Unit,
) {
    val zone = ZoneId.of(day?.timezone ?: "UTC")
    val recording = plannedRecordingState(block, day, now)
    fun clockLabel(start: Instant?, end: Instant?): DayClockLabel? {
        if (start == null || end == null || end <= start) return null
        return ExactInterval(start, end).label(zone, day?.date).takeIf { it.explanation != null }
    }
    fun linkedLabel(id: Int): DayClockLabel? {
        val actual = day?.actualBlocks?.find { it.actualBlock.id == id }?.actualBlock ?: return null
        return clockLabel(actual.startAt, actual.endAt ?: now)
    }
    val requestedRange = clockLabel(block.planStartAt, block.planEndAt?.let { minOf(it, now) })?.range
        ?: "${hhmm(recording.requestedStartMinute)} – ${hhmm(recording.requestedEndMinute)}"
    val requestedDuration = elapsedDuration(recording.requestedDurationMinutes ?: (recording.requestedEndMinute - recording.requestedStartMinute).toLong().coerceAtLeast(0))
    when (recording.kind) {
        PlannedRecordingKind.AlreadyRecorded -> {
            val linked = recording.matching!!
            val showRange = recording.underway || timesEdited
            val label = linkedLabel(linked.id)
            RelatedCard(
                lane = Lane.Actual,
                caption = "Already recorded · no update needed",
                trailing = if (showRange) elapsedDuration((label?.minutes ?: (linked.endMinute - linked.startMinute)).toLong()) else null,
                title = if (showRange) label?.range ?: "${hhmm(linked.startMinute)} – ${hhmm(linked.endMinute)}" else null,
            ) {
                CardLink("Open actual", Lane.Actual, { onOpenActual(linked.id) })
            }
        }
        PlannedRecordingKind.Override -> {
            val linked = recording.override!!
            val label = linkedLabel(linked.id)
            RelatedCard(
                lane = Lane.Actual,
                caption = "Recorded during this plan · times differ",
                trailing = elapsedDuration((label?.minutes ?: (linked.endMinute - linked.startMinute)).toLong()),
                title = label?.range ?: "${hhmm(linked.startMinute)} – ${hhmm(linked.endMinute)}",
                text = if (recording.available) "Plan times: $requestedRange ($requestedDuration)." else "Available after this block starts.",
            ) {
                CardLink("Open actual", Lane.Actual, { onOpenActual(linked.id) })
                SheetOutlinedButton("Replace with plan times…", onRecord, enabled = !saving && recording.available, compact = true)
            }
        }
        PlannedRecordingKind.Record -> {
            val linkedActuals = day?.actualBlocks.orEmpty().map { it.actualBlock }.filter { it.id in block.actualBlockIds }
            linkedActuals.forEach { actual ->
                val id = actual.id
                RelatedCard(
                    lane = Lane.Actual,
                    caption = "Linked Actual · times may differ from this plan",
                    trailing = elapsedDuration(Duration.between(actual.startAt, actual.endAt ?: now).toMinutes().coerceAtLeast(0)),
                    title = formatActualRange(actual, zone),
                ) { CardLink("Open actual", Lane.Actual, { onOpenActual(id) }) }
            }
            if (block.googleCalendar != null && !recording.available) {
                Text(
                    "Record Actual time after the event starts.",
                    Modifier.fillMaxWidth().clip(TimeboxShapes.card).background(TimeboxTheme.colors.low)
                        .padding(horizontal = 8.dp, vertical = 14.dp),
                    style = TimeboxTheme.type.label, textAlign = TextAlign.Center,
                )
            } else {
                RelatedCard(
                    lane = Lane.Actual,
                    caption = if (!recording.available) "Available after this block starts."
                        else if (linkedActuals.isNotEmpty()) "Record again from this plan" else "Record from this plan",
                    trailing = requestedDuration,
                    title = requestedRange,
                ) {
                    SheetOutlinedButton(
                        if (recording.underway) "Record Actual until now" else "Record Actual as planned",
                        onRecord, enabled = !saving && recording.available, compact = true,
                    )
                }
            }
        }
    }
    error?.let { Text(it, color = TimeboxTheme.colors.error, style = TimeboxTheme.type.bodySmall) }
}

private fun formatActualRange(actual: ActualBlock, zone: ZoneId): String {
    val start = actual.startAt.atZone(zone)
    val end = actual.endAt?.atZone(zone)
    val clock = DateTimeFormatter.ofPattern("HH:mm")
    val dateTime = DateTimeFormatter.ofPattern("d MMM HH:mm")
    val format = if (end != null && start.toLocalDate() == end.toLocalDate()) clock else dateTime
    return "${format.format(start)}${start.occurrenceMark()} – ${end?.let { format.format(it) + it.occurrenceMark() } ?: "Now"}"
}
