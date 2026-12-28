package com.timebox.android.ui.chronicle

import com.timebox.android.data.CalendarSnapshot
import com.timebox.android.data.CalendarTracker
import com.timebox.android.data.CalendarTrackerKind
import com.timebox.android.data.CalendarView
import java.time.LocalDate

enum class CalendarLayer(val label: String, val kind: CalendarTrackerKind? = null) {
    Planned("Planned"), Actual("Actual"),
    Habits("Habits", CalendarTrackerKind.Habit), Goals("Time Goals", CalendarTrackerKind.Goal),
}

data class CalendarUiState(
    val view: CalendarView = CalendarView.Month,
    val date: LocalDate? = null,
    val snapshot: CalendarSnapshot? = null,
    val trackers: List<CalendarTracker> = emptyList(),
    internal val trackerSelection: Map<CalendarTrackerKind, Set<String>> = emptyMap(),
    val focusedId: String? = null,
    val loading: Boolean = true,
    val error: String? = null,
    internal val layers: Set<CalendarLayer> = CalendarLayer.entries.toSet(),
    internal val folded: Set<CalendarTrackerKind> = emptySet(),
    internal val expanded: Set<CalendarTrackerKind> = emptySet(),
) {
    internal val selected get() = trackerSelection.values.flatten().toSet()
    internal val showsBlocks get() = CalendarLayer.Planned in layers || CalendarLayer.Actual in layers
    internal val availableTrackers get() = trackers.filter { tracker ->
        tracker.id in selected && layers.any { it.kind == tracker.kind }
    }
    internal val activeTracker get() = availableTrackers.firstOrNull { it.id == focusedId }
    internal val monthTracker get() = activeTracker ?: availableTrackers.firstOrNull().takeUnless { showsBlocks }

    internal fun displayedTrackers(kind: CalendarTrackerKind): List<CalendarTracker> {
        val chosen = availableTrackers.filter { it.kind == kind }
        if (kind in expanded || chosen.size <= 3) return chosen

        val ids = selected.filter { id -> chosen.any { it.id == id } }
        val focus = (if (view == CalendarView.Month) monthTracker else activeTracker)?.id
        val shown = if (focus == null || focus !in ids || focus in ids.take(3)) ids.take(3)
            else listOf(ids[0], focus, ids[2])
        return chosen.filter { it.id in shown }
    }

    internal fun withSnapshot(snapshot: CalendarSnapshot): CalendarUiState = copy(
        date = date ?: snapshot.today,
        snapshot = snapshot,
        trackers = snapshot.trackers,
        trackerSelection = snapshot.trackers.groupBy { it.kind }
            .mapValues { (_, group) -> group.take(2).map { it.id }.toSet() } + trackerSelection,
        loading = false,
        error = null,
    )
}

internal sealed interface CalendarAction {
    data class Show(val view: CalendarView) : CalendarAction
    data class Move(val step: Long) : CalendarAction
    data object Today : CalendarAction
    data class SelectDay(val date: LocalDate, val trackerId: String? = null) : CalendarAction
    data class ToggleLayer(val layer: CalendarLayer) : CalendarAction
    data class Focus(val trackerId: String?) : CalendarAction
    data class SetTrackers(val kind: CalendarTrackerKind, val ids: List<String>, val shown: Boolean) : CalendarAction
    data class Fold(val kind: CalendarTrackerKind) : CalendarAction
    data class Expand(val kind: CalendarTrackerKind) : CalendarAction
}

internal fun <T> Set<T>.toggle(item: T): Set<T> = if (item in this) this - item else this + item
