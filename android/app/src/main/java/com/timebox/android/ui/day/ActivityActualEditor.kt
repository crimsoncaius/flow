package com.timebox.android.ui.day

import com.timebox.android.ui.components.HelperText
import com.timebox.android.ui.elapsedDuration

import com.timebox.android.data.parseActivityInstant
import com.timebox.android.data.TaskType
import com.timebox.android.data.toModel

import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp
import com.timebox.android.ui.plannerActivityRepository
import com.timebox.android.ui.rememberRepository
import com.timebox.android.data.ActivityRepository
import com.timebox.android.data.ActivityUiState
import com.timebox.android.data.remote.ActivityKind
import com.timebox.android.data.remote.ActualBlockDto
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import com.timebox.android.data.Lane
import com.timebox.android.ui.components.CardLink
import com.timebox.android.ui.components.LinkedTaskRow
import com.timebox.android.ui.components.RelatedCard
import com.timebox.android.ui.components.SheetField
import com.timebox.android.ui.components.SheetPrimary
import com.timebox.android.ui.components.SheetSecondary
import com.timebox.android.ui.components.SheetTextField
import com.timebox.android.ui.components.DialogTone
import com.timebox.android.ui.components.TimeboxDialog
import com.timebox.android.ui.components.TimeboxSheet
import com.timebox.android.ui.hhmm
import com.timebox.android.ui.theme.TimeboxShapes
import com.timebox.android.ui.theme.TimeboxTheme
import java.time.Duration
import java.time.LocalDateTime
import java.time.format.DateTimeFormatter
import java.time.ZoneId

internal class ActualBlockEdit(
    val record: ActualBlockDto?,
    val zone: ZoneId,
    val initialStart: ActivityTimeValue,
    val initialEnd: ActivityTimeValue,
    initialType: Int?,
) {
    var start by mutableStateOf(initialStart)
    var end by mutableStateOf(initialEnd)
    var name by mutableStateOf(record?.name.orEmpty())
    var note by mutableStateOf(record?.note.orEmpty())
    var pendingPath by mutableStateOf<String?>(null)
    var type by mutableStateOf(initialType)
    var saving by mutableStateOf(false)
    var error by mutableStateOf<String?>(null)
    var typeQuery by mutableStateOf("")

    fun changed(draftType: Int?) = start != initialStart || end != initialEnd ||
        name != record?.name.orEmpty() || note != record?.note.orEmpty() ||
        type != (record?.taskTypeId ?: draftType) || pendingPath != null

    fun span(): ColumnSpan {
        fun minute(value: ActivityTimeValue): Int {
            val time = LocalDateTime.parse(value.local)
            return columnMinute(time.toLocalDate(), time.hour * 60 + time.minute)
        }
        return ColumnSpan(minute(start), minute(end))
    }

    fun changeSpan(span: ColumnSpan) {
        val (nextStart, nextEnd) = shiftedTimes(span)
        start = nextStart
        end = nextEnd
        error = null
    }

    fun interval(span: ColumnSpan? = null): ExactInterval {
        val (from, to) = if (span == null) start to end else shiftedTimes(span)
        val a = from.resolve(zone)
        val b = to.resolve(zone)
        require(b > a) { "End must be after start." }
        return ExactInterval(a, b)
    }

    private fun shiftedTimes(span: ColumnSpan): Pair<ActivityTimeValue, ActivityTimeValue> {
        val previous = span()
        val moved = span.start - previous.start == span.end - previous.end
        fun edge(value: ActivityTimeValue, before: Int, after: Int): ActivityTimeValue {
            if (before == after) return value
            if (moved) {
                val shifted = runCatching { value.resolve(zone).plusSeconds((after - before) * 60L) }.getOrNull()
                if (shifted != null && columnMinute(shifted, zone) == after) {
                    return ActivityTimeValue.from(shifted, zone)
                }
            }
            return ActivityTimeValue(columnDateTime(after).toString())
        }
        return edge(start, previous.start, span.start) to edge(end, previous.end, span.end)
    }
}

@Composable
internal fun rememberActualBlockEdit(state: DayUiState, snapshot: ActivityUiState): ActualBlockEdit {
    val recordId = state.selectedBlock?.actualBlockId ?: state.selected?.id
    val record = snapshot.snapshot?.records?.find { it.id == recordId }
    val zone = ZoneId.of(snapshot.snapshot?.reportingTimezone ?: state.sheetDay?.timezone ?: "UTC")
    return remember(state.selected, state.draft?.date, state.draft?.fromAppActivity, record?.id, zone) {
        val start = record?.let { ActivityTimeValue.from(parseActivityInstant(it.startAt), zone) }
            ?: ActivityTimeValue(state.sheetDate.atStartOfDay().plusMinutes(state.sheetStart.toLong()).toString())
        val end = record?.endAt?.let { ActivityTimeValue.from(parseActivityInstant(it), zone) }
            ?: ActivityTimeValue(state.sheetDate.atStartOfDay().plusMinutes(state.sheetEnd.toLong()).toString())
        ActualBlockEdit(record, zone, start, end, record?.taskTypeId ?: state.draft?.taskTypeId)
    }
}

/** Actual-specific fields in the existing Day block sheet. */
@Composable
internal fun ActivityActualEditor(state: DayUiState, onDismiss: () -> Unit,
                         repository: ActivityRepository = plannerActivityRepository(),
                         onOpenLinkedTask: (Int) -> Unit = {},
                         onOpenPlanned: (Int) -> Unit = {},
                         draft: ActualBlockEdit? = null,
                         onOpenTimeline: (() -> Unit)? = null,
                         onOpenDetails: (() -> Unit)? = null,
                         onDockHeight: (androidx.compose.ui.unit.Dp) -> Unit = {},
                         timelinePreview: ColumnSpan? = null) {
    val snapshot by repository.state.collectAsState()
    val edit = draft ?: rememberActualBlockEdit(state, snapshot)
    val actual = snapshot.snapshot?.records?.find { it.id == edit.record?.id }
    val openedRunning = remember(state.selected?.id) { actual != null && actual.endAt == null }
    if (openedRunning) {
        var notes by remember(repository, state.selected?.id) { mutableStateOf<ActualBlockDto?>(null) }
        val original = notes
        if (original != null) CurrentActivityNotesSheet(original, repository) { notes = null }
        else if (actual != null) RunningActualSheet(actual, repository, onDismiss, onOpenLinkedTask) { notes = actual }
        else LaunchedEffect(Unit) { onDismiss() }
        return
    }
    val zone = edit.zone
    val start = edit.start
    val end = edit.end
    val name = edit.name
    val note = edit.note
    val pendingPath = edit.pendingPath
    val type = edit.type
    val saving = edit.saving
    val error = edit.error
    var deleting by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val typeRepository = rememberRepository()
    var createdTypes by remember { mutableStateOf(emptyList<TaskType>()) }
    val typeQuery = edit.typeQuery
    val taskTypes = (snapshot.snapshot?.taskTypes.orEmpty().map { it.toModel() } + createdTypes).distinctBy { it.id }
    val createType: (String) -> Unit = { path ->
        if (!saving) scope.launch {
            edit.saving = true
            edit.error = null
            try {
                val created = typeRepository.createTaskType(path).getOrThrow()
                createdTypes = createdTypes + created
                edit.type = created.id
                edit.typeQuery = created.name
                repository.refresh()
            } catch (cause: kotlinx.coroutines.CancellationException) {
                throw cause
            } catch (cause: Exception) {
                edit.error = cause.message ?: "Could not create Task Type."
            } finally {
                edit.saving = false
            }
        }
    }
    val colors = TimeboxTheme.colors
    val save: () -> Unit = {
        scope.launch {
            edit.saving = true
            edit.error = null
            try {
                val (a, b) = edit.interval()
                val saved = withContext(Dispatchers.IO) {
                    repository.correct(if (actual == null) ActivityKind.Add else ActivityKind.Edit,
                        actual?.id, a.toString(), b.toString(), type, name.trim().ifBlank { null },
                        note.ifBlank { null }, taskId = actual?.taskId ?: state.draft?.taskId,
                        clearName = name.isBlank(), clearNote = note.isBlank(), taskTypePath = pendingPath)
                }
                if (saved) onDismiss() else edit.error = repository.state.value.error
            } catch (cause: kotlinx.coroutines.CancellationException) {
                throw cause
            } catch (cause: Exception) {
                edit.error = cause.message
            } finally {
                edit.saving = false
            }
        }
    }
    val interval = runCatching { edit.interval() }
    val changed = edit.changed(state.draft?.taskTypeId)
    val readout = timelineReadout(edit.span(), state.sheetDate, interval.getOrNull()?.label(zone, state.sheetDate))
    val exactFields: @Composable () -> Unit = {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Box(Modifier.weight(1f)) { ActivityTimeField("Start", start, zone, compact = true, actual = true, enabled = !saving, onChange = { edit.start = it }) }
            Box(Modifier.weight(1f)) { ActivityTimeField("End", end, zone, compact = true, actual = true, enabled = !saving, onChange = { edit.end = it }) }
        }
    }
    val dock = if (onOpenDetails != null || onOpenTimeline != null) {
        val linkedId = actual?.taskId ?: state.draft?.taskId
        val linked = actual?.task?.title ?: actual?.pendingTaskTitle
            ?: linkedId?.let { id -> state.readyTasks.find { it.id == id }?.title ?: "Task" }
        TimelineDock(
            name.takeIf { linked == null }, { edit.name = it.take(500) },
            readout = timelinePreview?.let { span ->
                val label = runCatching { edit.interval(span) }.getOrNull()?.label(zone, state.sheetDate)
                timelineReadout(span, state.sheetDate, label)
            } ?: readout,
            creating = actual == null, dragging = timelinePreview != null,
            expand = onOpenDetails, collapse = onOpenTimeline,
            onHeight = onDockHeight,
            problem = error ?: interval.exceptionOrNull()?.message, linkedTask = linked,
            editTime = { from, dismiss ->
                ActivityTimeField(if (from) "Start" else "End", if (from) start else end, zone,
                    actual = true, enabled = !saving, onPickerDismiss = dismiss) {
                    edit.error = null
                    if (from) edit.start = it else edit.end = it
                }
            },
        )
    } else null
    if (actual == null) {
        LogTimeForm(
            start = start, end = end, zone = zone, taskTypes = taskTypes, selectedTypeId = type,
            query = typeQuery, name = name, note = note, saving = saving, error = error,
            onStart = { edit.start = it }, onEnd = { edit.end = it },
            onQuery = { if (!saving) edit.typeQuery = it },
            onChooseType = { if (!saving) { edit.pendingPath = null; edit.type = it.id; edit.typeQuery = it.name } },
            pendingPath = pendingPath, onCreateType = { edit.pendingPath = it; edit.type = null; edit.typeQuery = it }, onName = { edit.name = it.take(500) }, onNote = { edit.note = it },
            onSave = save, onDismiss = onDismiss,
            changed = changed, dock = dock,
            linkedTaskId = state.draft?.taskId,
            fromAppActivity = state.draft?.fromAppActivity == true,
        )
        return
    }
    if (actual.endAt == null) {
        TimeboxSheet(
            lane = Lane.Actual, kicker = "Actual block", title = "Current Activity",
            onDismiss = onDismiss, secondary = SheetSecondary.Cancel,
            primary = SheetPrimary.Disabled("Use Switch or Stop"),
        ) { HelperText("Use Switch or Stop above the Day timeline to correct the Current Activity.") }
        return
    }
    val startAt = parseActivityInstant(actual.startAt)
    val endAt = parseActivityInstant(actual.endAt)
    val localStart = startAt.atZone(zone)
    val localEnd = endAt.atZone(zone)
    val clock = DateTimeFormatter.ofPattern("HH:mm")
    val dateTime = DateTimeFormatter.ofPattern("d MMM HH:mm")
    val format = if (localStart.toLocalDate() == localEnd.toLocalDate()) clock else dateTime
    val range = "${format.format(localStart)}${localStart.occurrenceMark()} – ${format.format(localEnd)}${localEnd.occurrenceMark()}"
    BlockEditorSheet(
        dock = dock, lane = Lane.Actual,
        kicker = sheetKicker("Actual block", state.sheetDate, state.date),
        title = range.takeIf { onOpenTimeline == null },
        meta = if (onOpenTimeline == null) elapsedDuration(Duration.between(startAt, endAt).toMinutes()) else null,
        onDismiss = onDismiss,
        busy = saving,
        confirmDiscard = changed,
        secondary = SheetSecondary.DeleteBlock { deleting = true },
        primary = when {
            saving -> SheetPrimary.Disabled("Saving…")
            !changed -> SheetPrimary.Disabled("Save")
            else -> SheetPrimary.Action("Save", save)
        },
    ) {
        com.timebox.android.ui.workouts.WorkoutLink(actual.id, onDismiss)
        ExactInterval(startAt, endAt).label(zone).explanation?.let { HelperText(it) }
        if (dock == null) exactFields()
        if (onOpenTimeline != null) interval.exceptionOrNull()?.let { HelperText(it.message ?: "Choose a valid time range.") }
        val plan = actual.plannedBlockId?.let { planId ->
            state.sheetDay?.blocks?.firstOrNull { it.lane == Lane.Planned && it.id == planId }
        }
        plan?.let {
            val startMinute = localStart.hour * 60 + localStart.minute
            val endMinute = localEnd.hour * 60 + localEnd.minute
            val timesMatch = if (it.planStartAt != null && it.planEndAt != null)
                startAt == it.planStartAt && endAt == it.planEndAt
            else startMinute == it.startMinute && endMinute == it.endMinute
            RelatedCard(
                lane = Lane.Planned,
                caption = if (timesMatch) "From this plan · already recorded" else "From this plan · times differ",
                trailing = if (timesMatch) null else elapsedDuration(it.durationMinutes.toLong()),
                title = if (timesMatch) null else "${hhmm(it.startMinute)} – ${hhmm(it.endMinute)}",
            ) { CardLink("Open planned block", Lane.Planned, { onOpenPlanned(it.id) }) }
        }
        if (dock == null && actual.taskId == null) SheetTextField(name, { edit.name = it.take(500) }, "Name", placeholder = "Add a name", enabled = !saving, fieldModifier = Modifier.testTag("actual-name-input"))
        TaskTypePicker(
            rowLabel = "Task Type",
            recommendationName = name, recommendationLinkedTaskName = actual.task?.title, recommendationEnabled = !saving && actual.plannedBlockId == null,
            taskTypes = taskTypes,
            query = typeQuery,
            onQueryChange = { if (!saving) edit.typeQuery = it },
            selectedTypeId = type,
            onChoose = { if (!saving) { edit.type = it.id; edit.typeQuery = it.name } },
            onCreate = createType,
        )
        BlockNoteField(note, { edit.note = it }, enabled = !saving, lines = 2)
        actual.task?.let { task ->
            SheetField("Task") {
                LinkedTaskRow(task.title + if (task.status == "completed") "  ✓" else "",
                    if (task.status == "completed") "Completed" else "",
                    onOpen = { onOpenLinkedTask(task.id) }, lane = Lane.Actual, enabled = !saving)
            }
        }
        error?.let { Text(it, color = colors.error, style = TimeboxTheme.type.bodySmall) }
    }

    if (deleting) TimeboxDialog(
        lane = Lane.Actual,
        kicker = "Actual block",
        title = "Delete actual block $range?",
        body = "This time will be unrecorded. Adjacent activities stay unchanged.",
        onDismiss = { deleting = false },
        tone = DialogTone.Destructive,
        busy = saving,
        primary = SheetPrimary.Action("Delete block") {
            scope.launch {
                edit.saving = true
                try {
                    if (withContext(Dispatchers.IO) { repository.correct(ActivityKind.Delete, actual.id) }) onDismiss()
                    else edit.error = repository.state.value.error
                } catch (cause: kotlinx.coroutines.CancellationException) {
                    throw cause
                } catch (cause: Exception) {
                    edit.error = cause.message
                } finally {
                    edit.saving = false
                    deleting = false
                }
            }
        },
    )
}
