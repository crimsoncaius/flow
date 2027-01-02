package com.timebox.android.ui.chronicle

import com.timebox.android.ui.hhmm
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

internal const val ActivityMarkerHeight = 48f

internal data class ActivitySpan(val top: Float, val bottom: Float) {
    val height get() = bottom - top
    val center get() = (top + bottom) / 2
}

internal data class ActivityBlock(val block: AppSessionBlock, val span: ActivitySpan) {
    val needsMarker get() = span.height < ActivityMarkerHeight
}

internal data class ActivityMarker(val center: Float, val blocks: List<ActivityBlock>) {
    val span get() = ActivitySpan(center - ActivityMarkerHeight / 2, center + ActivityMarkerHeight / 2)
}

internal data class ActivityPause(val span: ActivitySpan, val millis: Long)

internal class AppActivityAxis(grouped: List<AppSessionBlock>, scale: Float) {
    private val latest = grouped.maxOf { it.endMillis }
    private val earliest = grouped.minOf { it.startMillis }
    private val dpPerMillis = scale * 4.0 / 60_000.0

    val height = offset(latest)
    val blocks = grouped.sortedBy { it.startMillis }.map {
        ActivityBlock(it, span(it.startMillis, it.endMillis))
    }
    val pauses = blocks.zipWithNext().mapNotNull { (older, newer) ->
        val millis = newer.block.startMillis - older.block.endMillis
        if (millis <= 0) null else ActivityPause(ActivitySpan(older.span.bottom, newer.span.top), millis)
    }
    val markers = buildList {
        val short = this@AppActivityAxis.blocks.filter { it.needsMarker }
        var first = 0
        while (first < short.size) {
            val center = short[first].span.center
            var next = first + 1
            while (next < short.size && short[next].span.center - center < ActivityMarkerHeight) next++
            add(ActivityMarker(center, short.subList(first, next)))
            first = next
        }
    }

    fun offset(millis: Long): Float = ((millis - earliest) * dpPerMillis).toFloat()

    fun span(start: Long, end: Long) = ActivitySpan(offset(start), offset(end))

    fun hours(date: LocalDate, zone: ZoneId): List<Long> = (0L..24L).flatMap { hour ->
        val local = date.atStartOfDay().plusHours(hour)
        zone.rules.getValidOffsets(local).map { local.toInstant(it).toEpochMilli() }
    }.filter { it in earliest..latest }.sorted()

    fun clockLabels(hours: List<Long>): List<Long> = buildList {
        if (hours.firstOrNull()?.let { offset(it) >= 24f } != false) add(earliest)
        addAll(hours)
        if (height - offset(last()) >= 24f) add(latest)
    }
}

internal fun activityClockLabel(millis: Long, zone: ZoneId): String {
    val time = Instant.ofEpochMilli(millis).atZone(zone)
    val repeated = time.offset != time.withEarlierOffsetAtOverlap().offset
    return hhmm(time.hour * 60 + time.minute) + if (repeated) "²" else ""
}
