// iOS 1.4 (docs/tracks.md): a video in an upper track does what a clip does. Ported from EditorModel.swift:
// moveOverlayToMainTrack / moveClipToLayer / canMoveToMainTrack, fitOverlay / fitAllOverlays / resetOverlayTransform,
// reverseOverlay, freezeOverlay, Sound from video for a layer. The math is in model/LayerEdits.kt (LayerEdits,
// LayerFreeze) and model/Overlay.kt (reversing, keyHere, changingEffects). Each edit is one undo step.
package cz.krechler.bombocut.editor

import android.content.Context
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.engine.Reverser
import cz.krechler.bombocut.engine.StillMaker
import cz.krechler.bombocut.model.ClipTransform
import cz.krechler.bombocut.model.LayerEdits
import cz.krechler.bombocut.model.LayerFreeze
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Paths
import cz.krechler.bombocut.model.reverseSpan
import cz.krechler.bombocut.model.reversing
import cz.krechler.bombocut.model.unreversed
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.util.UUID

// MARK: Between the tracks

/** The picked layer can go down into the main track: a video, not part of a Stack. */
val EditorModel.canMoveToMainTrack: Boolean
    get() {
        val o = selectedOverlay ?: return false
        return o.kind is OverlayKind.Video && project.stackOfLayer(o.id) == null
    }

/** The picked video layer goes down into the main track, at the cut nearest to where it starts. */
fun EditorModel.moveOverlayToMainTrack() {
    val id = selectedOverlayID ?: return
    var made: UUID? = null
    mutate { p -> LayerEdits.toMainTrack(p, id)?.let { (q, c) -> made = c; q } ?: p }
    made?.let { selectedOverlayID = null; selectedClipID = it }
}

/** The picked clip goes up into a layer right where it is; the clips after it close the gap. */
fun EditorModel.moveClipToLayer() {
    val id = selectedClipID ?: return
    var made: UUID? = null
    mutate { p -> LayerEdits.toLayer(p, id)?.let { (q, o) -> made = o; q } ?: p }
    made?.let { selectedClipID = null; selectedOverlayID = it }
}

// MARK: Fill, Fit, Reset

/** A picture or video fills (or fits whole in) the frame, centered and upright, at the playhead (its keyframe there). */
fun EditorModel.fitOverlay(fill: Boolean, scrub: (Double) -> Unit) {
    val o = selectedOverlay?.takeIf { it.isMedia } ?: return
    if (currentTime < o.start || currentTime >= o.end) scrub(o.start + 0.01)
    val now = currentTime
    val t = LayerEdits.fitTransform(o, fill, project.canvas.aspect)
    changeOverlay(o.id) { it.changePose(now) { _, op -> t to op } }
}

/** Fill or Fit for every picture and video in the upper tracks at once. */
fun EditorModel.fitAllOverlays(fill: Boolean) {
    val a = project.canvas.aspect
    mutate { p ->
        p.copy(overlays = p.overlays.map { o ->
            if (!o.isMedia) o else {
                val t = LayerEdits.fitTransform(o, fill, a)
                o.copy(transform = t, keys = o.keys.map { it.copy(transform = t) })
            }
        })
    }
}

/** Back to where it was added: centered, upright, at its starting size. */
fun EditorModel.resetOverlayTransform() {
    val o = selectedOverlay ?: return
    val now = currentTime
    changeOverlay(o.id) { it.changePose(now) { _, op -> ClipTransform() to op } }
}

// MARK: Reverse

/** The picked video layer plays backwards (its speed curve too), or forwards again: the same reversed copy as a clip's. */
fun EditorModel.reverseOverlay() {
    val o = selectedOverlay ?: return
    val v = o.kind as? OverlayKind.Video ?: return
    if (ReverseJob.progress != null || locked) return
    if (o.reversed != null) { changeOverlay(o.id) { it.unreversed() }; return }
    val (from, to) = o.reverseSpan ?: return
    ReverseJob.error = null
    ReverseJob.progress = 0.0
    ReverseJob.job = Freezing.scope.launch {
        try {
            val out = Reverser.reverse(Paths.mediaFile(v.file), from, to) { f ->
                Freezing.scope.launch { if (ReverseJob.progress != null) ReverseJob.progress = f }
            }
            val length = Reverser.length(out) ?: (to - from)
            if (project.overlays.none { it.id == o.id }) { out.delete(); return@launch }
            changeOverlay(o.id) { it.reversing(out.name, length) }
        } catch (e: kotlinx.coroutines.CancellationException) {
        } catch (e: Exception) {
            ReverseJob.error = e.message
        } finally {
            ReverseJob.progress = null
            ReverseJob.job = null
        }
    }
}

// MARK: Freeze

/**
 * The frame under the playhead held for 2 seconds as a picture in the same row, looking just like the video,
 * between its two halves; the rest of that row moves on by the held time.
 */
fun EditorModel.freezeOverlay() {
    if (locked || Freezing.busy) return
    val o = selectedOverlay ?: return
    val v = o.kind as? OverlayKind.Video ?: return
    val t = currentTime.coerceIn(o.start, o.end - 0.001)
    val cut = Math.round(t * 30) / 30.0
    val src = o.sourceTime(t)
    Freezing.busy = true
    Freezing.scope.launch {
        try {
            val frame = StillMaker.frame(Paths.mediaFile(v.file), src) ?: return@launch
            val name = "freeze-" + UUID.randomUUID().toString().uppercase() + ".jpg"
            val ok = withContext(Dispatchers.IO) {
                Paths.ensure()
                runCatching { File(Paths.media, name).outputStream().use { frame.compress(android.graphics.Bitmap.CompressFormat.JPEG, 95, it) } }.getOrDefault(false)
            }
            val cur = project.overlays.firstOrNull { it.id == o.id }
            if (!ok || cur == null) return@launch
            val still = LayerFreeze.still(cur, t, cut, name)
            mutate { p -> LayerFreeze.place(p, cur.id, cut, still, overlayHalves(cur, cut)) }
            selectedOverlayID = still.id
        } catch (e: Exception) {
            android.util.Log.w("Bombocut", "layer freeze failed", e)
        } finally {
            Freezing.busy = false
        }
    }
}

// MARK: Sound from video

/** The picked video layer's sound into a sound row where the layer starts; the layer goes quiet (iOS 1.4). */
suspend fun EditorModel.extractLayerAudio(): Boolean {
    val o = selectedOverlay ?: return false
    val v = o.kind as? OverlayKind.Video ?: return false
    layerUi.note = null
    if (o.isCurved) { layerUi.note = loc("Sound from video doesn't work on clips with a speed curve yet."); return false }
    layerUi.extracting = true
    val heard = try {
        withContext(Dispatchers.IO) { SoundImport.length(Paths.mediaFile(v.file)) != null }
    } finally { layerUi.extracting = false }
    if (!heard) { layerUi.note = loc("This video has no sound."); return false }
    val cur = project.overlays.firstOrNull { it.id == o.id } ?: return false
    // the layer as a clip with the same timing gives the same sound item a clip would
    val c = LayerEdits.clipFromOverlay(cur, project.canvas.aspect) ?: return false
    val a = LayerEdits.soundFromClip(c, cur.start, loc("Clip sound")) ?: return false
    mutate { p -> p.copy(audio = p.audio + a, overlays = p.overlays.map { if (it.id == cur.id) it.copy(volume = 0.0) else it }) }
    selectAudio(a.id)
    return true
}
