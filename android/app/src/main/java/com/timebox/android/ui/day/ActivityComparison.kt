package com.timebox.android.ui.day

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.unit.dp
import com.timebox.android.data.projectDay
import com.timebox.android.data.remote.ActivitySnapshotDto
import com.timebox.android.data.SLOT_MINUTES
import com.timebox.android.ui.chronicle.UsageReport
import com.timebox.android.ui.chronicle.sessionMinute
import com.timebox.android.ui.components.Kicker
import com.timebox.android.ui.components.LocalNavigationDockInset
import com.timebox.android.ui.durationShort
import com.timebox.android.ui.theme.TimeboxDimens
import com.timebox.android.ui.theme.TimeboxTheme
import java.time.LocalDate

/** The opening report stays mounted while the reading date follows the timeline. */
@Composable
internal fun ActivityComparison(
    snapshot: ActivitySnapshotDto, report: UsageReport, focusMinute: Int?, continuous: Boolean,
    shown: LocalDate, today: LocalDate, onReadingDate: (LocalDate) -> Unit,
) {
    val colors = TimeboxTheme.colors
    val day = remember(snapshot, report.date) { snapshot.projectDay(report.date, null) }
    val usage = remember(report) { DayUsage(day.date, report.zone, report.usage.sessions, report.identities) }
    val start = focusMinute ?: day.timelineNowMinute()?.takeIf { day.date == day.today } ?: listOfNotNull(
        day.actualBlocks.minOfOrNull { it.startMinute },
        usage.sessions.firstOrNull()?.let { sessionMinute(it.startMillis, report.zone) },
    ).minOrNull() ?: 8 * 60
    val zoom = rememberSaveable(saver = TimelineZoom.Saver) { TimelineZoom() }
    val slotPx = with(LocalDensity.current) { TimeboxDimens.slotHeight.toPx() }
    val initial = with(LocalDensity.current) {
        val minutePx = slotPx * zoom.scale / SLOT_MINUTES
        comparisonOpeningOffset(start, minutePx, LocalConfiguration.current.screenHeightDp.dp.roundToPx())
    }
    // Item zero means a different date in each mode. Carry the visible date and its offset,
    // never the raw list index, when switching between them.
    var offset by rememberSaveable { mutableIntStateOf(initial) }
    val list = remember(continuous) {
        LazyListState(if (continuous) dayColumnIndex(shown) else 0, offset)
    }
    val reading by rememberUpdatedState(onReadingDate)
    LaunchedEffect(list) {
        snapshotFlow { itemAtReadingLine(list.columnItems(), list.readingLineY()) }.collect { item ->
            if (item != null) {
                offset = (-item.top).coerceAtLeast(0)
                if (continuous) reading(dayColumnDate(item.index))
            }
        }
    }
    var totals by remember(shown) { mutableStateOf<Pair<Int, String>?>(null) }
    val first = if (continuous) 0 else dayColumnIndex(shown)
    val last = dayColumnIndex(if (continuous) today else shown)
    Column(Modifier.fillMaxSize().padding(horizontal = TimeboxDimens.screenPadding)) {
        Row(Modifier.fillMaxWidth().padding(vertical = 8.dp),
            horizontalArrangement = Arrangement.spacedBy(TimeboxDimens.laneGap)) {
            Spacer(Modifier.width(TimeboxDimens.gutterWidth))
            Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
                Kicker("Actual", colors.actual)
                Text(totals?.first?.let { durationShort(it) } ?: "—", color = colors.actual, style = TimeboxTheme.type.bodySmall)
            }
            Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
                Kicker("Apps", colors.onVariant)
                Text(totals?.second ?: "—", color = colors.onVariant, style = TimeboxTheme.type.bodySmall)
            }
        }
        CompositionLocalProvider(LocalTimelineZoom provides zoom) {
            LazyColumn(
                state = list,
                modifier = Modifier.testTag("appActivity.comparison")
                    .dayColumnPinch(list) { scale -> slotPx * scale * day.slotCount },
                contentPadding = PaddingValues(bottom = LocalNavigationDockInset.current + 12.dp),
            ) {
                items(last - first + 1, key = { dayColumnDate(first + it) }) { index ->
                    val date = dayColumnDate(first + index)
                    val page = remember(snapshot, date) { if (date == day.date) day else snapshot.projectDay(date, null) }
                    val apps = if (date == day.date) usage else rememberDayUsage(page)
                    if (date == shown) {
                        val minutes = remember(page) { page.laneTotals().actual }
                        SideEffect { totals = minutes to apps.totalLabel }
                    }
                    if (continuous) {
                        Box(Modifier.fillMaxWidth().height(2.dp).background(colors.midnightDivider))
                    }
                    DayTimeline(
                        page, null, null, onTapSlot = { _, _ -> }, onSelectBlock = {},
                        continuous = continuous, compareApps = true,
                        apps = { DayAppLane(apps, it, comparing = true) },
                    )
                }
            }
        }
    }
}

// Leave room above late sessions so the reading line stays on the requested date.
internal fun comparisonOpeningOffset(minute: Int, minutePx: Float, height: Int): Int =
    minOf((minute - 60) * minutePx, 1440 * minutePx - height * READING_LINE_FRACTION - 1)
        .toInt().coerceAtLeast(0)
