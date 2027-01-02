package com.timebox.android.ui.chronicle

import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculateCentroid
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.ExpandMore
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.Icon
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.compositeOver
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.layoutId
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import com.timebox.android.ui.components.LocalNavigationDockInset
import com.timebox.android.ui.components.SheetHelp
import com.timebox.android.ui.components.SheetRowLink
import com.timebox.android.ui.day.MAX_TIMELINE_ZOOM
import com.timebox.android.ui.day.MIN_TIMELINE_ZOOM
import com.timebox.android.ui.day.TimelineZoom
import com.timebox.android.ui.day.UntrackedGap
import com.timebox.android.ui.durationShort
import com.timebox.android.ui.hhmm
import com.timebox.android.ui.theme.TimeboxShapes
import com.timebox.android.ui.theme.TimeboxTheme
import kotlinx.coroutines.flow.filterNotNull
import java.text.NumberFormat
import kotlin.math.roundToInt

private val clockWidth = 51.dp
private val markerWidth = 108.dp
private val axisPadding = (ActivityMarkerHeight / 2).dp

private sealed interface ActivitySelection {
    data class Nearby(val entries: List<ActivityBlock>) : ActivitySelection
    data class Block(val block: AppSessionBlock) : ActivitySelection
    data class Session(val session: AppSession) : ActivitySelection
}

@Composable
internal fun AppActivityTimeline(
    data: UsageReport,
    gaps: Map<AppSession, List<UntrackedGap>>,
    onApp: (String) -> Unit,
    onOpenDay: (Int, Boolean) -> Unit,
) {
    val blocks = remember(data.usage.sessions, data.zone) { appSessionBlocks(data.usage.sessions, data.zone).values.flatten() }
    if (blocks.isEmpty()) {
        Box(Modifier.padding(horizontal = 19.dp)) {
            SheetHelp("No individual sessions available on this day.")
        }
        return
    }
    val zoom = rememberSaveable(saver = TimelineZoom.Saver) { TimelineZoom() }
    // The first measurement clamps to the bottom. Later scroll and zoom keep their own anchor.
    val scroll = rememberScrollState(initial = Int.MAX_VALUE)
    val axis = remember(blocks, zoom.scale) { AppActivityAxis(blocks, zoom.scale) }
    var selected by remember(blocks) { mutableStateOf<ActivitySelection?>(null) }
    val density = LocalDensity.current
    val leading = with(density) { axisPadding.toPx() }
    val pending = remember { mutableStateOf<Float?>(null) }
    val changeScale: (Float, Float) -> Unit = { scale, anchor ->
        val before = zoom.scale
        zoom.set(scale)
        if (zoom.scale != before) {
            val position = pending.value ?: scroll.value.toFloat()
            val content = (position + anchor - leading) * zoom.scale / before
            pending.value = (content - anchor + leading).coerceAtLeast(0f)
        }
    }
    val liveChangeScale by rememberUpdatedState(changeScale)
    LaunchedEffect(scroll) {
        snapshotFlow { pending.value }.filterNotNull().collect {
            withFrameNanos { }
            withFrameNanos { }
            val target = pending.value ?: return@collect
            scroll.scrollTo(target.roundToInt())
            if (pending.value == target) pending.value = null
        }
    }

    Column(Modifier.fillMaxSize().padding(horizontal = 19.dp)) {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically) {
            ActivityZoomControl(zoom.scale) { changeScale(it, scroll.viewportSize / 2f) }
            Text("${usageDuration(data.total)} app usage",
                style = TimeboxTheme.type.bodySmall, color = TimeboxTheme.colors.onVariant)
        }
        Box(Modifier.fillMaxSize().testTag("appActivity.timeline").clipToBounds()
            .pointerInput(zoom, scroll) {
                awaitEachGesture {
                    awaitFirstDown(requireUnconsumed = false)
                    do {
                        val event = awaitPointerEvent(PointerEventPass.Initial)
                        if (event.changes.count { it.pressed } >= 2) {
                            val center = event.calculateCentroid(useCurrent = false)
                            if (center.y.isFinite()) liveChangeScale(zoom.scale * event.calculateZoom(), center.y)
                            event.changes.forEach { it.consume() }
                        }
                    } while (event.changes.any { it.pressed })
                }
            }.verticalScroll(scroll)) {
            ActivityGrid(axis, data, scroll, onSelect = { selected = it })
        }
    }
    val close = { selected = null }
    val openApp: (String) -> Unit = { close(); onApp(it) }
    val openDay: (Int, Boolean) -> Unit = { minute, review -> close(); onOpenDay(minute, review) }
    when (val detail = selected) {
        null -> Unit
        is ActivitySelection.Nearby -> UsageSheet("Nearby activity", close) {
            for (entry in detail.entries) {
                val block = entry.block
                SheetRowLink(block.title(data), { selected = ActivitySelection.Block(block) },
                    detail = block.clockRange(data), value = timelineDuration(block.durationMillis))
            }
        }
        is ActivitySelection.Block -> UsageSheet(detail.block.title(data), close) {
            key(detail.block) {
                ActivityBlockDetails(detail.block, data, gaps, openApp, openDay) {
                    selected = ActivitySelection.Session(it)
                }
            }
        }
        is ActivitySelection.Session -> {
            val session = detail.session
            UsageSheet(data.identities.getValue(session.packageName).label, close) {
                Text(sessionRange(session, data), style = TimeboxTheme.type.sectionTitle)
                Text(timelineDuration(session.durationMillis), style = TimeboxTheme.type.body)
                SessionActions(session, data, openApp, openDay)
                ActivityGapReviews(listOf(session), data, gaps, openDay)
            }
        }
    }
}

@Composable
private fun ActivityZoomControl(scale: Float, onScale: (Float) -> Unit) {
    var open by remember { mutableStateOf(false) }
    val colors = TimeboxTheme.colors
    val format = remember { NumberFormat.getNumberInstance().apply { maximumFractionDigits = 1 } }
    val value = "${format.format(scale.toDouble())}×"
    Box {
        TextButton(onClick = { open = true }, modifier = Modifier.semantics { stateDescription = value }) {
            Text("Zoom", style = TimeboxTheme.type.label, color = colors.on)
            Text(value, Modifier.padding(start = 6.dp), style = TimeboxTheme.type.gutter, color = colors.onVariant)
            Icon(Icons.Outlined.ExpandMore, null, Modifier.size(18.dp), tint = colors.onVariant)
        }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            Column(Modifier.width(246.dp).padding(horizontal = 14.dp)) {
                Slider(
                    value = scale,
                    onValueChange = onScale,
                    valueRange = MIN_TIMELINE_ZOOM..MAX_TIMELINE_ZOOM,
                    modifier = Modifier.testTag("appActivity.timeline.zoomSlider").semantics {
                        contentDescription = "Zoom"
                        stateDescription = value
                    },
                    colors = SliderDefaults.colors(thumbColor = colors.accent, activeTrackColor = colors.accent,
                        inactiveTrackColor = colors.high),
                )
                TextButton(onClick = { onScale(1f) }, enabled = scale != 1f) {
                    Text("Reset zoom", style = TimeboxTheme.type.label)
                }
            }
        }
    }
}

private enum class GridLane { Clock, Block, Marker }

private data class GridCell(val lane: GridLane, val top: Float, val centered: Boolean = false)

@Composable
private fun ActivityGrid(
    axis: AppActivityAxis,
    data: UsageReport,
    scroll: ScrollState,
    onSelect: (ActivitySelection) -> Unit,
) {
    val colors = TimeboxTheme.colors
    val hours = remember(axis, data.date, data.zone) { axis.hours(data.date, data.zone) }
    val labels = remember(axis, hours) { axis.clockLabels(hours) }
    val dock = LocalNavigationDockInset.current
    val rail = if (axis.markers.isEmpty()) 0.dp else markerWidth
    val neutral = timelineAccent(null)
    val tints = data.identities.mapValues { (_, identity) -> timelineAccent(identity.iconAccent) }
    val fills = data.identities.mapValues { (_, identity) ->
        identity.iconAccent?.copy(alpha = .11f)?.compositeOver(colors.low) ?: colors.low
    }
    Layout(
        modifier = Modifier.fillMaxWidth().drawBehind {
            val clock = clockWidth.roundToPx().coerceAtMost(size.width.toInt()).toFloat()
            val markers = rail.roundToPx().coerceAtMost(((size.width - clock) / 2).toInt()).toFloat()
            val ltr = layoutDirection == LayoutDirection.Ltr
            val left = if (ltr) clock else markers
            val right = if (ltr) size.width - markers else size.width - clock
            val width = (right - left).coerceAtLeast(0f)
            fun top(dp: Float) = axisPadding.toPx() + dp.dp.toPx()
            val axisX = if (ltr) left else right
            drawLine(colors.hairline, Offset(axisX, top(0f)), Offset(axisX, top(axis.height)), 1.dp.toPx())
            for (hour in hours) {
                val y = top(axis.offset(hour))
                val from = if (ltr) left - 5.dp.toPx() else 0f
                val to = if (ltr) size.width else right + 5.dp.toPx()
                drawLine(colors.hairline, Offset(from, y), Offset(to, y), 1.dp.toPx())
            }
            for (entry in axis.blocks) {
                val block = entry.block
                val y = top(entry.span.top)
                val height = entry.span.height.dp.toPx()
                val edge = minOf(3.dp.toPx(), width)
                val edgeX = if (ltr) left else right - edge
                drawRoundRect(colors.hairline, Offset(left, y), Size(width, height),
                    cornerRadius = CornerRadius(3.dp.toPx()), style = Stroke(1.dp.toPx()))
                for (session in block.sessions) {
                    val span = axis.span(session.startMillis, session.endMillis)
                    val sessionTop = top(span.top)
                    val sessionHeight = span.height.dp.toPx()
                    val fill = block.primaryApp?.let(fills::getValue) ?: colors.low
                    drawRect(fill, Offset(left, sessionTop), Size(width, sessionHeight))
                    drawRect(tints.getValue(session.packageName), Offset(edgeX, sessionTop), Size(edge, sessionHeight))
                }
                if (entry.needsMarker) {
                    val markerX = if (ltr) right else left
                    val direction = if (ltr) 1 else -1
                    val markerY = top(entry.span.center)
                    drawLine(block.primaryApp?.let(tints::getValue) ?: neutral, Offset(markerX, markerY),
                        Offset(markerX + direction * 6.dp.toPx(), markerY), 1.dp.toPx())
                }
            }
        },
        content = {
            for (millis in labels) {
                Text(activityClockLabel(millis, data.zone),
                    Modifier.layoutId(GridCell(GridLane.Clock, axis.offset(millis), centered = true)),
                    style = TimeboxTheme.type.gutter, color = colors.onVariant, maxLines = 1)
            }
            for (pause in axis.pauses) {
                if (pause.millis >= 600_000 && pause.span.height >= 56f) {
                    Text("${usageDuration(pause.millis)} · No reported activity",
                        Modifier.layoutId(GridCell(GridLane.Block, pause.span.center, centered = true)).padding(start = 11.dp),
                        style = TimeboxTheme.type.bodySmall, color = colors.onVariant, maxLines = 1,
                        overflow = TextOverflow.Ellipsis)
                }
            }
            for (entry in axis.blocks) {
                if (entry.needsMarker) continue
                val block = entry.block
                key(block.startMillis) {
                    val action = { onSelect(ActivitySelection.Block(block)) }
                    Box(Modifier.layoutId(GridCell(GridLane.Block, entry.span.top))
                        .blockAction(block, data, action).clipToBounds()
                        .layout { measurable, limits ->
                            val label = measurable.measure(limits)
                            val height = entry.span.height.dp.roundToPx()
                            val top = axisPadding.roundToPx() + entry.span.top.dp.roundToPx()
                            layout(label.width, height) {
                                val labelTop = (scroll.value - top).coerceIn(0, (height - label.height).coerceAtLeast(0))
                                label.placeRelative(0, labelTop)
                            }
                        }) {
                        ActivityBlockLabel(entry, data)
                    }
                }
            }
            for (marker in axis.markers) {
                key(marker.blocks.first().block.startMillis) {
                    ActivityMarkerButton(marker, data, onSelect,
                        Modifier.layoutId(GridCell(GridLane.Marker, marker.span.top)).height(ActivityMarkerHeight.dp))
                }
            }
        },
    ) { measurables, constraints ->
        val width = constraints.maxWidth
        val gutter = clockWidth.roundToPx().coerceAtMost(width)
        val railWidth = rail.roundToPx().coerceAtMost((width - gutter) / 2)
        val blockWidth = width - gutter - railWidth
        val contentTop = axisPadding.roundToPx()
        val items = measurables.map { child ->
            val cell = child.layoutId as GridCell
            val x = when (cell.lane) {
                GridLane.Clock -> 0
                GridLane.Block -> gutter
                GridLane.Marker -> width - railWidth
            }
            val maxWidth = when (cell.lane) {
                GridLane.Clock -> gutter
                GridLane.Block -> blockWidth
                GridLane.Marker -> railWidth
            }
            val minWidth = if (cell.centered) 0 else maxWidth
            val placeable = child.measure(Constraints(minWidth = minWidth, maxWidth = maxWidth))
            val y = contentTop + cell.top.dp.roundToPx() - if (cell.centered) placeable.height / 2 else 0
            Triple(placeable, x, y)
        }
        layout(width, contentTop * 2 + axis.height.dp.roundToPx() + dock.roundToPx() + 30.dp.roundToPx()) {
            for ((item, x, y) in items) item.placeRelative(x, y)
        }
    }
}

private fun Modifier.blockAction(block: AppSessionBlock, data: UsageReport, onClick: () -> Unit): Modifier =
    testTag("appActivity.timeline.block.${block.startMillis}").clickable(role = Role.Button, onClick = onClick)
        .semantics { contentDescription = "${block.title(data)}, ${block.clockRange(data)}, ${timelineDuration(block.durationMillis)} active" }

@Composable
private fun ActivityBlockLabel(entry: ActivityBlock, data: UsageReport) {
    val block = entry.block
    val type = TimeboxTheme.type
    val colors = TimeboxTheme.colors
    Column(Modifier.padding(start = 11.dp, end = 8.dp, top = 9.dp).clearAndSetSemantics { },
        verticalArrangement = Arrangement.spacedBy(5.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
            ActivityMarks(block, data, 22)
            Text(block.title(data), Modifier.weight(1f), style = type.label, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(usageDuration(block.durationMillis), style = type.bodySmall, color = colors.onVariant, maxLines = 1)
        }
        if (entry.span.height >= 72f) {
            Text(block.clockRange(data), style = type.gutter, color = colors.onVariant, maxLines = 1)
        }
        if (entry.span.height >= 96f && block.appDurations.size > 1) {
            val others = block.appDurations.filterKeys { it != block.primaryApp }
            val subtitle = if (block.primaryApp == null) "${block.sessions.size} opens · ${others.size} apps"
                else others.entries.joinToString(" · ") { (name, millis) ->
                    "${data.identities.getValue(name).label} for ${timelineDuration(millis)}"
                }
            Text(subtitle, style = type.bodySmall, color = colors.onVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
            ActivityUsageStrip(block, data)
        }
    }
}

@Composable
private fun ActivityMarkerButton(marker: ActivityMarker, data: UsageReport, onSelect: (ActivitySelection) -> Unit, modifier: Modifier) {
    val colors = TimeboxTheme.colors
    val first = marker.blocks.first()
    val block = first.block
    val count = marker.blocks.size
    val action = {
        onSelect(if (count == 1) ActivitySelection.Block(block) else ActivitySelection.Nearby(marker.blocks))
    }
    val target = if (count == 1) modifier.blockAction(block, data, action)
        else modifier.clickable(role = Role.Button, onClick = action).semantics { contentDescription = "$count nearby blocks" }
    Row(target.padding(start = 7.dp), verticalAlignment = Alignment.CenterVertically) {
        Row(Modifier.clearAndSetSemantics { }.clip(TimeboxShapes.chip).background(colors.low)
            .padding(horizontal = 4.dp, vertical = 3.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            val compactLabel = block.durationMillis >= 60_000L || first.span.height >= 20f
            when {
                count > 1 -> {
                    ActivityMarks(block, data, 16, limit = 1)
                    Text("$count", style = TimeboxTheme.type.gutter, color = colors.onVariant)
                    Text(block.title(data), style = TimeboxTheme.type.gutter, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
                block.appDurations.size > 1 && compactLabel -> {
                    ActivityMarks(block, data, 16, showMixed = true)
                    Text(usageDuration(block.durationMillis), style = TimeboxTheme.type.gutter, color = colors.onVariant)
                }
                else -> {
                    ActivityMarks(block, data, 16)
                    if (compactLabel) Column {
                        Text(if (block.durationMillis < 60_000L) timelineDuration(block.durationMillis)
                            else usageDuration(block.durationMillis), style = TimeboxTheme.type.gutter, color = colors.onVariant)
                        Text(block.title(data), style = TimeboxTheme.type.gutter, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
            }
        }
    }
}

@Composable
private fun ActivityMarks(block: AppSessionBlock, data: UsageReport, size: Int, limit: Int = 2, showMixed: Boolean = false) {
    val apps = if (showMixed) block.appDurations.keys.take(limit)
        else block.primaryApp?.let(::listOf) ?: block.appDurations.keys.take(limit)
    Row(horizontalArrangement = Arrangement.spacedBy((-4).dp), verticalAlignment = Alignment.CenterVertically) {
        for (app in apps) AppMark(data.identities.getValue(app), size.dp)
    }
}

@Composable
private fun ActivityUsageStrip(block: AppSessionBlock, data: UsageReport) {
    val tints = block.sessions.map { timelineAccent(data.identities.getValue(it.packageName).iconAccent) }
    Box(Modifier.fillMaxWidth().height(4.dp).clip(TimeboxShapes.chip).drawBehind {
        var left = 0f
        block.sessions.forEachIndexed { index, session ->
            val width = size.width * (session.durationMillis.toFloat() / block.durationMillis)
            val gap = if (index == block.sessions.lastIndex) 0f else minOf(2.dp.toPx(), width / 2)
            drawRect(tints[index], Offset(left, 0f), Size(width - gap, size.height))
            left += width
        }
    })
}

@Composable
private fun ActivityBlockDetails(
    block: AppSessionBlock,
    data: UsageReport,
    gaps: Map<AppSession, List<UntrackedGap>>,
    onApp: (String) -> Unit,
    onOpenDay: (Int, Boolean) -> Unit,
    onSession: (AppSession) -> Unit,
) {
    var showSessions by rememberSaveable { mutableStateOf(false) }
    val session = block.sessions.singleOrNull()
    Text(session?.let { sessionRange(it, data) } ?: block.clockRange(data), style = TimeboxTheme.type.sectionTitle)
    Text("${timelineDuration(block.durationMillis)} active · ${timelineDuration(block.endMillis - block.startMillis)} elapsed",
        style = TimeboxTheme.type.body, modifier = Modifier.padding(bottom = 10.dp))
    if (session != null) {
        SessionActions(session, data, onApp, onOpenDay)
    } else {
        if (block.appDurations.size > 1) ActivityUsageStrip(block, data)
        Column(verticalArrangement = Arrangement.spacedBy(5.dp), modifier = Modifier.padding(vertical = 7.dp)) {
            for ((name, millis) in block.appDurations) {
                SheetRowLink(data.identities.getValue(name).label, { onApp(name) }, detail = "App history",
                    value = timelineDuration(millis))
            }
        }
        TextButton(onClick = { showSessions = !showSessions }) {
            Text(if (showSessions) "Hide sessions" else "View ${block.sessions.size} sessions")
        }
        if (showSessions) for (original in block.sessions.asReversed()) {
            SheetRowLink(sessionRange(original, data), { onSession(original) },
                detail = data.identities.getValue(original.packageName).label, value = timelineDuration(original.durationMillis))
        }
    }
    ActivityGapReviews(block.sessions, data, gaps, onOpenDay)
}

@Composable
private fun SessionActions(session: AppSession, data: UsageReport, onApp: (String) -> Unit, onOpenDay: (Int, Boolean) -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
        SheetRowLink("App history", { onApp(session.packageName) })
        SheetRowLink("Compare with Actual", { onOpenDay(sessionMinute(session.startMillis, data.zone), false) })
    }
}

@Composable
private fun ActivityGapReviews(
    sessions: List<AppSession>,
    data: UsageReport,
    gaps: Map<AppSession, List<UntrackedGap>>,
    onOpenDay: (Int, Boolean) -> Unit,
) {
    for (session in sessions.asReversed()) for (gap in gaps[session].orEmpty()) {
        SheetRowLink("Review",
            { onOpenDay(maxOf(gap.startMinute, sessionMinute(session.startMillis, data.zone)), true) },
            modifier = Modifier.padding(top = 6.dp), detail = "${durationShort(gap.minutes)} untracked · ${gap.rangeLabel}")
    }
}

private fun AppSessionBlock.title(data: UsageReport): String {
    primaryApp?.let { return data.identities.getValue(it).label }
    val names = appDurations.keys.take(2).joinToString(" & ") { data.identities.getValue(it).label }
    return if (appDurations.size > 2) "$names +${appDurations.size - 2}" else names
}

private fun AppSessionBlock.clockRange(data: UsageReport): String {
    val start = sessionMinute(startMillis, data.zone)
    val end = sessionMinute(endMillis, data.zone)
    return if (start == end) "${sessionTime(startMillis, data.zone)}–${sessionTime(endMillis, data.zone)}"
        else "${hhmm(start)}–${hhmm(end)}"
}

@Composable
private fun timelineAccent(accent: Color?): Color {
    val colors = TimeboxTheme.colors
    return accent?.copy(alpha = .65f)?.compositeOver(if (colors.isDark) Color.White else colors.on) ?: colors.onVariant
}

private fun timelineDuration(millis: Long): String {
    val seconds = millis / 1_000
    if (seconds == 0L) return "<1s"
    return buildList {
        if (seconds >= 3_600) add("${seconds / 3_600}h")
        if (seconds / 60 % 60 > 0) add("${seconds / 60 % 60}m")
        if (seconds % 60 > 0) add("${seconds % 60}s")
    }.joinToString(" ")
}
