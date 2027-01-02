// Ported from Bombocut/Editor/MotionPreview.swift (LoopClock, MiniScene, FXPreview) and the tile drawings in
// DadcamControls, LowQualityControls and BokehControls.swift: a tiny looping picture of what an effect does, drawn from
// shapes, on its tile in the Effects library. One small Canvas per tile at 30 frames a second, only while the tile is on
// the screen; with the phone's animations off (or `still`) one telling moment stands. Android-obdoba: a soft blur is the
// scene drawn a few times around itself, so it looks the same from Android 10 on.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.Canvas
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameMillis
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.graphics.drawscope.withTransform
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalContext
import cz.krechler.bombocut.model.FXKind
import kotlin.math.PI
import kotlin.math.atan2
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

/** Two tiny landscapes drawn from shapes, plus their color at any point (iOS MiniScene). */
object MiniScene {
    class Look(val top: DoubleArray, val bottom: DoubleArray, val sun: DoubleArray, val hill: DoubleArray) {
        /** The same place in its negative. */
        val negative: Look
            get() {
                fun n(c: DoubleArray) = DoubleArray(3) { 1 - c[it] }
                return Look(n(top), n(bottom), n(sun), n(hill))
            }
    }
    val a = Look(doubleArrayOf(0.13, 0.36, 0.82), doubleArrayOf(0.55, 0.8, 0.98), doubleArrayOf(1.0, 0.84, 0.3), doubleArrayOf(0.09, 0.33, 0.24))
    val b = Look(doubleArrayOf(0.5, 0.13, 0.45), doubleArrayOf(1.0, 0.55, 0.36), doubleArrayOf(1.0, 0.95, 0.8), doubleArrayOf(0.2, 0.07, 0.2))
    val aNegative = a.negative

    private const val sunU = 0.68
    private const val sunV = 0.38
    /** The sun's radius, a part of the height. */
    private const val sunR = 0.15

    fun color(c: DoubleArray, o: Double = 1.0) = Color(c[0].toFloat(), c[1].toFloat(), c[2].toFloat(), o.toFloat())
    private fun hillY(u: Double) = 0.7 + 0.08 * sin(u * PI * 2.4 + 0.6)

    /** The hill in a 1 x 1 picture. */
    private val hillPath by lazy {
        Path().apply {
            moveTo(0f, 1f)
            for (k in 0..24) { val u = k / 24.0; lineTo(u.toFloat(), hillY(u).toFloat()) }
            lineTo(1f, 1f); close()
        }
    }

    private fun DrawScope.shapes(r: Rect, l: Look, alpha: Float, mode: BlendMode) {
        drawRect(Brush.verticalGradient(listOf(color(l.top), color(l.bottom)), r.top, r.bottom), r.topLeft, r.size, alpha, blendMode = mode)
        drawCircle(color(l.sun), (r.height * sunR).toFloat(), Offset((r.left + r.width * sunU).toFloat(), (r.top + r.height * sunV).toFloat()), alpha, blendMode = mode)
        withTransform({ translate(r.left, r.top); scale(r.width, r.height, Offset.Zero) }) { drawPath(hillPath, color(l.hill), alpha, blendMode = mode) }
    }

    /** The scene moved (parts of the size), scaled around the middle, turned (radians) and faded. */
    fun DrawScope.scene(r: Rect, l: Look, dx: Double = 0.0, dy: Double = 0.0, scale: Double = 1.0, rotation: Double = 0.0,
                        opacity: Double = 1.0, mode: BlendMode = BlendMode.SrcOver) {
        if (opacity <= 0.001) return
        withTransform({
            translate((dx * r.width).toFloat(), (dy * r.height).toFloat())
            rotate((rotation * 180 / PI).toFloat(), r.center)
            scale(scale.toFloat(), scale.toFloat(), r.center)
        }) { shapes(r, l, opacity.toFloat(), mode) }
    }

    /** The scene's color at u, v (0...1 across and down), the same picture `scene` makes. */
    fun sample(l: Look, u: Double, v: Double, aspect: Double): DoubleArray {
        if (v > hillY(u)) return l.hill
        val du = (u - sunU) * aspect; val dv = v - sunV
        if (du * du + dv * dv < sunR * sunR) return l.sun
        val k = v.coerceIn(0.0, 1.0)
        return DoubleArray(3) { l.top[it] + (l.bottom[it] - l.top[it]) * k }
    }
}

/** A loop position 0...1 that runs only while the view is on the screen (iOS LoopClock), read where it is drawn. */
class LoopClock(private val period: Double) {
    var at by mutableDoubleStateOf(0.0)
    var seen by mutableStateOf(false)
    suspend fun run() {
        var last = 0L
        while (true) withFrameMillis { ms ->
            if (ms - last >= 30) { last = ms; at = ms / 1000.0 % period / period }
        }
    }
}

/** An effect on a little picture, playing on a loop. `still`: a still picture at this moment of the loop (0...1). */
@Composable
fun FXPreview(kind: FXKind, modifier: Modifier = Modifier, still: Double? = null) =
    LoopPicture(kind, if (kind == FXKind.censor || kind == FXKind.censorBar) 2.4 else 1.6, modifier, still) { area, t -> FXPictures.draw(this, kind, area, t) }

/** A little picture on a loop of `period` seconds, drawn in points: `draw` gets its area and the moment 0...1. */
@Composable
internal fun LoopPicture(key: Any, period: Double, modifier: Modifier = Modifier, still: Double? = null, draw: DrawScope.(Rect, Double) -> Unit) {
    val context = LocalContext.current
    val calm = remember { android.provider.Settings.Global.getFloat(context.contentResolver, android.provider.Settings.Global.ANIMATOR_DURATION_SCALE, 1f) == 0f }
    val clock = remember(key) { LoopClock(period) }
    if (still == null && !calm) LaunchedEffect(clock, clock.seen) { if (clock.seen) clock.run() }
    Canvas(modifier.onGloballyPositioned { val b = it.boundsInWindow(); clock.seen = b.width > 0 && b.height > 0 }) {
        val t = still ?: if (calm) 0.5 else clock.at
        // the numbers are iOS points
        val pt = this.density
        val area = Rect(0f, 0f, size.width / pt, size.height / pt)
        withTransform({ scale(pt, pt, Offset.Zero) }) {
            clipRect(0f, 0f, area.width, area.height) { draw(area, t) }
        }
    }
}

private object FXPictures {
    private fun rect(x: Double, y: Double, w: Double, h: Double) = Rect(x.toFloat(), y.toFloat(), (x + w).toFloat(), (y + h).toFloat())
    private fun at(x: Double, y: Double) = Offset(x.toFloat(), y.toFloat())
    private fun DrawScope.fill(r: Rect, c: Color, mode: BlendMode = BlendMode.SrcOver) = drawRect(c, r.topLeft, r.size, blendMode = mode)

    /** Where a blur of radius 1 looks: the middle and two rings around it. */
    private val taps: List<Offset> = listOf(Offset.Zero) + (0 until 6).map { val a = it * PI / 3; at(cos(a) * 0.7, sin(a) * 0.7) } +
        (0 until 8).map { val a = it * PI / 4 + 0.2; at(cos(a) * 1.5, sin(a) * 1.5) }

    /** The scene softened by `radius` points: drawn at every tap, each one counting the same. */
    private fun DrawScope.soft(r: Rect, l: MiniScene.Look, radius: Double) = with(MiniScene) {
        taps.forEachIndexed { k, p -> scene(r, l, p.x * radius / r.width, p.y * radius / r.height, opacity = 1.0 / (k + 1)) }
    }

    /** Something dark softened by `radius` points (`draw` gets where and how much of `opacity`). */
    private fun softly(radius: Double, opacity: Double, draw: (Offset, Float) -> Unit) {
        val each = 1 - Math.pow(1 - opacity, 1.0 / taps.size)
        for (p in taps) draw(Offset((p.x * radius).toFloat(), (p.y * radius).toFloat()), each.toFloat())
    }

    fun draw(d: DrawScope, kind: FXKind, r: Rect, t: Double) = with(MiniScene) { with(d) {
        val w = r.width.toDouble(); val h = r.height.toDouble()
        val turn = t * PI * 2
        when (kind) {
            FXKind.cameraShake -> scene(r, a, 0.035 * (sin(turn * 3) + 0.6 * sin(turn * 7 + 1)), 0.04 * (cos(turn * 4) + 0.5 * sin(turn * 9)),
                                        scale = 1.2, rotation = 0.035 * sin(turn * 5))
            FXKind.censor -> {
                // a patch of squares that follows something across the picture (a face being censored)
                scene(r, a)
                val cx = w * (0.3 + 0.4 * (0.5 - 0.5 * cos(turn))); val cy = h * 0.45
                val rad = min(w, h) * 0.26
                blocks(r, 5.0, { x, y -> hypot(x - cx, (y - cy) / 1.15) < rad }) { u, v -> color(sample(a, u, v, w / max(h, 1.0))) }
            }
            FXKind.censorBar -> {
                // a black bar over the eyes, moving and turning a little with the head
                scene(r, a)
                withTransform({
                    translate((w * (0.5 + 0.12 * sin(turn))).toFloat(), (h * (0.36 + 0.03 * cos(turn))).toFloat())
                    rotate((0.12 * sin(turn) * 180 / PI).toFloat(), Offset.Zero)
                }) { fill(rect(-w * 0.2, -h * 0.06, w * 0.4, h * 0.12), Color.Black) }
            }
            FXKind.dadcam -> dadcam(r, t)
            FXKind.lowQuality -> {
                // the little scene in blocks that grow and shrink, with few, washed out colors
                fun cheap(x: Double) = (Math.round((0.1 + 0.8 * x) * 5) / 5.0).toFloat().coerceIn(0f, 1f)
                blocks(r, 3 + 5 * (0.5 - 0.5 * cos(turn))) { u, v ->
                    val c = sample(a, u, v, w / max(h, 1.0)); val g = (c[0] + c[1] + c[2]) / 3
                    Color(cheap(g + 0.7 * (c[0] - g)), cheap(g + 0.7 * (c[1] - g)), cheap(g + 0.7 * (c[2] - g)))
                }
            }
            FXKind.lensBlur -> lens(r, t)
            FXKind.helios -> helios(r, t)
            // the little scene going soft and sharp again
            FXKind.gaussianBlur -> soft(r, a, 0.5 + 3.5 * (0.5 - 0.5 * cos(turn)))
            FXKind.wiggle -> {
                // the little scene drawn in thin slices, each pushed sideways by its own wave, a new drawing ten times a
                // second (stop motion, as a new Wiggle starts)
                val n = 14
                val drawing = floor(t * 16)
                for (k in 0 until n) {
                    val y0 = r.top + h * k / n
                    val wave = sin(k * 0.9 + drawing * 2.4) * 0.6 + sin(k * 2.3 - drawing * 4.1) * 0.4
                    clipRect(r.left, y0.toFloat(), r.right, (y0 + h / n + 0.5).toFloat()) { scene(r, a, dx = 0.022 * wave, scale = 1.05) }
                }
            }
            // the little scene flipping to its negative and back
            FXKind.invertColor -> scene(r, if (sin(turn) > 0) aNegative else a)
            FXKind.vhs -> vhs(r, t)
            FXKind.dropShadow -> {
                // a smaller picture floating over a plain background, its shadow falling down right
                fill(r, Color(0.82f, 0.82f, 0.82f))
                val inner = rect(r.left + w * 0.2, r.top + h * 0.2, w * 0.6, h * 0.6)
                val lift = 0.5 + 0.5 * sin(turn)
                val off = (3 + 3 * lift).toFloat()
                softly(2 + 2 * lift, 0.55) { p, o -> fill(inner.translate(p + Offset(off, off)), Color.Black.copy(alpha = o)) }
                clipRect(inner.left, inner.top, inner.right, inner.bottom) { scene(inner, a) }
            }
            FXKind.contactShadow -> {
                // a picture standing on a pale floor, its shadow lying in front of it and swinging left and right
                fill(r, Color(0.86f, 0.86f, 0.86f))
                val pic = rect(r.left + w * 0.3, r.top + h * 0.14, w * 0.4, h * 0.5)
                val len = (h * 0.26).toFloat(); val lean = (0.6 * sin(turn)).toFloat() * len
                val floor = Path().apply {
                    moveTo(pic.left, pic.bottom); lineTo(pic.right, pic.bottom); lineTo(pic.right + lean, pic.bottom + len); lineTo(pic.left + lean, pic.bottom + len); close()
                }
                val shade = Brush.verticalGradient(listOf(Color.Black, Color.Black.copy(alpha = 0.17f)), pic.bottom, pic.bottom + len)
                softly(2.5, 0.6) { p, o -> withTransform({ translate(p.x, p.y) }) { drawPath(floor, shade, o) } }
                clipRect(pic.left, pic.top, pic.right, pic.bottom) { scene(pic, a) }
            }
            FXKind.stopMotion, FXKind.slowShutter -> {
                // the scene moving in steps (8 a second); Slow Shutter smears each step
                val held = floor(t * 1.6 * 8) / (1.6 * 8)
                fun x(u: Double) = -0.2 + 0.4 * (0.5 - 0.5 * cos(u * PI * 2))
                if (kind == FXKind.slowShutter) for (k in 0 until 6) scene(r, a, dx = x(held + k * 0.012), scale = 1.4, opacity = if (k == 0) 1.0 else 0.3)
                else scene(r, a, dx = x(held), scale = 1.4)
            }
        }
    } }

    /** The picture in squares of `block` points, each in the color `color` says at its middle (parts of the size). */
    private inline fun DrawScope.blocks(r: Rect, block: Double, where: (Double, Double) -> Boolean = { _, _ -> true }, color: (Double, Double) -> Color) {
        val cols = ceil(r.width / block).toInt(); val rows = ceil(r.height / block).toInt()
        val side = Size((block + 0.5).toFloat(), (block + 0.5).toFloat())
        for (j in 0 until rows) for (i in 0 until cols) {
            val x = (i + 0.5) * block; val y = (j + 0.5) * block
            if (where(x, y)) drawRect(color(x / r.width, y / r.height), at(r.left + i * block, r.top + j * block), side)
        }
    }

    /** The little scene chunky and warm, the sun blown out with a glow and a star, the dirty lens lighting up around it
     *  while the hand held camera drifts. */
    private fun DrawScope.dadcam(r: Rect, t: Double) {
        val k = t * PI * 2
        val w = r.width.toDouble(); val h = r.height.toDouble()
        val dx = 0.04 * sin(k) + 0.012 * sin(k * 3.1); val dy = 0.03 * cos(k * 0.9)
        // clipped histogram and a warm cast
        fun cut(x: Double) = ((x - 0.08) / 0.76).coerceIn(0.0, 1.0).toFloat()
        blocks(r, 3.5) { u, v -> val c = MiniScene.sample(MiniScene.a, u - dx, v - dy, w / max(h, 1.0)); Color(cut(c[0] * 1.06), cut(c[1] * 1.01), cut(c[2] * 0.85)) }
        val sun = at(r.left + w * (0.68 + dx), r.top + h * (0.38 + dy))
        val s = h.toFloat()
        drawCircle(Brush.radialGradient(listOf(Color(1f, 0.95f, 0.75f, 0.9f), Color(1f, 0.95f, 0.75f, 0f)), sun, s * 0.4f), s * 0.4f, sun, blendMode = BlendMode.Screen)
        fill(Rect(sun.x - s * 0.7f, sun.y - 0.6f, sun.x + s * 0.7f, sun.y + 0.6f), Color.White.copy(alpha = 0.6f), BlendMode.Screen)
        fill(Rect(sun.x - 0.6f, sun.y - s * 0.6f, sun.x + 0.6f, sun.y + s * 0.6f), Color.White.copy(alpha = 0.7f), BlendMode.Screen)
        // dirt on the glass: fixed squares that glow brighter the nearer the sun passes
        for (p in dirt) {
            val c = at(r.left + w * p[0], r.top + h * p[1])
            val near = max(0f, 1 - (c - sun).getDistance() / (s * 0.8f))
            val side = p[2].toFloat()
            drawRoundRect(Color(1f, 0.85f, 0.6f, 0.65f * near), Offset(c.x - side / 2, c.y - side / 2), Size(side, side),
                          androidx.compose.ui.geometry.CornerRadius(1.5f), blendMode = BlendMode.Screen)
        }
    }
    private val dirt = listOf(doubleArrayOf(0.55, 0.25, 7.0), doubleArrayOf(0.8, 0.55, 9.0), doubleArrayOf(0.62, 0.62, 5.0), doubleArrayOf(0.9, 0.2, 6.0), doubleArrayOf(0.3, 0.3, 8.0))

    /** A soft tape picture: colors running right, a jittery line now and then, white dropouts, ragged dark edges and the
     *  VCR's screen text. */
    private fun DrawScope.vhs(r: Rect, t: Double) = with(MiniScene) {
        val w = r.width.toDouble(); val h = r.height.toDouble()
        val jitter = if (sin(t * 97) > 0.85) 0.015 else 0.0
        clipRect(r.left, r.top, r.right, r.bottom) {
            soft(r, a, 0.7)
            scene(r, a, dx = 0.03 + jitter, opacity = 0.3, mode = BlendMode.Screen)
        }
        fill(r, Color(0.12f, 0.05f, 0f, 0.12f))
        for (i in 0 until 5) {
            val f = i * 0.37 + floor(t * 12) * 0.13
            fill(rect(r.left + w * (f * 7.1 % 1), r.top + h * (f * 3.3 % 1), w * 0.12, 1.0), Color.White.copy(alpha = 0.8f))
        }
        fill(rect(r.left.toDouble(), r.top.toDouble(), 2 + jitter * 60, h), Color.Black.copy(alpha = 0.85f))
        fill(rect(r.right - 1.5, r.top.toDouble(), 1.5, h), Color.Black.copy(alpha = 0.85f))
        drawContext.canvas.nativeCanvas.drawText("SP ▶︎", r.right - 4, r.top + 10, vhsInk)
    }
    private val vhsInk by lazy {
        android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG).apply {
            color = 0xE6FFFFFF.toInt(); textSize = 7f; textAlign = android.graphics.Paint.Align.RIGHT
            typeface = android.graphics.Typeface.create(android.graphics.Typeface.MONOSPACE, android.graphics.Typeface.BOLD)
        }
    }

    private val lights = listOf(
        doubleArrayOf(0.12, 0.2, 0.9), doubleArrayOf(0.3, 0.12, 0.7), doubleArrayOf(0.52, 0.22, 1.0), doubleArrayOf(0.78, 0.15, 0.8),
        doubleArrayOf(0.9, 0.35, 0.9), doubleArrayOf(0.2, 0.45, 0.6), doubleArrayOf(0.85, 0.62, 0.7), doubleArrayOf(0.1, 0.75, 0.8),
        doubleArrayOf(0.35, 0.85, 0.6), doubleArrayOf(0.65, 0.88, 0.9), doubleArrayOf(0.92, 0.88, 0.6), doubleArrayOf(0.6, 0.5, 0.5))

    /** The little scene thrown out of focus, its lights opened up into bokeh hexagons. */
    private fun DrawScope.lens(r: Rect, t: Double) {
        soft(r, MiniScene.b, 3 + 1.5 * sin(t * PI * 2))
        val size = r.height * (0.15 + 0.03 * sin(t * PI * 2))
        for (l in lights) {
            val c = at(r.left + r.width * l[0], r.top + r.height * l[1])
            val p = Path()
            for (k in 0 until 6) {
                val a = 0.3 + k / 6.0 * PI * 2; val rad = size * (0.7 + 0.3 * l[2])
                val x = (c.x + cos(a) * rad).toFloat(); val y = (c.y + sin(a) * rad).toFloat()
                if (k == 0) p.moveTo(x, y) else p.lineTo(x, y)
            }
            p.close()
            drawPath(p, Color(1f, 0.92f, 0.75f, (0.45 * l[2]).toFloat()), blendMode = BlendMode.Screen)
            drawPath(p, Color(1f, 0.95f, 0.85f, (0.5 * l[2]).toFloat()), style = Stroke(0.8f), blendMode = BlendMode.Screen)
        }
    }

    /** For Helios ovals running around a sharp middle, turning slowly. */
    private fun DrawScope.helios(r: Rect, t: Double) = with(MiniScene) {
        val w = r.width.toDouble(); val h = r.height.toDouble()
        soft(r, a, 3.0)
        // the sharp middle
        clipPath(Path().apply { addOval(rect(r.left + w * 0.3, r.top + h * 0.28, w * 0.4, h * 0.44)) }) { scene(r, a) }
        val spin = t * PI * 2 * 0.08
        lights.forEachIndexed { i, l ->
            val dx = (l[0] - 0.5) * w; val dy = (l[1] - 0.5) * h
            val angle = atan2(dy, dx) + spin * (if (i % 2 == 0) 1.0 else 0.8)
            val d = hypot(dx, dy)
            if (d <= h * 0.22) return@forEachIndexed
            val long = h * 0.11; val thin = long * (0.85 - 0.5 * min(1.0, d / (w * 0.5)))
            withTransform({
                translate((r.center.x + cos(angle) * d).toFloat(), (r.center.y + sin(angle) * d).toFloat())
                rotate((angle * 180 / PI).toFloat(), Offset.Zero)
            }) {
                val o = rect(-thin, -long, thin * 2, long * 2)
                drawOval(Color(1f, 0.95f, 0.8f, (0.25 * l[2]).toFloat()), o.topLeft, o.size, blendMode = BlendMode.Screen)
                drawOval(Color.White.copy(alpha = (0.6 * l[2]).toFloat()), o.topLeft, o.size, style = Stroke(1f), blendMode = BlendMode.Screen)
            }
        }
    }
}
