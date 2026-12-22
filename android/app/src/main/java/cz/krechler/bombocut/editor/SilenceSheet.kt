// Ported from Bombocut/Editor/SilenceSheet.swift and EditorModel.swift "Remove silence" (iOS 1.5.2 35): the pauses in
// the picked clip (or all clips) are found from its sound and cut out in one step. The picture shows the clip's
// loudness, the silence line and, in red, what goes.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Fmt
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.app.locf
import cz.krechler.bombocut.engine.Silence
import cz.krechler.bombocut.engine.SpeechCleanup
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipStack
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.Project
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.util.UUID

/** The loudness of clips, read once per clip as it is cut (iOS silenceLevels / readSilence). */
internal class SilenceReader(private val scope: CoroutineScope) {
    /** By `key`; an empty list: no sound. */
    val levels = mutableStateMapOf<String, List<Float>>()
    var reading by mutableStateOf(false)
        private set
    private var wanted: List<Clip> = emptyList()

    fun read(clips: List<Clip>) {
        wanted = clips
        val want = clips.filter { levels[key(it)] == null }
        if (want.isEmpty() || reading) return
        reading = true
        scope.launch {
            for (c in want) { val k = key(c); levels[k] = withContext(Dispatchers.IO) { Silence.levels(c) } ?: emptyList() }
            reading = false
            // clips asked for while it was reading
            read(wanted)
        }
    }

    /** What would go from a clip with these settings (seconds from its in point), null while it's being read. */
    fun cuts(c: Clip, s: Silence.Settings): List<ClosedFloatingPointRange<Double>>? {
        val lv = levels[key(c)] ?: return null
        if (lv.isEmpty()) return emptyList()
        return Silence.cuts(Silence.quiet(lv, s.threshold ?: Silence.autoThreshold(lv), s.minSilence), c.outPoint - c.inPoint, s)
    }

    companion object {
        fun key(c: Clip) = "${c.mediaFile}|${c.inPoint}|${c.outPoint}|${SpeechCleanup.ready(c)?.name ?: ""}"
    }
}

/** The clips Remove silence works on: the picked clip, or every clip with sound. */
fun EditorModel.silenceTargets(all: Boolean): List<Clip> {
    val i = selectedIndex
    return (if (all || i == null) project.clips else listOf(project.clips[i])).filter { !it.still }
}

/** The clips replaced by their pieces (`plan`, by clip id). With `stack` the pieces of each clip become one Stack; a
 *  clip already in a Stack keeps its pieces in that Stack (no Stack in a Stack). */
fun Project.silenceRemoved(plan: Map<UUID, List<Clip>>, stack: Boolean): Project {
    var p = this
    for (i in p.clips.indices.reversed()) {
        val c = p.clips[i]
        val pieces = plan[c.id] ?: continue
        val inStack = p.stacks.any { c.id in it.clipIDs }
        p = p.copy(clips = p.clips.toMutableList().also { it.removeAt(i); it.addAll(i, pieces) })
        if (inStack) for (q in pieces) { if (q.id != c.id) p = p.joinStack(q.id, c.id) }
        else if (stack && pieces.size > 1) p = p.putStack(ClipStack(clipIDs = pieces.map { it.id }))
    }
    return p
}

/** Cuts the pauses out of these clips in one undo step; everything after moves up, captions, texts and sounds stay
 *  with their footage (iOS removeSilence). False when there was nothing to cut. */
fun EditorModel.removeSilence(clips: List<Clip>, s: Silence.Settings, stack: Boolean = false): Boolean {
    pauseAsk += 1
    val plan = HashMap<UUID, List<Clip>>()
    var pauses = 0
    var saved = 0.0
    for (c in clips) {
        val cuts = silence.cuts(c, s)?.takeIf { it.isNotEmpty() } ?: continue
        val pieces = Silence.pieces(c, cuts, s.fade) ?: continue
        plan[c.id] = pieces
        pauses += cuts.size
        saved += c.duration - pieces.sumOf { it.duration }
    }
    if (plan.isEmpty()) { toast(loc("No pauses to cut with these settings.")); return false }
    Silence.Settings.saved = s
    mutate { p -> p.silenceRemoved(plan, stack) }
    selectedClipID = null
    toast(locf("Cut pauses: %d, %@ shorter.", pauses, Fmt.duration(saved)))
    return true
}

/** The pieces of each clip become one Stack (Krystof 2026-12-22: on by default, remembered). */
var silenceMergeStack: Boolean
    get() = Defaults.store.bool("silenceMergeStack") ?: true
    set(v) = Defaults.store.set("silenceMergeStack", v)

/** Width of the names on the left, so the wheels line up. */
private val labelW = 118.dp

@Composable
fun SilenceSheet(model: EditorModel) {
    val close = LocalClosePanel.current
    var s by remember { mutableStateOf(Silence.Settings.saved) }
    var all by remember { mutableStateOf(false) }
    var mergeStack by remember { mutableStateOf(silenceMergeStack) }
    val oneClip = model.selectedIndex != null
    val targets = model.silenceTargets(all)
    val reader = model.silence
    LaunchedEffect(targets.map { SilenceReader.key(it) }) { reader.read(targets) }
    // the panel is short (a small phone): the picture and the button get a little lower, so the settings still have
    // room to scroll between them
    val compact = androidx.compose.ui.platform.LocalConfiguration.current.screenHeightDp * 0.47f - 48 < 330
    val pauses = targets.sumOf { reader.cuts(it, s)?.size ?: 0 }

    // always on top: which clips and the picture
    PanelHeader(0) {
        Column(verticalArrangement = Arrangement.spacedBy(if (compact) 8.dp else 12.dp)) {
            if (oneClip) Segments(listOf("This clip", "All clips"), if (all) 1 else 0) { all = it == 1 }
            Box {
                SilencePicture(reader, targets, s, if (compact) 54.dp else 70.dp)
                if (reader.reading) CircularProgressIndicator(color = Color.White, strokeWidth = 2.dp,
                    modifier = Modifier.align(Alignment.TopEnd).padding(6.dp).size(18.dp))
            }
        }
    }
    // the settings scroll in between: one row each, the name on the left, the wheel on the right
    val auto = s.threshold == null
    val autoShown = targets.firstNotNullOfOrNull { c -> reader.levels[SilenceReader.key(c)]?.takeIf { it.isNotEmpty() } }
        ?.let { Silence.autoThreshold(it) } ?: -40.0
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        // the silence line: Auto (from each clip's own noise and voice) or a level of its own; spinning the wheel
        // sets a level of its own, Auto goes back
        Column(Modifier.width(labelW), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(loc("Silence below"), color = Theme.muted, fontWeight = FontWeight.Bold, fontSize = 15.sp, maxLines = 2)
            Text(loc("Auto"), color = if (auto) Color.Black else Color.White, fontWeight = FontWeight.ExtraBold, fontSize = 12.sp,
                 modifier = Modifier.background(if (auto) Theme.accent else Theme.panel2, RoundedCornerShape(50))
                     .clickable { s = s.copy(threshold = if (auto) Fmt.swiftRounded(autoShown) else null) }
                     .padding(horizontal = 10.dp, vertical = 4.dp))
        }
        NumberWheel((-70..-10).toList(), Fmt.swiftRounded(s.threshold ?: autoShown).toInt(),
                    Modifier.weight(1f).semantics { contentDescription = loc("Silence below") },
                    live = { s = s.copy(threshold = it.toDouble()) }, itemW = 52.dp) { s = s.copy(threshold = it.toDouble()) }
    }
    WheelRow("Shortest pause", s.minSilence, 0.2..2.0, 0.1) { s = s.copy(minSilence = it) }
    WheelRow("Keep before speech", s.before, 0.0..0.5, 0.01) { s = s.copy(before = it) }
    WheelRow("Keep after speech", s.after, 0.0..0.5, 0.01) { s = s.copy(after = it) }
    WheelRow("Soft cuts", s.fade, 0.0..0.2, 0.01) { s = s.copy(fade = it) }
    OnOffRow("Merge into Stack", "The pieces of each clip stay together as one", isOn = mergeStack) { mergeStack = it; silenceMergeStack = it }
    Text(loc("Captions, texts and sounds move along with their footage. Undo brings everything back."), color = Theme.muted,
         fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
    // always at the bottom, inside the panel: the lime button that does it (like Export); the panel's own check above
    // only closes it
    PanelFooter {
        Column(Modifier.fillMaxWidth()) {
            Box(Modifier.fillMaxWidth().height(1.dp).background(Color.White.copy(alpha = 0.08f)))
            Box(Modifier.padding(start = 20.dp, end = 20.dp, top = if (compact) 8.dp else 10.dp, bottom = 12.dp).fillMaxWidth()
                    .height(if (compact) 48.dp else 54.dp).alpha(if (pauses == 0) 0.4f else 1f)
                    .clip(RoundedCornerShape(16.dp)).background(Theme.accent)
                    .clickable(enabled = pauses > 0) { if (model.removeSilence(targets, s, mergeStack)) close() },
                contentAlignment = Alignment.Center) {
                Text(loc("Remove silence"), color = Color.Black, fontWeight = FontWeight.ExtraBold, fontSize = 17.sp)
            }
        }
    }
}

/** A setting in seconds, in one row: its name and value on the left, the wheel (in `step`s) on the right. */
@Composable
private fun WheelRow(title: String, value: Double, range: ClosedFloatingPointRange<Double>, step: Double, set: (Double) -> Unit) {
    val n = Fmt.swiftRounded((range.endInclusive - range.start) / step).toInt()
    val at = Fmt.swiftRounded((value - range.start) / step).toInt().coerceIn(0, n)
    val sec = { k: Int -> range.start + k * step }
    val off = value < 0.005 && range.start == 0.0
    val digits = if (step < 0.1) 2 else 1
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Column(Modifier.width(labelW), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(loc(title), color = Theme.muted, fontWeight = FontWeight.Bold, fontSize = 15.sp, maxLines = 2, lineHeight = 17.sp)
            Text(if (off) loc("Off") else Fmt.cFixed(value, digits) + " s", color = Color.White, fontWeight = FontWeight.Bold, fontSize = 13.sp)
        }
        NumberWheel((0..n).toList(), at, Modifier.weight(1f).semantics { contentDescription = loc(title) }, live = { set(sec(it)) },
                    text = { Fmt.cFixed(sec(it), digits) }, itemW = 56.dp) { set(sec(it)) }
    }
}

/** The targets one after the other: loudness bars (from -70 dB), the silence line, cuts in red. */
@Composable
private fun SilencePicture(reader: SilenceReader, clips: List<Clip>, s: Silence.Settings, h: androidx.compose.ui.unit.Dp) {
    val total = clips.sumOf { it.outPoint - it.inPoint }
    Box(Modifier.fillMaxWidth().height(h).clip(RoundedCornerShape(10.dp)).background(Theme.panel2)) {
        if (total > 0) Canvas(Modifier.fillMaxSize()) {
            val pxs = size.width / total.toFloat()
            fun up(db: Double) = ((db + 70) / 70).coerceIn(0.0, 1.0).toFloat()
            var x0 = 0f
            for (c in clips) {
                val w = (c.outPoint - c.inPoint).toFloat() * pxs
                val lv = reader.levels[SilenceReader.key(c)]
                if (!lv.isNullOrEmpty()) {
                    // loudness: one bar per point of the screen, the loudest step in it
                    val col = 1.dp.toPx()
                    val cols = maxOf(1, (w / col).toInt())
                    val bars = Path()
                    for (i in 0 until cols) {
                        val a = i * lv.size / cols; val b = maxOf(a + 1, (i + 1) * lv.size / cols)
                        var v = -100f
                        for (k in a until minOf(b, lv.size)) v = maxOf(v, lv[k])
                        val bh = up(v.toDouble()) * size.height
                        bars.addRect(androidx.compose.ui.geometry.Rect(Offset(x0 + i * col, size.height - bh), Size(col, bh)))
                    }
                    drawPath(bars, Color.White.copy(alpha = 0.55f))
                    for (q in reader.cuts(c, s) ?: emptyList())
                        drawRect(Color.Red.copy(alpha = 0.45f), Offset(x0 + q.start.toFloat() * pxs, 0f),
                                 Size(maxOf(col, (q.endInclusive - q.start).toFloat() * pxs), size.height))
                    val y = size.height * (1 - up(s.threshold ?: Silence.autoThreshold(lv)))
                    drawRect(Theme.accent, Offset(x0, y - 0.75.dp.toPx()), Size(w, 1.5.dp.toPx()))
                } else drawRect(Color.White.copy(alpha = 0.2f), Offset(x0, size.height / 2 - 1.dp.toPx()), Size(w, 2.dp.toPx()))
                // where one clip ends and the next starts
                x0 += w
                if (x0 < size.width - 1.dp.toPx()) drawRect(Color.Black, Offset(x0 - 0.5.dp.toPx(), 0f), Size(1.dp.toPx(), size.height))
            }
        }
    }
}

/** iOS's segmented picker: the picked side on a lighter grey pill. */
@Composable
fun Segments(names: List<String>, picked: Int, modifier: Modifier = Modifier, pick: (Int) -> Unit) {
    Row(modifier.fillMaxWidth().height(34.dp).background(Theme.panel2, RoundedCornerShape(9.dp)).padding(2.dp)) {
        names.forEachIndexed { k, n ->
            Box(Modifier.weight(1f).fillMaxSize().clip(RoundedCornerShape(7.dp))
                    .background(if (k == picked) Color.White.copy(alpha = 0.22f) else Color.Transparent).clickable { pick(k) },
                contentAlignment = Alignment.Center) {
                Text(loc(n), color = Color.White, fontWeight = if (k == picked) FontWeight.Bold else FontWeight.Medium, fontSize = 13.sp, maxLines = 1)
            }
        }
    }
}
