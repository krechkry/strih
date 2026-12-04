// Custom mask (painted objects) on Android: EfficientSAM-Ti (Apache-2.0), bundled and run on the phone with ONNX
// Runtime like the other masks. The encoder looks at the frame once, then the small decoder finds the object under a
// point (with "not this" points) in a few milliseconds. iOS gets its objects from Apple Vision (SubjectMasker
// mask(for:frame:subject:at:) with InstanceMap.pick); which objects count is in model/PickMath.kt.
package cz.krechler.bombocut.engine

import ai.onnxruntime.OnnxTensor
import android.content.Context
import cz.krechler.bombocut.model.MaskPicks
import cz.krechler.bombocut.model.PickMath
import cz.krechler.bombocut.model.PickPace
import cz.krechler.bombocut.model.PickSample
import cz.krechler.bombocut.model.PickTrail
import cz.krechler.bombocut.model.Pt
import java.nio.FloatBuffer
import java.nio.LongBuffer

class PickMatter(context: Context) : AutoCloseable {
    private val enc = Matter.session(context, "matting/efficientsam_ti_encoder.onnx")
    private val dec = Matter.session(context, "matting/efficientsam_ti_decoder.onnx")
    private var emb: OnnxTensor? = null
    private var w = 0
    private var h = 0

    /** Looks at a frame (the objects are then asked for on it). */
    fun look(img: RgbImage) {
        w = img.w; h = img.h
        val chw = FloatArray(3 * w * h)
        for (i in 0 until w * h) {
            val p = img.px[i]
            chw[i] = ((p shr 16) and 0xFF) / 255f
            chw[w * h + i] = ((p shr 8) and 0xFF) / 255f
            chw[2 * w * h + i] = (p and 0xFF) / 255f
        }
        OnnxTensor.createTensor(Matter.env, FloatBuffer.wrap(chw), longArrayOf(1, 3, h.toLong(), w.toLong())).use { t ->
            enc.run(mapOf("batched_images" to t)).use { r ->
                val e = r.get(0) as OnnxTensor
                val fb = e.floatBuffer
                // kept for the decoder runs on this frame (copied: the result is closed here)
                val copy = FloatBuffer.allocate(fb.remaining()).put(fb).also { it.rewind() }
                emb?.close()
                emb = OnnxTensor.createTensor(Matter.env, copy, e.info.shape)
            }
        }
    }

    /** The object under `p` (not on `not`), 0...1 at the frame's size: the whole object (`PickMath.choose`). */
    fun obj(p: Pt, not: List<Pt>): FloatArray? {
        val e = emb ?: return null
        val all = listOf(p) + not
        val coords = FloatArray(all.size * 2)
        all.forEachIndexed { i, q -> coords[2 * i] = (q.first * w).toFloat(); coords[2 * i + 1] = (q.second * h).toFloat() }
        val labels = FloatArray(all.size) { if (it == 0) 1f else 0f }
        val n = all.size.toLong()
        OnnxTensor.createTensor(Matter.env, FloatBuffer.wrap(coords), longArrayOf(1, 1, n, 2)).use { c ->
            OnnxTensor.createTensor(Matter.env, FloatBuffer.wrap(labels), longArrayOf(1, 1, n)).use { l ->
                OnnxTensor.createTensor(Matter.env, LongBuffer.wrap(longArrayOf(h.toLong(), w.toLong())), longArrayOf(2)).use { s ->
                    dec.run(mapOf("image_embeddings" to e, "batched_point_coords" to c, "batched_point_labels" to l, "orig_im_size" to s)).use { r ->
                        val iouBuf = (r.get("iou_predictions").get() as OnnxTensor).floatBuffer
                        val ious = FloatArray(iouBuf.remaining()).also { iouBuf.get(it) }
                        val masks = (r.get("output_masks").get() as OnnxTensor).floatBuffer
                        val n = w * h
                        val areas = DoubleArray(ious.size) { k -> var c = 0; for (i in 0 until n) if (masks.get(k * n + i) > 0f) c++; c.toDouble() / n }
                        val k = PickMath.choose(areas, ious)
                        if (k < 0) return null
                        val out = FloatArray(n)
                        masks.position(k * n)
                        masks.get(out)
                        // logits to 0...1, cut at 0 like SAM with a soft edge of a pixel or two (the whole-object guess
                        // is often unsure inside, hair and legs would come out half see-through)
                        for (i in out.indices) out[i] = PickMath.edge(out[i])
                        return out
                    }
                }
            }
        }
    }

    /** The picked objects in `img` from the keep and remove points. */
    fun mask(img: RgbImage, keep: List<Pt>, drop: List<Pt>): FloatArray {
        look(img)
        return PickMath.mask(keep, drop, w, h, ::obj)
    }

    /** One frame of following: the kept objects and the removed ones (for the next frame's points). */
    fun objects(img: RgbImage, keep: List<Pt>, drop: List<Pt>): Pair<List<FloatArray>, List<FloatArray>> {
        look(img)
        val k = PickMath.objects(keep, drop, w, h, PickMath.MAX_KEEP, ::obj)
        val d = PickMath.dropped(drop, keep, k, w, h, ::obj)
        return k to d
    }

    override fun close() { emb?.close(); dec.close(); enc.close() }

    companion object {
        /** Frames looked at per second for a custom mask (the encoder is the slow part: about a third of a second a frame). */
        const val RATE = 10.0

        /**
         * Follows the picks through `file` from `t0` to `t1` (iOS Analyzer.followPicks): forward from the painted
         * frame, then backward a second at a time. Returns the samples (stored in the project, like iOS) and the
         * clip's masks (stored in the cache).
         */
        suspend fun follow(context: Context, file: java.io.File, t0: Double, t1: Double, picks: MaskPicks,
                           progress: (Double) -> Unit): Pair<List<PickSample>, MaskTrack>? =
            kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Default) { followHere(context, file, t0, t1, picks, progress) }

        private suspend fun followHere(context: Context, file: java.io.File, t0: Double, t1: Double, picks: MaskPicks,
                                       progress: (Double) -> Unit): Pair<List<PickSample>, MaskTrack>? {
            val anchor = picks.anchor.coerceIn(t0, t1)
            val total = maxOf(t1 - t0, 0.01)
            val times = ArrayList<Double>(); val masks = ArrayList<ByteArray>(); val samples = ArrayList<PickSample>()
            var w = 0; var h = 0
            PickMatter(context).use { pm ->
                val first = FrameReader.firstRgb(file, anchor, Matter.SIDE) ?: return null
                w = first.w; h = first.h
                val (k0, d0) = picks.points(picks.anchor)
                val (ko, dob) = pm.objects(first, k0, d0)
                if (ko.isEmpty()) return null
                val start = PickTrail(ko.flatMap { PickMath.points(it, w, h) }, dob.flatMap { PickMath.points(it, w, h) })
                val found = ArrayList<Triple<Double, ByteArray, PickSample>>()
                found.add(Triple(anchor, MaskTrack.pack(PickMath.union(ko, w * h)), start.sample(anchor)))
                // forward
                if (t1 - anchor > 0.03) {
                    val f = start.copy()
                    val pace = PickPace().also { it.done(PickMath.union(ko, w * h)) }
                    FrameReader.readRgb(file, anchor, t1, Matter.SIDE, RATE) { t, img ->
                        if (t <= anchor + 1e-3 || img.w != w || img.h != h) return@readRgb
                        // a still shot: every other frame (the last one is always worked out)
                        if (t < t1 - 0.5 / RATE && pace.skip()) return@readRgb
                        val m = f.step(w, h) { k, d -> pm.objects(img, k, d) }
                        pace.done(m)
                        found.add(Triple(t, MaskTrack.pack(m), f.sample(t)))
                        progress(minOf(1.0, (t - anchor) / total))
                    }
                }
                // backward, one short chunk at a time (frames are read forward, followed in reverse)
                if (anchor - t0 > 0.03) {
                    val b = start.copy()
                    val pace = PickPace().also { it.done(PickMath.union(ko, w * h)) }
                    var chunkEnd = anchor
                    while (chunkEnd - t0 > 0.01) {
                        val chunkStart = maxOf(t0, chunkEnd - 1.0)
                        val frames = ArrayList<Pair<Double, RgbImage>>()
                        FrameReader.readRgb(file, chunkStart, chunkEnd, Matter.SIDE, RATE) { t, img ->
                            if (t < chunkEnd - 1e-3 && img.w == w && img.h == h) frames.add(t to img)
                        }
                        for ((t, img) in frames.reversed()) {
                            kotlinx.coroutines.yield()
                            if (t > t0 + 0.5 / RATE && pace.skip()) continue
                            val m = b.step(w, h) { k, d -> pm.objects(img, k, d) }
                            pace.done(m)
                            found.add(Triple(t, MaskTrack.pack(m), b.sample(t)))
                        }
                        progress(minOf(1.0, (t1 - chunkStart) / total))
                        chunkEnd = chunkStart
                    }
                }
                found.sortBy { it.first }
                for ((t, m, s) in found) { times.add(t); masks.add(m); samples.add(s) }
            }
            progress(1.0)
            return samples to MaskTrack(w, h, t0, t1, times.toDoubleArray(), masks)
        }
    }
}
