// Fingers on the preview (iOS TouchSurface + EditorModel transformBegan / Changed / Ended and tapTitle): what is
// picked in the timeline moves, scales and turns with the fingers (a layer, the captions, or the clip under the
// playhead); a dashed outline shows where it is. A tap on the picked text opens its panel, any other tap plays /
// pauses. Nothing moves without being picked first (Krystof's rule on iOS).
package cz.krechler.bombocut.editor

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculateCentroid
import androidx.compose.foundation.gestures.calculatePan
import androidx.compose.foundation.gestures.calculateRotation
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChanged
import androidx.compose.ui.platform.LocalDensity
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.engine.TextRenderer
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipTransform
import cz.krechler.bombocut.model.Affine
import cz.krechler.bombocut.model.moved
import cz.krechler.bombocut.model.around
import cz.krechler.bombocut.model.scale
import cz.krechler.bombocut.model.snapped
import cz.krechler.bombocut.model.withTransformAt
import cz.krechler.bombocut.model.OverlayKind
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.roundToInt
import kotlin.math.sin

/** What the fingers move and where it is: center, size before scale (view pixels), the placement. */
private class Grab(val kind: Kind, val t0: ClipTransform, val bw: Double, val bh: Double) {
    enum class Kind { Layer, Captions, Clip }
    var g = Affine()
}

@Composable
fun PreviewTouch(model: EditorModel, preview: PreviewState, openText: () -> Unit) {
    val dens = LocalDensity.current
    val (cw, ch) = model.project.canvas.size(720)
    // the clip's placement while the fingers move it (committed when they lift, so the player isn't rebuilt per move)
    var liveClip by remember { mutableStateOf<Pair<java.util.UUID, ClipTransform>?>(null) }
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val vw = constraints.maxWidth.toDouble()
        val vh = constraints.maxHeight.toDouble()
        val k = vw / cw   // canvas pixels -> view pixels
        val near = 7.0 * dens.density

        /** The picked thing's box now: center, size before scale, placement (view pixels). */
        fun box(): Triple<Grab.Kind, Pair<Double, Double>, ClipTransform>? {
            val p = model.project
            val now = model.currentTime
            model.selectedOverlay?.let { o ->
                if (now < o.start - 0.01 || now >= o.end + 0.01 || o.isAdjustment) return null
                val size = when (val kd = o.kind) {
                    is OverlayKind.Text -> TextRenderer.render(kd.text, o.style, cw, ch, true)?.let { it.width * k to it.height * k } ?: return null
                    else -> o.baseFraction(p.canvas.aspect).let { (fw, fh) -> fw * vw to fh * vh }
                }
                return Triple(Grab.Kind.Layer, size, o.pose(now).first)
            }
            model.selectedCue?.let { (track, _) ->
                val caps = p.captionTracks.getOrNull(track) ?: return null
                val cue = caps.cue(now) ?: model.selectedCueLine ?: return null
                val st = caps.style
                val b = TextRenderer.render(cue.text, st, cw, ch, false) ?: return null
                // captions keep their middle at (x, y-from-top): as a transform from the canvas middle
                return Triple(Grab.Kind.Captions, b.width * k to b.height * k,
                              ClipTransform(x = st.x, y = st.y - 0.5, rotation = st.rotation))
            }
            val i = model.selectedIndex ?: return null
            val start = p.clipStarts[i]
            val c = p.clips[i]
            if (now < start - 0.001 || now > start + c.duration + 0.001) return null
            val (fw, fh) = c.baseFraction(p.canvas.aspect)
            val src = c.retime.source(now - start)
            val t = liveClip?.takeIf { it.first == c.id }?.second ?: c.look(src).transform
            return Triple(Grab.Kind.Clip, fw * vw to fh * vh, t)
        }

        var grab by remember { mutableStateOf<Grab?>(null) }

        fun began(): Boolean {
            val (kind, size, t) = box() ?: return false
            preview.player?.pause()
            grab = Grab(kind, t, size.first, size.second)
            if (kind != Grab.Kind.Clip) model.laneDragBegan()
            return true
        }

        fun changed(inc: Affine) {
            val gr = grab ?: return
            gr.g = gr.g.then(inc)
            val now = model.currentTime
            when (gr.kind) {
                Grab.Kind.Layer -> {
                    val id = model.selectedOverlayID ?: return
                    val t = gr.t0.moved(gr.g, gr.bw, gr.bh, vw, vh).snapped(vw, vh, near, listOf(1.0))
                    model.laneDragChanged { p -> p.copy(overlays = p.overlays.map { if (it.id == id) it.changePose(now) { _, op -> t to op } else it }) }
                }
                Grab.Kind.Captions -> {
                    val track = model.selectedCue?.first ?: return
                    val t = gr.t0.moved(gr.g, gr.bw, gr.bh, vw, vh).snapped(vw, vh, near, emptyList())
                    val grow = gr.g.scale
                    model.laneDragChanged { p ->
                        val tracks = p.captionTracks.toMutableList()
                        val caps = tracks.getOrNull(track) ?: return@laneDragChanged p
                        val st0 = caps.style
                        tracks[track] = caps.copy(style = st0.copy(x = t.x, y = t.y + 0.5, rotation = t.rotation,
                                                                    size = (st0.size * grow).coerceIn(0.02, 0.3)))
                        p.copy(captionTracks = tracks)
                    }
                }
                Grab.Kind.Clip -> {
                    val c = model.selectedIndex?.let { model.project.clips[it] } ?: return
                    val other = Clip.baseFraction(c.aspect ?: model.project.canvas.aspect, !c.fill, model.project.canvas.aspect)
                    val fill = other.first / maxOf(gr.bw / vw, 1e-6)
                    liveClip = c.id to gr.t0.moved(gr.g, gr.bw, gr.bh, vw, vh).snapped(vw, vh, near, listOf(1.0, fill))
                }
            }
        }

        fun ended() {
            val gr = grab ?: return
            grab = null
            if (gr.kind != Grab.Kind.Clip) { model.laneDragEnded(); return }
            val (id, t) = liveClip ?: return
            liveClip = null
            val i = model.project.clips.indexOfFirst { it.id == id }.takeIf { it >= 0 } ?: return
            val src = model.project.clips[i].retime.source(model.currentTime - model.project.clipStarts[i])
            model.mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[i] = it[i].withTransformAt(src, t) }) }
        }

        Box(
            Modifier.fillMaxSize()
                .pointerInput(cw, ch, vw, vh) {
                    detectTapGestures { pos ->
                        // the picked text, tapped: its panel; anything else plays / pauses
                        val b = box()
                        val o = model.selectedOverlay
                        if (b != null && o?.isText == true && inside(pos, b, vw, vh)) { preview.player?.pause(); openText() }
                        else preview.toggle()
                    }
                }
                .pointerInput(cw, ch, vw, vh) {
                    awaitEachGesture {
                        awaitFirstDown(requireUnconsumed = false)
                        var started = false
                        var travel = 0.0
                        do {
                            val ev = awaitPointerEvent()
                            if (ev.changes.any { it.isConsumed }) break
                            val pan = ev.calculatePan()
                            val zoom = ev.calculateZoom()
                            val rot = ev.calculateRotation()
                            val c = ev.calculateCentroid(useCurrent = false)
                            if (!started) {
                                travel += hypot(pan.x.toDouble(), pan.y.toDouble())
                                val pinch = abs(zoom - 1f) > 0.02f || abs(rot) > 2f
                                if (travel > viewConfiguration.touchSlop || pinch) {
                                    started = began()
                                    if (!started) break
                                }
                            }
                            if (started && c != Offset.Unspecified) {
                                changed(Affine.around(c.x.toDouble(), c.y.toDouble(), zoom.toDouble(), Math.toRadians(rot.toDouble()),
                                                     pan.x.toDouble(), pan.y.toDouble()))
                                ev.changes.forEach { if (it.positionChanged()) it.consume() }
                            }
                        } while (ev.changes.any { it.pressed })
                        if (started) ended()
                    }
                }
        ) {
            // the dashed outline of what the fingers would move
            val b = box()
            if (b != null) Canvas(Modifier.fillMaxSize()) {
                val (_, size, t) = b
                val corners = corners(size.first, size.second, t, vw, vh)
                val path = Path().apply {
                    moveTo(corners[0].x, corners[0].y)
                    for (q in corners.drop(1)) lineTo(q.x, q.y)
                    close()
                }
                drawPath(path, Theme.accent.copy(alpha = 0.9f),
                         style = Stroke(width = 1.5f * density, pathEffect = PathEffect.dashPathEffect(floatArrayOf(10f, 8f))))
                drawPath(path, Color.Black.copy(alpha = 0.25f), style = Stroke(width = 0.5f * density))
            }
        }
    }
}

/** The four corners of a `bw` x `bh` box (view pixels, before scale) placed by t on a `w` x `h` view. */
private fun corners(bw: Double, bh: Double, t: ClipTransform, w: Double, h: Double): List<Offset> {
    val cx = w / 2 + t.x * w; val cy = h / 2 + t.y * h
    val co = cos(t.rotation); val si = sin(t.rotation)
    val sw = bw * t.scale / 2; val sh = bh * t.scale / 2
    return listOf(-sw to -sh, sw to -sh, sw to sh, -sw to sh).map { (x, y) ->
        Offset((cx + x * co - y * si).toFloat(), (cy + x * si + y * co).toFloat())
    }
}

private fun inside(p: Offset, b: Triple<*, Pair<Double, Double>, ClipTransform>, w: Double, h: Double): Boolean {
    val t = b.third
    val cx = w / 2 + t.x * w; val cy = h / 2 + t.y * h
    val dx = p.x - cx; val dy = p.y - cy
    // into the box's own frame
    val co = cos(-t.rotation); val si = sin(-t.rotation)
    val lx = dx * co - dy * si; val ly = dx * si + dy * co
    val pad = 40.0
    return abs(lx) <= b.second.first * t.scale / 2 + pad && abs(ly) <= b.second.second * t.scale / 2 + pad
}
