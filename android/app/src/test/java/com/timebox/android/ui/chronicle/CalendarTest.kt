package com.timebox.android.ui.chronicle

import com.timebox.android.data.ActivityStorage
import com.timebox.android.data.CalendarTrackerKind
import com.timebox.android.data.CalendarView
import com.timebox.android.data.TimeboxRepository
import com.timebox.android.data.remote.ApiFactory
import com.timebox.android.data.remote.CalendarDayDto
import com.timebox.android.data.remote.CalendarDto
import com.timebox.android.data.remote.CalendarTrackerDto
import com.timebox.android.data.remote.TimeboxApi
import org.junit.Assert.*
import org.junit.After
import org.junit.Before
import org.junit.Test
import java.time.LocalDate
import java.lang.reflect.Proxy
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain

@OptIn(ExperimentalCoroutinesApi::class)
class CalendarTest {
    private val dispatcher = StandardTestDispatcher()
    private val today = LocalDate.parse("2026-12-16")
    private val requests = mutableListOf<Pair<String?, String>>()
    private var fail = false
    private var trackers = listOf(tracker("Read"), tracker("Run"), tracker("Walk"))
    private val api = Proxy.newProxyInstance(TimeboxApi::class.java.classLoader, arrayOf(TimeboxApi::class.java)) { _, method, args ->
        check(method.name == "calendar")
        val date = args!![0] as String?
        val view = args[1] as String
        requests += date to view
        if (fail) throw java.io.IOException("Offline")
        val mode = CalendarView.entries.single { it.query == view }
        val start = mode.start(date?.let(LocalDate::parse) ?: today)
        val end = mode.shift(start, 1).minusDays(1)
        val rows = if (today in start..end) listOf(CalendarDayDto(today.toString(), emptyList(), emptyList(), listOf("Read"))) else emptyList()
        CalendarDto(today.toString(), start.toString(), end.toString(), rows, trackers)
    } as TimeboxApi

    @Before fun before() = Dispatchers.setMain(dispatcher)
    @After fun after() = Dispatchers.resetMain()

    @Test fun `selected date and layers carry into a future week with one read per period`() = runTest(dispatcher) {
        val model = model()
        model.open()
        advanceUntilIdle()
        assertEquals(listOf(null to "month"), requests)
        assertEquals(today, model.state.value.calendar.date)

        val picked = today.plusDays(2)
        model.calendarAction(CalendarAction.SelectDay(picked))
        model.calendarAction(CalendarAction.ToggleLayer(CalendarLayer.Actual))
        advanceUntilIdle()
        assertEquals(1, requests.size)

        model.calendarAction(CalendarAction.Show(CalendarView.Week))
        advanceUntilIdle()
        assertEquals(picked, model.state.value.calendar.date)
        assertEquals(LocalDate.parse("2026-12-14"), model.state.value.calendar.snapshot?.start)
        assertFalse(CalendarLayer.Actual in model.state.value.calendar.layers)
        model.calendarAction(CalendarAction.Move(1))
        advanceUntilIdle()
        assertEquals(picked.plusWeeks(1), model.state.value.calendar.date)
        model.calendarAction(CalendarAction.Today)
        advanceUntilIdle()
        assertEquals(today, model.state.value.calendar.date)
        assertEquals(listOf(null to "month", "2026-12-18" to "week", "2026-12-25" to "week", "2026-12-16" to "week"), requests)
    }

    @Test fun `failed refresh keeps saved day data and future navigation clears the old period`() = runTest(dispatcher) {
        val model = model()
        model.open()
        advanceUntilIdle()
        fail = true
        model.load()
        advanceUntilIdle()
        assertEquals(listOf("Read"), model.state.value.calendar.snapshot?.days?.get(today)?.completed)
        assertNotNull(model.state.value.calendar.error)

        fail = false
        model.load()
        assertTrue(model.state.value.calendar.loading)
        assertNotNull(model.state.value.calendar.snapshot)
        advanceUntilIdle()
        model.calendarAction(CalendarAction.Move(1))
        assertNull(model.state.value.calendar.snapshot)
        advanceUntilIdle()
        assertTrue(model.state.value.calendar.snapshot!!.days.isEmpty())
        assertNull(model.state.value.calendar.error)
    }

    @Test fun `an empty habit selection survives reopening and a new account seeds its own choices`() = runTest(dispatcher) {
        val alice = MemoryTrackerStorage()
        val bob = MemoryTrackerStorage()
        val model = model(alice)
        model.open()
        advanceUntilIdle()
        assertEquals(setOf("Read", "Run"), model.state.value.calendar.selected)
        model.calendarAction(CalendarAction.SetTrackers(CalendarTrackerKind.Habit, listOf("Read", "Run"), false))
        advanceUntilIdle()
        trackers = trackers + tracker("Design", CalendarTrackerKind.Goal)
        val reopened = model(alice)
        reopened.open()
        advanceUntilIdle()
        assertEquals(setOf("Design"), reopened.state.value.calendar.selected)
        val other = model(bob)
        other.open()
        advanceUntilIdle()
        assertEquals(setOf("Read", "Run", "Design"), other.state.value.calendar.selected)
    }

    @Test fun `calendar response keeps partial habit counts and exact contribution ids`() {
        val json = """
            {
              "today":"2026-12-16","start":"2026-12-14","end":"2026-12-20",
              "days":[{"date":"2026-12-16","planned":[],"actual":[
                {"id":32,"name":"Design","start_minute":480.5,"end_minute":540.0,"minutes":59.5,"goal_ids":["goal:1","goal:2"]}
              ],"completed":["Read"]}],
              "trackers":[{"id":"habit:4","kind":"habit","name":"Read","cadence":"Weekly","days":{
                "2026-12-14":{"state":"met","count":2,"minutes":0.0,"summary":"2 / 3 sessions","progress":0.667},
                "2026-12-15":{"state":"missed","count":1,"minutes":0.0,"summary":"1 / 3 sessions","progress":0.333},
                "2026-12-16":{"state":"open","count":1,"minutes":0.0,"summary":"1 / 3 sessions","progress":0.333}
              }}]
            }
        """.trimIndent()
        val result = ApiFactory.json.decodeFromString<CalendarDto>(json).toModel()
        val block = result.days.getValue(today).actual.single()
        assertEquals(480.5, block.startMinute, 0.0)
        assertEquals(59.5, block.minutes, 0.0)
        assertEquals(setOf("goal:1", "goal:2"), block.goalIds)
        val tracker = result.trackers.single()
        assertEquals("Completed · 2 sessions", trackerDescription(tracker, today.minusDays(2)))
        assertEquals("Missed · 1 session", trackerDescription(tracker, today.minusDays(1)))
        assertEquals("Open · 1 session", trackerDescription(tracker, today))
        assertEquals("Inactive", trackerDescription(tracker, today.plusDays(1)))
        assertEquals("1 / 3 sessions", tracker.days.getValue(today).summary)
    }

    private fun model(storage: ActivityStorage? = null) =
        ChronicleViewModel(TimeboxRepository(api, dispatcher), storage, dispatcher)

    private fun tracker(id: String, kind: CalendarTrackerKind = CalendarTrackerKind.Habit) =
        CalendarTrackerDto(id, kind, id, "Weekly", emptyMap())

    private class MemoryTrackerStorage : ActivityStorage {
        private var saved: String? = null
        override fun load() = saved
        override fun save(value: String) { saved = value }
    }
}
