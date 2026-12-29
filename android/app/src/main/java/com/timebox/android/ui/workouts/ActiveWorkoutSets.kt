package com.timebox.android.ui.workouts

import android.os.SystemClock
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Timer
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.timebox.android.data.workouts.WorkoutExercise
import com.timebox.android.data.workouts.WorkoutSet
import com.timebox.android.ui.theme.TimeboxShapes
import com.timebox.android.ui.theme.TimeboxTheme

@Composable
internal fun ActiveWorkoutSets(
    exercise: WorkoutExercise, previous: WorkoutExercise?, drafts: List<WorkoutSetDraft>, mode: String,
    unit: String, restSeconds: Int?, submitting: (String) -> Boolean,
    onUpdate: (WorkoutSetDraft) -> Unit, onRemove: (String) -> Unit, onConfirm: (WorkoutSet) -> Unit,
    onAdd: () -> Unit, onRest: () -> Unit,
    onDelete: (WorkoutSet) -> Unit, onUncheck: (WorkoutSet) -> Unit,
) {
    var lastConfirmation by remember(exercise.id) { mutableStateOf<SetConfirmation?>(null) }
    val loadLabel = when (mode) {
        "per hand" -> "$unit/hand"
        "added" -> "+$unit"
        "assisted" -> "Assist ($unit)"
        else -> unit
    }
    val active = restSeconds != null
    if (exercise.sets.isNotEmpty() || drafts.isNotEmpty()) SetGridRow(mode, active, Modifier.clearAndSetSemantics {},
        number = { SetColumnTitle("Set") },
        previous = { SetColumnTitle("Previous") },
        weight = { SetColumnTitle(loadLabel) },
        reps = { SetColumnTitle(when (mode) {
            "seconds" -> "Seconds"
            "unilateral" -> "Reps / side"
            else -> "Reps"
        }) },
        check = { Icon(Icons.Outlined.Check, null, Modifier.size(15.dp), tint = TimeboxTheme.colors.onVariant) },
    )
    // Saved rows keep their position when checked or unchecked. Only new drafts append.
    val editable = drafts.associateBy { it.id }
    val rows = exercise.sets + drafts.filter { it.source.done }.map { it.source }
    val matches = rows.matchPreviousSets(previous)
    rows.forEachIndexed { index, set ->
        val draft = editable[set.id]
        val number = index + 1
        val prior = matches[index]
        key(set.id) {
            val busy = submitting(set.id)
            SwipeSetRow(number, enabled = !busy, onDelete = {
                if (draft != null) onRemove(set.id) else onDelete(set)
            }) {
                if (draft == null) {
                    ActiveRecordedRow(number, set, prior, mode, unit, active, onUncheck = { onUncheck(set) }, submitting = busy)
                } else {
                    ActiveDraftRow(number, draft, prior, mode, unit, active, busy, onUpdate) { value ->
                        val tap = SetConfirmation(number, value.id, SystemClock.uptimeMillis())
                        if (!tap.replacesRecentRow(lastConfirmation)) {
                            lastConfirmation = tap
                            onConfirm(value)
                        }
                    }
                }
            }
        }
    }
    if (!active && drafts.isNotEmpty()) return
    val colors = TimeboxTheme.colors
    Row(Modifier.fillMaxWidth().padding(top = 2.dp), horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Row(
            Modifier.weight(1f).heightIn(min = 48.dp).clip(TimeboxShapes.field).background(colors.accentTint)
                .clickable(role = Role.Button, onClick = onAdd).padding(horizontal = 12.dp),
            horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(Icons.Outlined.Add, null, Modifier.size(18.dp), tint = colors.accent)
            Text("Add set", style = TimeboxTheme.type.button, color = colors.accent)
        }
        if (restSeconds == null) return@Row
        val duration = "${restSeconds / 60}:${(restSeconds % 60).toString().padStart(2, '0')}"
        Row(
            Modifier.heightIn(min = 48.dp).clip(TimeboxShapes.field).background(colors.accentTint)
                .clickable(role = Role.Button, onClickLabel = "Start exercise rest", onClick = onRest)
                .padding(horizontal = 10.dp),
            horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(Icons.Outlined.Timer, null, Modifier.size(18.dp), tint = colors.accent)
            Text(duration, style = setDigits(), color = colors.accent)
        }
    }
}

@Composable
private fun SwipeSetRow(number: Int, enabled: Boolean, onDelete: () -> Unit, content: @Composable () -> Unit) {
    val colors = TimeboxTheme.colors
    // A partially completed gesture must never be restored as a new deletion.
    val density = LocalDensity.current
    val swipe = remember(density) {
        SwipeToDismissBoxState(SwipeToDismissBoxValue.Settled, density, positionalThreshold = { it * 0.5f })
    }
    LaunchedEffect(swipe.currentValue) {
        if (swipe.currentValue == SwipeToDismissBoxValue.EndToStart) {
            if (enabled) onDelete()
            swipe.reset()
        }
    }
    SwipeToDismissBox(
        state = swipe,
        modifier = Modifier.clip(TimeboxShapes.field).testTag("workoutSet$number").semantics {
            if (enabled) customActions = listOf(CustomAccessibilityAction("Delete set $number") { onDelete(); true })
        },
        enableDismissFromStartToEnd = false,
        enableDismissFromEndToStart = enabled,
        backgroundContent = {
            if (swipe.dismissDirection == SwipeToDismissBoxValue.EndToStart) {
                Box(Modifier.fillMaxSize().background(colors.error).padding(end = 16.dp), contentAlignment = Alignment.CenterEnd) {
                    Icon(Icons.Outlined.Delete, null, tint = colors.onError)
                }
            }
        },
    ) {
        Box(Modifier.fillMaxWidth().background(colors.card)) { content() }
    }
}

@Composable
private fun SetGridRow(
    mode: String, active: Boolean, modifier: Modifier = Modifier,
    number: @Composable () -> Unit, previous: @Composable () -> Unit,
    weight: @Composable () -> Unit, reps: @Composable () -> Unit, check: @Composable () -> Unit,
) {
    Row(modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.width(48.dp), contentAlignment = Alignment.Center, content = { number() })
        if (active) Box(Modifier.weight(if (mode.hasWorkoutLoad) 1.33f else 1f), contentAlignment = Alignment.Center, content = { previous() })
        if (mode.hasWorkoutLoad) Box(Modifier.weight(1f), contentAlignment = Alignment.Center, content = { weight() })
        Box(Modifier.weight(1f), contentAlignment = Alignment.Center, content = { reps() })
        Box(Modifier.width(48.dp), contentAlignment = Alignment.Center, content = { check() })
    }
}

@Composable
private fun SetColumnTitle(title: String) {
    Text(title, style = TimeboxTheme.type.laneLabel.copy(letterSpacing = 0.25.sp),
        color = TimeboxTheme.colors.onVariant, textAlign = TextAlign.Center)
}

@Composable
private fun setDigits() = TimeboxTheme.type.mono.copy(fontSize = 14.sp)

@Composable
private fun ActiveRecordedRow(
    number: Int, set: WorkoutSet, previous: WorkoutSet?, mode: String, unit: String, active: Boolean,
    onUncheck: () -> Unit, submitting: Boolean,
) {
    val colors = TimeboxTheme.colors
    Column(Modifier.fillMaxWidth().clip(TimeboxShapes.field).background(colors.doneTint)) {
        SetGridRow(mode, active,
            number = { SetNumber(number, set.kind) },
            previous = { ActivePreviousSet(previous, mode) },
            weight = {
                val value = set.weight?.toBigDecimalOrNull()?.stripTrailingZeros()?.toPlainString() ?: set.weight
                RecordedMeasurement(value ?: "—", set.unit.takeUnless { it == unit }, "${mode.workoutLoadLabel}, set $number")
            },
            reps = {
                val value = when {
                    mode == "seconds" -> set.seconds?.toString().orEmpty()
                    set.leftReps != null || set.rightReps != null -> "${set.leftReps ?: "—"}/${set.rightReps ?: "—"}"
                    else -> set.reps?.toString().orEmpty()
                }
                RecordedMeasurement(value.ifEmpty { "—" }, null,
                    "${if (mode == "seconds") "Seconds" else mode.workoutRepsLabel}, set $number")
            },
            check = {
                IconButton(onClick = onUncheck, enabled = !submitting, modifier = Modifier.size(48.dp)) {
                    Box(Modifier.size(36.dp).clip(TimeboxShapes.field).background(colors.done), contentAlignment = Alignment.Center) {
                        Icon(Icons.Outlined.Check, "Uncheck set $number", Modifier.size(18.dp), tint = colors.onDone)
                    }
                }
            },
        )
        if (set.notes.isNotBlank()) Text(set.notes, Modifier.padding(start = 52.dp, end = 8.dp, bottom = 6.dp),
            style = TimeboxTheme.type.bodySmall, color = colors.onVariant)
    }
}

@Composable
private fun RecordedMeasurement(value: String, suffix: String?, label: String) {
    val colors = TimeboxTheme.colors
    Column(
        Modifier.fillMaxWidth().heightIn(min = 48.dp)
            .semantics { contentDescription = label },
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center,
    ) {
        Text(value, style = setDigits(), color = colors.on, textAlign = TextAlign.Center, maxLines = 2, overflow = TextOverflow.Ellipsis)
        if (suffix != null) Text(suffix, style = TimeboxTheme.type.monoSmall, color = colors.onVariant)
    }
}

@Composable
private fun ActiveDraftRow(
    number: Int, draft: WorkoutSetDraft, previous: WorkoutSet?, mode: String, unit: String, active: Boolean, submitting: Boolean,
    onUpdate: (WorkoutSetDraft) -> Unit, onConfirm: (WorkoutSet) -> Unit,
) {
    val valid = draft.validated(mode)
    Column {
        SetGridRow(mode, active,
            number = { SetNumber(number, draft.kind) },
            previous = { ActivePreviousSet(previous, mode, enabled = !submitting) { onUpdate(draft.withMeasurements(it)) } },
            weight = {
                WorkoutNumericInput(draft.weight, "${mode.workoutLoadLabel} (${draft.unit}), set $number",
                    enabled = !submitting, decimal = true, suffix = draft.unit.takeUnless { it == unit }) { onUpdate(draft.copy(weight = it)) }
            },
            reps = {
                when {
                    mode == "seconds" -> WorkoutNumericInput(draft.seconds, "Seconds, set $number", enabled = !submitting) {
                        onUpdate(draft.copy(seconds = it))
                    }
                    draft.split -> SplitRepsInput(draft, number, enabled = !submitting, onUpdate = onUpdate)
                    else -> WorkoutNumericInput(draft.reps, "${mode.workoutRepsLabel}, set $number", enabled = !submitting) {
                        onUpdate(draft.copy(reps = it))
                    }
                }
            },
            check = {
                SetCheckButton(number, enabled = valid != null && !submitting) {
                    valid?.let(onConfirm)
                }
            },
        )
        if (draft.notes.isNotBlank()) Text(draft.notes, Modifier.padding(start = 52.dp, end = 8.dp, bottom = 6.dp),
            style = TimeboxTheme.type.bodySmall, color = TimeboxTheme.colors.onVariant)
    }
}

@Composable
private fun SplitRepsInput(
    draft: WorkoutSetDraft, number: Int, enabled: Boolean, onUpdate: (WorkoutSetDraft) -> Unit,
) {
    val left: @Composable () -> Unit = {
        WorkoutNumericInput(draft.left, "Left reps, set $number", enabled = enabled, hint = "L") {
            onUpdate(draft.copy(left = it))
        }
    }
    val right: @Composable () -> Unit = {
        WorkoutNumericInput(draft.right, "Right reps, set $number", enabled = enabled, hint = "R") {
            onUpdate(draft.copy(right = it))
        }
    }
    BoxWithConstraints {
        if (maxWidth >= 98.dp) {
            Row(horizontalArrangement = Arrangement.spacedBy(2.dp)) {
                Box(Modifier.weight(1f)) { left() }
                Box(Modifier.weight(1f)) { right() }
            }
        } else {
            Column { left(); right() }
        }
    }
}

@Composable
private fun SetNumber(number: Int, kind: String) {
    Column(
        Modifier.heightIn(min = 48.dp).clearAndSetSemantics {
            contentDescription = if (kind == "working") "Set $number" else "Set $number, $kind"
        },
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center,
    ) {
        Text(number.toString(), style = setDigits(), color = TimeboxTheme.colors.on)
        if (kind != "working") Text(when (kind) { "warm-up" -> "W"; "drop" -> "D"; else -> "F" },
            style = TimeboxTheme.type.laneLabel, color = TimeboxTheme.colors.onVariant)
    }
}

@Composable
private fun SetCheckButton(number: Int, enabled: Boolean, onConfirm: () -> Unit) {
    val colors = TimeboxTheme.colors
    IconButton(enabled = enabled, onClick = onConfirm, modifier = Modifier.size(48.dp)) {
        Box(Modifier.size(36.dp).clip(TimeboxShapes.field).background(if (enabled) colors.doneTint else colors.disabledContainer)
            .then(if (enabled) Modifier.border(1.dp, colors.done, TimeboxShapes.field) else Modifier),
            contentAlignment = Alignment.Center) {
            Icon(Icons.Outlined.Check, "Confirm set $number", Modifier.size(18.dp),
                tint = if (enabled) colors.done else colors.disabledContent)
        }
    }
}

@Composable
private fun ActivePreviousSet(set: WorkoutSet?, mode: String, enabled: Boolean = true, onCopy: ((WorkoutSet) -> Unit)? = null) {
    val colors = TimeboxTheme.colors
    if (set == null) {
        Text("—", style = TimeboxTheme.type.mono, color = colors.onVariant)
    } else {
        val value = set.compactMeasurement(if (mode == "unilateral" || mode == "seconds") mode else "total")
        Box(Modifier.fillMaxWidth().heightIn(min = 48.dp).clip(TimeboxShapes.field)
            .then(if (onCopy == null) Modifier else Modifier.clickable(
                enabled = enabled, role = Role.Button, onClickLabel = "Copy previous set",
            ) { onCopy(set) }),
            contentAlignment = Alignment.Center) {
            Text(value, style = TimeboxTheme.type.bodySmall.copy(fontFeatureSettings = "tnum", textDecoration = if (onCopy == null) null else TextDecoration.Underline),
                color = if (onCopy == null) colors.onVariant else colors.accent, textAlign = TextAlign.Center, maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
    }
}

@Composable
private fun WorkoutNumericInput(
    value: String, label: String, enabled: Boolean, decimal: Boolean = false,
    hint: String? = null, suffix: String? = null, onChange: (String) -> Unit,
) {
    val colors = TimeboxTheme.colors
    var focused by remember { mutableStateOf(false) }
    BasicTextField(value, onValueChange = onChange,
        modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp).onFocusChanged { focused = it.isFocused }
            .semantics { contentDescription = label },
        textStyle = setDigits().copy(color = colors.on, textAlign = TextAlign.Center),
        enabled = enabled, singleLine = true, cursorBrush = SolidColor(colors.accent),
        keyboardOptions = KeyboardOptions(keyboardType = if (decimal) KeyboardType.Decimal else KeyboardType.Number),
        decorationBox = { input ->
            Box(Modifier.padding(vertical = 4.dp).fillMaxWidth().heightIn(min = 40.dp)
                .clip(TimeboxShapes.field).background(colors.raised)
                .then(if (focused) Modifier.border(1.dp, colors.accent, TimeboxShapes.field) else Modifier),
                contentAlignment = Alignment.Center) {
                Column(Modifier.fillMaxWidth().padding(horizontal = 2.dp, vertical = 4.dp),
                    horizontalAlignment = Alignment.CenterHorizontally) {
                    Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                        if (value.isEmpty()) Text(hint ?: "–", style = setDigits(), color = colors.onVariant,
                            modifier = Modifier.clearAndSetSemantics {})
                        input()
                    }
                    if (suffix != null) Text(suffix, style = TimeboxTheme.type.monoSmall, color = colors.onVariant)
                }
            }
        })
}
