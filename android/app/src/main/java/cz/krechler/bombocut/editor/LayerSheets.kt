// Part port of Bombocut/Editor/EditorModel.swift (addText, sounds) and the text / sound panels (iOS ad3827a):
// add a text or a sound at the playhead, pick them in their lanes, change the words, size, volume, fades, delete.
// Not yet: fonts, colors, outline / shadow / box tabs, presets, keyframes, moving and trimming in the lanes.
package cz.krechler.bombocut.editor

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.FormatItalic
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.filled.Remove
import androidx.compose.material.icons.filled.DragHandle
import cz.krechler.bombocut.model.stack

import android.content.Context
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.provider.OpenableColumns
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.ui.Alignment
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.ui.unit.sp
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.heightIn
import androidx.compose.material3.Icon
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
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.foundation.layout.ime
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import cz.krechler.bombocut.app.Fmt
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.app.locf
import cz.krechler.bombocut.model.AudioItem
import cz.krechler.bombocut.model.splitCue
import cz.krechler.bombocut.model.mergeCue
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.Media
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Paths
import cz.krechler.bombocut.model.restyled
import cz.krechler.bombocut.engine.timelineBeats
import java.io.File
import java.util.UUID

fun EditorModel.selectOverlay(id: UUID?) {
    // choosing a Stack's layers: a tap adds or takes away
    stackLayersPick?.let { (sid, set) -> if (id != null) stackLayersPick = sid to (if (id in set) set - id else set + id); return }
    // Apply to > Pick overlays / texts: a tap adds or takes away
    applyPick?.let { a ->
        if (id != null && a.target == PickTarget.any) { applyPick = a.tapped(project.stack(ofLayer = id)?.takeIf { !it.open }?.id ?: id); return }
        if (id != null && (a.target == PickTarget.layers || a.target == PickTarget.texts)) applyPick = a.tapped(id); return
    }
    // choosing what goes into a new Stack: layers too (iOS 1.5 24, a Stack of layers only)
    stackPick?.let { s -> if (id != null) stackPick = if (id in s) s - id else s + id; return }
    // a layer of a closed Stack: the Stack is what gets picked (open it to edit the layer on its own)
    id?.let { project.stack(ofLayer = it) }?.takeIf { !it.open }?.let { st ->
        selectedOverlayID = null; selectedClipID = null; selectedAudioID = null; selectedCue = null; selectedStackID = st.id
        return
    }
    selectedOverlayID = id
    if (id != null) { selectedClipID = null; selectedAudioID = null; selectedCue = null; selectedStackID = null }
}
fun EditorModel.selectAudio(id: UUID?) {
    // Apply to > Pick sounds: a tap adds or takes away
    applyPick?.let { a -> if (id != null && a.target == PickTarget.sounds) applyPick = a.tapped(id); return }
    selectedAudioID = id; if (id != null) { selectedClipID = null; selectedOverlayID = null; selectedCue = null } }
fun EditorModel.selectCue(track: Int, id: UUID?) {
    // merging (iOS mergePick): a tap on one of the two neighbours joins it with the picked line; anything else lets go
    mergePick?.let { pick ->
        mergePick = null
        if (id != null && selectedCue?.first == track && id in mergeNeighbours(track, pick)) { finishMerge(track, pick, id); return }
    }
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
    // the placeholder word: the panel opens typing (iOS focusNewText = text == nil)
    focusNewText = text == loc("Text")
}

/** iOS addAdjustment: an adjustment layer at the playhead, picked (its Adjust panel opens). */
fun EditorModel.addAdjustment() {
    val start = minOf(currentTime, maxOf(0.0, duration - 0.5))
    val o = Overlay(kind = OverlayKind.Adjustment, start = start, duration = minOf(Defaults.layerLength, maxOf(0.5, duration - start)))
    mutate { p -> p.copy(overlays = p.overlays + o) }
    selectOverlay(o.id)
}

fun EditorModel.changeOverlay(id: UUID, change: (Overlay) -> Overlay) {
    val i = project.overlays.indexOfFirst { it.id == id }.takeIf { it >= 0 } ?: return
    val n = change(project.overlays[i])
    if (n == project.overlays[i]) return
    mutate { p -> p.copy(overlays = p.overlays.toMutableList().also { it[i] = n }) }
}

/** A copy right after the original (iOS Duplicate), picked. */
fun EditorModel.duplicateOverlay(id: UUID) {
    val o = project.overlays.firstOrNull { it.id == id } ?: return
    val c = o.copy(id = UUID.randomUUID(), start = minOf(o.end, maxOf(0.0, duration - o.duration)))
    mutate { p -> p.copy(overlays = p.overlays + c) }
    selectOverlay(c.id)
}

fun EditorModel.duplicateAudio(id: UUID) {
    val a = project.audio.firstOrNull { it.id == id } ?: return
    val c = a.copy(id = UUID.randomUUID(), start = a.end)
    mutate { p -> p.copy(audio = p.audio + c) }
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
    var a = o.copy(duration = local)
    var b = o.copy(id = UUID.randomUUID(), start = cut, duration = o.duration - local)
    (o.kind as? OverlayKind.Video)?.let { v ->
        b = b.copy(kind = v.copy(inPoint = if (o.isCurved) o.sourceTime(cut) else v.inPoint + local * o.speed))
    }
    if (o.keys.isNotEmpty()) {
        a = a.copy(keys = o.keys.filter { it.t < local - 0.001 } + o.cutKey(cut, local))
        b = b.copy(keys = listOf(o.cutKey(cut, 0.0)) +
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

/** A video layer at the playhead, as long as the video (or the rest of the project), iOS addMediaOverlay(isVideo). */
fun EditorModel.addVideoLayer(file: String, sourceDuration: Double, aspect: Double) {
    val start = minOf(currentTime, maxOf(0.0, duration - 0.5))
    val o = Overlay(kind = OverlayKind.Video(file, sourceDuration, 0.0), start = start,
                    duration = minOf(sourceDuration, maxOf(0.5, duration - start)), aspect = aspect)
    mutate { p -> p.copy(overlays = p.overlays + o) }
    selectOverlay(o.id)
}

object PictureImport {
    /** Copies the picked picture or video in and adds it at the playhead as a layer; false when it can't be read. */
    suspend fun add(context: Context, uri: Uri, model: EditorModel): Boolean {
        if (context.contentResolver.getType(uri)?.startsWith("video/") == true) return addVideo(context, uri, model)
        val f = Media.copyIn(context, uri) ?: return false
        val o = android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds = true }
        android.graphics.BitmapFactory.decodeFile(f.path, o)
        if (o.outWidth <= 0 || o.outHeight <= 0) { f.delete(); return false }
        model.addPicture(f.name, o.outWidth.toDouble() / o.outHeight)
        return true
    }

    private suspend fun addVideo(context: Context, uri: Uri, model: EditorModel): Boolean {
        val f = Media.copyIn(context, uri) ?: return false
        val r = android.media.MediaMetadataRetriever()
        val info = try {
            r.setDataSource(f.path)
            val d = (r.extractMetadata(android.media.MediaMetadataRetriever.METADATA_KEY_DURATION)?.toDoubleOrNull() ?: 0.0) / 1000
            var w = r.extractMetadata(android.media.MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toDoubleOrNull() ?: 0.0
            var h = r.extractMetadata(android.media.MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toDoubleOrNull() ?: 0.0
            val rot = r.extractMetadata(android.media.MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
            if (rot % 180 != 0) { val t = w; w = h; h = t }
            Triple(d, w, h)
        } catch (e: Exception) { null } finally { r.release() }
        if (info == null || info.first <= 0.05 || info.third <= 0) { f.delete(); return false }
        model.addVideoLayer(f.name, info.first, info.second / info.third)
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
    // its placement (and its keyframed moves) on the other layers (iOS ApplyRow .overlayTransform)
    LayerApplyRow(model, LayerApply.transform)
    CrossCopyRow(model, cz.krechler.bombocut.model.CopyProp.transform)
    // its own crop (iOS CropSheet on a layer): shapes, soft edge, mirror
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

/** The tabs of a text's panel (iOS OverlaySheet.Tab for a text): the words, the font with size and spacing, the
 *  look, your saved looks. Blend, opacity, duplicate and delete are in Composite, like iOS. */
enum class TextTab(val title: String) { text("Text"), font("Font"), style("Style"), presets("Presets") }

@Composable
fun TextSheet(model: EditorModel) {
    val o = model.selectedOverlay ?: return
    val k = o.kind as? OverlayKind.Text ?: return
    var text by remember(o.id) { mutableStateOf(k.text) }
    var tab by remember { mutableStateOf(TextTab.text) }
    TypingStep(model, text)
    // a text just added opens on the Text tab (its field takes the flag), whatever tab was open before
    androidx.compose.runtime.LaunchedEffect(o.id) { if (model.focusNewText) tab = TextTab.text }
    // another tab: the typing step ends first, so an edit there is its own later undo step
    androidx.compose.runtime.LaunchedEffect(tab) { model.laneDragEnded() }
    // the tabs, and the text's length on the right (iOS OverlaySheet header), staying at the top
    PanelHeader(0) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(Modifier.weight(1f).horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            for (t in BasicMode.textTabs) {
                val on = t == tab
                Text(loc(t.title), color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold, maxLines = 1,
                     modifier = Modifier.background(if (on) Theme.accent else Theme.panel2, RoundedCornerShape(50)).clickable { tab = t }
                         .padding(horizontal = 14.dp, vertical = 8.dp))
            }
        }
        Text(cz.krechler.bombocut.app.Fmt.duration(o.duration), color = Theme.muted, fontWeight = FontWeight.Bold, fontSize = 14.sp)
    }
    }
    fun style(change: (cz.krechler.bombocut.model.CaptionStyle) -> cz.krechler.bombocut.model.CaptionStyle) =
        model.changeOverlay(o.id) { ov -> ov.copy(style = change(ov.style)) }
    // the look under the finger (model.shown): sliders and colors change the text on the video while they move,
    // one undo step when the finger lifts (iOS editOverlay between liveEditBegan and liveEditEnded)
    val ls = model.shown.overlays.firstOrNull { it.id == o.id }?.style ?: o.style
    fun live(change: (cz.krechler.bombocut.model.CaptionStyle) -> cz.krechler.bombocut.model.CaptionStyle) =
        model.editLive { p -> p.copy(overlays = p.overlays.map { if (it.id == o.id) it.copy(style = change(it.style)) else it }) }
    val base = cz.krechler.bombocut.model.Overlay.defaultTextStyle
    /** iOS slider: no number beside the title, live on the video, a double tap goes back to the new text's value. */
    @Composable
    fun number(label: String, value: Double, range: ClosedFloatingPointRange<Double>, def: Double,
               set: (cz.krechler.bombocut.model.CaptionStyle, Double) -> cz.krechler.bombocut.model.CaptionStyle) {
        Text(loc(label), color = Theme.muted, fontWeight = FontWeight.Bold)
        SliderReset({ live { set(it, def) }; model.liveEnded() }) {
            BSlider(value, range, { v -> live { set(it, v) } }, { model.liveEnded() })
        }
    }
    @Composable
    fun colors(label: String, value: cz.krechler.bombocut.model.RGBA,
               set: (cz.krechler.bombocut.model.CaptionStyle, cz.krechler.bombocut.model.RGBA) -> cz.krechler.bombocut.model.CaptionStyle) {
        Text(loc(label), color = Theme.muted, fontWeight = FontWeight.Bold)
        Swatches(value, live = { c -> live { set(it, c) } }, ended = { model.liveEnded() }) { c -> style { set(it, c) } }
    }
    when (tab) {
        TextTab.text -> androidx.compose.runtime.key(o.id) {
          fun type(t: String) {
              text = t
              // typing is one undo step (it ends a moment after the last key, or when the panel closes)
              model.laneDragBegan()
              model.laneDragChanged { p -> p.copy(overlays = p.overlays.map { if (it.id == o.id) it.copy(kind = OverlayKind.Text(t)) else it }) }
          }
          val focus = remember { androidx.compose.ui.focus.FocusRequester() }
          var typing by remember(o.id) { mutableStateOf(false) }
          // a text just added: typing right away, a moment after the panel is up (iOS focusNewText, 0.35 s)
          androidx.compose.runtime.LaunchedEffect(o.id) {
              if (!model.focusNewText) return@LaunchedEffect
              model.focusNewText = false
              kotlinx.coroutines.delay(350)
              runCatching { focus.requestFocus() }
          }
          // the keyboard put away: typing ends, like iOS (Android keeps the field focused otherwise)
          val imeInsets = androidx.compose.foundation.layout.WindowInsets.ime
          val density = androidx.compose.ui.platform.LocalDensity.current
          val imeUp by remember { androidx.compose.runtime.derivedStateOf { imeInsets.getBottom(density) > 0 } }
          val fm = androidx.compose.ui.platform.LocalFocusManager.current
          val imeSeen = remember(o.id) { booleanArrayOf(false) }
          androidx.compose.runtime.LaunchedEffect(imeUp) {
              if (imeUp) imeSeen[0] = true else if (imeSeen[0] && typing) { imeSeen[0] = false; fm.clearFocus() }
          }
          // the panel closed (or another tab) with the text left empty: the placeholder word comes back
          androidx.compose.runtime.DisposableEffect(o.id) {
              onDispose { if (text.isBlank()) { type(loc("Text")); model.laneDragEnded() } }
          }
          OutlinedTextField(
            text, { t -> type(t) },
            Modifier.fillMaxWidth().focusRequester(focus).onFocusChanged { f ->
                if (f.isFocused == typing) return@onFocusChanged
                typing = f.isFocused
                val placeholder = loc("Text")
                // the placeholder word goes away as you start typing; an empty text gets it back (iOS)
                // only the field empties: the text changes (one undo step) with the first key
                if (f.isFocused && text == placeholder) text = ""
                if (!f.isFocused && text.isBlank()) type(placeholder)
            },
            colors = OutlinedTextFieldDefaults.colors(focusedTextColor = Color.White, unfocusedTextColor = Color.White,
                                                      focusedBorderColor = Theme.accent, cursorColor = Theme.accent),
          )
        }
        // the font, then size and spacing (iOS fontTab + textLook)
        TextTab.font -> {
            FontPicker(ls, k.text.ifEmpty { "Aa" }, live = { c -> live { c.apply(it) } }, ended = { model.liveEnded() }) { c ->
                model.changeOverlay(o.id) { ov -> ov.copy(style = c.apply(ov.style)) } }
            number("Size", ls.size, 0.03..0.4, base.size) { st, v -> st.copy(size = v) }
            number("Letter spacing", ls.tracking, -0.2..1.0, base.tracking) { st, v -> st.copy(tracking = v) }
            number("Line spacing", ls.lineSpacing, 0.2..4.0, base.lineSpacing) { st, v -> st.copy(lineSpacing = v) }
            LayerApplyRow(model, LayerApply.font)
        }
        // colors, outline, shadow, box, capitals (iOS styleTab)
        TextTab.style -> {
            colors("Color", ls.text) { st, c -> st.copy(text = c) }
            colors("Outline", ls.stroke) { st, c -> st.copy(stroke = c) }
            number("Outline width", ls.strokeWidth, 0.0..2.0, base.strokeWidth) { st, v -> st.copy(strokeWidth = v) }
            if (ls.strokeWidth > 0.001)
                OnOffRow("Outline outside only", isOn = ls.strokeOutside) { on -> style { it.copy(strokeOutside = on) } }
            OnOffRow("Shadow", isOn = ls.shadow) { on -> style { it.copy(shadow = on) } }
            if (ls.shadow) {
                number("Shadow opacity", ls.shadowOpacity, 0.05..1.0, base.shadowOpacity) { st, v -> st.copy(shadowOpacity = v) }
                number("Shadow blur", ls.shadowBlur, 0.0..1.2, base.shadowBlur) { st, v -> st.copy(shadowBlur = v) }
                number("Shadow distance", ls.shadowDistance, 0.0..0.6, base.shadowDistance) { st, v -> st.copy(shadowDistance = v) }
                number("Shadow angle", ls.shadowAngle, 0.0..360.0, base.shadowAngle) { st, v -> st.copy(shadowAngle = v) }
            }
            OnOffRow("Box", isOn = ls.box) { on -> style { it.copy(box = on) } }
            if (ls.box) {
                colors("Box color", ls.boxColor) { st, c -> st.copy(boxColor = c) }
                number("Box opacity", ls.boxOpacity, 0.1..1.0, base.boxOpacity) { st, v -> st.copy(boxOpacity = v) }
            }
            OnOffRow("Capital letters", isOn = ls.caps) { on -> style { it.copy(caps = on) } }
            LayerApplyRow(model, LayerApply.textStyle)
        }
        // your saved looks (iOS Presets tab)
        TextTab.presets -> {
            TextPresetsRow(model, o)
            LayerApplyRow(model, LayerApply.textStyle)
        }
    }
}

@Composable
fun SoundSheet(model: EditorModel) {
    val a = model.selectedAudio ?: return
    Text(a.name, color = Color.White, fontWeight = FontWeight.Bold)
    var vol by remember(a.id, a.volume) { mutableStateOf(a.volume) }
    Row {
        Text(loc("Volume"), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
        Text(cz.krechler.bombocut.model.Gain.label(vol), color = Color.White, fontWeight = FontWeight.Bold)
    }
    // in dB: left end silent, middle 0 dB, right end +32 dB (see Gain)
    BSlider(cz.krechler.bombocut.model.Gain.position(vol), 0.0..1.0, { vol = cz.krechler.bombocut.model.Gain.fromPosition(it) },
            { model.changeAudio(a.id) { it.copy(volume = vol) } })
    var fin by remember(a.id, a.fadeIn) { mutableStateOf(a.fadeIn ?: 0.0) }
    Row {
        Text(loc("Fade in"), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
        Text(Fmt.cFixed(fin, 1) + " s", color = Color.White, fontWeight = FontWeight.Bold)
    }
    BSlider(fin, 0.0..3.0, { fin = it }, { model.changeAudio(a.id) { it.copy(fadeIn = fin.takeIf { v -> v > 0.01 }) } })
    var fout by remember(a.id, a.fadeOut) { mutableStateOf(a.fadeOut ?: 0.0) }
    Row {
        Text(loc("Fade out"), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
        Text(Fmt.cFixed(fout, 1) + " s", color = Color.White, fontWeight = FontWeight.Bold)
    }
    BSlider(fout, 0.0..3.0, { fout = it }, { model.changeAudio(a.id) { it.copy(fadeOut = fout.takeIf { v -> v > 0.01 }) } })
    SoundApplyRow(model, SoundApply.fade)
    // faster or slower, pitch kept (iOS speedRow)
    Text(loc("Speed"), color = Theme.muted, fontWeight = FontWeight.Bold)
    Row(horizontalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(6.dp)) {
        for (v in soundSpeeds) {
            val on = kotlin.math.abs(a.speed - v) < 0.001
            Text(cz.krechler.bombocut.app.Fmt.speed(v), color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold,
                 textAlign = androidx.compose.ui.text.style.TextAlign.Center, maxLines = 1,
                 modifier = Modifier.weight(1f).background(if (on) Theme.accent else Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(50))
                     .clickable { model.setAudioSpeed(a.id, v) }.padding(vertical = 8.dp))
        }
    }
    BeatsRow(model, a)
    Row {
        TextButton({ model.duplicateAudio(a.id) }) { Text(loc("Duplicate"), color = Color.White, fontWeight = FontWeight.Bold) }
        TextButton({ model.deleteAudio(a.id) }) { Text(loc("Delete"), color = Color(0xFFFF453A), fontWeight = FontWeight.Bold) }
    }
}

/** Beats on a sound (iOS toggleBeats): found once on the phone, marked on the sound, things snap to them. */
@Composable
private fun BeatsRow(model: EditorModel, a: AudioItem) {
    var finding by remember(a.id) { mutableStateOf(false) }
    var note by remember(a.id) { mutableStateOf<String?>(null) }
    var found by remember(a.id) { mutableStateOf(0) }
    androidx.compose.runtime.LaunchedEffect(a.id, a.beatsOn) {
        if (a.beatsOn != true || cz.krechler.bombocut.engine.BeatCache.known(a.file) != null) return@LaunchedEffect
        finding = true
        val b = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Default) { cz.krechler.bombocut.engine.BeatCache.find(a.file) }
        finding = false
        note = if (b.size < 4) loc("No steady beat found in this sound.") else null
        found++
        // the lane reads the cache: touching the selection redraws it with the ticks
        model.selectAudio(null); model.selectAudio(a.id)
    }
    OnOffRow("Beats", isOn = a.beatsOn == true) { on -> model.changeAudio(a.id) { it.copy(beatsOn = if (on) true else null) } }
    if (finding) Text(loc("Finding the beats…"), color = Theme.muted)
    note?.let { Text(it, color = Theme.muted) }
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
    // what snaps to the beat: the project's own BPM grid when it's on (it wins over the beats found in music,
    // iOS decisions 2026-12-02), otherwise the beats of sounds with Beats on
    val g = p.tempo
    if (g != null && g.on) targets += g.times(maxOf(0.0, t - reach - g.beat), t + reach + g.beat)
    else for (a in p.audio) if (a.id != skip) targets += a.timelineBeats
    val best = targets.minByOrNull { kotlin.math.abs(it - t) } ?: return t
    return if (kotlin.math.abs(best - t) <= reach) best else t
}

/** How far `start` / `end` move so the nearer of them snaps (a moved block keeps its length). */
internal fun EditorModel.moveSnap(start: Double, end: Double, reach: Double, skip: UUID): Double {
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

/** Every color control in the app (iOS ColorControl): see ColorControl.kt. */
@Composable
fun Swatches(current: cz.krechler.bombocut.model.RGBA, live: ((cz.krechler.bombocut.model.RGBA) -> Unit)? = null,
             ended: (() -> Unit)? = null, pick: (cz.krechler.bombocut.model.RGBA) -> Unit) = ColorControl(current, pick, live, ended)

/** The look of a whole captions track (iOS: Captions > Style). Lines and characters per line come later (they cut
 *  the lines again, which needs the cutter on Android). */
fun EditorModel.setCaptionStyle(track: Int, change: (cz.krechler.bombocut.model.CaptionStyle) -> cz.krechler.bombocut.model.CaptionStyle) = mutate { p ->
    val tracks = p.captionTracks.toMutableList()
    val caps = tracks.getOrNull(track) ?: return@mutate p
    val n = change(caps.style)
    if (n == caps.style) return@mutate p
    // a look changed by hand is no longer the preset's: its card isn't picked any more (iOS setStyle)
    tracks[track] = caps.copy(style = n, templateID = null)
    p.copy(captionTracks = tracks)
}

/** A style change that changes how the lines are cut (punctuation, natural breaks): cut again, edits kept. */
fun EditorModel.recutStyle(track: Int, change: (cz.krechler.bombocut.model.CaptionStyle) -> cz.krechler.bombocut.model.CaptionStyle) = mutate { p ->
    val tracks = p.captionTracks.toMutableList()
    val caps = tracks.getOrNull(track) ?: return@mutate p
    if (change(caps.style) == caps.style) return@mutate p
    tracks[track] = caps.restyled(change)
    p.copy(captionTracks = tracks)
}

/** Lines and length cut the lines again from the words (your edits kept, like iOS restyle). */
fun EditorModel.recutCaptions(track: Int, lines: Int, maxChars: Int) = mutate { p ->
    val tracks = p.captionTracks.toMutableList()
    val caps = tracks.getOrNull(track) ?: return@mutate p
    if (caps.style.lines == lines && caps.style.maxChars == maxChars) return@mutate p
    tracks[track] = caps.restyled { it.copy(lines = lines, maxChars = maxChars) }
    // your own preset picked: it keeps the lines and length too (iOS remember)
    caps.templateID?.let { tid ->
        val list = cz.krechler.bombocut.model.TemplateStore.load()
        val i = list.indexOfFirst { it.id == tid }
        if (i >= 0) cz.krechler.bombocut.model.TemplateStore.save(list.toMutableList().also {
            it[i] = it[i].copy(style = it[i].style.copy(lines = lines, maxChars = maxChars))
        })
    }
    p.copy(captionTracks = tracks)
}

/** A captions track's style changed while a finger is still on a slider (iOS editCaptions between liveEditBegan
 *  and liveEditEnded): shown on the video, one undo step at [EditorModel.liveEnded]. No longer a preset's look. */
internal fun captionLive(model: EditorModel, k: Int, change: (cz.krechler.bombocut.model.CaptionStyle) -> cz.krechler.bombocut.model.CaptionStyle) =
    model.editLive { p ->
        val tr = p.captionTracks.toMutableList()
        tr.getOrNull(k)?.let { tr[k] = it.copy(style = change(it.style), templateID = null) }
        p.copy(captionTracks = tr)
    }

/** The style of a captions track in sections, like iOS CaptionsSheet styleSections. */
enum class CaptionStyleSection(val title: String) {
    layout("Layout"), font("Font"), color("Color"), outline("Outline"), shadow("Shadow"), box("Box"), animation("Animation")
}

@Composable
internal fun CaptionStyleControls(model: EditorModel, k: Int) {
    // the live change under the finger shows in the panel too (model.shown)
    val st = model.shown.captionTracks.getOrNull(k)?.style ?: return
    val gap = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp)
    // the open section is remembered while the app runs (iOS @State styleSection)
    // the open section is remembered across launches (iOS @AppStorage("captionStyleTab"))
    val sctx = androidx.compose.ui.platform.LocalContext.current
    val sprefs = remember { cz.krechler.bombocut.app.PrefsSettings(sctx) }
    var section by remember {
        mutableStateOf(CaptionStyleSection.entries.firstOrNull { it.name == sprefs.string("captionStyleSection") } ?: CaptionStyleSection.layout)
    }
    val firstSection = remember { arrayOf(true) }
    androidx.compose.runtime.LaunchedEffect(section) {
        sprefs.set("captionStyleSection", section.name)
        // opening the tab isn't a switch (the tab's own effect shows a caption already)
        if (firstSection[0]) { firstSection[0] = false; return@LaunchedEffect }
        // another section: a caption fully on screen to judge it (iOS showCaptionForStyling on section change)
        model.captionStyleSectionChanged++
    }
    // Layout open: the captions move with a finger in the preview (iOS: "where they sit: drag them in the preview")
    androidx.compose.runtime.DisposableEffect(section) {
        model.captionLayoutOpen = section == CaptionStyleSection.layout
        onDispose { model.captionLayoutOpen = false }
    }
    // the sections as small chips, white when open (iOS), staying under the tabs while the section scrolls
    PanelHeader(1) {
    Row(Modifier.horizontalScroll(androidx.compose.foundation.rememberScrollState()),
        horizontalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(6.dp)) {
        for (sec in CaptionStyleSection.entries) {
            val on = sec == section
            Text(loc(sec.title), color = if (on) Color.Black else Color.White.copy(alpha = 0.85f), fontWeight = FontWeight.Bold,
                 fontSize = 13.sp, maxLines = 1,
                 modifier = Modifier.background(if (on) Color.White else Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(50))
                     .clickable { section = sec }.padding(horizontal = 11.dp, vertical = 5.dp))
        }
    }
    }
    // the style a double tap on a slider goes back to (iOS: the default preset's)
    val base = cz.krechler.bombocut.model.CaptionTemplate.builtIns[0].style
    /** A style slider (iOS slider): the captions change on the video while the finger moves, one undo step; a double
     *  tap goes back to the default preset's value; no number beside the title, like iOS. */
    @Composable
    fun number(label: String, value: Double, range: ClosedFloatingPointRange<Double>, scale: Double = 100.0, unit: String = "",
               def: Double? = null,
               set: (Double) -> (cz.krechler.bombocut.model.CaptionStyle) -> cz.krechler.bombocut.model.CaptionStyle) {
        fun live(v: Double) = model.editLive { p ->
            val tr = p.captionTracks.toMutableList()
            tr.getOrNull(k)?.let { tr[k] = it.copy(style = set(v)(it.style), templateID = null) }
            p.copy(captionTracks = tr)
        }
        Text(loc(label), color = Theme.muted, fontWeight = FontWeight.Bold)
        SliderReset({ def?.let { live(it); model.liveEnded() } }) {
            BSlider(value, range, { live(it) }, { model.liveEnded() })
        }
    }
    @Composable
    fun colorRow(label: String, value: cz.krechler.bombocut.model.RGBA,
                 set: (cz.krechler.bombocut.model.RGBA) -> (cz.krechler.bombocut.model.CaptionStyle) -> cz.krechler.bombocut.model.CaptionStyle) {
        Text(loc(label), color = Theme.muted, fontWeight = FontWeight.Bold)
        // the captions take the color on the video while a slider in the color menu moves (iOS live), one undo step
        Swatches(value, live = { c -> captionLive(model, k, set(c)) }, ended = { model.liveEnded() }) { c -> model.setCaptionStyle(k, set(c)) }
    }
    val highlightAnim = cz.krechler.bombocut.model.CaptionAnim.highlight
    when (section) {
        // how the words are cut into lines, punctuation, natural breaks, behind the subject, where they sit
        CaptionStyleSection.layout -> {
            Row(verticalAlignment = androidx.compose.ui.Alignment.CenterVertically, horizontalArrangement = gap) {
                // 1 line / 2 lines on one two-sided switch (iOS TwoSideToggle)
                TwoSideToggle("1 line" to Icons.Filled.Remove, "2 lines" to Icons.Filled.DragHandle,
                              st.lines == 1, Modifier.weight(1.3f)) { one -> model.recutCaptions(k, if (one) 1 else 2, st.maxChars) }
                // characters per line: a wheel 8 to 48 in steps of 2 (iOS NumberWheel)
                NumberWheel((8..48 step 2).toList(), st.maxChars, Modifier.weight(1f)) { v -> model.recutCaptions(k, st.lines, v) }
            }
            val ctx = androidx.compose.ui.platform.LocalContext.current
            // remembered for the next captions you make (iOS CaptionPrefs.remember)
            OnOffRow("Commas and full stops", isOn = st.punctuation) { on ->
                cz.krechler.bombocut.model.CaptionPrefs.remember(cz.krechler.bombocut.app.PrefsSettings(ctx), punctuation = on)
                model.recutStyle(k) { it.copy(punctuation = on) }
            }
            OnOffRow("Natural line breaks", "Lines end where sentences and phrases do", isOn = st.naturalBreaks) { on ->
                cz.krechler.bombocut.model.CaptionPrefs.remember(cz.krechler.bombocut.app.PrefsSettings(ctx), natural = on)
                model.recutStyle(k) { it.copy(naturalBreaks = on) }
            }
            OnOffRow("Behind subject", "Needs a subject mask on the clip (Mask tool)", st.behindSubject) { on -> model.setCaptionStyle(k) { it.copy(behindSubject = on) } }
            // Stacked emphasis (iOS 27): key words big on rows of their own
            OnOffRow("Stacked words", "Key words big on their own rows, the rest small. Tap words in Text to change them.",
                     isOn = st.stacked == true) { on -> model.setCaptionStyle(k) { it.copy(stacked = if (on) true else null) } }
        }
        // the font and how the letters sit: size, spacing, capitals
        CaptionStyleSection.font -> {
            if (st.mixFontName != null) Text(loc("Font 1"), color = Theme.muted, fontWeight = FontWeight.Bold)
            FontPicker(st, live = { c -> captionLive(model, k) { c.apply(it) } }, ended = { model.liveEnded() }) { c -> model.setCaptionStyle(k) { c.apply(it) } }
            // the spoken word in a second font (Mixed font); only the app's fonts can be the second one
            OnOffRow("Two fonts", "The longest word of each caption in a second font", isOn = st.mixFontName != null) { on ->
                model.setCaptionStyle(k) { it.copy(mixFontName = if (on) CaptionMix.name else null, mixFontWeight = if (on) CaptionMix.weight else null) } }
            st.mixFontName?.let { mix ->
                Text(loc("Font 2"), color = Theme.muted, fontWeight = FontWeight.Bold)
                FontPicker(st.copy(fontName = mix, fontWeight = st.mixFontWeight),
                           live = { c -> if (c.name != null) captionLive(model, k) { it.copy(mixFontName = c.name, mixFontWeight = c.weight) } },
                           ended = { model.liveEnded() }) { c ->
                    if (c.name != null) model.setCaptionStyle(k) { it.copy(mixFontName = c.name, mixFontWeight = c.weight) } }
            }
            number("Size", st.size, 0.03..0.28, scale = 1000.0, def = base.size) { v -> { it.copy(size = v) } }
            number("Letter spacing", st.tracking, -0.2..1.0, def = base.tracking) { v -> { it.copy(tracking = v) } }
            number("Line spacing", st.lineSpacing, 0.2..4.0, def = base.lineSpacing) { v -> { it.copy(lineSpacing = v) } }
            OnOffRow("Capital letters", isOn = st.caps) { on -> model.setCaptionStyle(k) { it.copy(caps = on) } }
        }
        CaptionStyleSection.color -> {
            colorRow("Text", st.text) { c -> { it.copy(text = c) } }
            colorRow("Highlight", st.highlight) { c -> { it.copy(highlight = c) } }
            OnOffRow("Colorful words", "Every other word purple or yellow", isOn = st.wordColors != null) { on ->
                model.setCaptionStyle(k) { it.copy(wordColors = if (on) cz.krechler.bombocut.model.CaptionStyle.brainrotColors else null) } }
            // the spoken word takes one of 1 to 6 colors (Brainrot); fixed per word, never twice in a row
            OnOffRow("Spoken word in color", "Each spoken word takes one of these colors", isOn = st.activeColors != null) { on ->
                model.setCaptionStyle(k) { it.copy(activeColors = if (on) cz.krechler.bombocut.model.CaptionStyle.brainrotActive else null) } }
            st.activeColors?.let { set ->
                set.forEachIndexed { i, ink ->
                    Row(verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
                        Column(Modifier.weight(1f)) {
                            colorRow(locf("Spoken word color %lld", i + 1), ink) { c -> { s0 -> s0.copy(activeColors = s0.activeColors?.toMutableList()?.also { l -> if (i in l.indices) l[i] = c }) } }
                        }
                        if (set.size > 1) Text("−", color = Color.White, fontWeight = FontWeight.Bold, fontSize = 18.sp,
                            modifier = Modifier.padding(start = 8.dp).background(Theme.panel2, androidx.compose.foundation.shape.CircleShape)
                                .clickable { model.setCaptionStyle(k) { s0 -> s0.copy(activeColors = s0.activeColors?.filterIndexed { j, _ -> j != i }) } }
                                .padding(horizontal = 14.dp, vertical = 6.dp))
                    }
                }
                if (set.size < cz.krechler.bombocut.model.CaptionStyle.maxActiveColors)
                    Text("+  " + loc("Add color"), color = Color.White, fontWeight = FontWeight.Bold,
                         modifier = Modifier.background(Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(50))
                             .clickable { model.setCaptionStyle(k) { s0 -> s0.copy(activeColors = CaptionMix.addColor(s0.activeColors ?: emptyList())) } }
                             .padding(horizontal = 14.dp, vertical = 8.dp))
            }
            Text(loc("Highlight colors the word being said (the Highlight animation)."), color = Theme.muted,
                 fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
        }
        CaptionStyleSection.outline -> {
            colorRow("Outline", st.stroke) { c -> { it.copy(stroke = c) } }
            number("Outline width", st.strokeWidth, 0.0..2.0, def = base.strokeWidth, set = { v -> { it.copy(strokeWidth = v) } })
            if (st.strokeWidth > 0) OnOffRow("Outline outside only", isOn = st.strokeOutside) { on -> model.setCaptionStyle(k) { it.copy(strokeOutside = on) } }
        }
        CaptionStyleSection.shadow -> {
            OnOffRow("Shadow", isOn = st.shadow) { on -> model.setCaptionStyle(k) { it.copy(shadow = on) } }
            if (st.shadow) {
                number("Shadow opacity", st.shadowOpacity, 0.05..1.0, unit = " %", def = base.shadowOpacity) { v -> { it.copy(shadowOpacity = v) } }
                number("Shadow blur", st.shadowBlur, 0.0..1.2, def = base.shadowBlur) { v -> { it.copy(shadowBlur = v) } }
                number("Shadow distance", st.shadowDistance, 0.0..0.6, def = base.shadowDistance) { v -> { it.copy(shadowDistance = v) } }
                number("Shadow angle", st.shadowAngle, 0.0..360.0, scale = 1.0, unit = "°", def = base.shadowAngle) { v -> { it.copy(shadowAngle = v) } }
            }
        }
        CaptionStyleSection.box -> {
            OnOffRow("Box", isOn = st.box) { on -> model.setCaptionStyle(k) { it.copy(box = on) } }
            if (st.box) {
                colorRow("Box color", st.boxColor) { c -> { it.copy(boxColor = c) } }
                number("Box opacity", st.boxOpacity, 0.1..1.0, unit = " %", def = base.boxOpacity) { v -> { it.copy(boxOpacity = v) } }
                OnOffRow("Square corners", isOn = st.boxRadius == 0.0) { on -> model.setCaptionStyle(k) { it.copy(boxRadius = if (on) 0.0 else null) } }
            }
            // a box on the word being said turns the Highlight animation on (iOS)
            OnOffRow("Box on the spoken word", "In the highlight color, with the Highlight animation", isOn = st.wordBox == true) { on ->
                model.setCaptionStyle(k) { it.copy(wordBox = if (on) true else null, anim = if (on) highlightAnim else it.anim) } }
            if (st.wordBox == true) {
                colorRow("Highlight", st.highlight) { c -> { it.copy(highlight = c) } }
                OnOffRow("Box slides to the next word", "Off: it pops onto each word", isOn = st.wordBoxSlide == true) { on ->
                    model.setCaptionStyle(k) { it.copy(wordBoxSlide = if (on) true else null) } }
            }
            // VHS retro (iOS 27): thin lines above and below, the tape look
            OnOffRow("Lines above and below", isOn = st.rules != null) { on ->
                model.setCaptionStyle(k) { it.copy(rules = if (on) cz.krechler.bombocut.model.RGBA.vhsRed else null) } }
            st.rules?.let { rc -> colorRow("Line color", rc) { c -> { it.copy(rules = c) } } }
        }
        CaptionStyleSection.animation -> {
            // live tiles, three a row (iOS CaptionAnimTile); a tap picks it and plays the first caption once
            for (row in cz.krechler.bombocut.model.CaptionAnim.entries.chunked(3)) {
                Row(horizontalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(10.dp)) {
                    for (a in row) CaptionAnimTile(a, st, st.anim == a, Modifier.weight(1f)) {
                        model.setCaptionStyle(k) { it.copy(anim = a) }
                        model.captionPreviewAsk++
                    }
                    repeat(3 - row.size) { androidx.compose.foundation.layout.Spacer(Modifier.weight(1f)) }
                }
            }
            if (st.anim == highlightAnim) colorRow("Highlight", st.highlight) { c -> { it.copy(highlight = c) } }
            // the tape look sits with the animations, like iOS
            OnOffRow("VHS look", "Color fringes, scanlines, noise and a little jitter", isOn = st.vhs == true) { on ->
                model.setCaptionStyle(k) { it.copy(vhs = if (on) true else null) } }
            Text(loc("Tap one to see it on your video."), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
        }
    }
}

/** A font picked in the picker (iOS FontChoice): a built-in kind, or a family's file at a weight. */
data class FontChoice(val font: cz.krechler.bombocut.model.CaptionFont, val name: String? = null, val weight: Double? = null) {
    fun apply(s: cz.krechler.bombocut.model.CaptionStyle) = s.copy(font = font, fontName = name, fontWeight = weight)
}

/** The phone's own fonts, each with the look it fits (iOS FontPicking.builtIn, named for what they are on Android). */
private val builtInFonts = listOf(
    Triple(cz.krechler.bombocut.model.CaptionFont.heavy, "System", cz.krechler.bombocut.model.FontLook.clean),
    Triple(cz.krechler.bombocut.model.CaptionFont.rounded, "Rounded", cz.krechler.bombocut.model.FontLook.round),
    Triple(cz.krechler.bombocut.model.CaptionFont.condensed, "Condensed", cz.krechler.bombocut.model.FontLook.fat),
    Triple(cz.krechler.bombocut.model.CaptionFont.serif, "Serif", cz.krechler.bombocut.model.FontLook.elegant),
    Triple(cz.krechler.bombocut.model.CaptionFont.typewriter, "Typewriter", cz.krechler.bombocut.model.FontLook.technical),
    Triple(cz.krechler.bombocut.model.CaptionFont.mono, "Mono", cz.krechler.bombocut.model.FontLook.technical),
)

@Composable
private fun Pill(label: String, on: Boolean, face: android.graphics.Typeface? = null, tap: () -> Unit) {
    Text(label, color = if (on) Color.Black else Color.White, fontWeight = if (face == null) FontWeight.Bold else null,
         fontFamily = face?.let { androidx.compose.ui.text.font.FontFamily(it) }, maxLines = 1,
         modifier = Modifier.background(if (on) Theme.accent else Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(50))
             .clickable(onClick = tap)
             .padding(horizontal = 14.dp, vertical = 8.dp))
}

/**
 * The font picker (iOS FontMenu + FontBrowser): a bubble with the font's name written in the font, its weights and
 * italic next to it. Tapping the bubble opens all the fonts on the whole screen: tabs Liked (a heart), Imported, then
 * by look, and tiles showing your words in each font (the phone's fonts among them). Tap picks it, a second tap on
 * the font you have (a double tap) likes it or unlikes it. Imported: add .ttf / .otf files, remove one.
 */
@Composable
fun FontPicker(style: cz.krechler.bombocut.model.CaptionStyle, sample: String = "Aa",
               live: ((FontChoice) -> Unit)? = null, ended: (() -> Unit)? = null, pick: (FontChoice) -> Unit) {
    var browsing by remember { mutableStateOf(false) }
    val current = cz.krechler.bombocut.model.FontCatalog.lookup(style.fontName, style.fontWeight)
    // one row like iOS FontMenu: the font bubble (its name in the font, tap for all the fonts), its thickness on the
    // app's slider snapping to the weights the font has (named: Light, Bold...), a round italic button
    val bubbleFace: android.graphics.Typeface = current?.let { (fam, w, it2) -> val (face, axis) = fam.resolve(w, it2); cz.krechler.bombocut.engine.Fonts.typeface(face.ps, axis ?: face.weight) }
        ?: cz.krechler.bombocut.engine.TextRenderer.typeface(style.font) ?: android.graphics.Typeface.DEFAULT
    val bubbleName = current?.first?.title ?: builtInFonts.firstOrNull { it.first == style.font }?.second?.let { loc(it) } ?: loc("Font")
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(12.dp)) {
        Row(Modifier.width(158.dp).heightIn(min = 50.dp).background(Theme.panel2, RoundedCornerShape(50)).clickable { browsing = true }
                .padding(start = 16.dp, end = 12.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(bubbleName, color = Color.White, fontSize = 20.sp, maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis,
                 fontFamily = androidx.compose.ui.text.font.FontFamily(bubbleFace), modifier = Modifier.weight(1f))
            Icon(Icons.Filled.ChevronRight, null, tint = Theme.muted, modifier = Modifier.size(16.dp))
        }
        val ws = current?.let { (fam, _, it2) -> fam.weights(it2) } ?: emptyList()
        val usable = ws.size > 1
        fun nearest(w: Double) = ws.minByOrNull { kotlin.math.abs(it - w) } ?: w
        // the weight under the finger shows in the label; with `live` the text on the video follows it too (iOS
        // FontMenu live), else the font changes once, when the finger lifts. One undo step either way
        var liveW by remember(current?.first?.title) { mutableStateOf<Double?>(null) }
        val sent = remember(current?.first?.title) { arrayOf<Double?>(null) }
        Column(Modifier.weight(1f)) {
            Text(if (usable) loc(weightName(nearest(liveW ?: current!!.second))) else loc("Thickness"), color = Theme.muted,
                 fontWeight = FontWeight.Bold, fontSize = 12.sp, maxLines = 1)
            RoundSlider((liveW ?: current?.let { nearest(it.second) } ?: 0.5).toFloat(), { w ->
                    val snapped = nearest(w.toDouble())
                    liveW = snapped
                    val cur = current
                    // the weight it already has sends nothing (no empty undo step)
                    if (live != null && cur != null && sent[0] != snapped && (sent[0] != null || kotlin.math.abs(snapped - nearest(cur.second)) > 0.5)) {
                        sent[0] = snapped
                        val (face, axis) = cur.first.resolve(snapped, cur.third)
                        live(FontChoice(style.font, face.ps, axis))
                    }
                },
                onValueChangeFinished = {
                    if (live != null) { liveW = null; sent[0] = null; ended?.invoke(); return@RoundSlider }
                    val (fam, weight, it2) = current ?: return@RoundSlider
                    val snapped = liveW ?: return@RoundSlider
                    liveW = null
                    if (kotlin.math.abs(snapped - nearest(weight)) > 0.5) {
                        val (face, axis) = fam.resolve(snapped, it2)
                        pick(FontChoice(style.font, face.ps, axis))
                    }
                }, valueRange = (ws.firstOrNull() ?: 0.0).toFloat()..maxOf(ws.lastOrNull() ?: 1.0, (ws.firstOrNull() ?: 0.0) + 1).toFloat(),
                enabled = usable)
        }
        current?.let { (fam, weight, it2) ->
            if (fam.hasItalic) Box(Modifier.size(42.dp).background(if (it2) Theme.accent else Theme.panel2, androidx.compose.foundation.shape.CircleShape)
                    .clickable { val (face, axis) = fam.resolve(weight, !it2); pick(FontChoice(style.font, face.ps, axis)) },
                contentAlignment = Alignment.Center) {
                Icon(Icons.Filled.FormatItalic, loc("Italic"), tint = if (it2) Color.Black else Color.White, modifier = Modifier.size(20.dp))
            }
        }
    }
    if (browsing) androidx.compose.ui.window.Dialog({ browsing = false },
        androidx.compose.ui.window.DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        FontBrowser(style, sample, pick) { browsing = false }
    }
}

/** A weight's name (iOS FontPicking.weightName). */
fun weightName(w: Double): String = when (Math.round(w / 100.0).toInt() * 100) {
    100 -> "Thin"; 200 -> "Extra Light"; 300 -> "Light"; 400 -> "Regular"; 500 -> "Medium"
    600 -> "Semi Bold"; 700 -> "Bold"; 800 -> "Extra Bold"; 900 -> "Black"; else -> "${Math.round(w)}"
}

object FontSample {
    /** What the font tiles show: the first line of the text, shortened (or "Aa"), in capitals when the style is. */
    fun shown(sample: String, caps: Boolean): String {
        val line = sample.lineSequence().firstOrNull()?.trim().orEmpty().ifEmpty { "Aa" }.let { if (caps) it.uppercase() else it }
        return if (line.length > 14) line.take(13) + "…" else line
    }
}

/** All the fonts on the whole screen (iOS FontBrowser): tabs, then tiles with your words in each font. */
@Composable
private fun FontBrowser(style: cz.krechler.bombocut.model.CaptionStyle, sample: String, pick: (FontChoice) -> Unit, close: () -> Unit) {
    val context = androidx.compose.ui.platform.LocalContext.current
    val prefs = remember { cz.krechler.bombocut.app.PrefsSettings(context) }
    var likedRaw by remember { mutableStateOf(prefs.string(cz.krechler.bombocut.model.FontLikes.key) ?: "") }
    val liked = cz.krechler.bombocut.model.FontLikes.parse(likedRaw)
    var families by remember { mutableStateOf(cz.krechler.bombocut.model.FontCatalog.families) }
    val current = cz.krechler.bombocut.model.FontCatalog.lookup(style.fontName, style.fontWeight)
    var tab by androidx.compose.runtime.saveable.rememberSaveable {
        mutableStateOf(prefs.string("fontTab")?.takeIf { it == "liked" || it == "imported" }
            ?: current?.first?.let { if (it.imported) "imported" else it.looks.firstOrNull()?.name }
            ?: builtInFonts.firstOrNull { it.first == style.font }?.third?.name ?: cz.krechler.bombocut.model.FontLook.clean.name)
    }
    var lastTap by remember { mutableStateOf<Pair<String, Long>?>(null) }
    /** Tap picks it; a second quick tap on the font you have likes it, or unlikes it (iOS tapped). */
    fun tapped(key: String, on: Boolean, select: () -> Unit) {
        val now = System.currentTimeMillis()
        val l = lastTap
        if (on && l != null && l.first == key && now - l.second < 400) {
            likedRaw = cz.krechler.bombocut.model.FontLikes.toggled(likedRaw, key)
            prefs.set(cz.krechler.bombocut.model.FontLikes.key, likedRaw)
            lastTap = null
            return
        }
        if (!on) select()
        lastTap = key to now
    }
    val addFonts = androidx.activity.compose.rememberLauncherForActivityResult(androidx.activity.result.contract.ActivityResultContracts.OpenMultipleDocuments()) { uris ->
        var added = 0
        for (uri in uris) {
            val name = runCatching {
                context.contentResolver.query(uri, arrayOf(android.provider.OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c -> if (c.moveToFirst()) c.getString(0) else null }
            }.getOrNull() ?: continue
            val bytes = runCatching { context.contentResolver.openInputStream(uri)?.use { it.readBytes() } }.getOrNull() ?: continue
            added += cz.krechler.bombocut.model.FontLibrary.add(name, bytes)
        }
        families = cz.krechler.bombocut.model.FontCatalog.families
        if (uris.isNotEmpty() && added == 0)
            android.widget.Toast.makeText(context, loc("No fonts were added. Pick .ttf or .otf files."), android.widget.Toast.LENGTH_SHORT).show()
    }
    // the words the tiles show: the first line, short (or "Aa")
    val shown = FontSample.shown(sample, style.caps)
    val gap = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp)
    androidx.compose.foundation.layout.Column(Modifier.fillMaxSize().background(Theme.bg).statusBarsPadding().navigationBarsPadding().padding(horizontal = 20.dp, vertical = 16.dp),
        verticalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(14.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(loc("Fonts"), color = Color.White, fontWeight = FontWeight.Black, fontSize = 22.sp, modifier = Modifier.weight(1f))
            Text("✓", color = Color.Black, fontWeight = FontWeight.Black, fontSize = 20.sp,
                 modifier = Modifier.background(Theme.accent, androidx.compose.foundation.shape.CircleShape).clickable(onClick = close)
                     .padding(horizontal = 12.dp, vertical = 4.dp))
        }
        Row(Modifier.horizontalScroll(androidx.compose.foundation.rememberScrollState()), horizontalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(6.dp)) {
            Pill("♥", tab == "liked") { tab = "liked"; prefs.set("fontTab", "liked") }
            Pill(loc("Imported"), tab == "imported") { tab = "imported"; prefs.set("fontTab", "imported") }
            for (l in cz.krechler.bombocut.model.FontLook.entries) Pill(loc(l.title), l.name == tab) { tab = l.name; prefs.set("fontTab", l.name) }
        }
        data class Tile(val key: String, val title: String, val face: android.graphics.Typeface, val on: Boolean, val choice: FontChoice)
        val tiles = mutableListOf<Tile>()
        fun builtIn(f: cz.krechler.bombocut.model.CaptionFont, title: String) {
            tiles += Tile("builtin." + f.name, loc(title), cz.krechler.bombocut.engine.TextRenderer.typeface(f) ?: android.graphics.Typeface.DEFAULT, style.fontName == null && style.font == f, FontChoice(f))
        }
        fun family(fam: cz.krechler.bombocut.model.FontFamily) {
            val (face, w) = fam.resolve(fam.defaultWeight, false)
            tiles += Tile(fam.id, fam.title, cz.krechler.bombocut.engine.Fonts.typeface(face.ps, w ?: face.weight) ?: android.graphics.Typeface.DEFAULT, current?.first?.id == fam.id, FontChoice(style.font, face.ps, w))
        }
        val note: String = when (tab) {
            "liked" -> {
                for (k in liked) {
                    builtInFonts.firstOrNull { "builtin." + it.first.name == k }?.let { builtIn(it.first, it.second) }
                    families.firstOrNull { it.id == k }?.let { family(it) }
                }
                if (liked.isEmpty()) "Double tap the font you have picked: it shows up here for quick access." else ""
            }
            "imported" -> { for (fam in families) if (fam.imported) family(fam); "Add .ttf or .otf files from Files. Use only fonts you have the rights to." }
            else -> {
                val look = cz.krechler.bombocut.model.FontLook.valueOf(tab)
                for (fam in families) if (!fam.imported && look in fam.looks) family(fam)
                for ((f, title, l) in builtInFonts) if (l == look) builtIn(f, title)
                "Fonts from Google Fonts, free to use in your videos."
            }
        }
        androidx.compose.foundation.lazy.grid.LazyVerticalGrid(androidx.compose.foundation.lazy.grid.GridCells.Fixed(3),
            Modifier.weight(1f), horizontalArrangement = gap, verticalArrangement = gap) {
            if (tab == "imported") item {
                Box(Modifier.height(86.dp).background(Theme.panel2, RoundedCornerShape(14.dp))
                        .clickable { addFonts.launch(arrayOf("font/ttf", "font/otf", "application/x-font-ttf", "application/x-font-otf", "application/octet-stream", "*/*")) },
                    contentAlignment = Alignment.Center) {
                    Text("+ " + loc("Add font"), color = Theme.accent, fontWeight = FontWeight.Bold, fontSize = 13.sp)
                }
            }
            items(tiles.size) { k ->
                val t = tiles[k]
                androidx.compose.foundation.layout.Column(Modifier.height(86.dp)
                        .background(Theme.panel2, RoundedCornerShape(14.dp))
                        .border(if (t.on) 2.dp else 0.dp, if (t.on) Theme.accent else Color.Transparent, RoundedCornerShape(14.dp))
                        .clickable { tapped(t.key, t.on) { pick(t.choice) } }.padding(8.dp),
                    horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = androidx.compose.foundation.layout.Arrangement.Center) {
                    Text(shown, color = Color.White, fontSize = 20.sp, maxLines = 1, fontFamily = androidx.compose.ui.text.font.FontFamily(t.face))
                    Text((if (t.key in liked) "♥ " else "") + t.title, color = if (t.on) Theme.accent else Theme.muted, fontSize = 11.sp,
                         fontWeight = FontWeight.Bold, maxLines = 1)
                }
            }
        }
        if (tab == "imported") current?.first?.takeIf { it.imported }?.let { fam ->
            Text(loc("Remove font"), color = Color(0xFFFF453A), fontWeight = FontWeight.Bold,
                 modifier = Modifier.background(Theme.panel2, RoundedCornerShape(50)).clickable {
                     cz.krechler.bombocut.model.FontLibrary.remove(fam)
                     families = cz.krechler.bombocut.model.FontCatalog.families
                     pick(FontChoice(style.font))
                 }.padding(horizontal = 14.dp, vertical = 8.dp))
        }
        if (note.isNotEmpty()) Text(loc(note), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
    }
}

/** Ends a typing undo step 0.8 s after the last key, or when the panel goes away. */
@Composable
internal fun TypingStep(model: EditorModel, text: String) {
    androidx.compose.runtime.LaunchedEffect(text) {
        kotlinx.coroutines.delay(800)
        model.laneDragEnded()
    }
    androidx.compose.runtime.DisposableEffect(Unit) { onDispose { model.laneDragEnded() } }
}

// MARK: Remove silence (iOS SilenceSheet, for the picked clip)

@Composable
fun SilenceSheet(model: EditorModel) {
    // nothing picked (the tool without a selection, iOS): every clip
    val sel = model.selectedIndex
    var all by remember { mutableStateOf(sel == null) }
    val clips = model.project.clips
    // which clips, by id (their loudness is read once per clip and range)
    val targets = if (all || sel == null) clips.filter { !it.still } else listOf(clips[sel])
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
        for ((on, name) in listOf(false to "This clip", true to "All clips")) if (sel != null || on) {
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

/** Nothing picked: everything under the playhead is cut there, the clip, the texts and layers, the sounds
 *  (iOS splitAll). One undo step; false when there was nothing to cut. */
fun EditorModel.splitAll(): Boolean {
    val t = currentTime
    var p = project
    var did = false
    p.clipIndex(t)?.let { (i, start) ->
        val c = p.clips[i]
        EditorModel.clipHalves(c, c.retime.source(t - start))?.let { (a, b) ->
            p = p.copy(clips = p.clips.toMutableList().also { it[i] = a; it.add(i + 1, b) }).joinStack(b.id, c.id)
            did = true
        }
    }
    for (i in p.overlays.indices.reversed()) overlayHalves(p.overlays[i], t)?.let { (a, b) ->
        p = p.copy(overlays = p.overlays.toMutableList().also { it[i] = a; it.add(i + 1, b) }); did = true
    }
    for (i in p.audio.indices.reversed()) audioHalves(p.audio[i], t)?.let { (a, b) ->
        p = p.copy(audio = p.audio.toMutableList().also { it[i] = a; it.add(i + 1, b) }); did = true
    }
    if (!did) return false
    val done = p
    mutate { done }
    return true
}

/** The picked caption line cut at the playhead (iOS splitCaption). */
fun EditorModel.splitCaption(): Boolean {
    val (k, id) = selectedCue ?: return false
    val caps = project.captionTracks.getOrNull(k) ?: return false
    val (out, keep) = caps.splitCue(id, currentTime) ?: return false
    mutate { p -> p.copy(captionTracks = p.captionTracks.toMutableList().also { it[k] = out }) }
    selectedCue = k to keep
    return true
}

/** The line has at least two words (iOS canSplitCaption). */
val EditorModel.canSplitCaption: Boolean
    get() = selectedCue?.let { (k, id) -> project.captionTracks.getOrNull(k)?.cues?.firstOrNull { it.id == id }?.words?.size ?: 0 } ?: 0 >= 2

/** The lines before and after `id` on track k (iOS mergeNeighbours). */
fun EditorModel.mergeNeighbours(k: Int, id: UUID): List<UUID> {
    val sorted = project.captionTracks.getOrNull(k)?.cues?.sortedBy { it.start } ?: return emptyList()
    val i = sorted.indexOfFirst { it.id == id }
    if (i < 0) return emptyList()
    return listOfNotNull(sorted.getOrNull(i - 1)?.id, sorted.getOrNull(i + 1)?.id)
}

/** There is a line to join it with (iOS canMergeCaption). */
val EditorModel.canMergeCaption: Boolean
    get() = selectedCue?.let { (k, id) -> mergeNeighbours(k, id).isNotEmpty() } == true

/** Merge (iOS): the picked line waits for a tap on the line before or after it, which joins the two (the icon is
 *  lime meanwhile); a second tap on Merge lets go. */
fun EditorModel.mergeCaption(): Boolean {
    val (_, id) = selectedCue ?: return false
    if (mergePick != null) { mergePick = null; return false }
    if (!canMergeCaption) return false
    mergePick = id
    return true
}

/** The neighbour was tapped: the two lines become one (one undo step). */
fun EditorModel.finishMerge(k: Int, pick: UUID, other: UUID): Boolean {
    val caps = project.captionTracks.getOrNull(k) ?: return false
    val order = caps.cues.sortedBy { it.start }.map { it.id }
    val first = if (order.indexOf(other) < order.indexOf(pick)) other else pick
    val out = caps.mergeCue(first) ?: return false
    mutate { p -> p.copy(captionTracks = p.captionTracks.toMutableList().also { it[k] = out }) }
    selectedCue = k to first
    return true
}

/** Sound from video (iOS extractClipAudio): the picked clip's sound as its own sound under it, the clip muted.
 *  Android reads the sound straight from the clip's file (Media3 drops the picture), so nothing is written out.
 *  A clip with a speed curve keeps its sound: a sound plays at one speed (iOS retimes it into a new file). */
fun EditorModel.soundFromVideo(): Boolean {
    val i = selectedIndex ?: return false
    val c = project.clips[i]
    if (c.still || c.hasCurve) return false
    val a = AudioItem(file = c.mediaFile, name = loc("Clip sound"), sourceDuration = c.sourceDuration, inPoint = c.inPoint,
                      start = project.clipStarts[i], duration = c.duration, speed = c.speed, volume = c.volume)
    mutate { p ->
        p.copy(audio = p.audio + a,
               clips = p.clips.map { if (it.id == c.id) it.copy(volume = 0.0) else it })
    }
    selectAudio(a.id)
    return true
}

/** Export the captions (iOS 1.4 CaptionExportActions): share the track as an .srt file, or copy just the words. */

/** A captions track's name in the Export menu and its file (iOS captionExportTracks): the language in the app's
 *  language; a second track in the same language gets a number ("Čeština", "Čeština 2"). */
fun EditorModel.captionExportName(k: Int): String {
    val tracks = project.captionTracks
    val code = tracks[k].language
    val name = cz.krechler.bombocut.model.TranslateLanguage.localName(code, cz.krechler.bombocut.app.AppLanguage.current)
    val n = tracks.indices.filter { tracks[it].language == code }.indexOf(k)
    return if (n > 0) "$name ${n + 1}" else name
}

/** Share a captions track as an .srt (iOS shareCaptionsSRT): "Project.srt", with several tracks "Project (Čeština 2).srt". */
fun EditorModel.shareCaptionsSRT(context: android.content.Context, k: Int) {
    val caps = project.captionTracks.getOrNull(k) ?: return
    val text = cz.krechler.bombocut.model.CaptionExport.srt(caps, project.duration, project.exportPart)
    if (text.isEmpty()) { android.widget.Toast.makeText(context, loc("No caption lines to export."), android.widget.Toast.LENGTH_SHORT).show(); return }
    val several = project.captionTracks.size > 1
    val name = cz.krechler.bombocut.model.CaptionExport.fileName(project.name, if (several) captionExportName(k) else null)
    val dir = File(context.cacheDir, "share").apply { mkdirs() }
    val f = File(dir, name)
    runCatching { f.writeText(text) }.onSuccess { cz.krechler.bombocut.model.ProjectFile.share(context, f) }
        .onFailure { android.widget.Toast.makeText(context, loc("Could not make the file."), android.widget.Toast.LENGTH_SHORT).show() }
}

/** Copy a captions track as plain text (iOS copyCaptionsText). */
fun EditorModel.copyCaptionsText(context: android.content.Context, k: Int) {
    val caps = project.captionTracks.getOrNull(k) ?: return
    val text = cz.krechler.bombocut.model.CaptionExport.plainText(caps)
    if (text.isEmpty()) { android.widget.Toast.makeText(context, loc("No caption lines to export."), android.widget.Toast.LENGTH_SHORT).show(); return }
    context.getSystemService(android.content.ClipboardManager::class.java).setPrimaryClip(android.content.ClipData.newPlainText("captions", text))
    android.widget.Toast.makeText(context, loc("Copied"), android.widget.Toast.LENGTH_SHORT).show()
}

/** The Export button's menu (iOS CaptionExportButton): one track exports it, several ask which (by language). */
fun EditorModel.captionExportItems(context: android.content.Context): List<Pair<String, () -> Unit>> {
    val tracks = project.captionTracks
    if (tracks.size <= 1) return listOf(loc("Share file (SRT)") to { shareCaptionsSRT(context, 0) }, loc("Copy as text") to { copyCaptionsText(context, 0) })
    return tracks.indices.map { i -> loc("Share file (SRT)") + ": " + captionExportName(i) to { shareCaptionsSRT(context, i) } } +
           tracks.indices.map { i -> loc("Copy as text") + ": " + captionExportName(i) to { copyCaptionsText(context, i) } }
}

@Composable
fun CaptionExportSheet(model: EditorModel) {
    val context = androidx.compose.ui.platform.LocalContext.current
    val k = model.selectedCue?.first ?: model.project.activeCaption
    val caps = model.project.captionTracks.getOrNull(k) ?: return
    Text(loc("Export"), color = Color.White, fontWeight = FontWeight.Black)
    Row(horizontalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp)) {
        Text(loc("Share file (SRT)"), color = Color.Black, fontWeight = FontWeight.Bold,
             modifier = Modifier.background(Theme.accent, androidx.compose.foundation.shape.RoundedCornerShape(50)).clickable {
                 val text = cz.krechler.bombocut.model.CaptionExport.srt(caps, model.project.duration, model.project.exportPart)
                 if (text.isEmpty()) { android.widget.Toast.makeText(context, loc("No caption lines to export."), android.widget.Toast.LENGTH_SHORT).show(); return@clickable }
                 val several = model.project.captionTracks.size > 1
                 val name = cz.krechler.bombocut.model.CaptionExport.fileName(model.project.name, if (several) caps.language else null)
                 val dir = File(context.cacheDir, "share").apply { mkdirs() }
                 val f = File(dir, name)
                 runCatching { f.writeText(text) }.onSuccess { cz.krechler.bombocut.model.ProjectFile.share(context, f) }
                     .onFailure { android.widget.Toast.makeText(context, loc("Could not make the file."), android.widget.Toast.LENGTH_SHORT).show() }
             }.padding(horizontal = 14.dp, vertical = 8.dp))
        Text(loc("Copy as text"), color = Color.White, fontWeight = FontWeight.Bold,
             modifier = Modifier.background(Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(50)).clickable {
                 val cm = context.getSystemService(android.content.ClipboardManager::class.java)
                 cm.setPrimaryClip(android.content.ClipData.newPlainText("captions", cz.krechler.bombocut.model.CaptionExport.plainText(caps)))
                 android.widget.Toast.makeText(context, loc("Copied"), android.widget.Toast.LENGTH_SHORT).show()
             }.padding(horizontal = 14.dp, vertical = 8.dp))
    }
}


// MARK: Text presets (iOS TextPresetsTab): tap one to give the text its look, + saves this text's look, hold one to
// update, rename or delete it

@Composable
fun TextPresetsRow(model: EditorModel, o: cz.krechler.bombocut.model.Overlay) {
    cz.krechler.bombocut.model.TextPresetStore.version
    val presets = cz.krechler.bombocut.model.TextPresetStore.load()
    var naming by remember { mutableStateOf<Pair<cz.krechler.bombocut.model.TextPreset?, String>?>(null) }
    var menu by remember { mutableStateOf<java.util.UUID?>(null) }
    val style = o.style
    Text(loc("Presets"), color = Theme.muted, fontWeight = FontWeight.Bold)
    Row(Modifier.horizontalScroll(androidx.compose.foundation.rememberScrollState()),
        horizontalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp)) {
        for (p in presets) {
            val on = cz.krechler.bombocut.model.TextPreset.look(p.style) == cz.krechler.bombocut.model.TextPreset.look(style)
            val st = p.style
            Box {
                Column(Modifier.size(78.dp, 72.dp).background(Color.Black, androidx.compose.foundation.shape.RoundedCornerShape(14.dp))
                        .border(if (on) 2.5.dp else 1.dp, if (on) Theme.accent else Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(14.dp))
                        .combinedClickable(onLongClick = { menu = p.id }) {
                            model.changeOverlay(o.id) { ov -> ov.copy(style = cz.krechler.bombocut.model.TextPreset.applied(p, ov.style)) }
                        },
                    horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = androidx.compose.foundation.layout.Arrangement.Center) {
                    Text(if (st.caps) "AA" else "Aa", fontSize = 20.sp, maxLines = 1,
                         color = Color(st.text.r.toFloat(), st.text.g.toFloat(), st.text.b.toFloat()),
                         fontFamily = androidx.compose.ui.text.font.FontFamily(cz.krechler.bombocut.engine.TextRenderer.typeface(st)),
                         modifier = Modifier.background(if (st.box) Color(st.boxColor.r.toFloat(), st.boxColor.g.toFloat(), st.boxColor.b.toFloat(), st.boxOpacity.toFloat()) else Color.Transparent,
                                                        androidx.compose.foundation.shape.RoundedCornerShape(6.dp)).padding(horizontal = 6.dp))
                    Text(p.name, color = Color.White, fontSize = 11.sp, fontWeight = FontWeight.Bold, maxLines = 1)
                }
                androidx.compose.material3.DropdownMenu(menu == p.id, { menu = null }) {
                    androidx.compose.material3.DropdownMenuItem({ Text(loc("Update with current look")) }, {
                        menu = null
                        cz.krechler.bombocut.model.TextPresetStore.save(presets.map { if (it.id == p.id) it.copy(style = style) else it })
                    })
                    androidx.compose.material3.DropdownMenuItem({ Text(loc("Rename")) }, { menu = null; naming = p to p.name })
                    androidx.compose.material3.DropdownMenuItem({ Text(loc("Delete"), color = Color(0xFFFF453A)) }, {
                        menu = null
                        cz.krechler.bombocut.model.TextPresetStore.save(presets.filter { it.id != p.id })
                    })
                }
            }
        }
        Column(Modifier.size(78.dp, 72.dp).background(Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(14.dp)).clickable { naming = null to "" },
               horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = androidx.compose.foundation.layout.Arrangement.Center) {
            Text("+", color = Color.White, fontSize = 22.sp, fontWeight = FontWeight.Bold)
            Text(loc("Save"), color = Color.White, fontSize = 11.sp, fontWeight = FontWeight.Bold)
        }
    }
    naming?.let { (p, start) ->
        var name by remember(p) { mutableStateOf(start) }
        androidx.compose.material3.AlertDialog(
            onDismissRequest = { naming = null },
            title = { Text(loc(if (p == null) "Save preset" else "Rename")) },
            text = { OutlinedTextField(name, { name = it }, singleLine = true, placeholder = { Text(loc("Name")) }) },
            confirmButton = { TextButton({
                val n = name.trim()
                if (p == null) cz.krechler.bombocut.model.TextPresetStore.save(presets + cz.krechler.bombocut.model.TextPreset(
                    name = n.ifEmpty { loc("Preset") + " ${presets.size + 1}" }, style = style))
                else if (n.isNotEmpty()) cz.krechler.bombocut.model.TextPresetStore.save(presets.map { if (it.id == p.id) it.copy(name = n) else it })
                naming = null
            }) { Text(loc("Save")) } },
            dismissButton = { TextButton({ naming = null }) { Text(loc("Cancel")) } })
    }
}
