package com.timebox.android.ui.chronicle

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.timebox.android.ui.theme.TimeboxDimens
import com.timebox.android.ui.theme.TimeboxTheme
import java.time.LocalDate

@Composable
internal fun ChronicleScreen(
    state: ChronicleUiState,
    onCalendarAction: (CalendarAction) -> Unit,
    onOpenDay: (LocalDate) -> Unit,
    onRetry: () -> Unit,
    onSelectView: (ChronicleView) -> Unit,
    onClearHighlights: () -> Unit,
    trendsContent: @Composable () -> Unit = {},
    habitsContent: @Composable () -> Unit = {},
    timeGoalsContent: @Composable () -> Unit = {},
) {
    val tabState = rememberSaveableStateHolder()
    when (state.view) {
        ChronicleView.Trends -> trendsContent()
        ChronicleView.Habits -> tabState.SaveableStateProvider("habits") { habitsContent() }
        ChronicleView.TimeGoals -> tabState.SaveableStateProvider("time-goals") { timeGoalsContent() }
        ChronicleView.Calendar -> CalendarScreen(state, onCalendarAction, onOpenDay, onRetry) {
            state.highlightedType?.let { name ->
                ChronicleHighlight(
                    name = name,
                    days = state.highlightedDays,
                    range = state.highlightedRange,
                    onBack = { onSelectView(ChronicleView.Trends) },
                    onClear = onClearHighlights,
                )
            }
        }
    }
}

/** Calendar header while Trends contributing days are highlighted: a breadcrumb back to the range and a one-line summary. */
@Composable
private fun ChronicleHighlight(
    name: String,
    days: Map<String, Double>,
    range: TrendHighlightRange?,
    onBack: () -> Unit,
    onClear: () -> Unit,
) {
    val colors = TimeboxTheme.colors
    val segments = name.split('/').filter { it.isNotEmpty() }
    val leaf = segments.lastOrNull() ?: name
    val summary = buildAnnotatedString {
        segments.dropLast(1).forEach { parent -> withStyle(SpanStyle(color = colors.onVariant)) { append("$parent / ") } }
        withStyle(SpanStyle(fontWeight = FontWeight.Medium)) { append(leaf) }
        append(chronicleHighlightSummary(days, range))
    }
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = TimeboxDimens.screenPadding)
            .padding(bottom = 12.dp)
            .height(IntrinsicSize.Min)
            .testTag("chronicle-highlight"),
    ) {
        Box(Modifier.width(2.dp).fillMaxHeight().background(colors.actual))
        Column(Modifier.weight(1f).padding(start = 12.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    "Trends",
                    style = TimeboxTheme.type.bodySmall,
                    color = colors.onVariant,
                    textDecoration = TextDecoration.Underline,
                    modifier = Modifier
                        .clickable(role = Role.Button, onClickLabel = "Back to Trends", onClick = onBack)
                        .padding(vertical = 10.dp),
                )
                Text(
                    range?.let { "  ›  ${chronicleHighlightRangeLabel(it)}" } ?: "",
                    style = TimeboxTheme.type.bodySmall,
                    color = colors.onVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                TextButton(onClick = onClear, contentPadding = PaddingValues(horizontal = 8.dp)) {
                    Text("Clear", style = TimeboxTheme.type.bodySmall, color = colors.onVariant)
                }
            }
            Text(summary, color = colors.on, fontSize = 17.sp, lineHeight = 23.sp, fontWeight = FontWeight.Light)
        }
    }
}

/** "Week · 21–27 Sep 2026", using the same date label Trends shows for the range. */
internal fun chronicleHighlightRangeLabel(range: TrendHighlightRange): String {
    val kind = if (range.period == "custom") "Custom range" else range.period.replaceFirstChar { it.uppercase() }
    return "$kind · ${trendRangeLabel(range.period, range.start, range.end)}"
}

/** The sentence after the Task Type name: " on 2 of 7 days, 2h 5m in total." */
internal fun chronicleHighlightSummary(days: Map<String, Double>, range: TrendHighlightRange?): String {
    val total = trendDuration(days.values.sum())
    val count = days.size
    if (range == null) return " on $count ${if (count == 1) "day" else "days"}, $total in total."
    val rangeDays = java.time.temporal.ChronoUnit.DAYS.between(range.start, range.end) + 1
    return " on $count of $rangeDays ${if (rangeDays == 1L) "day" else "days"}, $total in total."
}
