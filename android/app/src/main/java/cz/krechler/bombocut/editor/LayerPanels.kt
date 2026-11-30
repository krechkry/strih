// The layer, sound and transition panels, ported from Bombocut/Editor/OverlaySheet.swift (Animation, Blend, Speed
// tabs, AnimEditor), Sheets.swift (VolumeSheet for a video layer), MotionBlurSheet.swift (ClipAnimSheet: the
// transition picker for a cut and a clip's own way in / out), BeatsSheet.swift, and the Slip bar of EditorView.swift
// (iOS 1.3.2). Not yet: Apply to (pick clips / layers), Behind subject, the panels' own undo / redo, playing the
// animation once after a pick (the playhead goes there instead).
package cz.krechler.bombocut.editor

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.VolumeUp
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Block
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.East
import androidx.compose.material.icons.filled.FlashOn
import androidx.compose.material.icons.filled.GridOn
import androidx.compose.material.icons.filled.Vibration
import androidx.compose.material.icons.filled.WbSunny
import androidx.compose.material.icons.filled.Gradient
import androidx.compose.material.icons.filled.North
import androidx.compose.material.icons.filled.South
import androidx.compose.material.icons.filled.VolumeOff
import androidx.compose.material.icons.filled.Waves
import androidx.compose.material.icons.filled.West
import androidx.compose.material.icons.filled.ZoomIn
import androidx.compose.material.icons.filled.ZoomOut
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Fmt
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.fmt
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.app.locf
import cz.krechler.bombocut.engine.BeatCache
import cz.krechler.bombocut.model.AnimPair
import cz.krechler.bombocut.model.BeatGrid
import cz.krechler.bombocut.model.BlendMode
import cz.krechler.bombocut.model.LayerEdits
import cz.krechler.bombocut.model.MotionAnim
import cz.krechler.bombocut.model.OverlayKind
import kotlin.math.abs
import kotlin.math.log10
import kotlin.math.pow
import kotlin.math.roundToInt

// MARK: Parts

/** iOS MotionAnim.icon, in Material symbols. */
fun MotionAnim.icon(): ImageVector = when (this) {
    MotionAnim.none -> Icons.Filled.Block
    MotionAnim.fade -> Icons.Filled.Gradient
    MotionAnim.slideUp -> Icons.Filled.North
    MotionAnim.slideDown -> Icons.Filled.South
    MotionAnim.slideLeft -> Icons.Filled.West
    MotionAnim.slideRight -> Icons.Filled.East
    MotionAnim.pop -> Icons.Filled.AutoAwesome
    MotionAnim.zoomIn -> Icons.Filled.ZoomIn
    MotionAnim.zoomOut -> Icons.Filled.ZoomOut
    MotionAnim.smooth -> Icons.Filled.Waves
}

fun cz.krechler.bombocut.model.CutStyleKind.icon(): ImageVector = when (this) {
    cz.krechler.bombocut.model.CutStyleKind.flash -> Icons.Filled.FlashOn
    cz.krechler.bombocut.model.CutStyleKind.shake -> Icons.Filled.Vibration
    cz.krechler.bombocut.model.CutStyleKind.lightLeak -> Icons.Filled.WbSunny
    cz.krechler.bombocut.model.CutStyleKind.glitch -> Icons.Filled.GridOn
}

@Composable
private fun SectionTitle(title: String) {
    Text(loc(title), color = Theme.muted, fontWeight = FontWeight.Bold)
}

@Composable
fun PanelTitle(title: String, trailing: String? = null) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(loc(title), color = Color.White, fontWeight = FontWeight.Black, fontSize = 20.sp, modifier = Modifier.weight(1f))
        trailing?.let { Text(it, color = Theme.muted, fontWeight = FontWeight.Bold) }
    }
}

/** A capsule button, lime when on (iOS pill). `title` is shown as it is (translate it first). */
@Composable
fun Pill(title: String, on: Boolean, modifier: Modifier = Modifier, action: () -> Unit) {
    Text(title, color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold, maxLines = 1,
         textAlign = TextAlign.Center,
         modifier = modifier.background(if (on) Theme.accent else Theme.panel2, RoundedCornerShape(50))
             .clickable(onClick = action).padding(horizontal = 14.dp, vertical = 9.dp))
}

/** An icon over a label in a rounded tile (the animation and transition choices). */
@Composable
private fun ChoiceTile(icon: ImageVector, title: String, on: Boolean, width: Int = 72, action: () -> Unit) {
    Column(
        Modifier.width(width.dp).height(58.dp).background(if (on) Theme.accent else Theme.panel2, RoundedCornerShape(12.dp))
            .clickable(onClick = action),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center,
    ) {
        val ink = if (on) Color.Black else Color.White
        Icon(icon, null, tint = ink, modifier = Modifier.size(18.dp))
        Spacer(Modifier.height(5.dp))
        Text(title, color = ink, fontSize = 11.sp, fontWeight = FontWeight.Bold, maxLines = 1)
    }
}

/**
 * iOS AnimEditor: the way in and the way out, each a row of choices with its length (0.1 s up to 2 s, at most half
 * the block). `only`: just the way in (true) or out (false). `set` is one undo step; the length is set on release.
 */
@Composable
fun AnimEditor(anim: AnimPair, maxLength: Double, only: Boolean? = null, choices: List<MotionAnim> = MotionAnim.animations,
               set: (AnimPair) -> Unit) {
    if (only != false) AnimRow("In", anim.inAnim, anim.inDur, maxLength, choices,
                               { a -> set(anim.copy(inAnim = a)) }, { d -> set(anim.copy(inDur = d)) })
    if (only != true) AnimRow("Out", anim.outAnim, anim.outDur, maxLength, choices,
                              { a -> set(anim.copy(outAnim = a)) }, { d -> set(anim.copy(outDur = d)) })
}

@Composable
private fun AnimRow(title: String, current: MotionAnim, duration: Double, maxLength: Double, choices: List<MotionAnim>,
                    pick: (MotionAnim) -> Unit, dur: (Double) -> Unit) {
    var d by remember(title, duration) { mutableStateOf(duration) }
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row {
            Text(loc(title), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
            if (current != MotionAnim.none) Text(fmt("%.1fs", d), color = Color.White, fontWeight = FontWeight.Bold)
        }
        Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            for (a in choices) ChoiceTile(a.icon(), loc(a.title), current == a) { pick(a) }
        }
        if (current != MotionAnim.none) {
            val top = maxOf(0.2, minOf(2.0, maxLength / 2))
            BSlider(d.coerceIn(0.1, top), 0.1..top, { d = it }, { dur(d) })
        }
    }
}

// MARK: Layer: Animation (the toolbar's Transition), Blend (Composite), Speed, Volume

/** The picked layer's way in and out (iOS OverlaySheet's Animation tab; an adjustment layer only fades). */
@Composable
fun LayerAnimSheet(model: EditorModel, scrub: (Double) -> Unit) {
    val o = model.selectedOverlay ?: return
    PanelTitle(if (o.isAdjustment) "Transition" else "Animation", Fmt.duration(o.duration))
    AnimEditor(if (o.isAdjustment) o.anim.fadesOnly else o.anim, o.duration,
               choices = if (o.isAdjustment) listOf(MotionAnim.none, MotionAnim.fade) else MotionAnim.animations) { a ->
        val inChanged = a.inAnim != o.anim.inAnim || a.inDur != o.anim.inDur
        model.setOverlayAnim(a)
        // the playhead goes where the change shows (iOS plays the layer once)
        if (inChanged) scrub(o.start) else scrub(maxOf(o.start, o.end - minOf(a.outDur, o.duration / 2) - 0.05))
    }
}

/** iOS OverlaySheet's Blend tab (Composite): blend mode and opacity (keyframed at the playhead when it has keyframes). */
@Composable
fun CompositeSheet(model: EditorModel) {
    val o = model.selectedOverlay ?: return
    val now = o.pose(model.currentTime).second
    var op by remember(o.id, now) { mutableStateOf(now) }
    PanelTitle(if (o.isAdjustment) "Opacity" else "Blend", Fmt.duration(o.duration))
    if (!o.isAdjustment) {
        SectionTitle("Blend")
        Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            for (b in BlendMode.entries) Pill(loc(b.title), o.blend == b) { model.setOverlayBlend(b) }
        }
        // the text and picture layer is drawn over the video as one picture, the video layers by Media3's compositor:
        // neither mixes other than normally yet (the iPhone app shows the blend of the same project)
        if (o.blend != BlendMode.normal)
            Text(loc("Android draws this layer as Normal for now. The iPhone app shows the blend."), color = Theme.muted,
                 fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
    }
    Row {
        SectionTitle("Opacity")
        Spacer(Modifier.weight(1f))
        Text("${(op * 100).roundToInt()} %", color = Color.White, fontWeight = FontWeight.Bold)
    }
    BSlider(op, (if (o.isAdjustment) 0.0 else 0.05)..1.0, { op = it }, { model.setOverlayOpacity(op) })
    if (o.isAdjustment)
        Text(loc("Changes everything under it: the clips and the layers in the rows below. Layers above it stay as they are."),
             color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Pill(loc("Duplicate"), false) { model.duplicateOverlay(o.id) }
        Pill(loc("Delete"), false) { model.deleteOverlay(o.id) }
    }
}

private val layerSpeedTicks = listOf(0.25, 0.5, 1.0, 2.0, 4.0)

/** iOS OverlaySheet's Speed tab: 0.1x to 10x on a log slider that snaps to the ticks; the footage stays, the length follows. */
@Composable
fun LayerSpeedSheet(model: EditorModel) {
    val o = model.selectedOverlay ?: return
    if (o.kind !is OverlayKind.Video) return
    var speed by remember(o.id, o.speed) { mutableStateOf<Double?>(null) }
    val v = speed ?: o.speed
    val full = if (o.isCurved) o.sourceTime(o.end) - o.sourceTime(o.start) else o.duration * o.speed
    PanelTitle("Speed")
    if (o.isCurved) Text(loc("Plays the speed curve of its clip. Pick a speed to replace it."), color = Theme.accent,
                         fontWeight = FontWeight.Bold, fontSize = 13.sp)
    Row(verticalAlignment = Alignment.Bottom) {
        Text(Fmt.speed(v), color = Color.White, fontSize = 44.sp, fontWeight = FontWeight.Black)
        Spacer(Modifier.weight(1f))
        Text(Fmt.duration(o.duration) + " → " + Fmt.duration(full / maxOf(v, 0.01)), color = Theme.muted, fontWeight = FontWeight.Bold)
    }
    BSlider(log10(maxOf(v, 0.1)), -1.0..1.0, { x ->
        var s = 10.0.pow(x)
        for (t in layerSpeedTicks) if (abs(log10(t) - x) < 0.025) s = t
        speed = Math.round(s * 100) / 100.0
    }, { speed?.let { model.setOverlaySpeed(it) }; speed = null })
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        for (t in layerSpeedTicks) Pill(Fmt.speed(t), !o.isCurved && abs(v - t) < 0.001, Modifier.weight(1f)) {
            speed = null; model.setOverlaySpeed(t)
        }
    }
    Text(loc("The video overlay plays faster or slower; its sound keeps its pitch."), color = Theme.muted,
         fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
}

/** iOS VolumeSheet for a video layer: just its volume. */
@Composable
fun LayerVolumeSheet(model: EditorModel) {
    val o = model.selectedOverlay ?: return
    var vol by remember(o.id, o.volume) { mutableStateOf(o.volume) }
    Row {
        Text(loc("Volume"), color = Color.White, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
        Text("${(vol * 100).roundToInt()} %", color = Theme.muted)
    }
    Row(verticalAlignment = Alignment.CenterVertically) {
        Icon(if (vol < 0.01) Icons.Filled.VolumeOff else Icons.AutoMirrored.Filled.VolumeUp, loc("Volume"),
             tint = Color.White, modifier = Modifier.clickable {
                 val n = if (vol < 0.01) 1.0 else 0.0; vol = n; model.setOverlayVolume(n)
             }.padding(end = 12.dp))
        Box(Modifier.weight(1f)) { BSlider(vol, 0.0..1.0, { vol = it }, { model.setOverlayVolume(vol) }) }
    }
}

// MARK: Transition (iOS ClipAnimSheet)

/**
 * The picked clip's start or end. With a clip next to it there: the transition between the two (kind and length);
 * at the start or end of the video: the clip's own way in from black or out to black.
 */
@Composable
fun TransitionSheet(model: EditorModel, scrub: (Double) -> Unit) {
    val i = model.selectedIndex ?: return
    val n = model.project.clips.size
    val ui = model.layerUi
    val start = ui.transitionAtStart
    PanelTitle("Transition")
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        EdgeButton(true, i > 0, start, Modifier.weight(1f)) { model.openTransitionEdge(true, scrub) }
        EdgeButton(false, i + 1 < n, !start, Modifier.weight(1f)) { model.openTransitionEdge(false, scrub) }
    }
    val k = ui.transitionCut
    if (k != null && k + 1 < n && k == (if (start) i - 1 else i)) {
        CutEditor(model, k, scrub)
    } else {
        val c = model.project.clips[i]
        AnimEditor(c.anim, c.duration, only = start) { a -> model.setClipAnim(a) }
        Text(loc(if (start) "The start of the video: the clip comes in from black." else "The end of the video: the clip goes out to black."),
             color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
    }
}

@Composable
private fun EdgeButton(start: Boolean, neighbour: Boolean, on: Boolean, modifier: Modifier, action: () -> Unit) {
    val ink = if (on) Color.Black else Color.White
    Row(
        modifier.heightIn(min = 50.dp).background(if (on) Theme.accent else Theme.panel2, RoundedCornerShape(14.dp))
            .clickable(onClick = action).padding(horizontal = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        // the clip with its edge marked, and the clip next to it (or black, dashed on iOS)
        Row(horizontalArrangement = Arrangement.spacedBy(2.dp), verticalAlignment = Alignment.CenterVertically) {
            if (start) Box(Modifier.size(12.dp, 18.dp).background(ink.copy(alpha = if (neighbour) 0.12f else 0.04f), RoundedCornerShape(3.dp)))
            Box(Modifier.size(30.dp, 18.dp).background(ink.copy(alpha = 0.28f), RoundedCornerShape(3.dp)),
                contentAlignment = if (start) Alignment.CenterStart else Alignment.CenterEnd) {
                Box(Modifier.size(3.5.dp, 24.dp).background(if (on) Color.Black else Theme.accent, RoundedCornerShape(2.dp)))
            }
            if (!start) Box(Modifier.size(12.dp, 18.dp).background(ink.copy(alpha = if (neighbour) 0.12f else 0.04f), RoundedCornerShape(3.dp)))
        }
        Spacer(Modifier.width(10.dp))
        Column {
            Text(loc(if (start) "Start" else "End"), color = ink, fontWeight = FontWeight.Black, maxLines = 1)
            Text(loc(if (start) (if (neighbour) "From the clip before" else "From black") else (if (neighbour) "Into the next clip" else "To black")),
                 color = ink.copy(alpha = 0.7f), fontSize = 11.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
        }
    }
}

/** The cut between clip k and k + 1: the clip after comes in over the clip before while both play. */
@Composable
private fun CutEditor(model: EditorModel, k: Int, scrub: (Double) -> Unit) {
    val cut = model.cutTransition(k)
    val current = cut?.kind ?: MotionAnim.none
    val style = cut?.style
    val maxLen = LayerEdits.maxCutDuration(model.project, k)
    val length = minOf(cut?.duration ?: 0.5, maxLen)
    var len by remember(k, length, current) { mutableStateOf(length) }
    Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        for (m in MotionAnim.transitions) {
            ChoiceTile(if (m == MotionAnim.fade) Icons.Filled.Gradient else m.icon(),
                       loc(if (m == MotionAnim.fade) "Crossfade" else m.title), current == m && style == null, width = 76) {
                model.setCutTransition(m, scrub)
            }
        }
        // the transition looks (1.4): Flash, Shake, Light Leak, Glitch
        for (s in cz.krechler.bombocut.model.CutStyleKind.entries) {
            ChoiceTile(s.icon(), loc(s.title), style?.kind == s, width = 76) { model.setCutStyle(s, scrub) }
        }
    }
    if (current != MotionAnim.none) {
        val smooth = current == MotionAnim.smooth
        Row {
            SectionTitle("Length")
            Spacer(Modifier.weight(1f))
            Text(fmt(if (smooth) "%.2fs" else "%.1fs", len), color = Color.White, fontWeight = FontWeight.Bold)
        }
        val range = if (smooth) 0.04..maxOf(0.08, minOf(0.6, maxLen)) else 0.1..maxOf(0.2, minOf(3.0, maxLen))
        BSlider(len.coerceIn(range), range, { len = it }, { model.setCutDuration(len, scrub) })
        if (style != null) CutStyleControls(model, style, scrub)
        if (cut != null && cut.moves) CutMotionControls(model, cut, scrub)
        if (model.project.clips.size > 2) {
            Text(loc("Same on every cut"), color = Color.White, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center,
                 modifier = Modifier.fillMaxWidth().background(Theme.panel2, RoundedCornerShape(50))
                     .clickable { model.applyCutToAll() }.padding(vertical = 10.dp))
        }
    }
    Text(loc(if (current == MotionAnim.smooth)
        "Smooth cut morphs one shot into the next, so a jump cut in similar footage (someone talking, the same spot) does not jump. Keep it short."
        else "It plays over the footage past the cut where the clips have some, so nothing is cut away. Where they don't, the clips overlap and the video gets a little shorter."),
        color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
}

// MARK: Beats (iOS BeatsSheet)

/**
 * Which beats of the picked sound are marked (Off, every bar down to 1/16), seen right away on a piece of it
 * (4 bars from the playhead): the same marks the timeline and the snapping use. The beats are found once.
 */
@Composable
fun BeatsSheet(model: EditorModel) {
    val a = model.selectedAudio
    if (a == null) { Text(loc("Select a sound first."), color = Theme.muted, fontWeight = FontWeight.SemiBold); return }
    var finding by remember(a.file) { mutableStateOf(false) }
    var found by remember(a.file) { mutableStateOf(BeatCache.known(a.file)) }
    LaunchedEffect(a.file, a.beatsOn) {
        if (a.beatsOn != true || found != null) return@LaunchedEffect
        finding = true
        found = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Default) { BeatCache.find(a.file) }
        finding = false
        // the lane reads the cache: touching the selection redraws it with the marks
        val id = a.id
        model.selectAudio(null); model.selectAudio(id)
    }
    val beats = found ?: emptyList()
    val on = a.beatsOn == true
    BeatStrip(model, a, if (on) beats else emptyList())
    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Pill(loc("Off"), !on, Modifier.weight(1f)) { model.setBeats(false) }
        for (n in BeatGrid.notes) Pill("1/$n", on && (a.beatNote ?: 4) == n, Modifier.weight(1f)) { model.setBeatNote(n) }
    }
    val note = when {
        !on -> loc("Beats are off: no marks, nothing snaps to them.")
        finding -> loc("Finding the beats…")
        beats.size < 4 -> loc("No steady beat found in this sound.")
        else -> locf("%d BPM. Cuts, texts and sounds snap to the marks.",
                     Math.round(60.0 * (beats.size - 1) / maxOf(beats.last() - beats.first(), 0.01)).toInt())
    }
    Text(note, color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
}

/** The sound from the bar at (or before) the playhead, 4 bars long, with its marks (taller for bars). */
@Composable
private fun BeatStrip(model: EditorModel, a: cz.krechler.bombocut.model.AudioItem, beats: List<Double>) {
    val sp = maxOf(a.speed, 0.01)
    val here = a.inPoint + (model.currentTime - a.start).coerceIn(0.0, a.duration) * sp
    val gap = if (beats.size > 1) (beats.last() - beats.first()) / (beats.size - 1) else 0.5
    val barStart = if (beats.isEmpty()) a.inPoint else {
        val k = maxOf(0, beats.indexOfLast { it <= here + 0.01 })
        maxOf(a.inPoint, beats[k - k % 4])
    }
    val fileEnd = a.inPoint + a.duration * sp
    val length = maxOf(0.5, minOf(gap * 16, fileEnd - barStart))
    val marks = BeatGrid.marks(beats, a.beatNote ?: 4).filter { it.first >= barStart && it.first <= barStart + length }
    val playing = model.currentTime >= a.start && model.currentTime <= a.end
    val peaks = cz.krechler.bombocut.engine.WaveformCache.peaks(a.file)
    Canvas(Modifier.fillMaxWidth().height(64.dp).background(Theme.accent.copy(alpha = 0.85f), RoundedCornerShape(10.dp))) {
        // the sound's real shape under the marks (iOS: WaveformShape in the strip)
        if (peaks != null) waveform(peaks, barStart, length, Color.Black.copy(alpha = 0.55f))
        for ((s, level) in marks) {
            val x = ((s - barStart) / length * size.width).toFloat()
            val h = size.height * when (level) { 2 -> 0.55f; 1 -> 0.35f; else -> 0.2f }
            drawLine(Color.Black, Offset(x, 0f), Offset(x, h), strokeWidth = if (level == 2) 3f else 2f)
        }
        if (playing) {
            val x = ((here - barStart) / length * size.width).toFloat()
            if (x >= 0 && x <= size.width) drawLine(Color.White, Offset(x, 0f), Offset(x, size.height), strokeWidth = 4f)
        }
    }
}

// MARK: Slip (iOS slipBar)

/** Slip: ✕ puts it back, ✓ keeps the new part; a drag on the timeline slides the footage. */
@Composable
fun SlipBar(model: EditorModel) {
    val st = model.layerUi.slip ?: return
    Row(Modifier.fillMaxWidth().padding(horizontal = 10.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Box(Modifier.size(46.dp).background(Theme.panel2, CircleShape).clickable { model.finishSlip(false) },
            contentAlignment = Alignment.Center) { Icon(Icons.Filled.Close, loc("Cancel"), tint = Color.White) }
        Text(loc(when (st.kind) {
            SlipState.Kind.audio -> "Drag the sound to pick the part that plays"
            SlipState.Kind.layer -> "Drag the layer to pick the part that plays"
            SlipState.Kind.clip -> "Drag the clip to pick the part that plays"
        }), color = if (st.atLimit) Color(0xFFFF453A) else Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 13.sp,
            textAlign = TextAlign.Center, maxLines = 2, modifier = Modifier.weight(1f))
        Box(Modifier.size(46.dp).background(Theme.accent, CircleShape).clickable { model.finishSlip(true) },
            contentAlignment = Alignment.Center) { Icon(Icons.Filled.Check, loc("Done"), tint = Color.Black) }
    }
}
