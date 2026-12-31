package com.timebox.android.ui.day

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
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
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.timebox.android.data.Lane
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
    val showPreview: Boolean = true,
)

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
                                val label = edit.title.ifBlank { if (lane == Lane.Planned) "Planned" else "Actual" }
                                contentDescription = "$label, ${columnRangeLabel(edit.span, edit.date)}"
                                customActions = listOf(
                                    CustomAccessibilityAction("Move 5 minutes earlier") { onNudge(DragMode.Move, -BLOCK_INTERACTION_STEP_MINUTES); true },
                                    CustomAccessibilityAction("Move 5 minutes later") { onNudge(DragMode.Move, BLOCK_INTERACTION_STEP_MINUTES); true },
                                )
                            }
                            .timelineEditDrag(edit.enabled, DragMode.Move, onStart, onDrag, onEnd),
                    )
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
