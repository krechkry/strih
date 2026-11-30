// Ported from Bombocut/Engine/Waveform.swift (iOS 1.3.2): WaveformShape (the real waveform of a stretch of a file as
// one solid shape rising from the bottom edge, bent down by the fades) and FadeRamp (a fade's shaded corner and
// ramp line), drawn with Compose. The peaks come from WaveformCache.
package cz.krechler.bombocut.editor

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import cz.krechler.bombocut.model.WaveformMath

/** Dark green of a waveform on a lime sound block (iOS SoundLane.ink). */
val WaveInk = Color(0.16f, 0.30f, 0.04f)

/**
 * The waveform of `length` seconds of the file from `from` across the whole width (fades as parts of the width),
 * a column every 1.5 dp like an editor draws it.
 */
fun DrawScope.waveform(peaks: FloatArray, from: Double, length: Double, color: Color, fadeIn: Double = 0.0, fadeOut: Double = 0.0,
                       source: ((Double) -> Double)? = null, local: Double = 0.0) {
    if (size.width <= 1f) return
    val step = 1.5f * density
    val n = maxOf(1, (size.width / step).toInt())
    val cols = WaveformMath.columns(peaks, from, length, n, fadeIn, fadeOut, source, local)
    if (cols.all { it == 0f }) return
    val h = size.height
    val p = Path()
    p.moveTo(0f, h)
    for (k in 0 until n) p.lineTo((k + 0.5f) * step, h - maxOf(0.5f, h * cols[k]))
    p.lineTo(n * step, h)
    p.close()
    drawPath(p, color)
}

/** A fade drawn on a block: the corner above the ramp shaded, the ramp as a line (widths in pixels). */
fun DrawScope.fadeRamps(fadeIn: Float, fadeOut: Float) {
    val w = size.width; val h = size.height
    fun corner(x0: Float, x1: Float) {
        val p = Path().apply { moveTo(x0, 0f); lineTo(x1, 0f); lineTo(x0, h); close() }
        drawPath(p, Color.Black.copy(alpha = 0.32f))
        drawLine(Color.White.copy(alpha = 0.9f), Offset(x0, h), Offset(x1, 0f), strokeWidth = 1.5f * density, cap = StrokeCap.Round)
    }
    if (fadeIn > density) corner(0f, minOf(fadeIn, w))
    if (fadeOut > density) corner(w, w - minOf(fadeOut, w))
}
