// The Android stand-in for Apple Vision in iOS SubjectMasker: two small offline models bundled in the app (nothing
// is downloaded, nothing leaves the phone), run with ONNX Runtime.
// - People: Robust Video Matting (MobileNetV3, GPL-3.0). Made for video: it carries what it saw in the frames before,
//   so the edge stays steady. Frames go in one after another.
// - Main subject: U2-Net-p (Apache-2.0), the salient object of each frame (a dog, a car, a cup, a person).
package cz.krechler.bombocut.engine

import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import android.content.Context
import cz.krechler.bombocut.model.MaskMath
import cz.krechler.bombocut.model.SubjectMask
import java.nio.FloatBuffer

/** One run of a model over the frames of a clip, in order. `mask` returns the frame's mask at the frame's size. */
interface Matter : AutoCloseable {
    fun mask(img: RgbImage): FloatArray

    companion object {
        /** The model for a mask kind (custom picks are not on Android yet: they use the main subject). */
        fun open(context: Context, kind: SubjectMask.Kind): Matter =
            if (kind == SubjectMask.Kind.person) PeopleMatter(context) else SubjectMatter(context)

        /** The input size the frames are read at. */
        const val SIDE = 384

        internal val env: OrtEnvironment by lazy { OrtEnvironment.getEnvironment() }

        internal fun session(context: Context, asset: String,
                             threads: Int = maxOf(1, minOf(4, Runtime.getRuntime().availableProcessors() - 1))): OrtSession {
            val bytes = context.assets.open(asset).use { it.readBytes() }
            val o = OrtSession.SessionOptions().apply {
                setIntraOpNumThreads(threads)
            }
            return env.createSession(bytes, o)
        }
    }
}

/** Robust Video Matting: alpha of the people in the frame, steady from frame to frame (recurrent state). */
private class PeopleMatter(context: Context) : Matter {
    private val s = Matter.session(context, "matting/rvm_mobilenetv3_fp32.onnx")
    private var rec: Array<OnnxTensor> = Array(4) { zero() }

    private fun zero() = OnnxTensor.createTensor(Matter.env, FloatBuffer.wrap(floatArrayOf(0f)), longArrayOf(1, 1, 1, 1))

    override fun mask(img: RgbImage): FloatArray {
        val w = img.w; val h = img.h
        val chw = FloatArray(3 * w * h)
        for (i in 0 until w * h) {
            val p = img.px[i]
            chw[i] = ((p shr 16) and 0xFF) / 255f
            chw[w * h + i] = ((p shr 8) and 0xFF) / 255f
            chw[2 * w * h + i] = (p and 0xFF) / 255f
        }
        // the model looks at the frame at about 256 px and refines the edge at full size
        val ratio = minOf(1f, 256f / maxOf(w, h))
        OnnxTensor.createTensor(Matter.env, FloatBuffer.wrap(chw), longArrayOf(1, 3, h.toLong(), w.toLong())).use { src ->
            OnnxTensor.createTensor(Matter.env, FloatBuffer.wrap(floatArrayOf(ratio)), longArrayOf(1)).use { ds ->
                s.run(mapOf("src" to src, "r1i" to rec[0], "r2i" to rec[1], "r3i" to rec[2], "r4i" to rec[3], "downsample_ratio" to ds)).use { r ->
                    val out = FloatArray(w * h)
                    (r.get("pha").get() as OnnxTensor).floatBuffer.get(out)
                    // what the model remembers goes on to the next frame (copied: the result is closed here)
                    val next = Array(4) { i ->
                        val t = r.get("r${i + 1}o").get() as OnnxTensor
                        val fb = t.floatBuffer
                        val copy = FloatBuffer.allocate(fb.remaining()).put(fb).also { it.rewind() }
                        OnnxTensor.createTensor(Matter.env, copy, t.info.shape)
                    }
                    rec.forEach { it.close() }
                    rec = next
                    return out
                }
            }
        }
    }

    override fun close() { rec.forEach { it.close() }; s.close() }
}

/** U2-Net-p: the main subject of each frame, 320 x 320 in, stretched back to the frame. */
private class SubjectMatter(context: Context) : Matter {
    private val s = Matter.session(context, "matting/u2netp.onnx")
    private val input = s.inputNames.first()

    override fun mask(img: RgbImage): FloatArray {
        val n = 320
        val chw = FloatArray(3 * n * n)
        val mean = floatArrayOf(0.485f, 0.456f, 0.406f); val std = floatArrayOf(0.229f, 0.224f, 0.225f)
        for (y in 0 until n) for (x in 0 until n) {
            val p = img.px[minOf(img.h - 1, y * img.h / n) * img.w + minOf(img.w - 1, x * img.w / n)]
            val c = floatArrayOf(((p shr 16) and 0xFF) / 255f, ((p shr 8) and 0xFF) / 255f, (p and 0xFF) / 255f)
            for (k in 0..2) chw[k * n * n + y * n + x] = (c[k] - mean[k]) / std[k]
        }
        OnnxTensor.createTensor(Matter.env, FloatBuffer.wrap(chw), longArrayOf(1, 3, n.toLong(), n.toLong())).use { t ->
            s.run(mapOf(input to t)).use { r ->
                val o = (r.get(0) as OnnxTensor).floatBuffer
                val out = FloatArray(n * n); o.get(out)
                return MaskMath.resize(out, n, n, img.w, img.h)
            }
        }
    }

    override fun close() = s.close()
}
