package com.timebox.android.ui.day

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ActivityStatusTest {
    @Test fun connectingHidesStaleRetryButKeepsUnsentWorkVisible() {
        assertEquals("progress", statusMarkKind(flags(hasSnapshot = false)))
        val failed = flags(offline = true, error = "Offline")
        assertTrue(statusShowsRetry(failed))
        val retry = failed.copy(refreshing = true)
        assertEquals("progress", statusMarkKind(retry))
        assertFalse(statusShowsRetry(retry))
        val pending = retry.copy(pending = true)
        assertEquals("chip", statusMarkKind(pending))
        assertEquals("Unsynced", compactStatusLabel(pending))
        assertFalse(statusShowsRetry(pending))
    }

    @Test fun loadedDayMovesRefreshAndActionableRetryOnly() {
        assertNull(daySyncMark(false, true, flags(hasSnapshot = false)))
        assertNull(daySyncMark(true, false, flags()))
        assertEquals(DaySyncMark.Refreshing, daySyncMark(true, true, null))
        assertEquals(DaySyncMark.Refreshing, daySyncMark(true, false, flags().copy(refreshing = true)))
        assertEquals(DaySyncMark.Retry, daySyncMark(true, true, flags(error = "Offline")))
        assertNull(daySyncMark(true, false, flags(pending = true, busy = true)))
        assertNull(daySyncMark(true, false, flags(pending = true).copy(refreshing = true)))
    }

    private fun flags(
        offline: Boolean = false,
        pending: Boolean = false,
        busy: Boolean = false,
        hasSnapshot: Boolean = true,
        error: String? = null,
    ) = StatusFlags(offline, pending, busy, hasSnapshot, error)

    @Test
    fun compactSavingReplacesConfirmationAndKeepsOffline() {
        assertEquals("Saving…", compactStatusLabel(flags(busy = true)))
        assertEquals("Offline · Saving…", compactStatusLabel(flags(offline = true, busy = true)))
    }

    @Test
    fun healthySyncedDrawsNothingAndAttentionIsAChip() {
        assertNull(statusMarkKind(flags()))
        assertEquals("chip", statusMarkKind(flags(pending = true)))
        assertEquals("chip", statusMarkKind(flags(busy = true)))
    }

    @Test
    fun storageOrConnectionFailureLooksLikeUnsyncedWithRetry() {
        val failed = flags(pending = true, error = "Activity storage failed: Storage full")
        assertEquals("Unsynced", compactStatusLabel(failed))
        assertTrue(statusShowsRetry(failed))
        assertEquals("Unsynced", compactStatusLabel(flags(error = "Connection lost")))
        assertTrue(statusShowsRetry(flags(error = "Connection lost")))
        assertFalse(statusShowsRetry(flags(offline = true)))
    }
}
