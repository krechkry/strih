// Ported in part from Bombocut/Editor/TimelineView.swift (iOS ad3827a): ruler, clip strip with a filmstrip,
// fixed center playhead, pinch zoom, drag to scrub, tap to select, ripple trim handles, and the lanes in desktop
// order (captions, layers, clips, sound) showing what is where.
// Layers and sounds: tap to pick, slide to move, drag the lime ends to trim. Not yet: caption lines, hold-to-reorder, transitions, stacks, snapping lines, slip.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.zIndex
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.contentDescription
import cz.krechler.bombocut.model.cutButtons
import cz.krechler.bombocut.model.edgeButtons
import androidx.compose.ui.draw.clipToBounds
import cz.krechler.bombocut.model.cutButtonTime
import androidx.compose.foundation.gestures.detectDragGesturesAfterLongPress
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.wrapContentSize
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.composed
import androidx.compose.ui.Alignment
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.ClosedCaption
import androidx.compose.material.icons.filled.Image
import androidx.compose.material.icons.filled.TextFields
import cz.krechler.bombocut.app.locf
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.engine.ThumbnailCache
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.helper.HelperAnchor
import cz.krechler.bombocut.helper.helperAnchor
import cz.krechler.bombocut.engine.timelineBeats
import cz.krechler.bombocut.model.AudioItem
import cz.krechler.bombocut.model.Clip
import kotlin.math.roundToInt

object LaneLayout {
    val top = 26.dp      // ruler
    val strip = 60.dp    // clips
    val gap = 4.dp
    val caption = 18.dp  // one caption track
    val layer = 26.dp    // one row of layers
    val sound = 28.dp    // one row of sounds
    val empty = 20.dp    // the sound lane with nothing in it yet: room for its + (iOS LaneLayout.empty)
    const val rowGap = 3f

    /** Sounds in rows: one that overlaps the row's last goes on the next row. */
    fun soundRows(list: List<AudioItem>): List<List<AudioItem>> {
        val rows = mutableListOf<MutableList<AudioItem>>()
        for (a in list.sortedBy { it.start }) {
            val r = rows.firstOrNull { it.last().end <= a.start + 1e-6 }
            if (r != null) r.add(a) else rows.add(mutableListOf(a))
        }
        return rows
    }

    fun stack(n: Int, row: Dp): Dp = if (n == 0) 0.dp else row * n + (rowGap * (n - 1)).dp

    /** The sound lane is always there (iOS lanes.music): its rows, or an empty lane for the + beside it. */
    fun soundLane(rows: Int): Dp = if (rows == 0) empty else stack(rows, sound)

    /** The layers lane with the + column beside it (iOS lanes.layers): its rows, but always room for the
     *  column's two + (Text and Overlay, Android has no basic mode so the Overlay + is always there). */
    fun layersLane(rows: Int, island: Boolean): Dp =
        if (!island) stack(rows, layer) else maxOf(empty * 2 + gap, stack(rows, layer))
}

/**
 * The fixed column left of the timeline (iOS EditorView addIsland): one + per lane, each on the lane it adds to.
 * A captions mark beside each captions track (tap: that track in the Captions panel; hold: Edit captions /
 * New captions track), + Text and + Overlay beside the layers, a big + beside the clips (Photos / Files) and
 * + sound beside the sound row (Add sound's items and Sound library). Clips and lanes slide under it.
 */
class AddIsland(
    val text: () -> Unit,
    val overlay: () -> Unit,
    val clipItems: List<Pair<String, () -> Unit>>,
    val soundItems: List<Pair<String, () -> Unit>>,
    /** The Captions panel is open (the active track's mark is lime). */
    val captionsOpen: Boolean = false,
) {
    companion object {
        /** Add clips: our gallery (the system photo picker) or the Files app (iOS addMenuItems). */
        fun clipItems(photos: () -> Unit, files: () -> Unit): List<Pair<String, () -> Unit>> =
            listOf("Photos" to photos, "Files" to files)
        /** A captions mark's menu (held): iOS Menu items. */
        val captionMenu = listOf("Edit captions", "New captions track")
        const val width = 42
    }
}

/** Where everything sits on the timeline, worked out once per change of the project (iOS 1.4.1 slotXs: asking for each
 *  cut walked all the clips before it on every step of playback). */
class TimelinePlaces(p: cz.krechler.bombocut.model.Project) {
    val lengths = p.clips.map { it.duration }
    val starts = p.clipStarts
    val duration = p.duration
    /** The middle of each cut's button (k: between clip k and k + 1). */
    val cuts = (0 until maxOf(0, p.clips.size - 1)).map { p.cutButtonTime(it) }

    companion object {
        /** The seconds built for the half screen `page` the playhead is in: what is on the screen and a screen's half to spare. */
        fun seen(page: Int, half: Float, px: Float): ClosedFloatingPointRange<Double> =
            ((page - 2) * half / px).toDouble()..((page + 3) * half / px).toDouble()
    }
}

/** Timeline state that only the strip needs: zoom (points per second of timeline). */
class TimelineState { var pxPerSec by mutableStateOf(60f) }

@Composable
fun TimelineView(model: EditorModel, tl: TimelineState, scrub: (Double) -> Unit, modifier: Modifier = Modifier,
                 pick: (String) -> Unit = {}, island: AddIsland? = null,
                 /** The + column keeps its place but hides (the folded Crop panel: the timeline is only to look at). */
                 islandHidden: Boolean = false) {
    val density = LocalDensity.current
    val p = model.project
    // worked out once per change of the project, not on every step of playback (iOS 1.4.1)
    val layerRows = remember(p) { p.overlayRows() }
    val soundRows = remember(p.audio) { LaneLayout.soundRows(p.audio) }
    val place = remember(p) { TimelinePlaces(p) }
    // picking a new captions track: a dashed lane for it under the others (iOS captionGhostLane)
    val capH = LaneLayout.stack(p.captionTracks.size + (if (model.captionGhostLane) 1 else 0), LaneLayout.caption)
    val layH = LaneLayout.layersLane(layerRows.size, island != null)
    // the layer rows sit at the bottom of their lane, the lowest right above the clips
    val layRowsTop = layH - LaneLayout.stack(layerRows.size, LaneLayout.layer)
    val sndH = if (island == null) LaneLayout.stack(soundRows.size, LaneLayout.sound) else LaneLayout.soundLane(soundRows.size)
    fun withGap(h: Dp) = if (h > 0.dp) h + LaneLayout.gap else 0.dp
    val stripY = LaneLayout.top + withGap(capH) + withGap(layH)
    BoxWithConstraints(
        modifier
            .fillMaxWidth()
            .height(stripY + LaneLayout.strip + withGap(sndH) + 16.dp)
            .background(Theme.bg)
            // two fingers: zoom; one finger sideways: scrub (the strip moves under the fixed playhead)
            .pointerInput(Unit) {
                detectTransformGestures { _, pan, zoom, _ ->
                    if (zoom != 1f) tl.pxPerSec = (tl.pxPerSec * zoom).coerceIn(8f, 600f)
                    if (pan.x != 0f) {
                        val dpPerSec = tl.pxPerSec * density.density
                        scrub((model.currentTime - pan.x / dpPerSec).coerceIn(0.0, model.duration))
                    }
                }
            }
            // a tap on an empty spot lets go of everything, a Stack too (iOS 4e76acc1)
            .pointerInput(Unit) { detectTapGestures { model.selectedClipID = null; model.selectedOverlayID = null; model.selectedAudioID = null; model.selectedCue = null; model.selectedStackID = null; model.mergePick = null } },
    ) {
        val center = maxWidth / 2
        val px = tl.pxPerSec
        // where timeline 0 sits, read only when drawing or placing: during playback the lanes slide as one piece and
        // nothing on them is built again
        val zero = { center - (model.currentTime * px).dp }
        Ruler(zero, px, place.duration)
        // Project BPM: beats and bars as faint lines behind the lanes, a lime notch per bar (iOS TempoGridView)
        model.project.tempo?.takeIf { it.on }?.let { TempoGrid(it, zero, px, place.duration) }
        // only what is near the screen is built (a screen to spare on either side), in steps of half a screen
        val half = maxWidth.value / 2
        val page by remember(px, half) { androidx.compose.runtime.derivedStateOf { kotlin.math.floor(model.currentTime * px / half).toInt() } }
        val seen = TimelinePlaces.seen(page, half, px)
        fun shown(a: Double, b: Double) = b >= seen.start && a <= seen.endInclusive
        Box(Modifier.matchParentSize().offset { IntOffset(zero().roundToPx(), 0) }) {
        val x0 = 0.dp
        val starts = place.starts
        // where the clips, captions, layers and sounds are, for Bombo (only when there are some)
        LaneMark(HelperAnchor.editorClips, 0.0, p.duration, px, stripY, LaneLayout.strip)
        p.captionTracks.flatMap { it.cues }.let { c -> if (c.isNotEmpty()) LaneMark(HelperAnchor.editorCaptions, c.minOf { it.start }, c.maxOf { it.end }, px, LaneLayout.top, capH) }
        if (p.overlays.isNotEmpty()) LaneMark(HelperAnchor.editorLayers, p.overlays.minOf { it.start }, p.overlays.maxOf { it.end }, px, LaneLayout.top + withGap(capH) + layRowsTop, layH - layRowsTop)
        if (p.audio.isNotEmpty()) LaneMark(HelperAnchor.editorSounds, p.audio.minOf { it.start }, p.audio.maxOf { it.end }, px, stripY + LaneLayout.strip + LaneLayout.gap, LaneLayout.stack(soundRows.size, LaneLayout.sound))
        model.project.clips.forEachIndexed { i, c ->
            if (shown(starts[i], starts[i] + place.lengths[i])) androidx.compose.runtime.key(c.id) {
                ClipBlock(model, c, x0 + (starts[i] * px).dp, (place.lengths[i] * px).toFloat(), px, stripY, starts[i], seen)
            }
        }
        // Stacks: a lime bar over their clips (brighter when the Stack is picked), iOS shows them as one block
        for (st in model.project.stacks) {
            val (a, b) = model.project.stackTime(st) ?: continue
            Box(Modifier.unclamped().offset(x = x0 + (a * px).dp, y = stripY - 7.dp).size(((b - a) * px).dp, 4.dp)
                .background(Theme.accent.copy(alpha = if (model.selectedStackID == st.id || model.applyPick?.picked?.contains(st.id) == true) 1f else 0.55f), RoundedCornerShape(2.dp)))
        }
        // nothing picked: a round button on each cut (on the transition's middle when there is one), grey = plain
        // cut, tap opens the transitions with None picked; white = a transition, tap opens it (iOS cutButtons, 1.5 10)
        if (model.showCutButtons) for (b in remember(p, px) { p.cutButtons(px.toDouble()) }) {
            if (!shown(starts[b.cut + 1], starts[b.cut + 1])) continue
            val hit = cz.krechler.bombocut.model.CutButtons.hitSize.dp
            CutTransitionButton(b.hasTransition,
                Modifier.offset(x = x0 + (place.cuts[b.cut] * px).dp - hit / 2, y = stripY + (LaneLayout.strip - hit) / 2).helperAnchor(HelperAnchor.editorCut)
                    .zIndex(3f)) { model.quickTransition(b.cut); pick("transition") }
        }
        // the video's two ends: half a button, the way in from black / out to black (iOS 19)
        if (model.showCutButtons) for (b in remember(p, px) { p.edgeButtons(px.toDouble()) }) {
            val hit = cz.krechler.bombocut.model.CutButtons.hitSize.dp
            val end = place.duration
            val x = if (b.start) x0 else x0 + (end * px).dp - hit / 2
            CutTransitionButton(b.hasTransition,
                Modifier.offset(x = x, y = stripY + (LaneLayout.strip - hit) / 2).helperAnchor(HelperAnchor.editorFadeIn, on = b.start).zIndex(3f),
                half = if (b.start) Half.START else Half.END) { model.quickEdgeTransition(b.start); pick("transition") }
        }
        // picking where a transition goes (Transition > Apply to > Pick cuts): a dashed box on every cut between two
        // clips, tap it to pick that cut; the cut the panel is on carries a star (iOS 1.4.1 cutPickMarks)
        model.applyPick?.takeIf { it.cuts }?.let { pk ->
            for (k in 1 until model.project.clips.size) {
                if (!shown(starts[k], starts[k])) continue
                val id = model.project.clips[k].id
                CutPickMark(source = pk.source == id, picked = id in pk.picked,
                            Modifier.offset(x = x0 + (starts[k] * px).dp - 22.dp, y = stripY - 4.dp).zIndex(3f)) {
                    model.applyPick = model.applyPick?.tapped(id)
                }
            }
        }
        // captions on top, one lane per track
        p.captionTracks.forEachIndexed { k, caps ->
            val y = LaneLayout.top + (LaneLayout.caption + LaneLayout.rowGap.dp) * k
            caps.cues.forEach { cue ->
                if (shown(cue.start, cue.end)) androidx.compose.runtime.key(cue.id) { LaneBlock(x0 + (cue.start * px).dp, ((cue.end - cue.start) * px).toFloat(), y, LaneLayout.caption,
                          Theme.accent.copy(alpha = if (p.activeCaption == k) 0.4f else 0.22f), cue.text, Color.White,
                          selected = model.selectedCue == (k to cue.id), off = cue.disabled == true || caps.isOff) {
                    // tap a line: its words in the panel
                    // tap 1 picks the line, tap 2 edits it (iOS tapCaption)
                    if (model.selectedCue == (k to cue.id)) { model.setActiveCaption(k); model.captionsGenerator = false; model.captionFocus = cue.id; pick("captions") } else { model.pauseAsk += 1; model.selectCue(k, cue.id); model.bringPlayhead(cue.start, cue.end, 0.01) }
                } }
            }
        }
        // picking where captions go (CaptionTrackPicker): the part they will cover, dashed, on the picked track or a new lane
        model.captionTrackPickRange?.let { r ->
            val k = model.captionTrackPick?.choice ?: p.captionTracks.size
            val y = LaneLayout.top + (LaneLayout.caption + LaneLayout.rowGap.dp) * k
            CaptionPickMark(x0 + (r.start * px).dp, ((r.endInclusive - r.start) * px).dp, y, LaneLayout.caption,
                            label = if (model.captionGhostLane) loc("New track") else null)
        }
        // layers: the higher row is drawn on top, the lowest sits right above the clips
        layerRows.forEachIndexed { r, row ->
            val y = LaneLayout.top + withGap(capH) + layRowsTop + (LaneLayout.layer + LaneLayout.rowGap.dp) * r
            row.forEach { o -> if (model.selectedOverlayID == o.id || model.clipLift?.overlay?.id == o.id || shown(o.start, o.end)) androidx.compose.runtime.key(o.id) {
                LaneBlock(x0 + (o.start * px).dp, (o.duration * px).toFloat(), y, LaneLayout.layer,
                          Theme.panel2, if (o.isText) o.title else loc(o.title), Color.White,
                          selected = model.selectedOverlayID == o.id || model.stackLayersPick?.second?.contains(o.id) == true || model.stackPick?.contains(o.id) == true ||
                              model.stackLayersPick == null && model.selectedStack?.layerIDs?.contains(o.id) == true ||
                              model.applyPick?.let { it.target != PickTarget.sounds && it.target != PickTarget.clips && (it.source == o.id || o.id in it.picked) } == true,
                          px = px, off = o.isOff, keys = o.keys.map { it.t }, dashed = model.clipLift?.overlay?.id == o.id,
                          thumb = LayerThumb.of(o),
                          drag = LaneDragHandler({ model.laneDragBegan() }, { m, dt -> model.dragOverlay(o.id, m, dt, reach = 10.0 / px) }, { model.laneDragEnded() })) {
                    if (model.selectedOverlayID == o.id) model.selectOverlay(null)
                    else {
                        val stackBefore = model.selectedStackID
                        model.selectOverlay(o.id)
                        // only a real pick moves the playhead (a tap in a pick mode just adds or takes away)
                        if (model.selectedOverlayID == o.id) model.bringPlayhead(o.start, o.end, 0.05)
                        else if (model.selectedStackID != stackBefore) model.bringPlayheadToPick()
                    }
                }
            } }
        }
        // sound below the clips
        soundRows.forEachIndexed { r, row ->
            val y = stripY + LaneLayout.strip + LaneLayout.gap + (LaneLayout.sound + LaneLayout.rowGap.dp) * r
            row.forEach { a -> if (model.selectedAudioID == a.id || shown(a.start, a.end)) androidx.compose.runtime.key(a.id) {
                LaneBlock(x0 + (a.start * px).dp, (a.duration * px).toFloat(), y, LaneLayout.sound,
                          Color(0xFF1F6F4A), a.name, Color.White, selected = model.selectedAudioID == a.id ||
                              model.applyPick?.let { it.target == PickTarget.sounds && (it.source == a.id || a.id in it.picked) } == true, px = px, off = a.isOff,
                          drag = LaneDragHandler({ model.laneDragBegan() }, { m, dt -> model.dragAudio(a.id, m, dt, reach = 10.0 / px) }, { model.laneDragEnded() })) {
                    if (model.selectedAudioID == a.id) model.selectAudio(null) else { model.selectAudio(a.id); if (model.selectedAudioID == a.id) model.bringPlayhead(a.start, a.end, 0.05) }
                }
                // beat ticks on the sound (iOS BeatTicks)
                for (b in a.timelineBeats) if (shown(b, b)) {
                    Box(Modifier.offset(x = x0 + (b * px).dp - 0.5.dp, y = y + LaneLayout.sound - 7.dp).size(1.5.dp, 6.dp)
                        .background(Theme.accent))
                }
            } }
        }
        }
        // export part (iOS 1.5 08): the dashed line on the ruler, its marks, the timeline dimmed outside it
        if (island != null) model.project.exportPart?.let { r -> ExportRangeLayer(model, r, zero, px, active = model.applyPick == null) }
        // the fixed playhead
        Box(Modifier.offset(x = center - 1.dp).width(2.dp).fillMaxHeight().background(Color.White))
        // the + column (iOS addIsland): it stays put, clips and lanes slide under it
        // picking a subject to follow: only the picture and the clips stay alive, the column hides (iOS trackPick)
        if (island != null && model.trackPick == null && !islandHidden) {
            // picking clips, layers, sounds or a captions track: faded and asleep (iOS model.pick)
            val picking = model.applyPick != null || model.stackPick != null || model.stackLayersPick != null || model.captionTrackPick != null
            IslandColumn(model, island, capTracks = p.captionTracks.size, layersY = LaneLayout.top + withGap(capH), layH = layH,
                         stripY = stripY, sndH = sndH, dim = picking, pick = pick)
        }
    }
}

@Composable
private fun IslandColumn(model: EditorModel, island: AddIsland, capTracks: Int, layersY: Dp, layH: Dp, stripY: Dp, sndH: Dp,
                         dim: Boolean, pick: (String) -> Unit) {
    val on = !dim
    Box(Modifier.offset(y = LaneLayout.top).width(68.dp).height(stripY + LaneLayout.strip + LaneLayout.gap + sndH + 10.dp - LaneLayout.top).helperAnchor(HelperAnchor.editorAdd)
        .background(androidx.compose.ui.graphics.Brush.horizontalGradient(0f to Theme.bg, 0.62f to Theme.bg, 1f to Theme.bg.copy(alpha = 0f)))
        .graphicsLayer { alpha = if (dim) 0.3f else 1f })
    // captions at the top, one mark per track
    for (k in 0 until capTracks) {
        val y = LaneLayout.top + (LaneLayout.caption + LaneLayout.rowGap.dp) * k
        CaptionMark(y, lit = (island.captionsOpen && model.project.activeCaption == k) || model.selectedCue?.first == k, dim = dim, label = locf("Captions track %lld", k + 1),
                    open = { if (on) pick(model.openCaptionTrackFromLane(k)) }, new = { if (on) pick(model.newCaptionTrackFromLane()) })
    }
    // the layers: + Text and + Overlay, at the bottom of the lane
    val half = (layH - LaneLayout.gap) / 2
    IslandTile(layersY, half, "Text", Icons.Filled.TextFields, dim) { if (on) island.text() }
    IslandTile(layersY + half + LaneLayout.gap, half, "Overlay", Icons.Filled.Image, dim) { if (on) island.overlay() }
    IslandMenuTile(stripY, LaneLayout.strip, "Add", null, island.clipItems, dim, dividerBeforeLast = false)
    IslandMenuTile(stripY + LaneLayout.strip + LaneLayout.gap, sndH, "Add sound", Icons.Filled.MusicNote, island.soundItems, dim,
                   dividerBeforeLast = true)
}

@Composable
private fun IslandTileFace(y: Dp, height: Dp, label: String, icon: androidx.compose.ui.graphics.vector.ImageVector?, dim: Boolean,
                           gestures: Modifier) {
    val big = icon == null
    val shape = RoundedCornerShape(if (big) 12.dp else 7.dp)
    Box(Modifier.offset(x = 8.dp, y = y).size(AddIsland.width.dp, maxOf(height, 18.dp))
            .graphicsLayer { alpha = if (dim) 0.3f else 1f }
            .clip(shape).background(Theme.panel2).border(1.dp, Color.White.copy(alpha = 0.08f), shape)
            .semantics { contentDescription = loc(label) }
            .then(gestures),
        contentAlignment = Alignment.Center) {
        if (icon != null) Row(verticalAlignment = Alignment.CenterVertically) {
            androidx.compose.material3.Icon(Icons.Filled.Add, null, tint = Color.White.copy(alpha = 0.85f), modifier = Modifier.size(10.dp))
            androidx.compose.material3.Icon(icon, null, tint = Color.White.copy(alpha = 0.85f), modifier = Modifier.size(12.dp))
        } else androidx.compose.material3.Icon(Icons.Filled.Add, null, tint = Color.White, modifier = Modifier.size(24.dp))
    }
}

@Composable
private fun IslandTile(y: Dp, height: Dp, label: String, icon: androidx.compose.ui.graphics.vector.ImageVector?, dim: Boolean, tap: () -> Unit) {
    val t by rememberUpdatedState(tap)
    IslandTileFace(y, height, label, icon, dim, Modifier.pointerInput(Unit) { detectTapGestures { t() } })
}

@Composable
private fun IslandMenuTile(y: Dp, height: Dp, label: String, icon: androidx.compose.ui.graphics.vector.ImageVector?,
                           items: List<Pair<String, () -> Unit>>, dim: Boolean, dividerBeforeLast: Boolean) {
    var open by remember { mutableStateOf(false) }
    Box(Modifier.offset(y = y)) {
        IslandTileFace(0.dp, height, label, icon, dim, Modifier.pointerInput(dim) { detectTapGestures { if (!dim) open = true } })
        androidx.compose.material3.DropdownMenu(open, { open = false }, offset = androidx.compose.ui.unit.DpOffset(8.dp, 0.dp)) {
            items.forEachIndexed { k, (t, a) ->
                if (dividerBeforeLast && k == items.size - 1) androidx.compose.material3.HorizontalDivider()
                androidx.compose.material3.DropdownMenuItem({ androidx.compose.material3.Text(loc(t)) }, { open = false; a() })
            }
        }
    }
}

/** The mark beside a captions lane (lime while that track is open in the panel): tap opens it, hold shows the menu. */
@Composable
private fun CaptionMark(y: Dp, lit: Boolean, dim: Boolean, label: String, open: () -> Unit, new: () -> Unit) {
    var menu by remember { mutableStateOf(false) }
    val o by rememberUpdatedState(open)
    Box(Modifier.offset(x = 8.dp, y = y)) {
        Box(Modifier.size(AddIsland.width.dp, LaneLayout.caption)
                .graphicsLayer { alpha = if (dim) 0.3f else 1f }
                .clip(RoundedCornerShape(5.dp)).background(if (lit) Theme.accent else Theme.panel2)
                .border(1.dp, Color.White.copy(alpha = if (lit) 0f else 0.08f), RoundedCornerShape(5.dp))
                .semantics { contentDescription = label }
                .pointerInput(dim) { detectTapGestures(onTap = { o() }, onLongPress = { if (!dim) menu = true }) },
            contentAlignment = Alignment.Center) {
            androidx.compose.material3.Icon(Icons.Filled.ClosedCaption, null,
                tint = if (lit) Color.Black else Color.White.copy(alpha = 0.85f), modifier = Modifier.size(13.dp))
        }
        androidx.compose.material3.DropdownMenu(menu, { menu = false }) {
            androidx.compose.material3.DropdownMenuItem({ androidx.compose.material3.Text(loc(AddIsland.captionMenu[0])) }, { menu = false; open() })
            androidx.compose.material3.DropdownMenuItem({ androidx.compose.material3.Text(loc(AddIsland.captionMenu[1])) }, { menu = false; new() })
        }
    }
}

@Composable
private fun TempoGrid(tempo: cz.krechler.bombocut.model.ProjectTempo, zero: () -> Dp, px: Float, end: Double) {
    val least = tempoLeast(tempo, px)
    if (least >= 3) return
    Canvas(Modifier.fillMaxWidth().fillMaxHeight()) {
        val start = zero().toPx()
        val t0 = maxOf(0.0, (-start / density / px).toDouble())
        val t1 = minOf(end, ((size.width - start) / density / px).toDouble())
        if (t1 <= t0) return@Canvas
        for (m in tempo.marks(t0, t1)) if (m.level >= least) {
            val x = start + (m.t * px).toFloat() * density
            val a = if (m.level == 2) 0.16f else if (m.level == 1) 0.07f else 0.035f
            drawLine(Color.White.copy(alpha = a), Offset(x, 20 * density), Offset(x, size.height), strokeWidth = density)
            if (m.level == 2) drawLine(Theme.accent.copy(alpha = 0.8f), Offset(x, 0f), Offset(x, 7 * density), strokeWidth = 2 * density)
        }
    }
}

/** The weakest mark level still readable at this zoom (3 = none at all), iOS TempoGridView.least. */
fun tempoLeast(tempo: cz.krechler.bombocut.model.ProjectTempo, pxPerSec: Float, minGap: Float = 6f): Int {
    val n = tempo.note ?: 4
    val beatPx = (tempo.beat * pxPerSec).toFloat()
    val barPx = beatPx * maxOf(1, tempo.beatsPerBar)
    if (n >= 8 && beatPx / (n / 4) >= minGap) return 0
    if (n == 2 && beatPx * 2 >= minGap) return 1
    if (n >= 4 && beatPx >= minGap) return 1
    return if (barPx >= minGap) 2 else 3
}

@Composable
private fun Ruler(zero: () -> Dp, px: Float, duration: Double) {
    val step = when { px >= 120 -> 0.5; px >= 40 -> 1.0; px >= 15 -> 5.0; else -> 10.0 }
    Canvas(Modifier.fillMaxWidth().height(LaneLayout.top)) {
        val start = zero().toPx()
        // only the ticks on the screen
        val first = maxOf(0.0, kotlin.math.floor((-10 - start) / density / px / step) * step)
        val last = minOf(duration + 0.001, (size.width + 10 - start) / density.toDouble() / px)
        var t = first
        while (t <= last) {
            val x = start + (t * px).toFloat() * density
            if (x > -10 && x < size.width + 10) {
                val major = Math.round(t / step) % 2 == 0L
                drawLine(Theme.muted, Offset(x, size.height - (if (major) 10f else 5f) * density), Offset(x, size.height), strokeWidth = density)
            }
            t += step
        }
    }
}

@Composable
private fun LaneBlock(x: Dp, widthDp: Float, y: Dp, height: Dp, fill: Color, label: String, ink: Color,
                      selected: Boolean = false, px: Float = 60f, drag: LaneDragHandler? = null, off: Boolean = false,
                      /** The layer's keyframes (seconds from its start), small diamonds along the bottom. */
                      keys: List<Double> = emptyList(),
                      /** A clip being swiped up: its copy, dashed until the finger lets go. */
                      dashed: Boolean = false,
                      /** A picture, video, GIF or sticker layer: a small picture of it at the start (iOS 1.5 05). */
                      thumb: Pair<String, suspend () -> android.graphics.Bitmap?>? = null,
                      tap: (() -> Unit)? = null) {
    val w = maxOf(4f, widthDp - 1).dp
    Box(
        Modifier
            .unclamped()
            .offset(x = x, y = y)
            .size(w, height)
            // disabled: faded (iOS)
            .graphicsLayer { alpha = if (off) 0.35f else 1f }
            .clip(RoundedCornerShape(4.dp))
            .background(fill)
            .border(if (selected) 2.dp else 0.dp, if (selected) Theme.accent else Color.Transparent, RoundedCornerShape(4.dp))
            .then(if (dashed) Modifier.drawBehind {
                drawRoundRect(Theme.accent, cornerRadius = androidx.compose.ui.geometry.CornerRadius(4.dp.toPx()),
                    style = androidx.compose.ui.graphics.drawscope.Stroke(4.dp.toPx(), pathEffect =
                        androidx.compose.ui.graphics.PathEffect.dashPathEffect(floatArrayOf(5.dp.toPx(), 4.dp.toPx()))))
            } else Modifier)
            .then(if (tap != null) Modifier.pointerInput(tap) { detectTapGestures { tap() } } else Modifier)
            // picked: slide it sideways to move it (iOS: select first, then hold and slide)
            .then(if (selected && drag != null) Modifier.laneDrag(drag, LaneDrag.move, px) else Modifier),
        contentAlignment = Alignment.CenterStart,
    ) {
        val pic = thumb?.let { (key, load) ->
            val img by produceState<ImageBitmap?>(null, key) { value = load()?.asImageBitmap() }
            img
        }
        pic?.let { Image(it, null, Modifier.size(height, height), contentScale = ContentScale.Crop) }
        androidx.compose.material3.Text(label, color = ink, maxLines = 1,
            fontSize = androidx.compose.ui.unit.TextUnit(10f, androidx.compose.ui.unit.TextUnitType.Sp),
            fontWeight = androidx.compose.ui.text.font.FontWeight.Bold,
            modifier = Modifier.offset(x = if (pic != null) height + 4.dp else 5.dp))
        if (keys.isNotEmpty()) Canvas(Modifier.matchParentSize()) {
            val y = size.height - 5.dp.toPx(); val r = 3.5.dp.toPx()
            for (k in keys) {
                val cx = (k * px).toFloat() * density
                val path = androidx.compose.ui.graphics.Path().apply { moveTo(cx, y - r); lineTo(cx + r, y); lineTo(cx, y + r); lineTo(cx - r, y); close() }
                drawPath(path, Color.White)
            }
        }
    }
    if (selected && drag != null) {
        // lime ends just outside the block: drag them to trim
        val e = 14.dp
        Box(Modifier.offset(x = x - e, y = y).size(e, height)
            .background(Theme.accent, RoundedCornerShape(topStart = 4.dp, bottomStart = 4.dp))
            .laneDrag(drag, LaneDrag.head, px))
        Box(Modifier.offset(x = x + w, y = y).size(e, height)
            .background(Theme.accent, RoundedCornerShape(topEnd = 4.dp, bottomEnd = 4.dp))
            .laneDrag(drag, LaneDrag.tail, px))
    }
}

/** What a lane drag does: began, moved by `dt` seconds since it began (move / head / tail), ended. */
class LaneDragHandler(val began: () -> Unit, val changed: (LaneDrag, Double) -> Unit, val ended: () -> Unit)

// the block redraws while it moves: the gesture keeps going with the newest handler (keyed only by its kind)
private fun Modifier.laneDrag(h: LaneDragHandler, mode: LaneDrag, px: Float): Modifier = composed {
    val handler by rememberUpdatedState(h)
    val scale by rememberUpdatedState(px)
    pointerInput(mode) {
        var dx = 0f
        detectHorizontalDragGestures(
            onDragStart = { dx = 0f; handler.began() },
            onDragEnd = { handler.ended() },
            onDragCancel = { handler.ended() },
        ) { change, amount ->
            change.consume()
            dx += amount / density
            handler.changed(mode, (dx / scale).toDouble())
        }
    }
}

@Composable
private fun ClipBlock(model: EditorModel, c: Clip, x: Dp, widthDp: Float, px: Float, stripY: Dp, start: Double,
                      /** The part of the timeline (seconds) near the screen: the filmstrip is only there. */
                      seen: ClosedFloatingPointRange<Double>) {
    // picked: the clip itself, a clip chosen for a new Stack, or a clip of the picked Stack (lime border on each)
    val inStack = model.selectedStackID?.let { id -> model.project.stacks.firstOrNull { it.id == id }?.clipIDs?.contains(c.id) } == true
    val cutting = model.applyPick?.cuts == true   // picking cuts: no clip is outlined, they only step back
    val selected = model.selectedClipID == c.id && !cutting || model.stackPick?.contains(c.id) == true || model.captionPick?.contains(c.id) == true || model.applyPick?.let { !it.cuts && (it.source == c.id || c.id in it.picked || model.project.stack(c.id)?.id?.let { sid -> sid in it.picked || sid == it.source } == true) } == true || inStack
    val shape = RoundedCornerShape(6.dp)
    val tileW = (LaneLayout.strip.value * (c.aspect ?: (9.0 / 16)).toFloat()).coerceIn(24f, 110f)
    val tiles = maxOf(1, kotlin.math.ceil(widthDp / tileW).toInt())
    // hold and drag a clip to put it somewhere else (iOS HoldToDrag on the main strip): it follows the finger,
    // lifted, and lands in the gap its middle is nearest to
    var lift by androidx.compose.runtime.remember(c.id) { androidx.compose.runtime.mutableFloatStateOf(0f) }
    var held by androidx.compose.runtime.remember(c.id) { androidx.compose.runtime.mutableStateOf(false) }
    val density = LocalDensity.current.density
    val haptic = androidx.compose.ui.platform.LocalHapticFeedback.current
    // where the clip is in the window: a new row of layers pushes the clips down under a finger that stands still
    val at = remember(c.id) { arrayOfNulls<androidx.compose.ui.layout.LayoutCoordinates>(1) }
    val scale by rememberUpdatedState(px)
    Box(
        Modifier
            .unclamped()
            .offset(x = x, y = stripY)
            .onGloballyPositioned { at[0] = it }
            .zIndex(if (held) 2f else 0f)
            .graphicsLayer { translationX = lift; alpha = if (c.isOff) 0.35f else 1f; if (held) { scaleY = 1.08f; alpha = 0.9f } }
            .pointerInput(c.id) {
                detectDragGesturesAfterLongPress(
                    onDragStart = { held = true; lift = 0f; if (model.selectedClipID != c.id) model.tapClip(c.id) },
                    onDrag = { change, amount -> change.consume(); lift += amount.x },
                    onDragEnd = {
                        val p = model.project
                        val from = p.clips.indexOfFirst { it.id == c.id }
                        if (from >= 0) {
                            val starts = p.clipStarts
                            val mid = starts[from] + p.clips[from].duration / 2 + lift / density / px
                            // a clip before it stays before while its end is left of the moved clip's middle, a clip
                            // after it comes before once its start is: half the clip's own width past a neighbour swaps
                            var to = 0
                            p.clips.forEachIndexed { j, o ->
                                if (j < from && starts[j] + o.duration <= mid) to++
                                if (j > from && starts[j] < mid) to++
                            }
                            model.moveClip(from, to)
                        }
                        held = false; lift = 0f
                    },
                    onDragCancel = { held = false; lift = 0f },
                )
            }
            .size(widthDp.dp, LaneLayout.strip)
            .clip(shape)
            .background(Theme.panel2)
            .border(if (selected) 2.5.dp else 0.dp, if (selected) Theme.accent else Color.Transparent, shape)
            .pointerInput(c.id) { detectTapGestures {
                val before = model.selectedClipID to model.selectedStackID
                model.tapClip(c.id)
                if ((model.selectedClipID to model.selectedStackID) != before) model.bringPlayheadToPick()
            } }
            // a straight swipe up on the picked clip copies it as an overlay (iOS swipeUp): up a little and the copy is
            // there, sideways moves it, back down takes it away, letting go keeps it
            .pointerInput(c.id) {
                awaitEachGesture {
                    val down = awaitFirstDown(requireUnconsumed = false)
                    if (model.selectedClipID != c.id || model.applyPick != null || model.captionPick != null || model.stackPick != null) return@awaitEachGesture
                    fun root(p: Offset) = at[0]?.takeIf { it.isAttached }?.localToRoot(p) ?: p
                    val from = root(down.position)
                    var mine = false
                    var done = false
                    try {
                        while (!done) {
                            val ev = awaitPointerEvent()
                            val ch = ev.changes.firstOrNull { it.id == down.id } ?: break
                            // held for a reorder, or another finger is down (zoom): not a swipe
                            if (!mine && (held || ch.isConsumed || ev.changes.size > 1)) break
                            val d = (root(ch.position) - from) / density
                            if (!mine) {
                                if (d.getDistance() > 6 && (d.y > 0 || kotlin.math.abs(d.x) > -d.y)) break
                                mine = d.y < -6
                            }
                            if (!mine) { if (!ch.pressed) break; continue }
                            ch.consume()
                            if (!ch.pressed) { model.liftEnd(keep = true); done = true; break }
                            when (LiftStep.of(model.clipLift != null, d.y)) {
                                LiftStep.begin -> if (model.liftBegin(c.id)) haptic.performHapticFeedback(androidx.compose.ui.hapticfeedback.HapticFeedbackType.LongPress)
                                LiftStep.drop -> model.liftEnd(keep = false)
                                LiftStep.none -> {}
                            }
                            if (model.clipLift != null) model.liftMove((d.x / scale).toDouble(), reach = 10.0 / scale)
                        }
                    } finally { if (mine && !done) model.liftEnd(keep = false) }
                }
            },
    ) {
        Box {
            val rt = remember(c) { c.retime }
            val from = kotlin.math.floor((seen.start - start) * px / tileW).toInt().coerceIn(0, tiles - 1)
            val to = kotlin.math.ceil((seen.endInclusive - start) * px / tileW).toInt().coerceIn(from, tiles - 1)
            for (k in from..to) androidx.compose.runtime.key(k) {
                // the frame shown at the middle of the tile (follows speed curves)
                val local = ((k + 0.5) * tileW / px).coerceAtMost(rt.outDuration)
                val src = rt.source(local)
                val img by produceState<ImageBitmap?>(null, c.mediaFile, (src * 4).roundToInt()) {
                    value = ThumbnailCache.image(c.mediaFile, src, 160)?.asImageBitmap()
                }
                Box(Modifier.offset(x = (k * tileW).dp).size(tileW.dp, LaneLayout.strip)) {
                    img?.let { Image(it, null, Modifier.size(tileW.dp, LaneLayout.strip), contentScale = ContentScale.Crop) }
                }
            }
        }
        // a GIF clip: a small lime mark where each whole loop ends (iOS 1.5 05), the edge catches there
        c.loop?.takeIf { it > 0.05 }?.let { loop ->
            Canvas(Modifier.matchParentSize()) {
                var k = 1
                while (c.inPoint + k * loop < c.outPoint - 1e-3 && k < 200) {
                    val x = (c.retime.local(c.inPoint + k * loop) * px).toFloat() * density
                    drawRect(Theme.accent, androidx.compose.ui.geometry.Offset(x - density, size.height - 10 * density), androidx.compose.ui.geometry.Size(2 * density, 10 * density))
                    k++
                }
            }
        }
        // keyframes as small diamonds along the bottom (iOS: the clip's keyframe marks), lime on the one under the playhead
        if (c.keyframes.isNotEmpty()) Canvas(Modifier.matchParentSize()) {
            for (kf in c.keyframes) {
                val x = (c.retime.local(kf.t) * px).toFloat() * density
                val y = size.height - 9 * density
                val r = 5 * density
                val path = androidx.compose.ui.graphics.Path().apply {
                    moveTo(x, y - r); lineTo(x + r, y); lineTo(x, y + r); lineTo(x - r, y); close()
                }
                drawPath(path, Color.White)
                drawPath(path, Color.Black, style = androidx.compose.ui.graphics.drawscope.Stroke(width = density))
            }
        }
        // picking cuts: every clip only steps back, the cuts carry the marks
        if (model.applyPick?.cuts == true) Box(Modifier.matchParentSize().background(Color.Black.copy(alpha = 0.45f)))
        c.speedLabel?.let {
            androidx.compose.material3.Text(it, color = Color.Black, fontSize = androidx.compose.ui.unit.TextUnit(10f, androidx.compose.ui.unit.TextUnitType.Sp),
                modifier = Modifier.align(Alignment.TopStart).background(Theme.accent, RoundedCornerShape(bottomEnd = 4.dp)).offsetPad())
        }
    }
    if (model.selectedClipID == c.id && !cutting) {
        TrimHandle(model, c, x, leading = true, px, stripY)
        TrimHandle(model, c, x + widthDp.dp, leading = false, px, stripY)
    }
}

private fun Modifier.offsetPad() = this.then(Modifier.offset { IntOffset(0, 0) })

@Composable
private fun TrimHandle(model: EditorModel, c: Clip, edgeX: Dp, leading: Boolean, px: Float, stripY: Dp) {
    var dx by remember { mutableStateOf(0f) }
    val w = 16.dp
    Box(
        Modifier
            .offset(x = if (leading) edgeX - w else edgeX, y = stripY)
            .size(w, LaneLayout.strip).helperAnchor(HelperAnchor.editorTrim, on = !leading)
            .background(Theme.accent, RoundedCornerShape(if (leading) 6.dp else 0.dp, if (leading) 0.dp else 6.dp, if (leading) 0.dp else 6.dp, if (leading) 6.dp else 0.dp))
            .pointerInput(c.id, leading) {
                detectHorizontalDragGestures(
                    onDragStart = { dx = 0f; model.trimBegan(c.id) },
                    onDragEnd = { model.trimEnded() },
                    onDragCancel = { model.trimEnded() },
                ) { _, amount ->
                    dx += amount / density
                    model.trimChanged(c.id, leading, (dx / px).toDouble(), reach = 10.0 / px)
                }
            },
        contentAlignment = Alignment.Center,
    ) { Box(Modifier.size(3.dp, 22.dp).background(Color.Black, RoundedCornerShape(2.dp))) }
}

/** One cut while picking where a transition goes: a dashed lime box around the join. Picked: filled, with a tick. The
 *  cut the transition comes from: a star. */
@Composable
private fun CutPickMark(source: Boolean, picked: Boolean, modifier: Modifier, tap: () -> Unit) {
    val t by rememberUpdatedState(tap)
    Box(modifier.size(44.dp, LaneLayout.strip + 8.dp).pointerInput(Unit) { detectTapGestures { t() } }
            .semantics { contentDescription = loc(if (picked) "Selected" else "Tap the cuts between clips") },
        contentAlignment = Alignment.Center) {
        Canvas(Modifier.width(22.dp).fillMaxHeight()) {
            val r = androidx.compose.ui.geometry.CornerRadius(6.dp.toPx())
            drawRoundRect(if (picked) Theme.accent else Color.Black.copy(alpha = 0.55f), cornerRadius = r)
            drawRoundRect(Theme.accent.copy(alpha = if (picked || source) 1f else 0.8f), cornerRadius = r,
                style = androidx.compose.ui.graphics.drawscope.Stroke(2.dp.toPx(), pathEffect = if (picked) null
                    else androidx.compose.ui.graphics.PathEffect.dashPathEffect(floatArrayOf(4.dp.toPx(), 3.dp.toPx()))))
        }
        if (picked || source) androidx.compose.material3.Text(if (picked) "✓" else "★", color = if (picked) Color.Black else Theme.accent,
            fontSize = androidx.compose.ui.unit.TextUnit(12f, androidx.compose.ui.unit.TextUnitType.Sp), fontWeight = androidx.compose.ui.text.font.FontWeight.Black)
    }
}

private enum class Half { START, END }

/** The round button on a cut (iOS 19 CutTransitionButton / CutBallFace): a disc with a circle whose left half is filled
 *  (one picture giving way to the other). Grey for a plain cut, white when there is a transition. On the video's start
 *  or end only half of it: its flat side on the edge, the way in from black / out to black. */
@Composable
private fun CutTransitionButton(filled: Boolean, modifier: Modifier, half: Half? = null, tap: () -> Unit) {
    val hit = cz.krechler.bombocut.model.CutButtons.hitSize.dp
    val size = cz.krechler.bombocut.model.CutButtons.size.dp
    val label = when (half) {
        Half.START -> if (filled) "Edit the way in" else "Add a fade from black"
        Half.END -> if (filled) "Edit the way out" else "Add a fade to black"
        null -> if (filled) "Edit transition" else "Add transition"
    }
    Box(modifier.size(if (half == null) hit else hit / 2, hit).then(if (half == null) Modifier.clip(androidx.compose.foundation.shape.CircleShape) else Modifier.clipToBounds())
            .pointerInput(filled, half) { detectTapGestures { tap() } }
            .semantics { contentDescription = loc(label) },
        contentAlignment = when (half) { Half.START -> Alignment.CenterStart; Half.END -> Alignment.CenterEnd; null -> Alignment.Center }) {
        androidx.compose.foundation.Canvas(Modifier.size(size).offset(x = when (half) { Half.START -> -size / 2; Half.END -> size / 2; null -> 0.dp })) {
            val r = this.size.minDimension / 2
            val c = center
            val ink = if (filled) Color.Black else Color.White.copy(alpha = 0.85f)
            drawCircle(Color.Black.copy(alpha = 0.35f), r + 1.5f, c)
            drawCircle(if (filled) Color.White else Color(0.32f, 0.32f, 0.32f), r, c)
            val sw = 1.6.dp.toPx()
            val inner = r - 6.dp.toPx()
            drawCircle(ink, inner, c, style = androidx.compose.ui.graphics.drawscope.Stroke(sw))
            // the left half filled, the right half empty
            drawArc(ink, 90f, 180f, true, androidx.compose.ui.geometry.Offset(c.x - inner, c.y - inner),
                    androidx.compose.ui.geometry.Size(inner * 2, inner * 2))
        }
    }
}

/** The small picture at the start of a layer's block (iOS 1.5 05): a picture or GIF, a video's first frame, a sticker. */
object LayerThumb {
    fun of(o: cz.krechler.bombocut.model.Overlay): Pair<String, suspend () -> android.graphics.Bitmap?>? = when (val k = o.kind) {
        is cz.krechler.bombocut.model.OverlayKind.Image -> k.file to suspend {
            kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
                runCatching {
                    val f = cz.krechler.bombocut.model.Paths.mediaFile(k.file)
                    val b = android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds = true }
                    android.graphics.BitmapFactory.decodeFile(f.path, b)
                    var sample = 1
                    while (maxOf(b.outWidth, b.outHeight) / sample > 160) sample *= 2
                    android.graphics.BitmapFactory.decodeFile(f.path, android.graphics.BitmapFactory.Options().apply { inSampleSize = sample })
                }.getOrNull()
            }
        }
        is cz.krechler.bombocut.model.OverlayKind.Video -> "${k.file}@${o.sourceTime(o.start)}" to suspend { ThumbnailCache.image(k.file, o.sourceTime(o.start), 120) }
        is cz.krechler.bombocut.model.OverlayKind.Unknown -> o.sticker?.let { (id, c) -> "$id$c" to suspend { cz.krechler.bombocut.engine.Stickers.bitmap(id, c, 0.0, 96) } }
        else -> null
    }
}

/** Marks a lane's place for Bombo (HelperAnchors): it draws nothing and takes no touches. */
@Composable
private fun LaneMark(id: String, from: Double, to: Double, px: Float, y: Dp, height: Dp) =
    Box(Modifier.unclamped().offset(x = (from * px).dp, y = y).size(((to - from) * px).dp, height).helperAnchor(id))

/** Lets a block be as wide as its time, not the screen: Compose would cut a size wider than the timeline's box down to
 *  it, so a long clip, layer or sound ended early on the screen while its end handle sat at the real end. */
private fun Modifier.unclamped(): Modifier = wrapContentSize(Alignment.TopStart, unbounded = true)
