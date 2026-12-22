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
import cz.krechler.bombocut.engine.TextLayer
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
    internal var drawnAt = 0L

    /** Under a finger: the next picture is built once the last one is on screen (or takes too long), so it follows
     *  the finger instead of waiting for it to stop. */
    internal suspend fun livePace() {
        while (true) {
            val now = android.os.SystemClock.uptimeMillis()
            if (now - setAt >= 700 || drawnAt >= setAt && now - setAt >= 80) return
            delay(8)
        }
    }

    /** The paused frame drawn again (texts and pictures are read as it draws): a seek a millisecond away, the player
     *  skips one to where it already is. False: nothing is loaded to draw. */
    internal fun redraw(p: CompositionPlayer): Boolean = runCatching {
        if (setAt == 0L || p.playbackState == Player.STATE_IDLE) return false
        val at = (time * 1000).toLong()
        setAt = android.os.SystemClock.uptimeMillis()
        p.seekTo(if (p.currentPosition == at) at + 1 else at)
        true
    }.getOrDefault(false)

    internal fun set(p: CompositionPlayer, comp: androidx.media3.transformer.Composition) {
        setAt = android.os.SystemClock.uptimeMillis()
        p.setComposition(comp, (time * 1000).toLong())
        p.prepare()
    }

    /** The player was swapped for another while it played (a first transition added): the new one carries on. */
    internal var resume = false

    fun toggle() {
        val p = player ?: return
        loop = null
        if (running(p)) p.pause() else { if (p.playbackState == Player.STATE_ENDED) p.seekTo(0); p.play() }
    }
    /** Plays `span` over and over, from the playhead when it is inside (iOS previewSelected). */
    fun playLoop(span: Pair<Double, Double>) {
        val p = player ?: return
        if (running(p)) { loop = null; p.pause(); return }
        if (time < span.first || time >= span.second - 0.05 || p.playbackState == Player.STATE_ENDED) seek(span.first)
        loop = span
        p.play()
    }
    /** Playing, also for the moment it reads ahead after a jump (`isPlaying` blinks off there). */
    internal fun running(p: Player) = p.playWhenReady && p.playbackState != Player.STATE_IDLE && (p.playbackState != Player.STATE_ENDED || loop != null)
    /** At the end of the looped stretch: back to its start. */
    internal fun loopIfNeeded(p: Player) {
        val (a, b) = loop ?: return
        if (p.playbackState == Player.STATE_ENDED || time >= b - 0.04 || time < a - 0.1) { time = a; p.seekTo((a * 1000).toLong()); p.play() }
    }
    /** The time first: a player that is being built again (the project just changed, e.g. a transition added on a
     *  cut) has no composition yet and Media3 throws on a seek; it then starts from `time` (setComposition). */
    fun seek(t: Double) { time = t; runCatching { player?.seekTo((t * 1000).toLong()) } }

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
        /** The mean of ARGB pixels as a color (0...1). */
        fun averageColor(px: IntArray): cz.krechler.bombocut.model.RGBA {
            var r = 0.0; var g = 0.0; var b = 0.0
            for (p in px) { r += (p shr 16) and 255; g += (p shr 8) and 255; b += p and 255 }
            val n = maxOf(1, px.size) * 255.0
            return cz.krechler.bombocut.model.RGBA(r / n, g / n, b / n)
        }
    }
}

@Composable
fun PreviewView(project: Project, state: PreviewState, modifier: Modifier = Modifier,
                stage: PreviewStage = remember { PreviewStage() },
                /** What the fingers do on the picture (null: nothing). */
                touch: PreviewTouch? = null,
                safeZone: cz.krechler.bombocut.model.SafeZone = cz.krechler.bombocut.model.SafeZone.off,
                /** A text being moved reaches into the app's area: the layout's outline turns red. */
                danger: Boolean = false,
                guides: Set<cz.krechler.bombocut.model.FrameGuide> = emptySet(),
                guideFrame: cz.krechler.bombocut.model.GuideFrame = cz.krechler.bombocut.model.GuideFrame.off,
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

    // transitions are two rolls blended by the compositor: that player needs the multiple-input video graph
    val blends = CompositionBuilder.blends(project)
    // a player error (the media services restarted) builds a new player too: the old one can't run again
    DisposableEffect(blends, state.rebuild) {
        val b = CompositionPlayer.Builder(context)
        if (blends) b.setVideoGraphFactory(androidx.media3.effect.MultipleInputVideoGraph.Factory())
        val p = b.build()
        p.addListener(object : Player.Listener {
            override fun onRenderedFirstFrame() { state.drawnAt = android.os.SystemClock.uptimeMillis() }
            private fun playing() {
                val on = state.running(p)
                if (on == state.playing) return
                state.playing = on
                // paused right after a heavy effect played lighter: the frame again at full quality (iOS HeavyFX)
                if (cz.krechler.bombocut.engine.HeavyFX.setPlaying(on)) p.seekTo(p.currentPosition)
            }
            override fun onIsPlayingChanged(isPlaying: Boolean) = playing()
            override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) = playing()
            override fun onPlaybackStateChanged(playbackState: Int) {
                playing()
                android.util.Log.i("Bombocut", "preview state $playbackState, player duration ${p.duration} ms, project ${state.length} s, at ${p.currentPosition} ms")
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
        state.player = p
        state.surface = surface
        onDispose {
            // the released player says nothing any more: it isn't playing, and the next one takes over
            state.resume = state.resume || p.isPlaying
            state.playing = false
            state.player = null; p.release()
        }
    }
    // rebuilt when the timing or the shape changes (like iOS `rebuild()`)
    // (texts and captions are read live by the text layer: changing them only redraws the frame)
    LaunchedEffect(project.clips, project.canvas, project.audio, project.background, project.stacks, project.autoMix, TextLayer.hasAny(project), blends,
                    cz.krechler.bombocut.engine.SpeechCleanup.made, cz.krechler.bombocut.engine.SubjectMasks.made,
                    cz.krechler.bombocut.engine.KeyView.bypass, cz.krechler.bombocut.engine.KeyView.matte,
                    cz.krechler.bombocut.engine.KeyView.framing, cz.krechler.bombocut.engine.KeyView.cropping, state.rebuild) {
        // a slider under the finger: the next change cancels this one, so the picture follows at its own pace
        if (live) state.livePace()
        // Speech: cleaned sounds still missing are made in the background (each one ready rebuilds this)
        cz.krechler.bombocut.engine.SpeechCleanup.process(project)
        // Mask: subject masks still missing are worked out the same way
        cz.krechler.bombocut.engine.SubjectMasks.process(project)
        val p = state.player ?: return@LaunchedEffect
        LiveLayers.project = project
        val comp = CompositionBuilder.build(project, w, h, livePreview = true) ?: return@LaunchedEffect
        state.length = project.duration
        state.error = null
        state.set(p, comp)
        if (state.resume) { state.resume = false; p.play() }
    }
    val shown = remember { arrayOf<Any?>(null) }
    LaunchedEffect(project.overlays, project.captionTracks) {
        LiveLayers.project = project
        // a video layer's Cut-out still to be worked out
        cz.krechler.bombocut.engine.SubjectMasks.process(project)
        // what the composition itself holds: video and adjustment layers, and which layers blend (the rest is read live)
        val key = project.overlays.mapNotNull { o ->
            if (o.kind.isVideo || o.isAdjustment) o else if (o.blend != cz.krechler.bombocut.model.BlendMode.normal) o.id to o.blend else null
        }
        // the first time is the editor opening: the rebuild above takes care of it
        if (shown[0] == null) { shown[0] = key; return@LaunchedEffect }
        val baked = shown[0] != key
        val p = state.player ?: return@LaunchedEffect
        // playing: texts and pictures are read live, but a video layer's sound, speed and look are baked into the
        // composition, so a change there (Apply to while it plays) builds it again
        if (p.isPlaying && !baked) return@LaunchedEffect
        if (live || !baked) state.livePace() else delay(250)
        if (!baked && state.redraw(p)) return@LaunchedEffect
        shown[0] = key
        val comp = CompositionBuilder.build(project, w, h, livePreview = true) ?: return@LaunchedEffect
        state.set(p, comp)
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
        AndroidView({ surface }, Modifier.onStage(stage))
        // composition guides (never exported): a frame for another shape dims what it would cut, guides sit inside it
        if (guides.isNotEmpty() || guideFrame != cz.krechler.bombocut.model.GuideFrame.off) {
            androidx.compose.foundation.Canvas(Modifier.onStage(stage).fillMaxSize()) {
                var ox = 0f; var oy = 0f; var gw = size.width; var gh = size.height
                guideFrame.rect(size.width.toDouble(), size.height.toDouble())?.let { r ->
                    ox = r[0].toFloat(); oy = r[1].toFloat(); gw = r[2].toFloat(); gh = r[3].toFloat()
                    val dim = Color.Black.copy(alpha = 0.55f)
                    drawRect(dim, size = androidx.compose.ui.geometry.Size(size.width, oy))
                    drawRect(dim, androidx.compose.ui.geometry.Offset(0f, oy + gh), androidx.compose.ui.geometry.Size(size.width, size.height - oy - gh))
                    drawRect(dim, androidx.compose.ui.geometry.Offset(0f, oy), androidx.compose.ui.geometry.Size(ox, gh))
                    drawRect(dim, androidx.compose.ui.geometry.Offset(ox + gw, oy), androidx.compose.ui.geometry.Size(size.width - ox - gw, gh))
                }
                // a dark line under each light one: they read on any picture (iOS FrameGuidesView)
                for ((color, width) in listOf(Color.Black.copy(alpha = 0.35f) to 2.5f, Color.White.copy(alpha = 0.75f) to 1f))
                    for (g in guides) for (l in g.lines(gw, gh)) {
                        drawLine(color, androidx.compose.ui.geometry.Offset(ox + l[0], oy + l[1]), androidx.compose.ui.geometry.Offset(ox + l[2], oy + l[3]),
                                 strokeWidth = width * density,
                                 pathEffect = if (g == cz.krechler.bombocut.model.FrameGuide.safeAreas) androidx.compose.ui.graphics.PathEffect.dashPathEffect(floatArrayOf(5 * density, 4 * density)) else null)
                    }
            }
        }
        // the app's covered areas darkened, the free area outlined (not in the export)
        if (safeZone != cz.krechler.bombocut.model.SafeZone.off) {
            androidx.compose.foundation.Canvas(Modifier.onStage(stage).fillMaxSize()) {
                val r = safeZone.rect(size.width.toDouble(), size.height.toDouble()) ?: return@Canvas
                val l = r[0].toFloat(); val t = r[1].toFloat(); val rr = r[2].toFloat(); val b = r[3].toFloat()
                val shade = Color.Black.copy(alpha = 0.45f)
                drawRect(shade, size = androidx.compose.ui.geometry.Size(size.width, t))
                drawRect(shade, androidx.compose.ui.geometry.Offset(0f, b), androidx.compose.ui.geometry.Size(size.width, size.height - b))
                drawRect(shade, androidx.compose.ui.geometry.Offset(0f, t), androidx.compose.ui.geometry.Size(l, b - t))
                drawRect(shade, androidx.compose.ui.geometry.Offset(rr, t), androidx.compose.ui.geometry.Size(size.width - rr, b - t))
                drawRect(if (danger) Color(0xFFFF453A) else Color.White.copy(alpha = 0.85f), androidx.compose.ui.geometry.Offset(l, t), androidx.compose.ui.geometry.Size(rr - l, b - t),
                    style = androidx.compose.ui.graphics.drawscope.Stroke(width = 2 * density,
                        pathEffect = androidx.compose.ui.graphics.PathEffect.dashPathEffect(floatArrayOf(10f, 8f))))
            }
        }
        marks?.let { m -> Box(Modifier.onStage(stage).fillMaxSize()) { m() } }
        if (TrimView.now != null) Box(Modifier.onStage(stage)) { TrimViewer(tall = h > w) }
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
