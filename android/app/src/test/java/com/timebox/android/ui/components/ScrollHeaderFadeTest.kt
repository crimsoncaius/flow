package com.timebox.android.ui.components

import org.junit.Assert.assertEquals
import org.junit.Test

class ScrollHeaderFadeTest {
    @Test fun fadeRampsUpAndStaysVisibleAcrossRowBoundaries() {
        assertEquals(0f, headerFadeAlpha(0, 0, 48f), 0f)
        assertEquals(0.5f, headerFadeAlpha(0, 24, 48f), 0f)
        assertEquals(1f, headerFadeAlpha(0, 72, 48f), 0f)
        assertEquals(1f, headerFadeAlpha(1, 0, 48f), 0f)
    }

    @Test fun conversationFadeIncludesTrailingPaddingAndClearsAtLatestReply() {
        assertEquals(1f, footerFadeAlpha(510, 20, 500, 24f), 0f)
        assertEquals(0.5f, footerFadeAlpha(492, 20, 500, 24f), 0f)
        assertEquals(0f, footerFadeAlpha(480, 20, 500, 24f), 0f)
    }
}
