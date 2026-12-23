// Finds faces and eyes in a frame, for Censor Blur and Censor Bar (the iPhone asks Apple's Vision). The model is BlazeFace
// (short range) by Google, Apache 2.0, a 213 KB file in the app run by ONNX Runtime like the mask models: nothing is
// downloaded or sent. android/tools/blazeface.py made the file, credits in android/model-credits.md.
//
// The model sees 128 x 128 pixels and knows faces that take a good part of them. So it looks at the whole frame, then at
// squares of it, all with a mirrored border (a face cut by the edge of the picture looks whole again), and once more up
// close at everything it may have found, turned so that the eyes are level. That look decides, and tells where the eyes are.
package cz.krechler.bombocut.engine

import ai.onnxruntime.OnnxTensor
import android.content.Context
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer
import kotlin.math.atan2
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

/** A face in pixels of the picture it was looked for in: how sure, its middle, its size, the eye on the picture's left (of
 *  an upright head) and the other one. */
data class FoundFace(val sure: Double, val x: Double, val y: Double, val w: Double, val h: Double,
                     val lx: Double, val ly: Double, val rx: Double, val ry: Double) {
    val size: Double get() = max(w, h)

    /** Shared part over the whole of both, and over the smaller one. */
    internal fun overlap(o: FoundFace): Pair<Double, Double> {
        val a = min(x + w / 2, o.x + o.w / 2) - max(x - w / 2, o.x - o.w / 2)
        val b = min(y + h / 2, o.y + o.h / 2) - max(y - h / 2, o.y - o.h / 2)
        if (a <= 0 || b <= 0) return 0.0 to 0.0
        val i = a * b
        return i / (w * h + o.w * o.h - i) to i / min(w * h, o.w * o.h)
    }
}

/** `run`: the model on one 128 x 128 picture (red, green, blue, each -1 to 1). Gives 896 x 16 numbers for the boxes and
 *  points and 896 for how sure it is (before the sigmoid). */
class FaceFinder(private val run: (FloatBuffer) -> Pair<FloatArray, FloatArray>) {
    /** The faces in a picture, the surest first. */
    fun find(img: RgbImage): List<FoundFace> {
        if (img.w < 8 || img.h < 8) return emptyList()
        val p = Pyramid(img)
        val long = max(img.w, img.h); val border = BORDER * long
        val side = long + 2 * border
        val into = ByteBuffer.allocateDirect(3 * SIDE * SIDE * 4).order(ByteOrder.nativeOrder()).asFloatBuffer()
        val maybe = ArrayList<FoundFace>()
        fun look(cx: Double, cy: Double, size: Double) { maybe += see(p, View(cx, cy, size, 0.0), border, into) }
        look(img.w / 2.0, img.h / 2.0, side)
        val part = side * PART
        for (y in places(img.h + 2 * border, part)) for (x in places(img.w + 2 * border, part))
            look(x - border, y - border, part)
        val sure = ArrayList<FoundFace>()
        for (m in joined(maybe).take(MOST)) {
            val c = closer(p, m, border, into)
            val best = max(c?.sure ?: 0.0, m.sure)
            if ((c?.sure ?: 0.0) > CLOSE || m.sure > FAR) sure += if (c != null && c.sure > 0.4) c.copy(sure = best) else m
        }
        return joined(sure).filter { it.x >= 0 && it.x <= img.w && it.y >= 0 && it.y <= img.h }
    }

    /** One more look at `m` alone, turned so its eyes are level: the face in the middle, or null. */
    private fun closer(p: Pyramid, m: FoundFace, border: Double, into: FloatBuffer): FoundFace? {
        val v = View(m.x, m.y, m.size * CLOSER, atan2(m.ry - m.ly, m.rx - m.lx))
        val seen = seen(p, v, border, into, 0.05).filter { hypot(it.x - 0.5, it.y - 0.5) < 0.25 }
        val best = seen.maxByOrNull { it.sure } ?: return null
        return average(seen.filter { it.sure >= max(0.3, best.sure / 2) && hypot(it.x - best.x, it.y - best.y) < 0.15 }.ifEmpty { listOf(best) })
            .copy(sure = best.sure).let(v::place)
    }

    private fun see(p: Pyramid, v: View, border: Double, into: FloatBuffer) = seen(p, v, border, into, MAYBE).map(v::place)

    /** What the model sees in one square, in parts of the square (0..1). */
    private fun seen(p: Pyramid, v: View, border: Double, into: FloatBuffer, atLeast: Double): List<FoundFace> {
        p.draw(v, border, into)
        val (b, s) = run(into)
        val out = ArrayList<FoundFace>()
        for (k in s.indices) {
            val sure = 1 / (1 + exp(-s[k].toDouble().coerceIn(-80.0, 80.0)))
            if (sure <= atLeast) continue
            fun at(i: Int) = b[k * 16 + i].toDouble() / SIDE
            val ax = ANCHORS[2 * k]; val ay = ANCHORS[2 * k + 1]
            // the points: 0 the eye on the left of the picture, 1 the other one (then the nose, the mouth, the ears)
            out += FoundFace(sure, at(0) + ax, at(1) + ay, at(2), at(3), at(4) + ax, at(5) + ay, at(6) + ax, at(7) + ay)
        }
        return out
    }

    /** A square of the picture: its middle, its side in pixels and how it is turned. */
    internal class View(val cx: Double, val cy: Double, val side: Double, angle: Double) {
        val c = cos(angle); val s = sin(angle)

        fun x(u: Double, v: Double) = cx + ((u - 0.5) * c - (v - 0.5) * s) * side
        fun y(u: Double, v: Double) = cy + ((u - 0.5) * s + (v - 0.5) * c) * side

        fun place(f: FoundFace) = FoundFace(f.sure, x(f.x, f.y), y(f.x, f.y), f.w * side, f.h * side,
                                            x(f.lx, f.ly), y(f.lx, f.ly), x(f.rx, f.ry), y(f.rx, f.ry))
    }

    /** The picture and its halves, so a big square is drawn small without flicker. */
    internal class Pyramid(img: RgbImage) {
        private val levels = arrayListOf(img)

        private fun level(n: Int): RgbImage {
            while (levels.size <= n) {
                val a = levels.last(); val w = (a.w + 1) / 2; val h = (a.h + 1) / 2
                levels += RgbImage(w, h, IntArray(w * h) { i ->
                    val x = 2 * (i % w); val y = 2 * (i / w); val x1 = min(x + 1, a.w - 1); val y1 = min(y + 1, a.h - 1)
                    val p = a.px[y * a.w + x]; val q = a.px[y * a.w + x1]; val r = a.px[y1 * a.w + x]; val s = a.px[y1 * a.w + x1]
                    fun mid(b: Int) = ((p shr b and 255) + (q shr b and 255) + (r shr b and 255) + (s shr b and 255) + 2) / 4
                    (mid(16) shl 16) or (mid(8) shl 8) or mid(0)
                })
            }
            return levels[n]
        }

        /** The square `v` as the model wants it: mirrored for `border` pixels around the picture, black further out. */
        fun draw(v: View, border: Double, into: FloatBuffer) {
            var n = 0; var step = v.side / SIDE
            while (step > 1.5 && n < 6) { n++; step /= 2 }
            val a = level(n); val f = 1.0 / (1 shl n)
            val w0 = levels[0].w; val h0 = levels[0].h
            val plane = SIDE * SIDE
            for (j in 0 until SIDE) for (i in 0 until SIDE) {
                val u = (i + 0.5) / SIDE; val t = (j + 0.5) / SIDE
                val x = v.x(u, t); val y = v.y(u, t)
                val at = j * SIDE + i
                if (x < -border || y < -border || x > w0 + border || y > h0 + border) {
                    into.put(at, -1f); into.put(at + plane, -1f); into.put(at + 2 * plane, -1f)
                    continue
                }
                val px = x * f - 0.5; val py = y * f - 0.5
                val fx = Math.floor(px); val fy = Math.floor(py)
                val gx = (px - fx).toFloat(); val gy = (py - fy).toFloat()
                val x0 = mirror(fx.toInt(), a.w); val x1 = mirror(fx.toInt() + 1, a.w)
                val y0 = mirror(fy.toInt(), a.h) * a.w; val y1 = mirror(fy.toInt() + 1, a.h) * a.w
                val p = a.px[y0 + x0]; val q = a.px[y0 + x1]; val r = a.px[y1 + x0]; val s = a.px[y1 + x1]
                for (c in 0..2) {
                    val b = 16 - 8 * c
                    val top = (p shr b and 255) * (1 - gx) + (q shr b and 255) * gx
                    val low = (r shr b and 255) * (1 - gx) + (s shr b and 255) * gx
                    into.put(at + c * plane, (top * (1 - gy) + low * gy) / 127.5f - 1f)
                }
            }
        }
    }

    companion object {
        const val SIDE = 128
        /** Mirrored around the picture, a part of its longer side. */
        private const val BORDER = 0.1
        /** The smaller squares, a part of the big one, and how far one is from the next. */
        private const val PART = 0.4
        private const val STEP = 0.6
        /** Worth a closer look; sure from far; sure up close. */
        private const val MAYBE = 0.5
        private const val FAR = 0.75
        private const val CLOSE = 0.7
        private const val CLOSER = 2.4
        /** Closer looks at one picture at most (a crowd). */
        private const val MOST = 40

        /** The middles the model counts its boxes from: a 16 x 16 grid with two, an 8 x 8 one with six at each place. */
        internal val ANCHORS: DoubleArray = buildList {
            for ((grid, each) in listOf(16 to 2, 8 to 6)) for (y in 0 until grid) for (x in 0 until grid) repeat(each) {
                add((x + 0.5) / grid); add((y + 0.5) / grid)
            }
        }.toDoubleArray()

        internal fun mirror(i: Int, n: Int): Int {
            if (n == 1) return 0
            val m = Math.floorMod(i, 2 * n - 2)
            return if (m < n) m else 2 * n - 2 - m
        }

        /** Middles of the squares `part` long that cover `whole` pixels, evenly spread. */
        internal fun places(whole: Double, part: Double): List<Double> {
            if (whole <= part) return listOf(whole / 2)
            val n = ceil((whole - part) / (part * STEP)).toInt() + 1
            return List(n) { part / 2 + (whole - part) * it / (n - 1) }
        }

        internal fun average(g: List<FoundFace>): FoundFace {
            val all = g.sumOf { it.sure }
            fun mid(of: (FoundFace) -> Double) = g.sumOf { of(it) * it.sure } / all
            return FoundFace(g.maxOf { it.sure }, mid { it.x }, mid { it.y }, mid { it.w }, mid { it.h },
                             mid { it.lx }, mid { it.ly }, mid { it.rx }, mid { it.ry })
        }

        /** What was seen more than once, as one face each. */
        internal fun joined(seen: List<FoundFace>): List<FoundFace> {
            var left = seen.sortedByDescending { it.sure }
            val out = ArrayList<FoundFace>()
            while (left.isNotEmpty()) {
                val a = left[0]
                val (same, others) = left.partition { it === a || a.overlap(it).let { (all, small) -> all > 0.3 || small > 0.6 } }
                out += average(same)
                left = others
            }
            return out
        }

        /** The two eyes for a censor. On a head seen from the side they nearly meet: then they are set apart a little, so
         *  the bar still covers the one that shows. */
        fun eyes(f: FoundFace): Pair<Pair<Double, Double>, Pair<Double, Double>> {
            val dx = f.rx - f.lx; val dy = f.ry - f.ly; val d = hypot(dx, dy); val least = 0.3 * f.size
            if (d >= least) return (f.lx to f.ly) to (f.rx to f.ry)
            val x = (f.lx + f.rx) / 2; val y = (f.ly + f.ry) / 2
            val ux = if (d > 0.05 * f.size) dx / d else 1.0; val uy = if (d > 0.05 * f.size) dy / d else 0.0
            return (x - ux * least / 2 to y - uy * least / 2) to (x + ux * least / 2 to y + uy * least / 2)
        }

        @Volatile private var one: FaceFinder? = null

        /** The app's finder, opened the first time it is needed (it stays: the model is small). */
        fun shared(context: Context): FaceFinder = one ?: synchronized(this) {
            one ?: open(context.applicationContext ?: context).also { one = it }
        }

        private fun open(context: Context): FaceFinder {
            val s = Matter.session(context, "faces/blazeface_short.onnx", threads = 2)
            return FaceFinder { image ->
                image.rewind()
                OnnxTensor.createTensor(Matter.env, image, longArrayOf(1, 3, SIDE.toLong(), SIDE.toLong())).use { t ->
                    s.run(mapOf("image" to t)).use { r ->
                        fun numbers(name: String) = (r.get(name).get() as OnnxTensor).floatBuffer.let { b -> FloatArray(b.remaining()).also { b.get(it) } }
                        numbers("boxes") to numbers("scores")
                    }
                }
            }
        }
    }
}
