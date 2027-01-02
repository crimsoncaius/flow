package com.timebox.android.ui.assistant

import android.Manifest
import androidx.compose.runtime.CompositionLocalProvider
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.LifecycleRegistry
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.timebox.android.VoiceResult
import androidx.compose.material3.Button
import androidx.compose.material3.Text
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test

class VoiceStartTest {
    @get:Rule val compose = createComposeRule()

    @Test fun homeDuringFinalTranscriptionSendsOnlyTheConfirmedRecordingOnce() {
        lateinit var speech: AssistantSpeech
        val owner = object : LifecycleOwner {
            override val lifecycle = LifecycleRegistry(this)
        }
        compose.runOnIdle { owner.lifecycle.currentState = Lifecycle.State.RESUMED }
        compose.setContent {
            CompositionLocalProvider(LocalLifecycleOwner provides owner) { speech = rememberAssistantSpeech(false) }
        }
        compose.runOnIdle {
            val screen = AssistantScreenContext(AssistantPage.day, "2026-12-12")
            val sent = mutableListOf<Pair<String, VoiceSubmission?>>()
            fun listen() = checkNotNull(speech.prepare(screen, null) { text, go -> sent += text to go })
            val unconfirmed = listen()
            owner.lifecycle.currentState = Lifecycle.State.CREATED
            unconfirmed(VoiceResult("Discard"))
            owner.lifecycle.currentState = Lifecycle.State.RESUMED
            val final = listen()
            speech.confirm()
            val go = checkNotNull(speech.command?.submission)
            owner.lifecycle.currentState = Lifecycle.State.CREATED
            assertEquals(false, speech.listening)
            assertEquals(true, speech.finishing)
            final(VoiceResult("Switch to reading"))
            owner.lifecycle.currentState = Lifecycle.State.RESUMED
            final(VoiceResult("Duplicate"))
            assertEquals(listOf("Switch to reading" to go), sent)
        }
    }

    @Test fun grantedMicrophoneStartsOnFirstTapWithoutAnotherPrompt() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        instrumentation.uiAutomation.grantRuntimePermission(
            instrumentation.targetContext.packageName, Manifest.permission.RECORD_AUDIO
        )
        var starts = 0
        compose.setContent {
            val start = rememberVoiceStart(rememberAssistantSpeech(false), enabled = true) { starts++ }
            Button(onClick = start) { Text("Dictate") }
        }
        compose.onNodeWithText("Dictate").performClick()
        compose.runOnIdle { assertEquals(1, starts) }
    }
}
