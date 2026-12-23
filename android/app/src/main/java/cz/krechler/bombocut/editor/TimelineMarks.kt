// What is drawn on the timeline's blocks (iOS WaveformShape, FadeRamp, LoopMarks, trimBand, DiagonalStripes, BeatTicks,
// LaneText, DisabledLook, PickMark): plain drawing, no touches.
package cz.krechler.bombocut.editor

import android.graphics.Paint
import android.graphics.Typeface
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.VisibilityOff
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.engine.Waveforms
import cz.krechler.bombocut.engine.WavePart
import cz.krechler.bombocut.model.GifLoop
import kotlin.math.ceil
import kotlin.math.floor

/** The part of a block that is built: from `a` to `b` seconds from its start (a long block never becomes wider than the
 *  timeline and a bit to spare on both sides). */
data class Piece(val a: Double, val b: Double) {
    companion object {
        fun of(start: Double, length: Double, seen: ClosedFloatingPointRange<Double>): Piece {
            val a = (seen.start - start).coerceIn(0.0, length)
            return Piece(a, (seen.endInclusive - start).coerceIn(a, length))
        }
    }
}

object Marks {
    val clipInk = Color.White
    /** Sound blocks: lime (a little dimmer until selected), the waveform dark green. */
    val soundInk = Color(0.16f, 0.30f, 0.04f)
    val textTint = Color(0.55f, 0.35f, 1f)
    val mediaTint = Color(0.3f, 0.52f, 1f)
    /** Adjustment layers: grey with diagonal stripes, so they never read as a picture or a text. */
    val adjustTint = Color(0.3f, 0.3f, 0.3f)

    /** A calm color of its own for each media file (the same every time), under its frames while they are being made. */
    fun tint(file: String): Color {
        var h = 7
        for (c in file) h = h * 31 + c.code
        return Color.hsv(((h.toLong() and 0xffffffffL) % 360).toFloat(), 0.38f, 0.36f)
    }
}

/** Lane text: one bold font, widths measured once per string. */
object LaneText {
    private val widths = HashMap<String, Float>()
    internal val ink = Paint(Paint.ANTI_ALIAS_FLAG).apply { typeface = Typeface.DEFAULT_BOLD }
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { typeface = Typeface.DEFAULT_BOLD; textSize = 9f }

    /** In dp, at 9 dp. */
    fun width(s: String): Float = widths[s] ?: ceil(paint.measureText(s)).also { if (widths.size > 4000) widths.clear(); widths[s] = it }
}

/** A word of lane text, its middle at `y` (dp from the block's left, 9 dp high letters). */
fun DrawScope.laneText(s: String, x: Float, color: Color, y: Float = size.height / 2) = drawIntoCanvas {
    val ink = LaneText.ink
    ink.textSize = 9.dp.toPx()
    ink.color = color.toArgb()
    it.nativeCanvas.drawText(s, x * density, y - (ink.ascent() + ink.descent()) / 2, ink)
}

/** The heights of a waveform's columns for a piece of a block, made once and drawn many times. */
class WaveColumns(val heights: FloatArray, val x: Float)

fun waveColumns(peaks: ByteArray, w: WavePart, piece: Piece, px: Float): WaveColumns? {
    val width = (w.length * px).toFloat()
    val n = maxOf(1, (width / Waveforms.step).toInt())
    if (peaks.isEmpty() || w.length <= 0 || width < 2) return null
    val top = Waveforms.loudest(peaks, w.source(0.0), w.source(w.length))
    if (top <= 1e-4) return null
    val h = Waveforms.columns(peaks, n, piece.a / w.length, piece.b / w.length, w.fadeIn / w.length, w.fadeOut / w.length, top) { u -> w.source(u * w.length) }
    val first = floor(piece.a / w.length * n).toInt().coerceIn(0, n)
    return WaveColumns(h, (first * Waveforms.step - piece.a * px).toFloat())
}

/** A waveform as one solid shape rising from the bottom of a band `band` dp high. */
fun DrawScope.waveform(c: WaveColumns, color: Color, band: Float) {
    if (c.heights.isEmpty()) return
    val step = Waveforms.step * density
    val h = band * density * 0.66f
    val x0 = c.x * density
    val p = Path()
    p.moveTo(x0, size.height)
    c.heights.forEachIndexed { k, v -> p.lineTo(x0 + (k + 0.5f) * step, size.height - maxOf(0.5f * density, h * v)) }
    p.lineTo(x0 + c.heights.size * step, size.height)
    p.close()
    drawPath(p, color)
}

/** Sound fades: the corner above the ramp is shaded, the ramp is a line. `x0` and `x1`: the block's ends here (dp). */
fun DrawScope.fadeRamp(fadeIn: Float, fadeOut: Float, x0: Float, x1: Float) {
    fun corner(from: Float, to: Float) {
        val a = from * density; val b = to * density
        drawPath(Path().apply { moveTo(a, 0f); lineTo(b, 0f); lineTo(a, size.height); close() }, Color.Black.copy(alpha = 0.32f))
        drawLine(Color.White.copy(alpha = 0.9f), Offset(a, size.height), Offset(b, 0f), 1.5f * density, StrokeCap.Round)
    }
    if (fadeIn > 1) corner(x0, minOf(x1, x0 + fadeIn))
    if (fadeOut > 1) corner(x1, maxOf(x0, x1 - fadeOut))
}

/** A keyframe. */
fun DrawScope.diamond(x: Float, y: Float, r: Float, color: Color, edge: Boolean = true) {
    fun shape(s: Float) = Path().apply { moveTo(x, y - s); lineTo(x + s, y); lineTo(x, y + s); lineTo(x - s, y); close() }
    if (edge) drawPath(shape(r + 1.5f * density), Color.Black.copy(alpha = 0.55f))
    drawPath(shape(r), color)
}

/** A stretch with a dashed edge: cut away (red), added (lime), or how far the footage goes. Dp. */
fun DrawScope.band(x: Float, width: Float, color: Color, fill: Float, line: Float = 1.5f, dash: Float = 4f) {
    if (width < 1) return
    drawRect(color.copy(alpha = fill), Offset(x * density, 0f), Size(width * density, size.height))
    drawRect(color, Offset((x + line / 2) * density, line / 2 * density), Size(maxOf(0f, width - line) * density, size.height - line * density),
             style = Stroke(line * density, pathEffect = PathEffect.dashPathEffect(floatArrayOf(dash * density, 3 * density))))
}

fun DrawScope.frame(color: Color, width: Float, radius: Float, dash: FloatArray? = null) {
    val w = width * density
    drawRoundRect(color, Offset(w / 2, w / 2), Size(size.width - w, size.height - w), CornerRadius(radius * density),
                  Stroke(w, pathEffect = dash?.let { d -> PathEffect.dashPathEffect(FloatArray(d.size) { d[it] * density }) }))
}

/** An animated GIF's loop ends: faint lines across the block (its edges snap to them). `origin`: where its first frame
 *  would be, seconds from the block's start. */
fun DrawScope.loopMarks(origin: Double, loop: Double, rate: Double, piece: Piece, px: Float) {
    // zoomed far out the lines would only blur into each other
    if (loop / maxOf(rate, 0.01) * px < 5) return
    for (t in GifLoop.ends(origin, loop, rate, piece.a, piece.b)) {
        val x = ((t - piece.a) * px).toFloat() * density
        drawLine(Color.Black.copy(alpha = 0.3f), Offset(x + density, 0f), Offset(x + density, size.height), density)
        drawLine(Color.White.copy(alpha = 0.55f), Offset(x, 0f), Offset(x, size.height), density)
    }
}

fun DrawScope.stripes(color: Color, gap: Float = 7f) = clipRect {
    var x = -size.height
    while (x < size.width) {
        drawLine(color, Offset(x, size.height), Offset(x + size.height, 0f), 2.5f * density)
        x += gap * density
    }
}

/** Beats hanging from a sound's top: biggest on bars, smaller between beats. `x`: dp in the block, level 2 = a bar. */
fun DrawScope.beatTicks(marks: List<Pair<Float, Int>>, color: Color) {
    for ((x, level) in marks) {
        val w = (if (level == 2) 2.5f else if (level == 1) 1.5f else 1f) * density
        val h = (if (level == 2) 9f else if (level == 1) 6f else 4f) * density
        drawRoundRect(color, Offset(x * density - w / 2, 0f), Size(w, h), CornerRadius(w / 2))
    }
}

/** Something disabled: a crossed-out eye in its corner (the block itself is faded). */
@Composable
fun OffBadge(modifier: Modifier = Modifier) = Box(modifier.padding(2.dp).size(14.dp).background(Color.Black.copy(alpha = 0.7f), CircleShape), contentAlignment = Alignment.Center) {
    Icon(Icons.Filled.VisibilityOff, null, tint = Color.White, modifier = Modifier.size(10.dp))
}

/** Picking: lime with a tick = picked, dashed with a star = what the setting comes from. */
@Composable
fun PickMark(source: Boolean, picked: Boolean, radius: Float, modifier: Modifier) {
    Box(modifier, contentAlignment = Alignment.Center) {
        Canvas(Modifier.matchParentSize()) {
            if (!source) drawRoundRect(if (picked) Theme.accent.copy(alpha = 0.5f) else Color.Black.copy(alpha = 0.35f), cornerRadius = CornerRadius(radius * density))
            frame(if (source || picked) Theme.accent else Color.White.copy(alpha = 0.35f), 2f, radius, if (source) floatArrayOf(5f, 3f) else null)
        }
        if (picked || source) Box(Modifier.size(16.dp).background(if (picked) Color.Black else Color.Black.copy(alpha = 0.55f), CircleShape), contentAlignment = Alignment.Center) {
            Text(if (picked) "✓" else "★", color = Theme.accent, fontSize = 10.sp, lineHeight = 12.sp, fontWeight = FontWeight.Black)
        }
    }
}

/** The edge a dragged block snapped to: a soft lime line down the whole timeline. */
@Composable
fun SnapLine(modifier: Modifier) = Canvas(modifier.size(14.dp, 1000.dp)) {
    drawRect(Brush.horizontalGradient(listOf(Theme.accent.copy(alpha = 0f), Theme.accent.copy(alpha = 0.28f), Theme.accent.copy(alpha = 0f))))
    drawRect(Theme.accent.copy(alpha = 0.9f), Offset(size.width / 2 - density, 0f), Size(2 * density, size.height))
}
