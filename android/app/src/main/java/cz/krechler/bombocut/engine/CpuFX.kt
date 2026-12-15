// The iOS 1.5 effects on texts and pictures above the clips, drawn on the CPU like the rest of TextLayer (LayerFX):
// Censor (squares or blur, whole or the drawn area), Low Quality (LowQualityEffect's steps) and Lens Blur / Helios
// (BokehEffect's kernel, the same math on a small copy). Straight ARGB in, a bitmap of the same size out; see-through
// parts stay see-through. Video layers get the GL passes (CompositionBuilder.layerLook).
package cz.krechler.bombocut.engine

import android.graphics.Bitmap
import cz.krechler.bombocut.model.BokehParams
import cz.krechler.bombocut.model.CensorFX
import cz.krechler.bombocut.model.CensorStyle
import cz.krechler.bombocut.model.LowQualityFX
import cz.krechler.bombocut.model.LowQualityLook
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.floor
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt

object CpuFX {
    /** Premultiplied float planes (r, g, b, a), row 0 at the top. */
    class Planes(val w: Int, val h: Int, val r: FloatArray = FloatArray(w * h), val g: FloatArray = FloatArray(w * h),
                 val b: FloatArray = FloatArray(w * h), val a: FloatArray = FloatArray(w * h)) {
        fun copy() = Planes(w, h, r.copyOf(), g.copyOf(), b.copyOf(), a.copyOf())
    }

    fun planes(bm: Bitmap): Planes {
        val w = bm.width; val h = bm.height
        val px = IntArray(w * h); bm.getPixels(px, 0, w, 0, 0, w, h)
        val p = Planes(w, h)
        for (i in px.indices) {
            val c = px[i]; val a = (c ushr 24) / 255f
            p.a[i] = a; p.r[i] = (c shr 16 and 255) / 255f * a; p.g[i] = (c shr 8 and 255) / 255f * a; p.b[i] = (c and 255) / 255f * a
        }
        return p
    }

    fun bitmap(p: Planes): Bitmap {
        val px = IntArray(p.w * p.h)
        for (i in px.indices) {
            val a = p.a[i].coerceIn(0f, 1f)
            fun ch(v: Float) = if (a < 1e-4f) 0 else (v / a).coerceIn(0f, 1f).times(255f).plus(0.5f).toInt()
            px[i] = ((a * 255 + 0.5f).toInt() shl 24) or (ch(p.r[i]) shl 16) or (ch(p.g[i]) shl 8) or ch(p.b[i])
        }
        return Bitmap.createBitmap(px, p.w, p.h, Bitmap.Config.ARGB_8888)
    }

    private fun scaled(bm: Bitmap, w: Int, h: Int, filter: Boolean = true): Bitmap =
        if (bm.width == w && bm.height == h) bm else Bitmap.createScaledBitmap(bm, max(1, w), max(1, h), filter)

    /** A Gaussian blur of the planes (sigma in pixels, edges held). */
    fun blur(p: Planes, sigma: Double): Planes {
        if (sigma < 0.3) return p.copy()
        val r = min(64, (sigma * 3).roundToInt().coerceAtLeast(1))
        val k = FloatArray(2 * r + 1) { exp(-0.5 * ((it - r) * (it - r)) / (sigma * sigma)).toFloat() }
        val s = k.sum(); for (i in k.indices) k[i] /= s
        val out = p.copy(); val tmp = p.copy()
        val src = listOf(p.r, p.g, p.b, p.a); val mid = listOf(tmp.r, tmp.g, tmp.b, tmp.a); val dst = listOf(out.r, out.g, out.b, out.a)
        for (c in 0 until 4) {
            val a = src[c]; val m = mid[c]; val o = dst[c]
            for (y in 0 until p.h) for (x in 0 until p.w) {
                var acc = 0f
                for (i in -r..r) acc += a[y * p.w + (x + i).coerceIn(0, p.w - 1)] * k[i + r]
                m[y * p.w + x] = acc
            }
            for (y in 0 until p.h) for (x in 0 until p.w) {
                var acc = 0f
                for (i in -r..r) acc += m[(y + i).coerceIn(0, p.h - 1) * p.w + x] * k[i + r]
                o[y * p.w + x] = acc
            }
        }
        return out
    }

    // MARK: Censor

    /** Censor Blur on a picture (texts: the squares take their mean, LayerFX.mosaic): the whole of it or its drawn area. */
    fun censor(src: Bitmap, c: CensorFX, text: Boolean): Bitmap {
        val w = src.width; val h = src.height
        val px = IntArray(w * h); src.getPixels(px, 0, w, 0, 0, w, h)
        val covered: IntArray = if (c.style == CensorStyle.pixels) LayerFX.mosaic(px, w, h, c.blockSize, average = text) else {
            val sigma = CensorEffect.blurSigma(min(w, h).toDouble(), c.blockSize)
            val k = min(1.0, 6.0 / sigma)
            val small = scaled(src, (w * k).roundToInt(), (h * k).roundToInt())
            val b = scaled(bitmap(blur(planes(small), sigma * k)), w, h)
            IntArray(w * h).also { b.getPixels(it, 0, w, 0, 0, w, h) }
        }
        if (c.coversWhole) return Bitmap.createBitmap(covered, w, h, Bitmap.Config.ARGB_8888)
        val regions = c.regions(0.0, null, w.toDouble(), h.toDouble())
        if (regions.isEmpty()) return src
        val soft = max(1.0, min(w, h) * 0.06 * c.feather.coerceIn(0.0, 1.0))
        val out = px.copyOf()
        for (y in 0 until h) for (x in 0 until w) {
            var m = 0.0
            for (rg in regions) {
                val rx = rg.rect.x * w; val ry = rg.rect.y * h; val hw = max(0.5, rg.rect.w * w / 2); val hh = max(0.5, rg.rect.h * h / 2)
                val dx = x + 0.5 - (rx + hw); val dy = y + 0.5 - (ry + hh)
                val sd = if (rg.ellipse) (hypot(dx / hw, dy / hh) - 1) * min(hw, hh) else {
                    val ex = abs(dx) - hw; val ey = abs(dy) - hh
                    hypot(max(ex, 0.0), max(ey, 0.0)) + min(max(ex, ey), 0.0)
                }
                m = max(m, (0.5 - sd / soft).coerceIn(0.0, 1.0))
            }
            if (m > 0.001) out[y * w + x] = mix(px[y * w + x], covered[y * w + x], m)
        }
        return Bitmap.createBitmap(out, w, h, Bitmap.Config.ARGB_8888)
    }

    private fun mix(a: Int, b: Int, t: Double): Int {
        fun ch(s: Int) = ((a shr s and 255) * (1 - t) + (b shr s and 255) * t).roundToInt().coerceIn(0, 255) shl s
        return ch(24) or ch(16) or ch(8) or ch(0)
    }

    // MARK: Low Quality

    /** `canvasShort`: the canvas's short side in this picture's pixels; `frame`: the noise's frame (30 a second). */
    fun lowQuality(src: Bitmap, q: LowQualityFX, canvasShort: Double, frame: Int): Bitmap {
        if (q.isOff || src.width < 4 || src.height < 4) return src
        val w = src.width; val h = src.height
        val s = LowQualityLook.workScale(q.pixelation, canvasShort)
        val lw = max(1, (w * s).roundToInt()); val lh = max(1, (h * s).roundToInt())
        val sy = lh.toDouble() / h
        val lowShort = canvasShort * sy
        val low = planes(scaled(src, lw, lh))
        val soft = blur(low, LowQualityLook.blurRadius(q.blur, canvasShort) * sy)
        var cur = soft.copy()
        val c = LowQualityLook.unit(q.colorLoss)
        if (c > 0.01) {
            val smear = blur(soft, max(0.6, c * 5 * lowShort / 1080))
            val sat = LowQualityLook.saturation(c).toFloat(); val con = LowQualityLook.contrast(c).toFloat(); val lift = LowQualityLook.lift(c).toFloat()
            val n = max(2.0, LowQualityLook.levels(c)).toFloat()
            for (i in 0 until lw * lh) {
                val a = soft.a[i]; if (a < 1e-4f) continue
                var r = soft.r[i] / a; var g = soft.g[i] / a; var b = soft.b[i] / a
                val sa = max(smear.a[i], 1e-4f)
                var sr = smear.r[i] / sa; var sg = smear.g[i] / sa; var sb = smear.b[i] / sa
                // the smeared color with the sharp brightness (CIColorBlendMode)
                val d = (0.3f * r + 0.59f * g + 0.11f * b) - (0.3f * sr + 0.59f * sg + 0.11f * sb)
                sr += d; sg += d; sb += d
                val l = 0.3f * sr + 0.59f * sg + 0.11f * sb
                val mn = min(sr, min(sg, sb)); val mx = max(sr, max(sg, sb))
                if (mn < 0) { sr = l + (sr - l) * l / (l - mn); sg = l + (sg - l) * l / (l - mn); sb = l + (sb - l) * l / (l - mn) }
                if (mx > 1) { sr = l + (sr - l) * (1 - l) / (mx - l); sg = l + (sg - l) * (1 - l) / (mx - l); sb = l + (sb - l) * (1 - l) / (mx - l) }
                val y = 0.2125f * sr + 0.7154f * sg + 0.0721f * sb
                r = y + (sr - y) * sat; g = y + (sg - y) * sat; b = y + (sb - y) * sat
                r = (r - 0.5f) * con + 0.5f; g = (g - 0.5f) * con + 0.5f; b = (b - 0.5f) * con + 0.5f
                r = r * (1 - lift) + lift; g = g * (1 - lift) + lift; b = b * (1 - lift) + lift
                r = (floor(r.coerceIn(0f, 1f) * n) / (n - 1)).coerceIn(0f, 1f); g = (floor(g.coerceIn(0f, 1f) * n) / (n - 1)).coerceIn(0f, 1f)
                b = (floor(b.coerceIn(0f, 1f) * n) / (n - 1)).coerceIn(0f, 1f)
                cur.r[i] = r * a; cur.g[i] = g * a; cur.b[i] = b * a
            }
        }
        val sharp = LowQualityLook.unit(q.sharpen)
        val un = if (sharp > 0.01) blur(cur, max(1.0, 2.5 * lowShort / 1080)) else null
        val nz = LowQualityLook.unit(q.noise)
        val ft = abs(frame).toDouble()
        val shx = (ft * 7919) % 997; val shy = (ft * 104729) % 991
        val amt = 0.35 * nz; val ch = 0.4 * amt; val bias = 0.5 - (amt + ch) / 2
        fun hash(x: Double, y: Double, k: Double): Double { val v = sin((x + k) * 127.1 + (y + k) * 311.7) * 43758.5453; return v - floor(v) }
        fun soft(b: Double, s: Double): Double = if (s <= 0.5) b - (1 - 2 * s) * b * (1 - b)
            else b + (2 * s - 1) * ((if (b <= 0.25) ((16 * b - 12) * b + 4) * b else sqrt(b)) - b)
        for (y in 0 until lh) for (x in 0 until lw) {
            val i = y * lw + x
            val a = cur.a[i]; if (a < 1e-4f) continue
            var r = (cur.r[i] / a).toDouble(); var g = (cur.g[i] / a).toDouble(); var b = (cur.b[i] / a).toDouble()
            if (un != null) {
                val ua = max(un.a[i], 1e-4f)
                r = (r + (r - un.r[i] / ua) * 2.5 * sharp).coerceIn(0.0, 1.0); g = (g + (g - un.g[i] / ua) * 2.5 * sharp).coerceIn(0.0, 1.0)
                b = (b + (b - un.b[i] / ua) * 2.5 * sharp).coerceIn(0.0, 1.0)
            }
            if (nz > 0.01) {
                val hr = hash(x + shx, y + shy, 0.0); val hg = hash(x + shx, y + shy, 17.0); val hb = hash(x + shx, y + shy, 41.0)
                r = soft(r, (amt + ch) * hr + bias); g = soft(g, amt * hr + ch * hg + bias); b = soft(b, amt * hr + ch * hb + bias)
            }
            // a layer's shape as it was after the shrink and the softness (blocky and soft like the rest)
            val sa = soft.a[i]
            cur.a[i] = sa; cur.r[i] = (r * sa).toFloat(); cur.g[i] = (g * sa).toFloat(); cur.b[i] = (b * sa).toFloat()
        }
        return scaled(bitmap(cur), w, h, filter = false)
    }

    // MARK: Lens Blur, Helios

    /** The bokeh on a picture (export quality: 10 rings); `keep`: the subject mask (row 0 at the top, white = sharp). */
    fun bokeh(src: Bitmap, p: BokehParams, keep: FloatArray?, kw: Int, kh: Int): Bitmap {
        val w = src.width; val h = src.height
        val R = p.radius * min(w, h)
        if (p.isOff || R < 0.5 || w < 8 || h < 8) return src
        val rings = BokehEffect.rings(false)
        val s = BokehEffect.workScale(R, rings)
        val lw = max(8, (w * s).roundToInt()); val lh = max(8, (h * s).roundToInt())
        val rWork = R * s
        var work = planes(scaled(src, lw, lh))
        val spacing = rWork / rings
        if (spacing > 0.8) work = blur(work, spacing * 0.45)
        fun maskAt(x: Double, y: Double, mw: Int, mh: Int): Double {
            val m = keep ?: return 0.0
            val mx = (x / mw * kw).toInt().coerceIn(0, kw - 1); val my = (y / mh * kh).toInt().coerceIn(0, kh - 1)
            return m[my * kw + mx].toDouble()
        }
        val out = work.copy()
        val cx = lw / 2.0; val cy = lh / 2.0; val hd = hypot(lw.toDouble(), lh.toDouble()) / 2
        val n = p.blades.toDouble()
        val seg = if (n > 2.5) 2 * PI / n else 1.0
        val cosHalf = if (n > 2.5) cos(PI / n) else 1.0
        val a = p.highlight.coerceIn(0.0, 0.97); val fr = p.fringe; val outer = 1 + fr
        val top = 1 / (1.0001 - a)
        fun smooth(e0: Double, e1: Double, x: Double): Double { val t = ((x - e0) / (e1 - e0)).coerceIn(0.0, 1.0); return t * t * (3 - 2 * t) }
        fun at(arr: FloatArray, x: Double, y: Double): Double = arr[(y.toInt().coerceIn(0, lh - 1)) * lw + x.toInt().coerceIn(0, lw - 1)].toDouble()
        for (yy in 0 until lh) for (xx in 0 until lw) {
            // y up, like the kernel's destCoord
            val dcx = xx + 0.5; val dcy = lh - (yy + 0.5)
            val relx = (dcx - cx) / hd; val rely = (dcy - cy) / hd
            val d = hypot(relx, rely)
            val ux = if (d > 1e-4) relx / d else 1.0; val uy = if (d > 1e-4) rely / d else 0.0
            val tx = -uy; val ty = ux
            val dd = min(d, 1.0)
            val Rr = rWork * (if (p.helios) p.center + (1 - p.center) * smooth(0.0, 1.0, dd) else 1.0)
            if (Rr < 0.6) continue
            val cv = if (p.helios) p.vesica * ((d - 0.08) / 0.92).coerceIn(0.0, 1.0).pow(1.15) else 0.0
            val hw = 1 - cv * 0.5; val hl = sqrt(max(1 - cv * cv * 0.25, 0.0)); val st = 1 + p.stretch * dd * dd
            val catx = relx * p.catEye * 1.1; val caty = rely * p.catEye * 1.1
            val spin = run { val v = sin(dcx * 12.9898 + dcy * 78.233) * 43758.5453; (v - floor(v)) * 2 * PI }
            var ar = 0.0; var ag = 0.0; var ab = 0.0; var wr = 0.0; var wg = 0.0; var wb = 0.0
            for (i in 0..rings) {
                val rho = i.toDouble() / rings * outer
                val cnt = max(1, i * 6)
                for (j in 0 until cnt) {
                    val ang = (j + 0.5 * (i % 2)) / cnt * 2 * PI + spin
                    val pr = if (n > 2.5) { val q = ((ang - p.rotation) % seg + seg) % seg - seg * 0.5; cosHalf / cos(q) } else 1.0
                    val dx = cos(ang); val dy = sin(ang)
                    val ox = dx * rho * pr; val oy = dy * rho * pr
                    var rr = rho; var oox = ox; var ooy = oy
                    if (p.helios) {
                        val ra = (ox * ux + oy * uy) * hw; val ta = (ox * tx + oy * ty) * hl
                        rr = hypot(abs(ra) + cv * 0.5, ta)
                        if (rr > outer) continue
                        oox = ux * ra + tx * ta * st; ooy = uy * ra + ty * ta * st
                    } else if (hypot(ox + catx, oy + caty) > outer) continue
                    val sx = dcx + oox * Rr; val syUp = dcy + ooy * Rr
                    val sy = lh - syUp
                    val ca = at(work.a, sx, sy)
                    fun lift(v: Double): Double { val c0 = v.coerceIn(0.0, 1.0); return c0 / (1.0001 - c0 * a) + (v - c0) }
                    val inv = if (ca > 1e-4) 1 / ca else 0.0
                    val hr = lift(at(work.r, sx, sy) * inv); val hg = lift(at(work.g, sx, sy) * inv); val hb = lift(at(work.b, sx, sy) * inv)
                    val mw = if (keep != null) 1 - maskAt(sx, sy, lw, lh) else 1.0
                    val edge = rr / outer
                    val wgt = mw * max(0.05, 1 + p.rim * 2.5 * smooth(0.62, 0.98, edge) + p.onion * 0.6 * sin(edge * 28) +
                        p.uneven * 0.8 * (dx * 0.6 + dy * 0.8) * edge) + 1e-5
                    val iR = smooth(outer + 0.06, outer - 0.06, rr); val iG = smooth(1.06, 0.94, rr); val iB = smooth(1 - fr + 0.06, 1 - fr - 0.06, rr)
                    ar += hr * wgt * iR; wr += wgt * iR; ag += hg * wgt * iG; wg += wgt * iG; ab += hb * wgt * iB; wb += wgt * iB
                }
            }
            fun back(v: Double): Double { val hc = min(v, top); return hc / (1 + hc * a) + max(v - top, 0.0) }
            val i = yy * lw + xx
            val al = work.a[i]
            out.r[i] = (back(ar / max(wr, 1e-5)) * al).toFloat(); out.g[i] = (back(ag / max(wg, 1e-5)) * al).toFloat(); out.b[i] = (back(ab / max(wb, 1e-5)) * al).toFloat()
        }
        val blurred = scaled(bitmap(out), w, h)
        if (p.sharp <= 0 && keep == null) return blurred
        // the sharp middle and the subject from the full size picture
        val orig = IntArray(w * h); src.getPixels(orig, 0, w, 0, 0, w, h)
        val bl = IntArray(w * h); blurred.getPixels(bl, 0, w, 0, 0, w, h)
        val hdFull = hypot(w.toDouble(), h.toDouble()) / 2
        val r0 = max(0.0, p.sharp) * hdFull; val r1 = (p.sharp + max(p.falloff, 0.01)) * hdFull
        for (y in 0 until h) for (x in 0 until w) {
            var k = if (p.sharp > 0) ((r1 - hypot(x + 0.5 - w / 2.0, y + 0.5 - h / 2.0)) / max(r1 - r0, 1e-3)).coerceIn(0.0, 1.0) else 0.0
            if (keep != null) k = max(k, maskAt(x + 0.5, y + 0.5, w, h))
            if (k > 0.001) bl[y * w + x] = mix(bl[y * w + x], orig[y * w + x], k)
        }
        return Bitmap.createBitmap(bl, w, h, Bitmap.Config.ARGB_8888)
    }
}
