package com.timebox.android.data.workouts

import com.timebox.android.ui.workouts.startIntent
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test

class WorkoutTemplateTest {
    private val warmUp = WorkoutSet("warm", "35", reps = 8, kind = "warm-up", notes = "Private note", completed = firstDay.toString())
    private val working = WorkoutSet("work", "55", reps = 10, completed = firstDay.toString())
    private val unconfirmed = WorkoutSet("planned", "55", reps = 9, done = false)
    private val source = Workout("history", "Historical name", status = "finished", start = firstDay.toString(),
        exercises = listOf(WorkoutExercise("bench", notes = "Bench notes", sets = listOf(warmUp, working, unconfirmed)),
            WorkoutExercise("press", sets = listOf(unconfirmed))))
    private val template = WorkoutTemplate("template", "Bench day", 1, source.templateExercises())
    private val base = initial.copy(timezone = "Asia/Singapore", types = listOf(WorkoutChoice(12, "Gym")),
        workouts = mapOf(source.id to source), templates = mapOf(template.id to template))

    @Test fun namingFollowsLocalStartAndKeepsHistoricalNames() {
        assertEquals("Morning Workout", base.defaultName("2026-12-10T03:59:59Z"))
        assertEquals("Afternoon Workout", base.defaultName("2026-12-10T04:00:00Z"))
        assertEquals("Afternoon Workout", base.defaultName("2026-12-10T09:59:59Z"))
        assertEquals("Evening Workout", base.defaultName("2026-12-10T10:00:00Z"))
        val start = base.project(command("start", "session", base.startIntent()!!.fields))
        assertEquals("Evening Workout", start.active!!.name)
        assertEquals(12, start.active!!.taskTypeId)
        assertEquals("Historical name", start.workouts.getValue(source.id).name)
    }

    @Test fun repeatCopiesOnlyPerformedExercisesAndPreservesTemplateAssociation() {
        val workout = source.copy(templateId = template.id, templateVersion = template.version)
        val snapshot = base.copy(workouts = mapOf(workout.id to workout))
        val start = snapshot.project(command("start", "repeat", snapshot.startIntent(repeat = workout)!!.fields))
        assertEquals(listOf(WorkoutExercise("bench")), start.active!!.exercises)
        assertEquals(template.id, start.active!!.templateId)
        assertEquals(template.version, start.active!!.templateVersion)
        assertEquals(template.name, start.active!!.name)
    }

    @Test fun templateStartKeepsPlannedIdsAcrossRestartThenFinishesWithPerformedSets() = runTest {
        val service = WorkoutService().apply { snapshot = base }
        val storage = JournalStorage()
        fun open() = WorkoutStore(service::read, service::post, storage, now = { firstDay })
        val store = open()
        store.refresh()
        service.online = false
        val intent = base.startIntent(template = template)!!
        val workoutId = store.enqueue("start", intent.fields, seen = intent.seen)!!
        val local = store.state.value.snapshot!!.active!!
        val openedIds = local.plannedIds
        assertEquals(2, openedIds.distinct().size)
        assertEquals(0, local.completedSets)
        assertEquals(openedIds, local.exercises.single().sets.map { it.id })

        val old = local.exercises.single().sets.last()
        store.enqueue("edit", buildJsonObject {
            put("workout", workoutId)
            put("exercise", "bench")
            put("set_id", old.id)
            put("expected_set", workoutJson.encodeToJsonElement(WorkoutSet.serializer(), old))
            putJsonArray("sets") { add(old.copy(reps = 12, done = true).payload()) }
        })
        store.enqueue("finish", buildJsonObject { put("workout", workoutId) })
        assertEquals(listOf(old.id), store.state.value.snapshot!!.workouts.getValue(workoutId).exercises.single().sets.map { it.id })

        service.online = true
        val reopened = open()
        reopened.refresh()
        val saved = service.snapshot.workouts.getValue(workoutId)
        assertEquals(0, reopened.state.value.pending)
        assertTrue(saved.plannedIds.isEmpty())
        assertEquals(template.name, saved.name)
        assertEquals(old.id, saved.exercises.single().sets.single().id)
        assertEquals(12, saved.exercises.single().sets.single().reps)
        assertEquals(template, service.snapshot.templates.getValue(template.id))
    }

    @Test fun saveAndUpdateTemplateStripPersonalDetailsAndIgnoreUnconfirmedRows() {
        val created = base.project(command("save_template", "new", buildJsonObject {
            put("workout", source.id)
            put("name", "New bench plan")
        }))
        val stored = created.templates.getValue("new")
        assertEquals("Historical name", created.workouts.getValue(source.id).name)
        assertEquals("new", created.workouts.getValue(source.id).templateId)
        assertEquals(listOf("warm-up", "working"), stored.exercises.single().sets.map { it.kind })
        assertTrue(stored.exercises.single().notes.isEmpty())
        assertTrue(stored.exercises.single().sets.all { !it.done && it.notes.isEmpty() && it.id.isEmpty() && it.completed == null })

        val updated = created.project(command("save_template", "update", buildJsonObject {
            put("workout", source.id)
            put("template_id", "new")
            put("template_version", 1)
        }))
        assertEquals(stored.copy(version = 2), updated.templates.getValue("new"))
        assertEquals(2, updated.workouts.getValue(source.id).templateVersion)
    }

    @Test fun templateVersionChangeHoldsOfflineStartWithoutRebasingThePlannedIds() = runTest {
        val service = WorkoutService().apply { snapshot = base }
        val store = WorkoutStore(service::read, service::post, JournalStorage(), now = { firstDay })
        store.refresh()
        val intent = base.startIntent(template = template)!!
        store.enqueue("start", intent.fields, seen = intent.seen)
        service.snapshot = base.copy(revision = base.revision + 1,
            templates = mapOf(template.id to template.copy(version = template.version + 1)))
        store.refresh()
        val review = store.state.value.review!!
        assertFalse(review.canRetry)
        assertEquals(intent.fields["planned_ids"], review.command["planned_ids"])
        assertNull(store.state.value.snapshot!!.active)
        store.resolve(review, retry = false)
        assertEquals(0, store.state.value.pending)
    }

    @Test fun replacingUnperformedExerciseKeepsItsPositionAndDoesNotChangeTemplate() {
        val workout = source.copy(status = "active", exercises = listOf(WorkoutExercise("bench", sets = listOf(unconfirmed)),
            WorkoutExercise("third", sets = listOf(working))))
        val snapshot = base.copy(workouts = mapOf(workout.id to workout))
        val replace = command("replace", "replace", buildJsonObject {
            put("workout", workout.id)
            put("exercise", "bench")
            put("replacement", "press")
        })
        val result = snapshot.project(replace)
        assertEquals(listOf("press", "third"), result.active!!.exercises.map { it.id })
        assertTrue(result.active!!.exercises.first().sets.isEmpty())
        val performed = workout.copy(exercises = listOf(WorkoutExercise("bench", sets = listOf(working))))
        val performedSnapshot = snapshot.copy(workouts = mapOf(workout.id to performed))
        assertEquals(performedSnapshot, performedSnapshot.project(replace))
        assertEquals(snapshot.templates, result.templates)
    }

    private fun command(action: String, operation: String, fields: JsonObject) = JsonObject(fields + mapOf(
        "action" to JsonPrimitive(action), "operation_id" to JsonPrimitive(operation), "at" to JsonPrimitive(firstDay.toString()),
    ))
}
