// Android twin of Bombocut/Engine/SubjectMasker.swift: finds the people or the main subject in a frame, on the
// phone. iOS asks Apple Vision; Android runs two small bundled models with LiteRT (TensorFlow Lite, Apache 2.0,
// nothing is sent anywhere, no Google Play services):
// - People: MediaPipe Selfie Segmenter (Apache 2.0, 250 kB), 256 x 256 in, how likely each pixel is a person out.
// - Main subject: MediaPipe DeepLab v3 (Apache 2.0, 2.7 MB), 257 x 257 in, 21 kinds of things out (people, animals,
//   cars, bikes, furniture...); everything that isn't "background" counts as the subject.
// The frames come in as small RGBA pictures (top row first); the mask goes out the same size, 0...1.
package cz.krechler.bombocut.engine

import android.content.Context
import cz.krechler.bombocut.model.SubjectMask
import org.tensorflow.lite.Interpreter
import java.io.FileInputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.channels.FileChannel
import kotlin.math.exp

object SubjectMasker {
    /** The size the model wants (square). */
    fun side(kind: SubjectMask.Kind): Int = if (kind == SubjectMask.Kind.subject) 257 else 256

    private class Model(val interpreter: Interpreter, val side: Int, val classes: Int) {
        val input: ByteBuffer = ByteBuffer.allocateDirect(side * side * 3 * 4).order(ByteOrder.nativeOrder())
        val output: ByteBuffer = ByteBuffer.allocateDirect(side * side * classes * 4).order(ByteOrder.nativeOrder())
    }

    private val models = HashMap<SubjectMask.Kind, Model>()

    private fun model(context: Context, kind: SubjectMask.Kind): Model = synchronized(models) {
        models.getOrPut(kind) {
            val file = if (kind == SubjectMask.Kind.subject) "segment/deeplab_v3.tflite" else "segment/selfie_segmenter.tflite"
            val fd = context.assets.openFd(file)
            val buf = FileInputStream(fd.fileDescriptor).channel.map(FileChannel.MapMode.READ_ONLY, fd.startOffset, fd.declaredLength)
            val it = Interpreter(buf, Interpreter.Options().setNumThreads(2))
            if (kind == SubjectMask.Kind.subject) Model(it, 257, 21) else Model(it, 256, 1)
        }
    }

    /**
     * The mask for one frame: `rgba` is side x side pixels, the top row first (4 bytes a pixel). Returns side x side
     * values 0...1 (1 = subject), the top row first.
     */
    fun mask(context: Context, kind: SubjectMask.Kind, rgba: ByteBuffer): FloatArray {
        val m = model(context, kind)
        synchronized(m) {
            val n = m.side * m.side
            m.input.rewind()
            rgba.rewind()
            // People: 0...1; Main subject: -1...1 (each model's own input range)
            val deeplab = m.classes > 1
            for (i in 0 until n) {
                val r = (rgba.get().toInt() and 0xFF).toFloat()
                val g = (rgba.get().toInt() and 0xFF).toFloat()
                val b = (rgba.get().toInt() and 0xFF).toFloat()
                rgba.get()
                if (deeplab) {
                    m.input.putFloat(r / 127.5f - 1f); m.input.putFloat(g / 127.5f - 1f); m.input.putFloat(b / 127.5f - 1f)
                } else {
                    m.input.putFloat(r / 255f); m.input.putFloat(g / 255f); m.input.putFloat(b / 255f)
                }
            }
            m.input.rewind()
            m.output.rewind()
            m.interpreter.run(m.input, m.output)
            m.output.rewind()
            val out = FloatArray(n)
            if (!deeplab) {
                for (i in 0 until n) out[i] = m.output.float.coerceIn(0f, 1f)
            } else {
                // softmax over the 21 kinds: the subject is whatever isn't background (kind 0)
                val logits = FloatArray(m.classes)
                for (i in 0 until n) {
                    var mx = -1e9f
                    for (k in 0 until m.classes) { logits[k] = m.output.float; if (logits[k] > mx) mx = logits[k] }
                    var sum = 0f
                    for (k in 0 until m.classes) sum += exp(logits[k] - mx)
                    out[i] = 1f - exp(logits[0] - mx) / sum
                }
            }
            return out
        }
    }
}
