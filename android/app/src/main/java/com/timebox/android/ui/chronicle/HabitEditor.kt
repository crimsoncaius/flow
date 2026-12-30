package com.timebox.android.ui.chronicle

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material3.HorizontalDivider
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.unit.dp
import com.timebox.android.data.HabitWrite
import com.timebox.android.data.RecurrenceRule
import com.timebox.android.data.RecurringTemplate
import com.timebox.android.data.apiError
import com.timebox.android.data.remote.PatchField
import com.timebox.android.ui.battleplan.RecurrenceEndMode
import com.timebox.android.ui.battleplan.RecurringEditorUiState
import com.timebox.android.ui.battleplan.RoutineRepeatEditor
import com.timebox.android.ui.battleplan.editorDate
import com.timebox.android.ui.battleplan.editorHeight
import com.timebox.android.ui.battleplan.routineDraftSaver
import com.timebox.android.ui.battleplan.routineRuleSummary
import com.timebox.android.ui.battleplan.toRule
import com.timebox.android.ui.battleplan.toEditorState
import com.timebox.android.ui.battleplan.validateRecurrenceDraft
import com.timebox.android.ui.components.EditorFooter
import com.timebox.android.ui.components.SheetRowLink
import com.timebox.android.ui.components.SheetProperty
import com.timebox.android.ui.components.TimeboxDialog
import com.timebox.android.ui.components.SheetPrimary
import com.timebox.android.ui.components.WheelDatePicker
import com.timebox.android.ui.theme.TimeboxTheme
import java.time.LocalDate
import java.util.UUID

internal fun RecurrenceRule.editorState(title: String) = RecurringEditorUiState(
    title = title,
    mode = mode,
    frequency = frequency,
    interval = interval.toString(),
    weekdays = weekdays.toSet(),
    monthDay = (monthDay ?: 1).toString(),
    quotaCount = (quotaCount ?: 1).toString(),
    startDate = startDate.toString(),
    endMode = when {
        endDate != null -> RecurrenceEndMode.EndDate
        cycleLimit != null -> RecurrenceEndMode.CycleLimit
        else -> RecurrenceEndMode.Never
    },
    endDate = endDate?.toString().orEmpty(),
    cycleLimit = cycleLimit?.toString().orEmpty(),
)

private enum class HabitField { Repeat, Date, Link }

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun HabitEditor(session: HabitEditorSession, today: LocalDate, viewModel: HabitsViewModel) {
    val colors = TimeboxTheme.colors
    val original = session.original
    val source = session.source
    val creating = session.id == null
    val expected = remember(session.id, original, source) {
        val inherited = source?.toEditorState(emptyList())?.toRule()?.editorState(source.title)
        original?.rule?.editorState(original.title) ?: inherited?.copy(
            startDate = today.toString(), endMode = RecurrenceEndMode.Never, endDate = "", cycleLimit = "",
        ) ?: RecurringEditorUiState(startDate = today.toString())
    }
    var draft by rememberSaveable(session.id, original, stateSaver = routineDraftSaver(expected)) { mutableStateOf(expected) }
    var linkedId by rememberSaveable(session.id, original) { mutableStateOf(original?.linkedTemplateId ?: source?.id) }
    var linkedTitle by rememberSaveable(session.id, original) { mutableStateOf(original?.linkedTaskTitle ?: source?.title) }
    val creationId = rememberSaveable { UUID.randomUUID().toString() }
    val focus = LocalFocusManager.current
    var field by remember { mutableStateOf<HabitField?>(null) }
    var matching by remember { mutableStateOf<RecurringTemplate?>(null) }
    var archiving by remember { mutableStateOf(false) }

    fun select(choice: HabitField) {
        focus.clearFocus()
        field = choice
    }

    ModalBottomSheet(
        onDismissRequest = viewModel::closeEditor,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.sheet,
    ) {
        Column(Modifier.fillMaxWidth().editorHeight().imePadding()) {
            Text(
                if (creating) "New habit" else "Edit habit",
                Modifier.padding(horizontal = 20.dp, vertical = 6.dp),
                style = TimeboxTheme.type.screenTitle,
                color = colors.on,
            )
            val loaded = creating || original != null
            Column(
                Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState())
                    .padding(horizontal = 20.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                if (session.loading) CircularProgressIndicator()
                if (session.error != null) {
                    Text(session.error, color = colors.error)
                    if (!loaded) TextButton({ viewModel.editHabit(session.id) }) { Text("Retry") }
                }
                if (loaded) {
                    Text("I want to", color = colors.onVariant)
                    Column {
                        BasicTextField(
                            draft.title, { draft = draft.copy(title = it) },
                            modifier = Modifier.fillMaxWidth().semantics { contentDescription = "Habit name" },
                            textStyle = TimeboxTheme.type.screenTitle.copy(color = colors.on),
                            singleLine = true, cursorBrush = SolidColor(colors.planned), enabled = !session.saving,
                            decorationBox = { input ->
                                Box(Modifier.fillMaxWidth().heightIn(min = 56.dp), contentAlignment = Alignment.CenterStart) {
                                    if (draft.title.isEmpty()) {
                                        Text("Read before bed", style = TimeboxTheme.type.screenTitle, color = colors.onVariant)
                                    }
                                    input()
                                }
                            },
                        )
                        HorizontalDivider(color = colors.outlineVariant)
                    }
                    GoalSentenceValue(routineRuleSummary(draft).replace(" per ", " every ").replaceFirstChar { it.lowercase() },
                        "habit-repeat", "Change how often", !session.saving) { select(HabitField.Repeat) }
                    Text("starting", color = colors.onVariant)
                    GoalSentenceValue(if (draft.startDate == today.toString()) "Today" else editorDate(draft.startDate),
                        "habit-start", "Change start date", !session.saving) { select(HabitField.Date) }
                    if (linkedTitle == null) TextButton({ select(HabitField.Link) }, enabled = !session.saving) {
                        Text("Link a task", color = colors.onVariant)
                    } else SheetProperty("Linked task", linkedTitle.orEmpty(), enabled = !session.saving,
                        onClick = { select(HabitField.Link) })
                    if (linkedId != null) TextButton({ linkedId = null; linkedTitle = null }, enabled = !session.saving) {
                        Text("Unlink task")
                    }
                    if (!creating) TextButton({ archiving = true }, enabled = !session.saving) {
                        Text("Archive habit", color = colors.onVariant)
                    }
                }
            }
            EditorFooter(
                viewModel::closeEditor, session.saving, if (!loaded) null else if (creating) "Create habit" else "Save habit",
                enabled = validateRecurrenceDraft(draft, true) == null && draft.title.trim().length <= 500,
            ) {
                val rule = draft.toRule() ?: return@EditorFooter
                val link = when {
                    linkedId == original?.linkedTemplateId -> PatchField.Absent
                    linkedId == null -> PatchField.Null
                    else -> PatchField.of(checkNotNull(linkedId))
                }
                viewModel.saveHabit(HabitWrite(draft.title.trim(), rule, link, creationId.takeIf { creating }))
            }
        }
    }
    when (field) {
        HabitField.Repeat -> RoutineRepeatEditor(draft, creating = true, onDismiss = { field = null },
            onSave = { draft = it; field = null }, forHabit = true)
        HabitField.Date -> WheelDatePicker("Start date", LocalDate.parse(draft.startDate),
            onDismiss = { field = null }, onConfirm = { draft = draft.copy(startDate = it.toString()); field = null }, today = today)
        HabitField.Link -> HabitTaskPicker(
            viewModel = viewModel,
            dismiss = { field = null },
            choose = { task ->
                field = null
                if (routineRuleSummary(draft) == routineRuleSummary(task.toEditorState(emptyList()))) {
                    linkedId = task.id
                    linkedTitle = task.title
                } else matching = task
            },
        )
        null -> Unit
    }
    matching?.let { task ->
        TimeboxDialog(
            title = "Different schedules",
            body = scheduleMismatch(routineRuleSummary(draft), routineRuleSummary(task.toEditorState(emptyList()))),
            onDismiss = { matching = null },
            dismissLabel = "Cancel",
            primary = SheetPrimary.Action("Link anyway") {
                linkedId = task.id
                linkedTitle = task.title
                matching = null
            },
        )
    }
    if (archiving) TimeboxDialog(
        title = "Archive this habit?",
        body = "Its history and linked task will be kept.",
        onDismiss = { archiving = false },
        primary = SheetPrimary.Action("Archive habit") { archiving = false; viewModel.archiveHabit() },
    )
}

internal fun scheduleMismatch(habitCadence: String, taskCadence: String): String =
    "Habit · $habitCadence\nTask · $taskCadence\n\nBoth schedules stay the same. Completing a task counts toward the habit. A habit checkoff completes one task or session when it is due."

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun HabitTaskPicker(viewModel: HabitsViewModel, dismiss: () -> Unit, choose: (RecurringTemplate) -> Unit) {
    val colors = TimeboxTheme.colors
    var result by remember { mutableStateOf<Result<List<RecurringTemplate>>?>(null) }
    var attempt by remember { mutableIntStateOf(0) }
    LaunchedEffect(attempt) { result = viewModel.linkableSeries() }
    ModalBottomSheet(
        onDismissRequest = dismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.sheet,
    ) {
        Column(Modifier.fillMaxWidth().editorHeight().verticalScroll(rememberScrollState()).padding(20.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text("Link a task", style = TimeboxTheme.type.screenTitle)
            val choice = result
            when {
                choice == null -> CircularProgressIndicator()
                choice.isFailure -> {
                    Text(choice.exceptionOrNull()!!.apiError.message, color = colors.error)
                    TextButton({ attempt++ }) { Text("Retry") }
                }
                else -> {
                    val series = choice.getOrThrow()
                    if (series.isEmpty()) Text("No unlinked recurring tasks")
                    series.forEach { task -> SheetRowLink(task.title, { choose(task) }, detail = task.cadence) }
                }
            }
            TextButton(dismiss) { Text("Cancel") }
        }
    }
}
