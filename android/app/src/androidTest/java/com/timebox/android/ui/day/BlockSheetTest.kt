package com.timebox.android.ui.day

import androidx.compose.runtime.setValue
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertHasNoClickAction
import androidx.compose.ui.test.assertHasClickAction
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onFirst
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTextReplacement
import androidx.compose.ui.test.assertTextEquals
import com.timebox.android.data.ActualBlock
import com.timebox.android.data.ActualBlockDayProjection
import com.timebox.android.data.Day
import com.timebox.android.data.Lane
import com.timebox.android.data.LinkedTask
import com.timebox.android.data.TaskStatus
import com.timebox.android.data.TimeBlock
import com.timebox.android.data.remote.GoogleBlockDto
import com.timebox.android.ui.theme.TimeboxTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import java.time.LocalDate

class BlockSheetTest {
    @get:Rule val compose = createComposeRule()

    @Test
    fun tasklessPlannedDraftNamesBeforeTaskTypeAndCreatesWithoutChoosingOne() {
        var createdName: String? = null
        compose.setContent {
            var state by remember {
                mutableStateOf(
                    DayUiState(
                        draft = Draft(java.time.LocalDate.now(), Lane.Planned, 18 * 60, 19 * 60),
                    )
                )
            }
            TimeboxTheme(darkTheme = false) {
                BlockSheet(
                    state = state,
                    onDismiss = {},
                    onChooseType = {},
                    onTypeQueryChange = {},
                    onCreateType = {},
                    onNameChange = { state = state.copy(nameInput = it) },
                    onNoteChange = {},
                    onCreateDraft = { createdName = state.nameInput },
                    onDelete = {},
                    onConfirmTaskCompletion = {},
                    onReopenTask = {},
                    onOpenLinkedTask = {},
                )
            }
        }

        compose.onNodeWithContentDescription("Start time").fetchSemanticsNode()
        compose.onNodeWithContentDescription("End time").fetchSemanticsNode()
        compose.onNodeWithText("optional").assertDoesNotExist()
        compose.onNodeWithText("Note").assertDoesNotExist()
        compose.onNodeWithText("Add a note").performClick()
        compose.onNodeWithText("Note").fetchSemanticsNode()
        val nameTop = compose.onAllNodesWithText("Name", substring = true).onFirst().fetchSemanticsNode().boundsInRoot.top
        val taskTypeTop = compose.onNodeWithText("Task Type").fetchSemanticsNode().boundsInRoot.top
        assertTrue(nameTop < taskTypeTop)
        compose.onNodeWithTag("block-name-input").performTextInput("Dinner with Alex")
        compose.onNodeWithText("Task Type").assertHasClickAction()
        compose.onNodeWithText("Clear").assertDoesNotExist()
        compose.onNodeWithText("Cancel").assertDoesNotExist()
        compose.onNodeWithText("Create").performClick()
        compose.runOnIdle { assertEquals("Dinner with Alex", createdName) }
    }

    @Test
    fun linkedPlanUsesTaskTitleAndKeepsNoteEditable() {
        showTaskBackedNameEditor(Lane.Planned, plannedBlockId = null)

        compose.onNodeWithText("Record Actual as planned").assertHasClickAction().assertIsEnabled()
        compose.onNodeWithText("Record from this plan").assertDoesNotExist()

        compose.onNodeWithText("Save").assertIsNotEnabled()
        compose.onNodeWithText("Cancel").assertDoesNotExist()
        compose.onNodeWithText("Delete block").assertIsDisplayed().performClick()
        compose.onNodeWithText("Cancel").performClick()
        compose.onNodeWithText("Prepare launch").fetchSemanticsNode()
        compose.onNodeWithText("Deep work").assertHasNoClickAction()
        compose.onNodeWithText("Edit on task").assertHasClickAction()
        compose.onNodeWithTag("block-name-input").assertDoesNotExist()
        compose.onNodeWithText("Keep this note").performTextReplacement("Review references")
        compose.onNodeWithText("Save").assertIsEnabled()
        compose.onNodeWithText("Delete block").assertIsDisplayed()
        compose.onNodeWithText("Review references").assertTextEquals("Review references")
    }

    private fun showTaskBackedNameEditor(lane: Lane, plannedBlockId: Int?) {
        val date = LocalDate.of(2026, 8, 30)
        val task = LinkedTask(
            id = 42,
            title = "Prepare launch",
            status = TaskStatus.InProgress,
            taskTypeId = 3,
            archivedAt = null,
            deletedAt = null,
        )
        val block = TimeBlock(
            id = if (lane == Lane.Actual) -4 else 4,
            lane = lane,
            taskTypeId = 3,
            taskTypeName = "Deep work",
            taskId = task.id,
            task = task,
            note = "Keep this note",
            plannedBlockId = plannedBlockId,
            actualBlockId = if (lane == Lane.Actual) 4 else null,
            startMinute = 18 * 60,
            endMinute = 19 * 60,
            name = "Outline session",
        )
        showSavedBlock(date, block)
    }

    @Test fun invalidEventLinkLeavesTheSheetOpenWithFeedback() {
        showSavedBlock(LocalDate.now().plusDays(2), TimeBlock(
            id = 8, lane = Lane.Planned, taskTypeId = 3, taskTypeName = "Design",
            taskId = null, task = null, note = "Bring sketches", plannedBlockId = null,
            startMinute = 750, endMinute = 900, name = "Studio session",
            googleCalendar = GoogleBlockDto("fixture", url = "invalid"),
        ))
        compose.onNodeWithContentDescription("Open source event").performSemanticsAction(SemanticsActions.OnClick)
        compose.onNodeWithText("Couldn’t open the event.", substring = true).assertExists()
        compose.onNodeWithText("Bring sketches").assertExists()
    }

    @Test
    fun futureGoogleEventShowsTitleAndSourceWithoutDisabledTimeFieldsOrZeroLengthActual() {
        val date = LocalDate.now().plusDays(2)
        showSavedBlock(date, TimeBlock(
            id = 8, lane = Lane.Planned, taskTypeId = 3, taskTypeName = "Design",
            taskId = null, task = null, note = "Bring sketches", plannedBlockId = null,
            startMinute = 750, endMinute = 900, name = "Studio session",
            googleCalendar = GoogleBlockDto("fixture", url = "https://example.invalid/event"),
        ))

        val range = compose.onNodeWithText("12:30 – 15:00").fetchSemanticsNode()
        val title = compose.onNodeWithText("Studio session").fetchSemanticsNode()
        val source = compose.onNodeWithContentDescription("Open source event").fetchSemanticsNode()
        assertTrue(range.boundsInRoot.top < title.boundsInRoot.top)
        assertTrue(title.boundsInRoot.top < source.boundsInRoot.top)
        compose.onNodeWithContentDescription("Start time").assertDoesNotExist()
        compose.onNodeWithContentDescription("End time").assertDoesNotExist()
        compose.onNodeWithTag("block-name-input").assertDoesNotExist()
        compose.onNodeWithText("12:30 – 12:30").assertDoesNotExist()
        val status = compose.onNodeWithText("Record Actual time after the event starts.").fetchSemanticsNode()
        val local = compose.onNodeWithText("ONLY IN FLOWBOX").fetchSemanticsNode()
        assertTrue(source.boundsInRoot.top < status.boundsInRoot.top)
        assertTrue(status.boundsInRoot.top < local.boundsInRoot.top)
        compose.onNodeWithText("Task Type").assertExists()
        compose.onNodeWithText("Bring sketches").assertExists()
    }

    @Test fun exactRecordingOpensActualWithoutRepeatingTheRange() {
        var opened = 0
        showRecordedPlan(720, { opened = it })
        compose.onNodeWithText("Recorded as planned").performClick()
        assertEquals(9, opened)
        compose.onNodeWithText("Actual 12:00", substring = true).assertDoesNotExist()
        compose.onNodeWithText("Replace with plan times…").assertDoesNotExist()
    }

    @Test fun shorterRecordingOpensSeparatelyFromReplacement() {
        var opened = 0
        var requested = false
        showRecordedPlan(735, { opened = it }, { requested = true })
        compose.onNodeWithText("Actual 12:15 – 13:00 · 45m").performClick()
        assertEquals(9, opened)
        assertTrue(!requested)
        compose.onNodeWithText("Replace with plan times…").performClick()
        assertTrue(requested)
    }

    private fun showRecordedPlan(start: Int, open: (Int) -> Unit, record: () -> Unit = {}) {
        val date = LocalDate.now(java.time.ZoneId.of("Asia/Singapore")).minusDays(1)
        val midnight = date.atStartOfDay(java.time.ZoneId.of("Asia/Singapore")).toInstant()
        val plan = TimeBlock(
            id = 4, lane = Lane.Planned, taskTypeId = 3, taskTypeName = "Design",
            taskId = null, task = null, note = null, plannedBlockId = null, actualBlockIds = listOf(9),
            startMinute = 720, endMinute = 780, name = "Design review",
        )
        val actual = ActualBlock(
            id = 9, taskTypeId = 3, taskTypeName = "Design", taskId = null, task = null, note = null,
            plannedBlockId = plan.id, startAt = midnight.plusSeconds(start * 60L), endAt = midnight.plusSeconds(780 * 60L),
        )
        showSavedBlock(date, plan, listOf(ActualBlockDayProjection(actual, date, start, 780, 780 - start)), open, record)
    }

    private fun showSavedBlock(
        date: LocalDate, block: TimeBlock, actuals: List<ActualBlockDayProjection> = emptyList(),
        open: (Int) -> Unit = {}, record: () -> Unit = {},
    ) {
        compose.setContent {
            var state by remember {
                mutableStateOf(
                    DayUiState(
                        date = date,
                        pages = mapOf(
                            date to DayPageState(
                                day = Day(
                                    date = date,
                                    blocks = listOf(block),
                                    actualBlocks = actuals,
                                    timezone = "Asia/Singapore",
                                    today = date,
                                    serverNowMinute = 9 * 60,
                                ),
                                loading = false,
                                materialized = true,
                            )
                        ),
                        selected = BlockRef(date, block.id),
                        nameInput = block.name.orEmpty(),
                        noteInput = block.note.orEmpty(),
                    )
                )
            }
            TimeboxTheme(darkTheme = false) {
                BlockSheet(
                    state = state,
                    onDismiss = {},
                    onChooseType = {},
                    onTypeQueryChange = {},
                    onCreateType = {},
                    onNameChange = { state = state.copy(nameInput = it) },
                    onNoteChange = { state = state.copy(noteInput = it) },
                    onCreateDraft = {},
                    onDelete = {},
                    onConfirmTaskCompletion = {},
                    onReopenTask = {},
                    onOpenActual = open,
                    onRecordPlanned = record,
                    onOpenLinkedTask = {},
                )
            }
        }
    }
}
