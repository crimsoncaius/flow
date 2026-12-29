package com.timebox.android.ui.workouts

import com.timebox.android.data.workouts.WorkoutSet
import org.junit.Assert.*
import org.junit.Test

class WorkoutSetDraftTest {
    @Test fun onlyTouchedDraftsWithInputNeedFinishConfirmation() {
        val suggestion = WorkoutSetDraft(WorkoutSet(weight = "42", reps = 8))
        assertFalse(suggestion.hasUnconfirmedInput)
        assertFalse(WorkoutSetDraft(WorkoutSet(), touched = true).hasUnconfirmedInput)
        assertFalse(WorkoutSetDraft(WorkoutSet(), unit = "lb", touched = true).hasUnconfirmedInput)
        assertTrue(suggestion.copy(touched = true, reps = "0").hasUnconfirmedInput)
        assertTrue(WorkoutSetDraft(WorkoutSet(), kind = "warm-up", touched = true).hasUnconfirmedInput)
    }

    @Test fun copyingPreviousMeasurementsRetainsDraftIdentityAndOptions() {
        val draft = WorkoutSetDraft(WorkoutSet(id = "draft", kind = "drop", notes = "Slow descent"))
            .withMeasurements(WorkoutSet(id = "previous", weight = "55.25", unit = "lb", leftReps = 8, rightReps = 7))
        val set = checkNotNull(draft.validated("unilateral"))
        assertEquals("draft", set.id)
        assertEquals("55.25", set.weight)
        assertEquals("lb", set.unit)
        assertEquals(8, set.leftReps)
        assertEquals(7, set.rightReps)
        assertNull(set.reps)
        assertEquals("drop", set.kind)
        assertEquals("Slow descent", set.notes)
    }

    @Test fun sharedValidatorChecksEachModeAndAllowsOneSidedEntries() {
        val draft = WorkoutSetDraft(WorkoutSet(id = "draft"))
        assertNull(draft.copy(weight = "1.0001", reps = "5").validated("total"))
        assertNull(draft.copy(weight = "1000000", reps = "5").validated("total"))
        assertEquals("1.25", draft.copy(weight = "1,25", reps = "5").validated("assisted")?.weight)
        assertEquals(5, draft.copy(reps = "5").validated("bodyweight")?.reps)
        assertEquals(60, draft.copy(seconds = "60").validated("seconds")?.seconds)
        assertNull(draft.copy(seconds = "86401").validated("seconds"))
        assertEquals(5, draft.copy(weight = "0", split = true, left = "5").validated("unilateral")?.leftReps)
        assertNull(draft.copy(weight = "0", split = true, left = "5", right = "0").validated("unilateral"))
    }

    @Test fun rapidSecondTapCannotConfirmTheRowThatJustMovedIntoPlace() {
        val previous = SetConfirmation(2, "b", 1000)
        assertTrue(SetConfirmation(2, "a", 1150).replacesRecentRow(previous))
        assertFalse(SetConfirmation(3, "c", 1150).replacesRecentRow(previous))
        assertFalse(SetConfirmation(2, "a", 1500).replacesRecentRow(previous))
    }
}
