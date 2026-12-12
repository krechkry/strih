// Smooth slow motion (iOS SpeedSheet "Smooth slow motion", FrameCompositor smoothSlowMo + SmoothFrames): when a clip
// is slowed down, new frames are made between each source frame and the next, so the slowed clip doesn't stutter.
// iOS uses Apple's frame engine (it works out the motion) and, in the light preview, a mix of the two frames
// (SmoothFrames.blend). Android has no frame engine, so it always does what the iOS light preview does: each new
// frame is the two neighbouring frames mixed by how far it sits between them. One GL stage that gives out more frames
// than it gets: when a slowed frame comes in, the frames between it and the one before (at the output frame rate)
// go out first, then the frame itself. A jump in time (a seek, the next clip) starts over. Frames come in with
// their times after the speed change (checked in the emulator: 12 fps footage at 0.38x, 219 ms apart).
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package cz.krechler.bombocut.engine

import android.content.Context
import android.opengl.GLES20
import androidx.media3.common.GlObjectsProvider
import androidx.media3.common.GlTextureInfo
import androidx.media3.common.VideoFrameProcessingException
import androidx.media3.common.util.GlProgram
import androidx.media3.common.util.GlUtil
import androidx.media3.effect.GlEffect
import androidx.media3.effect.GlShaderProgram
import java.util.concurrent.Executor
import kotlin.math.roundToLong

class SmoothSlowMo(private val step: ClosedRange<Long>, private val outFps: Double = 30.0) : GlEffect {
    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram = Program(useHdr, step, outFps)

    companion object {
        /** The new frames between a frame at `prevUs` and the next one at `curUs` (output time): their times and how
         *  far each is towards the next frame (0 = the frame before, 1 = the next). None when the gap is about one
         *  output frame or less (the clip isn't slowed there), goes backwards or is a jump (over half a second). */
        fun fill(prevUs: Long, curUs: Long, outFps: Double, step: ClosedRange<Long> = 0L..500_000L): List<Pair<Long, Float>> {
            val gap = curUs - prevUs
            if (gap <= 0 || gap > 500_000 || outFps <= 0) return emptyList()
            // only between neighbouring source frames: some decoders hand frames over out of order (the emulator does)
            if (gap !in step) return emptyList()
            val step = 1_000_000.0 / outFps
            val parts = (gap / step).roundToLong().toInt()
            if (parts < 2) return emptyList()
            return (1 until parts).map { k ->
                val f = k.toDouble() / parts
                (prevUs + (gap * f).roundToLong()) to f.toFloat()
            }
        }

        /** How far apart (output time, µs) two neighbouring source frames of the clip can be: one source frame at
         *  the slowest and the fastest speed of the clip, with some room (a frame rate is never exact). */
        fun step(c: cz.krechler.bombocut.model.Clip, srcFps: Double): ClosedRange<Long> {
            val src = 1_000_000.0 / (if (srcFps > 1) srcFps else 30.0)
            val ratios = c.retime.segs.map { it.outLen / maxOf(it.srcLen, 1e-9) }
            return (src * (ratios.minOrNull() ?: 1.0) * 0.6).toLong()..(src * (ratios.maxOrNull() ?: 1.0) * 1.4).toLong()
        }

        private val fpsCache = java.util.concurrent.ConcurrentHashMap<String, Double>()
        /** The clip's source frame rate (from its file, once), 30 when it doesn't say. */
        fun sourceFps(c: cz.krechler.bombocut.model.Clip): Double = fpsCache.getOrPut(c.mediaFile) {
            val ex = android.media.MediaExtractor()
            try {
                ex.setDataSource(cz.krechler.bombocut.model.Paths.mediaFile(c.mediaFile).path)
                val f = (0 until ex.trackCount).map { ex.getTrackFormat(it) }
                    .firstOrNull { it.getString(android.media.MediaFormat.KEY_MIME)?.startsWith("video/") == true }
                val key = android.media.MediaFormat.KEY_FRAME_RATE
                if (f == null || !f.containsKey(key)) 30.0
                else runCatching { f.getInteger(key).toDouble() }.getOrElse { f.getFloat(key).toDouble() }
            } catch (e: Exception) { 30.0 } finally { ex.release() }
        }

        /** Does the clip need it: Smooth slow motion on and a part of it slowed down (iOS ClipInfo needsFrames). */
        fun wanted(c: cz.krechler.bombocut.model.Clip): Boolean =
            c.smoothSlowMo && !c.still && c.retime.segs.any { it.outLen > it.srcLen * 1.05 }

        private const val VERTEX = """
            attribute vec4 aFramePosition;
            varying vec2 vUv;
            void main() { gl_Position = aFramePosition; vUv = vec2(aFramePosition.x * 0.5 + 0.5, aFramePosition.y * 0.5 + 0.5); }"""
        private const val FRAGMENT = """
            precision mediump float;
            uniform sampler2D uA;
            uniform sampler2D uB;
            uniform float uMix;
            varying vec2 vUv;
            void main() { gl_FragColor = mix(texture2D(uA, vUv), texture2D(uB, vUv), uMix); }"""
    }

    private class Program(private val useHdr: Boolean, private val step: ClosedRange<Long>, private val outFps: Double) : GlShaderProgram {
        private var inputListener: GlShaderProgram.InputListener = object : GlShaderProgram.InputListener {}
        private var outputListener: GlShaderProgram.OutputListener = object : GlShaderProgram.OutputListener {}
        private var errorListener: GlShaderProgram.ErrorListener? = null
        private var errorExecutor: Executor? = null
        private var gl: GlProgram? = null
        private var w = 0; private var h = 0
        // the frame before and the one just in (own copies, so the upstream textures go back at once)
        private var prev: GlTextureInfo? = null
        private var cur: GlTextureInfo? = null
        private var prevUs = Long.MIN_VALUE
        private val free = ArrayDeque<GlTextureInfo>()
        private val used = mutableListOf<GlTextureInfo>()
        // frames still to give out for the frame just in: time and mix (1 = the frame itself)
        private val jobs = ArrayDeque<Pair<Long, Float>>()
        private var waiting = false      // a frame is in and not all of its frames are out yet
        private var endPending = false

        override fun setInputListener(l: GlShaderProgram.InputListener) {
            inputListener = l
            if (!waiting) l.onReadyToAcceptInputFrame()
        }
        override fun setOutputListener(l: GlShaderProgram.OutputListener) { outputListener = l }
        override fun setErrorListener(e: Executor, l: GlShaderProgram.ErrorListener) { errorExecutor = e; errorListener = l }

        private fun texture(): GlTextureInfo {
            val id = GlUtil.createTexture(w, h, useHdr)
            return GlTextureInfo(id, GlUtil.createFboForTexture(id), -1, w, h)
        }

        private fun setup(width: Int, height: Int) {
            if (width == w && height == h && gl != null) return
            deleteAll()
            w = width; h = height
            gl = GlProgram(VERTEX, FRAGMENT).apply {
                setBufferAttribute("aFramePosition", GlUtil.getNormalizedCoordinateBounds(), GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
            }
            prev = texture(); cur = texture()
            repeat(3) { free.addLast(texture()) }
            prevUs = Long.MIN_VALUE
        }

        private fun draw(target: GlTextureInfo, a: Int, b: Int, mix: Float) {
            GlUtil.focusFramebufferUsingCurrentContext(target.fboId, w, h)
            GlUtil.clearFocusedBuffers()
            val p = gl ?: return
            p.use()
            p.setSamplerTexIdUniform("uA", a, 0)
            p.setSamplerTexIdUniform("uB", b, 1)
            p.setFloatUniform("uMix", mix)
            p.bindAttributesAndUniforms()
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
            GlTidy.secondTexture()
        }

        override fun queueInputFrame(provider: GlObjectsProvider, input: GlTextureInfo, presentationTimeUs: Long) {
            try {
                setup(input.width, input.height)
                val c = cur!!
                draw(c, input.texId, input.texId, 0f)
                inputListener.onInputFrameProcessed(input)
                if (prevUs != Long.MIN_VALUE) jobs.addAll(fill(prevUs, presentationTimeUs, outFps, step))
                jobs.addLast(presentationTimeUs to 1f)
                prevUs = presentationTimeUs
                waiting = true
                pump()
            } catch (e: Exception) { fail(e) }
        }

        /** Gives out what it can (as many as there are free textures); asks for the next frame when all are out. */
        private fun pump() {
            val p = prev ?: return; val c = cur ?: return
            while (jobs.isNotEmpty() && free.isNotEmpty()) {
                val (t, mix) = jobs.removeFirst()
                val out = free.removeFirst()
                draw(out, p.texId, c.texId, mix)
                used.add(out)
                outputListener.onOutputFrameAvailable(out, t)
            }
            if (jobs.isEmpty() && waiting) {
                // the frame just in becomes the frame before
                prev = c; cur = p
                waiting = false
                if (endPending) { endPending = false; prevUs = Long.MIN_VALUE; outputListener.onCurrentOutputStreamEnded() }
                inputListener.onReadyToAcceptInputFrame()
            }
        }

        override fun releaseOutputFrame(t: GlTextureInfo) {
            if (used.remove(t)) free.addLast(t)
            try { pump() } catch (e: Exception) { fail(e) }
        }

        override fun signalEndOfCurrentInputStream() {
            // the next stream (the next clip) does not mix with this one
            if (waiting) endPending = true
            else { prevUs = Long.MIN_VALUE; outputListener.onCurrentOutputStreamEnded() }
        }

        override fun flush() {
            jobs.clear(); waiting = false; endPending = false
            free.addAll(used); used.clear()
            prevUs = Long.MIN_VALUE
            inputListener.onFlush()
            inputListener.onReadyToAcceptInputFrame()
        }

        private fun deleteAll() {
            (listOfNotNull(prev, cur) + free + used).forEach {
                GlUtil.deleteFbo(it.fboId); GlUtil.deleteTexture(it.texId)
            }
            prev = null; cur = null; free.clear(); used.clear()
            gl?.delete(); gl = null
        }

        override fun release() {
            try { deleteAll() } catch (e: Exception) { throw VideoFrameProcessingException(e) }
        }

        private fun fail(e: Exception) {
            val l = errorListener ?: return
            (errorExecutor ?: Executor { it.run() }).execute { l.onError(VideoFrameProcessingException(e)) }
        }
    }
}
