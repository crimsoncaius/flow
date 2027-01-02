package com.timebox.android.ui.chronicle

import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.assertIsOn
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextInput
import com.timebox.android.data.remote.ActivitySnapshotDto
import com.timebox.android.ui.day.ActivityComparison
import com.timebox.android.ui.day.UntrackedGap
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.swipeUp
import com.timebox.android.ui.theme.TimeboxTheme
import java.time.LocalDate
import java.time.ZoneOffset
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class AppActivityScreenTest {
    @get:Rule val compose = createComposeRule()

    private val date = LocalDate.of(2026, 12, 23)
    private val start = date.atTime(14, 35).toInstant(ZoneOffset.UTC).toEpochMilli()
    private val session = AppSession("maps", start, start + 600_000)
    private val timebox = AppSession("com.timebox.android", start - 60_000, start)
    private val settings = AppSession("com.android.settings", session.endMillis, session.endMillis + 60_000)
    private val report = UsageReport(
        date, ZoneOffset.UTC, mapOf(date to usageForDay(date, ZoneOffset.UTC, listOf(timebox, session, settings), true)),
        mapOf("maps" to AppIdentity("Maps", null)),
    )

    @Test fun excludedAppsRetainSelectionsAcrossSearchUntilSaved() {
        var result: Set<String>? = null
        val choices = listOf(AppChoice("clock", "Clock"), AppChoice("maps", "Maps"))
        compose.setContent {
            TimeboxTheme {
                ExcludedAppsPicker(choices, setOf("clock"), false, false, { error("Unexpected cancellation") }) {
                    result = it
                }
            }
        }
        compose.onNodeWithText("Clock").assertIsOn()
        compose.onNode(hasSetTextAction()).performTextInput("MAP")
        compose.onNodeWithText("Clock").assertDoesNotExist()
        compose.onNodeWithText("Maps").assertIsOff().performClick()
        compose.runOnIdle { assertNull(result) }
        compose.onNodeWithText("Save").performClick()
        compose.runOnIdle { assertEquals(setOf("clock", "maps"), result) }
    }

    @Test fun clearingExcludedAppsCanBeCancelledOrSaved() {
        var cancelled = false
        var result: Set<String>? = null
        val showing = mutableStateOf(true)
        compose.setContent {
            TimeboxTheme {
                if (showing.value) ExcludedAppsPicker(listOf(AppChoice("maps", "Maps")), setOf("maps"), false, false,
                    onCancel = { cancelled = true; showing.value = false }, onSave = { result = it })
            }
        }
        compose.onNodeWithText("Clear all").performClick()
        compose.onNodeWithText("Maps").assertIsOff()
        compose.onNodeWithText("Cancel").performClick()
        compose.runOnIdle { assertTrue(cancelled); assertNull(result); showing.value = true }
        compose.onNodeWithText("Maps").assertIsOn().performClick()
        compose.onNodeWithText("Save").performClick()
        compose.runOnIdle { assertEquals(emptySet<String>(), result) }
    }

    @Test fun browsingAppRankingsDoesNotOpenThePlanner() {
        val tab = mutableStateOf(UsageTab.Overview)
        var app: String? = null
        compose.setContent {
            TimeboxTheme {
                UsageContent(report, tab.value, emptyMap(), { app = it },
                    { _, _ -> error("Unexpected Day link") }, { tab.value = UsageTab.Apps }, {}, {})
            }
        }
        compose.onNodeWithText("APP USAGE").assertIsDisplayed()
        compose.onNodeWithText("Most used").assertIsDisplayed()
        compose.onNodeWithText("All apps").performClick()
        compose.onNodeWithText("Sessions").performClick()
        compose.onNodeWithText("1 session").assertIsDisplayed()
        compose.onNodeWithText("Maps").performClick()
        compose.runOnIdle { assertEquals("maps", app) }
    }

    @Test fun savedSummaryShowsOtherAppsWithoutUnreliableHourlyBreakdown() {
        val saved = report.copy(week = mapOf(date to UsageTotals(emptyList(), mapOf("maps" to session.durationMillis))))
        compose.setContent {
            TimeboxTheme {
                UsageContent(saved, UsageTab.Overview, emptyMap(), {}, { _, _ -> }, {}, {}, {})
            }
        }
        compose.onNodeWithText("This saved summary only has daily totals for other apps.").assertIsDisplayed()
        compose.onNodeWithText("Maps").assertIsDisplayed()
    }

    @Test fun groupedTimelineKeepsEachSessionLinkedToItsOwnMinute() {
        val sessions = listOf(
            AppSession("maps", start, start + 60_000),
            AppSession("clock", start + 60_000, start + 120_000),
        )
        val grouped = report.copy(
            week = mapOf(date to usageForDay(date, ZoneOffset.UTC, sessions, true)),
            identities = report.identities + ("clock" to AppIdentity("Clock", null)),
        )
        val visits = mutableListOf<Pair<Int, Boolean>>()
        compose.setContent {
            TimeboxTheme {
                UsageContent(grouped, UsageTab.Timeline, emptyMap(), {},
                    { minute, review -> visits.add(minute to review) }, {}, {}, {})
            }
        }
        compose.onNodeWithText("View 2 sessions").assertDoesNotExist()
        compose.onNodeWithTag("appActivity.timeline.block.$start").assertIsDisplayed().performClick()
        compose.onNodeWithText("View 2 sessions").performClick()
        compose.onNodeWithText("14:35:00–14:36:00").assertIsDisplayed()
        compose.onNodeWithText("14:36:00–14:37:00").performClick()
        compose.runOnIdle { assertTrue(visits.isEmpty()) }
        compose.onNodeWithText("Compare with Actual").performClick()
        compose.runOnIdle { assertEquals(listOf(876 to false), visits) }
    }

    @Test fun nearbyTinyChecksRemainIndividuallyReachable() {
        val checks = listOf(
            AppSession("maps", start, start + 15_000),
            AppSession("maps", start + 180_000, start + 195_000),
        )
        val data = report.copy(week = mapOf(date to usageForDay(date, ZoneOffset.UTC, checks, true)))
        val visits = mutableListOf<Int>()
        compose.setContent {
            TimeboxTheme {
                UsageContent(data, UsageTab.Timeline, emptyMap(), {}, { minute, _ -> visits.add(minute) }, {}, {}, {})
            }
        }
        compose.onNodeWithContentDescription("2 nearby blocks", substring = true).performClick()
        compose.onNodeWithText("Nearby activity").assertIsDisplayed()
        compose.onNodeWithText("14:35:00–14:35:15").performClick()
        compose.onNodeWithText("14:35:00–14:35:15").assertIsDisplayed()
        compose.onNodeWithText("Compare with Actual").performClick()
        compose.runOnIdle { assertEquals(listOf(875), visits) }
    }

    @Test fun chronologicalTimelineOpensAtLatestAndScrollsBackToEarlierSessions() {
        val earlier = session.copy(startMillis = start - 10 * 3600_000, endMillis = start - 9 * 3600_000)
        val data = report.copy(week = mapOf(date to usageForDay(date, ZoneOffset.UTC, listOf(session, earlier), true)))
        compose.setContent {
            TimeboxTheme { UsageContent(data, UsageTab.Timeline, emptyMap(), {}, { _, _ -> }, {}, {}, {}) }
        }
        val latest = compose.onNodeWithTag("appActivity.timeline.block.$start")
        val first = compose.onNodeWithTag("appActivity.timeline.block.${earlier.startMillis}")
        latest.assertIsDisplayed()
        assertTrue(first.getUnclippedBoundsInRoot().top < latest.getUnclippedBoundsInRoot().top)
        first.performScrollTo().assertIsDisplayed().performClick()
        compose.onNodeWithText("Compare with Actual").assertIsDisplayed()
    }

    @Test fun comparisonPinchScalesBothLanesTogetherAndStillScrolls() {
        val snapshot = ActivitySnapshotDto(cursor = 1, serverAt = "2026-12-23T15:00:00Z",
            reportingTimezone = "UTC", current = null, records = emptyList())
        compose.setContent {
            TimeboxTheme { ActivityComparison(snapshot, report, 875, false, date, date) {} }
        }
        val viewport = compose.onNodeWithTag("appActivity.comparison")
        fun bounds(lane: String) = compose.onNodeWithTag("day-lane-$lane").getUnclippedBoundsInRoot()
        val before = bounds("actual")
        viewport.performTouchInput {
            down(0, center - Offset(0f, 50f))
            down(1, center + Offset(0f, 50f))
            moveTo(0, center - Offset(0f, 100f))
            moveTo(1, center + Offset(0f, 100f))
            up(0)
            up(1)
        }
        val after = bounds("actual")
        assertTrue(after.bottom - after.top > before.bottom - before.top)
        assertEquals(after.top, bounds("apps").top)
        assertEquals(after.bottom, bounds("apps").bottom)
        viewport.performTouchInput { swipeUp() }
        assertTrue(bounds("actual").top < after.top)
        assertEquals(bounds("actual").top, bounds("apps").top)
    }

    @Test fun pinchAndAccessibleZoomResizeTheSameSessionWithoutOpeningIt() {
        val halfHour = session.copy(endMillis = start + 1_800_000)
        val data = report.copy(week = mapOf(date to usageForDay(date, ZoneOffset.UTC, listOf(halfHour), true)))
        compose.setContent {
            TimeboxTheme {
                UsageContent(data, UsageTab.Timeline, emptyMap(), {}, { _, _ -> error("Unexpected Day link") }, {}, {}, {})
            }
        }
        val block = compose.onNodeWithTag("appActivity.timeline.block.$start")
        fun height() = block.getUnclippedBoundsInRoot().let { (it.bottom - it.top).value }
        val initial = height()
        compose.onNodeWithTag("appActivity.timeline").performTouchInput {
            down(0, Offset(100f, 110f))
            down(1, Offset(100f, 190f))
            moveTo(0, Offset(100f, 70f))
            moveTo(1, Offset(100f, 230f))
            up(0)
            up(1)
        }
        assertTrue(height() > initial)
        compose.onNodeWithText("Compare with Actual").assertDoesNotExist()
        compose.onNodeWithText("Zoom").performClick()
        compose.onNodeWithTag("appActivity.timeline.zoomSlider")
            .performSemanticsAction(SemanticsActions.SetProgress) { it(3f) }
        assertEquals(3f * initial, height(), 1f)
        compose.onNodeWithText("Reset zoom").performClick()
        assertEquals(initial, height(), 1f)
    }

    @Test fun sessionPreviewAndGapReviewAreDistinctDayActions() {
        val visits = mutableListOf<Pair<Int, Boolean>>()
        compose.setContent {
            TimeboxTheme {
                UsageContent(report, UsageTab.Timeline, mapOf(session to listOf(UntrackedGap(870, 900))),
                    {}, { minute, review -> visits.add(minute to review) }, {}, {}, {})
            }
        }
        compose.onNodeWithTag("appActivity.timeline.block.$start").performClick()
        compose.onNodeWithText("14:35:00–14:45:00").assertIsDisplayed()
        compose.runOnIdle { assertTrue(visits.isEmpty()) }
        compose.onNodeWithText("Compare with Actual").performClick()
        compose.onNodeWithTag("appActivity.timeline.block.$start").performClick()
        compose.onNodeWithText("Review").performClick()
        compose.runOnIdle { assertEquals(listOf(875 to false, 875 to true), visits) }
    }
}
