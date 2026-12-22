// Ported from Bombocut/Engine/BasicGifs.swift (iOS 1.5.2 34, 38): the basic GIFs, hand-drawn looking circles, arrows,
// rays, underlines and marks drawn in code. Each draws itself on in under a second, then the line "boils" (a light
// wiggle, 8 times a second). One color (the layer's, lime at first) with a soft dark edge. The numbers are iOS's one
// by one (BasicGifsTest checks them against the Swift code), so the same moment gives the same wiggle on both phones.
package cz.krechler.bombocut.engine

import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Path
import kotlin.math.PI
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin

/** A point in the drawing's 1 x 1 square (y down). */
data class GifPoint(val x: Double, val y: Double)

/** The order here is the order in the panel: what you use most first (iOS allCases). The names are saved in projects
 *  (`basic.<name>`), so they stay. */
enum class BasicGif(
    /** English name (translated with `loc`). */
    val title: String,
    /** How long drawing it on takes (seconds). */
    val drawOn: Double,
    /** Line width, a share of the side. */
    val width: Double,
    /** How far the line wiggles, a share of the side. */
    val wiggle: Double = 0.007,
) {
    // around something
    circle("Circle", 0.45, 0.045), oval("Oval", 0.45, 0.045), scribble("Scribble circle", 0.6, 0.032, 0.011),
    thinCircle("Thin circle", 0.45, 0.022), box("Frame", 0.45, 0.04), rays("Sun rays", 0.55, 0.04), squareRays("Square rays", 0.55, 0.04),
    // pointing at it
    arrow("Arrow", 0.45, 0.06), thinArrow("Thin arrow", 0.45, 0.022), curvedArrow("Curved arrow", 0.45, 0.045),
    handArrow("Hand-drawn arrow", 0.45, 0.04, 0.011), blockArrow("Block arrow", 0.3, 0.03, 0.005),
    // under or through words
    underline("Underline", 0.35, 0.045), doubleUnderline("Double underline", 0.45, 0.036), wavyUnderline("Wavy line", 0.45, 0.04),
    strike("Strike", 0.35, 0.045), highlighter("Highlighter", 0.35, 0.17, 0.005),
    // marks
    check("Check mark", 0.35, 0.055), cross("Cross", 0.45, 0.05), exclamation("Exclamation mark", 0.45, 0.055),
    question("Question mark", 0.45, 0.05), sparkle("Sparkle", 0.6, 0.035), heart("Heart", 0.45, 0.042),
    // the rest
    bubble("Speech bubble", 0.6, 0.035), speedLines("Speed lines", 0.35, 0.036);

    /** Saved in the project. */
    val id: String get() = "basic.$name"

    /** Its wiggle number (see seedOrder). */
    val seed: Int get() = seedOrder.indexOf(this)

    /** The lines in the order they are drawn, before the wiggle. */
    private val strokes: List<List<GifPoint>> by lazy { BasicShapes.strokes(this) }

    /** Its lines at moment `t`, wiggled and drawn on as far as they are by then (the block arrow: its outline). */
    fun lines(t: Double): List<List<GifPoint>> {
        val warp = GifWarp((floor(max(0.0, t) * 8).toInt() * 31 + seed).toLong(), wiggle)
        if (this == blockArrow) return if (progress(t) > 0) listOf(BasicShapes.blockArrowOutline.map(warp::apply)) else emptyList()
        return cut(strokes.map { l -> l.map(warp::apply) }, progress(t))
    }

    /** 0 nothing ... 1 whole: fast start, soft landing, like a hand. */
    fun progress(t: Double): Double = 1 - (1 - min(1.0, max(0.0, t / drawOn))).pow(2.2)

    /** Draws it in a `side` square at moment `t` (seconds since the layer starts). `ink`: the layer's color, opaque. */
    fun draw(c: Canvas, side: Float, t: Double, ink: Int) {
        val lines = lines(t)
        if (lines.isEmpty()) return
        val path = Path()
        for (l in lines) if (l.size > 1) l.forEachIndexed { i, p ->
            val x = (p.x * side).toFloat(); val y = (p.y * side).toFloat()
            if (i == 0) path.moveTo(x, y) else path.lineTo(x, y)
        }
        fun pen(color: Int, w: Double) = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE; strokeCap = Paint.Cap.ROUND; strokeJoin = Paint.Join.ROUND
            strokeWidth = (w * side).toFloat(); this.color = color
        }
        when (this) {
            blockArrow -> {
                path.close()
                c.save()
                // grows out from its tail
                c.clipRect(0f, 0f, ((0.08 + 0.9 * progress(t)) * side).toFloat(), side)
                c.drawPath(path, pen(EDGE, width))
                c.drawPath(path, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = ink })
                c.restore()
            }
            // a see-through marker swipe: no dark edge (it would darken the picture), the words show through
            highlighter -> c.drawPath(path, pen((ink and 0xFFFFFF) or (128 shl 24), width))
            else -> {
                // the dark edge under the line, then the line
                c.drawPath(path, pen(EDGE, width + 0.018))
                c.drawPath(path, pen(ink, width))
            }
        }
    }

    companion object {
        /** A moment where every one is fully drawn (thumbnails, animations turned off on the phone). */
        const val STILL = 1.0
        /** Black at 42 %. */
        private const val EDGE = 107 shl 24

        /** The basic GIF a saved id (`basic.circle`) means, null for one this app doesn't know. */
        fun of(id: String): BasicGif? = if (!id.startsWith("basic.")) null else entries.firstOrNull { it.id == id }

        /** Each one wiggles its own way. The first nine kept the numbers they had in iOS 1.5.2 34, so a project made
         *  then looks the same; new ones go on the end. */
        private val seedOrder: List<BasicGif> by lazy {
            listOf(circle, oval, scribble, thinCircle, arrow, thinArrow, curvedArrow, handArrow, blockArrow,
                   box, rays, squareRays, underline, doubleUnderline, wavyUnderline, strike, highlighter,
                   check, cross, exclamation, question, sparkle, heart, bubble, speedLines)
        }

        /** The lines drawn up to `p` (0 ... 1) of their whole length, in order. */
        fun cut(lines: List<List<GifPoint>>, p: Double): List<List<GifPoint>> {
            val total = lines.sumOf { l -> l.zipWithNext { a, b -> hypot(b.x - a.x, b.y - a.y) }.sum() }
            if (p <= 0 || total <= 0) return emptyList()
            if (p >= 1) return lines
            var left = total * p
            val out = ArrayList<List<GifPoint>>()
            for (l in lines) {
                if (left <= 0 || l.isEmpty()) break
                val part = arrayListOf(l[0])
                for (i in 1 until l.size) {
                    val a = l[i - 1]; val b = l[i]
                    val d = hypot(b.x - a.x, b.y - a.y)
                    if (d <= left) { part.add(b); left -= d; continue }
                    val k = if (d > 0) left / d else 0.0
                    part.add(GifPoint(a.x + (b.x - a.x) * k, a.y + (b.y - a.y) * k))
                    left = 0.0
                    break
                }
                out.add(part)
            }
            return out
        }
    }
}

/** The shapes in a 1 x 1 square. */
private object BasicShapes {
    private fun pt(x: Double, y: Double) = GifPoint(x, y)

    fun strokes(g: BasicGif): List<List<GifPoint>> = when (g) {
        BasicGif.circle -> listOf(loop(0.36, 0.36, 1.08, -1.9, 0.025, 0.035, 1))
        BasicGif.oval -> listOf(loop(0.39, 0.24, 1.08, -2.2, 0.02, 0.03, 2))
        BasicGif.thinCircle -> listOf(loop(0.38, 0.37, 1.05, -1.7, 0.012, 0.02, 3))
        BasicGif.scribble -> listOf(loop(0.37, 0.33, 2.25, -2.0, 0.05, 0.07, 4))
        BasicGif.arrow -> straightArrow(pt(0.14, 0.5), pt(0.82, 0.5), 0.2, 0.62, 0.01)
        BasicGif.thinArrow -> straightArrow(pt(0.12, 0.5), pt(0.86, 0.5), 0.13, 0.5, 0.0)
        BasicGif.curvedArrow -> {
            val shaft = curve(pt(0.14, 0.74), pt(0.3, 0.2), pt(0.8, 0.46))
            listOf(shaft) + head(shaft, 0.17, 0.6, open = false)
        }
        // a wavy shaft, then the head in one go (left barb, tip, right barb), a bit lopsided
        BasicGif.handArrow -> {
            val shaft = (0..40).map { i -> val s = i / 40.0; pt(0.12 + 0.72 * s, 0.6 - 0.16 * s + 0.035 * sin(s * PI * 2.2)) }
            listOf(shaft) + head(shaft, 0.19, 0.7, open = true)
        }
        BasicGif.blockArrow -> emptyList()
        BasicGif.box -> listOf(frame())
        BasicGif.rays -> sunRays(12, 21)
        BasicGif.squareRays -> squareRays(22)
        BasicGif.underline -> listOf(wave(pt(0.08, 0.54), pt(0.92, 0.49), 0.012, 1.6, 0.4))
        // like the sketch: the upper one shorter and starting later, both a bit uneven
        BasicGif.doubleUnderline -> listOf(wave(pt(0.2, 0.45), pt(0.86, 0.41), 0.008, 1.2, 1.0),
                                           wave(pt(0.1, 0.57), pt(0.91, 0.52), 0.01, 1.4, 2.5))
        BasicGif.wavyUnderline -> listOf(wave(pt(0.07, 0.51), pt(0.93, 0.48), 0.05, 4.0, 0.0, 96))
        BasicGif.strike -> listOf(wave(pt(0.08, 0.6), pt(0.92, 0.4), 0.01, 1.0, 0.3))
        BasicGif.highlighter -> listOf(wave(pt(0.14, 0.54), pt(0.86, 0.47), 0.014, 0.8, 0.6))
        BasicGif.check -> listOf(join(through(listOf(pt(0.17, 0.5), pt(0.4, 0.75)), 16),
                                      curve(pt(0.4, 0.75), pt(0.54, 0.44), pt(0.86, 0.2))))
        BasicGif.cross -> listOf(curve(pt(0.22, 0.2), pt(0.53, 0.47), pt(0.8, 0.8)),
                                 curve(pt(0.8, 0.22), pt(0.5, 0.53), pt(0.2, 0.78)))
        BasicGif.exclamation -> listOf(curve(pt(0.52, 0.12), pt(0.49, 0.4), pt(0.48, 0.64)), dot(pt(0.475, 0.83)))
        BasicGif.question -> {
            val hook = arc(pt(0.5, 0.33), 0.17, 0.92 * PI, 2.45 * PI)
            listOf(join(hook, curve(hook.last(), pt(0.49, 0.56), pt(0.49, 0.66))), dot(pt(0.49, 0.83)))
        }
        BasicGif.sparkle -> listOf(star(pt(0.44, 0.56), 0.34), star(pt(0.81, 0.19), 0.12))
        BasicGif.heart -> listOf(heart())
        BasicGif.bubble -> listOf(bubble())
        // drawn from the right, like they trail behind something going right
        BasicGif.speedLines -> listOf(wave(pt(0.82, 0.35), pt(0.38, 0.36), 0.004, 1.0, 0.0),
                                      wave(pt(0.9, 0.5), pt(0.16, 0.5), 0.005, 1.0, 1.0),
                                      wave(pt(0.8, 0.65), pt(0.45, 0.64), 0.004, 1.0, 2.0))
    }

    /** The block arrow's outline (filled). */
    val blockArrowOutline = listOf(pt(0.12, 0.42), pt(0.55, 0.41), pt(0.54, 0.28), pt(0.87, 0.5),
                                   pt(0.54, 0.72), pt(0.55, 0.59), pt(0.12, 0.58))

    /** Lines one after another as one line (each next one starts where the last ended). */
    private fun join(vararg parts: List<GifPoint>): List<GifPoint> =
        parts.first() + parts.drop(1).flatMap { it.drop(1) }

    /** Straight stretches through the points, each in `steps` steps, so the boil bends them smoothly. */
    private fun through(pts: List<GifPoint>, steps: Int): List<GifPoint> = listOf(pts.first()) + pts.zipWithNext().flatMap { (a, b) ->
        (1..steps).map { i -> val s = i.toDouble() / steps; pt(a.x + (b.x - a.x) * s, a.y + (b.y - a.y) * s) }
    }

    /** A line from `a` to `b` that waves across itself (`amp` high, `waves` times). */
    private fun wave(a: GifPoint, b: GifPoint, amp: Double, waves: Double, phase: Double, n: Int = 48): List<GifPoint> {
        val dx = b.x - a.x; val dy = b.y - a.y
        val len = max(0.0001, hypot(dx, dy))
        val nx = -dy / len; val ny = dx / len
        return (0..n).map { i ->
            val s = i.toDouble() / n
            val w = amp * sin(s * waves * 2 * PI + phase)
            pt(a.x + dx * s + nx * w, a.y + dy * s + ny * w)
        }
    }

    /** Part of a circle, from angle `a0` to `a1` (y down: growing angles go clockwise). */
    private fun arc(c: GifPoint, r: Double, a0: Double, a1: Double, n: Int = 40): List<GifPoint> = (0..n).map { i ->
        val a = a0 + (a1 - a0) * i / n
        pt(c.x + r * cos(a), c.y + r * sin(a))
    }

    /** The dot of ! and ?: a tiny loop, the thick line fills it. */
    private fun dot(c: GifPoint): List<GifPoint> = arc(c, 0.02, 0.0, 2.3 * PI, 20)

    /** A loose hand-drawn rectangle: slightly bowed sides, going a bit past where it started. */
    private fun frame(): List<GifPoint> = join(
        curve(pt(0.17, 0.27), pt(0.5, 0.235), pt(0.86, 0.25)),
        curve(pt(0.86, 0.25), pt(0.89, 0.5), pt(0.875, 0.745)),
        curve(pt(0.875, 0.745), pt(0.5, 0.77), pt(0.13, 0.755)),
        curve(pt(0.13, 0.755), pt(0.12, 0.5), pt(0.145, 0.23)),
        curve(pt(0.145, 0.23), pt(0.22, 0.215), pt(0.34, 0.21)))

    /** Short strokes on a ring around an empty middle (like a sun), each a bit off in length and angle. */
    private fun sunRays(count: Int, seed: Long): List<List<GifPoint>> = (0 until count).map { i ->
        val a = -PI / 2 + i * (2 * PI / count) + (noise(seed, i) - 0.5) * 0.22
        val tilt = (noise(seed, i + 40) - 0.5) * 0.4
        val r0 = 0.25 + 0.04 * noise(seed, i + 80)
        val len = 0.09 + 0.07 * noise(seed, i + 120)
        val from = pt(0.5 + r0 * cos(a), 0.5 + r0 * sin(a))
        through(listOf(from, pt(from.x + len * cos(a + tilt), from.y + len * sin(a + tilt))), 6)
    }

    /** Short strokes around an empty square: three on each side, one out of each corner. */
    private fun squareRays(seed: Long): List<List<GifPoint>> {
        val d = 0.25; val k = 0.14; val c = 0.25
        // where (from the middle), which way, a corner?
        val spots = ArrayList<Triple<GifPoint, Double, Boolean>>()
        spots.add(Triple(pt(-c, -c), -0.75 * PI, true))
        for (x in listOf(-k, 0.0, k)) spots.add(Triple(pt(x, -d), -0.5 * PI, false))
        spots.add(Triple(pt(c, -c), -0.25 * PI, true))
        for (y in listOf(-k, 0.0, k)) spots.add(Triple(pt(d, y), 0.0, false))
        spots.add(Triple(pt(c, c), 0.25 * PI, true))
        for (x in listOf(k, 0.0, -k)) spots.add(Triple(pt(x, d), 0.5 * PI, false))
        spots.add(Triple(pt(-c, c), 0.75 * PI, true))
        for (y in listOf(k, 0.0, -k)) spots.add(Triple(pt(-d, y), PI, false))
        return spots.mapIndexed { i, (at, way, corner) ->
            val along = (noise(seed, i) - 0.5) * 0.03
            val a = way + (noise(seed, i + 40) - 0.5) * 0.16
            val len = 0.08 + (if (corner) 0.01 else 0.0) + 0.05 * noise(seed, i + 80)
            val from = pt(0.5 + at.x - sin(way) * along, 0.5 + at.y + cos(way) * along)
            through(listOf(from, pt(from.x + len * cos(a), from.y + len * sin(a))), 6)
        }
    }

    /** A four point sparkle: tips up, right, down, left, curved in between. */
    private fun star(c: GifPoint, r: Double): List<GifPoint> {
        val side = r * 0.82
        val tips = listOf(pt(c.x, c.y - r), pt(c.x + side, c.y), pt(c.x, c.y + r), pt(c.x - side, c.y), pt(c.x + 0.01, c.y - r + 0.01))
        return join(*tips.zipWithNext { a, b ->
            curve(a, pt(c.x + ((a.x + b.x) / 2 - c.x) * 0.15, c.y + ((a.y + b.y) / 2 - c.y) * 0.15), b)
        }.toTypedArray())
    }

    /** A heart outline, started in the dip on top, going a little past it. */
    private fun heart(): List<GifPoint> = (0..96).map { i ->
        val s = i / 96.0
        val t = s * 2.07 * PI
        val x = 16 * sin(t).let { it * it * it }
        val y = 13 * cos(t) - 5 * cos(2 * t) - (2 * cos(3 * t) + cos(4 * t))
        val k = 0.024 * (1 + 0.025 * sin(3 * t + 1) - 0.04 * s)
        pt(0.5 + k * x, 0.47 - k * y)
    }

    /** A loose speech bubble in one line: the oval, then the tail down to the left and back. */
    private fun bubble(): List<GifPoint> {
        val a0 = 0.62 * PI; val a1 = 2.42 * PI
        val oval = (0..84).map { i ->
            val a = a0 + (a1 - a0) * i / 84
            val k = 1 + 0.025 * sin(3 * a + 0.7)
            pt(0.5 + 0.39 * k * cos(a), 0.42 + 0.28 * k * sin(a))
        }
        val first = oval.first(); val tip = pt(0.25, 0.9)
        return join(oval, curve(oval.last(), pt(0.45, 0.8), tip), curve(tip, pt(0.34, 0.76), pt(first.x - 0.01, first.y + 0.012)))
    }

    /** A hand-drawn loop around the middle: a bit lumpy, going past where it started and ending a little inside. */
    private fun loop(rx: Double, ry: Double, turns: Double, start: Double, lumpy: Double, inward: Double, seed: Long): List<GifPoint> {
        val n = (72 * turns).toInt()
        val a1 = noise(seed, 1) * 6.28; val a2 = noise(seed, 2) * 6.28; val a3 = noise(seed, 3) * 6.28
        return (0..n).map { i ->
            val s = i.toDouble() / n
            val a = start + s * turns * 2 * PI
            val k = 1 + lumpy * (sin(2 * a + a1) + 0.6 * sin(3 * a + a2) + 0.4 * sin(5 * a + a3)) - inward * s
            // the loops of a scribble drift a little, so they don't sit on each other
            pt(0.5 + 0.02 * sin(s * PI * turns) + rx * k * cos(a), 0.5 + 0.015 * s + ry * k * sin(a))
        }
    }

    private fun straightArrow(a: GifPoint, b: GifPoint, head: Double, spread: Double, bend: Double): List<List<GifPoint>> {
        val shaft = curve(a, pt((a.x + b.x) / 2, (a.y + b.y) / 2 - bend), b)
        return listOf(shaft) + head(shaft, head, spread, open = false)
    }

    /** A quadratic curve as 41 points. */
    private fun curve(a: GifPoint, c: GifPoint, b: GifPoint): List<GifPoint> = (0..40).map { i ->
        val s = i / 40.0; val u = 1 - s
        val wa = u * u; val wc = 2 * u * s; val wb = s * s
        pt(wa * a.x + wc * c.x + wb * b.x, wa * a.y + wc * c.y + wb * b.y)
    }

    /** The arrow's head at the shaft's end, along its last stretch. Two barbs from the tip, or (`open`) one line over
     *  the tip. */
    private fun head(shaft: List<GifPoint>, length: Double, spread: Double, open: Boolean): List<List<GifPoint>> {
        val tip = shaft.last(); val back = shaft[shaft.size - 5]
        val dir = atan2(tip.y - back.y, tip.x - back.x)
        fun barb(side: Double, k: Double): GifPoint {
            val a = dir + PI + side * spread
            return pt(tip.x + length * k * cos(a), tip.y + length * k * sin(a))
        }
        return if (open) listOf(listOf(barb(-1.0, 1.08), tip, barb(1.0, 0.9)))
               else listOf(listOf(tip, barb(-1.0, 1.0)), listOf(tip, barb(1.0, 1.0)))
    }
}

/** The boil: a smooth, gentle bend of the whole drawing, new 8 times a second (so the line looks redrawn by hand,
 *  without getting jagged). */
private class GifWarp(seed: Long, private val amount: Double) {
    private val p0 = noise(seed, 11) * 6.28
    private val p1 = noise(seed, 12) * 6.28
    private val p2 = noise(seed, 13) * 6.28
    private val p3 = noise(seed, 14) * 6.28
    private val turn = (noise(seed, 15) - 0.5) * 0.02   // about half a degree either way

    fun apply(q: GifPoint): GifPoint {
        val x = q.x - 0.5; val y = q.y - 0.5
        val c = cos(turn); val s = sin(turn)
        val wx = sin(q.y * 8.2 + p0) + 0.5 * sin(q.x * 5.1 + p1)
        val wy = sin(q.x * 7.7 + p2) + 0.5 * sin(q.y * 4.3 + p3)
        return GifPoint(0.5 + (x * c - y * s) + amount * wx, 0.5 + (x * s + y * c) + amount * wy)
    }
}

/** The same "random" number for the same inputs, 0 ..< 1 (iOS BasicNoise, 64-bit whole numbers running over). */
private fun noise(a: Long, b: Int): Double {
    var z = ((a * 73_856_093L) xor (b * 19_349_663L)) + -0x61c8864680b583ebL   // 0x9E3779B97F4A7C15
    z = (z xor (z ushr 30)) * -0x40a7b892e31b1a47L                             // 0xBF58476D1CE4E5B9
    z = (z xor (z ushr 27)) * -0x6b2fb644ecceee15L                             // 0x94D049BB133111EB
    z = z xor (z ushr 31)
    return (z ushr 11).toDouble() / (1L shl 53).toDouble()
}
