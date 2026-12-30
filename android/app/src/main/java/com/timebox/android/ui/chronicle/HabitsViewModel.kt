package com.timebox.android.ui.chronicle

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.timebox.android.data.HabitsWeek
import com.timebox.android.data.HabitDefinition
import com.timebox.android.data.HabitWrite
import com.timebox.android.data.RecurrenceStatus
import com.timebox.android.data.RecurringTemplate
import com.timebox.android.data.RecurringTemplatePatch
import com.timebox.android.data.TimeboxRepository
import com.timebox.android.data.apiError
import com.timebox.android.data.remote.PatchField
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import java.time.LocalDate

/** A day of one Habit whose tick or untick is still in flight; [itemId] names a Checklist Item Habit. */
data class HabitCellKey(val templateId: Int, val date: LocalDate, val itemId: Int? = null)

data class HabitsUiState(
    val week: HabitsWeek? = null,
    val loading: Boolean = true,
    val error: String? = null,
    val actionError: String? = null,
    val pending: Set<HabitCellKey> = emptySet(),
    val choosingExisting: Boolean = false,
    val candidates: List<RecurringTemplate>? = null,
    val candidatesError: String? = null,
    val hasActiveRoutines: Boolean = false,
    val offline: Boolean = false,
    val backgroundRefresh: Boolean = false,
    val editor: HabitEditorSession? = null,
    val undo: HabitUndo? = null,
)

/** A tick or untick shown on the grid before the server has recorded it. */
data class HabitEditorSession(
    val id: Int? = null,
    val original: HabitDefinition? = null,
    val source: RecurringTemplate? = null,
    val saving: Boolean = false,
    val error: String? = null,
) {
    val loading: Boolean get() = id != null && original == null && error == null
}

data class HabitUndo(val templateId: Int, val token: String)

private class HabitEdit(val key: HabitCellKey, val tick: Boolean)

/**
 * Chronicle's Habits view: one Calendar Week of every Habit's Habit Periods.
 *
 * Ticks show at once: the shown week is the last week the server returned with every
 * unconfirmed edit applied on top. Edits are sent one at a time in tap order; each answer
 * becomes the new base, and a failed edit simply drops out, restoring the cell.
 */
class HabitsViewModel(private val repository: TimeboxRepository) : ViewModel() {

    private val _state = MutableStateFlow(HabitsUiState())
    val state: StateFlow<HabitsUiState> = _state.asStateFlow()
    private var loadJob: Job? = null
    private var editorJob: Job? = null

    private var confirmed: HabitsWeek? = null
    private val edits = mutableListOf<HabitEdit>()
    private val sending = Mutex()
    private var confirmations = 0

    /** Reloads the shown week, or the current week on first open. */
    fun refreshOnEntry() {
        if (loadJob?.isActive != true) refresh()
    }

    fun refresh() = load(_state.value.week?.weekStart)

    fun load(week: LocalDate?) {
        loadJob?.cancel()
        _state.update {
            it.copy(
                loading = true,
                backgroundRefresh = it.week != null && week == it.week.weekStart && !it.offline && it.error == null,
                error = null,
                undo = if (week == it.week?.weekStart) it.undo else null,
            )
        }
        val confirmationsBefore = confirmations
        loadJob = viewModelScope.launch {
            repository.habitsWeek(week).fold(
                onSuccess = { result ->
                    if (confirmations == confirmationsBefore || result.weekStart != confirmed?.weekStart) confirmed = result
                    publish { it.copy(loading = false, error = null, offline = false) }
                },
                onFailure = { e -> _state.update { it.copy(loading = false, error = e.apiError.message, offline = e.apiError.isNetwork) } },
            )
        }
    }

    fun shiftWeek(weeks: Long) {
        val week = _state.value.week ?: return
        val next = week.weekStart.plusWeeks(weeks)
        if (next.isBefore(week.earliestWeekStart) || next.isAfter(currentWeekStart(week)) || _state.value.offline) return
        load(next)
    }

    fun thisWeek() = load(null)

    fun tick(templateId: Int, date: LocalDate) = record(HabitEdit(HabitCellKey(templateId, date), tick = true)) {
        repository.tickHabit(templateId, date)
    }

    fun untick(templateId: Int, date: LocalDate) = record(HabitEdit(HabitCellKey(templateId, date), tick = false)) {
        repository.untickHabit(templateId, date)
    }

    fun tickItem(templateId: Int, itemId: Int, date: LocalDate) =
        record(HabitEdit(HabitCellKey(templateId, date, itemId), tick = true)) {
            repository.tickHabitItem(templateId, itemId, date)
        }

    fun untickItem(templateId: Int, itemId: Int, date: LocalDate) =
        record(HabitEdit(HabitCellKey(templateId, date, itemId), tick = false)) {
            repository.untickHabitItem(templateId, itemId, date)
        }

    private fun record(edit: HabitEdit, action: suspend () -> Result<HabitsWeek>) {
        edits += edit
        publish { it.copy(actionError = null, undo = null) }
        viewModelScope.launch {
            val result = sending.withLock { action() }
            edits.remove(edit)
            result.fold(
                onSuccess = { week ->
                    confirmations++
                    // Keep the week the user is looking at if they moved on meanwhile.
                    if (confirmed == null || confirmed?.weekStart == week.weekStart) confirmed = week
                    publish {
                        val undo = week.undoToken?.let { token -> HabitUndo(edit.key.templateId, token) }
                        it.copy(undo = undo?.takeIf { edits.isEmpty() && confirmed?.weekStart == week.weekStart })
                    }
                },
                onFailure = { e -> publish { it.copy(actionError = e.apiError.message) } },
            )
        }
    }

    private fun publish(change: (HabitsUiState) -> HabitsUiState = { it }) {
        val shown = confirmed?.let { base -> edits.fold(base) { week, edit -> week.withHabitEdit(edit.key, edit.tick) } }
        _state.update { current ->
            change(current).copy(week = shown ?: current.week, pending = edits.mapTo(mutableSetOf()) { it.key })
        }
    }

    fun undo(change: HabitUndo) {
        if (_state.value.undo != change) return
        expireUndo(change)
        viewModelScope.launch {
            val result = sending.withLock { repository.undoHabit(change.templateId, change.token) }
            result.fold(
                onSuccess = { week ->
                    confirmations++
                    if (confirmed?.weekStart == week.weekStart) confirmed = week
                    publish()
                },
                onFailure = { failure -> publish { it.copy(actionError = failure.apiError.message) } },
            )
        }
    }

    fun expireUndo(change: HabitUndo) =
        _state.update { if (it.undo == change) it.copy(undo = null) else it }

    fun editHabit(id: Int? = null) {
        editorJob?.cancel()
        val editor = HabitEditorSession(id = id)
        _state.update { it.copy(editor = editor) }
        if (id == null) return
        editorJob = viewModelScope.launch {
            repository.getHabitDefinition(id).fold(
                onSuccess = { definition -> _state.update { it.copy(editor = editor.copy(original = definition)) } },
                onFailure = { failure -> _state.update { it.copy(editor = editor.copy(error = failure.apiError.message)) } },
            )
        }
    }

    fun editHabitFromTask(series: RecurringTemplate) {
        _state.update { it.copy(editor = HabitEditorSession(source = series), choosingExisting = false) }
    }

    suspend fun habitDefinitions() = repository.listHabitDefinitions()

    fun closeEditor() {
        if (_state.value.editor?.saving == true) return
        editorJob?.cancel()
        _state.update { it.copy(editor = null) }
    }

    fun saveHabit(request: HabitWrite) = writeHabit { repository.saveHabit(it, request).map { Unit } }

    fun archiveHabit() = writeHabit { id -> repository.archiveHabit(checkNotNull(id)) }

    private fun writeHabit(action: suspend (Int?) -> Result<Unit>) {
        val editor = _state.value.editor ?: return
        if (editor.saving || editor.loading) return
        _state.update { it.copy(editor = editor.copy(saving = true, error = null)) }
        viewModelScope.launch {
            action(editor.id).fold(
                onSuccess = {
                    _state.update { it.copy(editor = null) }
                    if (editor.id == null) thisWeek() else refresh()
                },
                onFailure = { failure -> _state.update { it.copy(editor = editor.copy(error = failure.apiError.message)) } },
            )
        }
    }

    suspend fun linkableSeries(): Result<List<RecurringTemplate>> = coroutineScope {
        val paused = async { repository.listRecurringTemplates(RecurrenceStatus.Paused) }
        repository.listRecurringTemplates(RecurrenceStatus.Active).fold(
            onSuccess = { active ->
                paused.await().map { dormant -> (active + dormant).filter { it.habitId == null && !it.trackAsHabit } }
            },
            onFailure = { Result.failure(it) },
        )
    }

    fun dismissActionError() = _state.update { it.copy(actionError = null) }

    fun dismissCandidates() = _state.update { it.copy(choosingExisting = false) }

    fun loadCandidates() {
        _state.update { it.copy(choosingExisting = true, candidates = null, candidatesError = null) }
        viewModelScope.launch {
            repository.listRecurringTemplates(RecurrenceStatus.Active).fold(
                onSuccess = { templates ->
                    _state.update { state -> state.copy(candidates = templates.filter { it.hasHabitCandidate() }, hasActiveRoutines = templates.isNotEmpty()) }
                },
                onFailure = { e -> _state.update { it.copy(candidatesError = e.apiError.message) } },
            )
        }
    }

    /** Tracks one Checklist Item without changing its series or its other items. */
    fun addHabitItem(template: RecurringTemplate, itemId: Int) {
        optIn(template.id, RecurringTemplatePatch(trackChecklistItemId = PatchField.of(itemId)))
    }

    private fun optIn(templateId: Int, patch: RecurringTemplatePatch) {
        viewModelScope.launch {
            repository.patchRecurringTemplate(templateId, patch).fold(
                onSuccess = { refresh() },
                onFailure = { e -> _state.update { it.copy(actionError = e.apiError.message) } },
            )
        }
    }
}

/** A routine offers Add habit something while it or any of its Checklist Items is untracked. */
internal fun RecurringTemplate.hasHabitCandidate(): Boolean =
    (!trackAsHabit && habitId == null) || scheduledChecklistItems.any { !it.trackAsHabit }

internal fun currentWeekStart(week: HabitsWeek): LocalDate =
    week.today.minusDays((week.today.dayOfWeek.value - 1).toLong())
