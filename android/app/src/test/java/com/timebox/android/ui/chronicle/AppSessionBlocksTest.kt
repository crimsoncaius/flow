package com.timebox.android.ui.chronicle

import androidx.compose.ui.graphics.Color
import java.time.LocalDate
import java.time.ZoneOffset
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class AppSessionBlocksTest {
    private val zone = ZoneOffset.UTC
    private val evening = LocalDate.of(2026, 12, 30).atTime(18, 0).toInstant(zone).toEpochMilli()

    private fun session(name: String, startSecond: Int, endSecond: Int) =
        AppSession(name, evening + startSecond * 1_000L, evening + endSecond * 1_000L)

    @Test fun nearbyRepeatOpensShareABlockWithoutCountingPauses() {
        val first = session("mail", 0, 30)
        val second = session("mail", 150, 190)
        val later = session("mail", 311, 355)

        val blocks = appSessionBlocks(listOf(first, second, later), zone).getValue(UsagePeriod.Evening)

        assertEquals(listOf(listOf(later), listOf(first, second)), blocks.map { it.sessions })
        val combined = blocks.last()
        assertEquals(first.startMillis, combined.startMillis)
        assertEquals(second.endMillis, combined.endMillis)
        assertEquals(70_000L, combined.durationMillis)
        assertEquals("mail", combined.primaryApp)
    }

    @Test fun quickSwitchesHavePerAppTotalsAndNoLeadApp() {
        val sessions = listOf(session("mail", 0, 40), session("mail", 45, 85), session("clock", 90, 170))

        val block = appSessionBlocks(sessions, zone).getValue(UsagePeriod.Evening).single()

        assertEquals(sessions, block.sessions)
        assertEquals(mapOf("mail" to 80_000L, "clock" to 80_000L), block.appDurations)
        assertEquals(160_000L, block.durationMillis)
        assertNull(block.primaryApp)
    }

    @Test fun shortInterruptionBridgesItsAppWithoutJoiningUnrelatedLongSessions() {
        val before = session("music", 0, 600)
        val interruption = session("mail", 610, 634)
        val after = session("music", 640, 1220)
        val unrelated = session("browser", 1240, 1900)

        val blocks = appSessionBlocks(listOf(before, interruption, after, unrelated), zone).getValue(UsagePeriod.Evening)

        assertEquals(listOf(listOf(unrelated), listOf(before, interruption, after)), blocks.map { it.sessions })
        val interrupted = blocks.last()
        assertEquals("music", interrupted.primaryApp)
        assertEquals(mapOf("music" to 1_180_000L, "mail" to 24_000L), interrupted.appDurations)
        assertEquals(1_204_000L, interrupted.durationMillis)
    }

    @Test fun periodBoundaryKeepsNearbySessionsSeparate() {
        val afternoon = session("mail", -100, -20)
        val evening = session("mail", 0, 60)

        val periods = appSessionBlocks(listOf(afternoon, evening), zone)

        assertEquals(listOf(UsagePeriod.Evening, UsagePeriod.Afternoon), periods.keys.toList())
        assertEquals(listOf(listOf(evening), listOf(afternoon)), periods.values.flatten().map { it.sessions })
    }

    @Test fun iconAccentUsesTheDominantChromaticHueAndFallsBackForNeutralIcons() {
        val green = 0xFF20C060.toInt()
        val blue = 0xFF2060C0.toInt()
        val neutralPixels = intArrayOf(0x00FF0000, 0xFF404040.toInt(), 0xFFFFFFFF.toInt())

        assertNull(dominantIconColor(neutralPixels))
        assertEquals(Color(green), dominantIconColor(neutralPixels + intArrayOf(blue, green, green)))
    }
}
