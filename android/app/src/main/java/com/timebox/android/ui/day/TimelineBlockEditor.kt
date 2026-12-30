package com.timebox.android.ui.day

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.timebox.android.data.Lane
import com.timebox.android.ui.components.DialogTone
import com.timebox.android.ui.components.SheetPrimary
import com.timebox.android.ui.components.SheetTextField
import com.timebox.android.ui.components.TimeboxDialog
import com.timebox.android.ui.durationShort
import com.timebox.android.ui.theme.TimeboxDimens
import com.timebox.android.ui.theme.TimeboxShapes
import com.timebox.android.ui.theme.TimeboxTheme
import java.time.LocalDate

internal enum class DayEditorMode { Timeline, Details }

internal data class TimelineBlockEdit(
    val date: LocalDate,
    val lane: Lane,
    val selectedId: Int?,
    val span: ColumnSpan,
    val title: String,
    val enabled: Boolean,
    val onChange: (ColumnSpan) -> Unit,
)

@Composable
internal fun TimelineEditTimeButton(range: String, enabled: Boolean, onClick: () -> Unit) {
    OutlinedButton(
        onClick = onClick,
        enabled = enabled,
        shape = TimeboxShapes.field,
        modifier = Modifier.fillMaxWidth().testTag("edit-time-on-timeline")
            .semantics { contentDescription = "Edit time on timeline, $range" },
    ) {
        Column(Modifier.padding(vertical = 4.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Text(range.substringBefore(" · "), style = TimeboxTheme.type.screenTitle, color = TimeboxTheme.colors.on)
            range.substringAfter(" · ", "").takeIf { it.isNotEmpty() }?.let {
                Text(it, style = TimeboxTheme.type.bodySmall, color = TimeboxTheme.colors.onVariant)
            }
        }
    }
}

@Composable
internal fun TimelineEditPanel(
    lane: Lane,
    name: String?,
    onName: (String) -> Unit,
    readout: String,
    dragging: Boolean,
    saving: Boolean,
    canSave: Boolean,
    changed: Boolean,
    onCancel: () -> Unit,
    onSave: () -> Unit,
    onDetails: () -> Unit,
    problem: String? = null,
    linkedTask: String? = null,
    exactFields: @Composable () -> Unit,
) {
    val colors = TimeboxTheme.colors
    val laneColor = if (lane == Lane.Planned) colors.planned else colors.actual
    var exact by remember { mutableStateOf(false) }
    var discarding by remember { mutableStateOf(false) }
    fun cancel() {
        if (saving) return
        if (changed) discarding = true else onCancel()
    }
    BackHandler { cancel() }
    if (discarding) TimeboxDialog(
        title = "Discard your changes?", body = null,
        tone = DialogTone.Neutral,
        dismissLabel = "Keep editing",
        onDismiss = { discarding = false },
        primary = SheetPrimary.Action("Discard changes", onCancel),
    )
    Surface(
        modifier = Modifier.fillMaxWidth().navigationBarsPadding().testTag("timeline-edit-panel"),
        color = colors.sheet.copy(alpha = 1f),
        shape = TimeboxShapes.sheet,
        shadowElevation = 8.dp,
    ) {
        if (dragging) {
            Text(
                readout, Modifier.padding(horizontal = 16.dp, vertical = 10.dp).testTag("timeline-edit-readout"),
                style = TimeboxTheme.type.bodySmall, color = laneColor,
            )
        } else {
            Column(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 4.dp)) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    TextButton(onClick = ::cancel, enabled = !saving) { Text("Cancel") }
                    Spacer(Modifier.weight(1f))
                    Text(if (lane == Lane.Planned) "Planned" else "Actual", style = TimeboxTheme.type.laneLabel, color = laneColor)
                    Spacer(Modifier.weight(1f))
                    Button(onClick = onSave, enabled = !saving && canSave,
                        colors = ButtonDefaults.buttonColors(containerColor = laneColor,
                            contentColor = if (lane == Lane.Planned) colors.onPlanned else colors.onActual)) {
                        Text(if (saving) "Saving…" else "Save")
                    }
                }
                linkedTask?.let { Text(it, Modifier.padding(horizontal = 12.dp, vertical = 8.dp), style = TimeboxTheme.type.body, color = colors.on) }
                if (name != null) SheetTextField(
                    name, onName, "Name", placeholder = "Add a name", enabled = !saving,
                    fieldModifier = Modifier.testTag("timeline-edit-name"),
                )
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    TextButton(
                        onClick = { exact = !exact },
                        enabled = !saving,
                        modifier = Modifier.weight(1f).testTag("timeline-edit-exact")
                            .semantics { contentDescription = "Set exact times, $readout" },
                    ) { Text(readout, style = TimeboxTheme.type.bodySmall, color = colors.on) }
                    TextButton(onClick = onDetails, enabled = !saving) { Text("Details") }
                }
                if (exact) exactFields()
                problem?.let { Text(it, Modifier.padding(8.dp), style = TimeboxTheme.type.bodySmall, color = colors.error) }
            }
        }
    }
}

@Composable
internal fun TimelineEditOutline(
    edit: TimelineBlockEdit,
    top: Dp,
    height: Dp,
    apps: Boolean,
    onStart: (DragMode, Float) -> Unit,
    onDrag: (Float) -> Unit,
    onEnd: (Boolean) -> Unit,
    onNudge: (DragMode, Int) -> Unit,
) {
    val colors = TimeboxTheme.colors
    val laneColor = if (edit.lane == Lane.Planned) colors.planned else colors.actual
    val fill = if (edit.lane == Lane.Planned) colors.plannedBlockRaised else colors.actualBlockRaised
    val handle = 44.dp
    Row(
        Modifier.fillMaxWidth().padding(horizontal = TimeboxDimens.screenPadding).offset(y = top - handle / 2)
            .wrapContentHeight(Alignment.Top, unbounded = true),
        horizontalArrangement = Arrangement.spacedBy(TimeboxDimens.laneGap),
    ) {
        Spacer(Modifier.width(TimeboxDimens.gutterWidth))
        for (lane in Lane.entries) {
            Box(Modifier.weight(1f).height(height + handle).padding(horizontal = 3.dp)) {
                if (lane == edit.lane) {
                    Box(
                        Modifier.offset(y = handle / 2).fillMaxWidth().height(height)
                            .background(fill, TimeboxShapes.block).border(1.5.dp, laneColor, TimeboxShapes.block)
                            .testTag("timeline-edit-block")
                            .semantics {
                                contentDescription = "${edit.title}, ${columnRangeLabel(edit.span, edit.date)}"
                                customActions = listOf(
                                    CustomAccessibilityAction("Move 5 minutes earlier") { onNudge(DragMode.Move, -BLOCK_INTERACTION_STEP_MINUTES); true },
                                    CustomAccessibilityAction("Move 5 minutes later") { onNudge(DragMode.Move, BLOCK_INTERACTION_STEP_MINUTES); true },
                                )
                            }
                            .timelineEditDrag(edit.enabled, DragMode.Move, onStart, onDrag, onEnd),
                    ) {
                        if (height >= 24.dp) Text(
                            edit.title,
                            Modifier.align(Alignment.CenterStart).padding(horizontal = 16.dp),
                            style = TimeboxTheme.type.blockTitle, color = colors.on, maxLines = 1, overflow = TextOverflow.Ellipsis,
                        )
                    }
                    Box(
                        Modifier.align(Alignment.TopStart).size(handle)
                            .testTag("timeline-edit-start")
                            .semantics {
                                contentDescription = "Start time handle"
                                customActions = listOf(
                                    CustomAccessibilityAction("Start 5 minutes earlier") { onNudge(DragMode.ResizeStart, -BLOCK_INTERACTION_STEP_MINUTES); true },
                                    CustomAccessibilityAction("Start 5 minutes later") { onNudge(DragMode.ResizeStart, BLOCK_INTERACTION_STEP_MINUTES); true },
                                )
                            }
                            .timelineEditDrag(edit.enabled, DragMode.ResizeStart, onStart, onDrag, onEnd),
                        contentAlignment = Alignment.CenterStart,
                    ) {
                        Box(Modifier.size(12.dp).background(laneColor, CircleShape).border(2.dp, colors.sheet, CircleShape))
                    }
                    Box(
                        Modifier.align(Alignment.BottomEnd).size(handle)
                            .testTag("timeline-edit-end")
                            .semantics {
                                contentDescription = "End time handle"
                                customActions = listOf(
                                    CustomAccessibilityAction("End 5 minutes earlier") { onNudge(DragMode.ResizeEnd, -BLOCK_INTERACTION_STEP_MINUTES); true },
                                    CustomAccessibilityAction("End 5 minutes later") { onNudge(DragMode.ResizeEnd, BLOCK_INTERACTION_STEP_MINUTES); true },
                                )
                            }
                            .timelineEditDrag(edit.enabled, DragMode.ResizeEnd, onStart, onDrag, onEnd),
                        contentAlignment = Alignment.CenterEnd,
                    ) {
                        Box(Modifier.size(12.dp).background(laneColor, CircleShape).border(2.dp, colors.sheet, CircleShape))
                    }
                }
            }
        }
        if (apps) Spacer(Modifier.weight(APP_LANE_WEIGHT))
    }
}

@Composable
private fun Modifier.timelineEditDrag(
    enabled: Boolean,
    mode: DragMode,
    onStart: (DragMode, Float) -> Unit,
    onDrag: (Float) -> Unit,
    onEnd: (Boolean) -> Unit,
): Modifier {
    if (!enabled) return this
    val latestStart by rememberUpdatedState(onStart)
    val latestDrag by rememberUpdatedState(onDrag)
    val latestEnd by rememberUpdatedState(onEnd)
    var coordinates by remember { mutableStateOf<LayoutCoordinates?>(null) }
    return onGloballyPositioned { coordinates = it }.pointerInput(mode) {
        fun rootY(y: Float) = (coordinates?.takeIf { it.isAttached }?.positionInRoot()?.y ?: 0f) + y
        var active = false
        try {
            detectLongPressArmedDragGestures(
                onLongPress = {},
                armImmediately = { true },
                onDragStart = {
                    active = true
                    latestStart(mode, rootY(it.y))
                },
                onDrag = { change, _ -> latestDrag(rootY(change.position.y)) },
                onDragEnd = { active = false; latestEnd(true) },
                onDragCancel = { active = false; latestEnd(false) },
            )
        } finally {
            if (active) latestEnd(false)
        }
    }
}

internal fun timelineReadout(span: ColumnSpan, date: LocalDate, label: DayClockLabel? = null): String =
    "${label?.range ?: columnRangeLabel(span, date)} · ${durationShort(label?.minutes ?: span.minutes.coerceAtLeast(0))}"
