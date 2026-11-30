// Stand-in for Bombocut/Editor/Preview.swift: the project playing through Media3's CompositionPlayer.
@file:OptIn(androidx.media3.common.util.UnstableApi::class, androidx.media3.common.util.ExperimentalApi::class)
package cz.krechler.bombocut.editor

import android.view.SurfaceView
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import cz.krechler.bombocut.engine.LiveEdit
import cz.krechler.bombocut.engine.LiveLayers
import cz.krechler.bombocut.engine.LayerCompositor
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

    fun toggle() { val p = player ?: return; if (p.isPlaying) p.pause() else { if (p.playbackState == Player.STATE_ENDED) p.seekTo(0); p.play() } }
    fun seek(t: Double) { player?.seekTo((t * 1000).toLong()); time = t }
}

@Composable
fun PreviewView(project: Project, state: PreviewState, modifier: Modifier = Modifier, touch: (@Composable () -> Unit)? = null) {
    val context = LocalContext.current
    // Settings > Playback > Battery saver (or a hot phone, Battery Saver mode): 720p, else 1080p (iOS PowerSaver)
    val shortSide = remember { cz.krechler.bombocut.engine.PowerSaver.previewShortSide() }
    val (w, h) = project.canvas.size(shortSide)
    // a new surface for each canvas shape, its buffer the canvas' own size: a resized surface kept drawing the
    // picture into its old shape (Aspect 1:1 on a 9:16 project showed only the left part of the square)
    val surface = remember(w, h) { SurfaceView(context).apply { holder.setFixedSize(w, h) } }

    // transitions are two rolls blended by the compositor: that player needs the multiple-input video graph
    val blends = CompositionBuilder.blends(project)
    // a new player when the old one got stuck (see the watch below)
    var generation by remember { mutableStateOf(0) }
    DisposableEffect(blends, generation) {
        val b = CompositionPlayer.Builder(context)
        if (blends) b.setVideoGraphFactory(androidx.media3.effect.MultipleInputVideoGraph.Factory())
        val p = b.build()
        p.addListener(object : Player.Listener {
            override fun onIsPlayingChanged(isPlaying: Boolean) { state.playing = isPlaying }
            override fun onPlaybackStateChanged(playbackState: Int) {
                android.util.Log.i("Bombocut", "preview state $playbackState, player duration ${p.duration} ms, project ${state.length} s, at ${p.currentPosition} ms")
                if (playbackState == Player.STATE_ENDED) state.time = state.length
                if (playbackState == Player.STATE_READY && state.player === p) state.error = null
            }
            override fun onPlayerError(error: androidx.media3.common.PlaybackException) {
                android.util.Log.e("Bombocut", "preview error ${error.errorCodeName}", error)
                // a player being let go (a stuck one replaced) can time out releasing: not the user's business
                if (state.player !== p) return
                // an inner player timing out while it's let go (a new composition): a fresh player takes over
                if (error.errorCode == androidx.media3.common.PlaybackException.ERROR_CODE_TIMEOUT) { generation++; return }
                state.error = error.message
            }
        })
        p.setVideoSurfaceView(surface)
        state.player = p
        onDispose { state.player = null; p.release() }
    }
    // a new canvas shape brings a new surface: the player moves to it
    DisposableEffect(surface) {
        val p = state.player
        p?.setVideoSurfaceView(surface)
        onDispose { p?.clearVideoSurfaceView(surface) }
    }
    // when the preview was last built (a slider drag builds it again a few times a second, not on every move)
    val built = remember { longArrayOf(0L) }
    // rebuilt when the timing or the shape changes (like iOS `rebuild()`)
    // (texts and captions are read live by the text layer: changing them only redraws the frame)
    // (and when a cleaned speech sound is ready: it plays instead of the file's own sound)
    LaunchedEffect(project.clips, project.canvas, project.background, project.audio, project.stacks.map { it.copy(open = false) }, LayerCompositor.needed(project), blends,
                   cz.krechler.bombocut.engine.SpeechCleanup.made, generation, LiveEdit.settled) {
        // a slider being dragged (LiveEdit): built again at most every LIVE_MS, the newest values win
        if (LiveEdit.dragging) delay(liveWait(built))
        val p = state.player ?: return@LaunchedEffect
        LiveLayers.project = project
        built[0] = android.os.SystemClock.elapsedRealtime()
        val comp = CompositionBuilder.build(project, w, h, livePreview = true) ?: return@LaunchedEffect
        android.util.Log.i("Bombocut", "preview rebuild: ${project.clips.size} clips, canvas ${w}x$h, at ${state.time} s")
        state.length = project.duration
        p.setComposition(comp, (state.time * 1000).toLong())
        p.prepare()
    }
    val shown = remember { arrayOf<Any?>(null) }
    LaunchedEffect(project.overlays, project.captionTracks) {
        LiveLayers.project = project
        val key = project.overlays to project.captionTracks
        // the first time is the editor opening: the rebuild above takes care of it
        if (shown[0] == null) { shown[0] = key; return@LaunchedEffect }
        shown[0] = key
        // paused: a seek doesn't draw the paused frame again, so the composition is set again once typing pauses
        val p = state.player ?: return@LaunchedEffect
        if (p.isPlaying) return@LaunchedEffect
        delay(if (LiveEdit.dragging) liveWait(built) else 250)
        built[0] = android.os.SystemClock.elapsedRealtime()
        val comp = CompositionBuilder.build(project, w, h, livePreview = true) ?: return@LaunchedEffect
        p.setComposition(comp, (state.time * 1000).toLong())
        p.prepare()
    }
    // The watch: a paused player with more than one sequence (a layer, a sound, a transition) sometimes stays
    // buffering for good after a seek or a new composition, so the paused frame never comes (seen on the emulator,
    // Media3 1.11). A fresh player at the same moment gets ready, so after a while a stuck one is replaced. A first
    // load is given longer (the emulator takes up to 8 s).
    LaunchedEffect(Unit) {
        var watched: Any? = null
        var readyOnce = false
        var since = 0L
        while (true) {
            val p = state.player
            p?.let { if (it.isPlaying) state.time = minOf(it.currentPosition / 1000.0, state.length) }
            if (p !== watched) { watched = p; readyOnce = false; since = 0L }
            if (p != null) {
                if (p.playbackState == Player.STATE_READY) { readyOnce = true; since = 0L }
                else if (p.playbackState == Player.STATE_BUFFERING && !p.playWhenReady) {
                    val now = android.os.SystemClock.elapsedRealtime()
                    if (since == 0L) since = now
                    else if (now - since > (if (readyOnce) 2_500L else 15_000L)) {
                        android.util.Log.w("Bombocut", "preview stuck buffering at ${state.time} s: a new player")
                        since = 0L
                        generation++
                    }
                } else since = 0L
            }
            delay(33)
        }
    }
    Box(modifier.background(Color.Black), contentAlignment = Alignment.Center) {
        // the picture and the fingers' layer share the canvas' shape
        Box(Modifier.aspectRatio(w.toFloat() / h).fillMaxSize()) {
            androidx.compose.runtime.key(surface) { AndroidView({ surface }, Modifier.fillMaxSize()) }
            touch?.invoke()
        }
    }
}

/** How long a slider drag waits before the preview is built again: LIVE_MS after the last time (the newest wins). */
private const val LIVE_MS = 200L
private fun liveWait(built: LongArray): Long = maxOf(0L, built[0] + LIVE_MS - android.os.SystemClock.elapsedRealtime())
