// The subject masks of the project's clips (iOS SubjectMasker finds them live in every frame with Vision; Android
// works them out once per clip with the bundled models, like SpeechCleanup, and keeps them in the cache). Preview and
// export then read the stored masks: `SubjectMaskEffect` applies them on the GPU.
package cz.krechler.bombocut.engine

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.setValue
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.Paths
import cz.krechler.bombocut.model.SubjectMask
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.File
import java.security.MessageDigest
import java.util.zip.Deflater
import java.util.zip.Inflater

/**
 * What a mask is made from: a file's frames between two source times, found by one kind of model. Custom: the
 * painted objects (`picks`); before they are followed through moving footage only the painted frame is worked out
 * (t0 = t1 = its time) and stands for the whole clip.
 */
data class MaskSource(val file: String, val kind: SubjectMask.Kind, val t0: Double, val t1: Double, val still: Boolean = false,
                      val picks: cz.krechler.bombocut.model.MaskPicks? = null)

/** The mask source of `file` between `t0` and `t1` for mask `m` (`moves`: video, else a still picture). */
internal fun maskSourceOf(file: String, m: SubjectMask, t0: Double, t1: Double, moves: Boolean): MaskSource? {
    if (m.kind == SubjectMask.Kind.magic) return null   // Magic Mask's analysis stays on the iPhone: the picture plays without it
    if (m.kind != SubjectMask.Kind.custom) return MaskSource(file, m.kind, if (moves) t0 else 0.0, if (moves) t1 else 0.0, still = !moves)
    // custom without anything painted to keep: nothing is masked yet (iOS: no mask)
    val p = m.picks?.takeIf { !it.isEmpty } ?: return null
    if (!moves) return MaskSource(file, m.kind, 0.0, 0.0, still = true, picks = p)
    if (p.followed) return MaskSource(file, m.kind, t0, t1, picks = p)
    val a = p.anchor.coerceIn(t0, t1)
    return MaskSource(file, m.kind, a, a, picks = p)
}

/** A clip's mask source: its picture between its in and out points; a photo clip (iOS 1.5: Mask on a photo) once. */
val Clip.maskSource: MaskSource? get() = mask?.let { maskSourceOf(mediaFile, it, inPoint, outPoint, !still) }

/** The clip's picture found with its Stack's mask `m` (worked out shot by shot). A Stack has no custom mask (iOS). */
fun Clip.maskSource(m: SubjectMask): MaskSource? =
    if (m.kind == SubjectMask.Kind.custom || m.kind == SubjectMask.Kind.magic) null else if (still) maskSourceOf(mediaFile, m, 0.0, 0.0, false) else MaskSource(mediaFile, m.kind, inPoint, outPoint)

/** A video layer's mask source: its footage over the time it shows (Cut-out). */
val cz.krechler.bombocut.model.Overlay.maskSource: MaskSource?
    get() {
        val m = mask ?: return null
        (kind as? cz.krechler.bombocut.model.OverlayKind.Image)?.let { return SubjectMasks.pictureSource(it.file, m) }
        val v = kind as? cz.krechler.bombocut.model.OverlayKind.Video ?: return null
        val a = sourceTime(start); val b = sourceTime(end)
        return maskSourceOf(v.file, m, minOf(a, b), maxOf(a, b), true)
    }

/**
 * Stored masks of one file: frames at source times, each `w` x `h` bytes (0 = background, 255 = subject), kept
 * compressed in memory and opened on demand.
 */
class MaskTrack(val w: Int, val h: Int, val t0: Double, val t1: Double, val times: DoubleArray, private val packed: List<ByteArray>) {
    val count: Int get() = times.size
    fun covers(a: Double, b: Double): Boolean = a >= t0 - 0.05 && b <= t1 + 0.05

    private val opened = LinkedHashMap<Int, FloatArray>()

    /** The mask of frame `i`, 0...1. */
    @Synchronized fun frame(i: Int): FloatArray {
        opened[i]?.let { return it }
        val raw = ByteArray(w * h)
        Inflater().run { setInput(packed[i]); inflate(raw); end() }
        val f = FloatArray(w * h) { (raw[it].toInt() and 0xFF) / 255f }
        opened[i] = f
        if (opened.size > 4) opened.remove(opened.keys.first())
        return f
    }

    /** The mask at source time `t`: between the two stored frames around it. */
    fun at(t: Double): FloatArray {
        if (count == 0) return FloatArray(w * h)
        var hi = times.indexOfFirst { it >= t }
        if (hi < 0) return frame(count - 1)
        if (hi == 0) return frame(0)
        val lo = hi - 1
        val f = ((t - times[lo]) / maxOf(1e-6, times[hi] - times[lo])).toFloat()
        return cz.krechler.bombocut.model.MaskMath.lerp(frame(lo), frame(hi), f)
    }

    fun write(out: File) {
        DataOutputStream(out.outputStream().buffered()).use { o ->
            o.writeInt(MAGIC); o.writeInt(1); o.writeInt(w); o.writeInt(h)
            o.writeDouble(t0); o.writeDouble(t1); o.writeInt(count)
            for (i in 0 until count) { o.writeDouble(times[i]); o.writeInt(packed[i].size); o.write(packed[i]) }
        }
    }

    companion object {
        private const val MAGIC = 0x424d534b   // "BMSK"

        fun read(f: File): MaskTrack? = try {
            DataInputStream(f.inputStream().buffered()).use { i ->
                if (i.readInt() != MAGIC || i.readInt() != 1) return null
                val w = i.readInt(); val h = i.readInt()
                val t0 = i.readDouble(); val t1 = i.readDouble()
                val n = i.readInt()
                val times = DoubleArray(n); val packed = ArrayList<ByteArray>(n)
                for (k in 0 until n) { times[k] = i.readDouble(); val len = i.readInt(); packed.add(ByteArray(len).also { i.readFully(it) }) }
                MaskTrack(w, h, t0, t1, times, packed)
            }
        } catch (e: Exception) { null }

        /** Packs a mask (0...1) as compressed bytes. */
        fun pack(m: FloatArray): ByteArray {
            val raw = ByteArray(m.size) { (m[it].coerceIn(0f, 1f) * 255 + 0.5f).toInt().toByte() }
            val d = Deflater(Deflater.BEST_SPEED)
            d.setInput(raw); d.finish()
            val buf = ByteArray(raw.size + 64)
            val n = d.deflate(buf); d.end()
            return buf.copyOf(n)
        }
    }
}

object SubjectMasks {
    /** Where the masks live (set by the app on start). */
    var folder: File? = null
    private var context: Context? = null
    /** The app, for work started from the editor (following custom picks). */
    val appContext: Context? get() = context

    fun init(c: Context) {
        context = c.applicationContext
        folder = File(c.cacheDir, "masks").also { it.mkdirs() }
    }

    /** Frames looked at per second of footage (in between, the stored masks are blended). */
    const val RATE = 15.0

    /** Work in progress by file key, 0...1 (the Mask panel shows it). */
    val progress = mutableStateMapOf<String, Double>()
    /** Goes up each time a mask is ready: the preview rebuilds with it. */
    var made by mutableIntStateOf(0)
        private set
    private val failed = mutableSetOf<String>()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val lock = Mutex()
    private val loaded = HashMap<String, MaskTrack>()

    /** One stored file per source file and model (custom: and per painting, followed or the painted frame only). */
    fun key(src: MaskSource): String {
        val picks = src.picks?.let { p -> "|${p.anchor}|${p.strokes}|${p.samples}|${src.t0 == src.t1 && !src.still}" } ?: ""
        val h = MessageDigest.getInstance("SHA-256").digest("${src.file}|${src.kind}|v1$picks".toByteArray())
        return h.joinToString("") { "%02x".format(it) }.take(24)
    }

    private fun file(key: String): File? = folder?.let { File(it, "$key.mask") }

    /** The stored masks, if they cover what the source needs. */
    fun track(src: MaskSource?): MaskTrack? {
        src ?: return null
        val k = key(src)
        val t = synchronized(loaded) {
            loaded[k] ?: file(k)?.takeIf { it.exists() }?.let { MaskTrack.read(it) }?.also { loaded[k] = it }
        } ?: return null
        return t.takeIf { it.covers(src.t0, src.t1) }
    }

    fun track(c: Clip): MaskTrack? = track(c.maskSource)

    /**
     * The subject of the clip under timeline time `t` on the canvas, `mw` x `mh` (0...1, row by row from the
     * top-left), with its edge settings; and the source time it shows (for redrawing). Null without a ready mask.
     * For "Behind subject": layers and captions are hidden where the subject is.
     */
    fun onCanvas(p: Project, t: Double, mw: Int, mh: Int): Pair<FloatArray, Double>? {
        val (i, start) = p.clipIndex(t) ?: return null
        val c = p.clips[i]
        // its own mask, or its Stack's (found on its own footage)
        val m = c.mask ?: p.stack(c.id)?.mask ?: return null
        if (c.isOff) return null
        val track = track(if (c.mask != null) c.maskSource else c.maskSource(m)) ?: return null
        val s = c.retime.source((t - start).coerceIn(0.0, c.duration))
        val mask = cz.krechler.bombocut.model.MaskMath.refine(track.at(s), track.w, track.h, m)
        return (placed(c, s, p.canvas.aspect, mask, track.w, track.h, mw, mh) ?: return null) to s
    }

    /** A source-frame mask (`w` x `h`) of clip `c` at source time `s`, laid where its picture lands on the canvas. */
    fun placed(c: Clip, s: Double, aspect: Double, mask: FloatArray, w: Int, h: Int, mw: Int, mh: Int): FloatArray? {
        val inv = cz.krechler.bombocut.model.ClipMap.inverse(cz.krechler.bombocut.model.ClipMap.map(c, s, aspect)) ?: return null
        val out = FloatArray(mw * mh)
        for (y in 0 until mh) for (x in 0 until mw) {
            val (u, v) = cz.krechler.bombocut.model.ClipMap.apply(inv, (x + 0.5) / mw - 0.5, (y + 0.5) / mh - 0.5)
            if (u < 0 || u > 1 || v < 0 || v > 1) continue
            val fx = (u * w - 0.5).coerceIn(0.0, w - 1.0); val fy = (v * h - 0.5).coerceIn(0.0, h - 1.0)
            val x0 = fx.toInt(); val y0 = fy.toInt()
            val x1 = minOf(w - 1, x0 + 1); val y1 = minOf(h - 1, y0 + 1)
            val ax = (fx - x0).toFloat(); val ay = (fy - y0).toFloat()
            val top = mask[y0 * w + x0] * (1 - ax) + mask[y0 * w + x1] * ax
            val bot = mask[y1 * w + x0] * (1 - ax) + mask[y1 * w + x1] * ax
            out[y * mw + x] = top * (1 - ay) + bot * ay
        }
        return out
    }

    /** A picture's mask source (one frame). */
    fun pictureSource(file: String, m: SubjectMask): MaskSource? = maskSourceOf(file, m, 0.0, 0.0, false)

    /** A followed custom mask worked out while following (the samples and the masks come out of one run). */
    fun store(src: MaskSource, track: MaskTrack) {
        val out = file(key(src)) ?: return
        val tmp = File(out.path + ".part")
        track.write(tmp)
        tmp.renameTo(out)
        synchronized(loaded) { loaded[key(src)] = track }
        made++
    }

    fun working(src: MaskSource?): Double? = src?.let { progress[key(it)] }
    fun failed(src: MaskSource?): Boolean = src?.let { key(it) in failed } == true

    /** Every clip (and clip in a Stack) whose mask is still missing. */
    fun missing(p: Project): List<MaskSource> =
        (p.clips.flatMap { listOf(it) + (it.stack ?: emptyList()) }.mapNotNull { it.maskSource } +
            p.stacks.flatMap { st -> st.mask?.let { m -> p.clips.filter { it.id in st.clipIDs }.mapNotNull { it.maskSource(m) } } ?: emptyList() } +
            p.overlays.filter { !it.isOff }.mapNotNull { it.maskSource } +
            // Flash Mask and the Subject Slide Ins: the subject of the clip coming in, over their time
            p.clips.indices.mapNotNull { CutMasks.source(p, it) } +
            // Lens Blur / Helios with Use subject, Censor with Cenzurovat lidi (iOS 1.5)
            FXChain.maskSources(p))
            .distinct().filter { track(it) == null && key(it) !in failed }

    /** Starts the missing masks (one at a time, in the background). */
    fun process(p: Project) {
        for (src in missing(p)) {
            val k = key(src)
            if (progress.containsKey(k)) continue
            progress[k] = 0.0
            scope.launch {
                val ok = lock.withLock { track(src) != null || make(src, k) }
                progress.remove(k)
                if (ok) made++ else failed.add(k)
            }
        }
    }

    /** Export: makes every mask the project needs and waits for it. */
    suspend fun prepare(p: Project) {
        for (src in missing(p)) {
            val k = key(src)
            val ok = lock.withLock { track(src) != null || make(src, k) }
            progress.remove(k)
            if (ok) made++ else failed.add(k)
        }
    }

    /** A picture file, small, as the models read it. A photo clip is a still video (StillVideo): its first frame. */
    private suspend fun still(f: File): RgbImage? {
        val o = android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds = true }
        android.graphics.BitmapFactory.decodeFile(f.path, o)
        if (o.outWidth <= 0 || o.outHeight <= 0) return FrameReader.firstRgb(f, 0.0, Matter.SIDE)
        var sample = 1
        while (maxOf(o.outWidth, o.outHeight) / sample > Matter.SIDE * 2) sample *= 2
        val b = android.graphics.BitmapFactory.decodeFile(f.path, android.graphics.BitmapFactory.Options().apply { inSampleSize = sample }) ?: return null
        val k = minOf(1.0, Matter.SIDE.toDouble() / maxOf(b.width, b.height))
        val s = android.graphics.Bitmap.createScaledBitmap(b, maxOf(1, (b.width * k).toInt()), maxOf(1, (b.height * k).toInt()), true)
        val px = IntArray(s.width * s.height)
        s.getPixels(px, 0, s.width, 0, 0, s.width, s.height)
        return RgbImage(s.width, s.height, IntArray(px.size) { px[it] and 0xFFFFFF })
    }

    private suspend fun make(src: MaskSource, k: String): Boolean {
        val out = file(k) ?: return false
        val ctx = context ?: return false
        // a stored track that covers part of it: do the whole span again (the model runs frame after frame)
        val old = synchronized(loaded) { loaded[k] } ?: MaskTrack.read(out)
        val t0 = minOf(src.t0, old?.t0 ?: src.t0); val t1 = maxOf(src.t1, old?.t1 ?: src.t1)
        return try {
            withContext(Dispatchers.Default) {
                val times = ArrayList<Double>(); val packed = ArrayList<ByteArray>()
                var w = 0; var h = 0
                val picks = src.picks
                if (picks != null) {
                    PickMatter(ctx).use { pm ->
                        // the painted frame only (a picture, or footage not followed yet): its points as painted
                        if (src.still || t1 - t0 < 0.01) {
                            val img = (if (src.still) still(Paths.mediaFile(src.file)) else FrameReader.firstRgb(Paths.mediaFile(src.file), t0, Matter.SIDE))
                                ?: return@withContext false
                            val (kp, dp) = picks.points(picks.anchor)
                            w = img.w; h = img.h
                            times.add(t0); packed.add(MaskTrack.pack(pm.mask(img, kp, dp)))
                            return@use
                        }
                        FrameReader.readRgb(Paths.mediaFile(src.file), t0, t1, Matter.SIDE, PickMatter.RATE) { t, img ->
                            val (kp, dp) = picks.points(t)
                            w = img.w; h = img.h
                            times.add(t); packed.add(MaskTrack.pack(pm.mask(img, kp, dp)))
                            val f = ((t - t0) / maxOf(0.01, t1 - t0)).coerceIn(0.0, 1.0)
                            scope.launch { if (progress.containsKey(k)) progress[k] = f }
                        }
                    }
                } else Matter.open(ctx, src.kind).use { m ->
                    if (src.still) {
                        val img = still(Paths.mediaFile(src.file)) ?: return@withContext false
                        w = img.w; h = img.h
                        times.add(0.0); packed.add(MaskTrack.pack(m.mask(img)))
                        return@use
                    }
                    FrameReader.readRgb(Paths.mediaFile(src.file), t0, t1, Matter.SIDE, RATE) { t, img ->
                        val mask = m.mask(img)
                        w = img.w; h = img.h
                        times.add(t); packed.add(MaskTrack.pack(mask))
                        val f = ((t - t0) / maxOf(0.01, t1 - t0)).coerceIn(0.0, 1.0)
                        scope.launch { if (progress.containsKey(k)) progress[k] = f }
                    }
                }
                if (times.isEmpty()) return@withContext false
                val track = MaskTrack(w, h, t0, t1, times.toDoubleArray(), packed)
                val tmp = File(out.path + ".part")
                track.write(tmp)
                tmp.renameTo(out)
                synchronized(loaded) { loaded[k] = track }
                true
            }
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Throwable) {
            android.util.Log.w("Bombocut", "subject mask failed", e)
            false
        }
    }
}
