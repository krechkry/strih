// Ported from Bombocut/Engine/Stickers.swift + Editor/MemeView.swift (iOS 1.5 05): Bombo stickers, our own art as
// layers, offline and bundled. The meme cast is read from the iPhone's own generated art (Bombocut/Editor/MemeArt.swift,
// copied into the assets by Gradle, so both apps always draw the same shapes and moves), Bombo's bubble face is drawn
// like iOS's BomboIcon, Absolute Cinema is the bundled picture filled with the color. One color on a see-through
// background, drawn at the sticker's own moment (seconds since the layer starts): preview and export match. The basic
// circles, arrows and marks (iOS 1.5.2 34, 38) are in BasicGifs.kt.
package cz.krechler.bombocut.engine

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import android.graphics.RectF
import cz.krechler.bombocut.model.RGBA
import kotlin.math.PI
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

object Stickers {
    /** The ids iOS saves (`OverlayKind.sticker`), in the picker's order. */
    val memes = listOf("cameraGrin", "shocked", "explosionCat", "investigating", "trainDuo", "smugCat", "nerdCat", "ipodFloat",
                       "absoluteCinema", "deadpan", "suspicious", "thumbsUpCat")
    val all: List<String> = listOf("bombo", "bombo.filled") + memes.map { "meme.$it" } + "cinema" + BasicGif.entries.map { it.id }

    /** Whether this app can draw it (a project from a newer iPhone app may have one it can't). */
    fun known(id: String): Boolean = id in all

    /** A moment where it looks whole (layer thumbnails, animations turned off): the basics draw themselves on first. */
    fun stillMoment(id: String): Double = if (BasicGif.of(id) != null) BasicGif.STILL else 0.4

    /** The picture it shows at `t` seconds of its own, as a number: the same number, the same picture (what the layer's
     *  cache goes by). Most: 30 a second. The basics to the millisecond while they draw themselves on, then only the 8
     *  wiggles a second, so the same frame wiggles like on the iPhone at any frame rate. */
    fun step(id: String, t: Double): Int {
        val s = maxOf(0.0, t)
        val b = BasicGif.of(id) ?: return (s * 30 + 0.01).toInt()   // (a frame's time comes rounded down)
        val ms = Math.round(s * 1000).toInt()
        val on = Math.round(b.drawOn * 1000).toInt()
        return if (ms < on) ms else maxOf(on, ms / 125 * 125)
    }

    /** The moment a `step` stands for (seconds). */
    fun moment(id: String, step: Int): Double = if (BasicGif.of(id) != null) step / 1000.0 else step / 30.0

    fun name(id: String): String = when (id) {
        "bombo" -> "Bombo"; "bombo.filled" -> "Bombo bubble"; "cinema" -> "Absolute Cinema"
        "meme.cameraGrin" -> "Camera grin"; "meme.shocked" -> "Shocked"; "meme.explosionCat" -> "Explosion cat"
        "meme.investigating" -> "Investigating"; "meme.trainDuo" -> "Train duo"; "meme.smugCat" -> "Smug cat"
        "meme.nerdCat" -> "Nerd cat"; "meme.ipodFloat" -> "iPod float"; "meme.absoluteCinema" -> "Cinema hands"
        "meme.deadpan" -> "The green guy"; "meme.suspicious" -> "Suspicious"; "meme.thumbsUpCat" -> "Thumbs up cat"
        else -> BasicGif.of(id)?.title ?: "GIF"
    }

    /** A sticker layer's id and color from the saved kind (`{"sticker": {"_0": id, "color": {...}}}`), or null. */
    fun parse(raw: kotlinx.serialization.json.JsonObject): Pair<String, RGBA>? {
        val o = raw["sticker"] as? kotlinx.serialization.json.JsonObject ?: return null
        val id = (o["_0"] as? kotlinx.serialization.json.JsonPrimitive)?.content ?: return null
        val color = o["color"]?.let { runCatching { cz.krechler.bombocut.model.BomboJson.decodeFromJsonElement(RGBA.serializer(), it) }.getOrNull() }
        return id to (color ?: RGBA(0.894, 1.0, 0.353))
    }

    /** The saved kind for a sticker. */
    fun kind(id: String, color: RGBA): kotlinx.serialization.json.JsonObject =
        kotlinx.serialization.json.JsonObject(mapOf("sticker" to kotlinx.serialization.json.JsonObject(mapOf(
            "_0" to kotlinx.serialization.json.JsonPrimitive(id),
            "color" to cz.krechler.bombocut.model.BomboJson.encodeToJsonElement(RGBA.serializer(), color)))))

    /** The same sticker in another color; what a newer app put in it stays. */
    fun recolored(was: kotlinx.serialization.json.JsonObject?, id: String, color: RGBA): kotlinx.serialization.json.JsonObject {
        val new = kind(id, color)
        val old = was?.get("sticker") as? kotlinx.serialization.json.JsonObject ?: return new
        return kotlinx.serialization.json.JsonObject(was + ("sticker" to kotlinx.serialization.json.JsonObject(old + new.getValue("sticker") as kotlinx.serialization.json.JsonObject)))
    }

    // MARK: The meme art (MemeArt.swift, read once)

    sealed class Motion {
        data class Rot(val deg: Double, val period: Double, val phase: Double, val x: Double, val y: Double) : Motion()
        data class Move(val dx: Double, val dy: Double, val period: Double, val phase: Double) : Motion()
        data class Scale(val sx: Double, val sy: Double, val period: Double, val phase: Double, val x: Double, val y: Double) : Motion()
        data class Shake(val amp: Double, val hz: Double) : Motion()
        data class Flash(val period: Double, val on: Double, val phase: Double) : Motion()
    }
    data class Eye(val x: Float, val y: Float, val rx: Float, val ry: Float)
    data class Blink(val period: Double, val phase: Double, val length: Double)
    data class Mouth(val v: Map<String, Float>)
    class Layer(val path: Path, val gap: Path?, val motions: List<Motion>, val eyes: List<Eye>, val blink: Blink?, val mouth: Mouth?)

    /** Set by the app: the text of MemeArt.swift (assets/stickers/MemeArt.swift). */
    var source: (() -> String?)? = null
    var cinemaArt: (() -> Bitmap?)? = null
    private val art: Map<String, List<Layer>> by lazy { source?.invoke()?.let { parseArt(it) } ?: emptyMap() }
    private val cinema: Bitmap? by lazy { cinemaArt?.invoke() }

    private fun args(s: String): Map<String, Double> =
        Regex("(\\w+):\\s*(-?[0-9.]+)").findAll(s).associate { it.groupValues[1] to it.groupValues[2].toDouble() }

    /** The generated Swift file's specs: `case .name: return [ MemeLayer.Spec(path: ..., gap: ..., motions: [...], ...) ]`. */
    fun parseArt(text: String): Map<String, List<Layer>> {
        val out = HashMap<String, List<Layer>>()
        val cases = Regex("case \\.(\\w+):\\s*return \\[").findAll(text).toList()
        for ((k, m) in cases.withIndex()) {
            val end = if (k + 1 < cases.size) cases[k + 1].range.first else text.length
            val body = text.substring(m.range.last + 1, end)
            val layers = ArrayList<Layer>()
            for (spec in body.split("MemeLayer.Spec(").drop(1)) {
                val path = Regex("path: \"([^\"]*)\"").find(spec)?.groupValues?.get(1) ?: continue
                val gap = Regex("gap: \"([^\"]*)\"").find(spec)?.groupValues?.get(1)
                val motionsText = Regex("motions: \\[(.*?)\\],\\s*\\n").find(spec)?.groupValues?.get(1) ?: ""
                val motions = Regex("\\.(rot|move|scale|shake|flash)\\(([^)]*)\\)").findAll(motionsText).map { mm ->
                    val a = args(mm.groupValues[2])
                    fun g(n: String) = a[n] ?: 0.0
                    when (mm.groupValues[1]) {
                        "rot" -> Motion.Rot(g("deg"), g("period"), g("phase"), g("x"), g("y"))
                        "move" -> Motion.Move(g("dx"), g("dy"), g("period"), g("phase"))
                        "scale" -> Motion.Scale(g("sx"), g("sy"), g("period"), g("phase"), g("x"), g("y"))
                        "shake" -> Motion.Shake(g("amp"), g("hz"))
                        else -> Motion.Flash(g("period"), g("on"), g("phase"))
                    }
                }.toList()
                val eyes = Regex("MemeEye\\(([^)]*)\\)").findAll(spec).map { e -> val a = args(e.groupValues[1])
                    Eye(a["x"]!!.toFloat(), a["y"]!!.toFloat(), a["rx"]!!.toFloat(), a["ry"]!!.toFloat()) }.toList()
                val blink = Regex("MemeBlink\\(([^)]*)\\)").find(spec)?.let { b -> val a = args(b.groupValues[1]); Blink(a["period"]!!, a["phase"]!!, a["length"]!!) }
                val mouth = Regex("MemeMouth\\(([^)]*)\\)").find(spec)?.let { mo -> Mouth(args(mo.groupValues[1]).mapValues { it.value.toFloat() }) }
                layers += Layer(path(path), gap?.let { path(it) }, motions, eyes, blink, mouth)
            }
            out[cases[k].groupValues[1]] = layers
        }
        return out
    }

    /** The path format the generator writes: M, L, Q and Z with absolute coordinates; filled even-odd. */
    fun path(d: String): Path {
        val p = Path().apply { fillType = Path.FillType.EVEN_ODD }
        val tokens = Regex("[MLQZ]|-?[0-9]*\\.?[0-9]+").findAll(d).map { it.value }.toList()
        var i = 0
        fun n() = tokens[i++].toFloat()
        while (i < tokens.size) {
            when (tokens[i++]) {
                "M" -> p.moveTo(n(), n())
                "L" -> p.lineTo(n(), n())
                "Q" -> { val cx = n(); val cy = n(); p.quadTo(cx, cy, n(), n()) }
                "Z" -> p.close()
            }
        }
        return p
    }

    private fun wave(t: Double, period: Double, phase: Double) = if (period <= 0) 0.0 else sin(2 * PI * (t / period + phase))
    private fun frac(x: Double) = x - floor(x)

    // MARK: Drawing

    /** The sticker `side` pixels square at `t` seconds of its own. `mood` 0...1: the green guy's smile (export progress). */
    fun bitmap(id: String, color: RGBA, t: Double, side: Int, mood: Double = 0.0): Bitmap? {
        val n = side.coerceIn(8, 2048)
        val b = Bitmap.createBitmap(n, n, Bitmap.Config.ARGB_8888)
        return if (draw(id, color, t, Canvas(b), n.toFloat(), mood)) b else null
    }

    /** Draws the sticker in a `side` square of `c` at `t` seconds of its own; false when this app doesn't know it. */
    fun draw(id: String, color: RGBA, t: Double, c: Canvas, side: Float, mood: Double = 0.0): Boolean {
        fun part(v: Double) = Math.round(v * 255).toInt().coerceIn(0, 255)
        val ink = (0xFF shl 24) or (part(color.r) shl 16) or (part(color.g) shl 8) or part(color.b)
        val basic = BasicGif.of(id)
        when {
            basic != null -> basic.draw(c, side, t, ink)
            id.startsWith("meme.") -> drawMeme(art[id.removePrefix("meme.")] ?: return false, c, side, t, ink, mood.toFloat().coerceIn(0f, 1f))
            id == "bombo" || id == "bombo.filled" -> drawBombo(id == "bombo.filled", c, side, t, ink)
            id == "cinema" -> drawCinema(c, side, t, ink)
            else -> return false
        }
        return true
    }

    private fun drawMeme(layers: List<Layer>, c: Canvas, side: Float, t: Double, ink: Int, mood: Float = 0f) {
        val s = side / 480f
        c.save()
        c.scale(s, s)
        val group = c.saveLayer(null, null)
        val fill = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = ink }
        val cut = Paint(Paint.ANTI_ALIAS_FLAG).apply { xfermode = PorterDuffXfermode(PorterDuff.Mode.DST_OUT); color = android.graphics.Color.BLACK }
        for (l in layers) {
            val m = Matrix()
            var visible = true
            for (mo in l.motions) when (mo) {
                is Motion.Rot -> m.postConcat(Matrix().apply { setRotate((mo.deg * wave(t, mo.period, mo.phase)).toFloat(), mo.x.toFloat(), mo.y.toFloat()) })
                is Motion.Move -> { val k = wave(t, mo.period, mo.phase); m.postTranslate((mo.dx * k).toFloat(), (mo.dy * k).toFloat()) }
                is Motion.Scale -> { val k = wave(t, mo.period, mo.phase)
                    m.postConcat(Matrix().apply { setScale((1 + mo.sx * k).toFloat(), (1 + mo.sy * k).toFloat(), mo.x.toFloat(), mo.y.toFloat()) }) }
                is Motion.Shake -> { val w = 2 * PI * mo.hz * t; m.postTranslate((mo.amp * sin(w)).toFloat(), (mo.amp * 0.6 * sin(w * 1.37 + 1)).toFloat()) }
                is Motion.Flash -> if (frac(t / mo.period + mo.phase) >= mo.on) visible = false
            }
            if (!visible) continue
            var blink = 0.0
            l.blink?.let { b -> if (b.period > 0 && b.length > 0) { val u = frac(t / b.period + b.phase); if (u < b.length) blink = sin(PI * u / b.length) } }
            c.save()
            c.concat(m)
            l.gap?.let { c.drawPath(it, cut) }
            c.drawPath(l.path, fill)
            l.mouth?.let { cutMouth(it, c, mood) }
            if (blink > 0) for (e in l.eyes) {
                val h = 2 * e.ry * blink.toFloat()
                c.drawOval(RectF(e.x - e.rx, e.y - h / 2, e.x + e.rx, e.y + h / 2), fill)
            }
            c.restore()
        }
        c.restoreToCount(group)
        c.restore()
    }

    /** The mood mouth, cut out (iOS MemeView.cutMouth): mood lifts the corners, bends the line, takes the lip away by 0.3
     *  and opens the mouth from `openFrom` on. */
    private fun cutMouth(mo: Mouth, c: Canvas, k: Float) {
        fun v(n: String) = mo.v[n] ?: 0f
        val p = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            xfermode = PorterDuffXfermode(PorterDuff.Mode.DST_OUT); style = Paint.Style.STROKE; strokeCap = Paint.Cap.ROUND; color = android.graphics.Color.BLACK
        }
        val x = v("x"); val y = v("y") - v("lift") * k; val half = v("half") + v("widen") * k; val bend = v("flat") + (v("smile") - v("flat")) * k
        val from = mo.v["openFrom"] ?: 1f
        val open = if (from < 1) ((k - from) / (1 - from)).coerceIn(0f, 1f) else 0f
        if (open > 0) {
            val fill = Paint(p).apply { style = Paint.Style.FILL }
            c.drawPath(Path().apply { moveTo(x - half, y); quadTo(x, bend, x + half, y); quadTo(x, bend + (y - 4 - bend) * open, x - half, y); close() }, fill)
        }
        p.strokeWidth = v("width")
        c.drawPath(Path().apply { moveTo(x - half, y); quadTo(x, bend, x + half, y) }, p)
        val lip = v("lipHalf") * (1 - k / 0.3f).coerceIn(0f, 1f)
        if (lip > 0) {
            p.strokeWidth = v("lipWidth")
            c.drawPath(Path().apply { moveTo(x - lip, v("lipY")); quadTo(x, v("lipY") + v("lipSag"), x + lip, v("lipY")) }, p)
        }
    }

    /** iOS BomboIcon.bubble: a rounded speech bubble with a little tail at the bottom right. */
    private fun bubble(r: RectF): Path {
        val w = r.width(); val h = r.height()
        val bodyH = h * 0.8f
        val c = min(w, bodyH) * 0.26f
        val x0 = r.left; val y0 = r.top; val x1 = r.left + w; val yb = r.top + bodyH
        return Path().apply {
            moveTo(x0 + c, y0)
            lineTo(x1 - c, y0); arcTo(RectF(x1 - 2 * c, y0, x1, y0 + 2 * c), -90f, 90f)
            lineTo(x1, yb - c); arcTo(RectF(x1 - 2 * c, yb - 2 * c, x1, yb), 0f, 90f)
            lineTo(x0 + w * 0.8f, yb); lineTo(x0 + w * 0.86f, r.bottom); lineTo(x0 + w * 0.56f, yb)
            lineTo(x0 + c, yb); arcTo(RectF(x0, yb - 2 * c, x0 + 2 * c, yb), 90f, 90f)
            lineTo(x0, y0 + c); arcTo(RectF(x0, y0, x0 + 2 * c, y0 + 2 * c), 180f, 90f)
            close()
        }
    }

    private fun drawBombo(filled: Boolean, c: Canvas, side: Float, t: Double, ink: Int) {
        val hop = max(0.0, sin(2 * PI * t / 1.6))
        val lift = (hop * hop).toFloat() * side * 0.05f
        c.save()
        c.translate(side / 2, side / 2 - lift)
        c.rotate(Math.toDegrees(sin(2 * PI * t / 3.2) * 0.06).toFloat())
        c.translate(-side / 2, -side / 2)
        val rect = RectF(side * 0.08f, side * 0.12f, side * 0.92f, side * 0.88f)
        val line = max(1.4f, rect.width() * 0.07f)
        val r = RectF(rect.left + line / 2, rect.top + line / 2, rect.right - line / 2, rect.bottom - line / 2)
        val b = bubble(r)
        val bodyH = r.height() * 0.8f
        val midX = r.centerX(); val midY = r.top + bodyH / 2 + bodyH * 0.04f
        val u = frac(t / 3 + 0.3)
        val blink = if (u < 0.06) sin(PI * u / 0.06) else 0.0
        if (filled) {
            c.drawPath(b, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = ink })
            face(c, midX, midY, bodyH * 0.72f, android.graphics.Color.argb(217, 0, 0, 0), blink)
        } else {
            c.drawPath(b, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = android.graphics.Color.WHITE; style = Paint.Style.STROKE; strokeWidth = line; strokeJoin = Paint.Join.ROUND })
            face(c, midX, midY, bodyH * 0.72f, ink, blink)
        }
        c.restore()
    }

    private fun face(c: Canvas, ox: Float, oy: Float, k: Float, ink: Int, blink: Double) {
        val ew = k * 0.17f; val eh = k * 0.25f * max(0.12, 1 - blink).toFloat()
        val p = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = ink }
        for (side in listOf(-1f, 1f)) {
            val ex = ox + side * k * 0.2f
            c.drawOval(RectF(ex - ew / 2, oy - k * 0.2f - eh / 2, ex + ew / 2, oy - k * 0.2f + eh / 2), p)
        }
        val smile = Path().apply { moveTo(ox - k * 0.24f, oy + k * 0.1f); quadTo(ox, oy + k * 0.36f, ox + k * 0.24f, oy + k * 0.1f) }
        c.drawPath(smile, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = ink; style = Paint.Style.STROKE; strokeWidth = max(1f, k * 0.09f); strokeCap = Paint.Cap.ROUND })
    }

    private fun drawCinema(c: Canvas, side: Float, t: Double, ink: Int) {
        val art = cinema ?: return
        val k = 1 + sin(2 * PI * t / 1.4).toFloat() * 0.025f
        c.save()
        c.translate(side / 2, side / 2); c.scale(k, k); c.translate(-side / 2, -side / 2)
        val layer = c.saveLayer(null, null)
        c.drawBitmap(art, null, RectF(0f, 0f, side, side), Paint(Paint.FILTER_BITMAP_FLAG))
        c.drawRect(0f, 0f, side, side, Paint().apply { color = ink; xfermode = PorterDuffXfermode(PorterDuff.Mode.SRC_IN) })
        c.restoreToCount(layer)
        c.restore()
    }
}

/** The dancing stickers (iOS 1.5 06 BomboDance): the green guy dancing at 132 BPM on see-through, one loop = 4 beats
 *  (the arm wave 8), at the project's tempo when it has one. */
object BomboDance {
    data class Dance(val id: String, val title: String, val beats: Int) {
        /** One loop in seconds (4 beats at 132 BPM = 20/11 s). */
        val loop: Double get() = beats * 60.0 / BPM
        val asset: String get() = "stickers/dance/$id.apng"
    }
    const val BPM = 132.0
    val all = listOf(Dance("bombo-deadpan-wave", "Deadpan wave", 4), Dance("bombo-deadpan-squat", "Squat", 4),
                     Dance("bombo-deadpan-sway", "Sway", 4), Dance("bombo-deadpan-armwave", "Arm wave", 8))

    /** The speed that puts the dance on the project's tempo (halved or doubled to stay nearest the drawn speed). */
    fun speed(tempo: cz.krechler.bombocut.model.ProjectTempo?): Double {
        if (tempo == null || !tempo.on || tempo.bpm <= 0) return 1.0
        val r = tempo.bpm / BPM
        return listOf(r / 2, r, r * 2).minByOrNull { kotlin.math.abs(kotlin.math.ln(it)) } ?: 1.0
    }

    /** Set by the app: the asset's bytes. */
    var open: ((String) -> ByteArray?)? = null
    private val previews = HashMap<String, Apng?>()

    /** The picker's moving preview (small), read once. */
    @Synchronized
    fun frames(d: Dance): Apng? = previews.getOrPut(d.id) { open?.invoke(d.asset)?.let { Apng.read(it, 160) } }
}
