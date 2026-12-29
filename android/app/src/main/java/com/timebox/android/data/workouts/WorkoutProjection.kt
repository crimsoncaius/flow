package com.timebox.android.data.workouts

import com.timebox.android.data.parseActivityInstant
import java.time.temporal.ChronoUnit
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonPrimitive

internal fun JsonObject.text(key: String) = this[key]?.jsonPrimitive?.contentOrNull
internal fun JsonObject.number(key: String) = this[key]?.jsonPrimitive?.intOrNull
internal fun JsonObject.flag(key: String) = this[key]?.jsonPrimitive?.booleanOrNull
private fun JsonObject.ids(key: String) = (this[key] as? JsonArray)?.mapNotNull { it.jsonPrimitive.contentOrNull }.orEmpty()
internal fun WorkoutSet.payload(): JsonObject =
    JsonObject(workoutJson.encodeToJsonElement(WorkoutSet.serializer(), this).let { it as JsonObject } - "completed" - (if (id.isEmpty()) "id" else ""))

internal fun WorkoutSnapshot.project(command: JsonObject): WorkoutSnapshot {
    val action = command.text("action")
    val at = command.text("at") ?: return this
    val operation = command.text("operation_id") ?: return this
    val target = command.text("workout")
    val exercise = command.text("exercise")
    fun Workout.stopped() = copy(status = "finished", end = at, intervals = intervals.map {
        if (it.end == null) it.copy(end = at) else it
    })
    fun changed(id: String?, update: (Workout) -> Workout): WorkoutSnapshot {
        val workout = workouts[id] ?: return this
        return copy(workouts = workouts + (workout.id to update(workout)))
    }

    val next = when (action) {
        "configure" -> {
            val patch = (command["settings"] as? JsonObject).orEmpty()
            val merged = (workoutJson.encodeToJsonElement(WorkoutSettings.serializer(), settings) as JsonObject) + patch
            copy(enabled = (command["settings"] as? JsonObject)?.flag("enabled") ?: enabled,
                settings = workoutJson.decodeFromJsonElement(WorkoutSettings.serializer(), JsonObject(merged)))
        }
        "start", "historical" -> {
            val resume = workouts[command.text("resume")]
            val repeat = workouts[command.text("repeat")]
            val start = command.text("start") ?: at
            val end = command.text("end")
            val id = resume?.id ?: operation
            val status = if (action == "start") "active" else "finished"
            val interval = WorkoutInterval(-1, start, end)
            val requestedTemplate = command.text("template_id")
            val template = templates[requestedTemplate]
            val plannedIds = command.ids("planned_ids")
            if (requestedTemplate != null && (template == null || template.version != command.number("template_version") ||
                    template.exercises.sumOf { it.sets.size } != plannedIds.size || plannedIds.toSet().size != plannedIds.size)) return this
            val performedOnly = command.flag("performed_only") == true
            val inheritedTemplateId = repeat?.templateId.takeIf { performedOnly }
            val repeatedExercises = if (performedOnly) repeat?.performedExercises else repeat?.exercises
            val pending = resume?.copy(status = status, end = end, intervals = resume.intervals + interval)
                ?: Workout(id, template?.name ?: command.text("name") ?: templates[inheritedTemplateId]?.name
                    ?: repeat?.name.takeUnless { performedOnly } ?: defaultName(start),
                    status = status, start = start, end = end,
                    taskTypeId = command.number("task_type_id") ?: settings.taskTypeIds.firstOrNull(),
                    intervals = listOf(interval),
                    exercises = template?.plannedExercises(plannedIds) ?: repeatedExercises.orEmpty().map { WorkoutExercise(it.id) },
                    templateId = template?.id ?: inheritedTemplateId,
                    templateVersion = template?.version ?: repeat?.templateVersion.takeIf { performedOnly },
                    plannedIds = plannedIds)
            val before = if (action == "start") active?.let { workouts + (it.id to it.stopped()) } ?: workouts else workouts
            copy(workouts = before + (id to pending), current = if (action == "start") null else current)
        }
        "finish" -> changed(target) { workout ->
            val stopped = workout.stopped()
            if (workout.plannedIds.isEmpty()) stopped else stopped.copy(
                exercises = stopped.exercises.map { row ->
                    row.copy(sets = row.sets.filter { it.done || it.id !in workout.plannedIds })
                },
                plannedIds = emptyList(),
            )
        }.copy(current = null)
        "save_template" -> {
            val workout = workouts[target]?.takeUnless { it.status == "active" } ?: return this
            val plan = workout.templateExercises()
            if (plan.isEmpty() || !templateVersionMatches(command)) return this
            val existing = templates[command.text("template_id")]
            val template = if (existing == null) {
                val name = command.text("name")?.trim()?.takeIf { it.isNotEmpty() } ?: return this
                WorkoutTemplate(operation, name, 1, plan)
            } else existing.copy(version = existing.version + 1, exercises = plan)
            changed(target) { it.copy(templateId = template.id, templateVersion = template.version) }
                .copy(templates = templates + (template.id to template))
        }
        "discard" -> copy(workouts = workouts - target.orEmpty(), current = if (active?.id == target) null else current)
        "create" -> command["custom"]?.let {
            copy(library = library + (operation to workoutJson.decodeFromJsonElement(ExerciseDefinition.serializer(), it)))
        } ?: this
        "add" -> changed(target) { workout ->
            val ids = (command.ids("exercises") + listOfNotNull(exercise)).distinct()
            workout.copy(exercises = workout.exercises + ids.filter { id -> workout.exercises.none { it.id == id } }.map { WorkoutExercise(it) })
        }
        "move" -> changed(target) { workout ->
            val items = workout.exercises.toMutableList()
            workout.exercises.firstOrNull { it.id == exercise }?.let {
                items.remove(it)
                items.add((command.number("position") ?: items.size).coerceIn(0, items.size), it)
            }
            workout.copy(exercises = items)
        }
        "remove" -> changed(target) { it.copy(exercises = it.exercises.filterNot { row -> row.id == exercise }) }
        "replace" -> {
            if (!canReplaceExercise(command)) return this
            val replacement = command.text("replacement") ?: return this
            changed(target) { workout ->
                workout.copy(exercises = workout.exercises.map { row ->
                    if (row.id == exercise) WorkoutExercise(replacement) else row
                })
            }
        }
        "update" -> changed(target) { workout ->
            if (exercise == null) workout.copy(
                name = command.text("name") ?: workout.name,
                notes = command.text("notes") ?: workout.notes,
                partial = command.flag("partial") ?: workout.partial,
            ) else workout.copy(exercises = workout.exercises.map {
                if (it.id == exercise) it.copy(notes = command.text("notes") ?: it.notes) else it
            })
        }
        "log", "edit", "delete" -> changed(target) { workout ->
            val setId = command.text("set_id")
            val entries = (command["sets"] as? JsonArray).orEmpty().map {
                workoutJson.decodeFromJsonElement(WorkoutSet.serializer(), it)
            }
            workout.copy(exercises = workout.exercises.map { row ->
                if (row.id != exercise) row else row.copy(sets = when (action) {
                    "log" -> row.sets + entries.filterNot { incoming -> row.sets.any { it.id == incoming.id } }
                        .map { set -> set.copy(completed = at.takeIf { set.done }) }
                    "edit" -> row.sets.map { old ->
                        if (old.id == setId && entries.size == 1) entries.single().let { it.copy(id = old.id, completed = (old.completed ?: at).takeIf { _ -> it.done }) }
                        else old
                    }
                    else -> row.sets.filterNot { it.id == setId }
                })
            })
        }
        "merge" -> {
            val otherId = command.text("other")
            val other = workouts[otherId] ?: return this
            changed(target) { older ->
                val byId = (older.exercises + other.exercises).groupBy { it.id }
                older.copy(status = other.status, activity = other.activity, end = other.end,
                    intervals = older.intervals + other.intervals, exercises = byId.values.map { rows ->
                        rows.first().copy(sets = rows.flatMap { it.sets })
                    })
            }.let { it.copy(workouts = it.workouts - other.id) }
        }
        "relink" -> {
            val other = command.number("attach")?.let(::linked) ?: return this
            changed(target) { it.copy(activity = other.activity, status = other.status, start = other.start,
                end = other.end, intervals = other.intervals, taskTypeId = other.taskTypeId) }
                .let { it.copy(workouts = it.workouts - other.id) }
        }
        else -> this
    }
    return next.copy(workouts = next.workouts.mapValues { (id, workout) ->
        val old = workouts[id]
        if (workout == old && settings.unit == next.settings.unit) workout else workout.copy(
            exercises = workout.exercises.map { row ->
                if (settings.unit == next.settings.unit && row == old?.exercises?.find { it.id == row.id }) row
                else row.copy(metrics = row.sets.measure(next.library[row.id]?.mode ?: "total", next.settings.unit))
            },
        )
    })
}

internal fun WorkoutSnapshot.conflictScope(command: JsonObject, canonicalCompletion: Boolean = true): String {
    val workout = workouts[command.text("workout")]
    val exercise = workout?.exercises?.find { it.id == command.text("exercise") }
    val action = command.text("action")
    val refs: List<Any?> = when (action) {
        "configure" -> {
            val patch = command["settings"] as? JsonObject
            val values = workoutJson.encodeToJsonElement(WorkoutSettings.serializer(), settings) as JsonObject
            listOf(enabled.takeIf { patch?.contains("enabled") == true }, patch?.keys?.map { values[it] })
        }
        "start" -> {
            val template = command.text("template_id")?.let { id -> listOf(id, templates[id]?.version) }.orEmpty()
            val repeat = workouts[command.text("repeat")].takeIf { command.flag("performed_only") == true }
            val performed = if (command.flag("performed_only") == true) {
                listOf(repeat?.status, repeat?.templateId, repeat?.templateVersion, repeat?.performedExercises?.map { it.id })
            } else emptyList()
            listOf(current, active?.id, workouts[command.text("resume")]?.status) + template + performed
        }
        "save_template" -> listOf(workout?.status, workout?.templateId, workout?.templateVersion,
            workout?.templateExercises()?.map { row -> row.copy(sets = row.sets.map(WorkoutSet::comparable)) },
            templates[command.text("template_id")]?.version)
        "replace" -> listOf(workout?.status, workout?.exercises?.map { it.id }, exercise?.notes?.trim(),
            exercise?.sets?.map { it.comparable().copy(completed = null) })
        "finish" -> listOf(workout?.status, active?.id)
        "discard" -> listOf(workout?.status, workout?.name, workout?.notes?.trim(), workout?.partial, workout?.timeScope(),
            workout?.exercises?.map { listOf(it.id, it.notes.trim(), it.sets.map(WorkoutSet::comparable)) })
        "merge", "relink" -> listOf(workout?.status, workout?.name, workout?.notes, workout?.partial,
            workout?.exercises?.map { row ->
                val sets = if (canonicalCompletion) row.sets.map { set ->
                    set.copy(completed = set.completed?.let { timestamp ->
                        runCatching { parseActivityInstant(timestamp).toString() }.getOrDefault(timestamp)
                    })
                } else row.sets
                row.copy(sets = sets, metrics = WorkoutMetrics(), records = emptyList())
            }, workouts[command.text("other")]?.id)
        "update" -> if (command.containsKey("exercise")) listOf(exercise?.notes, exercise?.id)
            else listOf(workout?.id, workout?.name.takeIf { command.containsKey("name") },
                workout?.notes.takeIf { command.containsKey("notes") }, workout?.partial.takeIf { command.containsKey("partial") })
        "edit", "delete" -> listOf(exercise?.sets?.find { it.id == command.text("set_id") }?.comparable()?.copy(completed = null))
        "remove" -> listOf(exercise?.id, exercise?.notes?.trim(), exercise?.sets?.map { it.comparable().copy(completed = null) })
        "move" -> listOf(workout?.exercises?.map { it.id })
        "log" -> listOf(exercise?.id)
        "add" -> listOf(workout?.id)
        else -> emptyList()
    }
    return workoutJson.encodeToString(refs.map { it?.toString() })
}

internal fun WorkoutSnapshot.templateVersionMatches(command: JsonObject): Boolean {
    val id = command.text("template_id") ?: return true
    val version = command.number("template_version") ?: return false
    if (templates[id]?.version != version) return false
    if (command.text("action") != "save_template") return true
    val workout = workouts[command.text("workout")] ?: return false
    return workout.templateId == id && workout.templateVersion == version
}

internal fun WorkoutSnapshot.canReplaceExercise(command: JsonObject): Boolean {
    val workout = workouts[command.text("workout")]?.takeIf { it.status == "active" } ?: return false
    val old = workout.exercises.find { it.id == command.text("exercise") } ?: return false
    val replacement = command.text("replacement") ?: return false
    return old.sets.none(WorkoutSet::done) && replacement in library && workout.exercises.none { it.id == replacement }
}

/** An open set editor holds the version it loaded. A sync since then is a conflict to review. */
internal fun WorkoutSnapshot.observedScope(command: JsonObject): String {
    val loaded = (command["expected_set"] as? JsonObject)?.let { workoutJson.decodeFromJsonElement(WorkoutSet.serializer(), it) }
        ?: return conflictScope(command)
    val workout = workouts[command.text("workout")] ?: return conflictScope(command)
    return copy(workouts = workouts + (workout.id to workout.copy(exercises = workout.exercises.map { row ->
        if (row.id != command.text("exercise")) row
        else row.copy(sets = row.sets.filterNot { it.id == loaded.id } + loaded)
    }))).conflictScope(command)
}

/** The same set as the server stores it, whichever client wrote it. */
internal fun WorkoutSet.comparable() = copy(notes = notes.trim(), completed = canonicalInstant(completed),
    weight = weight?.let { it.toBigDecimalOrNull()?.stripTrailingZeros()?.toPlainString() ?: it })

internal fun Workout.timeScope() = intervals.map { canonicalInstant(it.start) to canonicalInstant(it.end) }

// The server keeps microseconds.
private fun canonicalInstant(value: String?) =
    value?.let { runCatching { parseActivityInstant(it).truncatedTo(ChronoUnit.MICROS).toString() }.getOrDefault(it) }

internal fun WorkoutSnapshot.previousSet(command: JsonObject): WorkoutSet? = workouts[command.text("workout")]
    ?.exercises?.firstOrNull { it.id == command.text("exercise") }?.sets?.firstOrNull { it.id == command.text("set_id") }
