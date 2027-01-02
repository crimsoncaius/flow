package com.timebox.android.ui.chronicle

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowForward
import androidx.compose.material.icons.outlined.ChevronLeft
import androidx.compose.material.icons.outlined.ChevronRight
import androidx.compose.material.icons.outlined.CalendarToday
import androidx.compose.material.icons.outlined.Schedule
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.Flag
import androidx.compose.material.icons.outlined.Tune
import androidx.compose.material3.IconButton
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.timebox.android.ui.day.DisplaySettingsDialog
import com.timebox.android.ui.day.VisibilityRow
import com.timebox.android.data.CalendarBlock
import com.timebox.android.data.CalendarDay
import com.timebox.android.data.CalendarTracker
import com.timebox.android.data.CalendarTrackerKind
import com.timebox.android.data.CalendarView
import com.timebox.android.ui.components.ConnectionProgress
import com.timebox.android.ui.components.ErrorState
import com.timebox.android.ui.components.Hairline
import com.timebox.android.ui.components.LoadingState
import com.timebox.android.ui.components.LocalNavigationDockInset
import com.timebox.android.ui.components.RoundIconButton
import com.timebox.android.ui.components.ScreenBackButton
import com.timebox.android.ui.theme.TimeboxDimens
import com.timebox.android.ui.theme.TimeboxShapes
import com.timebox.android.ui.theme.TimeboxTheme
import com.timebox.android.ui.workouts.WorkoutChronicleLink
import java.time.DayOfWeek
import java.time.LocalDate
import java.time.YearMonth
import java.time.format.DateTimeFormatter
import java.time.format.TextStyle
import java.util.Locale
import kotlin.math.roundToInt

private val monthHeading = DateTimeFormatter.ofPattern("MMMM uuuu", Locale.ENGLISH)
private val shortDate = DateTimeFormatter.ofPattern("MMM d", Locale.ENGLISH)
internal val calendarDayHeading = DateTimeFormatter.ofPattern("EEE, MMM d", Locale.ENGLISH)
private val timelineHours = listOf("0:00", "6:00", "12:00", "18:00", "24:00")
private val timelineHeight = 136.dp
private const val MINUTES_IN_DAY = 1440.0

@Composable
internal fun CalendarScreen(
    state: ChronicleUiState,
    onAction: (CalendarAction) -> Unit,
    onOpenDay: (LocalDate) -> Unit,
    onRetry: () -> Unit,
    highlight: @Composable () -> Unit,
) {
    val calendar = state.calendar
    val today = state.today
    val date = calendar.date ?: today
    val colors = TimeboxTheme.colors
    var directory by remember { mutableStateOf<CalendarTrackerKind?>(null) }

    Column(Modifier.fillMaxSize()) {
        Row(
            Modifier.fillMaxWidth().statusBarsPadding().padding(horizontal = 16.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            ScreenBackButton()
            Text("Calendar", Modifier.weight(1f).semantics { heading() }, style = TimeboxTheme.type.sectionTitle, color = colors.on)
            CalendarSegmented(
                CalendarView.entries,
                calendar.view,
                label = { it.label },
                onSelect = { onAction(CalendarAction.Show(it)) },
            )
            CalendarDisplay(calendar, onAction)
        }
        when {
            calendar.loading && calendar.date == null -> LoadingState(Modifier.weight(1f).fillMaxWidth())
            calendar.error != null && calendar.date == null ->
                ErrorState(calendar.error, onRetry, Modifier.weight(1f).fillMaxWidth())
            else -> {
                val scroll = key(calendar.view) { rememberScrollState() }
                Column(
                    Modifier.weight(1f).fillMaxWidth().verticalScroll(scroll)
                        .padding(horizontal = TimeboxDimens.screenPadding)
                        .padding(bottom = TimeboxDimens.bottomInset + LocalNavigationDockInset.current),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    CalendarNavigation(calendar.view, date, onAction)
                    if (calendar.loading) ConnectionProgress()
                    calendar.error?.let {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(it, Modifier.weight(1f), color = colors.error, style = TimeboxTheme.type.bodySmall)
                            TextButton(onClick = onRetry) { Text("Retry") }
                        }
                    }
                    highlight()
                    val displayTracker = if (calendar.view == CalendarView.Month) calendar.monthTracker else calendar.activeTracker
                    displayTracker?.let { CalendarFocus(calendar, it, onAction) }
                    val choose: (CalendarTrackerKind) -> Unit = { directory = it }
                    val chooseDate: (LocalDate, String?) -> Unit = { day, tracker -> onAction(CalendarAction.SelectDay(day, tracker)) }
                    val move = rememberUpdatedState(onAction)
                    val swipe = Modifier.pointerInput(calendar.view, calendar.view.start(date)) {
                        var distance = 0f
                        detectHorizontalDragGestures(
                            onDragStart = { distance = 0f },
                            onDragEnd = {
                                if (kotlin.math.abs(distance) > 55.dp.toPx()) {
                                    move.value(CalendarAction.Move(if (distance < 0f) 1 else -1))
                                }
                            },
                            onHorizontalDrag = { change, delta -> change.consume()
                                distance += delta },
                        )
                    }
                    if (calendar.view == CalendarView.Month) {
                        CalendarMonth(state, date, swipe, chooseDate)
                        WorkoutChronicleLink(date.withDayOfMonth(1))
                    } else {
                        CalendarWeek(state, date, swipe, chooseDate)
                        CalendarTrackerGroups(calendar, date, month = false, choose, onAction)
                    }
                    CalendarPreview(calendar, date, today, choose, onAction, onOpenDay)
                }
            }
        }
    }

    directory?.let {
        CalendarTrackerDirectory(calendar, it, onCategory = { category -> directory = category },
            onAction = onAction, onClose = { directory = null })
    }
}

@Composable
private fun CalendarDisplay(calendar: CalendarUiState, onAction: (CalendarAction) -> Unit) {
    var open by rememberSaveable { mutableStateOf(false) }
    IconButton(onClick = { open = true }) {
        Icon(Icons.Outlined.Tune, "Display settings", tint = TimeboxTheme.colors.onVariant)
    }
    if (open) DisplaySettingsDialog(onDismiss = { open = false }) {
        CalendarLayer.entries.forEach { layer ->
            val icon = when (layer) {
                CalendarLayer.Planned -> Icons.Outlined.CalendarToday
                CalendarLayer.Actual -> Icons.Outlined.Schedule
                CalendarLayer.Habits -> Icons.Outlined.CheckCircle
                CalendarLayer.Goals -> Icons.Outlined.Flag
            }
            VisibilityRow(layer.label, icon, layer in calendar.layers) { onAction(CalendarAction.ToggleLayer(layer)) }
        }
    }
}

@Composable
private fun CalendarNavigation(view: CalendarView, date: LocalDate, onAction: (CalendarAction) -> Unit) {
    val colors = TimeboxTheme.colors
    val title = if (view == CalendarView.Month) date.format(monthHeading) else {
        val start = view.start(date)
        "${start.format(shortDate)} – ${start.plusDays(6).format(shortDate)}"
    }
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Text(title, Modifier.weight(1f).semantics { heading() }, style = TimeboxTheme.type.screenTitle, color = colors.on)
        TextButton(onClick = { onAction(CalendarAction.Today) }, contentPadding = PaddingValues(horizontal = 5.dp)) {
            Text("Today", color = colors.accent, style = TimeboxTheme.type.bodySmall)
        }
        RoundIconButton(Icons.Outlined.ChevronLeft, "Previous ${view.query}",
            { onAction(CalendarAction.Move(-1)) }, tint = colors.on, diameter = 34.dp, background = colors.raised)
        RoundIconButton(Icons.Outlined.ChevronRight, "Next ${view.query}",
            { onAction(CalendarAction.Move(1)) }, tint = colors.on, diameter = 34.dp, background = colors.raised)
    }
}

@Composable
private fun CalendarMonth(
    state: ChronicleUiState,
    date: LocalDate,
    modifier: Modifier,
    chooseDate: (LocalDate, String?) -> Unit,
) {
    val month = YearMonth.from(date)
    val calendar = state.calendar
    val focus = calendar.monthTracker
    val colors = TimeboxTheme.colors
    Column(modifier.fillMaxWidth().testTag("calendar-month"), verticalArrangement = Arrangement.spacedBy(3.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(3.dp)) {
            DayOfWeek.entries.forEach { weekday ->
                Text(weekday.getDisplayName(TextStyle.SHORT, Locale.ENGLISH), Modifier.weight(1f),
                    style = TimeboxTheme.type.bodySmall, color = colors.onVariant, textAlign = TextAlign.Center)
            }
        }
        rangeMonthCells(month).chunked(7).forEach { week ->
            Row(horizontalArrangement = Arrangement.spacedBy(3.dp)) {
                week.forEach { day ->
                    if (day == null) {
                        Spacer(Modifier.weight(1f))
                    } else {
                        val data = calendar.snapshot?.days?.get(day)
                        val trend = state.highlightedDays[day.toString()]
                        val background = when {
                            trend != null -> colors.accentTint
                            focus != null -> trackerColors(focus, day).first
                            day == date -> colors.accentTint
                            else -> colors.raised
                        }
                        val description = calendarDayDescription(state, day, focus)
                        Column(
                            Modifier.weight(1f).heightIn(min = 51.dp).clip(TimeboxShapes.cell)
                                .background(background)
                                .then(if (day == date) Modifier.border(1.5.dp, colors.accent, TimeboxShapes.cell) else Modifier)
                                .selectable(day == date, role = Role.Button, onClick = { chooseDate(day, null) })
                                .semantics { contentDescription = description }
                                .testTag("calendar-day-$day")
                                .padding(horizontal = 5.dp, vertical = 4.dp),
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.Center,
                        ) {
                            CalendarDayNumber(day, state.today, focus?.let { trackerColors(it, day).second } ?: colors.on)
                            if (focus != null) {
                                CalendarTrackerMark(focus, day)
                            }
                            if (CalendarLayer.Planned in calendar.layers) {
                                DurationBar(data?.planned.totalMinutes(), colors.planned)
                            }
                            if (CalendarLayer.Actual in calendar.layers) {
                                DurationBar(data?.actual.totalMinutes(), colors.actual)
                            }
                        }
                    }
                }
            }
        }
    }
    if (focus != null) CalendarTrackerSummary(focus, date)
    else if (calendar.showsBlocks) Text("Full bar = 12h", color = colors.onVariant, style = TimeboxTheme.type.bodySmall)
}

@Composable
private fun DurationBar(minutes: Double, color: Color) {
    val colors = TimeboxTheme.colors
    Spacer(Modifier.height(2.dp))
    Box(Modifier.fillMaxWidth().height(4.dp).clip(CircleShape)
        .background(if (minutes > 0) colors.gridSoft else Color.Transparent)) {
        if (minutes > 0) Box(Modifier.fillMaxWidth((minutes / 720).toFloat().coerceIn(0f, 1f)).fillMaxHeight().background(color))
    }
}

@Composable
private fun CalendarDayNumber(date: LocalDate, today: LocalDate, color: Color) {
    val colors = TimeboxTheme.colors
    Box(
        Modifier.sizeIn(minWidth = 24.dp, minHeight = 24.dp).clip(CircleShape)
            .background(if (date == today) colors.accent else Color.Transparent),
        contentAlignment = Alignment.Center,
    ) {
        Text(date.dayOfMonth.toString(), style = TimeboxTheme.type.bodySmall,
            color = if (date == today) colors.onAccent else color, maxLines = 1)
    }
}

internal val calendarAxisWidth = 28.dp
internal val calendarWeekGap = 3.dp

@Composable
private fun CalendarWeek(
    state: ChronicleUiState,
    date: LocalDate,
    modifier: Modifier,
    chooseDate: (LocalDate, String?) -> Unit,
) {
    val calendar = state.calendar
    val start = CalendarView.Week.start(date)
    val colors = TimeboxTheme.colors
    val selected = calendar.activeTracker?.takeIf {
        it.kind == CalendarTrackerKind.Goal && CalendarLayer.Actual in calendar.layers
    }
    Row(modifier.fillMaxWidth().testTag("calendar-week"), horizontalArrangement = Arrangement.spacedBy(calendarWeekGap)) {
        if (calendar.showsBlocks) {
            Column(Modifier.width(calendarAxisWidth).clearAndSetSemantics {}) {
                Spacer(Modifier.height(50.dp))
                Column(Modifier.height(timelineHeight), verticalArrangement = Arrangement.SpaceBetween) {
                    timelineHours.forEach {
                        Text(it, color = colors.onVariant, style = TimeboxTheme.type.gutter.copy(fontSize = 9.sp))
                    }
                }
            }
        }
        (0L..6L).forEach { index ->
            val day = start.plusDays(index)
            val data = calendar.snapshot?.days?.get(day)
            val lanes = calendar.lanes(data)
            val description = calendarDayDescription(state, day)
            val background = if (day == date || day.toString() in state.highlightedDays) colors.accentTint else Color.Transparent
            Column(
                Modifier.weight(1f).clip(TimeboxShapes.cell).background(background)
                    .then(if (day == date) Modifier.border(1.dp, colors.accent, TimeboxShapes.cell) else Modifier)
                    .selectable(day == date, role = Role.Button, onClick = { chooseDate(day, null) })
                    .semantics { contentDescription = description }
                    .testTag("calendar-day-$day"),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Column(Modifier.heightIn(min = 50.dp).padding(vertical = 2.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(day.dayOfWeek.getDisplayName(TextStyle.SHORT, Locale.ENGLISH),
                        style = TimeboxTheme.type.bodySmall, color = colors.onVariant, maxLines = 1)
                    CalendarDayNumber(day, state.today, colors.on)
                }
                if (calendar.showsBlocks) VerticalCalendarTimeline(lanes, selected?.id)
            }
        }
    }
}

@Composable
private fun VerticalCalendarTimeline(lanes: List<Pair<CalendarLayer, List<CalendarBlock>>>, focusId: String?) {
    val colors = TimeboxTheme.colors
    Canvas(Modifier.fillMaxWidth().height(timelineHeight)) {
        val unit = (size.width - 4.dp.toPx()) / lanes.size
        for (hour in 0..4) {
            val y = (size.height - 1.dp.toPx()) * hour / 4
            drawLine(colors.gridStrong, Offset(0f, y), Offset(size.width, y), 1.dp.toPx())
        }
        lanes.forEachIndexed { index, (layer, blocks) ->
            val color = if (layer == CalendarLayer.Planned) colors.planned else colors.actual
            blocks.forEach { block ->
                val alpha = if (focusId == null || focusId in block.goalIds) 1f else 0.22f
                val y = size.height * (block.startMinute / MINUTES_IN_DAY).toFloat()
                val height = size.height * ((block.endMinute - block.startMinute) / MINUTES_IN_DAY).toFloat()
                drawRoundRect(color.copy(alpha = alpha), Offset(2.dp.toPx() + unit * index, y),
                    Size((unit - 2.dp.toPx()).coerceAtLeast(0f), height.coerceAtLeast(0f)), CornerRadius(2.dp.toPx()))
            }
        }
    }
}

@Composable
private fun CalendarPreview(
    calendar: CalendarUiState,
    date: LocalDate,
    today: LocalDate,
    choose: (CalendarTrackerKind) -> Unit,
    onAction: (CalendarAction) -> Unit,
    onOpenDay: (LocalDate) -> Unit,
) {
    val colors = TimeboxTheme.colors
    val data = calendar.snapshot?.days?.get(date)
    val focus = calendar.activeTracker
    val goalFocus = focus?.takeIf { it.kind == CalendarTrackerKind.Goal }
    val lanes = calendar.lanes(data)
    Column(
        Modifier.fillMaxWidth().background(colors.raised, TimeboxShapes.card).padding(12.dp)
            .testTag("calendar-preview"),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(date.format(calendarDayHeading), Modifier.weight(1f).semantics { heading() },
                style = TimeboxTheme.type.sectionTitle.copy(fontSize = 18.sp), color = colors.on)
            if (date >= today) {
                Text(if (date == today) "Today" else "Upcoming", style = TimeboxTheme.type.bodySmall, color = colors.onVariant)
            }
        }
        if (calendar.showsBlocks) {
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                lanes.forEach { (layer, blocks) ->
                    val color = if (layer == CalendarLayer.Planned) colors.planned else colors.actual
                    Column(Modifier.weight(1f)) {
                        Text(layer.label, color = color, style = TimeboxTheme.type.bodySmall)
                        Text(calendarDuration(blocks.totalMinutes(), "—"), color = color, style = TimeboxTheme.type.sectionTitle.copy(fontSize = 18.sp))
                    }
                }
            }
            lanes.forEach { (layer, blocks) ->
                val color = if (layer == CalendarLayer.Planned) colors.planned else colors.actual
                Canvas(Modifier.fillMaxWidth().height(14.dp).clip(TimeboxShapes.field).background(colors.card)) {
                    blocks.forEach { block ->
                        val start = size.width * (block.startMinute / MINUTES_IN_DAY).toFloat()
                        val length = size.width * ((block.endMinute - block.startMinute) / MINUTES_IN_DAY).toFloat()
                        val dimmed = CalendarLayer.Actual in calendar.layers && goalFocus != null && goalFocus.id !in block.goalIds
                        val alpha = if (dimmed) 0.22f else 1f
                        drawRoundRect(color.copy(alpha = alpha), Offset(start, 0f),
                            Size(length.coerceAtLeast(0f), size.height), CornerRadius(2.dp.toPx()))
                    }
                }
            }
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                timelineHours.forEach { Text(it, style = TimeboxTheme.type.bodySmall, color = colors.onVariant) }
            }
        }
        if (calendar.view == CalendarView.Month) {
            CalendarTrackerGroups(calendar, date, month = true, choose, onAction)
        }
        if (focus != null && date in focus.days) {
            Hairline()
            Text("${focus.name} · ${trackerDescription(focus, date)}", color = colors.on, style = TimeboxTheme.type.bodySmall)
            if (goalFocus != null && date <= today && CalendarLayer.Actual in calendar.layers) {
                CalendarBlockList(data?.actual.orEmpty().filter { goalFocus.id in it.goalIds })
            }
        } else if (focus == null && calendar.view == CalendarView.Week && lanes.isNotEmpty()) {
            val (layer, blocks) = lanes.lastOrNull { it.first == CalendarLayer.Actual && date <= today }
                ?: lanes.first()
            if (layer != CalendarLayer.Actual || date <= today) {
                var showBlocks by remember(date, layer) { mutableStateOf(false) }
                Hairline()
                TextButton(onClick = { showBlocks = !showBlocks }, contentPadding = PaddingValues(horizontal = 2.dp)) {
                    Text("${if (showBlocks) "⌄" else "›"} ${layer.label} blocks · ${blocks.size}",
                        color = colors.on, style = TimeboxTheme.type.bodySmall)
                }
                if (showBlocks) CalendarBlockList(blocks)
            }
        }
        if (!data?.completed.isNullOrEmpty()) {
            Hairline()
            Text("Completed tasks", style = TimeboxTheme.type.bodySmall, color = colors.onVariant)
            data?.completed?.forEach { Text("✓  $it", style = TimeboxTheme.type.bodySmall, color = colors.actual) }
        }
        Button(
            onClick = { onOpenDay(date) },
            modifier = Modifier.fillMaxWidth(),
            shape = TimeboxShapes.cell,
            colors = ButtonDefaults.buttonColors(containerColor = colors.on, contentColor = colors.raised),
        ) {
            Text("Open Day", style = TimeboxTheme.type.button)
            Spacer(Modifier.width(8.dp))
            Icon(Icons.AutoMirrored.Outlined.ArrowForward, contentDescription = null, modifier = Modifier.size(16.dp))
        }
    }
}

@Composable
private fun CalendarBlockList(blocks: List<CalendarBlock>) {
    val colors = TimeboxTheme.colors
    if (blocks.isEmpty()) Text("No blocks", color = colors.onVariant, style = TimeboxTheme.type.bodySmall)
    blocks.forEach { block ->
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            val start = block.startMinute.toInt()
            Text(String.format(Locale.ENGLISH, "%02d:%02d", start / 60, start % 60), color = colors.onVariant, style = TimeboxTheme.type.bodySmall)
            Text(block.name, color = colors.on, style = TimeboxTheme.type.bodySmall, maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
    }
}

internal fun calendarDayDescription(
    state: ChronicleUiState,
    date: LocalDate,
    focus: CalendarTracker? = null,
): String = buildList {
    add(date.toString())
    if (date == state.today) add("Today")
    val trend = state.highlightedDays[date.toString()]
    if (trend != null) add("Trends, ${calendarDuration(trend / 60)}")
    val day = state.calendar.snapshot?.days?.get(date)
    if (day == null) {
        if (trend == null) add("Activity not loaded")
    } else {
        if (focus != null) add("${focus.name}, ${trackerDescription(focus, date)}")
        state.calendar.lanes(day).forEach { (layer, blocks) ->
            add("${layer.label} ${calendarDuration(blocks.totalMinutes())}")
        }
    }
}.joinToString(", ")

private fun CalendarUiState.lanes(day: CalendarDay?) = buildList {
    if (CalendarLayer.Planned in layers) add(CalendarLayer.Planned to day?.planned.orEmpty())
    if (CalendarLayer.Actual in layers) add(CalendarLayer.Actual to day?.actual.orEmpty())
}

internal fun List<CalendarBlock>?.totalMinutes() = this?.sumOf { it.minutes } ?: 0.0

internal fun calendarDuration(minutes: Double, empty: String = "0h"): String {
    if (minutes <= 0) return empty
    if (minutes < 1) return "<1m"
    val total = minutes.roundToInt()
    val hours = total / 60
    val remainder = total % 60
    return listOfNotNull(hours.takeIf { it > 0 }?.let { "${it}h" }, remainder.takeIf { it > 0 }?.let { "${it}m" }).joinToString(" ")
}
