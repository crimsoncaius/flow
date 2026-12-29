package com.timebox.android.ui.workouts

import com.timebox.android.data.workouts.Workout
import com.timebox.android.data.workouts.WorkoutExercise
import com.timebox.android.data.workouts.WorkoutInterval
import com.timebox.android.data.workouts.WorkoutSet
import com.timebox.android.data.workouts.WorkoutSnapshot
import java.time.LocalDate
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class PerformedExerciseHistoryTest {
    @Test fun usesOnlyConfirmedSetsForTheExactExerciseAcrossWorkouts() {
        val working = WorkoutSet(id = "working", weight = "70", reps = 10)
        val warmUp = working.copy(id = "warm-up", weight = "40", kind = "warm-up")
        val planned = working.copy(id = "planned", weight = "100", done = false)
        val sessions = listOf(
            workout("push", 2, WorkoutExercise("bench", sets = listOf(planned))),
            workout("hotel", 1, WorkoutExercise("bench", sets = listOf(warmUp))),
            workout("improvised", 3, WorkoutExercise("bench", sets = listOf(working, planned))),
            workout("different bench", 4, WorkoutExercise("incline-bench", sets = listOf(working))),
            workout("active", 4, WorkoutExercise("bench", sets = listOf(working))).copy(status = "active"),
        )
        val snapshot = WorkoutSnapshot(1, workouts = sessions.associateBy(Workout::id))

        val days = snapshot.performedExerciseDays("bench")

        assertEquals(listOf("active", "improvised", "hotel"), days.map { it.workout.id })
        assertEquals(listOf(listOf("working"), listOf("working"), listOf("warm-up")), days.map { day -> day.sets.map { it.id } })
        assertTrue(snapshot.performedExerciseDays("missing").isEmpty())
    }

    @Test fun usesReportingZoneAndFallsBackToWorkoutDateForBackfilledSets() {
        val beforeMidnight = WorkoutSet(id = "first", completed = "2026-12-01T15:55:00Z")
        val afterMidnight = WorkoutSet(id = "second", completed = "2026-12-01T16:05:00Z")
        val backfilled = WorkoutSet(id = "backfilled", completed = "2026-12-03T10:00:00Z")
        val workout = workout("late workout", 1, WorkoutExercise("bench", sets = listOf(beforeMidnight, afterMidnight, backfilled)))
            .copy(intervals = listOf(WorkoutInterval(1, "2026-12-01T15:45:00Z", "2026-12-01T16:15:00Z")))
        val snapshot = WorkoutSnapshot(1, timezone = "Asia/Singapore", workouts = mapOf(workout.id to workout))

        val days = snapshot.performedExerciseDays("bench")

        assertEquals(listOf(LocalDate.of(2026, 12, 2), LocalDate.of(2026, 12, 1)), days.map { it.day })
        assertEquals(listOf(listOf("second"), listOf("first", "backfilled")), days.map { day -> day.sets.map { it.id } })
    }

    private fun workout(id: String, day: Int, exercise: WorkoutExercise) = Workout(
        id, id, status = "finished", start = "2026-12-0${day}T10:00:00Z", exercises = listOf(exercise),
    )
}
