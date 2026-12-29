package com.timebox.android.ui.workouts

import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import com.timebox.android.data.workouts.Workout
import com.timebox.android.data.workouts.WorkoutPlan
import com.timebox.android.data.workouts.WorkoutSnapshot
import com.timebox.android.data.workouts.WorkoutTemplate
import com.timebox.android.ui.theme.TimeboxTheme
import java.util.UUID
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

internal data class WorkoutStartIntent(
    val fields: JsonObject, val seen: WorkoutSnapshot, val resumeId: String?,
) {
    val requiresSwitch get() = seen.current != null || seen.active != null
}

internal fun WorkoutSnapshot.startIntent(
    template: WorkoutTemplate? = null,
    repeat: Workout? = null,
    resume: Workout? = null,
    plan: WorkoutPlan? = null,
): WorkoutStartIntent? {
    val type = plan?.taskTypeId ?: linkedWorkoutTypes.startType((resume ?: repeat)?.taskTypeId) ?: return null
    val fields = buildJsonObject {
        put("task_type_id", type)
        put("expected_current", current?.let(::JsonPrimitive) ?: JsonNull)
        plan?.let { put("planned_block_id", it.id) }
        resume?.let { put("resume", it.id) }
        repeat?.let {
            put("repeat", it.id)
            put("performed_only", true)
        }
        template?.let {
            put("template_id", it.id)
            put("template_version", it.version)
            put("planned_ids", JsonArray(it.exercises.flatMap { exercise ->
                exercise.sets.map { JsonPrimitive(UUID.randomUUID().toString()) }
            }))
        }
    }
    return WorkoutStartIntent(fields, this, resume?.id)
}

internal enum class WorkoutStartPicker(val title: String) {
    Template("Start from template"),
    Repeat("Repeat previous workout"),
    Plan("Use planned workout"),
    Resume("Resume workout");

    fun availableIn(snapshot: WorkoutSnapshot) = when (this) {
        Template -> snapshot.templates.isNotEmpty()
        Repeat -> snapshot.history.any(Workout::canRepeat)
        Plan -> snapshot.plans.isNotEmpty()
        Resume -> snapshot.history.any(Workout::resumable)
    }
}

@Composable
internal fun WorkoutStartChoices(
    snapshot: WorkoutSnapshot,
    picker: WorkoutStartPicker,
    repeatFromDetail: Workout?,
    close: () -> Unit,
    onSelect: (WorkoutStartIntent?) -> Unit,
) {
    var planId by rememberSaveable(picker) { mutableStateOf<Int?>(null) }
    val plan = snapshot.plans.find { it.id == planId }
    WorkoutSheet(picker.title, close) {
        if (picker in listOf(WorkoutStartPicker.Template, WorkoutStartPicker.Repeat) && snapshot.plans.isNotEmpty()) {
            WorkoutChoiceMenu(plan?.name ?: "Use planned workout", listOf(null) + snapshot.plans,
                { it?.let { "${it.name} · ${snapshot.recordDate(it.start)}" } ?: "No planned workout" }) { planId = it?.id }
        }
        when (picker) {
            WorkoutStartPicker.Template -> snapshot.templates.values.sortedBy { it.name.lowercase() }.forEach { template ->
                WorkoutStartOption(template.name, snapshot.exercisePreview(template.exercises)) {
                    onSelect(snapshot.startIntent(template = template, plan = plan))
                }
            }
            WorkoutStartPicker.Repeat -> (repeatFromDetail?.let(::listOf) ?: snapshot.history)
                .filter(Workout::canRepeat).forEach { workout ->
                WorkoutStartOption(workout.name, "${snapshot.recordDate(workout.start)} · ${snapshot.exercisePreview(workout.performedExercises)}") {
                    onSelect(snapshot.startIntent(repeat = workout, plan = plan))
                }
            }
            WorkoutStartPicker.Plan -> snapshot.plans.forEach { plan ->
                WorkoutStartOption(plan.name, snapshot.recordDate(plan.start)) { onSelect(snapshot.startIntent(plan = plan)) }
            }
            WorkoutStartPicker.Resume -> snapshot.history.filter(Workout::resumable).forEach { workout ->
                WorkoutStartOption(workout.name, snapshot.recordDate(workout.start)) { onSelect(snapshot.startIntent(resume = workout)) }
            }
        }
    }
}

@Composable
private fun WorkoutStartOption(title: String, detail: String, onClick: () -> Unit) {
    WorkoutBrowseRow(onClick = onClick) {
        Text(title, style = TimeboxTheme.type.label)
        Text(detail, style = TimeboxTheme.type.bodySmall, color = TimeboxTheme.colors.onVariant)
    }
}
