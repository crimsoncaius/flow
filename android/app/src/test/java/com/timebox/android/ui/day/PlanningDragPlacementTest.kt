package com.timebox.android.ui.day

import com.timebox.android.data.Day
import com.timebox.android.data.Lane
import com.timebox.android.data.TimeBlock
import com.timebox.android.ui.battleplan.task
import com.timebox.android.ui.planning.PlanningDraftPlacement
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.time.LocalDate

class PlanningDragPlacementTest {
    @Test
    fun `Actual placement uses only Actual obstacles and accepts short records`() {
        val day = day(block(1, 600, 630).copy(lane = Lane.Actual), block(2, 630, 1200))
            .let { it.copy(today = it.date.plusDays(1)) }
        assertEquals(630, nearestActualStart(day, 600, 30))
        assertEquals(630, nearestActualStart(day, 629, 1))
        assertEquals(630, nearestActualStart(day, 580, 90))
    }

    @Test
    fun `Actual placement never extends beyond the server clock or into future days`() {
        val day = day().copy(elapsedRealtime = { 0L }, serverNowMinute = 615, capturedAtElapsedMillis = 0L)
        assertEquals(585, nearestActualStart(day, 600, 30))
        assertEquals(585, nearestActualStart(day, 630, 30))
        assertNull(nearestActualStart(day.copy(today = day.date.minusDays(1)), 600, 30))
    }

    @Test
    fun `future warning is specific to later Actual minutes even with room earlier`() {
        val day = day().copy(serverNowMinute = 615)
        val tomorrow = day.copy(today = day.date.minusDays(1))
        assertEquals(true, day.isFutureActualTap(Lane.Actual, 616f))
        assertEquals(true, tomorrow.isFutureActualTap(Lane.Actual, 0f))
        assertEquals(false, day.isFutureActualTap(Lane.Actual, 615.9f))
        assertEquals(false, day.isFutureActualTap(Lane.Actual, 300f))
        assertEquals(false, tomorrow.isFutureActualTap(Lane.Planned, 600f))
        assertEquals(Draft(day.date, Lane.Planned, 600, 630), timelineTapDraft(tomorrow, Lane.Planned, 600f))
        val full = day(block(1, 0, 615).copy(lane = Lane.Actual)).copy(serverNowMinute = 615)
        assertEquals(false, full.isFutureActualTap(Lane.Actual, 615f))
        assertNull(timelineTapDraft(full, Lane.Actual, 615f))
    }

    @Test
    fun `occupied destination chooses closest fitting start with later ties`() {
        val day = day(block(1, 600, 630))

        assertEquals(630, nearestPlanningDragStart(day, emptyList(), null, 600, 30))
        assertEquals(570, nearestPlanningDragStart(day, emptyList(), null, 590, 30))
    }

    @Test
    fun `exact off-grid gap fits without shrinking or moving its neighbours`() {
        val day = day(block(1, 0, 602), block(2, 632, 1440))
        assertEquals(602, nearestPlanningDragStart(day, emptyList(), null, 600, 30))
        assertNull(nearestPlanningDragStart(day, emptyList(), null, 600, 60))
        assertEquals(listOf(0 to 602, 632 to 1440), day.blocks.map { it.startMinute to it.endMinute })
    }

    @Test
    fun `valid off-grid start remains unchanged and Actual Blocks do not obstruct it`() {
        val day = day(block(1, 480, 1200).copy(lane = Lane.Actual))
        assertEquals(547, nearestPlanningDragStart(day, emptyList(), null, 547, 60))
    }

    @Test
    fun `search accepts distant gaps but never spills past midnight`() {
        val day = day(block(1, 0, 1150), block(2, 1180, 1440))
        assertEquals(1150, nearestPlanningDragStart(day, emptyList(), null, 600, 30))
        assertNull(nearestPlanningDragStart(day, emptyList(), null, 600, 60))
        assertNull(nearestPlanningDragStart(day(), emptyList(), null, 600, 1500))
    }

    @Test
    fun `touching boundaries and unsorted overlapping obstacles are handled`() {
        val day = day(block(1, 630, 700), block(2, 480, 600), block(3, 490, 590))
        assertEquals(600, nearestPlanningDragStart(day, emptyList(), null, 595, 30))
        assertEquals(700, nearestPlanningDragStart(day, emptyList(), null, 650, 30))
    }

    @Test
    fun `same-date drafts obstruct placement except the moving draft itself`() {
        val day = day()
        val moving = PlanningDraftPlacement(day.date, task(42), 540, 600)
        val other = PlanningDraftPlacement(day.date, task(43), 600, 630)
        val anotherDay = PlanningDraftPlacement(day.date.plusDays(1), task(44), 480, 1200)
        val drafts = listOf(moving, other, anotherDay)
        assertEquals(540, nearestPlanningDragStart(day, drafts, 42, 540, 60))
        assertEquals(630, nearestPlanningDragStart(day, drafts, 42, 600, 60))
        assertEquals(630, nearestPlanningDragStart(day, drafts, null, 575, 30))
    }

    @Test
    fun `placements farther than thirty minutes remain available`() {
        val occupied = day(block(1, 480, 630))
        assertEquals(630, nearestPlanningDragStart(occupied, emptyList(), null, 600, 30))
        assertEquals(630, nearestPlanningDragStart(occupied, emptyList(), null, 599, 30))
    }

    @Test
    fun `tap inside a short gap proposes the whole gap in either lane`() {
        for (lane in Lane.entries) {
            val day = day(block(1, 840, 902).copy(lane = lane), block(2, 912, 1015).copy(lane = lane))
                .let { it.copy(today = it.date.plusDays(1)) }
            val draft = timelineTapDraft(day, lane, 905f)

            assertEquals(Draft(day.date, lane, 902, 912), draft)
        }
    }

    @Test
    fun `a short Actual gap ends at now and cannot start in the future`() {
        val day = day(block(1, 900, 905).copy(lane = Lane.Actual))
            .copy(serverNowMinute = 910)

        assertEquals(Draft(day.date, Lane.Actual, 905, 910), timelineTapDraft(day, Lane.Actual, 907f))
        assertEquals(Draft(day.date, Lane.Actual, 870, 900), timelineTapDraft(day, Lane.Actual, 910f))
        assertNull(timelineTapDraft(day.copy(today = day.date.minusDays(1)), Lane.Actual, 907f))
    }

    @Test
    fun `ordinary and sub-five-minute gaps retain default 30-minute placement`() {
        val open = day(block(1, 840, 900), block(2, 950, 1015))
        val narrow = day(block(1, 840, 900), block(2, 904, 1015))

        assertEquals(Draft(open.date, Lane.Planned, 900, 930), timelineTapDraft(open, Lane.Planned, 919f))
        assertEquals(Draft(narrow.date, Lane.Planned, 810, 840), timelineTapDraft(narrow, Lane.Planned, 902f))
    }

    @Test
    fun `short gaps round inward at precise neighboring edges`() {
        val day = day(
            block(1, 840, 900).copy(endPosition = 900.5),
            block(2, 910, 1015).copy(startPosition = 910.5),
        )

        assertEquals(Draft(day.date, Lane.Planned, 901, 910), timelineTapDraft(day, Lane.Planned, 905f))
    }

    private fun day(vararg blocks: TimeBlock) = Day(
        date = LocalDate.of(2026, 8, 20),
        blocks = blocks.toList(), timezone = "Asia/Singapore",
        today = LocalDate.of(2026, 8, 20), elapsedRealtime = { 0L }, serverNowMinute = 540,
    )

    private fun block(id: Int, start: Int, end: Int) = TimeBlock(
        id = id, lane = Lane.Planned, taskTypeId = 1, taskTypeName = "work",
        taskId = null, task = null, note = null, plannedBlockId = null,
        startMinute = start, endMinute = end,
    )
}
