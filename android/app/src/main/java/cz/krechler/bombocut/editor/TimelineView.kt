// Ported in part from Bombocut/Editor/TimelineView.swift (iOS ad3827a): ruler, clip strip with a filmstrip,
// fixed center playhead, pinch zoom, drag to scrub, tap to select, ripple trim handles, and the lanes in desktop
// order (captions, layers, clips, sound) showing what is where.
// Layers and sounds: tap to pick, slide to move, drag the lime ends to trim. Clips: hold and slide to reorder.
// Stacks: a white frame around their clips (dashed when open) with a chip that opens / closes them; a closed Stack
// is picked as one and moves as one block, its keyframes are white diamonds on it, its layers have a frame too.
// Not yet: snapping lines, a Stack's outer trim handles.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.Canvas
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Layers
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.LockOpen
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectDragGesturesAfterLongPress
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.zIndex
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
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
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.engine.ThumbnailCache
import cz.krechler.bombocut.engine.WaveformCache
import cz.krechler.bombocut.app.loc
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
}

/** Timeline state that only the strip needs: zoom (points per second of timeline). */
class TimelineState { var pxPerSec by mutableStateOf(60f) }

@Composable
fun TimelineView(model: EditorModel, tl: TimelineState, scrub: (Double) -> Unit, modifier: Modifier = Modifier,
                 pick: (String) -> Unit = {}) {
    val density = LocalDensity.current
    val p = model.project
    val layerRows = p.overlayRows()
    val soundRows = LaneLayout.soundRows(p.audio)
    val capH = LaneLayout.stack(p.captionTracks.size, LaneLayout.caption)
    val layH = LaneLayout.stack(layerRows.size, LaneLayout.layer)
    // a voiceover being recorded gets a row of its own under the sounds
    val liveTake = model.voiceUi.state?.recording == true
    val sndH = LaneLayout.stack(soundRows.size + (if (liveTake) 1 else 0), LaneLayout.sound)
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
            .pointerInput(Unit) { detectTapGestures {
                if (model.stackPick != null) return@detectTapGestures
                model.selectedClipID = null; model.selectedOverlayID = null; model.selectedAudioID = null; model.selectedCue = null
                model.selectedStackID = null
            } },
    ) {
        val center = maxWidth / 2
        val px = tl.pxPerSec
        val x0 = center - (model.currentTime * px).dp   // where timeline 0 sits
        Ruler(x0, px, model.duration)
        val starts = model.project.clipStarts
        model.project.clips.forEachIndexed { i, c ->
            ClipBlock(model, c, x0 + (starts[i] * px).dp, (c.duration * px).toFloat(), px, stripY, scrub)
        }
        // the Stacks around their clips
        if (model.layerUi.slip == null) StackFrames(model, x0, px, stripY, maxWidth, scrub)
        // the cuts: a transition's diagonal across it, or a small mark on a plain cut; tap to pick the transition
        if (model.layerUi.slip == null) CutMarks(model, x0, px, stripY, scrub, pick)
        // captions on top, one lane per track
        p.captionTracks.forEachIndexed { k, caps ->
            val y = LaneLayout.top + (LaneLayout.caption + LaneLayout.rowGap.dp) * k
            caps.cues.forEach { cue -> androidx.compose.runtime.key(cue.id) {
                // picked: slide it to move it, drag its ends to trim it (it snaps); tap: pick it (CaptionEditing.kt)
                LaneBlock(x0 + (cue.start * px).dp, ((cue.end - cue.start) * px).toFloat(), y, LaneLayout.caption,
                          Theme.accent.copy(alpha = model.cueLaneAlpha(k, cue)), cue.text,
                          if (cue.disabled == true || caps.isOff) Theme.muted else Color.White,
                          selected = model.selectedCue == (k to cue.id), px = px,
                          drag = LaneDragHandler({ model.laneDragBegan() }, { m, dt -> model.dragCue(k, cue.id, m, dt, reach = 10.0 / px) }, { model.laneDragEnded() })) {
                    model.tapCaption(k, cue, scrub)
                }
            } }
        }
        // layers: the higher row is drawn on top, the lowest sits right above the clips
        layerRows.forEachIndexed { r, row ->
            val y = LaneLayout.top + withGap(capH) + (LaneLayout.layer + LaneLayout.rowGap.dp) * r
            row.forEach { o -> androidx.compose.runtime.key(o.id) {
                val picking = model.stackPick
                // a layer of a Stack (iOS 1.4): a frame like its Stack's, lime with the Stack picked, dashed when open;
                // in a closed Stack it isn't dragged on its own
                val st = p.stackOfLayer(o.id)
                val locked = st != null && !st.open
                LaneBlock(x0 + (o.start * px).dp, (o.duration * px).toFloat(), y, LaneLayout.layer,
                          Theme.panel2, if (o.isText) o.title else loc(o.title), Color.White,
                          selected = if (picking != null) o.id in picking else model.selectedOverlayID == o.id, px = px, off = o.isOff,
                          drag = if (locked || picking != null) null else LaneDragHandler({ model.laneDragBegan() }, { m, dt -> model.dragOverlay(o.id, m, dt, reach = 10.0 / px) }, { model.laneDragEnded() })) {
                    if (model.tapPickLayer(o.id)) return@LaneBlock
                    if (model.selectedOverlayID == o.id) model.selectOverlay(null)
                    else model.selectOverlay(o.id)
                }
                if (st != null && picking == null) {
                    val color = if (model.selectedStackID == st.id) Theme.accent else Color.White.copy(alpha = 0.9f)
                    Canvas(Modifier.offset(x = x0 + (o.start * px).dp, y = y).size(maxOf(4f, (o.duration * px).toFloat() - 1).dp, LaneLayout.layer)) {
                        val w = 2 * this.density
                        drawRoundRect(color, topLeft = Offset(w / 2, w / 2), size = androidx.compose.ui.geometry.Size(size.width - w, size.height - w),
                                      cornerRadius = androidx.compose.ui.geometry.CornerRadius(4 * this.density),
                                      style = androidx.compose.ui.graphics.drawscope.Stroke(w,
                                          pathEffect = if (st.open) androidx.compose.ui.graphics.PathEffect.dashPathEffect(floatArrayOf(5 * this.density, 4 * this.density)) else null))
                    }
                }
            } }
        }
        // sound below the clips
        soundRows.forEachIndexed { r, row ->
            val y = stripY + LaneLayout.strip + LaneLayout.gap + (LaneLayout.sound + LaneLayout.rowGap.dp) * r
            row.forEach { a -> androidx.compose.runtime.key(a.id) {
                // lime (a little dimmer until picked) with the real waveform in dark green and the fades as ramps (iOS soundBlock)
                val picked = model.selectedAudioID == a.id
                val peaks = WaveformCache.peaks(a.file)
                val (fin, fout) = a.fades
                val len = maxOf(a.duration, 0.01)
                LaneBlock(x0 + (a.start * px).dp, (a.duration * px).toFloat(), y, LaneLayout.sound,
                          Theme.accent.copy(alpha = if (picked) 1f else 0.78f), a.name, Color.Black, selected = picked, px = px, off = a.isOff,
                          drag = LaneDragHandler({ model.laneDragBegan() }, { m, dt -> model.dragAudio(a.id, m, dt, reach = 10.0 / px) }, { model.laneDragEnded() }),
                          edge = Color.White, draw = {
                              if (peaks != null) waveform(peaks, a.inPoint, a.duration * a.speed, WaveInk, fin / len, fout / len)
                              fadeRamps((fin * px).toFloat() * this.density, (fout * px).toFloat() * this.density)
                          }) {
                    if (model.selectedAudioID == a.id) model.selectAudio(null) else model.selectAudio(a.id)
                }
                // beat ticks on the sound (iOS BeatTicks)
                for (b in a.timelineBeats) {
                    Box(Modifier.offset(x = x0 + (b * px).dp - 0.5.dp, y = y + LaneLayout.sound - 7.dp).size(1.5.dp, 6.dp)
                        .background(WaveInk))
                }
            } }
        }
        if (liveTake) VoiceoverLiveBlock(model, x0, px,
            stripY + LaneLayout.strip + LaneLayout.gap + (LaneLayout.sound + LaneLayout.rowGap.dp) * soundRows.size, LaneLayout.sound)
        // the fixed playhead
        Box(Modifier.offset(x = center - 1.dp).width(2.dp).fillMaxHeight().background(Color.White))
        // Slip: a drag anywhere on the timeline slides the footage under the picked block (iOS slipGesture)
        if (model.layerUi.slip != null) SlipArea(model, px)
    }
}

@Composable
private fun Ruler(x0: Dp, px: Float, duration: Double) {
    val step = when { px >= 120 -> 0.5; px >= 40 -> 1.0; px >= 15 -> 5.0; else -> 10.0 }
    Canvas(Modifier.fillMaxWidth().height(LaneLayout.top)) {
        val start = x0.toPx()
        var t = 0.0
        while (t <= duration + 0.001) {
            val x = start + (t * px).toFloat() * density
            if (x > -10 && x < size.width + 10) {
                val major = (t % (step * 2)) < 1e-6
                drawLine(Theme.muted, Offset(x, size.height - (if (major) 10f else 5f) * density), Offset(x, size.height), strokeWidth = density)
            }
            t += step
        }
    }
}

@Composable
private fun LaneBlock(x: Dp, widthDp: Float, y: Dp, height: Dp, fill: Color, label: String, ink: Color,
                      selected: Boolean = false, px: Float = 60f, off: Boolean = false, drag: LaneDragHandler? = null,
                      edge: Color = Theme.accent, draw: (androidx.compose.ui.graphics.drawscope.DrawScope.() -> Unit)? = null,
                      tap: (() -> Unit)? = null) {
    val w = maxOf(4f, widthDp - 1).dp
    Box(
        Modifier
            .offset(x = x, y = y)
            .size(w, height)
            .disabledLook(off)
            .clip(RoundedCornerShape(4.dp))
            .background(fill)
            .border(if (selected) 2.dp else 0.dp, if (selected) edge else Color.Transparent, RoundedCornerShape(4.dp))
            .then(if (tap != null) Modifier.pointerInput(tap) { detectTapGestures { tap() } } else Modifier)
            // picked: slide it sideways to move it (iOS: select first, then hold and slide)
            .then(if (selected && drag != null) Modifier.laneDrag(drag, LaneDrag.move, px) else Modifier),
        contentAlignment = Alignment.CenterStart,
    ) {
        // a waveform under the name (sounds)
        draw?.let { d -> Canvas(Modifier.matchParentSize()) { d() } }
        androidx.compose.material3.Text(label, color = ink, maxLines = 1,
            fontSize = androidx.compose.ui.unit.TextUnit(10f, androidx.compose.ui.unit.TextUnitType.Sp),
            fontWeight = androidx.compose.ui.text.font.FontWeight.Bold,
            modifier = Modifier.offset(x = 5.dp))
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
private fun ClipBlock(model: EditorModel, c: Clip, x: Dp, widthDp: Float, px: Float, stripY: Dp, scrub: (Double) -> Unit) {
    val picking = model.stackPick
    // picking clips for a Stack: the picked ones lime
    val selected = if (picking != null) c.id in picking else model.selectedClipID == c.id
    val shape = RoundedCornerShape(6.dp)
    val tileW = (LaneLayout.strip.value * (c.aspect ?: (9.0 / 16)).toFloat()).coerceIn(24f, 110f)
    val tiles = maxOf(1, kotlin.math.ceil(widthDp / tileW).toInt())
    // hold and slide: the clip moves to another place in the order (iOS: hold a clip, drag, let go)
    var held by remember(c.id) { mutableStateOf(false) }
    var heldDx by remember(c.id) { mutableStateOf(0f) }
    val scale by rememberUpdatedState(px)
    Box(
        Modifier
            .offset(x = x, y = stripY)
            .zIndex(if (held) 2f else 0f)
            .graphicsLayer { translationX = heldDx * density; scaleY = if (held) 1.06f else 1f; alpha = if (held) 0.9f else 1f }
            .size(widthDp.dp, LaneLayout.strip)
            .disabledLook(c.isOff)
            .clip(shape)
            .background(Theme.panel2)
            .border(if (selected || held) 2.5.dp else 0.dp, if (selected || held) Theme.accent else Color.Transparent, shape)
            .pointerInput(c.id) { detectTapGestures { model.tapTimelineClip(c.id, scrub) } }
            .pointerInput(c.id) {
                detectDragGesturesAfterLongPress(
                    onDragStart = {
                        held = true; heldDx = 0f
                        val st = model.project.stack(c.id)
                        if (st != null && !st.open) model.selectStack(st.id, scrub) else model.selectClip(c.id)
                    },
                    onDragEnd = {
                        val p = model.project
                        val from = p.clips.indexOfFirst { it.id == c.id }
                        val st = p.stack(c.id)
                        if (st != null && !st.open) {
                            // a closed Stack moves as one block
                            model.moveStackBlock(st.id, (heldDx / scale).toDouble())
                        } else if (from >= 0) {
                            val starts = p.clipStarts
                            val mid = starts[from] + p.clips[from].duration / 2 + heldDx / scale
                            val to = p.clips.indices.count { k -> k != from && starts[k] + p.clips[k].duration / 2 < mid }
                            model.moveClip(from, to)
                        }
                        held = false; heldDx = 0f
                    },
                    onDragCancel = { held = false; heldDx = 0f },
                ) { change, amount ->
                    change.consume()
                    heldDx += amount.x / density
                }
            },
    ) {
        Row {
            val rt = c.retime
            for (k in 0 until tiles) {
                // the frame shown at the middle of the tile (follows speed curves)
                val local = ((k + 0.5) * tileW / px).coerceAtMost(rt.outDuration)
                val src = rt.source(local)
                val img by produceState<ImageBitmap?>(null, c.mediaFile, (src * 4).roundToInt()) {
                    value = ThumbnailCache.image(c.mediaFile, src, 160)?.asImageBitmap()
                }
                Box(Modifier.size(tileW.dp, LaneLayout.strip)) {
                    img?.let { Image(it, null, Modifier.size(tileW.dp, LaneLayout.strip), contentScale = ContentScale.Crop) }
                }
            }
        }
        // AUD-03 (iOS 1.4 ClipTile.clipWave): the clip's own sound inside the tile's bottom edge, 30 % of its height
        // (at least 12), white on a dark gradient, faint when muted; follows trims, speed and curves, bent by fades
        if (!c.still) {
            val peaks = WaveformCache.peaks(c.mediaFile)
            val rt = c.retime
            if (peaks != null && peaks.isNotEmpty()) Canvas(Modifier.align(Alignment.BottomStart).fillMaxWidth()
                .height(maxOf(12.dp, LaneLayout.strip * 0.3f))
                .background(androidx.compose.ui.graphics.Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = 0.6f))))) {
                val len = maxOf(c.duration, 0.01)
                waveform(peaks, c.inPoint, c.outPoint - c.inPoint, Color.White.copy(alpha = if (c.volume < 0.01) 0.3f else 0.9f),
                         c.fades.first / len, c.fades.second / len, source = { rt.source(it) }, local = rt.outDuration)
            }
        }
        c.speedLabel?.let {
            androidx.compose.material3.Text(it, color = Color.Black, fontSize = androidx.compose.ui.unit.TextUnit(10f, androidx.compose.ui.unit.TextUnitType.Sp),
                modifier = Modifier.align(Alignment.TopStart).background(Theme.accent, RoundedCornerShape(bottomEnd = 4.dp)).offsetPad())
        }
    }
    if (selected && picking == null) {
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
            .size(w, LaneLayout.strip)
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

/**
 * Every Stack as a frame around its clips (iOS stackFrames): white and solid when closed, dashed when open, lime
 * while picked; a chip in its top right corner (kept on screen) opens or closes it (named "Open stack" / "Close stack").
 */
@Composable
private fun StackFrames(model: EditorModel, x0: Dp, px: Float, stripY: Dp, screen: Dp, scrub: (Double) -> Unit) {
    val p = model.project
    for (st in p.stacks) {
        val (a, b) = p.stackTime(st) ?: continue
        val w = maxOf(6f, ((b - a) * px).toFloat())
        val picked = model.selectedStackID == st.id && model.stackPick == null
        val color = if (picked) Theme.accent else Color.White.copy(alpha = 0.9f)
        Canvas(Modifier.offset(x = x0 + (a * px).dp, y = stripY).size(w.dp, LaneLayout.strip)) {
            val stroke = (if (picked) 3f else 2f) * density
            drawRoundRect(color, topLeft = Offset(stroke / 2, stroke / 2),
                          size = androidx.compose.ui.geometry.Size(size.width - stroke, size.height - stroke),
                          cornerRadius = androidx.compose.ui.geometry.CornerRadius(7 * density),
                          style = androidx.compose.ui.graphics.drawscope.Stroke(stroke,
                              pathEffect = if (st.open) androidx.compose.ui.graphics.PathEffect.dashPathEffect(floatArrayOf(5 * density, 4 * density)) else null))
        }
        // the Stack's own keyframes along its bottom edge, white (iOS jump(toStackKey:)): tap goes there
        if (model.stackPick == null) for (kf in st.keyframes) {
            Box(Modifier.offset(x = x0 + ((a + kf.t) * px).dp - 11.dp, y = stripY + LaneLayout.strip - 20.dp).size(22.dp)
                .pointerInput(st.id, kf.id) { detectTapGestures { if (!st.open) model.selectStack(st.id, scrub); scrub(a + kf.t) } },
                contentAlignment = Alignment.Center) {
                Box(Modifier.size(8.dp).graphicsLayer { rotationZ = 45f }.background(Color.White).border(0.5.dp, Color.Black.copy(alpha = 0.6f)))
            }
        }
        if (w > 34 && model.stackPick == null) {
            val label = loc(if (st.open) "Close stack" else "Open stack")
            // at the Stack's right end, kept on screen while the Stack reaches past it
            val left = x0 + (a * px).dp + 4.dp
            val right = x0 + (a * px).dp + w.dp - 38.dp
            val chipX = minOf(right, maxOf(left, screen - 46.dp))
            Row(
                Modifier.offset(x = chipX, y = stripY + 4.dp).size(34.dp, 18.dp)
                    .background(if (st.open) Color.Black.copy(alpha = 0.65f) else Color.White, RoundedCornerShape(5.dp))
                    .border(if (st.open) 1.dp else 0.dp, Color.White.copy(alpha = 0.75f), RoundedCornerShape(5.dp))
                    .semantics { contentDescription = label }
                    .pointerInput(st.id) { detectTapGestures { model.toggleStackOpen(st.id, scrub) } },
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = androidx.compose.foundation.layout.Arrangement.Center,
            ) {
                val ink = if (st.open) Color.White else Color.Black
                androidx.compose.material3.Icon(Icons.Filled.Layers, null, tint = ink, modifier = Modifier.size(11.dp))
                androidx.compose.material3.Icon(if (st.open) Icons.Filled.LockOpen else Icons.Filled.Lock,
                    null, tint = ink, modifier = Modifier.size(9.dp))
            }
        }
    }
}

/** A disabled block (iOS DisabledLook): faded. */
private fun Modifier.disabledLook(off: Boolean): Modifier = if (off) this.alpha(0.35f) else this

/**
 * The cuts between clips (iOS TransitionMark): a transition's diagonal over its whole span (the clip before's handle,
 * the overlap and the next clip's handle), a small mark on a plain cut. Tap: the Transition panel for that cut. Not
 * while one of its two clips is picked (their trim handles are there; the Transition tool opens it then).
 */
@Composable
private fun CutMarks(model: EditorModel, x0: Dp, px: Float, stripY: Dp, scrub: (Double) -> Unit, pick: (String) -> Unit) {
    val p = model.project
    val starts = p.clipStarts
    for (k in 1 until p.clips.size) {
        val busy = model.selectedClipID == p.clips[k].id || model.selectedClipID == p.clips[k - 1].id
        if (busy) continue
        val sh = p.cutShape(k)
        val span = (sh.head + sh.shrink + sh.tail).toFloat() * px
        val on = model.layerUi.transitionCut == k - 1 && p.clips[k].cut != null
        val open = { model.openTransition(k - 1, scrub); pick("transition") }
        // named for TalkBack (and the CI's taps)
        val named = Modifier.semantics { contentDescription = loc("Transition") }
        if (span > 0.5f) {
            val w = maxOf(span, 8f).dp
            Canvas(
                Modifier.offset(x = x0 + (starts[k] * px).dp - (sh.head.toFloat() * px).dp, y = stripY)
                    .size(w, LaneLayout.strip).clip(RoundedCornerShape(4.dp)).background(Color.Black.copy(alpha = 0.35f))
                    .then(named).pointerInput(k) { detectTapGestures { open() } },
            ) {
                drawLine(if (on) Theme.accent else Color.White, Offset(0f, size.height), Offset(size.width, 0f),
                         strokeWidth = 2 * density, cap = androidx.compose.ui.graphics.StrokeCap.Round)
            }
        } else {
            // a plain cut: a small white square on it, like other phone editors
            val m = 18.dp
            Box(
                Modifier.offset(x = x0 + (starts[k] * px).dp - m / 2, y = stripY + (LaneLayout.strip - m) / 2).size(m)
                    .background(Color.White, RoundedCornerShape(4.dp)).border(1.dp, Color.Black.copy(alpha = 0.4f), RoundedCornerShape(4.dp))
                    .then(named).pointerInput(k) { detectTapGestures { open() } },
                contentAlignment = Alignment.Center,
            ) { Box(Modifier.size(2.dp, 10.dp).background(Color.Black)) }
        }
    }
}

/** Slip: a sideways drag anywhere on the timeline slides the picked block's footage (seconds = points / zoom). */
@Composable
private fun SlipArea(model: EditorModel, px: Float) {
    val scale by rememberUpdatedState(px)
    // taps are swallowed too: nothing gets picked or let go while slipping
    Box(Modifier.fillMaxSize().pointerInput(Unit) { detectTapGestures { } }.pointerInput(Unit) {
        var dx = 0f
        detectHorizontalDragGestures(
            onDragStart = { dx = 0f },
            onDragEnd = { model.slipDrag((dx / scale).toDouble(), done = true) },
            onDragCancel = { model.slipDrag((dx / scale).toDouble(), done = true) },
        ) { change, amount ->
            change.consume()
            dx += amount / density
            model.slipDrag((dx / scale).toDouble(), done = false)
        }
    })
}
