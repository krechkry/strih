// Part port of Bombocut/Editor/EditorModel.swift (addText, sounds) and the text / sound panels (iOS ad3827a):
// add a text or a sound at the playhead, pick them in their lanes, change the words, size, volume, fades, delete.
// Not yet: fonts, colors, outline / shadow / box tabs, presets, keyframes, moving and trimming in the lanes.
package cz.krechler.bombocut.editor

import android.content.Context
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.provider.OpenableColumns
import androidx.compose.foundation.layout.Row
import androidx.compose.material.icons.automirrored.filled.VolumeUp
import androidx.compose.material.icons.filled.VolumeOff
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.horizontalScroll
import androidx.compose.ui.unit.dp
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import cz.krechler.bombocut.app.Fmt
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.app.locf
import cz.krechler.bombocut.model.AudioItem
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.Media
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Paths
import cz.krechler.bombocut.model.restyled
import cz.krechler.bombocut.engine.timelineBeats
import java.io.File
import java.util.UUID

fun EditorModel.selectClip(id: UUID?) { selectedClipID = id; if (id != null) { selectedOverlayID = null; selectedAudioID = null; selectedCue = null } }
fun EditorModel.selectOverlay(id: UUID?) { selectedOverlayID = id; if (id != null) { selectedClipID = null; selectedAudioID = null; selectedCue = null } }
fun EditorModel.selectAudio(id: UUID?) { selectedAudioID = id; if (id != null) { selectedClipID = null; selectedOverlayID = null; selectedCue = null } }
fun EditorModel.selectCue(track: Int, id: UUID?) {
    selectedCue = id?.let { track to it }
    if (id != null) { selectedClipID = null; selectedOverlayID = null; selectedAudioID = null }
}

val EditorModel.selectedCueLine: cz.krechler.bombocut.model.CaptionCue? get() {
    val (k, id) = selectedCue ?: return null
    return project.captionTracks.getOrNull(k)?.cues?.firstOrNull { it.id == id }
}

/** A caption line's words typed again (iOS: CaptionCue.setText), or the line gone. */
fun EditorModel.setCueText(track: Int, id: UUID, text: String) = mutate { p ->
    val tracks = p.captionTracks.toMutableList()
    val caps = tracks.getOrNull(track) ?: return@mutate p
    tracks[track] = caps.copy(cues = caps.cues.map { if (it.id == id) it.withText(text) else it })
    p.copy(captionTracks = tracks)
}

fun EditorModel.deleteCue(track: Int, id: UUID) {
    mutate { p ->
        val tracks = p.captionTracks.toMutableList()
        val caps = tracks.getOrNull(track) ?: return@mutate p
        tracks[track] = caps.copy(cues = caps.cues.filter { it.id != id })
        p.copy(captionTracks = tracks)
    }
    selectedCue = null
}

val EditorModel.selectedOverlay: Overlay? get() = selectedOverlayID?.let { id -> project.overlays.firstOrNull { it.id == id } }
val EditorModel.selectedAudio: AudioItem? get() = selectedAudioID?.let { id -> project.audio.firstOrNull { it.id == id } }

/** A text at the playhead (Defaults.layerLength long, a bit above the middle), picked and ready to type. */
fun EditorModel.addText(text: String = loc("Text")) {
    val start = minOf(currentTime, maxOf(0.0, duration - 0.5))
    val o = Overlay(kind = OverlayKind.Text(text), start = start, duration = minOf(Defaults.layerLength, maxOf(0.5, duration - start)),
                    transform = cz.krechler.bombocut.model.ClipTransform(y = -0.15))
    mutate { p -> p.copy(overlays = p.overlays + o) }
    selectOverlay(o.id)
}

fun EditorModel.changeOverlay(id: UUID, change: (Overlay) -> Overlay) {
    val i = project.overlays.indexOfFirst { it.id == id }.takeIf { it >= 0 } ?: return
    val n = change(project.overlays[i])
    if (n == project.overlays[i]) return
    mutate { p -> p.copy(overlays = p.overlays.toMutableList().also { it[i] = n }) }
}

/** iOS duplicateOverlay: a copy exactly where the original is (same place, same time); it lands in its own row. Picked. */
fun EditorModel.duplicateOverlay(id: UUID) {
    val i = project.overlays.indexOfFirst { it.id == id }.takeIf { it >= 0 } ?: return
    val c = project.overlays[i].copy(id = UUID.randomUUID())
    mutate { p -> p.copy(overlays = p.overlays.toMutableList().also { it.add(i + 1, c) }) }
    selectOverlay(c.id)
}

/** iOS duplicateAudio: the copy starts where the original ends (or near the video's end), picked. */
fun EditorModel.duplicateAudio(id: UUID) {
    val i = project.audio.indexOfFirst { it.id == id }.takeIf { it >= 0 } ?: return
    val a = project.audio[i]
    val c = a.copy(id = UUID.randomUUID(), start = minOf(a.end, maxOf(0.0, duration - 0.2)))
    mutate { p -> p.copy(audio = p.audio.toMutableList().also { it.add(i + 1, c) }) }
    selectAudio(c.id)
}

/** iOS audioHalves: a sound cut in two at timeline time t (the second piece reads on from where the first ends). */
fun audioHalves(x: AudioItem, t: Double): Pair<AudioItem, AudioItem>? {
    if (t <= x.start + 0.1 || t >= x.end - 0.1) return null
    val a = x.copy(duration = t - x.start, fadeOut = null)
    val b = x.copy(id = UUID.randomUUID(), start = t, duration = x.end - t, inPoint = x.inPoint + (t - x.start) * x.speed, fadeIn = null)
    return a to b
}

/** Splits the picked sound at the playhead; the second piece is picked. */
fun EditorModel.splitAudio(): Boolean {
    val id = selectedAudioID ?: return false
    val i = project.audio.indexOfFirst { it.id == id }.takeIf { it >= 0 } ?: return false
    val (a, b) = audioHalves(project.audio[i], currentTime) ?: return false
    mutate { p -> p.copy(audio = p.audio.toMutableList().also { it[i] = a; it.add(i + 1, b) }) }
    selectedAudioID = b.id
    return true
}

/** iOS overlayHalves: a layer cut in two at timeline time `cut`; keyframes split with one at the cut on both sides. */
fun overlayHalves(o: Overlay, cut: Double): Pair<Overlay, Overlay>? {
    if (cut <= o.start + 0.1 || cut >= o.end - 0.1) return null
    val local = cut - o.start
    val (tr, op) = o.pose(cut)
    var a = o.copy(duration = local)
    var b = o.copy(id = UUID.randomUUID(), start = cut, duration = o.duration - local)
    (o.kind as? OverlayKind.Video)?.let { v ->
        b = b.copy(kind = v.copy(inPoint = if (o.isCurved) o.sourceTime(cut) else v.inPoint + local * o.speed))
    }
    if (o.keys.isNotEmpty()) {
        a = a.copy(keys = o.keys.filter { it.t < local - 0.001 } + cz.krechler.bombocut.model.OverlayKey(t = local, transform = tr, opacity = op))
        b = b.copy(keys = listOf(cz.krechler.bombocut.model.OverlayKey(t = 0.0, transform = tr, opacity = op)) +
            o.keys.filter { it.t > local + 0.001 }.map { it.copy(t = it.t - local) })
    }
    a = a.copy(anim = a.anim.copy(outAnim = cz.krechler.bombocut.model.MotionAnim.none))
    b = b.copy(anim = b.anim.copy(inAnim = cz.krechler.bombocut.model.MotionAnim.none))
    return a to b
}

fun EditorModel.splitOverlay(): Boolean {
    val id = selectedOverlayID ?: return false
    val i = project.overlays.indexOfFirst { it.id == id }.takeIf { it >= 0 } ?: return false
    val (a, b) = overlayHalves(project.overlays[i], currentTime) ?: return false
    mutate { p -> p.copy(overlays = p.overlays.toMutableList().also { it[i] = a; it.add(i + 1, b) }) }
    selectedOverlayID = b.id
    return true
}

fun EditorModel.deleteOverlay(id: UUID) {
    mutate { p -> p.copy(overlays = p.overlays.filter { it.id != id }) }
    selectedOverlayID = null
}

/** A sound file at the playhead, as long as it is (or up to the end of the video). */
fun EditorModel.addSound(file: String, name: String, length: Double) {
    val start = minOf(currentTime, maxOf(0.0, duration - 0.5))
    val a = AudioItem(file = file, name = name, sourceDuration = length, start = start,
                      duration = minOf(length, maxOf(0.5, duration - start)))
    mutate { p -> p.copy(audio = p.audio + a) }
    selectAudio(a.id)
}

fun EditorModel.changeAudio(id: UUID, change: (AudioItem) -> AudioItem) {
    val i = project.audio.indexOfFirst { it.id == id }.takeIf { it >= 0 } ?: return
    val n = change(project.audio[i])
    if (n == project.audio[i]) return
    mutate { p -> p.copy(audio = p.audio.toMutableList().also { it[i] = n }) }
}

fun EditorModel.deleteAudio(id: UUID) {
    mutate { p -> p.copy(audio = p.audio.filter { it.id != id }) }
    selectedAudioID = null
}

/** A picture at the playhead, fitted inside 70 % of the canvas (Overlay.baseFraction), picked. */
fun EditorModel.addPicture(file: String, aspect: Double) {
    val start = minOf(currentTime, maxOf(0.0, duration - 0.5))
    val o = Overlay(kind = OverlayKind.Image(file), start = start, duration = minOf(Defaults.layerLength, maxOf(0.5, duration - start)),
                    aspect = aspect)
    mutate { p -> p.copy(overlays = p.overlays + o) }
    selectOverlay(o.id)
}

object PictureImport {
    /** Copies the picked picture in and adds it at the playhead; false when it can't be read. */
    suspend fun add(context: Context, uri: Uri, model: EditorModel): Boolean {
        val f = Media.copyIn(context, uri) ?: return false
        val o = android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds = true }
        android.graphics.BitmapFactory.decodeFile(f.path, o)
        if (o.outWidth <= 0 || o.outHeight <= 0) { f.delete(); return false }
        model.addPicture(f.name, o.outWidth.toDouble() / o.outHeight)
        return true
    }
}

@Composable
fun PictureSheet(model: EditorModel) {
    val o = model.selectedOverlay ?: return
    var op by remember(o.id, o.opacity) { mutableStateOf(o.opacity) }
    Row {
        Text(loc("Opacity"), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
        Text("${(op * 100).toInt()} %", color = Color.White, fontWeight = FontWeight.Bold)
    }
    BSlider(op, 0.0..1.0, { op = it }, { model.changeOverlay(o.id) { it.copy(opacity = op) } })
    var sc by remember(o.id, o.transform.scale) { mutableStateOf(o.transform.scale) }
    Row {
        Text(loc("Scale"), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
        Text("${(sc * 100).toInt()} %", color = Color.White, fontWeight = FontWeight.Bold)
    }
    BSlider(sc, 0.1..3.0, { sc = it }, { model.changeOverlay(o.id) { it.copy(transform = it.transform.copy(scale = sc)) } })
    Row {
        TextButton({ model.duplicateOverlay(o.id) }) { Text(loc("Duplicate"), color = Color.White, fontWeight = FontWeight.Bold) }
        TextButton({ model.deleteOverlay(o.id) }) { Text(loc("Delete"), color = Color(0xFFFF453A), fontWeight = FontWeight.Bold) }
    }
}

object SoundImport {
    /** The picked file's name without its extension (what the sound lane shows). */
    fun name(context: Context, uri: Uri): String = runCatching {
        context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
            if (c.moveToFirst()) c.getString(0) else null
        }
    }.getOrNull()?.substringBeforeLast('.') ?: loc("Sound")

    /** Length of the file's sound in seconds, null when it has none. */
    fun length(file: File): Double? = runCatching {
        val r = MediaMetadataRetriever()
        try {
            r.setDataSource(file.path)
            if (r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO) != "yes") return null
            r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toDoubleOrNull()?.div(1000.0)
        } finally { r.release() }
    }.getOrNull()

    /** Copies the file in and adds it at the playhead; false when it has no sound. */
    suspend fun add(context: Context, uri: Uri, model: EditorModel): Boolean {
        val f = Media.copyIn(context, uri) ?: return false
        val len = length(f) ?: run { f.delete(); return false }
        model.addSound(f.name, name(context, uri), len)
        return true
    }
}

@Composable
fun TextSheet(model: EditorModel) {
    val o = model.selectedOverlay ?: return
    val k = o.kind as? OverlayKind.Text ?: return
    var text by remember(o.id) { mutableStateOf(k.text) }
    TypingStep(model, text)
    OutlinedTextField(
        text, { t ->
            text = t
            // typing is one undo step (it ends a moment after the last key, or when the panel closes)
            model.laneDragBegan()
            model.laneDragChanged { p -> p.copy(overlays = p.overlays.map { if (it.id == o.id) it.copy(kind = OverlayKind.Text(t)) else it }) }
        },
        Modifier.fillMaxWidth(),
        colors = OutlinedTextFieldDefaults.colors(focusedTextColor = Color.White, unfocusedTextColor = Color.White,
                                                  focusedBorderColor = Theme.accent, cursorColor = Theme.accent),
    )
    var size by remember(o.id, o.style.size) { mutableStateOf(o.style.size) }
    Row {
        Text(loc("Size"), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
        Text("${(size * 1000).toInt()}", color = Color.White, fontWeight = FontWeight.Bold)
    }
    BSlider(size, 0.03..0.28, { size = it }, { model.changeOverlay(o.id) { ov -> ov.copy(style = ov.style.copy(size = size)) } })
    FontPills(o.style.font) { f -> model.changeOverlay(o.id) { ov -> ov.copy(style = ov.style.copy(font = f, fontName = null)) } }
    Text(loc("Color"), color = Theme.muted, fontWeight = FontWeight.Bold)
    Swatches(o.style.text) { c -> model.changeOverlay(o.id) { ov -> ov.copy(style = ov.style.copy(text = c)) } }
    var outline by remember(o.id, o.style.strokeWidth) { mutableStateOf(o.style.strokeWidth) }
    Row {
        Text(loc("Outline"), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
        Text("${(outline * 100).toInt()}", color = Color.White, fontWeight = FontWeight.Bold)
    }
    BSlider(outline, 0.0..1.0, { outline = it }, { model.changeOverlay(o.id) { ov -> ov.copy(style = ov.style.copy(strokeWidth = outline)) } })
    OnOffRow("Shadow", isOn = o.style.shadow) { on -> model.changeOverlay(o.id) { ov -> ov.copy(style = ov.style.copy(shadow = on)) } }
    OnOffRow("Box", isOn = o.style.box) { on -> model.changeOverlay(o.id) { ov -> ov.copy(style = ov.style.copy(box = on)) } }
    if (o.style.box) Swatches(o.style.boxColor) { c -> model.changeOverlay(o.id) { ov -> ov.copy(style = ov.style.copy(boxColor = c)) } }
    if (o.style.strokeWidth > 0.001) {
        Text(loc("Outline"), color = Theme.muted, fontWeight = FontWeight.Bold)
        Swatches(o.style.stroke) { c -> model.changeOverlay(o.id) { ov -> ov.copy(style = ov.style.copy(stroke = c)) } }
    }
    Row {
        TextButton({ model.duplicateOverlay(o.id) }) { Text(loc("Duplicate"), color = Color.White, fontWeight = FontWeight.Bold) }
        TextButton({ model.deleteOverlay(o.id) }) { Text(loc("Delete"), color = Color(0xFFFF453A), fontWeight = FontWeight.Bold) }
    }
}

/** The picked sound (iOS AudioSheet): volume, fades (Apply to all sounds), speed. Volume, Fades and Speed open it. */
@Composable
fun SoundSheet(model: EditorModel) {
    val a = model.selectedAudio ?: return
    Row(verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
        Text(a.name, color = Color.White, fontWeight = FontWeight.Black, maxLines = 1, modifier = Modifier.weight(1f))
        Text(Fmt.duration(a.duration), color = Theme.muted, fontWeight = FontWeight.Bold)
    }
    var vol by remember(a.id, a.volume) { mutableStateOf(a.volume) }
    Text(loc("Volume"), color = Theme.muted, fontWeight = FontWeight.Bold)
    Row(verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
        // the speaker mutes / unmutes
        androidx.compose.material3.Icon(
            if (vol < 0.01) androidx.compose.material.icons.Icons.Filled.VolumeOff
            else androidx.compose.material.icons.Icons.AutoMirrored.Filled.VolumeUp, loc("Volume"), tint = Color.White,
            modifier = Modifier.clickable {
                val v = if (vol < 0.01) 1.0 else 0.0; vol = v; model.changeAudio(a.id) { it.copy(volume = v) }
            }.padding(end = 10.dp))
        androidx.compose.foundation.layout.Box(Modifier.weight(1f)) {
            BSlider(vol, 0.0..1.0, { vol = it }, { model.changeAudio(a.id) { it.copy(volume = vol) } })
        }
        Text("${Math.round(vol * 100)} %", color = Color.White, fontWeight = FontWeight.Bold, modifier = Modifier.padding(start = 10.dp))
    }
    FadeSliders(a.fadeIn ?: 0.0, a.fadeOut ?: 0.0, a.duration, key = a.id) { fin, fout ->
        model.changeAudio(a.id) { it.copy(fadeIn = fin.takeIf { v -> v >= 0.05 }, fadeOut = fout.takeIf { v -> v >= 0.05 }) }
    }
    if (model.project.audio.size > 1) {
        Text(loc("Apply to").uppercase(), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = androidx.compose.ui.unit.TextUnit(12f, androidx.compose.ui.unit.TextUnitType.Sp))
        Text(loc("All sounds"), color = Color.White, fontWeight = FontWeight.Bold,
             textAlign = androidx.compose.ui.text.style.TextAlign.Center,
             modifier = Modifier.fillMaxWidth().background(Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(50))
                 .clickable { model.fadesToAllSounds() }.padding(vertical = 10.dp))
    }
    Text(loc("Speed"), color = Theme.muted, fontWeight = FontWeight.Bold)
    Row(horizontalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(6.dp)) {
        for (v in listOf(0.5, 0.75, 1.0, 1.25, 1.5, 2.0)) {
            val on = kotlin.math.abs(a.speed - v) < 0.001
            Text(Fmt.speed(v), color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold, maxLines = 1,
                 textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                 modifier = Modifier.weight(1f).background(if (on) Theme.accent else Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(50))
                     .clickable { model.setAudioSpeed(v) }.padding(vertical = 9.dp))
        }
    }
    Text(loc("Hold and slide the sound on the timeline to move it; drag its edges to trim."), color = Theme.muted, fontWeight = FontWeight.SemiBold)
}

/** iOS FadeSliders: fade in and out in seconds (each at most half the length, 5 s at most); `set` when a slider is let go. */
@Composable
fun FadeSliders(fadeIn: Double, fadeOut: Double, length: Double, key: Any, set: (Double, Double) -> Unit) {
    val most = maxOf(0.1, minOf(cz.krechler.bombocut.model.Fade.most, length / 2))
    var fin by remember(key, fadeIn) { mutableStateOf(fadeIn) }
    var fout by remember(key, fadeOut) { mutableStateOf(fadeOut) }
    for ((title, value, change) in listOf(
        Triple("Fade in", fin, { v: Double -> fin = v }),
        Triple("Fade out", fout, { v: Double -> fout = v }))) {
        Row {
            Text(loc(title), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
            Text(if (value < 0.05) loc("Off") else cz.krechler.bombocut.app.fmt("%.1f s", minOf(value, most)), color = Color.White, fontWeight = FontWeight.Bold)
        }
        BSlider(minOf(value, most), 0.0..most, change, { set(fin, fout) })
    }
}

// MARK: Moving and trimming in the lanes (iOS: hold and slide to move, drag the ends to trim)

enum class LaneDrag { move, head, tail }

/**
 * Where an edge that the finger put at `t` lands: on the playhead, a clip's start or end, or another block's edge
 * when one is within `reach` seconds (iOS snaps the same way), else where it is.
 */
fun EditorModel.snapped(t: Double, reach: Double, skip: UUID, from: cz.krechler.bombocut.model.Project? = null): Double {
    if (reach <= 0) return t
    val p = from ?: project
    val targets = mutableListOf(0.0, p.duration, currentTime)
    val starts = p.clipStarts
    p.clips.forEachIndexed { k, c -> if (c.id != skip) { targets += starts[k]; targets += starts[k] + c.duration } }
    for (o in p.overlays) if (o.id != skip) { targets += o.start; targets += o.end }
    for (a in p.audio) if (a.id != skip) { targets += a.start; targets += a.end }
    // the beats of sounds with Beats on (iOS snaps to them too)
    for (a in p.audio) if (a.id != skip) targets += a.timelineBeats
    val best = targets.minByOrNull { kotlin.math.abs(it - t) } ?: return t
    return if (kotlin.math.abs(best - t) <= reach) best else t
}

/** How far `start` / `end` move so the nearer of them snaps (a moved block keeps its length). */
private fun EditorModel.moveSnap(start: Double, end: Double, reach: Double, skip: UUID): Double {
    val a = snapped(start, reach, skip) - start
    val b = snapped(end, reach, skip) - end
    return when {
        a == 0.0 -> b
        b == 0.0 -> a
        else -> if (kotlin.math.abs(a) <= kotlin.math.abs(b)) a else b
    }
}

/** A layer moved or trimmed by `dt` seconds from where it was when the drag began. */
fun EditorModel.dragOverlay(id: UUID, mode: LaneDrag, dt: Double, reach: Double = 0.0) = laneDragChanged { p ->
    val i = p.overlays.indexOfFirst { it.id == id }.takeIf { it >= 0 } ?: return@laneDragChanged p
    val o = p.overlays[i]
    val total = p.duration
    val n = when (mode) {
        LaneDrag.move -> {
            var s = o.start + dt
            s += moveSnap(s, s + o.duration, reach, id)
            o.copy(start = s.coerceIn(0.0, maxOf(0.0, total - o.duration)))
        }
        LaneDrag.head -> {
            val s = snapped(o.start + dt, reach, id).coerceIn(0.0, o.end - 0.2)
            o.copy(start = s, duration = o.end - s)
        }
        LaneDrag.tail -> o.copy(duration = (snapped(o.end + dt, reach, id) - o.start).coerceIn(0.2, maxOf(0.2, total - o.start)))
    }
    p.copy(overlays = p.overlays.toMutableList().also { it[i] = n })
}

/** A sound moved or trimmed; trimming its start trims into the file (its in point follows). */
fun EditorModel.dragAudio(id: UUID, mode: LaneDrag, dt0: Double, reach: Double = 0.0) = laneDragChanged { p ->
    val i = p.audio.indexOfFirst { it.id == id }.takeIf { it >= 0 } ?: return@laneDragChanged p
    val a = p.audio[i]
    val dt = when (mode) {
        LaneDrag.move -> dt0 + moveSnap(a.start + dt0, a.end + dt0, reach, id)
        LaneDrag.head -> snapped(a.start + dt0, reach, id) - a.start
        LaneDrag.tail -> snapped(a.end + dt0, reach, id) - a.end
    }
    val n = when (mode) {
        LaneDrag.move -> a.copy(start = maxOf(0.0, a.start + dt))
        LaneDrag.head -> {
            val shift = dt.coerceIn(-a.inPoint / a.speed, a.duration - 0.2).coerceAtLeast(-a.start)
            a.copy(start = a.start + shift, duration = a.duration - shift, inPoint = a.inPoint + shift * a.speed)
        }
        LaneDrag.tail -> {
            val most = (a.sourceDuration - a.inPoint) / a.speed
            a.copy(duration = (a.duration + dt).coerceIn(0.2, most))
        }
    }
    p.copy(audio = p.audio.toMutableList().also { it[i] = n })
}

/** The quick colors (iOS ColorControl's swatch row); the full color menu comes later. */
private val swatches = listOf(
    cz.krechler.bombocut.model.RGBA.white, cz.krechler.bombocut.model.RGBA.black, cz.krechler.bombocut.model.RGBA.lime,
    cz.krechler.bombocut.model.RGBA(1.0, 0.84, 0.0), cz.krechler.bombocut.model.RGBA(1.0, 0.27, 0.23),
    cz.krechler.bombocut.model.RGBA(0.04, 0.52, 1.0), cz.krechler.bombocut.model.RGBA(1.0, 0.18, 0.57),
    cz.krechler.bombocut.model.RGBA(1.0, 0.58, 0.0),
)

@Composable
private fun Swatches(current: cz.krechler.bombocut.model.RGBA, pick: (cz.krechler.bombocut.model.RGBA) -> Unit) {
    Row(horizontalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(10.dp)) {
        for (c in swatches) {
            val on = c.near(current)
            androidx.compose.foundation.layout.Box(
                Modifier.size(32.dp)
                    .background(Color(c.r.toFloat(), c.g.toFloat(), c.b.toFloat()), androidx.compose.foundation.shape.CircleShape)
                    .border(if (on) 3.dp else 1.dp, if (on) Theme.accent else Color.White.copy(alpha = 0.2f), androidx.compose.foundation.shape.CircleShape)
                    .clickable { pick(c) },
            )
        }
    }
}

@Composable
fun CaptionLineSheet(model: EditorModel) {
    val (k, id) = model.selectedCue ?: return
    val cue = model.selectedCueLine ?: return
    var text by remember(id) { mutableStateOf(cue.text) }
    TypingStep(model, text)
    OutlinedTextField(
        text, { t ->
            text = t
            model.laneDragBegan()
            model.laneDragChanged { p ->
                val tracks = p.captionTracks.toMutableList()
                tracks.getOrNull(k)?.let { caps -> tracks[k] = caps.copy(cues = caps.cues.map { if (it.id == id) it.withText(t) else it }) }
                p.copy(captionTracks = tracks)
            }
        },
        Modifier.fillMaxWidth(),
        colors = OutlinedTextFieldDefaults.colors(focusedTextColor = Color.White, unfocusedTextColor = Color.White,
                                                  focusedBorderColor = Theme.accent, cursorColor = Theme.accent),
    )
    Text(Fmt.cFixed(cue.start, 1) + " s  -  " + Fmt.cFixed(cue.end, 1) + " s", color = Theme.muted, fontWeight = FontWeight.Bold)
    model.cueNote?.takeIf { it.id == id }?.let { Text(it.text, color = Color(0xFFFF453A), fontWeight = FontWeight.SemiBold) }
    val context = androidx.compose.ui.platform.LocalContext.current
    // what was heard comes back into the field (it starts from the line as it is now)
    androidx.compose.runtime.LaunchedEffect(cue.text) { if (model.regeneratingCue == null) text = cue.text }
    Row(verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
        // iOS: the arrow beside a line in Captions > Text; listens to just this line again
        val running = model.regeneratingCue == id
        TextButton({ model.regenerateCue(context, k, id) }, enabled = model.regeneratingCue == null) {
            if (running) androidx.compose.material3.CircularProgressIndicator(Modifier.size(16.dp), color = Color.White, strokeWidth = 2.dp)
            else Text("↻", color = Color.White, fontWeight = FontWeight.Black)
            Text("  " + loc("Regenerate"), color = Color.White, fontWeight = FontWeight.Bold)
        }
        TextButton({ model.deleteCue(k, id) }) { Text(loc("Delete"), color = Color(0xFFFF453A), fontWeight = FontWeight.Bold) }
    }
    CaptionStyleControls(model, k)
}

/** The look of a whole captions track (iOS: Captions > Style). Lines and characters per line come later (they cut
 *  the lines again, which needs the cutter on Android). */
fun EditorModel.setCaptionStyle(track: Int, change: (cz.krechler.bombocut.model.CaptionStyle) -> cz.krechler.bombocut.model.CaptionStyle) = mutate { p ->
    val tracks = p.captionTracks.toMutableList()
    val caps = tracks.getOrNull(track) ?: return@mutate p
    val n = change(caps.style)
    if (n == caps.style) return@mutate p
    tracks[track] = caps.copy(style = n)
    p.copy(captionTracks = tracks)
}

/** Lines and length cut the lines again from the words (your edits kept, like iOS restyle). */
fun EditorModel.recutCaptions(track: Int, lines: Int, maxChars: Int) = mutate { p ->
    val tracks = p.captionTracks.toMutableList()
    val caps = tracks.getOrNull(track) ?: return@mutate p
    if (caps.style.lines == lines && caps.style.maxChars == maxChars) return@mutate p
    tracks[track] = caps.restyled { it.copy(lines = lines, maxChars = maxChars) }
    p.copy(captionTracks = tracks)
}

@Composable
private fun CaptionStyleControls(model: EditorModel, k: Int) {
    val st = model.project.captionTracks.getOrNull(k)?.style ?: return
    Text(loc("Style"), color = Color.White, fontWeight = FontWeight.Black)
    // 1 or 2 lines and the characters per line in one row (like iOS Layout)
    Row(verticalAlignment = androidx.compose.ui.Alignment.CenterVertically,
        horizontalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp)) {
        for (n in 1..2) {
            val on = st.lines == n
            Text(loc(if (n == 1) "1 line" else "2 lines"), color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold,
                 modifier = Modifier.background(if (on) Theme.accent else Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(50))
                     .clickable { model.recutCaptions(k, n, st.maxChars) }
                     .padding(horizontal = 14.dp, vertical = 8.dp))
        }
        androidx.compose.foundation.layout.Spacer(Modifier.weight(1f))
        Text("-", color = Color.White, fontWeight = FontWeight.Black,
             modifier = Modifier.background(Theme.panel2, androidx.compose.foundation.shape.CircleShape)
                 .clickable { model.recutCaptions(k, st.lines, maxOf(8, st.maxChars - 2)) }.padding(horizontal = 14.dp, vertical = 6.dp))
        Text("${st.maxChars}", color = Color.White, fontWeight = FontWeight.Black)
        Text("+", color = Color.White, fontWeight = FontWeight.Black,
             modifier = Modifier.background(Theme.panel2, androidx.compose.foundation.shape.CircleShape)
                 .clickable { model.recutCaptions(k, st.lines, minOf(48, st.maxChars + 2)) }.padding(horizontal = 14.dp, vertical = 6.dp))
    }
    var size by remember(k, st.size) { mutableStateOf(st.size) }
    Row {
        Text(loc("Size"), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
        Text("${(size * 1000).toInt()}", color = Color.White, fontWeight = FontWeight.Bold)
    }
    BSlider(size, 0.03..0.16, { size = it }, { model.setCaptionStyle(k) { it.copy(size = size) } })
    var y by remember(k, st.y) { mutableStateOf(st.y) }
    Row {
        Text(loc("Position"), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
        Text("${(y * 100).toInt()} %", color = Color.White, fontWeight = FontWeight.Bold)
    }
    BSlider(y, 0.05..0.95, { y = it }, { model.setCaptionStyle(k) { it.copy(y = y) } })
    FontPills(st.font) { f -> model.setCaptionStyle(k) { it.copy(font = f, fontName = null) } }
    Text(loc("Color"), color = Theme.muted, fontWeight = FontWeight.Bold)
    Swatches(st.text) { c -> model.setCaptionStyle(k) { it.copy(text = c) } }
    var outline by remember(k, st.strokeWidth) { mutableStateOf(st.strokeWidth) }
    Row {
        Text(loc("Outline"), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
        Text("${(outline * 100).toInt()}", color = Color.White, fontWeight = FontWeight.Bold)
    }
    BSlider(outline, 0.0..1.0, { outline = it }, { model.setCaptionStyle(k) { it.copy(strokeWidth = outline) } })
    OnOffRow("Shadow", isOn = st.shadow) { on -> model.setCaptionStyle(k) { it.copy(shadow = on) } }
    OnOffRow("Box", isOn = st.box) { on -> model.setCaptionStyle(k) { it.copy(box = on) } }
    if (st.box) Swatches(st.boxColor) { c -> model.setCaptionStyle(k) { it.copy(boxColor = c) } }
    if (st.strokeWidth > 0.001) {
        Text(loc("Outline"), color = Theme.muted, fontWeight = FontWeight.Bold)
        Swatches(st.stroke) { c -> model.setCaptionStyle(k) { it.copy(stroke = c) } }
    }
    if (st.anim == cz.krechler.bombocut.model.CaptionAnim.highlight) {
        Text(loc("Highlight"), color = Theme.muted, fontWeight = FontWeight.Bold)
        Swatches(st.highlight) { c -> model.setCaptionStyle(k) { it.copy(highlight = c) } }
    }
    OnOffRow("CAPS", isOn = st.caps) { on -> model.setCaptionStyle(k) { it.copy(caps = on) } }
    Text(loc("Animation"), color = Theme.muted, fontWeight = FontWeight.Bold)
    Row(Modifier.horizontalScroll(androidx.compose.foundation.rememberScrollState()),
        horizontalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp)) {
        for ((a, name) in listOf(cz.krechler.bombocut.model.CaptionAnim.none to "None", cz.krechler.bombocut.model.CaptionAnim.fade to "Fade",
                                 cz.krechler.bombocut.model.CaptionAnim.pop to "Pop", cz.krechler.bombocut.model.CaptionAnim.slide to "Slide up",
                                 cz.krechler.bombocut.model.CaptionAnim.highlight to "Highlight", cz.krechler.bombocut.model.CaptionAnim.words to "Word by word",
                                 cz.krechler.bombocut.model.CaptionAnim.typewriter to "Typewriter")) {
            val on = st.anim == a
            Text(loc(name), color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold,
                 modifier = Modifier.background(if (on) Theme.accent else Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(50))
                     .clickable { model.setCaptionStyle(k) { it.copy(anim = a) } }
                     .padding(horizontal = 14.dp, vertical = 8.dp))
        }
    }
}

/** The phone's own fonts (iOS FontPicker.builtIn, named for what they are on Android). */
private val fontChoices = listOf(
    cz.krechler.bombocut.model.CaptionFont.heavy to "System", cz.krechler.bombocut.model.CaptionFont.rounded to "Rounded",
    cz.krechler.bombocut.model.CaptionFont.condensed to "Condensed", cz.krechler.bombocut.model.CaptionFont.serif to "Serif",
    cz.krechler.bombocut.model.CaptionFont.typewriter to "Typewriter", cz.krechler.bombocut.model.CaptionFont.mono to "Mono",
)

@Composable
fun FontPills(current: cz.krechler.bombocut.model.CaptionFont, pick: (cz.krechler.bombocut.model.CaptionFont) -> Unit) {
    Text(loc("Font"), color = Theme.muted, fontWeight = FontWeight.Bold)
    Row(Modifier.horizontalScroll(androidx.compose.foundation.rememberScrollState()),
        horizontalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp)) {
        for ((f, name) in fontChoices) {
            val on = f == current
            Text(loc(name), color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold,
                 fontFamily = androidx.compose.ui.text.font.FontFamily(cz.krechler.bombocut.engine.TextRenderer.typeface(f)),
                 modifier = Modifier.background(if (on) Theme.accent else Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(50))
                     .clickable { pick(f) }
                     .padding(horizontal = 14.dp, vertical = 8.dp))
        }
    }
}

/** Ends a typing undo step 0.8 s after the last key, or when the panel goes away. */
@Composable
private fun TypingStep(model: EditorModel, text: String) {
    androidx.compose.runtime.LaunchedEffect(text) {
        kotlinx.coroutines.delay(800)
        model.laneDragEnded()
    }
    androidx.compose.runtime.DisposableEffect(Unit) { onDispose { model.laneDragEnded() } }
}

// MARK: Remove silence (iOS SilenceSheet, for the picked clip)

@Composable
fun SilenceSheet(model: EditorModel) {
    val sel = model.selectedIndex ?: return
    var all by remember { mutableStateOf(false) }
    val clips = model.project.clips
    // which clips, by id (their loudness is read once per clip and range)
    val targets = if (all) clips.filter { !it.still } else listOf(clips[sel])
    val key = targets.map { Triple(it.id, it.inPoint, it.outPoint) }
    var levels by remember { mutableStateOf<Map<java.util.UUID, List<Float>?>>(emptyMap()) }
    var reading by remember { mutableStateOf(true) }
    androidx.compose.runtime.LaunchedEffect(key) {
        reading = true
        val got = HashMap(levels)
        for (c in targets) if (!got.containsKey(c.id)) {
            got[c.id] = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) { cz.krechler.bombocut.engine.Silence.levels(c) }
            levels = HashMap(got)
        }
        reading = false
    }
    var minSilence by remember { mutableStateOf(0.5) }
    val s = cz.krechler.bombocut.engine.Silence.Settings(minSilence = minSilence)
    val plan = targets.mapNotNull { c ->
        val lv = levels[c.id] ?: return@mapNotNull null
        val q = cz.krechler.bombocut.engine.Silence.quiet(lv, cz.krechler.bombocut.engine.Silence.autoThreshold(lv), minSilence)
        val cuts = cz.krechler.bombocut.engine.Silence.cuts(q, c.outPoint - c.inPoint, s)
        if (cuts.isEmpty()) null else c to cuts
    }
    val pauses = plan.sumOf { it.second.size }
    val shorter = plan.sumOf { (c, cuts) -> cuts.sumOf { it.endInclusive - it.start } / maxOf(c.speed, 0.01) }
    Text(loc("Remove silence"), color = Color.White, fontWeight = FontWeight.Black)
    Row(horizontalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp)) {
        for ((on, name) in listOf(false to "This clip", true to "All clips")) {
            Text(loc(name), color = if (all == on) Color.Black else Color.White, fontWeight = FontWeight.Bold,
                 modifier = Modifier.background(if (all == on) Theme.accent else Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(50))
                     .clickable { all = on }.padding(horizontal = 14.dp, vertical = 8.dp))
        }
    }
    val noSound = !reading && targets.all { levels.containsKey(it.id) && levels[it.id] == null }
    Text(when {
        reading && pauses == 0 -> loc("Listening to the sound…")
        noSound -> loc("No clips with sound.")
        pauses == 0 -> loc("No pauses to cut with these settings.")
        else -> locf("Pauses to cut: %d, %@ shorter.", pauses, Fmt.duration(shorter))
    }, color = Theme.muted, fontWeight = FontWeight.SemiBold)
    Row {
        Text(loc("Shortest pause"), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
        Text(Fmt.cFixed(minSilence, 1) + " s", color = Color.White, fontWeight = FontWeight.Bold)
    }
    BSlider(minSilence, 0.2..2.0, { minSilence = it }, {})
    TextButton({
        // one undo step for every clip; each clip is replaced by its pieces, by id (indexes shift as pieces go in)
        val pieces = plan.mapNotNull { (c, cuts) -> cz.krechler.bombocut.engine.Silence.pieces(c, cuts, s.fade)?.let { c.id to it } }.toMap()
        if (pieces.isEmpty()) return@TextButton
        model.mutate { p -> p.copy(clips = p.clips.flatMap { pieces[it.id] ?: listOf(it) }) }
    }, enabled = pauses > 0, modifier = Modifier.fillMaxWidth().background(if (pauses > 0) Theme.accent else Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(14.dp))) {
        Text(loc("Remove silence"), color = if (pauses > 0) Color.Black else Theme.muted, fontWeight = FontWeight.Bold)
    }
    Text(loc("Captions, texts and sounds move along with their footage. Undo brings everything back."), color = Theme.muted)
}
