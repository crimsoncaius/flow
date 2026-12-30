package com.timebox.android.ui.components

import androidx.compose.foundation.ScrollState
import androidx.compose.ui.geometry.Offset
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.unit.dp
import com.timebox.android.ui.theme.TimeboxTheme

internal fun headerFadeAlpha(index: Int, offset: Int, height: Float): Float =
    if (index > 0) 1f else (offset / height).coerceIn(0f, 1f)

@Composable
internal fun Modifier.scrollHeaderFade(state: LazyListState, fadeBottom: Boolean = false): Modifier =
    scrollEdges({ headerFadeAlpha(state.firstVisibleItemIndex, state.firstVisibleItemScrollOffset, it) },
        { if (fadeBottom) state.footerAlpha(it) else 0f })

private fun LazyListState.footerAlpha(height: Float): Float {
    if (!canScrollForward) return 0f
    val layout = layoutInfo
    val last = layout.visibleItemsInfo.lastOrNull() ?: return 0f
    if (last.index < layout.totalItemsCount - 1) return 1f
    return footerFadeAlpha(last.offset + last.size, layout.afterContentPadding, layout.viewportEndOffset, height)
}

internal fun footerFadeAlpha(end: Int, padding: Int, viewportEnd: Int, height: Float): Float =
    ((end + padding - viewportEnd) / height).coerceIn(0f, 1f)

@Composable
internal fun Modifier.scrollHeaderFade(state: ScrollState): Modifier =
    scrollEdges({ headerFadeAlpha(0, state.value, it) }, { 0f })

@Composable
private fun Modifier.scrollEdges(topAlpha: (Float) -> Float, bottomAlpha: (Float) -> Float): Modifier {
    val background = TimeboxTheme.colors.bg
    return drawWithCache {
        val height = 24.dp.toPx()
        val brush = Brush.verticalGradient(listOf(background, background.copy(alpha = 0f)), endY = height)
        val bottom = Brush.verticalGradient(listOf(background.copy(alpha = 0f), background),
            startY = size.height - height, endY = size.height)
        onDrawWithContent {
            drawContent()
            val alpha = topAlpha(height)
            val footer = bottomAlpha(height)
            if (footer > 0f) drawRect(bottom, alpha = footer, topLeft = Offset(0f, size.height - height), size = Size(size.width, height))
            if (alpha > 0f) drawRect(brush, size = Size(size.width, height), alpha = alpha)
        }
    }
}
