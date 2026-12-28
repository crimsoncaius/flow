package com.timebox.android.data.remote

import com.timebox.android.data.CalendarBlock
import com.timebox.android.data.CalendarDay
import com.timebox.android.data.CalendarSnapshot
import com.timebox.android.data.CalendarTracker
import com.timebox.android.data.CalendarTrackerDay
import com.timebox.android.data.CalendarTrackerKind
import kotlinx.serialization.Serializable
import java.time.LocalDate

@Serializable
data class CalendarDto(
    val today: String,
    val start: String,
    val end: String,
    val days: List<CalendarDayDto>,
    val trackers: List<CalendarTrackerDto>,
) {
    internal fun toModel() = CalendarSnapshot(
        today = LocalDate.parse(today),
        start = LocalDate.parse(start),
        end = LocalDate.parse(end),
        days = days.map { CalendarDay(LocalDate.parse(it.date), it.planned, it.actual, it.completed) }
            .associateBy(CalendarDay::date),
        trackers = trackers.map {
            CalendarTracker(it.id, it.kind, it.name, it.cadence, it.days.mapKeys { entry -> LocalDate.parse(entry.key) })
        },
    )
}

@Serializable
data class CalendarDayDto(
    val date: String,
    val planned: List<CalendarBlock>,
    val actual: List<CalendarBlock>,
    val completed: List<String>,
)

@Serializable
data class CalendarTrackerDto(
    val id: String,
    val kind: CalendarTrackerKind,
    val name: String,
    val cadence: String,
    val days: Map<String, CalendarTrackerDay>,
)
