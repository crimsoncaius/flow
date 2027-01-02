package com.timebox.android.ui.chronicle

import androidx.compose.material3.Text
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import com.timebox.android.data.CalendarBlock
import com.timebox.android.data.CalendarDay
import com.timebox.android.data.CalendarSnapshot
import com.timebox.android.data.CalendarTracker
import com.timebox.android.data.CalendarTrackerKind
import com.timebox.android.data.CalendarView
import com.timebox.android.ui.theme.TimeboxTheme
import com.timebox.android.data.TimeboxRepository
import com.timebox.android.data.remote.CalendarDto
import com.timebox.android.data.remote.TimeboxApi
import com.timebox.android.data.remote.TrendNodeDto
import com.timebox.android.data.remote.TrendsDto
import androidx.compose.runtime.collectAsState
import java.lang.reflect.Proxy
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import java.time.LocalDate

class ChronicleScreenTest {
    @get:Rule val compose = createComposeRule()
    private val today = LocalDate.parse("2026-08-25")
    private val older = today.minusDays(1)
    private val data = CalendarDay(
        older,
        listOf(CalendarBlock(1, "Prepare notes", 420.0, 510.0, 90.0, emptySet())),
        listOf(CalendarBlock(2, "Evening walk", 1080.0, 1140.0, 60.0, emptySet())),
        listOf("Read"),
    )

    @Test fun monthSelectsDayBeforeOpeningFullDay() {
        var opened: LocalDate? = null
        showChronicle(onOpenDay = { opened = it })

        compose.onNodeWithTag("calendar-day-$older").performClick().assertIsSelected()
        compose.onNode(hasText("1h 30m")).assertExists()
        compose.onNodeWithText("✓  Read").performScrollTo().assertIsDisplayed()
        compose.runOnIdle { assertEquals(null, opened) }

        compose.onNodeWithText("Open Day", substring = true).performScrollTo().performClick()
        compose.runOnIdle { assertEquals(older, opened) }
    }

    @Test fun weekKeepsDateAndLayersThenAllowsFutureNavigation() {
        showChronicle()
        compose.onNodeWithTag("calendar-day-$older").performClick()
        compose.onNodeWithContentDescription("Display settings").performClick()
        CalendarLayer.entries.forEach { layer ->
            val row = compose.onNode(hasText(layer.label) and hasAnyAncestor(isDialog()))
            row.assertIsOn().performClick().assertIsOff()
            if (layer != CalendarLayer.Actual) row.performClick().assertIsOn()
        }
        compose.onNodeWithText("Done").performClick()
        compose.onNodeWithText("Week").performClick().assertIsSelected()
        compose.onNodeWithTag("calendar-week").assertExists()
        compose.onNodeWithTag("calendar-day-$older").assertIsSelected()
        compose.onNodeWithContentDescription("Display settings").performClick()
        compose.onNode(hasText("Actual") and hasAnyAncestor(isDialog())).assertIsOff()
        compose.onNodeWithText("Done").performClick()
        compose.onNodeWithContentDescription("Next week").performClick()
        compose.onNodeWithTag("calendar-day-${older.plusWeeks(1)}").assertIsSelected()
    }

    @Test fun swipingMonthAdvancesOnePeriodIntoTheFuture() {
        showChronicle()
        compose.onNodeWithTag("calendar-month").performTouchInput { swipeLeft() }
        compose.onNodeWithText("September 2026").assertIsDisplayed()
        compose.onNodeWithTag("calendar-day-${today.plusMonths(1)}").assertIsSelected()
    }

    @Test fun chooserSearchesAndUpdatesTheSharedSelection() {
        showChronicle()
        compose.onNodeWithContentDescription("Choose Habits").performScrollTo().performClick()
        compose.onNodeWithText("Show on Calendar").assertIsDisplayed()
        compose.onNodeWithTag("calendar-tracker-search").performTextInput("Walk")
        compose.onNodeWithText("Select matches").performClick()
        compose.onNodeWithText("1 of 2 selected").assertExists()
        compose.onNodeWithText("Done").performClick()
        compose.onNodeWithText("Walk outside").performScrollTo().assertIsDisplayed()
    }

    @Test fun trendsViewShowsItsContentsWithoutCalendarControls() {
        showChronicle(view = ChronicleView.Trends)
        compose.onNodeWithText("Recorded time content").assertIsDisplayed()
        compose.onNodeWithTag("calendar-month").assertDoesNotExist()
    }

    @Test
    fun directTimeKeepsItsParentPathInTheHighlight() {
        val days = mapOf("2026-09-18" to 1800.0)
        val both = mapOf("2026-09-18" to 3600.0)
        val fiction = TrendNodeDto("home/reading/fiction", "fiction", 1800.0, 1800.0, days, days)
        val reading = TrendNodeDto("home/reading", "reading", 3600.0, 1800.0, both, days, listOf(fiction))
        val home = TrendNodeDto("home", "home", 3600.0, 0.0, both, emptyMap(), listOf(reading))
        val api = Proxy.newProxyInstance(TimeboxApi::class.java.classLoader, arrayOf(TimeboxApi::class.java)) { _, method, _ ->
            when (method.name) {
                "trends" -> TrendsDto("2026-09-14", "2026-09-20", "2026-09-19", "UTC", "2026-09-19T05:00:00Z", 3600.0, listOf(home))
                "calendar" -> CalendarDto("2026-09-19", "2026-09-01", "2026-09-30", emptyList(), emptyList())
                else -> error("Unexpected ${method.name}")
            }
        } as TimeboxApi
        val viewModel = ChronicleViewModel(TimeboxRepository(api))
        compose.setContent {
            val state by viewModel.state.collectAsState()
            TimeboxTheme(darkTheme = false) { TrendsScreen(state, viewModel, {}, {}) }
        }
        compose.runOnIdle { viewModel.selectView(ChronicleView.Trends) }
        compose.waitUntil(5_000) { viewModel.state.value.trends != null }
        compose.onNodeWithText("App Activity").assertDoesNotExist()
        compose.onNodeWithText("home").performClick()
        compose.onNodeWithText("reading").performClick()
        compose.onNodeWithText("(direct)").performClick()
        compose.runOnIdle { assertEquals("Directly under home/reading", viewModel.state.value.highlightedType) }
    }

    private fun showChronicle(
        view: ChronicleView = ChronicleView.Calendar,
        onOpenDay: (LocalDate) -> Unit = {},
    ) {
        val trackers = listOf(
            CalendarTracker("read", CalendarTrackerKind.Habit, "Read", "Daily", emptyMap()),
            CalendarTracker("walk", CalendarTrackerKind.Habit, "Walk outside", "Weekly", emptyMap()),
        )
        var calendar by mutableStateOf(
            CalendarUiState(
                date = today,
                snapshot = CalendarSnapshot(today, today.withDayOfMonth(1), LocalDate.parse("2026-08-31"),
                    mapOf(older to data), trackers),
                trackers = trackers,
                trackerSelection = mapOf(CalendarTrackerKind.Habit to emptySet()),
                loading = false,
            )
        )
        compose.setContent {
            TimeboxTheme(darkTheme = false) {
                ChronicleScreen(
                    state = ChronicleUiState(view = view, today = today, calendar = calendar),
                    onCalendarAction = { action ->
                        val date = calendar.date ?: today
                        calendar = when (action) {
                            is CalendarAction.SelectDay -> calendar.copy(date = action.date)
                            is CalendarAction.Show -> calendar.copy(view = action.view)
                            is CalendarAction.ToggleLayer -> calendar.copy(layers = calendar.layers.toggle(action.layer))
                            is CalendarAction.Move -> calendar.copy(date = calendar.view.shift(date, action.step))
                            is CalendarAction.SetTrackers -> calendar.copy(trackerSelection = mapOf(action.kind to action.ids.toSet()))
                            else -> calendar
                        }
                    },
                    onSelectView = {},
                    onClearHighlights = {},
                    onOpenDay = onOpenDay,
                    onRetry = {},
                    trendsContent = { Text("Recorded time content") },
                )
            }
        }
    }
}
