// Ported from Bombocut/Editor/TimelineView.swift (iOS 1.5.2): ruler, clip strip with a filmstrip, fixed center playhead, and
// the lanes in desktop order (captions, layers, clips, sound) showing what is where. The touches are in TimelineTouch.kt,
// what is under a finger in TimelineMap.kt, the blocks in TimelineBlocks.kt, their marks in TimelineMarks.kt.
package cz.krechler.bombocut.editor

import android.os.Build
import android.view.HapticFeedbackConstants
import android.view.View
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.wrapContentSize
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.systemGestureExclusion
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.ClosedCaption
import androidx.compose.material.icons.filled.Image
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.filled.TextFields
import androidx.compose.runtime.Composable
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.zIndex
import cz.krechler.bombocut.app.Fmt
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.app.locf
import cz.krechler.bombocut.engine.ThumbnailCache
import cz.krechler.bombocut.model.AudioItem
import cz.krechler.bombocut.model.QuickAction
import cz.krechler.bombocut.helper.HelperAnchor
import cz.krechler.bombocut.helper.helperAnchor
import cz.krechler.bombocut.model.cutButtonTime
import kotlin.math.floor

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
    fun layersLane(rows: Int, island: Boolean, overlay: Boolean = true): Dp =
        if (!island) stack(rows, layer) else maxOf(if (overlay) empty * 2 + gap else empty, stack(rows, layer))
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
    /** + Overlay held: a photo or video, or the GIFs (Bombo stickers). */
    val overlayItems: List<Pair<String, () -> Unit>> = emptyList(),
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

@Composable
fun TimelineView(model: EditorModel, tl: TimelineState, scrub: (Double) -> Unit, modifier: Modifier = Modifier,
                 pick: (String) -> Unit = {}, island: AddIsland? = null,
                 /** The + column keeps its place but hides (the folded Crop panel: the timeline is only to look at). */
                 islandHidden: Boolean = false,
                 /** A tool of the quick menu over the picked clip. */
                 quick: (QuickAction) -> Unit = {}) {
    val p = model.project
    // worked out once per change of the project, not on every step of playback (iOS 1.4.1)
    val layerRows = remember(p.overlays) { p.overlayRows() }
    val soundRows = remember(p.audio) { LaneLayout.soundRows(p.audio) }
    val place = remember(p) { TimelinePlaces(p) }
    // picking a new captions track: a dashed lane for it under the others (iOS captionGhostLane)
    val capH = LaneLayout.stack(p.captionTracks.size + (if (model.captionGhostLane) 1 else 0), LaneLayout.caption)
    val layH = LaneLayout.layersLane(layerRows.size, island != null, BasicMode.overlayLane(p))
    // the layer rows sit at the bottom of their lane, the lowest right above the clips
    val layRowsTop = layH - LaneLayout.stack(layerRows.size, LaneLayout.layer)
    // a voiceover is recording: its block gets a sound row of its own (iOS liveTake)
    val liveTake = model.voiceover?.recording == true
    val sndRows = soundRows.size + (if (liveTake) 1 else 0)
    val sndH = if (island == null) LaneLayout.stack(sndRows, LaneLayout.sound) else LaneLayout.soundLane(sndRows)
    fun withGap(h: Dp) = if (h > 0.dp) h + LaneLayout.gap else 0.dp
    val layersY = LaneLayout.top + withGap(capH) + layRowsTop
    val stripY = LaneLayout.top + withGap(capH) + withGap(layH)
    val soundsY = stripY + LaneLayout.strip + LaneLayout.gap
    val view = LocalView.current
    val scope = rememberCoroutineScope()
    val touch = remember(model, tl) { TimelineTouch(model, tl) }
    touch.map = remember(p) { TimelineMap(p, place, layerRows, soundRows, LaneTops(LaneLayout.top.value, layersY.value, stripY.value, soundsY.value)) }
    touch.scrub = scrub
    touch.open = pick
    SideEffect {
        tl.scope = scope
        model.pxPerSec = tl.pxPerSec.toDouble()
        model.tick = { view.knock(it) }
    }
    BoxWithConstraints(
        modifier
            .fillMaxWidth()
            .height(stripY + LaneLayout.strip + withGap(sndH) + 16.dp)
            .background(Theme.bg)
            .clipToBounds()
            .onGloballyPositioned { touch.coordinates = it }
            // (a drag that starts at the side of the screen belongs to the timeline, not to Android's back swipe)
            .systemGestureExclusion()
            .then(touch.on(Modifier))
            .timelineWheel(model, tl, scrub),
    ) {
        tl.width = maxWidth.value
        val center = maxWidth / 2
        val px = tl.pxPerSec
        val moving = tl.reorder
        // where timeline 0 sits, read only when drawing or placing: during playback the lanes slide as one piece and
        // nothing on them is built again
        val zero = { center - (tl.view(model) * px).dp }
        Ruler(zero, px, place.duration)
        // Project BPM: beats and bars as faint lines behind the lanes, a lime notch per bar (iOS TempoGridView)
        p.tempo?.takeIf { it.on }?.let { TempoGrid(it, zero, px, place.duration) }
        // only what is near the screen is built (a screen to spare on either side), in steps of half a screen
        val half = maxWidth.value / 2
        val page by remember(px, half) { derivedStateOf { floor(tl.view(model) * px / half).toInt() } }
        val seen = TimelinePlaces.seen(page, half, px)
        fun shown(a: Double, b: Double) = b >= seen.start && a <= seen.endInclusive
        Box(Modifier.matchParentSize().graphicsLayer { translationX = zero().toPx() }) {
            // where the clips, captions, layers and sounds are, for Bombo (only when there are some)
            LaneMark(HelperAnchor.editorClips, 0.0, place.duration, px, stripY, LaneLayout.strip)
            p.captionTracks.flatMap { it.cues }.let { c -> if (c.isNotEmpty()) LaneMark(HelperAnchor.editorCaptions, c.minOf { it.start }, c.maxOf { it.end }, px, LaneLayout.top, capH) }
            if (p.overlays.isNotEmpty()) LaneMark(HelperAnchor.editorLayers, p.overlays.minOf { it.start }, p.overlays.maxOf { it.end }, px, layersY, layH - layRowsTop)
            if (p.audio.isNotEmpty()) LaneMark(HelperAnchor.editorSounds, p.audio.minOf { it.start }, p.audio.maxOf { it.end }, px, soundsY, LaneLayout.stack(soundRows.size, LaneLayout.sound))
            ClipStrip(model, tl, place, px, stripY, seen)
            if (moving == null) {
                CaptionLanes(model, tl, px, seen)
                // picking where captions go (CaptionTrackPicker): the part they will cover, dashed, on the picked track or a new lane
                model.captionTrackPickRange?.let { r ->
                    val k = model.captionTrackPick?.choice ?: p.captionTracks.size
                    CaptionPickMark((r.start * px).dp, ((r.endInclusive - r.start) * px).dp, LaneLayout.top + (LaneLayout.caption + LaneLayout.rowGap.dp) * k, LaneLayout.caption,
                                    label = if (model.captionGhostLane) loc("New track") else null)
                }
                // layers: the higher row is drawn on top, the lowest sits right above the clips
                layerRows.forEachIndexed { r, row ->
                    val y = layersY + (LaneLayout.layer + LaneLayout.rowGap.dp) * r
                    for (o in row) if (model.selectedOverlayID == o.id || model.clipLift?.overlay?.id == o.id || shown(o.start, o.end)) key(o.id) { LayerBlock(model, tl, o, px, y, seen) }
                }
                tl.lift?.takeIf { l -> l.target != l.row }?.let { l -> LandingMark(model, l, layerRows.size, px, layersY) }
                // sound below the clips
                soundRows.forEachIndexed { r, row ->
                    val y = soundsY + (LaneLayout.sound + LaneLayout.rowGap.dp) * r
                    for (a in row) if (model.selectedAudioID == a.id || shown(a.start, a.end)) key(a.id) { SoundBlock(model, a, px, y, seen) }
                }
                if (liveTake) VoiceoverLiveRow(model, px, soundsY + (LaneLayout.sound + LaneLayout.rowGap.dp) * soundRows.size, LaneLayout.sound)
            }
            // the edge a dragged block snapped to (a clip's start being trimmed: the strip slid, the line goes on the edge as drawn)
            model.snapTime?.let { t -> SnapLine(Modifier.zIndex(6f).unclamped().offset(x = ((t + tl.headShift(model)) * px).dp - 7.dp)) }
        }
        // export part (iOS 1.5 08): the dashed line on the ruler, its marks, the timeline dimmed outside it
        if (island != null && moving == null) p.exportPart?.let { r -> ExportRangeLayer(model, r, zero, px, active = model.pickKind == null && model.slip == null) }
        // the fixed playhead
        val busy = moving != null || model.trim != null || model.roll != null || model.laneTrim != null
        Canvas(Modifier.offset(x = center - 4.dp, y = 18.dp).width(8.dp).fillMaxHeight().graphicsLayer { alpha = if (busy) 0.25f else 1f }) {
            drawRect(Color.Black.copy(alpha = 0.35f), Offset(size.width / 2 - 2 * density, 4 * density), Size(4 * density, size.height))
            drawCircle(Color.White, 4 * density, Offset(size.width / 2, 4 * density))
            drawRect(Color.White, Offset(size.width / 2 - density, 4 * density), Size(2 * density, size.height))
        }
        // the + column (iOS addIsland): it stays put, clips and lanes slide under it
        // picking a subject to follow: only the picture and the clips stay alive, the column hides (iOS trackPick)
        if (island != null && model.trackPick == null && !islandHidden) {
            // picking clips, layers, sounds or a captions track, or slipping: faded and asleep (iOS model.pick)
            val dim = model.pickKind != null || model.captionTrackPick != null || model.slip != null || busy
            IslandColumn(model, island, capTracks = p.captionTracks.size, layersY = LaneLayout.top + withGap(capH), layH = layH,
                         stripY = stripY, sndH = sndH, dim = dim, pick = pick)
        }
        // the quick menu over the picked clip or Stack
        if (moving == null && !busy && model.pickKind == null) QuickMenuLayer(model, place, zero, px, maxWidth, stripY, quick)
    }
}

/** A knock in the finger (iOS haptics). */
private fun View.knock(t: Tick) {
    val new = Build.VERSION.SDK_INT >= 30
    performHapticFeedback(when (t) {
        Tick.select -> HapticFeedbackConstants.CLOCK_TICK
        Tick.light -> HapticFeedbackConstants.VIRTUAL_KEY
        Tick.medium -> HapticFeedbackConstants.LONG_PRESS
        Tick.rigid -> HapticFeedbackConstants.CONTEXT_CLICK
        Tick.success -> if (new) HapticFeedbackConstants.CONFIRM else HapticFeedbackConstants.VIRTUAL_KEY
        Tick.warning -> if (new) HapticFeedbackConstants.REJECT else HapticFeedbackConstants.LONG_PRESS
    })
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
    val overlay = BasicMode.overlayLane(model.project)
    val half = if (overlay) (layH - LaneLayout.gap) / 2 else layH
    IslandTile(layersY, half, "Text", Icons.Filled.TextFields, dim) { if (on) island.text() }
    if (overlay) IslandTile(layersY + half + LaneLayout.gap, half, "Overlay", Icons.Filled.Image, dim, held = island.overlayItems) { if (on) island.overlay() }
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
private fun IslandTile(y: Dp, height: Dp, label: String, icon: androidx.compose.ui.graphics.vector.ImageVector?, dim: Boolean,
                       /** Held: this menu (iOS: + Overlay also offers the GIFs). */
                       held: List<Pair<String, () -> Unit>> = emptyList(), tap: () -> Unit) {
    val t by rememberUpdatedState(tap)
    val menu by rememberUpdatedState(held.isNotEmpty() && !dim)
    var open by remember { mutableStateOf(false) }
    IslandTileFace(y, height, label, icon, dim, Modifier.pointerInput(Unit) { detectTapGestures(onLongPress = { if (menu) open = true else t() }) { t() } })
    Box(Modifier.offset(x = 8.dp, y = y + height)) {
        androidx.compose.material3.DropdownMenu(open, { open = false }) {
            for ((name, a) in held) androidx.compose.material3.DropdownMenuItem({ androidx.compose.material3.Text(loc(name)) }, { open = false; a() })
        }
    }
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

/** The seconds between two labels of the ruler: about 70 dp apart (iOS RulerView). */
fun rulerStep(px: Float): Double = listOf(0.1, 0.2, 0.5, 1.0, 2.0, 5.0, 10.0, 15.0, 30.0, 60.0, 120.0, 300.0).firstOrNull { it * px >= 70 } ?: 600.0

fun rulerLabel(t: Double, step: Double): String =
    if (step < 1) Fmt.cFixed(t, 1) else Fmt.duration(t).replace(".0s", "s")

@Composable
private fun Ruler(zero: () -> Dp, px: Float, duration: Double) {
    Canvas(Modifier.fillMaxWidth().height(LaneLayout.top)) {
        val start = zero().toPx()
        val step = rulerStep(px)
        // only what is on the screen
        val a = maxOf(0.0, (-start / density / px).toDouble())
        val b = minOf(duration + step, (size.width - start) / density.toDouble() / px)
        var k = floor(a / step).toLong()
        while (k * step <= b) {
            val t = k * step
            val x = start + (t * px).toFloat() * density
            drawRect(Color.White.copy(alpha = 0.35f), Offset(x, size.height - 6 * density), Size(density, 6 * density))
            laneText(rulerLabel(t, step), x / density + 3, Color.White.copy(alpha = 0.5f), size.height - 12 * density)
            val dot = x + (step / 2 * px).toFloat() * density
            drawCircle(Color.White.copy(alpha = 0.25f), density, Offset(dot, size.height - 3 * density))
            k++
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
        is cz.krechler.bombocut.model.OverlayKind.Unknown -> o.sticker?.let { (id, c) -> "$id$c" to suspend { cz.krechler.bombocut.engine.Stickers.bitmap(id, c, cz.krechler.bombocut.engine.Stickers.stillMoment(id), 96) } }
        else -> null
    }
}

/** Lets a block be as wide as its time, not the screen: Compose would cut a size wider than the timeline's box down to
 *  it, so a long clip, layer or sound ended early on the screen while its end handle sat at the real end. */
internal fun Modifier.unclamped(): Modifier = wrapContentSize(Alignment.TopStart, unbounded = true)
