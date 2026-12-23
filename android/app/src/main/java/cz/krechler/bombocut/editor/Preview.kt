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
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import cz.krechler.bombocut.engine.LiveLayers
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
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
    /** The player was swapped for another while it played (a first transition added): the new one carries on. */
    internal var resume = false

    fun toggle() { val p = player ?: return; if (p.isPlaying) p.pause() else { if (p.playbackState == Player.STATE_ENDED) p.seekTo(0) else land(); p.play() } }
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
        runCatching { p.seekTo((t * 1000).toLong()) }
        // (one that never says it is there doesn't hold up the others)
        later.postDelayed({ jump() }, SLOW_JUMP + 10)
    }
    /** The player is where it was sent (or won't get there): on to where the finger is now. */
    internal fun arrived() { jumping = false; jump() }
    /** Before playing: from where the playhead is, not from the last jump that was done. */
    internal fun land() { val t = wanted ?: return; wanted = null; runCatching { player?.seekTo((t * 1000).toLong()) } }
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

@Composable
fun PreviewView(project: Project, state: PreviewState, modifier: Modifier = Modifier,
                safeZone: cz.krechler.bombocut.model.SafeZone = cz.krechler.bombocut.model.SafeZone.off,
                guides: Set<cz.krechler.bombocut.model.FrameGuide> = emptySet(),
                guideFrame: cz.krechler.bombocut.model.GuideFrame = cz.krechler.bombocut.model.GuideFrame.off,
                onTap: ((Double, Double) -> Unit)? = null,
                /** Lifting a finger dragged over the picture picks too (the eyedropper: iOS drags to pick). */
                dragPicks: Boolean = false,
                /** Track picking: a box dragged over the subject instead of a tap (fractions, left, top, right, bottom). */
                onBox: ((Double, Double, Double, Double) -> Unit)? = null,
                /** Tools drawn over the picture (AutoZoom frames, the mask outline, the tracked box), canvas-sized. */
                overlay: (@Composable () -> Unit)? = null,
                onDraw: ((List<Pair<Double, Double>>) -> Unit)? = null,
                /** Mask > Custom: the drawing is a brush stroke in this color (no closed shape, no frame). */
                brush: Color? = null,
                /** A change still under the finger (a slider): rebuilds wait a moment for the next one. */
                live: Boolean = false) {
    val context = LocalContext.current
    val surface = remember { SurfaceView(context) }
    val (w, h) = project.canvas.size(720)
    // the picture always has the canvas' own pixels, the system scales it to the view: a view that changed its size (the
    // Crop panel makes room for the handles) left the player drawing for the old size, shifted down
    DisposableEffect(w, h) { surface.holder.setFixedSize(w, h); onDispose {} }

    val graph = remember { cz.krechler.bombocut.engine.PreviewGraph.Factory() }
    // a player error (the media services restarted) builds a new player too: the old one can't run again
    DisposableEffect(state.rebuild) {
        val b = cz.krechler.bombocut.engine.AudioMix.apply(CompositionPlayer.Builder(context))
        b.setVideoGraphFactory(graph)
        // the next clip's decoder started ahead on a stand-in surface never came back to a graph with several inputs
        // (the rows work ahead of the screen instead, PreviewSteps.AHEAD)
        b.prewarming(false)
        val p = b.build()
        p.addListener(object : Player.Listener {
            override fun onIsPlayingChanged(isPlaying: Boolean) {
                state.playing = isPlaying
                val quality = cz.krechler.bombocut.engine.HeavyFX.setPlaying(isPlaying)
                if (isPlaying || p.playbackState != Player.STATE_READY) return
                // a phone that couldn't keep up stopped on an older picture: the one under the playhead
                val at = p.currentPosition
                if ((graph.shown ?: 0) / 1000 < at - 100) state.seek(at / 1000.0)
                // paused right after a heavy effect played lighter: the frame again at full quality (iOS HeavyFX)
                else if (quality) graph.redraw()
            }
            override fun onPlaybackStateChanged(playbackState: Int) {
                android.util.Log.i("Bombocut", "preview state $playbackState, player duration ${p.duration} ms, project ${state.length} s, at ${p.currentPosition} ms")
                if (playbackState == Player.STATE_READY || playbackState == Player.STATE_ENDED) state.arrived()
                if (playbackState == Player.STATE_ENDED) state.time = state.length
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
    // (layers and captions are read live by the Stage: changing them only redraws the frame)
    LaunchedEffect(project.clips, project.canvas, project.audio, project.background, project.stacks, project.autoMix, cz.krechler.bombocut.engine.CompositionBuilder.blends(project),
                    cz.krechler.bombocut.engine.SpeechCleanup.made, cz.krechler.bombocut.engine.SubjectMasks.made,
                    cz.krechler.bombocut.engine.KeyView.bypass, cz.krechler.bombocut.engine.KeyView.matte,
                    cz.krechler.bombocut.engine.KeyView.framing, cz.krechler.bombocut.engine.KeyView.cropping, state.rebuild) {
        // a slider under the finger: the next change cancels this one, so the picture follows at its own pace
        if (live) delay(60)
        // Speech: cleaned sounds still missing are made in the background (each one ready rebuilds this)
        cz.krechler.bombocut.engine.SpeechCleanup.process(project)
        // Mask: subject masks still missing are worked out the same way
        cz.krechler.bombocut.engine.SubjectMasks.process(project)
        // clips whose file is gone: their stand-in is made before the first build
        cz.krechler.bombocut.engine.MissingClip.prepare(context, project)
        val p = state.player ?: return@LaunchedEffect
        LiveLayers.project = project
        val comp = CompositionBuilder.build(project, w, h, livePreview = true) ?: return@LaunchedEffect
        state.length = project.duration
        state.error = null
        p.setComposition(comp, (state.time * 1000).toLong())
        p.prepare()
        if (state.resume) { state.resume = false; p.play() }
    }
    // leaving the app stops the playback, like on the iPhone
    val owner = androidx.lifecycle.compose.LocalLifecycleOwner.current
    DisposableEffect(owner) {
        val on = androidx.lifecycle.LifecycleEventObserver { _, e -> if (e == androidx.lifecycle.Lifecycle.Event.ON_STOP) state.player?.pause() }
        owner.lifecycle.addObserver(on)
        onDispose { owner.lifecycle.removeObserver(on) }
    }
    val shown = remember { arrayOf<Any?>(null) }
    LaunchedEffect(project.overlays, project.captionTracks) {
        LiveLayers.project = project
        // a video layer's Cut-out still to be worked out
        cz.krechler.bombocut.engine.SubjectMasks.process(project)
        // what of a video layer the composition holds: its footage, time, speed and sound (the rest is drawn live)
        val key = project.overlays.filter { it.kind.isVideo && !it.isOff }.map { listOf(it.id, it.kind, it.start, it.duration, it.speed, it.curveRetime?.segs, it.volume, it.shownFXs.firstNotNullOfOrNull { f -> f.steps }) }
        // the first time is the editor opening: the rebuild above takes care of it
        if (shown[0] == null) { shown[0] = key; return@LaunchedEffect }
        val videosChanged = shown[0] != key
        shown[0] = key
        val p = state.player ?: return@LaunchedEffect
        // paused: the frame on the screen is drawn again with the layers as they are now
        if (!videosChanged && graph.redraw()) return@LaunchedEffect
        // playing: layers are read live, but a video layer's sound and speed are baked into the composition, so a
        // change there (Apply to while it plays) builds it again
        if (p.isPlaying && !videosChanged) return@LaunchedEffect
        delay(if (live) 80 else 250)
        val comp = CompositionBuilder.build(project, w, h, livePreview = true) ?: return@LaunchedEffect
        p.setComposition(comp, (state.time * 1000).toLong())
        p.prepare()
    }
    LaunchedEffect(Unit) {
        while (true) {
            state.player?.let { if (it.isPlaying) state.time = minOf(it.currentPosition / 1000.0, state.length) }
            delay(33)
        }
    }
    Box(modifier.background(Color.Black), contentAlignment = Alignment.Center) {
        AndroidView({ surface }, Modifier.aspectRatio(w.toFloat() / h).fillMaxSize())
        // composition guides (never exported): a frame for another shape dims what it would cut, guides sit inside it
        if (guides.isNotEmpty() || guideFrame != cz.krechler.bombocut.model.GuideFrame.off) {
            androidx.compose.foundation.Canvas(Modifier.aspectRatio(w.toFloat() / h).fillMaxSize()) {
                var ox = 0f; var oy = 0f; var gw = size.width; var gh = size.height
                guideFrame.rect(size.width.toDouble(), size.height.toDouble())?.let { r ->
                    ox = r[0].toFloat(); oy = r[1].toFloat(); gw = r[2].toFloat(); gh = r[3].toFloat()
                    val dim = Color.Black.copy(alpha = 0.55f)
                    drawRect(dim, size = androidx.compose.ui.geometry.Size(size.width, oy))
                    drawRect(dim, androidx.compose.ui.geometry.Offset(0f, oy + gh), androidx.compose.ui.geometry.Size(size.width, size.height - oy - gh))
                    drawRect(dim, androidx.compose.ui.geometry.Offset(0f, oy), androidx.compose.ui.geometry.Size(ox, gh))
                    drawRect(dim, androidx.compose.ui.geometry.Offset(ox + gw, oy), androidx.compose.ui.geometry.Size(size.width - ox - gw, gh))
                }
                for (g in guides) for (l in g.lines(gw, gh)) {
                    drawLine(Color.White.copy(alpha = 0.7f), androidx.compose.ui.geometry.Offset(ox + l[0], oy + l[1]),
                             androidx.compose.ui.geometry.Offset(ox + l[2], oy + l[3]), strokeWidth = density)
                }
            }
        }
        // the app's covered areas darkened, the free area outlined (not in the export)
        if (safeZone != cz.krechler.bombocut.model.SafeZone.off) {
            androidx.compose.foundation.Canvas(Modifier.aspectRatio(w.toFloat() / h).fillMaxSize()) {
                val r = safeZone.rect(size.width.toDouble(), size.height.toDouble()) ?: return@Canvas
                val l = r[0].toFloat(); val t = r[1].toFloat(); val rr = r[2].toFloat(); val b = r[3].toFloat()
                val shade = Color.Black.copy(alpha = 0.45f)
                drawRect(shade, size = androidx.compose.ui.geometry.Size(size.width, t))
                drawRect(shade, androidx.compose.ui.geometry.Offset(0f, b), androidx.compose.ui.geometry.Size(size.width, size.height - b))
                drawRect(shade, androidx.compose.ui.geometry.Offset(0f, t), androidx.compose.ui.geometry.Size(l, b - t))
                drawRect(shade, androidx.compose.ui.geometry.Offset(rr, t), androidx.compose.ui.geometry.Size(size.width - rr, b - t))
                drawRect(Color.White.copy(alpha = 0.85f), androidx.compose.ui.geometry.Offset(l, t), androidx.compose.ui.geometry.Size(rr - l, b - t),
                    style = androidx.compose.ui.graphics.drawscope.Stroke(width = 2 * density,
                        pathEffect = androidx.compose.ui.graphics.PathEffect.dashPathEffect(floatArrayOf(10f, 8f))))
            }
        }
        // drawing a shape on the picture (Crop: Curve): the line follows the finger, lifting it closes the shape
        if (onDraw != null) {
            val line = remember { androidx.compose.runtime.mutableStateListOf<androidx.compose.ui.geometry.Offset>() }
            androidx.compose.foundation.Canvas(Modifier.aspectRatio(w.toFloat() / h).fillMaxSize()
                .border(if (brush == null) 2.dp else 0.dp, cz.krechler.bombocut.app.Theme.accent)
                .pointerInput(onDraw) {
                    detectDragGestures(
                        onDragStart = { o -> line.clear(); line.add(o) },
                        onDrag = { ch, _ -> line.add(ch.position) },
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
        overlay?.let { tools -> Box(Modifier.aspectRatio(w.toFloat() / h).fillMaxSize()) { tools() } }
        // picking a spot on the picture (Track): a lime outline, the tap as fractions of the picture (0..1, top left);
        // a box can be dragged over the subject instead (iOS: tap or box it)
        if (onTap != null) {
            var box by remember { mutableStateOf<Pair<androidx.compose.ui.geometry.Offset, androidx.compose.ui.geometry.Offset>?>(null) }
            androidx.compose.foundation.Canvas(Modifier.aspectRatio(w.toFloat() / h).fillMaxSize()
                .border(2.dp, cz.krechler.bombocut.app.Theme.accent)
                .pointerInput(onTap) {
                    detectTapGestures { o -> onTap((o.x / size.width).toDouble().coerceIn(0.0, 1.0), (o.y / size.height).toDouble().coerceIn(0.0, 1.0)) }
                }
                .pointerInput(onTap, dragPicks, onBox) {
                    if (!dragPicks && onBox == null) return@pointerInput
                    var from = androidx.compose.ui.geometry.Offset.Zero
                    var at = androidx.compose.ui.geometry.Offset.Zero
                    fun fx(v: Float) = (v / size.width).toDouble().coerceIn(0.0, 1.0)
                    fun fy(v: Float) = (v / size.height).toDouble().coerceIn(0.0, 1.0)
                    detectDragGestures(onDragStart = { from = it; at = it; if (!dragPicks) box = from to at },
                        onDrag = { ch, _ -> at = ch.position; if (!dragPicks) box = from to at },
                        onDragCancel = { box = null },
                        onDragEnd = {
                            box = null
                            if (dragPicks || onBox == null) onTap(fx(at.x), fy(at.y))
                            else onBox(fx(minOf(from.x, at.x)), fy(minOf(from.y, at.y)), fx(maxOf(from.x, at.x)), fy(maxOf(from.y, at.y)))
                        })
                }) {
                box?.let { (a, b) ->
                    drawRect(cz.krechler.bombocut.app.Theme.accent, androidx.compose.ui.geometry.Offset(minOf(a.x, b.x), minOf(a.y, b.y)),
                             androidx.compose.ui.geometry.Size(kotlin.math.abs(b.x - a.x), kotlin.math.abs(b.y - a.y)),
                             style = androidx.compose.ui.graphics.drawscope.Stroke(width = 2.5f * density))
                }
            }
        }
    }
}
