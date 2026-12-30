package com.timebox.android.ui.components

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.width
import androidx.compose.runtime.CompositionLocalProvider
import com.timebox.android.ui.assistant.LocalInbox
import com.timebox.android.ui.assistant.NotificationInbox
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.unit.dp
import com.timebox.android.ui.AppRoutes
import com.timebox.android.ui.theme.TimeboxTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test

class ChromeTest {
    @get:Rule val compose = createComposeRule()

    @Test
    fun notificationsCloseMoreWithoutSwitchingDestinations() {
        val calls = mutableListOf<String>()
        val inbox = NotificationInbox().apply { open = { calls.add("open") } }
        compose.setContent {
            TimeboxTheme {
                CompositionLocalProvider(LocalInbox provides inbox) {
                    NavigationDirectory(AppRoutes.DayPattern, { calls.add(it) }, onClose = { calls.add("close") })
                }
            }
        }
        val notifications = compose.onNodeWithText("Notifications")
        val day = compose.onNodeWithText("Day").getUnclippedBoundsInRoot()
        val row = notifications.getUnclippedBoundsInRoot()
        assertEquals(day.bottom - day.top, row.bottom - row.top)
        assertEquals(day.top, row.bottom)
        notifications.performClick()
        compose.runOnIdle {
            assertEquals(listOf("close", "open"), calls)
            inbox.enabled = false
        }
        compose.onNodeWithText("Notifications").assertDoesNotExist()
    }

    @Test fun headerArrowReturnsToItsNavigationSource() {
        var returned = false
        compose.setContent { TimeboxTheme {
            androidx.compose.runtime.CompositionLocalProvider(LocalScreenBack provides { returned = true }) {
                TimeboxTopBar("Tasks")
            }
        } }
        compose.onNodeWithText("Tasks").assertIsDisplayed()
        compose.onNodeWithText("Daily work", ignoreCase = true).assertDoesNotExist()
        compose.onNodeWithContentDescription("Back").assertIsDisplayed().performClick()
        compose.runOnIdle { assertEquals(true, returned) }
    }

    @Test fun everyDestinationIsDirectlyReachableAtNarrowWidth() {
        var selected: String? = null
        compose.setContent {
            TimeboxTheme {
                Box(Modifier.width(320.dp)) {
                    NavigationDirectory(AppRoutes.DayPattern, { selected = it }, layout = NavigationLayout.decode(null, workoutsEnabled = true))
                }
            }
        }
        navigationDestinations.forEach { destination ->
            compose.onNodeWithText(destination.label).performScrollTo().assertIsDisplayed().performClick()
            compose.runOnIdle { assertEquals(destination.route, selected) }
        }
        compose.onNodeWithText("Pinned").assertDoesNotExist()
        compose.onNodeWithContentDescription("Customize").assertIsDisplayed()
        compose.onNodeWithContentDescription("Close navigation").assertDoesNotExist()
    }
}
