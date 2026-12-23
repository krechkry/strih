// Slip (iOS startSlip / slipDrag / finishSlip): the footage slides inside the clip, sound or video layer, same place, same
// length, with a finger anywhere on the timeline. A bar with a cross and a check stands where the tools are.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.followFootage
import java.util.UUID

/** What slips: `dragFrom` is its in point where the current drag began. */
data class SlipState(val id: UUID, val dragFrom: Double, val kind: Kind, val atLimit: Boolean = false) {
    enum class Kind { clip, sound, layer }
}

/** Slip the picked sound, video layer or clip; false when it plays all of its file. */
fun EditorModel.startSlip(): Boolean {
    if (locked || slip != null || !canSlip) return false
    val (id, at, kind) = selectedAudio?.let { Triple(it.id, it.inPoint, SlipState.Kind.sound) }
        ?: selectedOverlay?.let { o -> (o.kind as? OverlayKind.Video)?.let { Triple(o.id, it.inPoint, SlipState.Kind.layer) } }
        ?: selectedIndex?.let { project.clips[it] }?.let { Triple(it.id, it.inPoint, SlipState.Kind.clip) } ?: return false
    pauseAsk += 1
    quickMenu = null
    slipSnapshot = project
    slip = SlipState(id, at, kind)
    showSlip(0.0)
    return true
}

private const val lastFrame = 0.04

/** The first and the last frame of the part that plays, for the preview. */
private fun EditorModel.showSlip(delta: Double) {
    val st = slip ?: return
    trimView = when (st.kind) {
        SlipState.Kind.sound -> null
        SlipState.Kind.clip -> project.clips.firstOrNull { it.id == st.id }?.let { c ->
            TrimView(false, EdgeFrame(c.mediaFile, c.inPoint), EdgeFrame(c.mediaFile, maxOf(c.inPoint, c.outPoint - lastFrame)), slip = true, delta = delta)
        }
        SlipState.Kind.layer -> project.overlays.firstOrNull { it.id == st.id }?.let { o ->
            val v = o.kind as? OverlayKind.Video ?: return@let null
            TrimView(false, EdgeFrame(v.file, v.inPoint), EdgeFrame(v.file, maxOf(v.inPoint, v.inPoint + o.duration * o.speed - lastFrame)), slip = true, delta = delta)
        }
    }
}

/** The finger went `dt` seconds along the timeline since this drag began (left brings later footage in, like pulling the
 *  film through); `done`: the finger is up. */
fun EditorModel.slipDrag(dt: Double, done: Boolean) {
    val st = slip ?: return
    val s = slipSnapshot ?: return
    // the start of the part that plays, kept inside the file; the finger knocks once at either end of it
    fun slide(rate: Double, most: Double): Double {
        val want = st.dragFrom - dt * rate
        val limit = want < 0 || want > most
        if (limit && !st.atLimit) tick(Tick.rigid)
        val at = want.coerceIn(0.0, maxOf(0.0, most))
        slip = st.copy(atLimit = limit, dragFrom = if (done) at else st.dragFrom)
        return at
    }
    when (st.kind) {
        SlipState.Kind.clip -> {
            val c0 = s.clips.firstOrNull { it.id == st.id } ?: return
            val at = slide((c0.outPoint - c0.inPoint) / maxOf(c0.duration, 1e-6), c0.sourceDuration - (c0.outPoint - c0.inPoint))
            project = project.copy(clips = project.clips.map { if (it.id == st.id) c0.slipped(at) else it })
            showSlip(at - c0.inPoint)
        }
        SlipState.Kind.sound -> {
            val a0 = s.audio.firstOrNull { it.id == st.id } ?: return
            val at = slide(a0.speed, a0.sourceDuration - a0.duration * a0.speed)
            project = project.copy(audio = project.audio.map { if (it.id == st.id) it.copy(inPoint = at) else it })
        }
        SlipState.Kind.layer -> {
            val o0 = s.overlays.firstOrNull { it.id == st.id } ?: return
            val v = o0.kind as? OverlayKind.Video ?: return
            val at = slide(o0.speed, slipRoom(o0))
            project = project.copy(overlays = project.overlays.map { if (it.id == st.id) it.slippedTo(at) else it })
            showSlip(at - v.inPoint)
        }
    }
}

/** The clip playing the same length from source second `at`; its keyframes stay where they are in the clip. */
fun Clip.slipped(at: Double): Clip {
    val shift = at - inPoint
    val c = copy(inPoint = at, outPoint = at + (outPoint - inPoint), keyframes = keyframes.map { it.copy(t = it.t + shift) })
    return if (hasCurve && sticksCurve) c.copy(speedCurve = c.stuckCurve(this)) else c
}

private fun Overlay.slippedTo(at: Double): Overlay = (kind as? OverlayKind.Video)?.let { copy(kind = it.copy(inPoint = at)) } ?: this

/** The check keeps the new part (captions and layers on it follow the footage), the cross puts it back. One undo step. */
fun EditorModel.finishSlip(apply: Boolean) {
    val s = slipSnapshot ?: return
    slip = null
    slipSnapshot = null
    trimView = null
    if (!apply || s == project) { project = s; return }
    pushUndo(s)
    if (s.clips != project.clips) project = project.followFootage(s)
    commit()
}

private val EditorModel.slipHint: String
    get() = when (slip?.kind) {
        SlipState.Kind.sound -> "Drag the sound to pick the part that plays"
        SlipState.Kind.layer -> "Drag the layer to pick the part that plays"
        else -> "Drag the clip to pick the part that plays"
    }

@Composable
fun SlipBar(model: EditorModel) {
    Row(Modifier.fillMaxWidth().height(76.dp).padding(horizontal = 12.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Box(Modifier.size(44.dp).background(Theme.panel2, CircleShape).clickable { model.finishSlip(false) }, contentAlignment = Alignment.Center) {
            Icon(Icons.Filled.Close, loc("Cancel"), tint = Color.White)
        }
        Text(loc(model.slipHint), color = Theme.muted, fontSize = 13.sp, lineHeight = 16.sp, fontWeight = FontWeight.SemiBold,
             textAlign = TextAlign.Center, maxLines = 2, modifier = Modifier.weight(1f))
        Box(Modifier.size(44.dp).background(Theme.accent, CircleShape).clickable { model.finishSlip(true) }, contentAlignment = Alignment.Center) {
            Icon(Icons.Filled.Check, loc("Done"), tint = Color.Black)
        }
    }
}
