package com.timebox.android.ui.assistant

import com.timebox.android.NativeVoice
import com.timebox.android.VoiceResult
import com.timebox.android.transcriptionFailed
import com.timebox.android.settingsChanged
import org.junit.Assert.*
import org.junit.Test

class AmbientVoiceCommandTest {
    private val sent = mutableListOf<String>()
    private val command = AmbientVoiceCommand { text, _ -> sent += text }
    private val result = VoiceResult("Open Habits")

    @Test fun homeWhileFinishingKeepsOriginalConfirmationUntilOneFinalResult() {
        val go = VoiceSubmission()
        command.confirm(go)
        command.confirm()
        assertTrue(command.continuesInBackground)
        assertEquals(go, command.submission)
        command.complete(result)
        command.complete(result)
        assertEquals(listOf(result.text), sent)
        assertFalse(command.continuesInBackground)
        assertFalse(AmbientVoiceCommand { _, _ -> }.continuesInBackground)
    }

    @Test fun repeatedSilencePreservesFinalWordsAndReplacesInterimWords() {
        val parts = AmbientSegments()
        parts.append(NativeVoice("Move lunch"))
        repeat(8) { parts.append(null) }
        assertEquals("Move lunch to two", parts.preview("to two"))
        parts.append(NativeVoice("to three"))
        assertTrue(sent.isEmpty())
        command.confirm()
        command.complete(parts.result())
        assertEquals(listOf("Move lunch to three"), sent)
    }

    @Test fun naturalEndOfSpeechWaitsForConfirmation() {
        assertNull(command.complete(result))
        assertEquals(result.text, command.transcript)
        assertTrue(sent.isEmpty())
        command.confirm()
        command.confirm()
        assertEquals(listOf(result.text), sent)
    }

    @Test fun confirmDuringRecordingWaitsForOneFinalTranscript() {
        command.confirm()
        assertTrue(command.confirmed)
        assertTrue(sent.isEmpty())
        command.complete(result)
        command.complete(VoiceResult("Open Settings"))
        assertEquals(listOf(result.text), sent)
    }

    @Test fun cancelDiscardsStagedTextAndIgnoresLateResults() {
        command.complete(result)
        command.cancel()
        command.confirm()
        assertNull(command.transcript)
        val finishing = AmbientVoiceCommand { text, _ -> sent += text }
        finishing.confirm()
        finishing.cancel()
        finishing.complete(result)
        assertTrue(sent.isEmpty())
    }

    @Test fun confirmationCannotOverrideRecognitionErrorsOrConflicts() {
        for (invalid in listOf(transcriptionFailed, settingsChanged, VoiceResult(" "),
            VoiceResult("Stop tracking", conflict = "Did you mean start or stop?"))) {
            val capture = AmbientVoiceCommand { text, _ -> sent += text }
            capture.confirm()
            assertNotNull(capture.complete(invalid))
            capture.complete(result)
            assertNull(capture.transcript)
        }
        assertTrue(sent.isEmpty())
    }
}
