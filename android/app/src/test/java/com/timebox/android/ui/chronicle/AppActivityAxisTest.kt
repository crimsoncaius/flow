package com.timebox.android.ui.chronicle

import java.time.LocalDate
import java.time.ZoneId
import java.time.ZoneOffset
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AppActivityAxisTest {
    private val date = LocalDate.of(2026, 12, 30)
    private val utc = ZoneOffset.UTC
    private val midnight = date.atStartOfDay(utc).toInstant().toEpochMilli()

    @Test fun renders120And30MinuteBlocksOnOneAscendingAxisWithARealGap() {
        val earlier = session("mail", 15 * 60, 30)
        val later = session("video", 16 * 60, 120)
        val axis = AppActivityAxis(appSessionBlocks(listOf(earlier, later), utc).values.flatten(), 1f)
        val (short, long) = axis.blocks

        assertEquals(later.startMillis, long.block.startMillis)
        assertEquals(480f, long.span.height, .001f)
        assertEquals(120f, short.span.height, .001f)
        assertEquals(120f, long.span.top - short.span.bottom, .001f)
        assertEquals(ActivitySpan(120f, 240f), axis.pauses.single().span)
        assertEquals(listOf(earlier.startMillis, later.endMillis), axis.clockLabels(emptyList()))
        assertEquals(720f, axis.height, .001f)
        assertEquals(listOf(0f, 240f, 480f, 720f), axis.hours(date, utc).map(axis::offset))
    }

    @Test fun zoomKeepsGroupedPausesAndInterruptionsAtTheirElapsedPositions() {
        val start = session("video", 0, 10)
        val interruption = AppSession("mail", start.endMillis + 30_000, start.endMillis + 60_000)
        val resumed = session("video", 11, 10)
        val blocks = appSessionBlocks(listOf(start, interruption, resumed), utc).values.flatten()
        val axis = AppActivityAxis(blocks, 2f)
        val only = axis.blocks.single()
        val switch = axis.span(interruption.startMillis, interruption.endMillis)

        assertEquals(20 * 60_000 + 30_000L, only.block.durationMillis)
        assertEquals(168f, only.span.height, .001f)
        assertEquals(84f, switch.top, .001f)
        assertEquals(4f, switch.height, .001f)
        assertEquals(4f, switch.top - axis.offset(start.endMillis), .001f)
    }

    @Test fun shortChecksKeepTheirRealHeightAndGainA48DpMarker() {
        val check = AppSession("mail", midnight, midnight + 30_000)
        val block = AppSessionBlock(listOf(check))
        for ((zoom, height) in listOf(.5f to 1f, 1f to 2f, 12f to 24f)) {
            val axis = AppActivityAxis(listOf(block), zoom)

            assertEquals(height, axis.blocks.single().span.height, .001f)
            assertEquals(48f, axis.markers.single().span.height, .001f)
            assertEquals(height / 2, axis.markers.single().span.center, .001f)
        }

        val longer = AppSessionBlock(listOf(session("mail", 0, 5)))
        assertTrue(AppActivityAxis(listOf(longer), 1f).blocks.single().needsMarker)
        assertFalse(AppActivityAxis(listOf(longer), 12f).blocks.single().needsMarker)
    }

    @Test fun crowdedHitsFormSeveralNonOverlappingChoosersAndSeparateAtHigherZoom() {
        val blocks = (0..4).map { minute ->
            val start = midnight + minute * 6 * 60_000L
            AppSessionBlock(listOf(AppSession("mail", start, start + 30_000)))
        }
        val axis = AppActivityAxis(blocks, 1f)

        assertEquals(listOf(2, 2, 1), axis.markers.map { it.blocks.size })
        assertEquals(blocks, axis.markers.flatMap { marker -> marker.blocks.map { it.block } })
        assertTrue(axis.markers.zipWithNext().all { (first, second) -> first.span.bottom <= second.span.top })
        assertEquals(listOf(1, 1, 1, 1, 1), AppActivityAxis(blocks, 2f).markers.map { it.blocks.size })
    }

    @Test fun repeatedClockHourGetsTwoGuidesAnElapsedHourApart() {
        val fallBack = LocalDate.of(2026, 11, 1)
        val zone = ZoneId.of("America/New_York")
        val start = fallBack.atStartOfDay(zone)
        val block = AppSessionBlock(listOf(AppSession("mail", start.toInstant().toEpochMilli(),
            start.plusHours(4).toInstant().toEpochMilli())))
        val axis = AppActivityAxis(listOf(block), 1f)

        assertEquals(listOf(0f, 240f, 480f, 720f, 960f), axis.hours(fallBack, zone).map(axis::offset))
        assertEquals(listOf("00:00", "01:00", "01:00²", "02:00", "03:00"),
            axis.hours(fallBack, zone).map { activityClockLabel(it, zone) })
    }

    private fun session(app: String, startMinute: Int, durationMinutes: Int): AppSession =
        AppSession(app, midnight + startMinute * 60_000L, midnight + (startMinute + durationMinutes) * 60_000L)
}
