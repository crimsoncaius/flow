package com.timebox.android.data

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import java.time.LocalDate

enum class CalendarView(val label: String, val query: String) {
    Month("Month", "month"), Week("Week", "week");

    fun start(date: LocalDate): LocalDate = when (this) {
        Month -> date.withDayOfMonth(1)
        Week -> date.minusDays(date.dayOfWeek.value.toLong() - 1)
    }

    fun shift(date: LocalDate, step: Long): LocalDate = when (this) {
        Month -> date.plusMonths(step)
        Week -> date.plusWeeks(step)
    }
}

@Serializable
enum class CalendarTrackerKind(val label: String) {
    @SerialName("habit") Habit("Habits"),
    @SerialName("goal") Goal("Time Goals"),
}

@Serializable
enum class CalendarTrackerStatus {
    @SerialName("met") Met,
    @SerialName("missed") Missed,
    @SerialName("open") Open,
    @SerialName("excused") Excused,
    @SerialName("upcoming") Upcoming,
    @SerialName("none") None,
    @SerialName("recorded") Recorded,
}

@Serializable
data class CalendarBlock(
    val id: Int,
    val name: String,
    @SerialName("start_minute") val startMinute: Double,
    @SerialName("end_minute") val endMinute: Double,
    val minutes: Double,
    @SerialName("goal_ids") val goalIds: Set<String>,
)

data class CalendarDay(
    val date: LocalDate,
    val planned: List<CalendarBlock>,
    val actual: List<CalendarBlock>,
    val completed: List<String>,
)

@Serializable
data class CalendarTrackerDay(
    val state: CalendarTrackerStatus,
    val count: Int,
    val minutes: Double,
    val summary: String,
    val progress: Double?,
)

data class CalendarTracker(
    val id: String,
    val kind: CalendarTrackerKind,
    val name: String,
    val cadence: String,
    val days: Map<LocalDate, CalendarTrackerDay>,
)

data class CalendarSnapshot(
    val today: LocalDate,
    val start: LocalDate,
    val end: LocalDate,
    val days: Map<LocalDate, CalendarDay>,
    val trackers: List<CalendarTracker>,
)
