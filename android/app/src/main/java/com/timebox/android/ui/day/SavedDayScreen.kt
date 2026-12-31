package com.timebox.android.ui.day

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.timebox.android.data.Day
import com.timebox.android.data.Lane
import com.timebox.android.data.SavedDay
import com.timebox.android.ui.theme.TimeboxDimens
import com.timebox.android.ui.theme.TimeboxTheme
import kotlin.math.roundToInt

internal class SavedDayPromotion(val day: Day) {
    var minute: Int? = null
    var scrollOffset = 0
    private var opened = false

    fun takeMinute(): Int? = minute.also { minute = null }

    fun open(date: java.time.LocalDate): Boolean {
        if (opened || date != day.date) return false
        opened = true
        return true
    }
}

internal val LocalSavedDayPromotion = compositionLocalOf<SavedDayPromotion?> { null }

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun SavedDayScreen(
    frame: SavedDay,
    promotion: SavedDayPromotion,
    onRetry: (() -> Unit)?,
    onSignOut: () -> Unit,
) {
    val day = frame.day
    val colors = TimeboxTheme.colors
    val type = TimeboxTheme.type
    val pages = remember(day) { mapOf(day.date to DayPageState(day, loading = false)) }
    val scroll = rememberScrollState()
    val density = LocalDensity.current
    var gridStart by remember(day) { mutableStateOf(0f) }
    val gridHeight = with(density) { (timelineSlotHeight() * day.slotCount).toPx() }
    val clockChange = day.actualBlocks.any { it.dayLengthMinutes != 1440 }
    val timeline = remember(day) {
        if (clockChange) day.copy(blocks = day.blocks.filter { it.lane != Lane.Actual }) else day
    }

    Column(Modifier.fillMaxSize().background(colors.bg)
        .windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal)).testTag("saved-day")) {
        DayCalendarHeader(selectedDate = day.date, today = day.today, isPlanningMode = false,
            onSetPlanningMode = {}, onSelectDate = {}, onNavigateToday = {}, readOnly = true)
        Column(Modifier.fillMaxWidth().padding(start = 20.dp, end = 20.dp, top = 8.dp, bottom = 9.dp)) {
            FlowRow(modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)
                .background(colors.planned.copy(alpha = 0.06f), androidx.compose.foundation.shape.RoundedCornerShape(14.dp))
                .padding(horizontal = 12.dp),
                verticalArrangement = androidx.compose.foundation.layout.Arrangement.Center) {
                Text(
                    "Saved Day · Read only",
                    Modifier.align(Alignment.CenterVertically).semantics { liveRegion = LiveRegionMode.Polite },
                    color = colors.onVariant, style = type.bodySmall,
                )
                onRetry?.let { TextButton(onClick = it) { Text("Retry") } }
                TextButton(onClick = onSignOut) { Text("Sign out") }
            }
        }
        DayLaneHeader(DayUiState(date = day.date, today = day.today, pages = pages), {}, actualAwaitingSync = frame.actualAwaitingSync)
        BoxWithConstraints(Modifier.weight(1f)) {
            val readingLine = with(density) { (maxHeight * READING_LINE_FRACTION).toPx() }
            LaunchedEffect(day, readingLine, gridStart) {
                val savedMinute = promotion.minute ?: initialScroll(day, null)?.minute ?: DEFAULT_SCROLL_MINUTE
                scroll.scrollTo((gridStart + savedMinute * gridHeight / 1440 - readingLine).roundToInt())
                snapshotFlow { scroll.value }.collect { offset ->
                    promotion.scrollOffset = offset
                    promotion.minute = ((offset + readingLine - gridStart) * 1440 / gridHeight).roundToInt().coerceIn(0, 1439)
                }
            }
            Column(Modifier.fillMaxSize().verticalScroll(scroll).padding(horizontal = TimeboxDimens.screenPadding)) {
                if (clockChange) {
                    androidx.compose.foundation.layout.Box(Modifier.onSizeChanged {
                        gridStart = it.height.toFloat()
                    }) { ReportingDayActuals(day, null) }
                }
                DayTimeline(timeline, selectedBlockId = null, draft = null, onTapSlot = { _, _ -> },
                    onSelectBlock = {}, continuous = true, readOnly = true)
            }
        }
    }
}
