package com.timebox.android.ui.workouts

import com.timebox.android.data.workouts.ExerciseDefinition
import com.timebox.android.data.workouts.Workout
import com.timebox.android.data.workouts.WorkoutChoice
import com.timebox.android.data.workouts.WorkoutSettings
import com.timebox.android.data.workouts.WorkoutExercise
import com.timebox.android.data.workouts.WorkoutMetrics
import com.timebox.android.data.workouts.WorkoutSet
import com.timebox.android.data.workouts.WorkoutSnapshot
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class WorkoutPresentationTest {
    @Test fun historySummaryAddsVolumeOnlyWhenAUnitIsProvided() {
        val metrics = WorkoutMetrics(count = 1, reps = 2, volume = 100.0)
        assertEquals("1 set · 2 reps", metrics.description())
        assertEquals("1 set · 2 reps · 100 kg volume", metrics.description("kg"))
    }

    @Test fun workoutStartKeepsOnlyAvailableLinkedTypesInSettingsOrder() {
        val snapshot = WorkoutSnapshot(1, settings = WorkoutSettings(listOf(14, 12)),
            types = listOf(WorkoutChoice(12, "Gym"), WorkoutChoice(14, "Home"), WorkoutChoice(17, "Other")))
        val choices = snapshot.linkedWorkoutTypes
        assertEquals(12, choices.startType(12))
        assertEquals(14, choices.startType(17))
        assertEquals(12, snapshot.copy(settings = WorkoutSettings(listOf(12))).linkedWorkoutTypes.startType(null))
        assertNull(snapshot.copy(settings = WorkoutSettings(listOf(42))).linkedWorkoutTypes.startType(12))
    }

    @Test fun quickRepeatGroupsExercisesAndTemplatesSeparatelyFromNames() {
        val bench = WorkoutExercise("bench", sets = listOf(WorkoutSet(weight = "30", reps = 6, kind = "warm-up")))
        val press = WorkoutExercise("press", sets = listOf(WorkoutSet(weight = "15", reps = 12)))
        val plan = WorkoutExercise("plank", sets = listOf(WorkoutSet(seconds = 15, done = false)))
        val workouts = listOf(
            workout("old", "Named workout", 1, listOf(bench, press)),
            workout("other", "Morning Workout", 2, listOf(press)),
            workout("template-old", "Template workout", 3, listOf(bench)).copy(templateId = "template"),
            workout("template", "Template workout", 4, listOf(press)).copy(templateId = "template"),
            workout("latest", "Morning Workout", 5, listOf(press, plan, bench)),
            workout("empty", "Empty", 6, listOf(plan)),
        )
        val state = snapshot(workouts)
        assertEquals(listOf("latest", "template", "other"), state.quickRepeats().map { it.id })
        assertEquals("Shoulder press · Barbell bench press", state.exercisePreview(workouts[4].performedExercises))
        val active = workout("running", "Workout", 7, listOf(bench), status = "active")
        assertTrue(snapshot(workouts + active).quickRepeats().isEmpty())
    }

    @Test fun historyPreviewRanksComparableLoadsAndUsesOnlyCompletedTrainingSets() {
        val bench = WorkoutExercise("bench", sets = listOf(
            set("70", reps = 9), set("155", "lb", reps = 8), set("70.000", reps = 10),
            set("225", reps = 20, kind = "warm-up"), set("255", reps = 20, done = false),
        ), metrics = WorkoutMetrics(volume = 1890.0), records = listOf("Volume", "Estimated 1RM"))
        val assisted = WorkoutExercise("pull", sets = listOf(set("20", reps = 10), set("40", "lb", reps = 6)))
        val unilateral = WorkoutExercise("row", sets = listOf(
            WorkoutSet(weight = "20", leftReps = 9), WorkoutSet(weight = "20", leftReps = 5, rightReps = 5),
        ), metrics = WorkoutMetrics(volume = 380.0))
        val timed = WorkoutExercise("plank", sets = listOf(WorkoutSet(seconds = 30), WorkoutSet(seconds = 45)))
        val warmUp = WorkoutExercise("squat", sets = listOf(set("10", reps = 5, kind = "warm-up")))
        val workout = workout("history", "Mixed", 1, listOf(bench, assisted, unilateral, timed, warmUp))

        val preview = snapshot(listOf(workout)).historyTraining(workout)

        assertEquals(listOf(
            HistoryExercise("Barbell bench press", 3, "155 lb × 8"),
            HistoryExercise("Assisted pull-up", 2, "40 lb assist × 6"),
            HistoryExercise("Single-arm row", 2, "20 kg × L5/R5"),
        ), preview.exercises)
        assertEquals(1, preview.additionalExercises)
        assertEquals(9, preview.sets)
        assertEquals(2270.0, checkNotNull(preview.volume), 0.001)
        assertEquals(2, preview.records)
        assertEquals(11, workout.completedSets)
    }

    @Test fun historyUsesHighestRepAndDurationAndShowsTheOriginalLoadConvention() {
        val bench = WorkoutExercise("bench", sets = listOf(set("70", reps = 9), set("70.000", reps = 10)))
        val plank = WorkoutExercise("plank", sets = listOf(WorkoutSet(seconds = 30), WorkoutSet(seconds = 45)))
        val pushUp = WorkoutExercise("push", sets = listOf(WorkoutSet(reps = 8), WorkoutSet(reps = 12)))
        val workout = workout("history", "Mixed", 1, listOf(bench, plank, pushUp))
        val preview = snapshot(listOf(workout)).historyTraining(workout)

        assertEquals(listOf("70 kg × 10", "45 s", "12 reps"), preview.exercises.map { it.topSet })
        assertNull(preview.volume)
        assertEquals("20 kg/hand × 10", set("20", reps = 10).compactMeasurement("per hand"))
        assertEquals("35 lb × L8", WorkoutSet(weight = "35", unit = "lb", leftReps = 8).compactMeasurement("unilateral"))
        assertEquals("16 kg × 10/side", set("16", reps = 10).compactMeasurement("unilateral"))
    }

    @Test fun previousSetMatchingKeepsUncheckedSlotsAndSkipsWarmUpsAndUnfinishedHistory() {
        val first = set("60", "lb", reps = 8)
        val second = set("70", "lb", reps = 7, kind = "drop")
        val third = set("75", "lb", reps = 6)
        val earlier = workout("earlier", "Push", 1, listOf(WorkoutExercise("bench", sets = listOf(
            set("25", reps = 20, kind = "warm-up"), first, set("100", reps = 10, done = false), second, third,
        ))), status = "detached")
        val warmUp = workout("warm", "Push", 2, listOf(WorkoutExercise("bench", sets = listOf(set("30", reps = 8, kind = "warm-up")))))
        val sameTime = workout("tied", "Push", 3, listOf(WorkoutExercise("bench", sets = listOf(set("999", reps = 8)))))
        val exercise = WorkoutExercise("bench", sets = listOf(
            set("20", reps = 20, kind = "warm-up"), set("70", reps = 8), set("70", reps = 8, done = false), set("75", reps = 7),
        ))
        val current = workout("current", "Push", 3, listOf(exercise), status = "active")
        val future = workout("future", "Push", 4, sameTime.exercises)
        val previous = snapshot(listOf(future, earlier, warmUp, sameTime, current)).previous(current, "bench")
        val matched = exercise.sets.matchPreviousSets(previous)

        assertEquals(listOf(null, first, second, third), matched)
        assertEquals(matched, exercise.sets.map { it.copy(done = true) }.matchPreviousSets(previous))
        val copy = second.copy(id = "known", notes = "Old note", completed = "2026-12-01T10:10:00Z").copyForNewSet()
        assertEquals(WorkoutSet(weight = "70", unit = "lb", reps = 7), copy)
    }

    @Test fun chartChangeDisplaysSignedValueAndOmitsTheFirstPoint() {
        assertNull(workoutChartChange(70.0, null) { "kg" })
        assertEquals("+70 kg vs previous", workoutChartChange(2030.0, 1960.0) { "kg" })
        assertEquals("−1 rep vs previous", workoutChartChange(8.0, 9.0) { if (it == 1.0) "rep" else "reps" })
        assertEquals("No change", workoutChartChange(50.0, 50.0) { "kg" })
        assertEquals("+0.001 kg vs previous", workoutChartChange(9.001, 9.0) { "kg" })
    }

    private fun workout(id: String, name: String, day: Int, exercises: List<WorkoutExercise>, status: String = "finished") =
        Workout(id, name, status = status, start = "2026-12-0${day}T10:00:00Z", exercises = exercises)

    private fun set(weight: String, unit: String = "kg", reps: Int, kind: String = "working", done: Boolean = true) =
        WorkoutSet(weight = weight, unit = unit, reps = reps, kind = kind, done = done)

    private fun snapshot(workouts: List<Workout>) = WorkoutSnapshot(1, enabled = true, library = mapOf(
        "bench" to ExerciseDefinition("Barbell bench press", "Barbell", mode = "total"),
        "press" to ExerciseDefinition("Shoulder press", "Dumbbell", mode = "per hand"),
        "pull" to ExerciseDefinition("Assisted pull-up", "Machine", mode = "assisted"),
        "row" to ExerciseDefinition("Single-arm row", "Dumbbell", mode = "unilateral"),
        "plank" to ExerciseDefinition("Plank", "Floor", mode = "seconds"),
        "push" to ExerciseDefinition("Push-up", "Floor", mode = "bodyweight"),
    ), workouts = workouts.associateBy { it.id })
}
