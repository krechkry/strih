// The blocks on the timeline (iOS ClipTile, CaptionLane, OverlayLane, AudioLane, the Stack frames and the cut buttons):
// how each looks right now. No touches here (TimelineTouch.kt); only the part near the screen is ever built.
package cz.krechler.bombocut.editor

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.VolumeDown
import androidx.compose.material.icons.automirrored.filled.VolumeOff
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.EmojiEmotions
import androidx.compose.material.icons.filled.FastRewind
import androidx.compose.material.icons.filled.GraphicEq
import androidx.compose.material.icons.filled.Image
import androidx.compose.material.icons.filled.Layers
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.LockOpen
import androidx.compose.material.icons.filled.RecordVoiceOver
import androidx.compose.material.icons.filled.TextFields
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material.icons.filled.Videocam
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.layout
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.zIndex
import cz.krechler.bombocut.app.Fmt
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.engine.BeatCache
import cz.krechler.bombocut.engine.ThumbnailCache
import cz.krechler.bombocut.engine.WavePart
import cz.krechler.bombocut.helper.HelperAnchor
import cz.krechler.bombocut.helper.helperAnchor
import cz.krechler.bombocut.engine.Waveforms
import cz.krechler.bombocut.engine.timelineMarks
import cz.krechler.bombocut.model.isCut
import cz.krechler.bombocut.model.isGap
import cz.krechler.bombocut.model.AudioItem
import cz.krechler.bombocut.model.CaptionCue
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipStack
import cz.krechler.bombocut.model.CutButtons
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.cutButtons
import cz.krechler.bombocut.model.edgeButtons
import cz.krechler.bombocut.model.footageOrigin
import cz.krechler.bombocut.model.gifLoop
import cz.krechler.bombocut.model.stack
import kotlin.math.floor
import kotlin.math.roundToInt

private val limitRed = Color.Red

// MARK: Clips

/** The clips, in the order shown (a held one sits at its new place and travels with the finger), and everything on them. */
@Composable
internal fun ClipStrip(model: EditorModel, tl: TimelineState, place: TimelinePlaces, px: Float, stripY: Dp, seen: ClosedFloatingPointRange<Double>) {
    val p = model.project
    val r = tl.reorder
    val kind = model.pickKind
    val clips = if (r == null) p.clips else remember(p, r.ids, r.to) { p.reordered(r.ids, r.to) }
    val starts = if (r == null) place.starts else remember(clips) { p.copy(clips = clips).clipStarts }
    // the held block, from where the finger took it
    val block = if (r == null) 0 else maxOf(0, clips.indexOfFirst { it.id in r.ids })
    fun near(a: Double, b: Double) = b >= seen.start && a <= seen.endInclusive
    // the closed Stack that is picked: its outer clips carry the handles
    val stack = model.selectedStack?.takeIf { kind == null && r == null && model.slip == null }
    val roll = model.roll
    clips.forEachIndexed { i, c ->
        key(c.id) {
            val held = r != null && c.id in r.ids
            val slide by animateFloatAsState(starts[i].toFloat(), if (r != null && !held) tween(180) else snap(), label = "slide")
            val at = if (r == null) starts[i] else if (held) r.start + r.dt + starts[i] - starts[block] else slide.toDouble()
            if (c.isGap && near(at, at + c.duration)) {
                val pc = Piece.of(at, c.duration, seen)
                GapBlock(((at + pc.a) * px).dp, ((pc.b - pc.a) * px).toFloat() - 1.5f, stripY, c.duration, model.selectedGap?.id == c.id && kind == null, held = held, faded = r != null && !held)
            } else if (near(at, at + c.duration)) {
                val slipping = model.slip?.id == c.id
                val alpha = when {
                    held || slipping -> 1f
                    r != null -> 0.6f
                    model.slip != null -> 0.35f
                    kind != null && !model.picksClips -> 0.3f
                    else -> 1f
                }
                if (slipping) SlipFilm(c, at, px, stripY, seen)
                val alone = held && r!!.ids.size == 1
                ClipBlock(c, at, px, stripY, seen, Modifier.zIndex(if (held) 2f else 0f), alpha * (if (c.isOff) 0.35f else 1f), alone)
                val piece = Piece.of(at, c.duration, seen)
                val box = Modifier.unclamped().offset(x = ((at + piece.a) * px).dp, y = stripY).size(((piece.b - piece.a) * px).dp, LaneLayout.strip)
                if (alone) Canvas(box.zIndex(2f).lifted(1f, true)) { frame(Color.White, 2f, 6f) }
                if (slipping) Canvas(box.zIndex(2f)) { frame(if (model.slip?.atLimit == true) limitRed else Color.White, 2.5f, 6f) }
                if (kind != null && model.picksClips) {
                    val id = c.id
                    val owner = p.stack(id)?.id
                    if (kind == PickKind.cuts) Box(box.background(Color.Black.copy(alpha = 0.45f), RoundedCornerShape(6.dp)))
                    else PickMark(source = model.applyPick?.source.let { it != null && (it == id || it == owner) },
                                  picked = model.pickedIDs.let { id in it || owner != null && owner in it }, 6f, box)
                }
                val picked = kind == null && r == null && model.slip == null && model.selectedClipID == c.id
                if (picked || stack != null && c.id in stack.clipIDs || roll != null && (c.id == roll.leftID || c.id == roll.rightID)) {
                    val tint = if (roll?.atLimit ?: model.trim?.atLimit == true) limitRed else Theme.accent
                    Canvas(box.zIndex(1f)) {
                        drawRect(tint, size = Size(size.width, 2.5f * density))
                        drawRect(tint, Offset(0f, size.height - 2.5f * density), Size(size.width, 2.5f * density))
                    }
                }
            }
        }
    }
    // a layer being dragged out in front of the first clip or past the last one: the empty place it is about to open
    for (g in model.openingGaps) GapBlock((g.start * px).dp, ((g.endInclusive - g.start) * px).toFloat() - 1.5f, stripY, g.endInclusive - g.start, picked = false, opening = true)
    if (r == null) {
        // where a transition blends two clips the one coming in is shaded, with a line rising across it
        for (k in 1 until p.clips.size) {
            val over = place.starts[k - 1] + place.lengths[k - 1] - place.starts[k]
            if (over * px > 1.5 && near(place.starts[k], place.starts[k] + over))
                Canvas(Modifier.unclamped().offset(x = (place.starts[k] * px).dp, y = stripY).size((over * px).dp, LaneLayout.strip)) {
                    drawRect(Color.Black.copy(alpha = 0.35f))
                    drawLine(if (model.selectedClipID == p.clips[k].id) Theme.accent else Color.White, Offset(0f, size.height), Offset(size.width, 0f), 2 * density, StrokeCap.Round)
                }
        }
        Handles(model, place, px, stripY)
        TrimMarks(model, place, px, stripY)
    }
    StackFrames(model, tl, clips, starts, px, stripY)
    if (r == null) {
        CutMarks(model, place, px, stripY, seen)
        if (model.showCutButtons) CutButtonRow(model, place, px, stripY, seen)
    }
}

/** An empty place on the main track (iOS GapTile, 1.6 05): barely there, the background shows and only the layers over it. A
 *  tap picks it (lime), then it can be closed. `opening`: a layer is just being dragged out there. */
@Composable
private fun GapBlock(x: Dp, width: Float, y: Dp, length: Double, picked: Boolean, opening: Boolean = false, held: Boolean = false, faded: Boolean = false) {
    val lime = picked || opening
    Box(Modifier.zIndex(if (held) 2f else 0f).unclamped().offset(x = x, y = y).size(maxOf(2f, width).dp, LaneLayout.strip)
            .graphicsLayer { alpha = if (faded) 0.6f else 1f }
            .semantics { contentDescription = loc("Empty place") }
            .background(Color.White.copy(alpha = if (picked) 0.1f else 0.045f), RoundedCornerShape(6.dp))) {
        Canvas(Modifier.matchParentSize()) {
            frame(if (lime) Theme.accent else Color.White.copy(alpha = 0.22f), if (picked) 2f else 1f, 6f, if (picked) null else floatArrayOf(4f, 4f))
        }
        if (width > 44) Text(Fmt.duration(length), color = if (lime) Theme.accent else Color.White.copy(alpha = 0.5f), fontSize = 10.sp, lineHeight = 12.sp,
                             fontWeight = FontWeight.Bold, maxLines = 1, softWrap = false, modifier = Modifier.padding(horizontal = 8.dp, vertical = 5.dp))
    }
}

/** The file's frames in tiles `tile` dp wide: tile k stands at `x(k)` and shows the frame at second `time(k)`. */
@Composable
private fun Film(file: String, tile: Float, from: Long, to: Long, x: (Long) -> Double, time: (Long) -> Double) {
    for (k in from..to) key(k) {
        val sec = time(k)
        // (the frame before stays until the new one is made)
        val img by produceState<ImageBitmap?>(null, file, (sec * 4).roundToInt()) { value = ThumbnailCache.patient(file, sec, 160)?.asImageBitmap() ?: value }
        img?.let { Image(it, null, Modifier.offset(x = x(k).dp).size(tile.dp, LaneLayout.strip), contentScale = ContentScale.Crop) }
    }
}

private fun tileWidth(c: Clip): Float = (LaneLayout.strip.value * (c.aspect ?: (9.0 / 16)).toFloat()).coerceIn(24f, 110f)

/** Faded, or a little bigger under the finger. (Always after the size: a faded layer is cut to its own bounds.) */
private fun Modifier.lifted(alpha: Float, held: Boolean) = graphicsLayer {
    this.alpha = alpha
    if (held) { scaleX = 1.04f; scaleY = 1.06f }
}

/** One clip: its frames, length and speed, sound, fades, loop ends and keyframes. */
@Composable
private fun ClipBlock(c: Clip, start: Double, px: Float, stripY: Dp, seen: ClosedFloatingPointRange<Double>, modifier: Modifier, alpha: Float, held: Boolean) {
    val piece = Piece.of(start, c.duration, seen)
    val width = maxOf(4f, ((piece.b - piece.a) * px).toFloat() - (if (piece.b >= c.duration - 1e-9) 1.5f else 0f))
    val whole = (c.duration * px).toFloat()
    val rt = remember(c) { c.retime }
    val speed = c.speedLabel
    val label = Fmt.duration(c.duration) + (if (speed != null) "  $speed" else "")
    Box(modifier.unclamped().offset(x = ((start + piece.a) * px).dp, y = stripY).size(width.dp, LaneLayout.strip).lifted(alpha, held)
            .semantics { contentDescription = loc("Video") + " " + label }
            .clip(RoundedCornerShape(6.dp)).background(remember(c.mediaFile) { Marks.tint(c.mediaFile) })) {
        // the frames sit on a grid tied to the footage, not to the clip's left edge: a trimmed head reveals or hides frames
        // while the rest stay where they are
        val tile = tileWidth(c)
        val slot = (tile / px).toDouble()
        val lead = c.inPoint / maxOf(rt.speed(0.0), 0.01)
        val first = floor((lead + piece.a) / slot).toLong()
        val last = maxOf(first, floor((lead + piece.b - 1e-6) / slot).toLong())
        Film(c.mediaFile, tile, first, last, { k -> (k * slot - lead - piece.a) * px }, { k -> rt.source((k + 0.5) * slot - lead).coerceIn(c.inPoint, c.outPoint) })

        val peaks = if (c.still || whole < 12) null else Waveforms.peaks(c.mediaFile)
        val wave = remember(peaks, c, piece, px) {
            peaks?.let { waveColumns(it, WavePart(c.mediaFile, c.duration, c.fades.first, c.fades.second, 0.0, 1.0, rt), piece, px) }
        }
        val x0 = (-piece.a * px).toFloat()
        val band = 18f
        if (wave != null) Canvas(Modifier.align(Alignment.BottomStart).fillMaxWidth().height(band.dp)) {
            drawRect(Brush.verticalGradient(listOf(Color.Black.copy(alpha = 0f), Color.Black.copy(alpha = 0.55f))))
            waveform(wave, Color.White.copy(alpha = if (c.volume < 0.01) 0.3f else 0.85f), band)
        }
        Canvas(Modifier.matchParentSize()) {
            if (c.volume > 0.001) fadeRamp((c.fades.first * px).toFloat(), (c.fades.second * px).toFloat(), x0, x0 + whole)
            c.gifLoop?.let { loopMarks(-c.inPoint / c.rate, it, c.rate, piece, px) }
            for (kf in c.keyframes) diamond((x0 + rt.local(kf.t) * px).toFloat() * density, size.height - 12 * density, 5.5f * density, Theme.accent)
        }
        if (whole > 44) Row(Modifier.offset(x = x0.dp).padding(4.dp).background(Color.Black.copy(alpha = 0.6f), RoundedCornerShape(3.dp)).padding(horizontal = 4.dp, vertical = 1.dp)) {
            Text(label, color = Color.White, fontSize = 10.sp, lineHeight = 12.sp, fontWeight = FontWeight.Bold, maxLines = 1, softWrap = false)
        }
        if (c.volume < 0.999 && whole > 30 && !c.still) Box(Modifier.align(Alignment.BottomStart).offset(x = x0.dp).padding(4.dp).size(17.dp).background(Color.Black.copy(alpha = 0.55f), CircleShape), contentAlignment = Alignment.Center) {
            Icon(if (c.volume < 0.01) Icons.AutoMirrored.Filled.VolumeOff else Icons.AutoMirrored.Filled.VolumeDown, null, tint = Color.White, modifier = Modifier.size(11.dp))
        }
        if (c.isOff) OffBadge(Modifier.align(Alignment.TopEnd))
    }
}

/** Slip: the clip's whole footage, dimmed, behind the clip, lined up so the part that plays sits in the clip. */
@Composable
private fun SlipFilm(c: Clip, start: Double, px: Float, stripY: Dp, seen: ClosedFloatingPointRange<Double>) {
    val per = c.duration / maxOf(c.outPoint - c.inPoint, 1e-6)       // timeline seconds of a second of footage
    val from = start - c.inPoint * per
    val length = c.sourceDuration * per
    val piece = Piece.of(from, length, seen)
    val tile = tileWidth(c)
    val slot = (tile / px).toDouble()
    Box(Modifier.unclamped().offset(x = ((from + piece.a) * px).dp, y = stripY).size(((piece.b - piece.a) * px).dp, LaneLayout.strip).clip(RoundedCornerShape(6.dp)).background(Theme.panel2)) {
        Film(c.mediaFile, tile, floor(piece.a / slot).toLong(), floor((piece.b - 1e-6) / slot).toLong(), { k -> (k * slot - piece.a) * px }, { k -> ((k + 0.5) * slot / per).coerceIn(0.0, c.sourceDuration) })
        Canvas(Modifier.matchParentSize()) {
            drawRect(Color.Black.copy(alpha = 0.55f))
            frame(Color.White.copy(alpha = 0.25f), 1f, 6f)
        }
    }
}

/** The lime handles on the ends of the picked clip, or on the outer ends of the picked closed Stack. They sit outside, so
 *  the first and last frames stay in view. Rolling: the held one sits on the cut and the other steps back. */
@Composable
private fun Handles(model: EditorModel, place: TimelinePlaces, px: Float, stripY: Dp) {
    if (model.pickKind != null || model.slip != null || model.locked) return
    val p = model.project
    val stack = model.selectedStack?.takeIf { !it.open && !it.isLayersOnly }
    val ix = if (stack != null) p.clips.indices.filter { p.clips[it].id in stack.clipIDs } else listOfNotNull(model.selectedIndex)
    if (ix.isEmpty()) return
    val limit = model.roll?.atLimit ?: model.trim?.atLimit ?: false
    val roll = model.roll
    for (leading in listOf(true, false)) {
        val i = if (leading) ix.first() else ix.last()
        val edge = place.starts[i] + (if (leading) 0.0 else place.lengths[i])
        val onCut = roll != null && roll.leading == leading && p.clips[i].id == (if (leading) roll.rightID else roll.leftID)
        val w = if (onCut) 22f else TimelineMap.clipHandle
        val x = (edge * px).toFloat() - (if (onCut) w / 2 else if (leading) w else 0f)
        Canvas(Modifier.zIndex(3f).unclamped().offset(x = x.dp, y = stripY).size(w.dp, LaneLayout.strip).helperAnchor(HelperAnchor.editorTrim, on = !leading).graphicsLayer { alpha = if (roll != null && !onCut) 0.3f else 1f }
                .semantics { contentDescription = loc(if (leading) "Start of the clip" else "End of the clip") }) {
            handleShape(if (limit) limitRed else Theme.accent, leading || onCut, !leading || onCut, 6f)
            fun chevron(cx: Float, left: Boolean) {
                val dx = (if (left) -2f else 2f) * density
                val s = 2 * density
                drawLine(Color.Black, Offset(cx - dx / 2, size.height / 2 - 6 * density), Offset(cx + dx / 2, size.height / 2), s, StrokeCap.Round)
                drawLine(Color.Black, Offset(cx + dx / 2, size.height / 2), Offset(cx - dx / 2, size.height / 2 + 6 * density), s, StrokeCap.Round)
            }
            if (onCut) { chevron(size.width / 2 - 4 * density, true); chevron(size.width / 2 + 4 * density, false) } else chevron(size.width / 2, leading)
        }
    }
}

private fun DrawScope.handleShape(color: Color, left: Boolean, right: Boolean, radius: Float) {
    val r = CornerRadius(radius * density)
    drawRoundRect(color, cornerRadius = r)
    if (!left) drawRect(color, size = Size(size.width / 2, size.height))
    if (!right) drawRect(color, Offset(size.width / 2, 0f), Size(size.width / 2, size.height))
}

/** Trimming: what is being cut away (red) or added (lime) and how much; rolling: what changed hands on both sides. */
@Composable
private fun TrimMarks(model: EditorModel, place: TimelinePlaces, px: Float, stripY: Dp) {
    val clips = model.project.clips
    @Composable
    fun Stretch(from: Double, to: Double, color: Color, fill: Float) {
        val w = (to - from) * px
        if (w > 1) Canvas(Modifier.zIndex(2f).unclamped().offset(x = (from * px).dp, y = stripY).size(w.dp, LaneLayout.strip)) { band(0f, w.toFloat(), color, fill) }
    }
    model.trim?.let { tr ->
        val i = clips.indexOfFirst { it.id == tr.id }.takeIf { it >= 0 } ?: return@let
        val a = place.starts[i]; val b = a + place.lengths[i]
        val d = clips[i].duration - tr.startDuration
        if (tr.leading) Stretch(if (d < 0) a + d else a, if (d < 0) a else a + d, if (d < 0) limitRed else Theme.accent, if (d < 0) 0.3f else 0.22f)
        else Stretch(if (d < 0) b else b - d, if (d < 0) b - d else b, if (d < 0) limitRed else Theme.accent, if (d < 0) 0.3f else 0.22f)
        Readout(Fmt.delta(d), if (tr.leading) (a * px).toFloat() - 6 else (b * px).toFloat() + 6, stripY, tr.leading, Theme.accent, pencil = true)
    }
    model.roll?.let { r ->
        val i = clips.indexOfFirst { it.id == r.rightID }.takeIf { it > 0 } ?: return@let
        val cut = place.starts[i]
        // the clip that took the stretch over
        if (r.delta > 0) Stretch(cut - r.delta, cut, Theme.accent, 0.22f) else Stretch(cut, cut - r.delta, Theme.accent, 0.22f)
        Readout(Fmt.delta(r.delta), (cut * px).toFloat() - 14, stripY, false, if (r.delta >= 0) Theme.accent else Color.White)
        Readout(Fmt.delta(-r.delta), (cut * px).toFloat() + 14, stripY, true, if (r.delta <= 0) Theme.accent else Color.White)
    }
}

/** How much longer or shorter, over the strip: from `x` to the right (`leading`) or ending there. The pencil: a second tap
 *  anywhere types the length. */
@Composable
private fun Readout(text: String, x: Float, stripY: Dp, leading: Boolean, color: Color, pencil: Boolean = false) {
    Row(Modifier.zIndex(5f).layout { m, _ ->
            val pl = m.measure(Constraints())
            layout(0, 0) { pl.place((x * density).roundToInt() - (if (leading) 0 else pl.width), (stripY - 24.dp).roundToPx()) }
        }.background(color, RoundedCornerShape(50)).padding(horizontal = 6.dp, vertical = 2.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(3.dp)) {
        Text(text, color = Color.Black, fontSize = 11.sp, lineHeight = 13.sp, fontWeight = FontWeight.Bold, maxLines = 1, softWrap = false)
        if (pencil) Icon(Icons.Filled.Edit, null, tint = Color.Black, modifier = Modifier.size(9.dp))
    }
}

/** Every Stack as a white frame around its clips (one group), with a lock that opens it (edit the clips inside) or closes
 *  it (it acts as one clip). Closed: solid. Open: dashed. The Stack being moved turns lime and travels with the finger. */
@Composable
private fun StackFrames(model: EditorModel, tl: TimelineState, clips: List<Clip>, starts: List<Double>, px: Float, stripY: Dp) {
    val r = tl.reorder
    for (st in model.project.stacks) key(st.id) {
        val ix = clips.indices.filter { clips[it].id in st.clipIDs }
        if (ix.isNotEmpty()) {
            val moving = r != null && st.clipIDs.any { it in r.ids }
            val a = if (moving && r!!.ids.size > 1) r.start + r.dt else starts[ix.first()]
            val length = starts[ix.last()] + clips[ix.last()].duration - starts[ix.first()]
            val picked = model.selectedStackID == st.id && r == null && model.pickKind == null
            val width = (length * px).toFloat()
            // (drawn as a strip of its own: as long as the Stack, however long, without a box that wide)
            Canvas(Modifier.zIndex(if (moving) 3f else 1f).offset(y = stripY).size(1.dp, LaneLayout.strip)) {
                val x = (a * px).toFloat() * density
                val w = 2 * density
                if (!(picked && !st.open)) drawRoundRect(if (moving) Theme.accent else Color.White.copy(alpha = 0.9f), Offset(x + w / 2, w / 2), Size(maxOf(6f, width - 1.5f) * density - w, size.height - w),
                    CornerRadius(7 * density), Stroke(w, pathEffect = if (st.open) PathEffect.dashPathEffect(floatArrayOf(5 * density, 4 * density)) else null))
                // the Stack's own keyframes, white, so they read apart from the clips' lime ones
                if (r == null) for (k in st.keyframes) diamond(x + (k.t * px).toFloat() * density, size.height - 9 * density, 5.5f * density, Color.White)
            }
            if (r == null && width > 34 && model.pickKind == null) StackLock(st, Modifier.zIndex(4f).unclamped().offset(x = ((a + length) * px).dp - TimelineMap.lockWidth.dp, y = stripY - 3.dp)) { model.toggleStackOpen(st.id) }
        }
    }
}

@Composable
private fun StackLock(st: ClipStack, modifier: Modifier, open: () -> Unit) {
    val ink = if (st.open) Color.White else Color.Black
    Box(modifier.size(TimelineMap.lockWidth.dp, TimelineMap.lockHeight.dp).semantics { contentDescription = loc(if (st.open) "Close stack" else "Open stack"); onClick { open(); true } },
        contentAlignment = Alignment.CenterEnd) {
        Row(Modifier.padding(8.dp).height(18.dp).background(if (st.open) Color.Black.copy(alpha = 0.65f) else Color.White, RoundedCornerShape(5.dp)).padding(horizontal = 4.dp),
            verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Filled.Layers, null, tint = ink, modifier = Modifier.size(12.dp))
            Icon(if (st.open) Icons.Filled.LockOpen else Icons.Filled.Lock, null, tint = ink, modifier = Modifier.size(10.dp))
        }
    }
}

/** Picking where a transition goes (Transition > Apply to > Pick cuts): a dashed box on every cut between two clips; the
 *  cut the panel is on carries a star (iOS 1.4.1 cutPickMarks). */
@Composable
private fun CutMarks(model: EditorModel, place: TimelinePlaces, px: Float, stripY: Dp, seen: ClosedFloatingPointRange<Double>) {
    val pk = model.applyPick?.takeIf { it.cuts } ?: return
    for (k in 1 until model.project.clips.size) if (place.starts[k] in seen && model.project.isCut(k - 1)) {
        val id = model.project.clips[k].id
        CutPickMark(source = pk.source == id, picked = id in pk.picked, Modifier.unclamped().offset(x = (place.starts[k] * px).dp - 22.dp, y = stripY - 4.dp).zIndex(3f))
    }
}

/** One cut while picking where a transition goes: a dashed lime box around the join. Picked: filled, with a tick. The cut
 *  the transition comes from: a star. */
@Composable
private fun CutPickMark(source: Boolean, picked: Boolean, modifier: Modifier) {
    Box(modifier.size(44.dp, LaneLayout.strip + 8.dp).semantics { contentDescription = loc(if (picked) "Selected" else "Tap the cuts between clips") }, contentAlignment = Alignment.Center) {
        Canvas(Modifier.width(22.dp).fillMaxHeight()) {
            drawRoundRect(if (picked) Theme.accent else Color.Black.copy(alpha = 0.55f), cornerRadius = CornerRadius(6 * density))
            frame(Theme.accent.copy(alpha = if (picked || source) 1f else 0.8f), 2f, 6f, if (picked) null else floatArrayOf(4f, 3f))
        }
        if (picked || source) Text(if (picked) "✓" else "★", color = if (picked) Color.Black else Theme.accent, fontSize = 12.sp, fontWeight = FontWeight.Black)
    }
}

/** Nothing picked: a round button on each cut (on the transition's middle when there is one), grey = plain cut, white = a
 *  transition, and half of one on the video's two ends, the way in from black / out to black (iOS cutButtons, 1.5 19). */
@Composable
private fun CutButtonRow(model: EditorModel, place: TimelinePlaces, px: Float, stripY: Dp, seen: ClosedFloatingPointRange<Double>) {
    val p = model.project
    for (b in remember(p, px) { p.cutButtons(px.toDouble()) }) if (place.cuts[b.cut] in seen)
        CutTransitionButton(b.hasTransition, (place.cuts[b.cut] * px).dp, stripY, if (b.hasTransition) "Edit transition" else "Add transition", 0, HelperAnchor.editorCut)
    for (b in remember(p, px) { p.edgeButtons(px.toDouble()) })
        CutTransitionButton(b.hasTransition, (if (b.start) 0.0 else place.duration * px).dp, stripY,
            if (b.start) (if (b.hasTransition) "Edit the way in" else "Add a fade from black") else (if (b.hasTransition) "Edit the way out" else "Add a fade to black"), if (b.start) 1 else -1, if (b.start) HelperAnchor.editorFadeIn else null)
}

/** A disc with a circle whose left half is filled (one picture giving way to the other). `side`: 1 = only its right half
 *  (the video's start), -1 = only the left one. Its tap area is much bigger (CutButtons.reaches). */
@Composable
private fun CutTransitionButton(filled: Boolean, x: Dp, stripY: Dp, label: String, side: Int, anchor: String?) {
    val size = CutButtons.size.dp
    Canvas(Modifier.zIndex(3f).unclamped().offset(x = x - size / 2 - 1.dp, y = stripY + (LaneLayout.strip - size) / 2 - 1.dp).size(size + 2.dp).helperAnchor(anchor ?: "", on = anchor != null).semantics { contentDescription = loc(label) }) {
        val c = center
        val left = if (side == 1) c.x else 0f
        val right = if (side == -1) c.x else this.size.width
        clipRect(left, 0f, right, this.size.height) {
            val r = this.size.minDimension / 2 - density
            val ink = if (filled) Color.Black else Color.White.copy(alpha = 0.85f)
            drawCircle(Color.Black.copy(alpha = 0.35f), r + density, c)
            drawCircle(if (filled) Color.White else Color(0.32f, 0.32f, 0.32f), r, c)
            val inner = r - 6 * density
            drawCircle(ink, inner, c, style = Stroke(1.6f * density))
            // the left half filled, the right half empty
            drawArc(ink, 90f, 180f, true, Offset(c.x - inner, c.y - inner), Size(inner * 2, inner * 2))
        }
    }
}

/** Marks a lane's place for Bombo (HelperAnchors): it draws nothing and takes no touches. */
@Composable
internal fun LaneMark(id: String, from: Double, to: Double, px: Float, y: Dp, height: Dp) =
    Box(Modifier.unclamped().offset(x = (from * px).dp, y = y).size(((to - from) * px).dp, height).helperAnchor(id))

// MARK: Captions

@Composable
internal fun CaptionLanes(model: EditorModel, tl: TimelineState, px: Float, seen: ClosedFloatingPointRange<Double>) {
    val p = model.project
    val faded = model.pickKind != null || model.slip != null
    p.captionTracks.forEachIndexed { k, caps ->
        val y = LaneLayout.top + (LaneLayout.caption + LaneLayout.rowGap.dp) * k
        val mergeable = model.mergePick?.takeIf { model.selectedCue?.first == k }?.let { model.mergeNeighbours(k, it) }
        for (cue in caps.cues) if (model.selectedCue?.second == cue.id || cue.end >= seen.start && cue.start <= seen.endInclusive) key(cue.id) {
            val role = when {
                model.mergePick == null -> Merge.none
                model.mergePick == cue.id -> Merge.source
                mergeable != null && cue.id in mergeable -> Merge.target
                else -> Merge.dim
            }
            CueBlock(model, tl, cue, k, px, y, seen, on = model.selectedCue?.first == k, active = p.activeCaption == k,
                     role = role, alpha = (if (caps.isOff || cue.disabled == true) 0.35f else 1f) * (if (faded) 0.3f else 1f) * (if (role == Merge.dim) 0.25f else 1f))
        }
    }
}

private enum class Merge { none, source, target, dim }

/** One caption line: its words where they are said, the one being said lit. */
@Composable
private fun CueBlock(model: EditorModel, tl: TimelineState, cue: CaptionCue, track: Int, px: Float, y: Dp, seen: ClosedFloatingPointRange<Double>,
                     on: Boolean, active: Boolean, role: Merge, alpha: Float) {
    val picked = model.selectedCue == track to cue.id
    val lift = tl.lift?.takeIf { it.id == cue.id }
    val piece = Piece.of(cue.start, maxOf(cue.end - cue.start, 4.0 / px), seen)
    val width = maxOf(3f, ((piece.b - piece.a) * px).toFloat() - 1)
    val whole = ((cue.end - cue.start) * px).toFloat() - 1
    val x0 = (-piece.a * px).toFloat()
    val flat = remember(cue.text) { cue.text.replace("\n", " ") }
    // each word where it starts, pushed right only as far as the word before needs; null: they don't fit
    val spots = remember(cue, whole, px) {
        if (cue.words.size < 2 || LaneText.width(flat) + 8 > whole) return@remember null
        var end = 4f
        val xs = cue.words.map { w -> maxOf(((w.start - cue.start) * px).toFloat(), end).also { end = it + LaneText.width(w.text) + 4 } }
        if (end <= whole) xs else null
    }
    val fits = LaneText.width(flat) + 8 <= whole
    // the word being said (-1: the playhead isn't on this line); only a change of the word draws the line again
    val said by remember(cue) { derivedStateOf { val t = model.currentTime; if (t < cue.start || t >= cue.end) -1 else maxOf(0, cue.words.indexOfLast { it.start <= t }) } }
    Canvas(Modifier.zIndex(if (lift != null) 5f else if (picked) 1f else 0f).unclamped().offset(x = ((cue.start + piece.a) * px).dp, y = y + (lift?.dy ?: 0f).dp)
            .size(width.dp, LaneLayout.caption).graphicsLayer { this.alpha = alpha }.semantics { contentDescription = flat }) {
        val here = said >= 0
        val lit = (here || picked || role == Merge.source) && role != Merge.target
        val fill = if (role == Merge.target) 0.45f else if (lit) 1f else if (on || active) 0.4f else 0.22f
        val r = CornerRadius(4 * density)
        if (lift != null) drawRoundRect(Color.Black.copy(alpha = 0.4f), Offset(0f, 3 * density), cornerRadius = r)
        drawRoundRect(Theme.accent.copy(alpha = fill), cornerRadius = r)
        if (role == Merge.target) frame(Color.White, 2f, 4f, floatArrayOf(4f, 3f)) else if (on) frame(Theme.accent, 1f, 4f)
        clipRect {
            val ink = if (lit) Color.Black else Color.White.copy(alpha = 0.85f)
            when {
                here && cue.words.size > 1 && !fits -> spoken(cue, said, model.currentTime, x0, whole, px)
                spots != null -> cue.words.forEachIndexed { i, w -> laneText(w.text, x0 + spots[i], if (here) Color.Black.copy(alpha = if (i == said) 1f else 0.4f) else ink) }
                else -> laneText(flat, x0 + 4, ink)
            }
        }
    }
    if (lift?.out == true) Row(Modifier.zIndex(6f).unclamped().offset(x = (cue.start * px).dp, y = y + lift.dy.dp + 20.dp).background(Color.White, RoundedCornerShape(50)).padding(horizontal = 6.dp, vertical = 2.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Filled.TextFields, null, tint = Color.Black, modifier = Modifier.size(11.dp))
        Text(loc("Text"), color = Color.Black, fontSize = 10.sp, lineHeight = 12.sp, fontWeight = FontWeight.Black)
    }
    // no ends to drag while merging, or on the way to the layers
    if (picked && (lift?.dy ?: 0f) == 0f && role == Merge.none && !model.locked) LaneHandles(cue.start, cue.end, px, y, LaneLayout.caption)
}

/** Too tight for all the words: the one being said under the playhead, its neighbours faded on both sides. */
private fun DrawScope.spoken(cue: CaptionCue, k: Int, now: Double, x0: Float, width: Float, px: Float) {
    val gap = 3f
    val prev = cue.words.getOrNull(k - 1)?.text
    val next = cue.words.getOrNull(k + 1)?.text
    val word = cue.words[k].text
    val before = prev?.let { LaneText.width(it) + gap } ?: 0f
    val mid = LaneText.width(word)
    val total = before + mid + (next?.let { LaneText.width(it) + gap } ?: 0f)
    val x = x0 + maxOf(4f, minOf(((now - cue.start) * px).toFloat() - before - mid / 2, width - total - 4))
    prev?.let { laneText(it, x, Color.Black.copy(alpha = 0.4f)) }
    laneText(word, x + before, Color.Black)
    next?.let { laneText(it, x + before + mid + gap, Color.Black.copy(alpha = 0.4f)) }
}

/** The lime ends of a picked block in a lane, just outside it. */
@Composable
private fun LaneHandles(start: Double, end: Double, px: Float, y: Dp, height: Dp) {
    val w = TimelineMap.laneHandle
    for (leading in listOf(true, false)) Canvas(Modifier.zIndex(3f).unclamped().offset(x = (if (leading) (start * px).toFloat() - w else maxOf((end * px).toFloat(), (start * px).toFloat() + 4)).dp, y = y).size(w.dp, height)) {
        handleShape(Theme.accent, leading, !leading, 5f)
        val h = maxOf(6 * density, size.height * 0.42f)
        drawRoundRect(Color.Black.copy(alpha = 0.7f), Offset(size.width / 2 - density, (size.height - h) / 2), Size(2 * density, h), CornerRadius(density))
    }
}

// MARK: Layers

private val Overlay.icon: ImageVector
    get() = when {
        isText -> Icons.Filled.TextFields
        isAdjustment -> Icons.Filled.Tune
        sticker != null -> Icons.Filled.EmojiEmotions
        kind is OverlayKind.Video -> Icons.Filled.Videocam
        kind is OverlayKind.Image -> Icons.Filled.Image
        else -> Icons.Filled.AutoAwesome
    }

/** A text, picture, video, sticker or adjustment above the clips. */
@Composable
internal fun LayerBlock(model: EditorModel, tl: TimelineState, o: Overlay, px: Float, laneY: Dp, seen: ClosedFloatingPointRange<Double>) {
    val kind = model.pickKind
    val slipping = model.slip?.id == o.id
    val selected = o.id == model.selectedOverlayID && kind == null && model.slip == null
    val lift = tl.lift?.takeIf { it.id == o.id }
    // a layer of a Stack: framed like the Stack's clips (lime with the Stack picked, dashed when it is open)
    val owner = model.project.stack(ofLayer = o.id)
    val length = maxOf(o.duration, 10.0 / px)
    val piece = Piece.of(o.start, length, seen)
    val width = maxOf(4f, ((piece.b - piece.a) * px).toFloat())
    val x0 = (-piece.a * px).toFloat()
    val whole = (length * px).toFloat()
    val y = laneY + (lift?.dy ?: 0f).dp
    val dark = selected || slipping
    val ink = if (dark) Color.Black else Color.White
    val faded = kind != null && !(kind == PickKind.stack || kind == PickKind.stackLayers || model.applyPick?.target.let { it == PickTarget.layers || it == PickTarget.texts || it == PickTarget.any }) || model.slip != null && !slipping
    val name = if (o.isText) o.title.replace("\n", " ") else loc(o.title)
    val box = Modifier.unclamped().offset(x = ((o.start + piece.a) * px).dp, y = y).size(width.dp, LaneLayout.layer)
    Box(Modifier.zIndex(if (lift != null) 5f else if (selected) 1f else 0f).then(box).graphicsLayer { alpha = (if (o.isOff) 0.35f else 1f) * (if (faded) 0.3f else 1f) }
            .clip(RoundedCornerShape(5.dp)).semantics { contentDescription = name }) {
        val v = o.kind as? OverlayKind.Video
        val peaks = if (v == null || o.gifLoop != null || whole < 18) null else Waveforms.peaks(v.file)
        val wave = remember(peaks, o, piece, px) {
            val rt = o.curveRetime
            peaks?.let { waveColumns(it, WavePart(v!!.file, o.duration, 0.0, 0.0, v.inPoint, o.speed, rt, rt?.local(v.inPoint) ?: 0.0), piece, px) }
        }
        Canvas(Modifier.matchParentSize()) {
            if (o.isAdjustment) {
                drawRect(if (dark) Theme.accent else Marks.adjustTint)
                stripes(if (dark) Color.Black.copy(alpha = 0.16f) else Color.White.copy(alpha = 0.1f))
            } else drawRect(if (dark) Theme.accent else (if (o.isText) Marks.textTint else Marks.mediaTint).copy(alpha = 0.45f))
            wave?.let { waveform(it, ink.copy(alpha = if (o.volume < 0.01) 0.25f else 0.7f), 7f / 0.66f) }
        }
        if (piece.a * px < 2000) Row(Modifier.unclamped().offset(x = x0.dp).height(LaneLayout.layer).padding(horizontal = 5.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            // what the layer shows, so you see what you are editing
            LayerThumb.of(o)?.takeIf { whole > 26 }?.let { (id, load) ->
                val img by produceState<ImageBitmap?>(null, id) { value = load()?.asImageBitmap() }
                img?.let { Image(it, null, Modifier.offset(x = (-3).dp).size((22 * (o.aspect ?: 1.0)).coerceIn(14.0, 34.0).dp, 22.dp).clip(RoundedCornerShape(3.dp)), contentScale = ContentScale.Crop) }
            }
            if (owner != null) Icon(Icons.Filled.Layers, null, tint = ink, modifier = Modifier.size(10.dp))
            Icon(o.icon, null, tint = ink, modifier = Modifier.size(11.dp))
            Text(name, color = ink, fontSize = 10.sp, lineHeight = 12.sp, fontWeight = FontWeight.Bold, maxLines = 1, softWrap = false)
        }
        Canvas(Modifier.matchParentSize()) {
            o.gifLoop?.let { loopMarks(o.footageOrigin - o.start, it, if (v != null) o.speed else 1.0, piece, px) }
            for (k in o.keys) diamond((x0 + k.t * px).toFloat() * density, size.height / 2, 4 * density, if (selected) Color.Black else Theme.accent, edge = !selected)
            if (slipping) frame(if (model.slip?.atLimit == true) limitRed else Color.White, 2f, 5f)
            else if (kind == null && owner != null) frame(if (model.selectedStackID == owner.id) Theme.accent else Color.White.copy(alpha = 0.9f), 2f, 5f, if (owner.open) floatArrayOf(5f, 4f) else null)
            // a clip being swiped up: its copy, dashed until the finger lets go
            if (model.clipLift?.overlay?.id == o.id) frame(Theme.accent, 2f, 5f, floatArrayOf(5f, 4f))
        }
        if (o.isOff) OffBadge(Modifier.align(Alignment.TopEnd))
    }
    if (kind != null && !faded && !(model.applyPick?.target == PickTarget.texts && !o.isText))
        PickMark(source = model.applyPick?.source.let { it != null && (it == o.id || it == owner?.id) }, picked = model.pickedIDs.let { o.id in it || owner != null && owner.id in it }, 5f, box)
    if (selected && !model.locked) {
        LayerTrimGhost(model, o, px, y)
        LaneHandles(o.start, o.start + length, px, y, LaneLayout.layer)
    }
}

/** Trimming a layer: the part being cut away (red, like the clips), and for a video how far its footage reaches. */
@Composable
private fun LayerTrimGhost(model: EditorModel, o: Overlay, px: Float, y: Dp) {
    if (model.laneTrim?.first != o.id) return
    val was = model.laneSnapshot?.overlays?.firstOrNull { it.id == o.id } ?: return
    val v = o.kind as? OverlayKind.Video
    val most = o.maxDuration
    Canvas(Modifier.zIndex(2f).offset(y = y).size(1.dp, LaneLayout.layer)) {
        fun x(t: Double) = (t * px).toFloat()
        if (v != null && most != null) {
            val a = o.start - (o.curveRetime?.local(v.inPoint) ?: (v.inPoint / maxOf(o.speed, 0.05)))
            band(x(a), x(o.start + most) - x(a), Color.White.copy(alpha = 0.4f), 0.12f, 1f, 3f)
        }
        if (o.start > was.start + 0.001) band(x(was.start), x(o.start) - x(was.start), limitRed, 0.3f)
        if (o.end < was.end - 0.001) band(x(o.end), x(was.end) - x(o.end), limitRed, 0.3f)
    }
}

/** A lime line where a layer held and moved up or down will land: a new row between the others, or past either end. */
@Composable
internal fun LandingMark(model: EditorModel, l: LaneLift, rows: Int, px: Float, layersY: Dp) {
    val o = model.project.overlays.firstOrNull { it.id == l.id } ?: return
    val step = TimelineMap.layerStep
    val y = if (l.target < 0) -2f else if (l.target >= rows) rows * step - 2 else l.target * step + LaneLayout.layer.value / 2
    Box(Modifier.zIndex(6f).unclamped().offset(x = (o.start * px).dp, y = layersY + y.dp).size(maxOf(10f, minOf((o.duration * px).toFloat(), 4000f)).dp, 3.dp).background(Theme.accent, RoundedCornerShape(50)))
}

// MARK: Sounds

/** A sound below the clips: lime, its waveform dark green, fades as ramps, beats from the top. */
@Composable
internal fun SoundBlock(model: EditorModel, a: AudioItem, px: Float, y: Dp, seen: ClosedFloatingPointRange<Double>) {
    val kind = model.pickKind
    val slipping = model.slip?.id == a.id
    val selected = a.id == model.selectedAudioID && kind == null && model.slip == null
    val picking = model.applyPick?.target == PickTarget.sounds
    val length = maxOf(a.duration, 10.0 / px)
    val piece = Piece.of(a.start, length, seen)
    val x0 = (-piece.a * px).toFloat()
    val whole = (length * px).toFloat()
    val box = Modifier.unclamped().offset(x = ((a.start + piece.a) * px).dp, y = y).size(maxOf(4f, ((piece.b - piece.a) * px).toFloat()).dp, LaneLayout.sound)
    val faded = kind != null && !picking || model.slip != null && !slipping
    Box(Modifier.zIndex(if (selected) 1f else 0f).then(box).graphicsLayer { alpha = (if (a.isOff) 0.35f else 1f) * (if (faded) 0.3f else 1f) }
            .clip(RoundedCornerShape(5.dp)).background(Color.Black).semantics { contentDescription = a.name }) {
        val peaks = Waveforms.peaks(a.file)
        val wave = remember(peaks, a, piece, px) { peaks?.let { waveColumns(it, WavePart(a.file, a.duration, a.fades.first, a.fades.second, a.inPoint, a.speed), piece, px) } }
        // (the beats are known once they were listened for)
        val beats = remember(a, BeatCache.known(a.file), px, piece) { a.timelineMarks(px).map { ((it.s - a.start) * px).toFloat() + x0 to it.level } }
        Canvas(Modifier.matchParentSize()) {
            drawRect(Theme.accent.copy(alpha = if (selected || slipping) 1f else 0.78f))
            wave?.let { waveform(it, Marks.soundInk, size.height / density) }
            fadeRamp((a.fades.first * px).toFloat(), (a.fades.second * px).toFloat(), x0, x0 + whole)
            beatTicks(beats, Marks.soundInk)
            if (slipping) frame(if (model.slip?.atLimit == true) limitRed else Color.White, 2.5f, 5f)
        }
        if (piece.a * px < 2000) Row(Modifier.unclamped().offset(x = x0.dp).height(LaneLayout.sound).padding(horizontal = 5.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            Icon(if (a.volume < 0.01) Icons.AutoMirrored.Filled.VolumeOff else Icons.Filled.GraphicEq, null, tint = Color.Black, modifier = Modifier.size(12.dp))
            if (a.reverse != null) Icon(Icons.Filled.FastRewind, null, tint = Color.Black, modifier = Modifier.size(10.dp))
            if (a.speech != null) Icon(Icons.Filled.RecordVoiceOver, null, tint = Color.Black, modifier = Modifier.size(10.dp))
            Text(a.name, color = Color.Black, fontSize = 10.sp, lineHeight = 12.sp, fontWeight = FontWeight.Bold, maxLines = 1, softWrap = false)
        }
        if (a.isOff) OffBadge(Modifier.align(Alignment.TopEnd))
    }
    if (picking) PickMark(source = model.applyPick?.source == a.id, picked = a.id in model.pickedIDs, 5f, box)
    if (selected && !model.locked) LaneHandles(a.start, a.start + length, px, y, LaneLayout.sound)
}
