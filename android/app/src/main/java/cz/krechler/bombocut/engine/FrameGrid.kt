// The export's frames, one every 1 / fps of a second like the iPhone's (AVVideoComposition.frameDuration), whatever rate
// the footage has: 24 frames a second come out as 30 with the layers moving in all of them, 60 as every second one, and a
// cut costs no frame. Media3's own FrameDropEffect only lets frames go by how far apart they are: it lost one at every cut
// (sometimes every second one) and could never add any.
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package cz.krechler.bombocut.engine

import androidx.media3.common.GlObjectsProvider
import androidx.media3.common.GlTextureInfo
import androidx.media3.common.VideoFrameProcessingException
import androidx.media3.common.util.GlUtil
import androidx.media3.effect.GlShaderProgram
import java.util.concurrent.Executor

/** Which frames of the even row are due: pure, one for a whole export (the clips' streams follow each other). */
class FrameTicks(private val fps: Double) {
    private var k = 0L
    val us: Long get() = Math.round(k * 1_000_000.0 / fps)
    /** Everything up to `ready` has come: is the next frame drawn from it (a hair late counts, times are rounded)? */
    fun due(ready: Long): Boolean = us <= ready + SLACK
    fun next() { k++ }

    companion object {
        const val SLACK = 500L
        /** The last moment that still belongs to a video (or clip) that ends at `end` seconds. */
        fun before(end: Double): Long = (end * 1_000_000).toLong() - 2 * SLACK
    }
}

/**
 * Draws with `draw` into its own texture. What comes in is only a sign that the footage up to that moment is in the taps
 * (the picture itself is empty). `end`: where the frames that came by a moment run out (seconds).
 */
class FrameGrid(private val w: Int, private val h: Int, private val hdr: Boolean, fps: Double, private val store: StageStore,
                private val end: (Long) -> Double, private val draw: (Long) -> Unit) : GlShaderProgram {
    private val ticks = store.ticks(fps)
    private var input: GlShaderProgram.InputListener = object : GlShaderProgram.InputListener {}
    private var output: GlShaderProgram.OutputListener = object : GlShaderProgram.OutputListener {}
    private var error: GlShaderProgram.ErrorListener = GlShaderProgram.ErrorListener { }
    private var errorOn: Executor = Executor { it.run() }
    private var tex: GlTextureInfo? = null
    private var busy = false        // the texture is with the encoder
    private var ready = Long.MIN_VALUE
    private var wants = false       // a frame came and the next one hasn't been asked for
    private var ending = false
    private var pumping = false

    init { store.enter() }

    override fun setInputListener(inputListener: GlShaderProgram.InputListener) { input = inputListener; input.onReadyToAcceptInputFrame() }
    override fun setOutputListener(outputListener: GlShaderProgram.OutputListener) { output = outputListener }
    override fun setErrorListener(executor: Executor, errorListener: GlShaderProgram.ErrorListener) { errorOn = executor; error = errorListener }

    override fun queueInputFrame(glObjectsProvider: GlObjectsProvider, inputTexture: GlTextureInfo, presentationTimeUs: Long) {
        input.onInputFrameProcessed(inputTexture)
        ready = maxOf(ready, presentationTimeUs); wants = true
        pump()
    }

    override fun releaseOutputFrame(outputTexture: GlTextureInfo) { busy = false; pump() }

    override fun signalEndOfCurrentInputStream() {
        ending = true
        if (ready > Long.MIN_VALUE) ready = maxOf(ready, FrameTicks.before(end(ready)))
        pump()
    }

    private fun pump() {
        if (pumping) return
        pumping = true
        try {
            while (!busy && ready > Long.MIN_VALUE && ticks.due(ready)) {
                val t = tex ?: GlUtil.createTexture(w, h, hdr).let { GlTextureInfo(it, GlUtil.createFboForTexture(it), -1, w, h) }.also { tex = it }
                val us = ticks.us
                GlUtil.focusFramebufferUsingCurrentContext(t.fboId, w, h)
                draw(us)
                ticks.next(); busy = true
                output.onOutputFrameAvailable(t, us)
            }
        } catch (e: Exception) {
            errorOn.execute { error.onError(VideoFrameProcessingException.from(e)) }
            return
        } finally { pumping = false }
        if (busy && ready > Long.MIN_VALUE && ticks.due(ready)) return
        if (wants) { wants = false; input.onReadyToAcceptInputFrame() }
        if (ending) { ending = false; output.onCurrentOutputStreamEnded() }
    }

    override fun flush() {
        busy = false; wants = false; ending = false; ready = Long.MIN_VALUE
        input.onFlush(); input.onReadyToAcceptInputFrame()
    }

    override fun release() {
        tex?.let { GlUtil.deleteTexture(it.texId); GlUtil.deleteFbo(it.fboId) }
        tex = null
        store.leave()
    }
}
