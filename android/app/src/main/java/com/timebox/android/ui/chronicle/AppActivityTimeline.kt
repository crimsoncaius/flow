package com.timebox.android.ui.chronicle

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.ChevronRight
import androidx.compose.material.icons.outlined.ExpandLess
import androidx.compose.material.icons.outlined.ExpandMore
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.compositeOver
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.timebox.android.ui.components.Hairline
import com.timebox.android.ui.components.SheetHelp
import com.timebox.android.ui.components.SheetRowLink
import com.timebox.android.ui.day.UntrackedGap
import com.timebox.android.ui.durationShort
import com.timebox.android.ui.hhmm
import com.timebox.android.ui.theme.TimeboxShapes
import com.timebox.android.ui.theme.TimeboxTheme

private val clockWidth = 54.dp
private val blockShape = RoundedCornerShape(topStart = 4.dp, bottomStart = 4.dp, topEnd = 14.dp, bottomEnd = 14.dp)

internal fun LazyListScope.usageTimeline(
    timeline: Map<UsagePeriod, List<AppSessionBlock>>,
    data: UsageReport,
    gaps: Map<AppSession, List<UntrackedGap>>,
    onApp: (String) -> Unit,
    onOpenDay: (Int, Boolean) -> Unit,
    onSession: (AppSession) -> Unit,
) {
    if (timeline.isEmpty()) item { SheetHelp("No individual sessions available on this day.") }
    for ((period, blocks) in timeline) {
        item { UsageHeading(period.label, usageDuration(blocks.sumOf { it.durationMillis })) }
        itemsIndexed(blocks, key = { _, block -> "usage-${block.startMillis}" }) { index, block ->
            if (index > 0) UsagePause(blocks[index - 1].startMillis - block.endMillis)
            for (session in block.sessions.asReversed()) {
                for (gap in gaps[session].orEmpty()) {
                    TimelineGapReview(gap) {
                        onOpenDay(maxOf(gap.startMinute, sessionMinute(session.startMillis, data.zone)), true)
                    }
                }
            }
            TimelineSessionCard(block, data, onApp, onOpenDay, onSession)
        }
    }
}

@Composable
private fun UsagePause(millis: Long) {
    if (millis <= 0) {
        Spacer(Modifier.height(4.dp))
        return
    }
    val colors = TimeboxTheme.colors
    val labelled = millis >= 600_000L
    val height = when {
        labelled -> 44.dp
        millis >= 180_000L -> 30.dp
        else -> 16.dp
    }
    Box(Modifier.fillMaxWidth().heightIn(min = height).padding(start = clockWidth).drawBehind {
        val x = 1.5.dp.toPx()
        drawLine(colors.outline, Offset(x, 0f), Offset(x, size.height), strokeWidth = 1.dp.toPx(),
            pathEffect = PathEffect.dashPathEffect(floatArrayOf(3.dp.toPx(), 3.dp.toPx())))
    }.padding(start = 14.dp), contentAlignment = Alignment.CenterStart) {
        if (labelled) Text("${usageDuration(millis)} · No reported activity", style = TimeboxTheme.type.bodySmall,
            color = colors.onVariant)
    }
}

@Composable
private fun TimelineGapReview(gap: UntrackedGap, onReview: () -> Unit) {
    val colors = TimeboxTheme.colors
    val type = TimeboxTheme.type
    Row(Modifier.fillMaxWidth().padding(bottom = 6.dp).clip(TimeboxShapes.card).background(colors.low)
        .clickable(role = Role.Button, onClick = onReview).padding(horizontal = 12.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text("${durationShort(gap.minutes)} untracked", style = type.label)
            Text(gap.rangeLabel, style = type.bodySmall, color = colors.onVariant)
        }
        Text("Review", style = type.label, color = colors.accent)
        Icon(Icons.Outlined.ChevronRight, null, tint = colors.accent)
    }
}

@Composable
private fun TimelineSessionCard(
    block: AppSessionBlock,
    data: UsageReport,
    onApp: (String) -> Unit,
    onOpenDay: (Int, Boolean) -> Unit,
    onSession: (AppSession) -> Unit,
) {
    val colors = TimeboxTheme.colors
    val type = TimeboxTheme.type
    var expanded by rememberSaveable { mutableStateOf(false) }
    var showSessions by rememberSaveable { mutableStateOf(false) }
    val identities = data.identities
    val primary = block.primaryApp?.let(identities::getValue)
    val multipleApps = block.appDurations.size > 1
    val leadingApps = block.appDurations.keys.take(2).map(identities::getValue)
    val otherApps = block.appDurations.size - leadingApps.size
    val title = primary?.label ?: leadingApps.joinToString(" & ") { it.label } +
        if (otherApps > 0) " +$otherApps" else ""
    val accent = primary?.iconAccent
    val fill = accent?.copy(alpha = .11f)?.compositeOver(colors.low) ?: colors.low
    val edge = timelineAccent(accent)
    val minHeight = (50 + 82 * (block.durationMillis / 2_100_000f).coerceAtMost(1f)).dp
        .coerceAtLeast(if (multipleApps) 84.dp else 50.dp)
    val start = hhmm(sessionMinute(block.startMillis, data.zone))
    val end = hhmm(sessionMinute(block.endMillis, data.zone))
    val axisStyle = type.gutter.copy(fontSize = 12.sp, fontFeatureSettings = "tnum")

    Box(Modifier.fillMaxWidth()) {
        Column(Modifier.fillMaxWidth().padding(start = clockWidth).clip(blockShape).background(fill).drawBehind {
            val width = 3.dp.toPx()
            val x = if (layoutDirection == LayoutDirection.Ltr) 0f else size.width - width
            drawRect(edge, topLeft = Offset(x, 0f), size = Size(width, size.height))
        }) {
            Column(Modifier.fillMaxWidth().clickable(role = Role.Button) { expanded = !expanded }
                .semantics { stateDescription = if (expanded) "Expanded" else "Collapsed" }
                .heightIn(min = minHeight).padding(horizontal = 12.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterVertically)) {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    if (primary != null) AppMark(primary, 29.dp)
                    else Row(horizontalArrangement = Arrangement.spacedBy((-7).dp), verticalAlignment = Alignment.CenterVertically) {
                        leadingApps.forEach { AppMark(it, 29.dp) }
                    }
                    Text(title, Modifier.weight(1f), style = type.label.copy(fontSize = 15.sp),
                        maxLines = 2, overflow = TextOverflow.Ellipsis)
                    Text(if (block.durationMillis < 60_000) "<1m" else timelineDuration(block.durationMillis), style = type.bodySmall)
                    Icon(if (expanded) Icons.Outlined.ExpandLess else Icons.Outlined.ExpandMore, null,
                        Modifier.size(16.dp), tint = colors.onVariant)
                }
                if (multipleApps) {
                    if (primary == null) {
                        Text("${block.sessions.size} opens · ${block.appDurations.size} apps", style = type.bodySmall,
                            color = colors.onVariant)
                    } else {
                        for ((name, millis) in block.appDurations) {
                            if (name == block.primaryApp) continue
                            Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                                AppMark(identities.getValue(name), 16.dp)
                                Text("${identities.getValue(name).label} for ${timelineDuration(millis)}",
                                    style = type.bodySmall, color = colors.onVariant)
                            }
                        }
                    }
                    AppUsageStrip(block, identities)
                }
            }
            if (expanded) Column(Modifier.fillMaxWidth().padding(horizontal = 12.dp).padding(bottom = 8.dp)) {
                TimelineBreakdown(block, data, showSessions, { showSessions = !showSessions }, onApp, onOpenDay, onSession)
            }
        }
        Box(Modifier.matchParentSize()) {
            Column(Modifier.width(clockWidth).fillMaxHeight().padding(vertical = 6.dp), Arrangement.SpaceBetween) {
                Text(end, style = axisStyle, color = colors.onVariant)
                if (block.durationMillis >= 60_000 && start != end) Text(start, style = axisStyle, color = colors.onVariant)
            }
        }
    }
}

@Composable
private fun AppUsageStrip(block: AppSessionBlock, identities: Map<String, AppIdentity>) {
    val tints = block.sessions.map { timelineAccent(identities.getValue(it.packageName).iconAccent) }
    Canvas(Modifier.fillMaxWidth().height(5.dp).clip(TimeboxShapes.chip)) {
        var left = 0f
        block.sessions.forEachIndexed { index, session ->
            val width = size.width * (session.durationMillis.toFloat() / block.durationMillis)
            val gap = if (index == block.sessions.lastIndex) 0f else minOf(2.dp.toPx(), width / 2)
            drawRect(tints[index], topLeft = Offset(left, 0f), size = Size(width - gap, size.height))
            left += width
        }
    }
}

@Composable
private fun TimelineBreakdown(
    block: AppSessionBlock,
    data: UsageReport,
    showSessions: Boolean,
    onToggleSessions: () -> Unit,
    onApp: (String) -> Unit,
    onOpenDay: (Int, Boolean) -> Unit,
    onSession: (AppSession) -> Unit,
) {
    val colors = TimeboxTheme.colors
    val type = TimeboxTheme.type
    for ((name, millis) in block.appDurations) {
        val app = data.identities.getValue(name)
        Row(Modifier.fillMaxWidth().padding(vertical = 5.dp), horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalAlignment = Alignment.CenterVertically) {
            AppMark(app, 20.dp)
            Text(app.label, Modifier.weight(1f), style = type.bodySmall)
            Text(timelineDuration(millis), style = type.bodySmall)
        }
    }
    val session = block.sessions.singleOrNull()
    if (session != null) {
        Text(sessionRange(session, data), style = type.bodySmall, color = colors.onVariant,
            modifier = Modifier.padding(vertical = 5.dp))
        SheetRowLink("App history", { onApp(session.packageName) })
        SheetRowLink("Show in Day", { onOpenDay(sessionMinute(session.startMillis, data.zone), false) })
    } else {
        Hairline()
        Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(role = Role.Button, onClick = onToggleSessions)
            .semantics { stateDescription = if (showSessions) "Expanded" else "Collapsed" },
            verticalAlignment = Alignment.CenterVertically) {
            Text("View ${block.sessions.size} sessions", Modifier.weight(1f), style = type.label)
            Icon(if (showSessions) Icons.Outlined.ExpandLess else Icons.Outlined.ExpandMore, null,
                Modifier.size(17.dp), tint = colors.onVariant)
        }
        if (showSessions) for (original in block.sessions.asReversed()) {
            SheetRowLink(sessionRange(original, data), { onSession(original) },
                detail = data.identities.getValue(original.packageName).label, value = timelineDuration(original.durationMillis))
        }
    }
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
