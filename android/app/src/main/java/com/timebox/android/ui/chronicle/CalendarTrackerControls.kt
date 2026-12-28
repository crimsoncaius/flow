package com.timebox.android.ui.chronicle

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.progressSemantics
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.timebox.android.data.CalendarTracker
import com.timebox.android.data.CalendarTrackerKind
import com.timebox.android.data.CalendarTrackerStatus
import com.timebox.android.data.CalendarView
import com.timebox.android.ui.components.Hairline
import com.timebox.android.ui.theme.TimeboxColors
import com.timebox.android.ui.theme.TimeboxShapes
import com.timebox.android.ui.theme.TimeboxTheme
import java.time.LocalDate
import java.util.Locale

@Composable
internal fun <T> CalendarSegmented(
    options: List<T>,
    selected: T,
    label: (T) -> String,
    onSelect: (T) -> Unit,
) {
    val colors = TimeboxTheme.colors
    Row(
        Modifier.clip(TimeboxShapes.field).background(colors.card).selectableGroup().padding(3.dp),
        horizontalArrangement = Arrangement.spacedBy(2.dp),
    ) {
        options.forEach { option ->
            val current = option == selected
            Box(
                Modifier.clip(TimeboxShapes.cell).background(if (current) colors.raised else Color.Transparent)
                    .selectable(current, role = Role.Tab, onClick = { if (!current) onSelect(option) })
                    .heightIn(min = 38.dp).padding(horizontal = 9.dp),
                contentAlignment = Alignment.Center,
            ) {
                Text(label(option), style = TimeboxTheme.type.bodySmall, color = if (current) colors.on else colors.onVariant)
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun CalendarLayers(calendar: CalendarUiState, onAction: (CalendarAction) -> Unit) {
    val colors = TimeboxTheme.colors
    FlowRow(horizontalArrangement = Arrangement.spacedBy(5.dp), verticalArrangement = Arrangement.spacedBy(5.dp)) {
        CalendarLayer.entries.forEach { layer ->
            val on = layer in calendar.layers
            val color = when (layer) {
                CalendarLayer.Planned -> colors.planned
                CalendarLayer.Actual -> colors.actual
                else -> colors.neutralStrong
            }
            val onColor = when (layer) {
                CalendarLayer.Planned -> colors.onPlanned
                CalendarLayer.Actual -> colors.onActual
                else -> colors.onNeutralStrong
            }
            Row(
                Modifier.heightIn(min = 40.dp).clip(TimeboxShapes.cell)
                    .background(if (on) colors.raised else Color.Transparent)
                    .border(1.dp, colors.hairline, TimeboxShapes.cell)
                    .toggleable(on, role = Role.Checkbox, onValueChange = { onAction(CalendarAction.ToggleLayer(layer)) })
                    .testTag("calendar-layer-${layer.name.lowercase(Locale.ENGLISH)}")
                    .padding(horizontal = 7.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                Box(
                    Modifier.size(14.dp).clip(TimeboxShapes.block)
                        .background(if (on) color else Color.Transparent)
                        .border(1.dp, if (on) color else colors.outline, TimeboxShapes.block),
                    contentAlignment = Alignment.Center,
                ) { if (on) Text("✓", color = onColor, fontSize = 10.sp, lineHeight = 12.sp) }
                Text(layer.label, color = if (on) colors.on else colors.onVariant, style = TimeboxTheme.type.bodySmall)
            }
        }
    }
}

@Composable
internal fun CalendarFocus(calendar: CalendarUiState, tracker: CalendarTracker, onAction: (CalendarAction) -> Unit) {
    val colors = TimeboxTheme.colors
    var expanded by remember { mutableStateOf(false) }
    Row(
        Modifier.fillMaxWidth().background(colors.raised, TimeboxShapes.field).padding(horizontal = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(Modifier.weight(1f)) {
            Row(
                Modifier.fillMaxWidth().clickable(role = Role.Button, onClickLabel = "Highlight on calendar") { expanded = true }
                    .heightIn(min = 42.dp).padding(horizontal = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text("${tracker.name} · ${tracker.cadence.lowercase(Locale.ENGLISH)}", Modifier.weight(1f),
                    maxLines = 1, overflow = TextOverflow.Ellipsis, style = TimeboxTheme.type.bodySmall, color = colors.on)
                Text("⌄", color = colors.onVariant)
            }
            DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
                calendar.availableTrackers.forEach { option ->
                    DropdownMenuItem(
                        text = { Text("${option.name} · ${option.cadence.lowercase(Locale.ENGLISH)}", style = TimeboxTheme.type.bodySmall) },
                        onClick = {
                            expanded = false
                            onAction(CalendarAction.Focus(option.id))
                        },
                    )
                }
            }
        }
        if (calendar.activeTracker != null && (calendar.view == CalendarView.Week || calendar.showsBlocks)) {
            TextButton(
                onClick = { onAction(CalendarAction.Focus(null)) },
                modifier = Modifier.semantics { contentDescription = "Clear focus" },
                contentPadding = PaddingValues(horizontal = 7.dp),
            ) { Text("×", color = colors.onVariant, style = TimeboxTheme.type.sectionTitle) }
        }
    }
}

@Composable
internal fun CalendarTrackerGroups(
    calendar: CalendarUiState,
    date: LocalDate,
    month: Boolean,
    choose: (CalendarTrackerKind) -> Unit,
    onAction: (CalendarAction) -> Unit,
) {
    val kinds = CalendarTrackerKind.entries.filter { kind -> calendar.layers.any { it.kind == kind } }
    if (kinds.isEmpty()) return
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        val sideBySide = month && kinds.size > 1 && maxWidth >= 322.dp && LocalDensity.current.fontScale <= 1.25f
        if (sideBySide) {
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                kinds.forEach { kind ->
                    CalendarTrackerGroup(kind, calendar, date, month, choose, onAction, Modifier.weight(1f))
                }
            }
        } else {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                kinds.forEach { kind -> CalendarTrackerGroup(kind, calendar, date, month, choose, onAction) }
            }
        }
    }
}

@Composable
private fun CalendarTrackerGroup(
    kind: CalendarTrackerKind,
    calendar: CalendarUiState,
    date: LocalDate,
    month: Boolean,
    choose: (CalendarTrackerKind) -> Unit,
    onAction: (CalendarAction) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = TimeboxTheme.colors
    val tracks = calendar.trackers.filter { it.kind == kind }
    val count = tracks.count { it.id in calendar.selected }
    val folded = kind in calendar.folded
    val expanded = kind in calendar.expanded
    val focused = if (month) calendar.monthTracker else calendar.activeTracker
    Column(modifier) {
        Hairline()
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Row(
                Modifier.weight(1f).heightIn(min = 44.dp)
                    .clickable(role = Role.Button, onClickLabel = if (folded) "Expand ${kind.label}" else "Collapse ${kind.label}") {
                        onAction(CalendarAction.Fold(kind))
                    },
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text("${if (folded) "›" else "⌄"} ${kind.label}", style = TimeboxTheme.type.label.copy(fontSize = 12.sp),
                    color = colors.on, maxLines = 1, overflow = TextOverflow.Ellipsis)
                if (!month) Text("  $count of ${tracks.size}", style = TimeboxTheme.type.bodySmall, color = colors.onVariant)
            }
            TextButton(
                onClick = { choose(kind) },
                modifier = Modifier.semantics { contentDescription = "Choose ${kind.label}" },
                contentPadding = PaddingValues(horizontal = 3.dp),
            ) { Text("Choose ›", style = TimeboxTheme.type.bodySmall, color = colors.accent) }
        }
        if (folded) return@Column
        if (count == 0) {
            Text("None selected", style = TimeboxTheme.type.bodySmall, color = colors.onVariant)
        }
        calendar.displayedTrackers(kind).forEach { tracker ->
            val active = tracker.id == focused?.id
            CalendarTrackerRow(tracker, date, active, month, calendar.showsBlocks, onAction)
        }
        if (count > 3) {
            val label = if (expanded) "Show fewer" else "Show ${count - 3} more"
            TextButton(onClick = { onAction(CalendarAction.Expand(kind)) }, contentPadding = PaddingValues(horizontal = 3.dp)) {
                Text(label, style = TimeboxTheme.type.bodySmall, color = colors.accent)
            }
        }
    }
}

@Composable
private fun CalendarTrackerRow(
    tracker: CalendarTracker,
    date: LocalDate,
    active: Boolean,
    month: Boolean,
    showsBlocks: Boolean,
    onAction: (CalendarAction) -> Unit,
) {
    val colors = TimeboxTheme.colors
    Column(Modifier.fillMaxWidth().clip(TimeboxShapes.cell).background(if (active) colors.accentTint else Color.Transparent)) {
        Row(
            Modifier.fillMaxWidth().heightIn(min = 42.dp)
                .selectable(active, role = Role.Button, onClick = { onAction(CalendarAction.Focus(tracker.id.takeUnless { active })) })
                .padding(horizontal = 4.dp),
            horizontalArrangement = Arrangement.spacedBy(3.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(tracker.name, Modifier.weight(1f), style = TimeboxTheme.type.bodySmall, color = colors.on,
                maxLines = 1, overflow = TextOverflow.Ellipsis)
            val day = tracker.days[date]
            val hint = when {
                day == null -> ""
                !month -> day.summary
                tracker.kind == CalendarTrackerKind.Goal -> if (day.state == CalendarTrackerStatus.Upcoming) "–" else calendarDuration(day.minutes)
                day.state == CalendarTrackerStatus.Met -> if (day.count > 1) "✓ ${day.count} sessions" else "✓ Done"
                day.state == CalendarTrackerStatus.Upcoming -> "–"
                else -> trackerDescription(tracker, date)
            }
            if (hint.isNotEmpty()) {
                Text(hint, Modifier.weight(if (month) 0.64f else 1.2f, fill = false),
                    style = TimeboxTheme.type.bodySmall.copy(fontSize = 11.sp), color = colors.onVariant,
                    maxLines = 2, overflow = TextOverflow.Ellipsis)
            }
        }
        if (!month) {
            val start = CalendarView.Week.start(date)
            Row(horizontalArrangement = Arrangement.spacedBy(calendarWeekGap)) {
                if (showsBlocks) Spacer(Modifier.width(calendarAxisWidth))
                (0L..6L).forEach { index ->
                    val day = start.plusDays(index)
                    val (fill, _) = trackerColors(tracker, day)
                    Box(
                        Modifier.weight(1f).heightIn(min = 44.dp).clip(TimeboxShapes.cell)
                            .background(if (day in tracker.days) fill else Color.Transparent)
                            .then(if (date == day) Modifier.border(1.dp, colors.accent, TimeboxShapes.cell) else Modifier)
                            .selectable(date == day, role = Role.Button,
                                onClick = { onAction(CalendarAction.SelectDay(day, tracker.id)) })
                            .semantics { contentDescription = "$day, ${tracker.name}, ${trackerDescription(tracker, day)}" },
                        contentAlignment = Alignment.Center,
                    ) { CalendarTrackerMark(tracker, day) }
                }
            }
        }
    }
}

internal fun trackerDescription(tracker: CalendarTracker, date: LocalDate): String {
    val day = tracker.days[date] ?: return "Inactive"
    val state = day.state
    if (state == CalendarTrackerStatus.Upcoming) return "Upcoming"
    if (tracker.kind == CalendarTrackerKind.Goal) return "${calendarDuration(day.minutes)} recorded"
    val status = when (state) {
        CalendarTrackerStatus.Met -> "Completed"
        CalendarTrackerStatus.Missed -> "Missed"
        CalendarTrackerStatus.Open -> "Open"
        CalendarTrackerStatus.Excused -> "Excused"
        else -> "No session"
    }
    if (day.count <= 0 || (state == CalendarTrackerStatus.Met && day.count == 1)) return status
    val unit = if (day.count == 1) "session" else "sessions"
    return "$status · ${day.count} $unit"
}

internal fun goalTone(colors: TimeboxColors, minutes: Double): Pair<Color, Color> = when {
    minutes <= 0 -> colors.raised to colors.onVariant
    colors.isDark -> {
        val fill = when {
            minutes <= 30 -> Color(0xFF15312D)
            minutes <= 60 -> Color(0xFF1A433D)
            minutes <= 120 -> Color(0xFF205750)
            else -> Color(0xFF11685F)
        }
        fill to colors.on
    }
    minutes <= 30 -> colors.actualTint to Color(0xFF15564E)
    minutes <= 60 -> Color(0xFFA5D8CE) to Color(0xFF10483F)
    minutes <= 120 -> Color(0xFF62AC9F) to Color(0xFF062922)
    else -> Color(0xFF11685F) to colors.onActual
}

@Composable
internal fun trackerColors(tracker: CalendarTracker, date: LocalDate): Pair<Color, Color> {
    val colors = TimeboxTheme.colors
    val day = tracker.days[date]
    return if (tracker.kind == CalendarTrackerKind.Goal) goalTone(colors, day?.minutes ?: 0.0)
    else (if (day?.state == CalendarTrackerStatus.Met) colors.actualTint else colors.raised) to colors.on
}

@Composable
internal fun CalendarTrackerMark(tracker: CalendarTracker, date: LocalDate) {
    val colors = TimeboxTheme.colors
    val day = tracker.days[date]
    if (day == null || day.state == CalendarTrackerStatus.Upcoming) {
        Spacer(Modifier.height(16.dp))
        return
    }
    if (tracker.kind == CalendarTrackerKind.Goal) {
        val label = when {
            day.minutes <= 0 -> "–"
            day.minutes % 60.0 == 30.0 && day.minutes >= 60 -> "${day.minutes.toInt() / 60}.5h"
            else -> calendarDuration(day.minutes).replace(" ", "")
        }
        Text(label, color = goalTone(colors, day.minutes).second, style = TimeboxTheme.type.bodySmall.copy(fontSize = 10.sp),
            maxLines = 1, overflow = TextOverflow.Ellipsis)
        return
    }
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(2.dp),
    ) {
        when (day.state) {
            CalendarTrackerStatus.Met -> {
                Box(Modifier.size(16.dp).background(colors.actual, CircleShape), contentAlignment = Alignment.Center) {
                    Text(if (day.count > 1) day.count.toString() else "✓",
                        color = colors.onActual, fontSize = 10.sp, lineHeight = 12.sp)
                }
            }
            CalendarTrackerStatus.Missed -> Box(Modifier.size(5.dp).background(colors.outline, CircleShape))
            CalendarTrackerStatus.Open -> Box(Modifier.size(12.dp).border(1.dp, colors.accent, CircleShape))
            CalendarTrackerStatus.Excused -> Text("○", color = colors.onVariant, style = TimeboxTheme.type.bodySmall)
            else -> Text("–", color = colors.onVariant, style = TimeboxTheme.type.bodySmall)
        }
        if (day.count > 0 && day.state != CalendarTrackerStatus.Met) {
            Text(day.count.toString(), color = colors.on, style = TimeboxTheme.type.bodySmall.copy(fontSize = 10.sp))
        }
    }
}

@Composable
internal fun CalendarTrackerSummary(tracker: CalendarTracker, date: LocalDate) {
    val colors = TimeboxTheme.colors
    val point = tracker.days[date]
    if (tracker.kind == CalendarTrackerKind.Goal) {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
            Text("Recorded hours", color = colors.onVariant, style = TimeboxTheme.type.bodySmall)
            Row(horizontalArrangement = Arrangement.spacedBy(2.dp), verticalAlignment = Alignment.CenterVertically) {
                Text("Less ", color = colors.onVariant, style = TimeboxTheme.type.bodySmall)
                listOf(30.0, 60.0, 120.0, 121.0).forEach { minutes ->
                    Box(Modifier.size(12.dp, 9.dp).background(goalTone(colors, minutes).first, TimeboxShapes.block))
                }
                Text(" More", color = colors.onVariant, style = TimeboxTheme.type.bodySmall)
            }
        }
    } else {
        val legend = if (tracker.cadence.equals("Daily", true)) "✓ Completed     • Missed     ○ Open" else "✓ Completed"
        Text(legend, color = colors.onVariant, style = TimeboxTheme.type.bodySmall)
    }
    if (point != null) {
        Column(
            Modifier.fillMaxWidth().background(colors.raised, TimeboxShapes.card).padding(10.dp),
            verticalArrangement = Arrangement.spacedBy(7.dp),
        ) {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(tracker.name, Modifier.weight(1f), color = colors.on, style = TimeboxTheme.type.bodySmall)
                Text(point.summary, color = colors.actual, style = TimeboxTheme.type.bodySmall)
            }
            point.progress?.let {
                Box(Modifier.fillMaxWidth().height(5.dp)
                    .progressSemantics(it.toFloat().coerceIn(0f, 1f))
                    .clip(CircleShape).background(colors.goalTrack)) {
                    Box(Modifier.fillMaxWidth(it.toFloat().coerceIn(0f, 1f)).fillMaxHeight().background(colors.goalProgress))
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
internal fun CalendarTrackerDirectory(
    calendar: CalendarUiState,
    category: CalendarTrackerKind,
    onCategory: (CalendarTrackerKind) -> Unit,
    onAction: (CalendarAction) -> Unit,
    onClose: () -> Unit,
) {
    val colors = TimeboxTheme.colors
    var query by rememberSaveable(category) { mutableStateOf("") }
    val all = calendar.trackers.filter { it.kind == category }
    val chosen = calendar.selected
    val matches = all.filter { it.name.contains(query.trim(), ignoreCase = true) }
    val matchIds = matches.map { it.id }
    val filtered = query.isNotBlank()
    val layer = CalendarLayer.entries.first { it.kind == category }

    ModalBottomSheet(
        onDismissRequest = onClose,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.sheet,
    ) {
        Column(
            Modifier.fillMaxWidth().fillMaxHeight(0.87f).imePadding().padding(horizontal = 16.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text("Show on Calendar", Modifier.weight(1f).semantics { heading() },
                    style = TimeboxTheme.type.sectionTitle.copy(fontSize = 20.sp), color = colors.on)
                TextButton(onClick = onClose) { Text("Done", color = colors.accent) }
            }
            CalendarSegmented(CalendarTrackerKind.entries, category,
                label = { kind -> "${kind.label} ${calendar.trackers.count { it.kind == kind && it.id in chosen }}" },
                onSelect = onCategory)
            if (layer !in calendar.layers) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("${category.label} hidden on Calendar", Modifier.weight(1f), color = colors.onVariant, style = TimeboxTheme.type.bodySmall)
                    TextButton(onClick = { onAction(CalendarAction.ToggleLayer(layer)) }) { Text("Show", color = colors.accent) }
                }
            }
            OutlinedTextField(
                value = query, onValueChange = { query = it },
                modifier = Modifier.fillMaxWidth().testTag("calendar-tracker-search"),
                placeholder = { Text("Search ${category.label.lowercase(Locale.ENGLISH)}", style = TimeboxTheme.type.bodySmall) },
                singleLine = true,
            )
            FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Text("${all.count { it.id in chosen }} of ${all.size} selected",
                    Modifier.align(Alignment.CenterVertically), style = TimeboxTheme.type.bodySmall, color = colors.onVariant)
                if (matches.isNotEmpty()) {
                    TextButton(
                        enabled = matchIds.any { it !in chosen },
                        onClick = { onAction(CalendarAction.SetTrackers(category, matchIds, true)) },
                        contentPadding = PaddingValues(horizontal = 4.dp),
                    ) { Text(if (filtered) "Select matches" else "Select all", style = TimeboxTheme.type.bodySmall) }
                    TextButton(
                        enabled = matchIds.any { it in chosen },
                        onClick = { onAction(CalendarAction.SetTrackers(category, matchIds, false)) },
                        contentPadding = PaddingValues(horizontal = 4.dp),
                    ) { Text(if (filtered) "Clear matches" else "Clear", style = TimeboxTheme.type.bodySmall) }
                }
            }
            LazyColumn(Modifier.weight(1f)) {
                if (matches.isEmpty()) item {
                    Text("No matches. Try a different name.", color = colors.onVariant, style = TimeboxTheme.type.bodySmall)
                }
                items(matches, key = { it.id }) { tracker ->
                    val enabled = tracker.id in chosen
                    Hairline()
                    Row(
                        Modifier.fillMaxWidth().heightIn(min = 54.dp)
                            .toggleable(enabled, role = Role.Switch,
                                onValueChange = { onAction(CalendarAction.SetTrackers(category, listOf(tracker.id), it)) }),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Column(Modifier.weight(1f).padding(vertical = 4.dp)) {
                            Text(tracker.name, style = TimeboxTheme.type.body, color = colors.on)
                            Text(tracker.cadence, style = TimeboxTheme.type.bodySmall, color = colors.onVariant)
                        }
                        Switch(checked = enabled, onCheckedChange = null)
                    }
                }
            }
            Text("These choices apply to Month and Week. Tracking continues for hidden items.",
                Modifier.padding(bottom = 8.dp), style = TimeboxTheme.type.bodySmall, color = colors.onVariant)
        }
    }
}
