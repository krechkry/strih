// The preview's way from the decoders to the screen. Media3's own graph for several rows (MultipleInputVideoGraph) stood
// still at the first transition as soon as playback was a little late, and after a few jumps in time, because it can't
// forget the frames from before a jump. Here every row keeps Media3's processor for its clips' own effects, whose
// finished frames stay in the Taps, and the rest is ours: which moment is ready, and the Stage drawing it straight onto
// the screen when it is due. The same graph plays a project with one roll. A paused picture can be drawn again (a layer
// moved, a text typed) without building anything. The export doesn't come here (Transformer).
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package cz.krechler.bombocut.engine

import android.content.Context
import android.graphics.Bitmap
import android.opengl.EGL14
import android.opengl.EGLExt
import android.opengl.EGLSurface
import android.util.Log
import android.util.SparseArray
import android.view.Surface
import androidx.media3.common.C
import androidx.media3.common.ColorInfo
import androidx.media3.common.DebugViewProvider
import androidx.media3.common.Effect
import androidx.media3.common.Format
import androidx.media3.common.GlObjectsProvider
import androidx.media3.common.OnInputFrameProcessedListener
import androidx.media3.common.SurfaceInfo
import androidx.media3.common.VideoCompositorSettings
import androidx.media3.common.VideoFrameProcessingException
import androidx.media3.common.VideoFrameProcessor
import androidx.media3.common.VideoGraph
import androidx.media3.common.util.GlUtil
import androidx.media3.common.util.TimestampIterator
import androidx.media3.effect.DefaultVideoFrameProcessor
import androidx.media3.effect.SingleContextGlObjectsProvider
import java.util.concurrent.Executor
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException
import kotlin.math.abs

/**
 * Which moments of the video can be drawn, and which rows may go on: pure. The rows (rolls and video layers) come at
 * their own pace, a moment is ready when every row has got to it. The moments are the frames of the roll that leads then
 * (`lead`), so every clip plays at its own frame rate and the filler between clips counts for nothing. Every row works
 * ahead of the screen by AHEAD frames, that hides a decoder that takes a while to start with the next clip.
 */
class PreviewSteps(rows: Int, private val lead: (Long) -> Int) {
    private val came = Array(rows) { java.util.TreeSet<Long>() }
    private val newest = LongArray(rows) { NONE }
    private val ended = BooleanArray(rows)
    private val waiting = java.util.TreeSet<Long>()   // moments some row hasn't got to yet
    private val due = ArrayDeque<Long>()              // ready, not asked for yet
    private var last = NONE

    /** Row `row` got to `us`. */
    fun frame(row: Int, us: Long) {
        newest[row] = maxOf(newest[row], us)
        came[row].add(us)
        if (us > last && lead(us) == row) waiting.add(us)
    }

    fun end(row: Int) { ended[row] = true }

    /** The next moment that got ready, null when a row hasn't got there yet. */
    fun next(): Long? {
        val end = newest.max()
        // the very end: the last moment any row got to (the player waits to see it)
        val us = waiting.firstOrNull() ?: if (ended.all { it } && end > last) end else return null
        if (newest.indices.any { !ended[it] && newest[it] < us }) return null
        waiting.remove(us); last = us; due.addLast(us)
        return us
    }

    /** The oldest ready moment: it is drawn or let go of now. */
    fun take(): Long? = due.removeFirstOrNull()?.also { us -> for (c in came) c.headSet(us, true).clear() }
    fun hasReady() = due.isNotEmpty()

    /** Whether a row may bring another frame: it isn't far ahead of the screen, or the next moment waits for it. */
    fun mayGoOn(row: Int): Boolean {
        if (came[row].size < AHEAD) return true
        val us = waiting.firstOrNull()
        if (us != null) return newest[row] < us
        // nothing to draw and nothing to wait for (a clip that ended early): the row that is the furthest behind
        return due.isEmpty() && newest[row] == newest.indices.filter { !ended[it] }.minOfOrNull { newest[it] }
    }

    /** The earliest moment that will still be drawn, null when it isn't known yet. */
    fun upcoming(): Long? = due.firstOrNull() ?: waiting.firstOrNull()

    /** Every row ended and its last moment is ready. */
    fun over(): Boolean = waiting.isEmpty() && ended.all { it } && newest.max() <= last

    fun lastReady(): Long = maxOf(last, 0)

    fun clear() { for (c in came) c.clear(); newest.fill(NONE); ended.fill(false); waiting.clear(); due.clear(); last = NONE }

    companion object {
        const val NONE = Long.MIN_VALUE
        const val AHEAD = 6
    }
}

class PreviewGraph private constructor(private val context: Context, private val debug: DebugViewProvider, private val listener: VideoGraph.Listener,
                                       private val listenerOn: Executor,
                                       private val drawn: () -> Unit) : VideoGraph {
    class Factory : VideoGraph.Factory {
        @Volatile private var graph: PreviewGraph? = null
        /** The paused picture once more, with the layers and captions as they are now. False: nothing is shown yet. */
        fun redraw(): Boolean = graph?.again() ?: false
        /** Told (on the drawing thread) whenever a picture went to the screen. */
        @Volatile var drawn: (() -> Unit)? = null
        /** The moment on the screen (microseconds), null when nothing is shown yet. */
        val shown: Long? get() = graph?.shown?.takeIf { it != PreviewSteps.NONE }

        override fun create(context: Context, outputColorInfo: ColorInfo, debugViewProvider: DebugViewProvider, listener: VideoGraph.Listener,
                            listenerExecutor: Executor, initialTimestampOffsetUs: Long, renderFramesAutomatically: Boolean): VideoGraph =
            PreviewGraph(context, debugViewProvider, listener, listenerExecutor) { drawn?.invoke() }.also { graph = it }
        override fun supportsMultipleInputs() = true
    }

    private val gl = Executors.newSingleThreadExecutor { Thread(it, "Preview:GL") }
    private val objects: GlObjectsProvider = SingleContextGlObjectsProvider()
    private val rows = SparseArray<VideoFrameProcessor>()
    @Volatile private var stage: Stage? = null
    @Volatile private var atZero = false
    private var released = false

    // on the GL thread
    private var steps: PreviewSteps? = null
    private var store: StageStore? = null
    private val held = HashSet<Int>()           // rows whose last frame waits here, so they bring no other one
    private var flushing = false
    @Volatile private var shown = PreviewSteps.NONE       // the moment on the screen
    private var info: SurfaceInfo? = null
    private var window: EGLSurface? = null
    private var sized = false
    private var overSaid = false

    override fun initialize() {}

    override fun registerInput(inputIndex: Int) {
        val on = object : VideoFrameProcessor.Listener {
            override fun onOutputFrameAvailableForRendering(presentationTimeUs: Long, isRedrawnFrame: Boolean) = came(inputIndex, presentationTimeUs)
            override fun onEnded() = ended(inputIndex)
            override fun onError(exception: VideoFrameProcessingException) = failed(exception)
        }
        // HDR footage is brought to standard color by the row's processor, the Stage works in it
        val p = DefaultVideoFrameProcessor.Factory.Builder().setGlObjectsProvider(objects).setExecutorService(gl).build()
            .create(context, debug, ColorInfo.SDR_BT709_LIMITED, false, Runnable::run, on)
        synchronized(rows) { rows.put(inputIndex, p) }
    }

    override fun setCompositionEffects(compositionEffects: List<Effect>) { stage = compositionEffects.filterIsInstance<Stage>().firstOrNull() }
    override fun setCompositorSettings(videoCompositorSettings: VideoCompositorSettings) {}

    // MARK: On the GL thread

    /** Row `row` put a frame aside (TapEffect) and holds the blank one that came out in its place until it may go on. */
    private fun came(row: Int, us: Long) {
        val st = stage
        if (st == null || flushing) return goOn(row)
        val s = steps(st)
        s.frame(row, us)
        held.add(row)
        step(s, st)
    }

    private fun ended(row: Int) {
        val st = stage ?: return
        if (flushing) return
        val s = steps(st)
        s.end(row)
        step(s, st)
    }

    private fun steps(st: Stage): PreviewSteps {
        if (store !== st.store) { store?.leave(); st.store.enter(); store = st.store }
        return steps ?: PreviewSteps(st.rows, st::leads).also { steps = it }
    }

    private fun goOn(row: Int) { synchronized(rows) { rows.get(row) }?.renderOutputFrame(VideoFrameProcessor.DROP_OUTPUT_FRAME) }

    private fun step(s: PreviewSteps, st: Stage) {
        while (true) {
            val us = s.next() ?: break
            if (!sized) { sized = true; listenerOn.execute { listener.onOutputSizeChanged(st.width, st.height) } }
            if (us <= 0) atZero = true
            listenerOn.execute { listener.onOutputFrameAvailableForRendering(us, false) }
        }
        st.store.taps.trim(shown.takeIf { it != PreviewSteps.NONE }, s.upcoming())
        held.filter { s.mayGoOn(it) }.forEach { held.remove(it); goOn(it) }
        if (!overSaid && s.over()) { overSaid = true; val end = s.lastReady(); listenerOn.execute { listener.onEnded(end) } }
    }

    /** Draws the moment `us` onto the screen (nothing without one: the app is in the background). */
    private fun show(us: Long, atNs: Long) {
        val st = stage ?: return
        shown = us
        val i = info ?: return
        val display = EGL14.eglGetCurrentDisplay(); val ctx = EGL14.eglGetCurrentContext(); val before = EGL14.eglGetCurrentSurface(EGL14.EGL_DRAW)
        val w = window ?: objects.createEglSurface(display, i.surface, C.COLOR_TRANSFER_SDR, false).also { window = it }
        if (!EGL14.eglMakeCurrent(display, w, w, ctx)) { dropWindow(); throw GlUtil.GlException("eglMakeCurrent ${EGL14.eglGetError()}") }
        try {
            GlUtil.focusFramebufferUsingCurrentContext(0, i.width, i.height)
            st.drawNow(context, us, i.width, i.height)
            EGLExt.eglPresentationTimeANDROID(display, w, atNs)
            EGL14.eglSwapBuffers(display, w)
            drawn()
        } finally { EGL14.eglMakeCurrent(display, before, before, ctx) }
    }

    private fun dropWindow() {
        window?.let { EGL14.eglDestroySurface(EGL14.eglGetCurrentDisplay(), it) }
        window = null
    }

    private fun failed(e: Exception) { listenerOn.execute { listener.onError(VideoFrameProcessingException.from(e)) } }
    private fun later(what: () -> Unit) { if (!released) gl.execute { try { what() } catch (e: Exception) { failed(e) } } }
    private fun wait(what: () -> Unit) {
        if (released) return
        try { gl.submit { try { what() } catch (e: Exception) { Log.w("Bombocut", "preview graph", e) } }.get(1, TimeUnit.SECONDS) } catch (e: TimeoutException) { Log.w("Bombocut", "preview graph is slow", e) }
    }

    // MARK: From the player

    override fun setOutputSurfaceInfo(outputSurfaceInfo: SurfaceInfo?) = wait {
        if (info != outputSurfaceInfo) { dropWindow(); info = outputSurfaceInfo; if (outputSurfaceInfo != null && shown != PreviewSteps.NONE) show(shown, System.nanoTime()) }
    }

    /** The oldest moment told about, now (`renderTimeNs`), or let go of (late). */
    override fun renderOutputFrame(renderTimeNs: Long) = later {
        val s = steps ?: return@later
        val us = s.take() ?: return@later
        when (renderTimeNs) {
            VideoFrameProcessor.DROP_OUTPUT_FRAME -> {}
            VideoFrameProcessor.RENDER_OUTPUT_FRAME_IMMEDIATELY -> show(us, System.nanoTime())
            VideoFrameProcessor.RENDER_OUTPUT_FRAME_WITH_PRESENTATION_TIME -> show(us, us * 1000)
            else -> show(us, renderTimeNs)
        }
        stage?.let { step(s, it) }
    }

    override fun redraw() { again() }

    private fun again(): Boolean {
        if (released || shown == PreviewSteps.NONE) return false
        later { if (shown != PreviewSteps.NONE) show(shown, System.nanoTime()) }
        return true
    }

    override fun hasProducedFrameWithTimestampZero() = atZero

    /** A jump in time: what came before it is forgotten, the screen keeps its picture. */
    override fun flush() {
        if (released) return
        // the rows run dry first: a processor that still has to start with its next clip waits for the frames held here
        wait { flushing = true; held.forEach(::goOn); held.clear() }
        for (i in 0 until rows.size()) rows.valueAt(i).flush()
        wait { steps?.clear(); shown = PreviewSteps.NONE; overSaid = false; store?.taps?.clear(); flushing = false }
    }

    /** Media3 lets the graph go with the first row's player: the decoders of the others still draw into it, so the rows
     *  stay a moment longer (a decoder that lost its surface ends with an error). */
    override fun release() {
        if (released) return
        wait { flushing = true; dropWindow(); info = null; shown = PreviewSteps.NONE; store?.leave(); store = null }
        released = true
        Thread({
            Thread.sleep(250)
            for (i in 0 until rows.size()) runCatching { rows.valueAt(i).release() }
            gl.execute { runCatching { objects.release(GlUtil.getDefaultEglDisplay()) } }
            gl.shutdown()
        }, "Preview:Close").start()
    }

    // MARK: Handed on to the row's own processor

    private fun row(i: Int): VideoFrameProcessor = checkNotNull(rows.get(i))
    override fun setOnInputSurfaceReadyListener(inputIndex: Int, listener: Runnable) = row(inputIndex).setOnInputSurfaceReadyListener(listener)
    override fun getInputSurface(inputIndex: Int): Surface = row(inputIndex).inputSurface
    override fun setOnInputFrameProcessedListener(inputIndex: Int, listener: OnInputFrameProcessedListener) = row(inputIndex).setOnInputFrameProcessedListener(listener)
    override fun registerInputStream(inputIndex: Int, inputType: Int, format: Format, effects: List<Effect>, offsetToAddUs: Long) {
        // right after a jump the player may still name the size of what the decoder played before (the filler's 64 x 64)
        val own = if (inputType == VideoFrameProcessor.INPUT_TYPE_SURFACE) effects.firstNotNullOfOrNull { (it as? TapEffect)?.frameSize() } else null
        val right = if (own == null || (abs(own.width - format.width) <= 16 && abs(own.height - format.height) <= 16)) format
                    else format.buildUpon().setWidth(own.width).setHeight(own.height).build()
        row(inputIndex).registerInputStream(inputType, right, effects, offsetToAddUs)
    }
    override fun getPendingInputFrameCount(inputIndex: Int) = row(inputIndex).pendingInputFrameCount
    override fun registerInputFrame(inputIndex: Int) = row(inputIndex).registerInputFrame()
    override fun queueInputBitmap(inputIndex: Int, inputBitmap: Bitmap, timestampIterator: TimestampIterator) = row(inputIndex).queueInputBitmap(inputBitmap, timestampIterator)
    override fun queueInputTexture(inputIndex: Int, inputTextureId: Int, presentationTimeUs: Long) = row(inputIndex).queueInputTexture(inputTextureId, presentationTimeUs)
    override fun signalEndOfInput(inputIndex: Int) = row(inputIndex).signalEndOfInput()
}
