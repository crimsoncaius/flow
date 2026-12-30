package com.timebox.android.ui.chronicle

import android.content.Context
import android.content.pm.PackageManager
import android.graphics.Bitmap
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.core.graphics.drawable.toBitmap
import kotlin.math.roundToInt

internal data class AppIdentity(val label: String, val icon: ImageBitmap?, val iconAccent: Color? = null)

/** Resolve on the IO dispatcher. Archived apps may be uninstalled or hidden by package visibility. */
@Suppress("DEPRECATION")
internal fun Context.appIdentity(packageName: String): AppIdentity = try {
    val info = packageManager.getApplicationInfo(packageName, 0)
    val icon = info.loadIcon(packageManager).toBitmap(96, 96, Bitmap.Config.ARGB_8888)
    AppIdentity(
        info.loadLabel(packageManager).toString(),
        icon.asImageBitmap(),
        dominantIconColor(icon),
    )
} catch (_: PackageManager.NameNotFoundException) {
    AppIdentity(packageName, null)
} catch (_: SecurityException) {
    AppIdentity(packageName, null)
}

private fun dominantIconColor(icon: Bitmap): Color? {
    val sample = Bitmap.createScaledBitmap(icon, 32, 32, true)
    val pixels = IntArray(sample.width * sample.height)
    sample.getPixels(pixels, 0, sample.width, 0, 0, sample.width, sample.height)
    return dominantIconColor(pixels)
}

internal fun dominantIconColor(pixels: IntArray): Color? {
    val hueBins = Array(24) { IntArray(4) }
    for (pixel in pixels) {
        if (pixel ushr 24 < 200) continue
        val red = pixel ushr 16 and 255
        val green = pixel ushr 8 and 255
        val blue = pixel and 255
        val max = maxOf(red, green, blue)
        val delta = (max - minOf(red, green, blue)).toFloat()
        if (delta < 60 || max < 100) continue
        val hue = when (max) {
            red -> (green - blue) / delta
            green -> 2 + (blue - red) / delta
            else -> 4 + (red - green) / delta
        }
        val bin = hueBins[((hue * 4).roundToInt() + 24) % 24]
        bin[0] += red
        bin[1] += green
        bin[2] += blue
        bin[3]++
    }
    val (red, green, blue, count) = hueBins.maxBy { it[3] }
    if (count == 0) return null
    return Color((red.toFloat() / count).roundToInt(), (green.toFloat() / count).roundToInt(),
        (blue.toFloat() / count).roundToInt())
}
