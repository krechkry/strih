// Ported from Bombocut/Editor/BeatsSheet.swift, TempoActions.swift and EditorModel.swift setBeats (iOS 1.5): Beats, a
// small panel for the selected sound and the project's own BPM. Pick which beats are marked (every bar down to 1/16) and
// see them right away on a piece of the sound (4 bars from the playhead). Below: Project BPM, typed in like in a music
// app, as a grid on the timeline.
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
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardTab
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.ChevronLeft
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.filled.Remove
import androidx.compose.material.icons.filled.TouchApp
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Fmt
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.app.locf
import cz.krechler.bombocut.engine.BeatCache
import cz.krechler.bombocut.engine.BeatGrid
import cz.krechler.bombocut.engine.Waveforms
import cz.krechler.bombocut.model.AudioItem
import cz.krechler.bombocut.model.ProjectTempo
import cz.krechler.bombocut.model.TapTempo
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

// MARK: Beats of a sound

/** The Beats panel: marks on (found if needed) or off for the selected sound. */
fun EditorModel.setBeats(on: Boolean) {
    val a = selectedAudio ?: return
    if ((a.beatsOn == true) == on) return
    changeAudio(a.id) { it.copy(beatsOn = if (on) true else null) }
    if (!on || selectedAudio?.beatsOn != true) return
    val b = BeatCache.beats(a.file)
    if (b != null) { beatsFound(b, a.file); return }
    toast(loc("Finding the beats…"))
    beatsWait(a.file)
}

/** Which beats the selected sound marks (1/1 to 1/16); picking one turns Beats on. */
fun EditorModel.setBeatNote(note: Int) {
    val a = selectedAudio ?: return
    if ((a.beatNote ?: 4) != note) changeAudio(a.id) { it.copy(beatNote = if (note == 4) null else note) }
    setBeats(true)
}

internal fun EditorModel.beatsFound(beats: List<Double>, file: String) {
    if (project.audio.none { it.file == file && it.beatsOn == true }) return
    toast(if (beats.size < 4) loc("No steady beat found in this sound.")
          else locf("Beats marked (%d BPM). Cuts, texts and sounds snap to them.", BeatGrid.bpm(beats).roundToInt()))
}

// MARK: Project BPM: the typed-in tempo, its grid on the timeline and the snapping to it

/** The tempo of the music, when its beats are already found: the selected sound first, then any sound with Beats on.
 *  With the timeline time of its first beat, so the grid can start on the music's beat. (bpm, first) */
val EditorModel.musicTempo: Pair<Double, Double>? get() {
    for (a in listOfNotNull(selectedAudio) + project.audio.filter { it.beatsOn == true }) {
        val b = BeatCache.known(a.file) ?: continue
        if (b.size < 4) continue
        val sp = max(a.speed, 0.01)
        val first = b.map { a.start + (it - a.inPoint) / sp }.firstOrNull { it >= a.start - 1e-6 } ?: a.start
        return Math.round(BeatGrid.bpm(b) * sp * 100) / 100.0 to first
    }
    return null
}

/** A new tempo: the music's when there is one (and its first beat), else 120 BPM from the start. */
private fun EditorModel.newTempo(): ProjectTempo {
    val m = musicTempo ?: return ProjectTempo.make(120.0)
    val bpm = Math.round(m.first).toDouble()   // a found tempo is never exact; the nearest whole number is what was meant
    return ProjectTempo.make(bpm, ProjectTempo.tidyOffset(m.second, bpm, 4))
}

private fun EditorModel.changeTempo(t: ProjectTempo) { if (project.tempo != t) mutate { it.copy(tempo = t) } }

/** The grid on or off (one switch; turning it on the first time fills in the music's tempo). */
fun EditorModel.setTempoOn(on: Boolean) {
    val t = project.tempo
    if (on) changeTempo(t?.copy(on = true) ?: newTempo()) else if (t != null) changeTempo(t.copy(on = false))
}

/** A typed or tapped tempo (turns the grid on). */
fun EditorModel.setTempo(bpm: Double) =
    changeTempo((project.tempo ?: newTempo()).copy(bpm = ProjectTempo.clamped(bpm), on = true))

/** The first beat (a bar's start) where the playhead is. */
fun EditorModel.tempoFirstBeatHere() {
    val t = project.tempo ?: newTempo()
    changeTempo(t.copy(offset = ProjectTempo.tidyOffset(currentTime, t.bpm, t.beatsPerBar), on = true))
}

/** Nudges the whole grid by `seconds` (a fine shift of the first beat). */
fun EditorModel.nudgeTempo(seconds: Double) {
    val t = project.tempo ?: return
    changeTempo(t.copy(offset = ProjectTempo.tidyOffset(t.offset + seconds, t.bpm, t.beatsPerBar)))
}

/** Beats in a bar (2/4, 3/4, 4/4, 6/8 counted as 6). */
fun EditorModel.setBeatsPerBar(n: Int) { project.tempo?.let { changeTempo(it.copy(beatsPerBar = max(1, n))) } }

/** Which grid marks are shown and snapped to (1/1 to 1/16). */
fun EditorModel.setTempoNote(note: Int) {
    val t = project.tempo ?: return
    if ((t.note ?: 4) != note || !t.on) changeTempo(t.copy(note = if (note == 4) null else note, on = true))
}

// MARK: The panel

/** "128", "128.5" or nothing. */
internal fun bpmText(bpm: Double?): String = when {
    bpm == null -> ""
    bpm == Math.rint(bpm) -> bpm.toInt().toString()
    else -> Fmt.cFixed(bpm, 2).trimEnd('0')
}

internal fun typedBPM(text: String): Double? = text.replace(',', '.').trim().toDoubleOrNull()?.takeIf { it > 0 }

@Composable
fun BeatsSheet(model: EditorModel) {
    model.selectedAudio?.let { a ->
        BeatStrip(model, a)
        val on = a.beatsOn == true
        // Off, then 1/1 to 1/16 (lime: the one in use)
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Pill(loc("Off"), !on, Modifier.weight(1f)) { model.setBeats(false) }
            for (n in BeatGrid.notes) Pill("1/$n", on && (a.beatNote ?: 4) == n, Modifier.weight(1f)) { model.setBeatNote(n) }
        }
        Note(beatsNote(a))
        HorizontalDivider(color = Color.White.copy(alpha = 0.12f))
    }
    ProjectTempoPart(model)
}

private fun beatsNote(a: AudioItem): String {
    if (a.beatsOn != true) return loc("Beats are off: no marks, nothing snaps to them.")
    val b = BeatCache.beats(a.file) ?: return loc("Finding the beats…")
    if (b.size < 4) return loc("No steady beat found in this sound.")
    return locf("%d BPM. Cuts, texts and sounds snap to the marks.", BeatGrid.bpm(b).roundToInt())
}

@Composable
private fun Note(text: String) = Text(text, color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 13.sp, lineHeight = 17.sp)

@Composable
private fun Pill(title: String, lit: Boolean, modifier: Modifier, tap: () -> Unit) {
    val haptic = LocalHapticFeedback.current
    Box(modifier.heightIn(min = 40.dp).clip(RoundedCornerShape(50)).background(if (lit) Theme.accent else Theme.panel2)
            .clickable { if (!lit) haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove); tap() }.semantics { selected = lit },
        contentAlignment = Alignment.Center) {
        Text(title, color = if (lit) Color.Black else Color.White, fontWeight = FontWeight.Bold, fontSize = 15.sp, maxLines = 1)
    }
}

@Composable
private fun StepButton(icon: ImageVector, label: String, tap: () -> Unit) =
    Box(Modifier.size(40.dp).clip(CircleShape).background(Theme.panel2).clickable(onClick = tap).semantics { contentDescription = label }, contentAlignment = Alignment.Center) {
        Icon(icon, null, tint = Color.White, modifier = Modifier.size(20.dp))
    }

@Composable
private fun WideButton(title: String, icon: ImageVector, modifier: Modifier, tap: () -> Unit) =
    Row(modifier.heightIn(min = 40.dp).clip(RoundedCornerShape(50)).background(Theme.panel2).clickable(onClick = tap),
        horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterHorizontally), verticalAlignment = Alignment.CenterVertically) {
        Icon(icon, null, tint = Color.White, modifier = Modifier.size(18.dp))
        Text(title, color = Color.White, fontWeight = FontWeight.Bold, fontSize = 15.sp, maxLines = 1)
    }

@Composable
private fun ProjectTempoPart(model: EditorModel) {
    val tempo = model.project.tempo
    val on = tempo?.on == true
    val haptic = LocalHapticFeedback.current
    val focus = LocalFocusManager.current
    val tapper = remember { TapTempo() }
    var typing by remember { mutableStateOf(false) }
    var text by remember { mutableStateOf(bpmText(tempo?.bpm ?: model.musicTempo?.first?.let { Math.round(it).toDouble() })) }
    LaunchedEffect(tempo?.bpm) { if (!typing && tempo != null) text = bpmText(tempo.bpm) }
    fun commitTyped() {
        val v = typedBPM(text)
        if (v != null) model.setTempo(v)
        text = bpmText(model.project.tempo?.bpm ?: v)
    }
    fun step(d: Int) { focus.clearFocus(); model.setTempo(Math.round((model.project.tempo?.bpm ?: 120.0) + d).toDouble()) }

    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(loc("Project BPM"), color = Color.White, fontWeight = FontWeight.Bold, fontSize = 15.sp, modifier = Modifier.weight(1f))
        Switch(on, { want ->
            val v = typedBPM(text)
            if (want && model.project.tempo == null && v != null) model.setTempo(v) else model.setTempoOn(want)
            text = bpmText(model.project.tempo?.bpm ?: v)
        }, colors = SwitchDefaults.colors(checkedTrackColor = Theme.accent, checkedThumbColor = Color.White,
                                          uncheckedTrackColor = Theme.panel2, uncheckedBorderColor = Theme.line, uncheckedThumbColor = Color.White),
           modifier = Modifier.semantics { contentDescription = loc("Project BPM") })
    }
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(loc("Enter BPM manually"), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 13.sp, maxLines = 2, modifier = Modifier.weight(1f))
        StepButton(Icons.Filled.Remove, "-1 BPM") { step(-1) }
        BasicTextField(text, { t -> text = t.filter { it.isDigit() || it == '.' || it == ',' }.take(6) }, singleLine = true,
            textStyle = TextStyle(color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center),
            cursorBrush = SolidColor(Theme.accent),
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal, imeAction = ImeAction.Done),
            keyboardActions = KeyboardActions(onDone = { focus.clearFocus() }),
            modifier = Modifier.width(84.dp).height(40.dp).background(Theme.panel2, RoundedCornerShape(10.dp))
                .onFocusChanged { f -> if (typing && !f.isFocused) commitTyped(); typing = f.isFocused }.semantics { contentDescription = "BPM" },
            decorationBox = { field ->
                Box(contentAlignment = Alignment.Center) {
                    if (text.isEmpty()) Text("120", color = Theme.muted, fontSize = 20.sp, fontWeight = FontWeight.Bold)
                    field()
                }
            })
        StepButton(Icons.Filled.Add, "+1 BPM") { step(1) }
    }
    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        // tap on the beat: the tempo from the taps' spacing
        WideButton(loc("Tap"), Icons.Filled.TouchApp, Modifier.weight(1f)) {
            tapper.tap(System.nanoTime() / 1e9)?.let { b ->
                model.setTempo(Math.round(b * 10) / 10.0)
                text = bpmText(model.project.tempo?.bpm)
            }
            haptic.performHapticFeedback(HapticFeedbackType.LongPress)
        }
        WideButton(loc("First beat here"), Icons.AutoMirrored.Filled.KeyboardTab, Modifier.weight(1f)) { model.tempoFirstBeatHere() }
    }
    if (tempo != null && on) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            StepButton(Icons.Filled.ChevronLeft, "-1/8") { model.nudgeTempo(-tempo.beat / 8) }
            Text(locf("First beat at %@", Fmt.cFixed(tempo.offset, 2) + "s"), color = Theme.muted, fontWeight = FontWeight.SemiBold,
                 fontSize = 13.sp, textAlign = TextAlign.Center, modifier = Modifier.weight(1f))
            StepButton(Icons.Filled.ChevronRight, "+1/8") { model.nudgeTempo(tempo.beat / 8) }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            for (n in listOf(2, 3, 4, 6)) Pill("$n/${if (n == 6) 8 else 4}", tempo.beatsPerBar == n, Modifier.weight(1f)) { model.setBeatsPerBar(n) }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            for (n in BeatGrid.notes) Pill("1/$n", (tempo.note ?: 4) == n, Modifier.weight(1f)) { model.setTempoNote(n) }
        }
    }
    Note(loc(when {
        !on -> "Project BPM is off. Turn it on for a grid of beats and bars on the timeline."
        model.selectedAudio?.beatsOn == true -> "Cuts, texts and sounds snap to the project grid (it wins over the beats of the music)."
        else -> "Cuts, texts and sounds snap to the grid."
    }))
}

/** The sound from the bar at (or before) the playhead, 4 bars long, with its marks. */
@Composable
private fun BeatStrip(model: EditorModel, a: AudioItem) {
    val beats = BeatCache.beats(a.file).takeIf { a.beatsOn == true } ?: BeatCache.known(a.file) ?: emptyList()
    val peaks = Waveforms.peaks(a.file)
    val now = model.currentTime
    val sp = max(a.speed, 0.01)
    // where the playhead is in the file (the sound's start when the playhead is outside it)
    val here = a.inPoint + max(0.0, min(now - a.start, a.duration)) * sp
    val (from, length) = beatWindow(a, beats, here)
    Box(Modifier.fillMaxWidth().height(64.dp).clip(RoundedCornerShape(10.dp)).background(Theme.accent.copy(alpha = 0.85f)), contentAlignment = Alignment.Center) {
        val wave = remember(peaks, from, length) { arrayOfNulls<Pair<Size, androidx.compose.ui.graphics.Path>>(1) }
        Canvas(Modifier.fillMaxSize()) {
            if (peaks != null) {
                val shape = wave[0]?.takeIf { it.first == size }
                    ?: (size to beatWave(peaks, from, length, size, 1.5f * density, 0.5f * density)).also { wave[0] = it }
                drawPath(shape.second, Color.Black.copy(alpha = 0.55f))
            }
            val px = (size.width / (length / sp)).toFloat()
            if (a.beatsOn == true) beatTicks(beats, a.beatNote ?: 4, from, sp, length / sp, px, Color.Black, tall = 2.2f)   // taller here, easier to count
            if (now >= a.start && now <= a.end) {
                val x = ((here - from) / sp * px).toFloat()
                if (x >= 0 && x <= size.width) drawRect(Color.White, Offset(x - density, 0f), Size(2 * density, size.height))
            }
        }
        if (a.beatsOn == true && BeatCache.beats(a.file) == null) CircularProgressIndicator(color = Color.Black, strokeWidth = 2.dp, modifier = Modifier.size(22.dp))
    }
}

/** The stretch as one solid shape rising from the bottom edge (`step`: pixels per column, `least`: the thinnest line). */
private fun beatWave(peaks: ByteArray, from: Double, length: Double, size: Size, step: Float, least: Float): androidx.compose.ui.graphics.Path {
    val p = androidx.compose.ui.graphics.Path()
    val top = Waveforms.loudest(peaks, from, from + length)
    if (size.width <= 1 || top <= 0.0001) return p
    val n = max(1, (size.width / step).toInt())
    val cols = Waveforms.columns(peaks, n, 0.0, 1.0, 0.0, 0.0, top) { u -> from + u * length }
    p.moveTo(0f, size.height)
    for (k in cols.indices) p.lineTo((k + 0.5f) * step, size.height - max(least, size.height * 0.66f * cols[k]))
    p.lineTo(n * step, size.height)
    p.close()
    return p
}

/** What the strip shows: (from, how long) in file seconds, 4 bars from the bar at or before `here`. */
internal fun beatWindow(a: AudioItem, beats: List<Double>, here: Double): Pair<Double, Double> {
    val sp = max(a.speed, 0.01)
    val gap = if (beats.size > 1) (beats.last() - beats.first()) / (beats.size - 1) else 0.5
    val from = if (beats.isEmpty()) a.inPoint else {
        val k = max(0, beats.indexOfLast { it <= here + 0.01 })
        max(a.inPoint, beats[k - k % 4])
    }
    return from to max(0.5, min(gap * 16, a.inPoint + a.duration * sp - from))
}

/** A sound's beat marks as notches from the top edge (iOS BeatTicks): bars long, beats shorter, the ones between
 *  shortest; zoomed far out only the beats, then only the bars. `px`: pixels per timeline second. */
fun DrawScope.beatTicks(beats: List<Double>, note: Int, from: Double, speed: Double, length: Double, px: Float, color: Color, tall: Float = 1f) {
    val sp = max(speed, 0.01)
    val gap = if (beats.size > 1) (beats.last() - beats.first()) / (beats.size - 1) else 0.5
    val beatPx = gap / sp * px / density
    val least = if (beatPx / max(1, note / 4) >= 5) 0 else if (beatPx >= 5) 1 else 2
    for (m in BeatGrid.marks(beats, note)) if (m.level >= least) {
        val t = (m.s - from) / sp
        if (t < 0 || t > length) continue
        val w = (if (m.level == 2) 2.5f else if (m.level == 1) 1.5f else 1f) * density
        val h = (if (m.level == 2) 9f else if (m.level == 1) 6f else 4f) * density * tall
        drawRoundRect(color, Offset((t * px).toFloat() - w / 2, 0f), Size(w, h), CornerRadius(w / 2, w / 2))
    }
}
