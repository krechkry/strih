// Ported from Bombocut/Editor/EditorModel.swift "Painting a custom mask" + Preview.swift paintOverlay (iOS 1.4): Mask >
// Custom. Paint over the objects to keep (or to remove) on the preview; each object a stroke touches is picked whole
// (EfficientSAM on Android, Apple Vision on iOS). On moving footage the picks are then followed through the clip and
// stored like iOS (`MaskPicks.samples`), so a mask painted on either phone shows the same on the other.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Remove
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.engine.PickMatter
import cz.krechler.bombocut.engine.SubjectMasks
import cz.krechler.bombocut.engine.maskSource
import cz.krechler.bombocut.model.ClipMap
import cz.krechler.bombocut.model.MaskPicks
import cz.krechler.bombocut.model.MaskStroke
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Paths
import cz.krechler.bombocut.model.SubjectMask
import cz.krechler.bombocut.model.drawnPose
import kotlinx.coroutines.launch

/** The "remove" brush color (iOS Color(red: 1, green: 0.42, blue: 0.4)). */
val RemoveTint = Color(1f, 0.42f, 0.4f)

/** The picked media layer whose cut-out is painted (Mask works on it). */
private val EditorModel.paintLayer: cz.krechler.bombocut.model.Overlay? get() = selectedOverlay?.takeIf { it.isMedia }

/** Source seconds of the frame being painted on (clip, video layer; 0 for a picture). */
val EditorModel.paintSourceTime: Double?
    get() {
        paintLayer?.let { o ->
            return if (o.kind is OverlayKind.Video) o.sourceTime(currentTime.coerceIn(o.start, o.end - 0.001)) else 0.0
        }
        if (selectedStack != null) return null
        val i = selectedIndex ?: return null
        val c = project.clips[i]
        return c.retime.source((currentTime - project.clipStarts[i]).coerceIn(0.0, c.duration))
    }

/** A point on the painted picture (upright source, 0...1 from the top-left) to the canvas (0...1), or null. */
fun EditorModel.paintToCanvas(): ((Double, Double) -> Pair<Double, Double>)? {
    val A = project.canvas.aspect
    paintLayer?.let { o ->
        val (tr, _) = project.drawnPose(o, currentTime)
        val (bw, bh) = o.baseFraction(A)
        val k = maxOf(tr.scale, 1e-6)
        val co = kotlin.math.cos(tr.rotation); val si = kotlin.math.sin(tr.rotation)
        return { u, v ->
            val lx = (u - 0.5) * bw * A * k; val ly = (v - 0.5) * bh * k
            (co * lx - si * ly) / A + 0.5 + tr.x to si * lx + co * ly + 0.5 + tr.y
        }
    }
    if (selectedStack != null) return null
    val i = selectedIndex ?: return null
    val c = project.clips[i]
    val m = ClipMap.map(c, paintSourceTime ?: return null, A)
    return { u, v -> ClipMap.apply(m, u, v).let { (x, y) -> x + 0.5 to y + 0.5 } }
}

/** A canvas point (0...1) on the painted picture (0...1), or null. */
fun EditorModel.canvasToPaint(): ((Double, Double) -> Pair<Double, Double>)? {
    paintLayer?.let { o -> return { x, y -> layerPoint(o, x, y) } }
    if (selectedStack != null) return null
    val i = selectedIndex ?: return null
    val inv = ClipMap.inverse(ClipMap.map(project.clips[i], paintSourceTime ?: return null, project.canvas.aspect)) ?: return null
    return { x, y -> ClipMap.apply(inv, x - 0.5, y - 0.5) }
}

/** Paint on the preview: the playhead goes onto what is being masked, fingers paint instead of scrubbing. */
fun EditorModel.startPaint() {
    paintLayer?.let { o ->
        if (currentTime < o.start || currentTime >= o.end) currentTime = o.start + minOf(0.05, o.duration / 2)
        maskPaint = true
        return
    }
    if (selectedStack != null || selectedIndex == null) return
    playheadIntoSelected()
    maskPaint = true
}

/** The strokes to draw on the preview (only on the frame they were painted on). */
val EditorModel.visibleStrokes: List<MaskStroke>
    get() {
        val picks = editedMask?.picks ?: return emptyList()
        val s = paintSourceTime ?: return emptyList()
        return if (kotlin.math.abs(picks.anchor - s) < 0.03) picks.strokes else emptyList()
    }

/**
 * Turns finger points (canvas 0...1) into a stroke on the painted picture (iOS addStroke): points off the picture
 * are left out, close ones thinned, long scribbles halved. Null when nothing is left.
 */
fun strokePoints(points: List<Pair<Double, Double>>, toPicture: (Double, Double) -> Pair<Double, Double>): List<Double>? {
    var flat = ArrayList<Double>()
    var last: Pair<Double, Double>? = null
    for ((x, y) in points) {
        val (qx, qy) = toPicture(x, y)
        if (qx <= -0.02 || qx >= 1.02 || qy <= -0.02 || qy >= 1.02) continue
        val c = qx.coerceIn(0.0, 1.0) to qy.coerceIn(0.0, 1.0)
        val l = last
        if (l != null && Math.hypot(c.first - l.first, c.second - l.second) < 0.012) continue
        flat.add(Math.round(c.first * 10000) / 10000.0); flat.add(Math.round(c.second * 10000) / 10000.0)
        last = c
    }
    if (flat.isEmpty()) return null
    if (flat.size > 160) flat = ArrayList((0 until flat.size - 1 step 4).flatMap { listOf(flat[it], flat[it + 1]) })
    return flat
}

/** A finished stroke (canvas 0...1). Painting on another frame than before starts over there. */
fun EditorModel.addStroke(points: List<Pair<Double, Double>>) {
    val to = canvasToPaint() ?: return
    val s = paintSourceTime ?: return
    val flat = strokePoints(points, to) ?: return
    val stroke = MaskStroke(paintAdds, flat)
    setMask { m -> m.copy(kind = SubjectMask.Kind.custom, picks = withStroke(m.picks, s, stroke)) }
}

/** The picks with one more stroke on the frame at `s` (another frame: they start over), not followed any more. */
fun withStroke(picks: MaskPicks?, s: Double, stroke: MaskStroke): MaskPicks {
    var p = picks ?: MaskPicks(anchor = s)
    if (kotlin.math.abs(p.anchor - s) > 0.02) p = MaskPicks(anchor = s)
    return p.copy(strokes = p.strokes + stroke, samples = emptyList())
}

fun EditorModel.clearStrokes() = setMask { it.copy(picks = null) }

/** The edited mask needs following through moving footage (a clip that isn't a still, or a video layer). */
val EditorModel.maskMoves: Boolean
    get() {
        paintLayer?.let { return it.kind is OverlayKind.Video }
        if (selectedStack != null) return false
        return selectedIndex?.let { !project.clips[it].still } ?: false
    }

/** Done painting: on moving footage the picks are followed through it. */
fun EditorModel.finishPaint() {
    maskPaint = false
    val picks = editedMask?.picks ?: return
    if (!maskMoves || picks.isEmpty || picks.followed) return
    followPicks()
}

/** Follows the painted objects through the clip (or the video layer), like tracking does (iOS followPicks). */
fun EditorModel.followPicks() {
    val mask = editedMask ?: return
    val picks = mask.picks ?: return
    if (analysis != null || mask.kind != SubjectMask.Kind.custom || picks.isEmpty) return
    val layerID = paintLayer?.id
    val clipID = if (layerID == null) selectedClipID else null
    val file: String; val t0: Double; val t1: Double
    val o = paintLayer
    if (o != null) {
        val v = o.kind as? OverlayKind.Video ?: return
        val a = o.sourceTime(o.start); val b = o.sourceTime(o.end)
        file = v.file; t0 = minOf(a, b); t1 = maxOf(a, b)
    } else {
        val i = selectedIndex ?: return
        val c = project.clips[i]
        if (c.still || selectedStack != null) return
        file = c.mediaFile; t0 = c.inPoint; t1 = c.outPoint
    }
    val ctx = SubjectMasks.appContext ?: return
    analysis = EditorModel.Analysis("Following your picks", 0.0)
    analysisJob = editorScope.launch {
        try {
            val r = PickMatter.follow(ctx, Paths.mediaFile(file), t0, t1, picks) { f ->
                editorScope.launch { analysis = analysis?.copy(progress = f) }
            }
            if (r == null) { note = loc("Paint over an object to keep it."); return@launch }
            val (samples, track) = r
            // only if the strokes are still the ones that were followed
            fun apply(m: SubjectMask?): SubjectMask? {
                val p = m?.picks ?: return m
                if (p.strokes != picks.strokes || p.anchor != picks.anchor) return m
                return m.copy(picks = p.copy(samples = samples))
            }
            val done = apply(mask) ?: return@launch
            // the masks worked out while following go into the cache under the followed picks
            val src = if (layerID != null) project.overlays.firstOrNull { it.id == layerID }?.copy(mask = done)?.maskSource
                      else project.clips.firstOrNull { it.id == clipID }?.copy(mask = done)?.maskSource
            src?.let { SubjectMasks.store(it, track) }
            if (layerID != null) changeOverlay(layerID) { it.copy(mask = apply(it.mask)) }
            else {
                val j = project.clips.indexOfFirst { it.id == clipID }
                if (j >= 0) mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[j] = it[j].copy(mask = apply(it[j].mask)) }) }
            }
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Exception) {
            android.util.Log.w("Bombocut", "following picks failed", e)
            note = loc("Could not follow the subject.")
        } finally {
            analysis = null
            analysisJob = null
        }
    }
}

/**
 * Painting on the preview (iOS paintOverlay): what was painted on this frame, a hint on top, and Keep / Remove / Done
 * bottom left. The finger strokes themselves come through the preview's drawing layer.
 */
@Composable
fun PaintTools(model: EditorModel) {
    val map = model.paintToCanvas()
    val strokes = model.visibleStrokes
    Box(Modifier.fillMaxSize()) {
        if (map != null) androidx.compose.foundation.Canvas(Modifier.fillMaxSize()) {
            val brush = maxOf(10.dp.toPx(), minOf(size.width, size.height) * 0.035f)
            for (st in strokes) {
                val pts = (0 until st.xy.size - 1 step 2).map { k ->
                    val (x, y) = map(st.xy[k], st.xy[k + 1]); Offset((x * size.width).toFloat(), (y * size.height).toFloat())
                }
                val color = (if (st.add) Theme.accent else RemoveTint).copy(alpha = 0.55f)
                val path = androidx.compose.ui.graphics.Path().apply {
                    pts.firstOrNull()?.let { moveTo(it.x, it.y); if (pts.size == 1) lineTo(it.x + 0.5f, it.y) }
                    for (p in pts.drop(1)) lineTo(p.x, p.y)
                }
                drawPath(path, color, style = androidx.compose.ui.graphics.drawscope.Stroke(width = brush, cap = StrokeCap.Round, join = StrokeJoin.Round))
            }
        }
        // the hint, and under it the brush (keep / remove) and Done: iOS has the brush bottom left, but on Android the
        // open panel covers the bottom of the picture
        Column(Modifier.align(Alignment.TopCenter).padding(top = 12.dp), horizontalAlignment = Alignment.CenterHorizontally,
               verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text(loc(if (model.paintAdds) "Paint over what to keep" else "Paint over what to remove"), color = Color.Black,
                 fontWeight = FontWeight.Bold, fontSize = 14.sp,
                 modifier = Modifier.background(if (model.paintAdds) Theme.accent else RemoveTint, androidx.compose.foundation.shape.RoundedCornerShape(50))
                     .padding(horizontal = 14.dp, vertical = 7.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                BrushButton(Icons.Filled.Add, model.paintAdds, Theme.accent, "Keep") { model.paintAdds = true }
                BrushButton(Icons.Filled.Remove, !model.paintAdds, RemoveTint, "Remove") { model.paintAdds = false }
                Spacer(Modifier.size(6.dp))
                BrushButton(Icons.Filled.Check, true, Color.White, "Done") { model.finishPaint() }
            }
        }
    }
}

@Composable
private fun BrushButton(icon: ImageVector, on: Boolean, tint: Color, label: String, action: () -> Unit) {
    Box(Modifier.size(44.dp).background(if (on) tint else Color.Black.copy(alpha = 0.55f), CircleShape)
            .border(1.dp, Color.White.copy(alpha = if (on) 0f else 0.25f), CircleShape).clickable(onClick = action),
        contentAlignment = Alignment.Center) {
        Icon(icon, loc(label), tint = if (on) Color.Black else Color.White, modifier = Modifier.size(22.dp))
    }
}

/** Custom in the Mask panel (iOS MaskSheet customRow): Paint / Paint more, Clear, followed or Follow. */
@Composable
fun CustomRow(model: EditorModel, m: SubjectMask) {
    val picks = m.picks
    val painted = picks?.isEmpty == false
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            PaintPill(if (model.maskPaint) "Painting…" else if (painted) "Paint more" else "Paint") {
                if (model.maskPaint) model.finishPaint() else model.startPaint()
            }
            if (picks != null) PaintPill("Clear") { model.clearStrokes() }
        }
        // following: how far, and Cancel (the bar under the preview is behind this panel)
        if (model.analysis != null) AnalysisBar(model)
        if (!painted) PaintNote("Paint over the objects to keep on the preview. Each object you touch is picked whole.")
        else if (model.maskMoves) {
            if (picks?.followed == true) {
                Text("✓ " + loc("Followed through the clip"), color = Theme.accent, fontWeight = FontWeight.Bold, fontSize = 14.sp)
            } else if (!model.maskPaint) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.weight(1f)) { PaintNote("Only the painted frame so far.") }
                    PaintPill("Follow") { model.followPicks() }
                }
            }
        }
        if (painted && model.maskMoves) PaintNote("Painting on another frame starts over there.")
    }
}

@Composable
private fun PaintPill(title: String, action: () -> Unit) {
    Text(loc(title), color = Color.White, fontWeight = FontWeight.Bold, maxLines = 1,
         modifier = Modifier.background(Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(50))
             .clickable(onClick = action).padding(horizontal = 14.dp, vertical = 8.dp))
}

@Composable
private fun PaintNote(s: String) {
    Text(loc(s), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
}
