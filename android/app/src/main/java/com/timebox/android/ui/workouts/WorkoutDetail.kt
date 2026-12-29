package com.timebox.android.ui.workouts

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ShowChart
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.ChevronRight
import androidx.compose.material.icons.outlined.ExpandMore
import androidx.compose.material.icons.outlined.Timer
import androidx.compose.material.icons.outlined.MoreVert
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.mapSaver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.timebox.android.data.workouts.*
import com.timebox.android.ui.elapsedDurationSeconds
import com.timebox.android.ui.components.DialogTone
import com.timebox.android.ui.components.SheetPrimary
import com.timebox.android.ui.components.TimeboxDialog
import com.timebox.android.ui.theme.TimeboxTheme
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.format.DateTimeFormatter
import java.util.UUID
import kotlinx.coroutines.launch
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.*

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun WorkoutDetail(
    snapshot: WorkoutSnapshot, workout: Workout, state: WorkoutState, store: WorkoutStore, action: WorkoutAction,
    back: () -> Unit, openDay: () -> Unit, repeat: () -> Unit, compare: () -> Unit,
    openExercise: (String) -> Unit, onFinish: () -> Unit,
) {
    val now = workoutNow()
    val active = workout.status == "active"
    val scope = rememberCoroutineScope()
    var adding by rememberSaveable(workout.id) { mutableStateOf(false) }
    var menu by remember { mutableStateOf(false) }
    var details by rememberSaveable(workout.id) { mutableStateOf(false) }
    var saveTemplate by rememberSaveable(workout.id) { mutableStateOf(false) }
    var updateTemplate by remember(workout.id) { mutableStateOf<WorkoutSnapshot?>(null) }
    var updatingTemplate by remember(workout.id) { mutableStateOf(false) }
    // The version listed in the dialog. A sync underneath must not widen what gets deleted.
    var discard by remember(workout.id) { mutableStateOf<WorkoutSnapshot?>(null) }
    var deleteTime by remember { mutableStateOf(false) }
    var recovery by rememberSaveable(workout.id) { mutableStateOf(false) }
    var merge by remember { mutableStateOf(false) }
    var startRest by remember { mutableStateOf(false) }
    val drafts = rememberSaveable(workout.id, saver = draftSaver) { mutableStateMapOf<String, List<WorkoutSetDraft>>() }
    val submitting = remember(workout.id) { mutableStateMapOf<String, Unit>() }
    var discardDrafts by rememberSaveable(workout.id) { mutableStateOf(false) }
    val otherActive = snapshot.active?.takeIf { it.id != workout.id && workout.resumable }
    fun change(name: String, extra: Map<String, JsonElement> = emptyMap(), seen: WorkoutSnapshot? = null, onSaved: (String) -> Unit = {}) =
        action.send(name, extra + ("workout" to JsonPrimitive(workout.id)), seen, onSaved)

    fun finish() = change("finish") { onFinish() }

    if (discardDrafts) TimeboxDialog(
        "Finish without unconfirmed sets?", "Only confirmed sets will be saved.",
        { discardDrafts = false }, SheetPrimary.Action("Finish workout") { discardDrafts = false; finish() },
        tone = DialogTone.Destructive,
    )

    Column(Modifier.fillMaxSize()) {
        Surface(color = TimeboxTheme.colors.raised) {
            Column(Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 4.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    WorkoutBack(back)
                    Text(workout.name, Modifier.weight(1f).padding(horizontal = 4.dp),
                        style = if (active) TimeboxTheme.type.label.copy(fontSize = 18.sp) else TimeboxTheme.type.screenTitle,
                        maxLines = 2, overflow = TextOverflow.Ellipsis)
                    if (active) WorkoutButton("Finish", enabled = submitting.isEmpty(), recorded = true) {
                        val hasChanges = workout.exercises.any { exercise ->
                            drafts[exercise.id].orEmpty().any { row ->
                                row.hasUnconfirmedInput && (row.source.done || exercise.sets.any { it.id == row.id && !it.done })
                            }
                        }
                        if (hasChanges) discardDrafts = true else finish()
                    }
                    Box {
                        IconButton(onClick = { menu = true }) { Icon(Icons.Outlined.MoreVert, "Workout options") }
                        DropdownMenu(menu, onDismissRequest = { menu = false }) {
                            DropdownMenuItem(text = { Text("Edit workout details") }, onClick = { menu = false; details = true })
                            if (workout.activity != null) DropdownMenuItem(text = { Text("Open linked day") }, onClick = { menu = false; openDay() })
                            if (!active) {
                                if (workout.canRepeat) {
                                    DropdownMenuItem(text = { Text("Repeat workout") }, onClick = { menu = false; repeat() })
                                }
                                if (workout.completedSets > 0) {
                                    if (workout.templateId != null) {
                                        DropdownMenuItem(text = { Text("Update template") }, onClick = {
                                            menu = false
                                            updateTemplate = snapshot
                                        })
                                    }
                                    DropdownMenuItem(text = { Text(if (workout.templateId == null) "Save as template" else "Save as new template") },
                                        onClick = { menu = false; saveTemplate = true })
                                }
                                DropdownMenuItem(text = { Text("Compare workouts") }, onClick = { menu = false; compare() })
                            }
                            if (workout.status == "detached") DropdownMenuItem(text = { Text("Reconnect workout") }, onClick = { menu = false; recovery = true })
                            if (otherActive != null) DropdownMenuItem(text = { Text("Merge with active workout") }, onClick = { menu = false; merge = true })
                            DropdownMenuItem(text = { Text("Discard workout", color = TimeboxTheme.colors.error) },
                                onClick = { menu = false; deleteTime = false; discard = snapshot })
                        }
                    }
                }
                if (!active) {
                    Text(snapshot.day(workout).format(DateTimeFormatter.ofPattern("EEE, d MMM yyyy")),
                        modifier = Modifier.padding(horizontal = 8.dp, vertical = 4.dp),
                        style = TimeboxTheme.type.label, color = TimeboxTheme.colors.onVariant)
                }
                Column(Modifier.padding(start = 8.dp, end = 8.dp, bottom = 6.dp)) {
                    WorkoutSessionTotals(workout, now, elapsedTag = "workoutElapsed")
                }
            }
        }
        // A transient sync card above the list would move every set on each tap.
        if (state.offline || state.issue != null || state.storageError != null) {
            Column(Modifier.padding(horizontal = 12.dp)) { WorkoutSyncNotice(state, store) }
        }
        LazyColumn(Modifier.weight(1f), contentPadding = PaddingValues(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            if (workout.notes.isNotEmpty() || workout.partial || workout.status == "detached") item {
                WorkoutCard {
                    if (workout.partial) Text("Partial workout", style = TimeboxTheme.type.bodySmall)
                    if (workout.notes.isNotEmpty()) Text(workout.notes, style = TimeboxTheme.type.body)
                    if (workout.status == "detached") TextButton(onClick = { recovery = true }) { Text("Reconnect workout") }
                }
            }
            if (workout.exercises.isEmpty()) item {
                Text(if (active) "Add an exercise to start logging sets." else "Time-only workout", style = TimeboxTheme.type.body)
            }
            itemsIndexed(workout.exercises, key = { _, exercise -> exercise.id }) { index, exercise ->
                val definition = snapshot.library[exercise.id] ?: return@itemsIndexed
                val previous = if (active) snapshot.previous(workout, exercise.id) else null
                ExerciseCard(snapshot, workout, exercise, definition, previous,
                    index, action, onHistory = { openExercise(exercise.id) },
                    onRest = { scope.launch { store.rest(exercise.id) } },
                    savedDrafts = drafts[exercise.id], updateDrafts = { drafts[exercise.id] = it },
                    dropDraft = { id -> drafts[exercise.id] = drafts[exercise.id].orEmpty().filterNot { it.id == id } },
                    clearDrafts = { drafts.remove(exercise.id) }, submitting = submitting,
                )
            }
        }
        val timer = state.rest?.takeIf { active }
        Surface(color = TimeboxTheme.colors.raised, modifier = Modifier.fillMaxWidth()) {
            Column(Modifier.padding(horizontal = 12.dp, vertical = 4.dp)) {
                if (timer != null) {
                    FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                        Text("Rest · ${workoutDuration(timer.deadline - now.epochSecond)}",
                            Modifier.align(Alignment.CenterVertically), color = TimeboxTheme.colors.done, style = TimeboxTheme.type.label.copy(fontFeatureSettings = "tnum"))
                        Row(Modifier.align(Alignment.CenterVertically)) {
                            TextButton(onClick = { scope.launch { store.rest(timer.exercise, -15) } }) { Text("−15 s") }
                            TextButton(onClick = { scope.launch { store.rest(timer.exercise, 15) } }) { Text("+15 s") }
                            TextButton(onClick = { scope.launch { store.clearRest(timer) } }) { Text("Skip") }
                        }
                    }
                }
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    FilledTonalButton(onClick = { adding = true }, modifier = Modifier.weight(1f),
                        colors = ButtonDefaults.filledTonalButtonColors(
                            containerColor = TimeboxTheme.colors.accent.copy(alpha = 0.12f), contentColor = TimeboxTheme.colors.accent
                        )) {
                        Icon(Icons.Outlined.Add, null, Modifier.size(18.dp))
                        Spacer(Modifier.width(4.dp))
                        Text("Add exercise")
                    }
                    if (active && timer == null) {
                        TextButton(enabled = workout.exercises.isNotEmpty(), onClick = {
                            if (workout.exercises.size == 1) scope.launch { store.rest(workout.exercises.single().id) }
                            else startRest = true
                        }) {
                            Icon(Icons.Outlined.Timer, null, Modifier.size(18.dp))
                            Spacer(Modifier.width(4.dp))
                            Text("Rest")
                        }
                    }
                }
            }
        }
    }
    if (startRest) WorkoutSheet("Start rest", { startRest = false }) {
        workout.exercises.forEach { exercise ->
            TextButton(onClick = { startRest = false; scope.launch { store.rest(exercise.id) } }) {
                Text(snapshot.library[exercise.id]?.name ?: exercise.id)
            }
        }
    }
    if (adding) {
        WorkoutSheet("Add exercises", { adding = false }) {
            ExercisePicker(snapshot, workout, action) { ids ->
                change("add", mapOf("exercises" to JsonArray(ids.map(::JsonPrimitive)))) { adding = false }
            }
        }
    }
    if (details) WorkoutDetailsSheet(snapshot, workout, action, close = { details = false })
    if (saveTemplate) WorkoutTemplateNameSheet(snapshot, workout, action) { saveTemplate = false }
    updateTemplate?.let { seen ->
        val source = seen.workouts[workout.id]
        val template = seen.templates[source?.templateId]
        val available = template != null && template.version == source?.templateVersion
        TimeboxDialog(
            if (available) "Update template?" else "Template has changed",
            if (available) "Use the completed sets from this workout for the next ${template?.name} workout."
            else "Save these sets as a new template to keep the current template.",
            { updateTemplate = null },
            if (available) SheetPrimary.Action("Update template") {
                if (!updatingTemplate && template != null) {
                    updatingTemplate = true
                    action("save_template", buildJsonObject {
                        put("workout", workout.id)
                        put("template_id", template.id)
                        put("template_version", template.version)
                    }, null, seen) { receipt ->
                        updatingTemplate = false
                        if (receipt != null) updateTemplate = null
                    }
                }
            } else SheetPrimary.Action("Save as new template") {
                updateTemplate = null
                saveTemplate = true
            },
        )
    }
    discard?.let { seen ->
        val reviewed = seen.workouts[workout.id] ?: return@let
        val time = if (deleteTime) "Its recorded time will be permanently deleted." else "Its recorded time will stay in Day."
        TimeboxDialog("Discard this workout?", "Its exercises, sets and notes will be deleted. $time",
            { discard = null }, SheetPrimary.Action("Discard workout") {
                change("discard", mapOf("delete_time" to JsonPrimitive(deleteTime)), seen) { discard = null; back() }
            }, tone = DialogTone.Destructive, content = {
                if (reviewed.activity != null) WorkoutToggle("Also delete recorded time", deleteTime) { deleteTime = it }
                WorkoutContentsList(remember(seen) { seen.contents(reviewed) })
            })
    }
    if (recovery) {
        val options = snapshot.history.filter { it.id != workout.id && it.activity != null && it.exercises.isEmpty() && it.intervals.size == 1 }
        WorkoutSheet("Reconnect workout", { recovery = false }) {
            Text("Reconnect the workout to an existing Actual Block, or restore its linked Task Type.")
            if (options.isNotEmpty()) WorkoutChoiceMenu("Choose recorded block", options, { "${it.name} · ${snapshot.recordDate(it.intervals.single().start)}" }) {
                change("relink", mapOf("attach" to JsonPrimitive(it.activity!!))) { recovery = false }
            }
            WorkoutButton("Restore linked Task Type") { change("relink", mapOf("restore_type" to JsonPrimitive(true))) { recovery = false } }
        }
    }
    if (merge && otherActive != null) {
        TimeboxDialog("Merge with active workout?", "Combine this workout with ${otherActive.name} and continue recording.",
            { merge = false }, SheetPrimary.Action("Merge workouts") {
                change("merge", mapOf("other" to JsonPrimitive(otherActive.id))) { merge = false }
            })
    }
}

private val draftSaver = mapSaver(
    save = { drafts: androidx.compose.runtime.snapshots.SnapshotStateMap<String, List<WorkoutSetDraft>> ->
        drafts.mapValues { workoutJson.encodeToString(it.value) }
    },
    restore = { saved ->
        saved.mapValues { workoutJson.decodeFromString<List<WorkoutSetDraft>>(it.value as String) }
            .toList().toMutableStateMap()
    },
)

@Composable
private fun ExerciseCard(
    snapshot: WorkoutSnapshot, workout: Workout, exercise: WorkoutExercise, definition: ExerciseDefinition, previous: WorkoutExercise?,
    index: Int, action: WorkoutAction, onHistory: () -> Unit, onRest: () -> Unit,
    savedDrafts: List<WorkoutSetDraft>?, updateDrafts: (List<WorkoutSetDraft>) -> Unit,
    dropDraft: (String) -> Unit, clearDrafts: () -> Unit, submitting: MutableMap<String, Unit>,
) {
    val settings = snapshot.settings
    var collapsed by rememberSaveable(workout.id, exercise.id) { mutableStateOf(false) }
    var menu by remember { mutableStateOf(false) }
    var noteEditor by remember { mutableStateOf(false) }
    var deleteExercise by remember { mutableStateOf<WorkoutSnapshot?>(null) }
    var replaceExercise by remember { mutableStateOf<WorkoutSnapshot?>(null) }
    val active = workout.status == "active"
    val suggestion = exercise.suggest(previous, settings.unit)
    val starter = remember(workout.id, exercise.id, suggestion, settings.unit) {
        workoutSetDraft(suggestion ?: WorkoutSet(unit = settings.unit))
    }
    val automatic = active && savedDrafts == null && exercise.sets.isEmpty()
    val unchecked = exercise.sets.filterNot(WorkoutSet::done)
    val overrides = savedDrafts.orEmpty().associateBy { it.id }
    val local = if (automatic) listOf(starter) else savedDrafts.orEmpty().filter { row ->
        row.source.done && exercise.sets.none { it.id == row.id }
    }
    val drafts = unchecked.map { overrides[it.id] ?: WorkoutSetDraft(it) } + local
    fun saveDraftRows(rows: List<WorkoutSetDraft>) = updateDrafts(rows.filter { it.source.done || it.touched })
    val pastSets = previous?.sets.orEmpty().filter(WorkoutSet::isCompletedWork)

    fun appendDraft(warmUp: Boolean = false) {
        val ordinal = exercise.sets.count(WorkoutSet::isCompletedWork) + drafts.count { it.kind != "warm-up" }
        val template = if (active) pastSets.getOrNull(ordinal)?.copyForNewSet() ?: suggestion else null
        val draft = workoutSetDraft(if (warmUp) WorkoutSet(kind = "warm-up", unit = settings.unit) else template ?: WorkoutSet(unit = settings.unit)).copy(touched = true)
        saveDraftRows(drafts + draft)
    }
    fun updateDraft(value: WorkoutSetDraft) {
        val old = drafts.firstOrNull { it.id == value.id } ?: return
        if (old != value) saveDraftRows(drafts.map { if (it.id == value.id) value.copy(touched = true) else it })
    }
    val fields = mapOf("workout" to JsonPrimitive(workout.id), "exercise" to JsonPrimitive(exercise.id))
    fun changeRecordedSet(set: WorkoutSet, replacement: WorkoutSet? = null) {
        if (set.id in submitting) return
        submitting[set.id] = Unit
        val change = fields + buildMap<String, JsonElement> {
            put("set_id", JsonPrimitive(set.id))
            put("expected_set", workoutJson.encodeToJsonElement(WorkoutSet.serializer(), set))
            replacement?.let { put("sets", JsonArray(listOf(it.payload()))) }
        }
        val rest = exercise.id.takeIf { active && replacement?.done == true }
        action(if (replacement != null) "edit" else "delete", change, rest, null) { receipt ->
            submitting.remove(set.id)
            if (receipt != null) dropDraft(set.id)
        }
    }
    fun log(value: WorkoutSet) {
        val set = value.copy(done = true, completed = null)
        val stored = unchecked.firstOrNull { it.id == value.id }
        if (stored != null) {
            changeRecordedSet(overrides[value.id]?.source ?: stored, set)
            return
        }
        if (set.id in submitting || exercise.sets.any { it.id == set.id }) return
        submitting[set.id] = Unit
        // Materialize the initial row so acknowledgement can remove it by ID.
        if (automatic) updateDrafts(drafts)
        action("log", fields + ("sets" to JsonArray(listOf(set.payload()))),
            exercise.id.takeIf { active }, null) { receipt ->
            submitting.remove(set.id)
            if (receipt != null) dropDraft(set.id)
        }
    }

    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            IconButton(enabled = active || drafts.isEmpty(), onClick = { collapsed = !collapsed }) {
                Icon(if (collapsed) Icons.Outlined.ChevronRight else Icons.Outlined.ExpandMore,
                    if (collapsed) "Expand ${definition.name}" else "Collapse ${definition.name}")
            }
            Column(Modifier.weight(1f)) {
                if (active) {
                    Text(definition.name, Modifier.semantics { heading() },
                        style = TimeboxTheme.type.label.copy(fontSize = 18.sp, fontWeight = FontWeight.SemiBold),
                        color = TimeboxTheme.colors.accent)
                } else {
                    WorkoutHeading(definition.name)
                    val mode = if (definition.mode == "unilateral") "per side" else definition.mode
                    Text("${definition.equipment} · $mode", style = TimeboxTheme.type.bodySmall, color = TimeboxTheme.colors.onVariant)
                }
            }
            if (active) {
                IconButton(onClick = onHistory, enabled = submitting.isEmpty(), colors = IconButtonDefaults.iconButtonColors(
                    containerColor = TimeboxTheme.colors.accentTint, contentColor = TimeboxTheme.colors.accent,
                )) { Icon(Icons.AutoMirrored.Outlined.ShowChart, "Exercise history and charts") }
            }
            Box {
                IconButton(onClick = { menu = true }) { Icon(Icons.Outlined.MoreVert, "Actions for ${definition.name}", tint = TimeboxTheme.colors.accent) }
                DropdownMenu(menu, { menu = false }) {
                    if (!active) DropdownMenuItem(text = { Text("Exercise history") }, onClick = { menu = false; onHistory() })
                    DropdownMenuItem(text = { Text("Exercise notes") }, onClick = { menu = false; noteEditor = true })
                    if (index > 0) DropdownMenuItem(text = { Text("Move up") }, onClick = {
                        menu = false; action.send("move", fields + ("position" to JsonPrimitive(index - 1)))
                    })
                    if (index < workout.exercises.lastIndex) DropdownMenuItem(text = { Text("Move down") }, onClick = {
                        menu = false; action.send("move", fields + ("position" to JsonPrimitive(index + 1)))
                    })
                    if (active) {
                        DropdownMenuItem(text = { Text("Add warm-up set") }, onClick = {
                            menu = false
                            collapsed = false
                            appendDraft(warmUp = true)
                        })
                        DropdownMenuItem(text = { Text("Start exercise rest") }, onClick = { menu = false; onRest() })
                        if (exercise.sets.none(WorkoutSet::done)) {
                            DropdownMenuItem(text = { Text("Replace exercise") }, onClick = { menu = false; replaceExercise = snapshot })
                        }
                    }
                    DropdownMenuItem(text = { Text("Remove exercise", color = TimeboxTheme.colors.error) }, onClick = { menu = false; deleteExercise = snapshot })
                }
            }
        }
        if (!collapsed) WorkoutCard {
            if (exercise.notes.isNotBlank()) Text(exercise.notes, style = TimeboxTheme.type.bodySmall)
            ActiveWorkoutSets(
                exercise = exercise, previous = previous, drafts = drafts, mode = definition.mode,
                unit = settings.unit, restSeconds = if (active) settings.restOverrides[exercise.id] ?: settings.restSeconds else null,
                submitting = submitting::containsKey,
                onUpdate = ::updateDraft, onRemove = { id ->
                    val stored = unchecked.firstOrNull { it.id == id }
                    if (stored != null) changeRecordedSet(overrides[id]?.source ?: stored)
                    else if (automatic) updateDrafts(emptyList())
                    else dropDraft(id)
                }, onConfirm = ::log,
                onAdd = { appendDraft() }, onRest = onRest,
                onDelete = { changeRecordedSet(it) },
                onUncheck = { changeRecordedSet(it, it.copy(done = false)) },
            )
            if (!active && exercise.metrics.count > 0) {
                Text(exercise.metrics.description(),
                    style = TimeboxTheme.type.bodySmall, color = TimeboxTheme.colors.onVariant)
            }
            val records = exercise.records.filterNot { it.startsWith("Volume · ") }
            if (records.isNotEmpty()) Text(records.joinToString(" · "), style = TimeboxTheme.type.bodySmall, color = TimeboxTheme.colors.done)
        }
    }
    if (noteEditor) {
        val seen = remember { snapshot }
        val loaded = remember { exercise.notes }
        var notes by remember { mutableStateOf(loaded) }
        WorkoutSheet("Exercise notes", { noteEditor = false }, footer = {
            WorkoutButton("Save notes", notes.length <= 2000) {
                if (notes == loaded) noteEditor = false
                else action.send("update", fields + ("notes" to JsonPrimitive(notes)), seen) { noteEditor = false }
            }
        }) { WorkoutInput("Notes", notes, { notes = it }, multiline = true) }
    }
    replaceExercise?.let { seen ->
        var replacing by remember { mutableStateOf(false) }
        WorkoutSheet("Replace exercise", { replaceExercise = null }) {
            ExercisePicker(snapshot, workout, action, replacing = exercise.id) { ids ->
                val replacement = ids.singleOrNull()
                if (replacement != null && !replacing) {
                    replacing = true
                    action("replace", fields + ("replacement" to JsonPrimitive(replacement)), null, seen) { receipt ->
                        replacing = false
                        if (receipt != null) {
                            clearDrafts()
                            replaceExercise = null
                        }
                    }
                }
            }
        }
    }
    deleteExercise?.let { seen ->
        val reviewed = seen.workouts[workout.id]?.exercises?.find { it.id == exercise.id } ?: return@let
        TimeboxDialog("Remove ${definition.name}?", "This removes its sets and notes from this workout.",
            { deleteExercise = null }, SheetPrimary.Action("Remove exercise") {
                action.send("remove", fields, seen) { clearDrafts(); deleteExercise = null }
            }, tone = DialogTone.Destructive, content = { WorkoutContentsList(listOf(seen.contents(reviewed))) })
    }
}

private fun workoutSetDraft(source: WorkoutSet) =
    WorkoutSetDraft(source.copy(id = UUID.randomUUID().toString(), done = true, completed = null))

internal fun WorkoutSet.display(mode: String): String = buildList {
    weight?.let { add("$it $unit" + if (mode == "per hand") " per hand" else "") }
    reps?.let { add("$it reps" + if (mode == "unilateral") " per side" else "") }
    if (leftReps != null || rightReps != null) add("L ${leftReps ?: "—"} / R ${rightReps ?: "—"}")
    seconds?.let { add("${it}s") }
    if (kind != "working") add(kind)
    if (notes.isNotEmpty()) add(notes)
}.joinToString(" · ")

internal fun WorkoutMetrics.description(unit: String? = null) = buildList {
    add(if (count == 1) "1 set" else "$count sets")
    if (reps > 0) add(if (reps == 1) "1 rep" else "$reps reps")
    if (seconds > 0) add("${seconds}s")
    if (unit != null) volume?.let { add("${workoutNumber(it)} $unit volume") }
}.joinToString(" · ")

@Composable
private fun WorkoutSessionTotals(workout: Workout, now: Instant, elapsedTag: String? = null) {
    val duration = workout.elapsed(now)
    val totals = listOf(
        WorkoutTotal("Duration", workoutDuration(duration), "Duration, ${elapsedDurationSeconds(duration)}", elapsedTag),
        WorkoutTotal("Sets", workout.completedSets.toString(), "Completed sets, ${workout.completedSets}"),
    )
    WorkoutTotals(totals, compact = true)
}

@Composable
private fun WorkoutTemplateNameSheet(snapshot: WorkoutSnapshot, workout: Workout, action: WorkoutAction, close: () -> Unit) {
    val seen = remember(workout.id) { snapshot }
    var name by rememberSaveable(workout.id) { mutableStateOf("") }
    var saving by remember { mutableStateOf(false) }
    val title = if (workout.templateId == null) "Save as template" else "Save as new template"
    WorkoutSheet(title, close, footer = {
        WorkoutButton("Save template", !saving && name.trim().length in 1..100) {
            if (!saving) {
                saving = true
                val fields = mapOf("workout" to JsonPrimitive(workout.id), "name" to JsonPrimitive(name.trim()))
                action("save_template", fields, null, seen) { receipt ->
                    saving = false
                    if (receipt != null) close()
                }
            }
        }
    }) { WorkoutInput("Template name", name, { name = it }) }
}

@Composable
private fun WorkoutDetailsSheet(snapshot: WorkoutSnapshot, workout: Workout, action: WorkoutAction, close: () -> Unit) {
    // Only fields changed since loading are sent, and a newer saved value is held for review.
    val seen = remember(workout.id) { snapshot }
    val loaded = remember(workout.id) { workout }
    var notes by remember(workout.id) { mutableStateOf(workout.notes) }
    var partial by remember(workout.id) { mutableStateOf(workout.partial) }
    WorkoutSheet("Workout details", close, footer = {
        WorkoutButton("Save workout", notes.length <= 2000) {
            action.send("update", buildJsonObject {
                put("workout", workout.id)
                if (notes != loaded.notes) put("notes", notes)
                if (partial != loaded.partial) put("partial", partial)
            }, seen) { close() }
        }
    }) {
        if (workout.status != "active") WorkoutSessionTotals(workout, Instant.now())
        WorkoutToggle("Partial workout", partial) { partial = it }
        WorkoutInput("Workout notes", notes, { notes = it }, multiline = true)
    }
}

@Composable
internal fun HistoricalWorkoutSheet(
    snapshot: WorkoutSnapshot, selectedDay: LocalDate?, close: () -> Unit, action: WorkoutAction, opened: (String) -> Unit,
) {
    val today = LocalDate.now(snapshot.zone)
    var day by rememberSaveable(selectedDay) { mutableStateOf(selectedDay?.coerceAtMost(today) ?: today) }
    val initialHour = if (selectedDay != null && selectedDay < today) 9 else 8
    var start by rememberSaveable(selectedDay) { mutableStateOf(LocalTime.of(initialHour, 0)) }
    var end by rememberSaveable(selectedDay) { mutableStateOf(LocalTime.of(initialHour + 1, 0)) }
    val type = snapshot.linkedWorkoutTypes.startType(null)
    var pick by rememberSaveable { mutableStateOf<String?>(null) }
    val from = start.atDate(day).atZone(snapshot.zone)
    val to = end.atDate(if (end < start) day.plusDays(1) else day).atZone(snapshot.zone)
    val clock = DateTimeFormatter.ofPattern("HH:mm")
    val valid = to.isAfter(from) && !to.toInstant().isAfter(java.time.Instant.now()) && type != null
    WorkoutSheet("Log past workout", close, footer = {
        WorkoutButton("Save workout", valid, recorded = true) {
            action.send("historical", buildJsonObject {
                put("start", from.toInstant().toString())
                put("end", to.toInstant().toString()); put("task_type_id", type!!)
            }, done = opened)
        }
    }) {
        OutlinedButton(onClick = { pick = "Date" }) { Text("Date · ${day.format(DateTimeFormatter.ofPattern("EEE, d MMM yyyy"))}") }
        OutlinedButton(onClick = { pick = "Start time" }) { Text("Start · ${start.format(clock)}") }
        OutlinedButton(onClick = { pick = "End time" }) { Text("End · ${end.format(clock)}" + if (end < start) " next day" else "") }
    }
    val picking = pick
    if (picking == "Date") {
        com.timebox.android.ui.components.TimeboxDatePickerSheet("Workout date", day, { day = it; pick = null },
            { pick = null }, today = today, maxDate = today, picks = emptyList())
    } else if (picking != null) {
        com.timebox.android.ui.components.TimeboxTimePicker(picking, if (picking == "Start time") start else end,
            { if (picking == "Start time") start = it else end = it; pick = null }, { pick = null })
    }

}
