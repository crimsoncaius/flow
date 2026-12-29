package com.timebox.android.ui.workouts

import com.timebox.android.data.workouts.WorkoutSet
import java.math.BigDecimal
import kotlinx.serialization.Serializable

private val maximumWorkoutLoad = BigDecimal("999999.999")

@Serializable
internal data class WorkoutSetDraft(
    val source: WorkoutSet,
    val weight: String = source.weight.orEmpty(),
    val reps: String = source.reps?.toString().orEmpty(),
    val left: String = source.leftReps?.toString().orEmpty(),
    val right: String = source.rightReps?.toString().orEmpty(),
    val seconds: String = source.seconds?.toString().orEmpty(),
    val split: Boolean = source.leftReps != null || source.rightReps != null,
    val kind: String = source.kind,
    val notes: String = source.notes,
    val unit: String = source.unit,
    val touched: Boolean = false,
) {
    val id get() = source.id
    val load get() = weight.replace(',', '.').toBigDecimalOrNull()
        ?.takeIf { it.signum() >= 0 && it.scale() <= 3 && it <= maximumWorkoutLoad }

    val hasUnconfirmedInput get() = touched &&
        (listOf(weight, reps, left, right, seconds, notes).any { it.isNotBlank() } ||
            kind != "working" || split)

    fun withMeasurements(previous: WorkoutSet): WorkoutSetDraft = copy(
        weight = previous.weight.orEmpty(),
        reps = previous.reps?.toString().orEmpty(),
        left = previous.leftReps?.toString().orEmpty(),
        right = previous.rightReps?.toString().orEmpty(),
        seconds = previous.seconds?.toString().orEmpty(),
        split = previous.leftReps != null || previous.rightReps != null,
        unit = previous.unit,
    )

    fun validated(mode: String): WorkoutSet? {
        val weighted = mode.hasWorkoutLoad
        val load = load
        val enteredReps = reps.toIntOrNull()?.takeIf { it in 1..100000 }
        val leftReps = left.toIntOrNull()?.takeIf { it in 1..100000 }
        val rightReps = right.toIntOrNull()?.takeIf { it in 1..100000 }
        val duration = seconds.toIntOrNull()?.takeIf { it in 1..86400 }
        val valid = notes.length <= 2000 && (!weighted || load != null) && when {
            mode == "seconds" -> duration != null
            split -> (left.isBlank() || leftReps != null) && (right.isBlank() || rightReps != null) &&
                (leftReps != null || rightReps != null)
            else -> enteredReps != null
        }
        if (!valid) return null
        return source.copy(
            weight = load?.toPlainString().takeIf { weighted },
            reps = enteredReps.takeUnless { split || mode == "seconds" },
            leftReps = leftReps.takeIf { split },
            rightReps = rightReps.takeIf { split },
            seconds = duration.takeIf { mode == "seconds" },
            kind = kind, notes = notes, unit = unit,
        )
    }
}

internal val String.hasWorkoutLoad get() = this != "seconds" && this != "bodyweight"

internal val String.workoutLoadLabel get() = when (this) {
    "per hand" -> "Weight per hand"
    "added" -> "Added weight"
    "assisted" -> "Assistance"
    else -> "Weight"
}

internal val String.workoutRepsLabel get() = if (this == "unilateral") "Reps per side" else "Reps"

// A confirmation can move a different draft under the same fingertip.
internal data class SetConfirmation(val number: Int, val id: String, val timeMs: Long) {
    fun replacesRecentRow(previous: SetConfirmation?): Boolean =
        previous != null && previous.number == number && previous.id != id && timeMs - previous.timeMs < 400
}
