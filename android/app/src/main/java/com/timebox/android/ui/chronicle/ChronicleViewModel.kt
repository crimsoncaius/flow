package com.timebox.android.ui.chronicle

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.timebox.android.data.ActivityStorage
import com.timebox.android.data.CalendarTrackerKind
import com.timebox.android.data.CalendarView
import com.timebox.android.data.TimeboxRepository
import com.timebox.android.data.apiError
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import java.time.LocalDate
import com.timebox.android.data.remote.TrendsDto
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import kotlinx.coroutines.ensureActive

enum class ChronicleView(val label: String) { Calendar("Calendar"), Trends("Trends"), Habits("Habits"), TimeGoals("Time Goals") }

internal fun canAdvanceTrendRange(report: TrendsDto, period: String): Boolean {
    val start = LocalDate.parse(report.start)
    val next = when (period) {
        "day" -> start.plusDays(1)
        "week" -> start.plusWeeks(1)
        "month" -> start.plusMonths(1)
        else -> return false
    }
    return !next.isAfter(LocalDate.parse(report.today))
}

private fun customRangeError(state: ChronicleUiState): String? {
    if (state.period != "custom") return null
    val start = state.customStart ?: return "Choose a start and end date."
    val end = state.customEnd ?: return "Choose a start and end date."
    if (start.isAfter(end)) return "Start date must be on or before end date."
    if (start.isAfter(state.today) || end.isAfter(state.today)) return "Choose dates on or before Today in the Reporting Time Zone."
    return null
}

data class ChronicleUiState(
    val view: ChronicleView = ChronicleView.Calendar,
    val calendar: CalendarUiState = CalendarUiState(),
    val today: LocalDate = LocalDate.now(),
    val trends: TrendsDto? = null,
    val trendsLoading: Boolean = false,
    val trendsError: String? = null,
    val customRangeError: String? = null,
    val period: String = "week",
    val anchor: LocalDate? = null,
    val customStart: LocalDate? = null,
    val customEnd: LocalDate? = null,
    val highlightedDays: Map<String, Double> = emptyMap(),
    val highlightedType: String? = null,
    val highlightedRange: TrendHighlightRange? = null,
)

/** The Trends range a Calendar highlight was drilled from. */
data class TrendHighlightRange(val period: String, val start: LocalDate, val end: LocalDate)

data class TrendSelection(
    val period: String,
    val anchor: LocalDate?,
    val customStart: LocalDate?,
    val customEnd: LocalDate?,
) : java.io.Serializable

internal val ChronicleUiState.trendSelection get() = TrendSelection(period, anchor, customStart, customEnd)

class ChronicleViewModel(
    private val repository: TimeboxRepository,
    private val calendarTrackerStorage: ActivityStorage? = null,
    private val ioDispatcher: CoroutineDispatcher = Dispatchers.IO,
) : ViewModel() {

    private val _state = MutableStateFlow(ChronicleUiState())
    val state: StateFlow<ChronicleUiState> = _state.asStateFlow()
    private var trendsJob: Job? = null
    private var calendarJob: Job? = null
    private val selectionWriter = Mutex()
    private var selectionRestored = false
    private var loadingPeriod: Pair<CalendarView, LocalDate?>? = null

    fun open(date: LocalDate? = null) {
        if (date != null) selectCalendarDate(date)
        load()
    }

    fun load() {
        if (_state.value.view == ChronicleView.Trends) {
            loadTrends()
            return
        }
        val selected = _state.value.calendar
        val period = selected.view to selected.date?.let(selected.view::start)
        if (calendarJob?.isActive == true && loadingPeriod == period) return
        calendarJob?.cancel()
        loadingPeriod = period
        updateCalendar { it.copy(loading = it.snapshot == null || it.error != null, error = null) }
        calendarJob = viewModelScope.launch {
            restoreTrackerSelection()
            val response = repository.calendar(selected.date, selected.view)
            ensureActive()
            response.fold(
                onSuccess = { snapshot ->
                    val selection = _state.value.calendar.trackerSelection
                    _state.update { it.copy(today = snapshot.today, calendar = it.calendar.withSnapshot(snapshot)) }
                    if (selection != _state.value.calendar.trackerSelection) persistTrackerSelection()
                },
                onFailure = { error ->
                    updateCalendar { it.copy(loading = false, error = error.apiError.message) }
                },
            )
        }
    }

    fun setToday(today: LocalDate) = _state.update { it.copy(today = today) }

    private fun updateCalendar(update: (CalendarUiState) -> CalendarUiState) {
        _state.update { it.copy(calendar = update(it.calendar)) }
    }

    private fun selectCalendarDate(date: LocalDate, view: CalendarView = _state.value.calendar.view) {
        updateCalendar {
            val samePeriod = view == it.view && it.date?.let(view::start) == view.start(date)
            if (samePeriod) it.copy(date = date)
            else it.copy(date = date, view = view, snapshot = null, loading = true, error = null)
        }
    }

    internal fun calendarAction(action: CalendarAction) {
        val before = _state.value
        val calendar = before.calendar
        val date = calendar.date ?: before.today
        when (action) {
            is CalendarAction.Show -> {
                if (calendar.date == null) updateCalendar { it.copy(view = action.view) }
                else selectCalendarDate(date, action.view)
            }
            is CalendarAction.Move -> selectCalendarDate(calendar.view.shift(date, action.step))
            CalendarAction.Today -> selectCalendarDate(before.today)
            is CalendarAction.SelectDay -> {
                selectCalendarDate(action.date)
                if (action.trackerId != null) updateCalendar { it.copy(focusedId = action.trackerId) }
            }
            is CalendarAction.ToggleLayer -> updateCalendar {
                val visible = action.layer !in it.layers
                val kind = action.layer.kind
                it.copy(
                    layers = it.layers.toggle(action.layer),
                    folded = if (visible && kind != null) it.folded - kind else it.folded,
                    focusedId = it.focusedId.takeUnless { !visible && kind != null && calendar.activeTracker?.kind == kind },
                )
            }
            is CalendarAction.Focus -> updateCalendar { it.copy(focusedId = action.trackerId) }
            is CalendarAction.SetTrackers -> updateCalendar {
                val selected = it.trackerSelection[action.kind].orEmpty()
                val next = if (action.shown) action.ids.toSet() + selected else selected - action.ids.toSet()
                val count = it.trackers.count { tracker -> tracker.kind == action.kind && tracker.id in next }
                it.copy(
                    trackerSelection = it.trackerSelection + (action.kind to next),
                    focusedId = it.focusedId?.takeUnless { id -> !action.shown && id in action.ids },
                    folded = if (action.shown) it.folded - action.kind else it.folded,
                    expanded = if (count <= 3) it.expanded - action.kind else it.expanded,
                )
            }
            is CalendarAction.Fold -> updateCalendar { it.copy(folded = it.folded.toggle(action.kind)) }
            is CalendarAction.Expand -> updateCalendar { it.copy(expanded = it.expanded.toggle(action.kind)) }
        }
        val next = _state.value.calendar
        if (calendar.trackerSelection != next.trackerSelection) persistTrackerSelection()
        val nextPeriod = next.date?.let(next.view::start)
        if (next.view != calendar.view || nextPeriod != null && nextPeriod != calendar.view.start(date)) {
            load()
        }
    }

    private suspend fun restoreTrackerSelection() {
        if (selectionRestored) return
        val storage = calendarTrackerStorage
        val saved = if (storage == null) null else withContext(ioDispatcher) {
            runCatching { storage.load()?.let { Json.decodeFromString<Map<CalendarTrackerKind, Set<String>>>(it) } }.getOrNull()
        }
        if (saved != null) updateCalendar { it.copy(trackerSelection = saved) }
        selectionRestored = true
    }

    private fun persistTrackerSelection() {
        val storage = calendarTrackerStorage ?: return
        viewModelScope.launch {
            selectionWriter.withLock {
                val selection = _state.value.calendar.trackerSelection
                withContext(ioDispatcher) { runCatching { storage.save(Json.encodeToString(selection)) } }
            }
        }
    }

    fun selectView(view: ChronicleView, selection: TrendSelection? = null) {
        _state.update { current ->
            if (view == ChronicleView.Trends && selection != null && selection != current.trendSelection) {
                current.copy(view = view, period = selection.period, anchor = selection.anchor, trends = null,
                    customStart = selection.customStart, customEnd = selection.customEnd)
            } else current.copy(view = view)
        }
        if (view == ChronicleView.Trends) loadTrends()
    }

    fun loadTrends() {
        trendsJob?.cancel()
        val selected = _state.value
        val rangeError = customRangeError(selected)
        if (rangeError != null) {
            _state.update { it.copy(trends = null, trendsLoading = false, trendsError = null, customRangeError = rangeError) }
            return
        }
        _state.update { it.copy(trendsLoading = it.trends == null || it.trendsError != null, trendsError = null, customRangeError = null) }
        trendsJob = viewModelScope.launch {
            val result = repository.trends(selected.period, selected.anchor, selected.customStart, selected.customEnd)
            ensureActive()
            result.fold(onSuccess = { report ->
                _state.update { it.copy(trends = report, today = LocalDate.parse(report.today), trendsLoading = false) }
            }, onFailure = { error ->
                _state.update { it.copy(trendsLoading = false, trendsError = error.apiError.message) }
            })
        }
    }

    fun setPeriod(period: String) {
        _state.update { it.copy(period = period, trends = null,
            customStart = it.customStart ?: it.trends?.start?.let(LocalDate::parse) ?: it.today,
            customEnd = it.customEnd ?: minOf(it.trends?.end?.let(LocalDate::parse) ?: it.today, it.today)) }
        loadTrends()
    }

    fun shiftRange(step: Long) {
        val report = _state.value.trends ?: return
        if (_state.value.period == "custom" || (step > 0 && !canAdvanceTrendRange(report, _state.value.period))) return
        _state.update {
            val base = LocalDate.parse(report.start)
            val anchor = when (it.period) { "day" -> base.plusDays(step); "week" -> base.plusWeeks(step); else -> base.plusMonths(step) }
            it.copy(anchor = anchor, trends = null)
        }
        loadTrends()
    }

    fun currentRange() { _state.update { it.copy(anchor = null, trends = null) }; loadTrends() }

    fun openRange(start: LocalDate, end: LocalDate) {
        _state.update { it.copy(view = ChronicleView.Trends, period = "custom", customStart = start, customEnd = end, trends = null, highlightedDays = emptyMap(), highlightedType = null, highlightedRange = null) }
        loadTrends()
    }

    fun customRange(start: LocalDate, end: LocalDate) {
        _state.update { it.copy(customStart = start, customEnd = end, trends = null) }
        loadTrends()
    }

    fun showContributingDays(path: String, days: Map<String, Double>) {
        val latest = days.keys.maxOrNull()?.let(LocalDate::parse) ?: return
        _state.update {
            val range = it.trends?.let { report -> TrendHighlightRange(it.period, LocalDate.parse(report.start), LocalDate.parse(report.end)) }
            it.copy(view = ChronicleView.Calendar, highlightedDays = days, highlightedType = path, highlightedRange = range)
        }
        selectCalendarDate(latest, CalendarView.Month)
    }

    fun clearHighlights() = _state.update { it.copy(highlightedDays = emptyMap(), highlightedType = null, highlightedRange = null) }

}
