// Stand-in for Bombocut/Editor/Preview.swift: the project playing through Media3's CompositionPlayer.
@file:OptIn(androidx.media3.common.util.UnstableApi::class, androidx.media3.common.util.ExperimentalApi::class)
package cz.krechler.bombocut.editor

import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.unit.dp

import android.view.SurfaceView
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import cz.krechler.bombocut.engine.LiveLayers
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.viewinterop.AndroidView
import androidx.media3.common.Player
import androidx.media3.transformer.CompositionPlayer
import androidx.media3.transformer.prewarming
import cz.krechler.bombocut.engine.CompositionBuilder
import cz.krechler.bombocut.model.Project
import kotlinx.coroutines.delay

/** Holds the player for one open project; the editor reads `time` / `playing` and calls play, pause, seek. */
class PreviewState {
    var player: CompositionPlayer? = null
    /** The project's length: the player's clock is never shown past it. */
    var length = 0.0
    var time by mutableStateOf(0.0)
    var playing by mutableStateOf(false)
    var error by mutableStateOf<String?>(null)
    /** Builds the composition again (after a player error: the media services restarted). */
    var rebuild by mutableStateOf(0)
    /** Tries since the last time it played (a lasting failure stops trying after three). */
    var retries = 0
    /** Play goes round and round in this stretch (a panel is open on something, iOS loopSelected). */
    var loop by mutableStateOf<Pair<Double, Double>?>(null)
    /** Everything without its effects (hold the eye or the picture). */
    var comparing by mutableStateOf(false)
    /** When the last composition was set and when a frame of one was drawn: live changes wait for each other. */
    internal var setAt = 0L
    @Volatile internal var drawnAt = 0L

    /** Under a finger: the next picture is built once the last one is on screen (or takes too long), so it follows
     *  the finger instead of waiting for it to stop. */
    internal suspend fun livePace() {
        while (true) {
            val now = android.os.SystemClock.uptimeMillis()
            if (now - setAt >= 700 || drawnAt >= setAt && now - setAt >= 80) return
            delay(8)
        }
    }

    /** What the composition in the player was built from (null: a new player, nothing yet). */
    internal var built: CompositionBuilder.Built? = null

    /** Makes a player (PreviewView): Media3's takes one composition, a second one would draw into the first one's graph
     *  that is gone already (setComposition with pre-warming off, 1.11.1). */
    internal var make: (() -> CompositionPlayer)? = null

    /** On with this composition from the playhead: a new player takes over what the last one was doing. */
    internal fun set(comp: androidx.media3.transformer.Composition) {
        val volume = player?.volume
        leave()
        val p = make?.invoke() ?: return
        setAt = android.os.SystemClock.uptimeMillis()
        volume?.let { p.volume = it }
        // (Media3 throws on a piece it can't place: a message, never a crash)
        clock = PlayerClock(comp.sequences.map { s -> s.editedMediaItems.map { it.presentationDurationUs } },
                            comp.effects.videoEffects.filterIsInstance<cz.krechler.bombocut.engine.Stage>().firstOrNull()?.clipRows ?: 1)
        val at = clock.ms(time)
        try { p.setComposition(comp, at) } catch (e: IllegalArgumentException) {
            android.util.Log.e("Bombocut", "preview", e); error = e.message ?: e.toString(); p.release(); return
        }
        wanted = null; jumping = false
        started = at
        player = p
        p.prepare()
        if (resume) { resume = false; p.play() }
    }

    /** Where the last composition was started (ms), until the player is ready there. */
    private var started: Long? = null
    private var clock = PlayerClock()
    /** Ready for the first time: somewhere else than it was started, it is sent there again. */
    internal fun landed(p: Player) {
        val at = started ?: return
        started = null
        if (kotlin.math.abs(p.currentPosition - at) > (if (running(p)) 100 else 5)) { android.util.Log.w("Bombocut", "preview started at ${p.currentPosition} instead of $at ms"); seek(time) }
    }

    /** The player is let go: it says nothing any more, the next one takes over. */
    internal fun leave() {
        val p = player ?: return
        resume = resume || p.isPlaying || p.playWhenReady && p.playbackState == Player.STATE_BUFFERING
        player = null; built = null
        p.release()
    }

    /** The project whose pictures the player has: an ask to play a change waits until it is the one with it. */
    internal var shows: Project? = null
    /** Playing, or about to (a new player still taking over). */
    internal val isRunning: Boolean get() = player?.let(::running) ?: resume
    /** Plays on from the playhead. */
    internal fun start() { val p = player; if (p == null) resume = true else { land(); p.play() } }

    /** The player was swapped for another while it played: the new one carries on. */
    internal var resume = false

    fun toggle() {
        val p = player ?: return
        loop = null
        if (running(p)) p.pause() else { if (p.playbackState == Player.STATE_ENDED) p.seekTo(0) else land(); p.play() }
    }
    /** Plays `span` over and over, from the playhead when it is inside (iOS previewSelected). */
    fun playLoop(span: Pair<Double, Double>) {
        val p = player ?: return
        if (running(p)) { loop = null; p.pause(); return }
        if (time < span.first || time >= span.second - 0.05 || p.playbackState == Player.STATE_ENDED) seek(span.first)
        land()
        loop = span
        p.play()
    }
    /** Playing, also for the moment it reads ahead after a jump (`isPlaying` blinks off there). */
    internal fun running(p: Player) = p.playWhenReady && p.playbackState != Player.STATE_IDLE && (p.playbackState != Player.STATE_ENDED || loop != null)
    /** At the end of the looped stretch: back to its start. */
    internal fun loopIfNeeded(p: Player) {
        val (a, b) = loop ?: return
        if (p.playbackState == Player.STATE_ENDED || time >= b - 0.04 || time < a - 0.1) { time = a; p.seekTo(clock.ms(a)); p.play() }
    }
    /** The time first: a player that is being built again (the project just changed, e.g. a transition added on a
     *  cut) has no composition yet and Media3 throws on a seek; it then starts from `time` (setComposition). */
    fun seek(t: Double) { time = t; wanted = t; jump() }

    // a jump throws away what the decoders have started, so under a dragging finger the next one waits until the last
    // one is there: the picture follows the finger instead of standing still until it lifts
    private var wanted: Double? = null
    private var jumped = 0L
    private var jumping = false
    private fun jump() {
        val t = wanted ?: return
        val p = player ?: return
        val now = android.os.SystemClock.uptimeMillis()
        if (jumping && now - jumped < SLOW_JUMP) return
        wanted = null; jumping = true; jumped = now
        runCatching { p.seekTo(clock.ms(t)) }
        // (one that never says it is there doesn't hold up the others)
        later.postDelayed({ jump() }, SLOW_JUMP + 10)
    }
    /** The player is where it was sent (or won't get there): on to where the finger is now. */
    internal fun arrived() { jumping = false; jump() }
    /** Before playing: from where the playhead is, not from the last jump that was done. */
    internal fun land() { val t = wanted ?: return; wanted = null; runCatching { player?.seekTo(clock.ms(t)) } }
    private val later = android.os.Handler(android.os.Looper.getMainLooper())

    internal var surface: SurfaceView? = null

    /**
     * The color on the preview at a spot (fractions of the picture, top left), averaged over a few pixels: the
     * eyedropper (iOS startEyedropper). Null when the picture can't be read.
     */
    fun colorAt(fx: Double, fy: Double, done: (cz.krechler.bombocut.model.RGBA?) -> Unit) {
        val v = surface
        // (the picture's own pixels, not the view's)
        val frame = v?.holder?.surfaceFrame
        if (v == null || frame == null || frame.width() <= 0 || frame.height() <= 0) { done(null); return }
        val r = 3
        val x = (fx * frame.width()).toInt().coerceIn(r, maxOf(r, frame.width() - r - 1))
        val y = (fy * frame.height()).toInt().coerceIn(r, maxOf(r, frame.height() - r - 1))
        val bmp = android.graphics.Bitmap.createBitmap(2 * r + 1, 2 * r + 1, android.graphics.Bitmap.Config.ARGB_8888)
        runCatching {
            android.view.PixelCopy.request(v, android.graphics.Rect(x - r, y - r, x + r + 1, y + r + 1), bmp, { res ->
                if (res != android.view.PixelCopy.SUCCESS) { done(null); return@request }
                val px = IntArray(bmp.width * bmp.height); bmp.getPixels(px, 0, bmp.width, 0, 0, bmp.width, bmp.height)
                done(averageColor(px))
            }, android.os.Handler(android.os.Looper.getMainLooper()))
        }.onFailure { done(null) }
    }

    companion object {
        private const val SLOW_JUMP = 600L

        /** The mean of ARGB pixels as a color (0...1). */
        fun averageColor(px: IntArray): cz.krechler.bombocut.model.RGBA {
            var r = 0.0; var g = 0.0; var b = 0.0
            for (p in px) { r += (p shr 16) and 255; g += (p shr 8) and 255; b += p and 255 }
            val n = maxOf(1, px.size) * 255.0
            return cz.krechler.bombocut.model.RGBA(r / n, g / n, b / n)
        }
    }
}

/** Where the player is sent for a moment of the video. Its cuts are on whole milliseconds, rounded down (onWholeMs), so the
 *  frame of that moment can be a fraction earlier: a millisecond before it is asked for, but never before a cut the
 *  playhead is on (there the next clip shows). */
class PlayerClock(
    /** The lengths of each row's items in microseconds. */
    private val rows: List<List<Long>> = emptyList(),
    /** How many of the rows are the clips. */
    clipRows: Int = 0) {
    private val cuts = rows.take(clipRows).flatMap { r -> r.runningFold(0L) { a, d -> a + d }.map { (it + 999) / 1000 } }.toSortedSet()

    fun ms(seconds: Double): Long {
        val at = (seconds * 1000 + 1e-6).toLong()
        var p = maxOf(at - 1, cuts.headSet(at + 1).lastOrNull() ?: 0, 0)
        // a cut that couldn't be put on a whole millisecond: not in the fraction before it
        for (row in rows) {
            var counted = 0L; var real = 0L
            for (d in row.dropLast(1)) {
                counted += d / 1000; real += d
                if (p >= counted && p * 1000 < real) p = (real + 999) / 1000
            }
        }
        return p
    }
}

@Composable
fun PreviewView(project: Project, state: PreviewState, modifier: Modifier = Modifier,
                stage: PreviewStage = remember { PreviewStage() },
                /** What the fingers do on the picture (null: nothing). */
                touch: PreviewTouch? = null,
                /** Guides and an app's layout, under the outlines (never exported), canvas-sized. */
                guides: (@Composable () -> Unit)? = null,
                /** Outlines drawn over the picture, canvas-sized. */
                marks: (@Composable () -> Unit)? = null,
                /** Tools over the picture that take fingers (AutoZoom frames, Crop, picking), canvas-sized. */
                overlay: (@Composable () -> Unit)? = null,
                /** What stays put while the view zooms (the eye, the scrub bar), the size of the whole preview. */
                over: (@Composable androidx.compose.foundation.layout.BoxScope.() -> Unit)? = null,
                onDraw: ((List<Pair<Double, Double>>) -> Unit)? = null,
                /** Mask > Custom: the drawing is a brush stroke in this color (no closed shape, no frame). */
                brush: Color? = null,
                /** A change still under the finger (a slider): each picture waits for the one before. */
                live: Boolean = false) {
    val context = LocalContext.current
    val surface = remember { SurfaceView(context) }
    val (w, h) = project.canvas.size(720)
    // the picture always has the canvas' own pixels, the system scales it to the view: a view that changed its size (the
    // Crop panel makes room for the handles) left the player drawing for the old size, shifted down
    DisposableEffect(w, h) { surface.holder.setFixedSize(w, h); onDispose {} }

    val graph = remember { cz.krechler.bombocut.engine.PreviewGraph.Factory() }
    val make = {
        val b = cz.krechler.bombocut.engine.AudioMix.apply(CompositionPlayer.Builder(context))
        graph.drawn = { state.drawnAt = android.os.SystemClock.uptimeMillis() }
        b.setVideoGraphFactory(graph)
        // the next clip's decoder started ahead on a stand-in surface never came back to a graph with several inputs
        // (the rows work ahead of the screen instead, PreviewSteps.AHEAD)
        b.prewarming(false)
        val p = b.build()
        p.addListener(object : Player.Listener {
            private fun playing() {
                if (state.player !== p) return   // let go, another one took over
                val on = state.running(p)
                if (on == state.playing) return
                state.playing = on
                val quality = cz.krechler.bombocut.engine.HeavyFX.setPlaying(on)
                if (on || p.playbackState != Player.STATE_READY) return
                // a phone that couldn't keep up stopped on an older picture: the one under the playhead
                val at = p.currentPosition
                if ((graph.shown ?: 0) / 1000 < at - 100) state.seek(at / 1000.0)
                // paused right after a heavy effect played lighter: the frame again at full quality (iOS HeavyFX)
                else if (quality) graph.redraw()
            }
            override fun onIsPlayingChanged(isPlaying: Boolean) = playing()
            override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) = playing()
            override fun onPlaybackStateChanged(playbackState: Int) {
                if (state.player !== p) return
                playing()
                android.util.Log.i("Bombocut", "preview state $playbackState, player duration ${p.duration} ms, project ${state.length} s, at ${p.currentPosition} ms")
                if (playbackState == Player.STATE_READY) state.landed(p)
                if (playbackState == Player.STATE_READY || playbackState == Player.STATE_ENDED) state.arrived()
                if (playbackState == Player.STATE_ENDED) { state.time = state.length; if (state.loop != null) state.loopIfNeeded(p) }
                // playing again after an error it came back from: the message goes, the next error may retry again
                if (playbackState == Player.STATE_READY) {
                    state.error = null
                    // tries count again only once it has played a while without an error (an error that always comes
                    // back at the same spot doesn't make a new player every second forever)
                    val gen = state.rebuild
                    android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({ if (state.rebuild == gen) state.retries = 0 }, 4000)
                }
            }
            override fun onPlayerError(error: androidx.media3.common.PlaybackException) {
                // a player being let go (another took over) can still report a slow release: not the preview's error
                if (state.player !== p) return
                state.error = error.message
                // the media services restarted, a decoder was taken by another app: get the picture back on its own
                // (iOS 20653a34: playback stayed dead until the project was opened again), three times at most
                if (state.retries < 3) {
                    state.retries++
                    state.resume = state.playing
                    android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({ if (state.player === p) state.rebuild++ }, 1000L * state.retries)
                }
            }
        })
        p.setVideoSurfaceView(surface)
        p
    }
    DisposableEffect(Unit) {
        state.make = make
        state.surface = surface
        onDispose { state.playing = false; state.leave(); state.make = null }
    }
    // a player error (the media services restarted) builds a new player too: the old one can't run again
    val asked = remember { intArrayOf(state.rebuild) }
    // the project changed: the Stage draws the frame on the screen again with everything as it is now (iOS's live look); only
    // footage, timing and sound need a new composition
    val engine = cz.krechler.bombocut.engine.KeyView
    // (the frames at a trimmed edge cover the picture: what is under them waits until the edge is let go)
    val covered = EdgeViewer.now != null
    LaunchedEffect(project, w, h, live, covered, cz.krechler.bombocut.engine.SpeechCleanup.made, cz.krechler.bombocut.engine.SubjectMasks.made,
                    engine.bypass, engine.matte, engine.framing, engine.cropping, state.rebuild) {
        if (covered && state.built != null) return@LaunchedEffect
        // Speech: cleaned sounds still missing are made in the background (each one ready comes here again)
        cz.krechler.bombocut.engine.SpeechCleanup.process(project)
        // Mask: subject masks still missing are worked out the same way
        cz.krechler.bombocut.engine.SubjectMasks.process(project)
        // clips whose file is gone: their stand-in is made before the first build
        cz.krechler.bombocut.engine.MissingClip.prepare(context, project)
        LiveLayers.show(project)
        if (project.clips.isEmpty()) return@LaunchedEffect
        val want = CompositionBuilder.built(project, w, h)
        if (state.rebuild == asked[0] && state.built?.holds(want, rough = live) == true) {
            // (while it plays the next frame shows the change)
            if (state.player?.isPlaying != true) graph.redraw()
            state.shows = project
            return@LaunchedEffect
        }
        // a slider under the finger: the next change cancels this one, so the picture follows at its own pace
        // (one that plays meanwhile, a transition whose length is being changed, waits for it to slow down: iOS buildSoon)
        if (live) { if (state.isRunning) delay(250); state.livePace() }
        val comp = CompositionBuilder.build(project, w, h, livePreview = true) ?: return@LaunchedEffect
        state.length = project.duration
        state.error = null
        asked[0] = state.rebuild
        state.set(comp)
        state.built = want
        state.shows = project
    }
    // leaving the app stops the playback, like on the iPhone
    val owner = androidx.lifecycle.compose.LocalLifecycleOwner.current
    DisposableEffect(owner) {
        var left = false
        val on = androidx.lifecycle.LifecycleEventObserver { _, e -> if (e == androidx.lifecycle.Lifecycle.Event.ON_STOP) { left = true; state.player?.pause() } }
        // back again: the new surface gets whatever pictures the decoders had ready, a few frames past the playhead
        val back = object : android.view.SurfaceHolder.Callback {
            override fun surfaceCreated(holder: android.view.SurfaceHolder) {
                if (left) surface.post { left = false; if (!state.isRunning) state.seek(state.time) }
            }
            override fun surfaceChanged(holder: android.view.SurfaceHolder, format: Int, width: Int, height: Int) {}
            override fun surfaceDestroyed(holder: android.view.SurfaceHolder) {}
        }
        owner.lifecycle.addObserver(on)
        surface.holder.addCallback(back)
        onDispose { owner.lifecycle.removeObserver(on); surface.holder.removeCallback(back) }
    }
    LaunchedEffect(Unit) {
        while (true) {
            state.player?.let { if (it.isPlaying) { state.time = minOf(it.currentPosition / 1000.0, state.length); state.loopIfNeeded(it) } }
            delay(33)
        }
    }
    LaunchedEffect(w, h) { stage.aspect = w.toDouble() / h }
    val idle = remember { PreviewTouch(false, false, false, { false }, {}, {}, {}, { _, _ -> }, { false }, null) }
    val fingers = touch ?: idle
    // the tools are inside the surface: what they take, it doesn't see; two fingers looking closer go before both
    Box(modifier.background(Color.Black).clipToBounds()
        .onSizeChanged { stage.area = Dim(it.width.toDouble(), it.height.toDouble()); stage.offset = ViewZoom.clamp(stage.offset, stage.zoom, stage.canvas, stage.area) }
        .viewFingers(stage, fingers).previewSurface(stage, fingers)) {
        // the phone doesn't fall asleep while the video plays
        AndroidView({ surface }, Modifier.onStage(stage)) { it.keepScreenOn = state.playing }
        guides?.let { g -> Box(Modifier.onStage(stage).fillMaxSize()) { g() } }
        marks?.let { m -> Box(Modifier.onStage(stage).fillMaxSize()) { m() } }
        if (EdgeViewer.now != null) Box(Modifier.onStage(stage)) { TrimViewer(tall = h > w) }
        // drawing a shape on the picture (Crop: Curve): the line follows the finger, lifting it closes the shape
        if (onDraw != null) {
            val line = remember { androidx.compose.runtime.mutableStateListOf<androidx.compose.ui.geometry.Offset>() }
            androidx.compose.foundation.Canvas(Modifier.onStage(stage).fillMaxSize()
                .border(if (brush == null) 2.dp else 0.dp, cz.krechler.bombocut.app.Theme.accent)
                .pointerInput(onDraw) {
                    detectDragGestures(
                        onDragStart = { o -> line.clear(); line.add(o) },
                        onDrag = { ch, _ -> line.add(ch.position) },
                        onDragCancel = { line.clear() },
                        onDragEnd = {
                            val pts = line.map { (it.x / size.width).toDouble() to (it.y / size.height).toDouble() }
                            line.clear()
                            onDraw(pts)
                        })
                }
                // a brush also paints a dot where the finger only taps (iOS: a drag from 0 points)
                .pointerInput(onDraw, brush) {
                    if (brush == null) return@pointerInput
                    detectTapGestures { o -> onDraw(listOf((o.x / size.width).toDouble() to (o.y / size.height).toDouble())) }
                }) {
                if (brush != null) {
                    // a brush as wide as on iOS (3.5 % of the picture's short side), drawn see-through
                    val wd = maxOf(10 * density, minOf(size.width, size.height) * 0.035f)
                    val path = androidx.compose.ui.graphics.Path().apply {
                        line.firstOrNull()?.let { moveTo(it.x, it.y); lineTo(it.x + 0.5f, it.y) }
                        for (p in line.drop(1)) lineTo(p.x, p.y)
                    }
                    drawPath(path, brush.copy(alpha = 0.55f), style = androidx.compose.ui.graphics.drawscope.Stroke(width = wd,
                        cap = androidx.compose.ui.graphics.StrokeCap.Round, join = androidx.compose.ui.graphics.StrokeJoin.Round))
                } else for (k in 1 until line.size) drawLine(cz.krechler.bombocut.app.Theme.accent, line[k - 1], line[k], strokeWidth = 3 * density)
            }
        }
        overlay?.let { tools -> Box(Modifier.onStage(stage).fillMaxSize()) { tools() } }
        over?.invoke(this)
    }
}
