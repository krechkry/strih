// Ported from Bombocut/Editor/CaptionTrackPicker.swift and EditorModel.swift (iOS 1.4: captionScope, CaptionTrackPick,
// openClipCaptions, confirmCaptionTrackPick). Captions from a clip's tools listen to that clip only and go onto a
// track you pick or a new one. The Captions button with captions already made asks first which track (edit it) or a
// new one. While picking, the picked track lights up on the timeline, a new track shows as a dashed lane.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.wrapContentSize
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.runtime.getValue
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.model.CaptionLanguage
import java.util.UUID

/** Where captions go: the clip (or Stack) they are for (null = the Captions button) and the track (null = a new one). */
data class CaptionTrackPick(val clip: UUID? = null, val choice: Int? = null)

/** Where a clip or Stack sits on the timeline. */
fun EditorModel.clipRange(id: UUID): ClosedFloatingPointRange<Double>? {
    project.stacks.firstOrNull { it.id == id }?.let { st -> project.stackTime(st)?.let { (a, b) -> return a..b } }
    val i = project.clips.indexOfFirst { it.id == id }.takeIf { it >= 0 } ?: return null
    val s = project.clipStarts[i]
    return s..(s + project.clips[i].duration)
}

/** The first captions track with lines on this clip (or Stack). */
fun EditorModel.captionTrack(of: UUID): Int? {
    val r = clipRange(of) ?: return null
    return project.captionTracks.indices.firstOrNull { k -> project.captionTracks[k].cues.any { (it.start + it.end) / 2 in r } }
}

/** The clips a clip id stands for (a Stack: its clips). */
private fun EditorModel.clipsOf(id: UUID): Set<UUID> = project.stacks.firstOrNull { it.id == id }?.clipIDs?.toSet() ?: setOf(id)

/** Timeline seconds the picked captions would cover: the clip's (or Stack's) range, else the whole video. */
val EditorModel.captionTrackPickRange: ClosedFloatingPointRange<Double>? get() {
    val p = captionTrackPick ?: return null
    p.clip?.let { return clipRange(it) }
    return 0.0..maxOf(duration, 0.1)
}

/** The pick would replace lines already on that track (a clip with lines on the picked track). */
val EditorModel.captionTrackPickReplaces: Boolean get() {
    val p = captionTrackPick ?: return false
    val k = p.choice ?: return false
    if (p.clip == null) return false
    val r = captionTrackPickRange ?: return false
    val caps = project.captionTracks.getOrNull(k) ?: return false
    return caps.cues.any { (it.start + it.end) / 2 in r }
}

/** Generating now would replace lines already made: the active track (not a new one) has lines on the clips it
 *  listens to (iOS captionsGenerateReplaces). */
val EditorModel.captionsGenerateReplaces: Boolean get() {
    if (captionsNewTrack) return false
    val caps = project.captions ?: return false
    if (caps.cues.isEmpty()) return false
    val only = captionClipsLive ?: return true
    val ranges = only.mapNotNull { clipRange(it) }
    return caps.cues.any { c -> val m = (c.start + c.end) / 2; ranges.any { m in it } }
}

/** The Captions button with captions already made: pick a track or a new one first. */
fun EditorModel.startCaptionTrackPick() {
    selectedCue = null
    captionTrackPick = CaptionTrackPick(null, project.activeCaption.takeIf { it in project.captionTracks.indices })
}

fun EditorModel.closeClipCaptions() {
    if (captionScope == null && !captionsNewTrack) return
    captionScope = null
    captionsNewTrack = false
    captionClips = null
    captionsGenerator = false
}

/** The captions panel on track k, its Text tab at the first line (the one under the playhead if there is one;
 *  iOS openCaptionTrack / showTrack). `inside`: only lines in this part of the timeline (a clip's). */
private fun EditorModel.openCaptionTrack(k: Int, inside: ClosedFloatingPointRange<Double>? = null): String {
    val caps = project.captionTracks.getOrNull(k) ?: return "captions"
    setActiveCaption(k)
    captionsNewTrack = false
    captionsGenerator = false
    captionTab = 0
    val lines = inside?.let { r -> caps.cues.filter { (it.start + it.end) / 2 in r } } ?: caps.cues
    val cue = lines.firstOrNull { currentTime >= it.start && currentTime < it.end } ?: lines.firstOrNull() ?: return "captions"
    selectCue(k, cue.id)
    if (currentTime < cue.start || currentTime >= cue.end) currentTime = cue.start + 0.01
    return "captions"
}

/**
 * Captions from a clip's (or Stack's) tools. Lines on it already: the captions panel on the track they are on, at
 * the clip's first line (Regenerate there listens to this clip only). None yet but captions elsewhere: pick the track
 * first. No captions at all: the generate page for this clip only. Returns the panel to open (null while picking).
 */
fun EditorModel.openClipCaptions(id: UUID): String? {
    captionsNewTrack = false
    val has = captionTrack(of = id)
    if (has == null && project.captionTracks.isNotEmpty()) {
        captionTrackPick = CaptionTrackPick(id, project.activeCaption.takeIf { it in project.captionTracks.indices })
        return null
    }
    captionScope = id
    captionClips = clipsOf(id)
    if (has != null) return openCaptionTrack(has, clipRange(id))
    captionsGenerator = true
    return "captions"
}

/** Tap on a captions track's mark beside the timeline (iOS openCaptionTrack): that track in the Captions panel. */
fun EditorModel.openCaptionTrackFromLane(k: Int): String {
    closeClipCaptions()
    captionTrackPick = null
    return openCaptionTrack(k)
}

/** Hold > New captions track on a captions mark (iOS newCaptionTrack): the generate page for a new track. */
fun EditorModel.newCaptionTrackFromLane(): String {
    closeClipCaptions()
    captionTrackPick = null
    selectedCue = null
    captionScope = null
    captionClips = null
    captionsNewTrack = true
    captionsGenerator = true
    captionTab = 0
    return "captions"
}

/** ✓ on the track picker: opens the picked track, or the generate page (for the clip, onto that track or a new one). */
fun EditorModel.confirmCaptionTrackPick(): String? {
    val p = captionTrackPick ?: return null
    captionTrackPick = null
    val id = p.clip
    if (id == null) {
        p.choice?.let { return openCaptionTrack(it) }
        // a new track: the generate page for it (all clips, or the clips you pick)
        captionScope = null
        captionClips = null
        captionsNewTrack = true
        captionsGenerator = true
        return "captions"
    }
    val k = p.choice
    if (k != null && k in project.captionTracks.indices) {
        setActiveCaption(k)
        captionsNewTrack = false
    } else {
        captionsNewTrack = true
    }
    captionScope = id
    captionClips = clipsOf(id)
    captionsGenerator = true
    return "captions"
}

/** "Čeština", or "Čeština 2" for the second track in the same language. */
fun EditorModel.captionTrackName(k: Int): String {
    val tracks = project.captionTracks
    val code = tracks[k].language
    val name = CaptionLanguage.item(code)?.name ?: code.uppercase()
    val same = tracks.indices.filter { tracks[it].language == code }
    if (same.size < 2) return name
    return "$name ${same.indexOf(k) + 1}"
}

/** The track's first few words (its first line, cut short to fit a row); a sample line when it has none yet. */
fun captionFirstWords(track: cz.krechler.bombocut.model.Captions): String {
    val line = track.cues.asSequence().map { it.text.replace('\n', ' ').trim() }.firstOrNull { it.isNotEmpty() }
    val words = line?.split(' ')?.filter { it.isNotEmpty() } ?: emptyList()
    if (words.isEmpty()) return loc("Ride with us")
    var out = words[0]
    for (w in words.drop(1)) { if (out.length + 1 + w.length > 22) break; out += " $w" }
    return out
}

private val rowHeight = 40.dp
private val rowGap = 6.dp
/** Track rows shown at once; more scroll (the new track row below them always stays in view). */
private const val ROWS_SHOWN = 5

/** A track: its first words drawn in its look by the caption renderer, on a dim gray like footage, the language small on
 *  the right, a lime check on the picked one (iOS 1.4.1 trackRow). */
@Composable
private fun TrackRow(model: EditorModel, k: Int, on: Boolean, tap: () -> Unit) {
    val track = model.project.captionTracks[k]
    val words = captionFirstWords(track)
    val name = model.captionTrackName(k)
    // drawn off the main thread, so a project with many tracks opens as fast
    val img by androidx.compose.runtime.produceState<android.graphics.Bitmap?>(null, track.style, words) {
        value = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Default) { PresetSample.image(track.style, words) }
    }
    val shape = RoundedCornerShape(12.dp)
    Row(Modifier.fillMaxWidth().height(rowHeight)
            .background(androidx.compose.ui.graphics.Brush.verticalGradient(listOf(Color(0xFF4D4D4D), Color(0xFF2B2B2B))), shape)
            .border(if (on) 2.5.dp else 1.dp, if (on) Theme.accent else Theme.line, shape).clickable(onClick = tap)
            .semantics { contentDescription = name }.padding(horizontal = 10.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Box(Modifier.weight(1f).fillMaxHeight().padding(vertical = 5.dp).graphicsLayer { alpha = if (track.isOff) 0.4f else 1f },
            contentAlignment = Alignment.CenterStart) {
            img?.let { androidx.compose.foundation.Image(it.asImageBitmap(), null, Modifier.fillMaxHeight(),
                contentScale = androidx.compose.ui.layout.ContentScale.Fit, alignment = Alignment.CenterStart) }
        }
        Text(name, color = Theme.muted, fontWeight = FontWeight.Bold, fontSize = 11.sp, maxLines = 1)
        RowCheck(on)
    }
}

/** The picked row's mark: a lime check (room kept when not picked, so rows line up). */
@Composable
private fun RowCheck(on: Boolean) = Box(Modifier.size(16.dp)) {
    if (on) Icon(Icons.Filled.Check, null, tint = Theme.accent, modifier = Modifier.size(16.dp))
}

/** The card over the picture while picking the captions track (the timeline stays in view). */
@Composable
fun CaptionTrackPicker(model: EditorModel, confirm: () -> Unit) {
    val pick = model.captionTrackPick ?: return
    androidx.activity.compose.BackHandler { model.captionTrackPick = null }
    Column(
        Modifier.padding(horizontal = 20.dp).widthIn(max = 420.dp).fillMaxWidth()
            .background(Theme.panel, RoundedCornerShape(24.dp)).border(1.dp, Theme.line, RoundedCornerShape(24.dp))
            .padding(14.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            CircleIcon(Icons.Filled.Close, Theme.panel2, Color.White, loc("Cancel")) { model.captionTrackPick = null }
            Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
                Text(loc(if (pick.clip != null) "Captions for this clip" else "Captions"), color = Color.White,
                     fontWeight = FontWeight.Black, fontSize = 17.sp)
                Text(loc("Pick a captions track or make a new one"), color = Theme.muted, fontWeight = FontWeight.SemiBold,
                     fontSize = 12.sp, maxLines = 1)
            }
            CircleIcon(Icons.Filled.Check, Theme.accent, Color.Black, loc("OK"), confirm)
        }
        // the tracks top to bottom as they lie on the timeline, the new one below them (where its dashed lane is)
        val n = model.project.captionTracks.size
        Column(verticalArrangement = Arrangement.spacedBy(rowGap)) {
            val list = androidx.compose.foundation.lazy.rememberLazyListState(pick.choice ?: 0)
            androidx.compose.foundation.lazy.LazyColumn(Modifier.heightIn(max = (rowHeight + rowGap) * ROWS_SHOWN - rowGap), list,
                verticalArrangement = Arrangement.spacedBy(rowGap)) {
                items(n) { k -> TrackRow(model, k, pick.choice == k) { model.captionTrackPick = model.captionTrackPick?.copy(choice = k) } }
            }
            val on = pick.choice == null
            val shape = RoundedCornerShape(12.dp)
            Row(Modifier.fillMaxWidth().height(rowHeight).background(Theme.panel2, shape)
                    .border(2.5.dp, if (on) Theme.accent else Color.Transparent, shape)
                    .clickable { model.captionTrackPick = model.captionTrackPick?.copy(choice = null) }.padding(horizontal = 12.dp),
                verticalAlignment = Alignment.CenterVertically) {
                Text("+", color = Color.White, fontWeight = FontWeight.Black, fontSize = 18.sp, modifier = Modifier.padding(end = 10.dp))
                Text(loc("New track"), color = Color.White, fontWeight = FontWeight.Bold, fontSize = 14.sp, modifier = Modifier.weight(1f))
                RowCheck(on)
            }
        }
        val note = when {
            pick.choice == null -> if (pick.clip != null) "Makes a new captions track with its own style, for this clip only."
                                   else "Makes a new captions track with its own style. The other captions stay as they are."
            pick.clip == null -> "Opens this track to edit it."
            model.captionTrackPickReplaces -> "Replaces this clip's lines on this track. Undo brings them back."
            else -> "Adds this clip's captions to this track, in its style."
        }
        Text(loc(note), color = if (model.captionTrackPickReplaces) Color(0xFFFF9F0A) else Theme.muted,
             fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
    }
}

@Composable
private fun CircleIcon(icon: androidx.compose.ui.graphics.vector.ImageVector, fill: Color, ink: Color, label: String, tap: () -> Unit) {
    Box(Modifier.size(36.dp).background(fill, CircleShape).clickable(onClick = tap), contentAlignment = Alignment.Center) {
        Icon(icon, label, tint = ink, modifier = Modifier.size(18.dp))
    }
}

/** Picking a new captions track: the timeline shows a dashed lane for it. */
val EditorModel.captionGhostLane: Boolean get() = captionTrackPick != null && captionTrackPick?.choice == null

/** The picked captions track on the timeline while picking: the part the captions will cover, dashed lime
 *  (a new track: its name inside). */
@Composable
fun CaptionPickMark(x: androidx.compose.ui.unit.Dp, width: androidx.compose.ui.unit.Dp, y: androidx.compose.ui.unit.Dp,
                    height: androidx.compose.ui.unit.Dp, label: String? = null) {
    Box(
        Modifier.wrapContentSize(androidx.compose.ui.Alignment.TopStart, unbounded = true)   // as wide as its time, not the screen
            .offset(x = x, y = y).size(maxOf(10.dp, width), height)
            .background(Theme.accent.copy(alpha = 0.15f), RoundedCornerShape(4.dp))
            .drawBehind {
                val w = 1.5.dp.toPx()
                drawRoundRect(Theme.accent, topLeft = androidx.compose.ui.geometry.Offset(w / 2, w / 2),
                              size = androidx.compose.ui.geometry.Size(size.width - w, size.height - w),
                              cornerRadius = androidx.compose.ui.geometry.CornerRadius(4.dp.toPx()),
                              style = androidx.compose.ui.graphics.drawscope.Stroke(w, pathEffect =
                                  androidx.compose.ui.graphics.PathEffect.dashPathEffect(floatArrayOf(4.dp.toPx(), 3.dp.toPx()))))
            },
        contentAlignment = Alignment.CenterStart,
    ) {
        if (label != null) Text("+ $label", color = Theme.accent, fontWeight = FontWeight.Black, fontSize = 9.sp, maxLines = 1,
                                modifier = Modifier.padding(start = 5.dp))
    }
}
