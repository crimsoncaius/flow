package com.timebox.android.ui.workouts

import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import com.timebox.android.data.ActivityStorage
import com.timebox.android.data.workouts.*
import com.timebox.android.ui.theme.TimeboxTheme
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class WorkoutDetailTest {
    @get:Rule val compose = createComposeRule()

    private val initialWorkout = Workout("training", "Push", status = "active", start = "2026-12-29T02:00:00Z",
        exercises = listOf(WorkoutExercise("bench")))
    private val prior = Workout("prior", "Push", status = "finished", start = "2026-12-28T02:00:00Z",
        exercises = listOf(WorkoutExercise("bench", sets = listOf(
            WorkoutSet(id = "one", weight = "65", reps = 8),
            WorkoutSet(id = "two", weight = "67.5", reps = 9),
        ))))
    private val workout = mutableStateOf(initialWorkout)
    private val store = WorkoutStore({ error("unexpected read") }, { error("unexpected write") },
        object : ActivityStorage {
            override fun load(): String? = null
            override fun save(value: String) = error("unexpected save")
        })

    @Test fun severalDraftsConfirmIndividuallyAndKeepTheirValues() {
        val logged = mutableListOf<WorkoutSet>()
        var acknowledge: ((String?) -> Unit)? = null
        var returned = false
        showDetail(action = { action, fields, _, _, saved ->
            when (action) {
                "log" -> {
                    val set = fields.getValue("sets").jsonArray.single().jsonObject
                    val value = workoutJson.decodeFromJsonElement<WorkoutSet>(set)
                    logged += value
                    val exercise = workout.value.exercises.single()
                    val sets = exercise.sets + value
                    workout.value = workout.value.copy(exercises = listOf(exercise.copy(sets = sets, metrics = sets.measure("total", "kg"))))
                    saved("log")
                }
                "finish" -> acknowledge = saved
                else -> error(action)
            }
        }, onFinish = { returned = true })

        compose.onNodeWithText("Add set").assertIsDisplayed()
        field("Weight (kg)", 1).performTextInput("70")
        field("Reps", 1).performTextInput("0")
        compose.onNodeWithContentDescription("Confirm set 1").assertIsNotEnabled()
        compose.onNodeWithText("Add set").performClick()
        field("Weight (kg)", 2).performTextInput("72.5")
        field("Reps", 2).performTextInput("10")
        compose.runOnIdle { assertTrue(logged.isEmpty()) }

        compose.onNodeWithContentDescription("Confirm set 2").performClick()
        compose.onNodeWithContentDescription("Uncheck set 1").assertExists()
        field("Weight (kg)", 2).assertTextEquals("70")
        field("Reps", 2).assertTextEquals("0")
        compose.onNodeWithContentDescription("Confirm set 2").assertIsNotEnabled()
        field("Reps", 2).performTextReplacement("8")
        compose.onNodeWithText("Finish").performClick()
        compose.onNode(hasText("Cancel") and hasAnyAncestor(isDialog())).performClick()
        compose.runOnIdle { assertNull(acknowledge); assertEquals(listOf("72.5"), logged.map { it.weight }) }
        compose.onNodeWithContentDescription("Confirm set 2").performClick()

        compose.onNodeWithContentDescription("Uncheck set 2").assertExists()
        compose.onNodeWithText("2 working sets · 18 reps").assertDoesNotExist()
        compose.onNodeWithText("2 sets · 18 reps").assertDoesNotExist()
        compose.onAllNodes(hasSetTextAction()).assertCountEquals(0)
        compose.onNodeWithText("Add set").assertExists()
        compose.onNodeWithText("Finish").performClick()
        compose.runOnIdle {
            assertEquals(listOf("72.5", "70"), logged.map { it.weight })
            assertEquals(listOf(10, 8), logged.map { it.reps })
            assertFalse(returned)
            checkNotNull(acknowledge)("finish")
            assertTrue(returned)
        }
    }

    @Test fun untouchedSuggestionAllowsImmediateFinish() {
        var finished = false
        showDetail(withHistory = true, action = { action, _, _, _, saved ->
            assertEquals("finish", action)
            saved("finish")
        }, onFinish = { finished = true })

        field("Weight (kg)", 1).assertTextEquals("65")
        field("Reps", 1).assertTextEquals("8")
        compose.onNodeWithText("Add set").assertIsDisplayed()
        compose.onNodeWithText("Finish").performClick()
        compose.onNodeWithText("Finish without unconfirmed sets?").assertDoesNotExist()
        compose.runOnIdle { assertTrue(finished) }
    }

    @Test fun failedConfirmPreservesTheDraftAndPendingConfirmCannotSubmitTwice() {
        val writes = mutableListOf<JsonObject>()
        var acknowledge: ((String?) -> Unit)? = null
        showDetail(withHistory = true, action = { action, fields, _, _, saved ->
            assertEquals("log", action)
            writes += fields.getValue("sets").jsonArray.single().jsonObject
            acknowledge = saved
        })

        val confirm = compose.onNodeWithContentDescription("Confirm set 1")
        confirm.performClick()
        confirm.assertIsNotEnabled()
        compose.onNodeWithText("Finish").assertIsNotEnabled()
        compose.runOnIdle {
            assertEquals(1, writes.size)
            checkNotNull(acknowledge)(null)
        }
        field("Weight (kg)", 1).assertTextEquals("65")
        confirm.assertIsEnabled().performClick()
        compose.runOnIdle {
            assertEquals(2, writes.size)
            assertEquals(writes[0], writes[1])
        }
    }

    @Test fun swipingAWarmUpDraftDoesNotWriteOrRemoveItsNeighbor() {
        var wrote = false
        showDetail(withHistory = true, action = { _, _, _, _, _ -> wrote = true })

        compose.onNodeWithContentDescription("Actions for Bench press").performClick()
        compose.onNodeWithText("Add warm-up set").performClick()
        compose.onNodeWithContentDescription("Set 2, warm-up").assertHasNoClickAction()
        compose.onNodeWithTag("workoutSet2").performTouchInput { swipeLeft() }
        compose.onNodeWithContentDescription("Set 2, warm-up").assertDoesNotExist()
        field("Weight (kg)", 1).assertTextEquals("65")
        compose.onNodeWithText("Add set").assertIsDisplayed()
        compose.runOnIdle { assertFalse(wrote) }
    }

    @Test fun swipingLeftDeletesOnlyTheIdentifiedRecordedSet() {
        val first = WorkoutSet(id = "a", weight = "70", reps = 10)
        val middle = WorkoutSet(id = "b", weight = "75", reps = 8)
        val last = WorkoutSet(id = "c", weight = "80", reps = 6)
        val exercise = WorkoutExercise("bench", sets = listOf(first, middle, last))
        workout.value = initialWorkout.copy(exercises = listOf(exercise))
        val writes = mutableListOf<String>()
        showDetail(action = { action, fields, _, _, saved ->
            writes += action
            assertEquals(JsonPrimitive(middle.id), fields["set_id"])
            assertEquals(workoutJson.encodeToJsonElement(WorkoutSet.serializer(), middle), fields["expected_set"])
            workout.value = workout.value.copy(exercises = listOf(exercise.copy(sets = listOf(first, last))))
            saved("delete")
        })
        compose.onNodeWithContentDescription("Set 2").assertHasNoClickAction()
        compose.onNodeWithText("75").assertHasNoClickAction()
        compose.onNodeWithContentDescription("Volume", substring = true).assertDoesNotExist()
        compose.onNodeWithTag("workoutSet2").performTouchInput { swipeRight() }
        compose.runOnIdle { assertTrue(writes.isEmpty()) }
        compose.onNodeWithTag("workoutSet2").performTouchInput { swipeLeft() }
        compose.onNodeWithText("75").assertDoesNotExist()
        compose.onNodeWithText("70").assertExists()
        compose.onNodeWithText("80").assertExists()
        compose.onNodeWithContentDescription("Uncheck set 3").assertDoesNotExist()
        compose.runOnIdle { assertEquals(listOf("delete"), writes) }
    }

    @Test fun tappingACheckedSetKeepsItsInputsAndReconfirmsInPlace() {
        workout.value = initialWorkout.copy(exercises = prior.exercises)
        val writes = mutableListOf<Boolean>()
        showDetail(action = { action, fields, _, _, saved ->
            assertEquals("edit", action)
            val exercise = workout.value.exercises.single()
            val first = exercise.sets.first()
            assertEquals(JsonPrimitive(first.id), fields["set_id"])
            assertEquals(workoutJson.encodeToJsonElement(WorkoutSet.serializer(), first), fields["expected_set"])
            val row = workoutJson.decodeFromJsonElement<WorkoutSet>(fields.getValue("sets").jsonArray.single())
            assertEquals(first.id, row.id)
            writes += row.done
            workout.value = workout.value.copy(exercises = listOf(exercise.copy(sets = listOf(row, exercise.sets.last()))))
            saved(action)
        })
        compose.onNodeWithContentDescription("Uncheck set 1").performClick()
        field("Weight (kg)", 1).assertTextEquals("65")
        field("Reps", 1).assertTextEquals("8").performTextReplacement("7")
        compose.onNodeWithContentDescription("Uncheck set 2").assertExists()
        compose.onNodeWithContentDescription("Confirm set 1").performClick()
        compose.onNodeWithContentDescription("Uncheck set 1").assertExists()
        compose.runOnIdle {
            assertEquals(listOf(false, true), writes)
            assertEquals(listOf(7, 9), workout.value.exercises.single().sets.map { it.reps })
        }
        compose.onNodeWithContentDescription("Undo last set").assertDoesNotExist()
        compose.onNodeWithContentDescription("Uncheck set 1").performClick()
        field("Reps", 1).assertTextEquals("7")
    }

    @Test fun pendingSyncKeepsScrolledSetsInPlaceAndOfflineStillOffersRetry() {
        val sets = (1..20).map { WorkoutSet(id = "set-$it", weight = "70", reps = 8) }
        workout.value = initialWorkout.copy(exercises = listOf(WorkoutExercise("bench", sets = sets)))
        val sync = mutableStateOf(WorkoutState())
        showDetail(action = { _, _, _, _, _ -> error("Unexpected write") }, sync = { sync.value })
        val row = compose.onNodeWithTag("workoutSet18").performScrollTo()
        val top = row.fetchSemanticsNode().boundsInRoot.top
        compose.runOnIdle { sync.value = WorkoutState(pending = 1) }
        compose.onNodeWithText("Syncing", substring = true).assertDoesNotExist()
        assertEquals(top, row.fetchSemanticsNode().boundsInRoot.top, 1f)
        compose.runOnIdle { sync.value = WorkoutState() }
        assertEquals(top, row.fetchSemanticsNode().boundsInRoot.top, 1f)
        compose.runOnIdle { sync.value = WorkoutState(pending = 1, offline = true) }
        compose.onNodeWithText("Retry sync").assertIsDisplayed()
    }

    @Test fun plannedRowsEditAndConfirmInPlaceAndUntouchedRowsAllowFinish() {
        val first = WorkoutSet(id = "plan-a", weight = "65", reps = 8, done = false)
        val second = WorkoutSet(id = "plan-b", weight = "67.5", reps = 6, done = false)
        val exercise = WorkoutExercise("bench", sets = listOf(first, second))
        workout.value = initialWorkout.copy(exercises = listOf(exercise), templateId = "template",
            templateVersion = 1, plannedIds = listOf(first.id, second.id))
        var finished = false
        val writes = mutableListOf<String>()
        showDetail(action = { action, fields, _, _, saved ->
            writes += action
            if (action == "edit") {
                assertEquals(JsonPrimitive(second.id), fields["set_id"])
                assertEquals(workoutJson.encodeToJsonElement(WorkoutSet.serializer(), second), fields["expected_set"])
                val confirmed = workoutJson.decodeFromJsonElement<WorkoutSet>(fields.getValue("sets").jsonArray.single())
                assertTrue(confirmed.done)
                assertEquals(7, confirmed.reps)
                workout.value = workout.value.copy(exercises = listOf(exercise.copy(sets = listOf(first, confirmed))))
            }
            saved(action)
        }, onFinish = { finished = true })

        field("Weight (kg)", 1).assertTextEquals("65")
        field("Weight (kg)", 2).assertTextEquals("67.5")
        field("Reps", 2).performTextReplacement("7")
        compose.onNodeWithText("Finish").performClick()
        compose.onNodeWithText("Finish without unconfirmed sets?").assertExists()
        compose.onNode(hasText("Cancel") and hasAnyAncestor(isDialog())).performClick()
        compose.onNodeWithContentDescription("Confirm set 2").performClick()
        compose.onNodeWithContentDescription("Uncheck set 2").assertExists()
        field("Weight (kg)", 1).assertTextEquals("65")
        compose.onNodeWithText("Finish").performClick()
        compose.onNodeWithText("Finish without unconfirmed sets?").assertDoesNotExist()
        compose.runOnIdle {
            assertEquals(listOf("edit", "finish"), writes)
            assertTrue(finished)
        }
    }

    private fun field(label: String, number: Int) =
        compose.onNode(hasContentDescription("$label, set $number") and hasSetTextAction())

    private fun showDetail(
        withHistory: Boolean = false, action: WorkoutAction, onFinish: () -> Unit = {},
        sync: () -> WorkoutState = { WorkoutState() },
    ) {
        compose.setContent {
            val current = workout.value
            val workouts = if (withHistory) mapOf(current.id to current, prior.id to prior) else mapOf(current.id to current)
            val snapshot = WorkoutSnapshot(1, enabled = true, workouts = workouts,
                library = mapOf("bench" to ExerciseDefinition("Bench press", "Barbell", mode = "total")))
            TimeboxTheme(darkTheme = false) {
                WorkoutDetail(snapshot, current, sync().copy(snapshot = snapshot), store, action,
                    back = {}, openDay = {}, repeat = {}, compare = {}, openExercise = {}, onFinish = onFinish)
            }
        }
    }
}
