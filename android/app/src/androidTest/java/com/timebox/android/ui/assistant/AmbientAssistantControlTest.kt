package com.timebox.android.ui.assistant

import android.content.Context
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.core.app.ApplicationProvider
import com.timebox.android.data.AppPreferences
import com.timebox.android.ui.theme.TimeboxTheme
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class AmbientAssistantControlTest {
    @get:Rule val compose = createComposeRule()

    @OptIn(ExperimentalTestApi::class)
    @Test fun multilineDraftWaitsForSendAndPreservesLineBreaks() {
        val sent = mutableListOf<String>()
        compose.setContent { TimeboxTheme {
            AssistantTextDock(enabled = true, onClose = {}, replying = false, onSend = { sent.add(it) })
        } }
        val field = compose.onNode(hasSetTextAction())
        val send = compose.onNodeWithContentDescription("Send")
        field.performTextInput("Plan lunch")
        field.performKeyInput { pressKey(androidx.compose.ui.input.key.Key.Enter) }
        field.performTextInput("Then a walk")
        field.assertTextEquals("Plan lunch\nThen a walk")
        compose.runOnIdle { assertTrue(sent.isEmpty()) }
        send.performClick()
        compose.runOnIdle { assertEquals(listOf("Plan lunch\nThen a walk"), sent) }
    }

    @Test fun modePersistsLocallyForOnlyTheSelectedPlanner() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val alice = AppPreferences(context, accountPartition = "test-alice")
        val bob = AppPreferences(context, accountPartition = "test-bob")
        try {
            assertFalse(alice.ambientTextMode.first())
            alice.setAmbientTextMode(true)
            assertTrue(AppPreferences(context, accountPartition = "test-alice").ambientTextMode.first())
            assertFalse(bob.ambientTextMode.first())
        } finally {
            alice.setAmbientTextMode(false)
        }
        assertFalse(alice.ambientTextMode.first())
    }

    @Test fun onlyReleasingOverTheTargetSwitchesModeWithoutTapping() {
        var taps = 0
        val textMode = mutableStateOf(false)
        val header = mutableStateOf(false)
        compose.setContent { TimeboxTheme {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                AssistantButton(textMode.value, header.value, enabled = true,
                    onTap = { taps++ }, onSwitch = { textMode.value = !textMode.value })
            }
        } }
        val mic = compose.onNodeWithContentDescription("Start voice assistant")
        val keyboard = compose.onNodeWithContentDescription("Open Ambient Assistant")
        compose.onNodeWithTag("assistant.badge.voice", useUnmergedTree = true).assertIsDisplayed()
        compose.onNodeWithTag("assistant.badge.text", useUnmergedTree = true).assertDoesNotExist()
        mic.performTouchInput { longClick() }
        mic.performTouchInput {
            down(center)
            advanceEventTime(700)
            moveBy(Offset(0f, height.toFloat()))
            up()
        }
        mic.performTouchInput {
            down(center)
            advanceEventTime(700)
            moveBy(Offset(0f, -height * 88f / 48))
            up()
        }
        keyboard.assertIsDisplayed()
        compose.onNodeWithTag("assistant.badge.text", useUnmergedTree = true).assertIsDisplayed()
        compose.onNodeWithTag("assistant.badge.voice", useUnmergedTree = true).assertDoesNotExist()
        compose.runOnIdle { header.value = true }
        compose.onNodeWithTag("assistant.badge.text", useUnmergedTree = true).assertDoesNotExist()
        keyboard.performTouchInput {
            down(center)
            advanceEventTime(700)
            moveBy(Offset(0f, height * 88f / 48))
            up()
        }
        mic.assertIsDisplayed()
        compose.runOnIdle { assertEquals(0, taps) }
        mic.performTouchInput { click() }
        compose.runOnIdle { assertEquals(1, taps) }
    }
}
