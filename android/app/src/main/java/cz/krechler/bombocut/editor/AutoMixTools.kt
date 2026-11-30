// Ported from Bombocut/Editor/AutoMixSheet.swift (iOS 1.4, AUD-05): Auto Mix's actions and panel. Pick where the
// video goes, one tap mixes for it (listens first unless the sounds are the same as last time); What Auto Mix heard
// with a category per sound to fix a wrong guess; Remove Auto Mix puts the old volumes back. One undo step each.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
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
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.material.icons.filled.Lightbulb
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.app.locf
import cz.krechler.bombocut.engine.AutoMixAnalyzer
import cz.krechler.bombocut.model.AutoMixPlan
import cz.krechler.bombocut.model.AutoMixSettings
import cz.krechler.bombocut.model.AutoMixSource
import cz.krechler.bombocut.model.AutoMixState
import cz.krechler.bombocut.model.BomboJson
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.LoudnessTarget
import cz.krechler.bombocut.model.MixCategory
import cz.krechler.bombocut.model.Project
import kotlinx.coroutines.Job
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.launch
import java.util.UUID
import kotlin.math.abs
import kotlin.math.roundToInt

/** Auto Mix while the editor is open: how far the listening is (null: not running). */
class AutoMixUi {
    var working by mutableStateOf<Double?>(null)
    var job: Job? = null
}

private const val autoMixSettingsKey = "autoMixSettings"
private val autoMixScope = MainScope()

/** The settings shown: the project's (after a run), else the last ones used. Only the platform is picked. */
val EditorModel.autoMixSettings: AutoMixSettings get() {
    project.autoMix?.settings?.let { return AutoMixSettings(target = it.target) }
    val saved = Defaults.store.string(autoMixSettingsKey)?.let { runCatching { BomboJson.decodeFromString(AutoMixSettings.serializer(), it) }.getOrNull() }
    return AutoMixSettings(target = saved?.target ?: LoudnessTarget.instagram)
}

private fun saveAutoMixSettings(s: AutoMixSettings) = Defaults.store.set(autoMixSettingsKey, BomboJson.encodeToString(AutoMixSettings.serializer(), s))

/** The sounds Auto Mix listened to are still the ones that play, where they were. */
private fun sameSounds(st: AutoMixState, p: Project): Boolean {
    val now = AutoMixAnalyzer.inputs(p)
    if (now.size != st.sources.size) return false
    return now.all { i -> st.sources.any { it.id == i.id && abs(it.span.start - i.timelineStart) < 0.01 && abs(it.span.end - i.timelineEnd) < 0.01 } }
}

/** One tap on a platform: mixed for it (listening first unless nothing changed: then only the target changes). */
fun EditorModel.autoMix(target: LoudnessTarget) {
    val s = autoMixSettings.copy(target = target)
    val st = project.autoMix
    if (st != null && sameSounds(st, project)) {
        setAutoMixSettings(s)
        layerUi.note = loc("Mixed")
        return
    }
    saveAutoMixSettings(s)
    runAutoMix()
}

/** A setting changed: remembered; a mixed project is mixed again with it right away (no listening again). */
fun EditorModel.setAutoMixSettings(s: AutoMixSettings) {
    saveAutoMixSettings(s)
    val st = project.autoMix ?: return
    if (st.settings == s) return
    mutate { p -> AutoMixEdits.apply(st.copy(settings = s), p) }
}

/** Mix: listens to every sound, then sets the volumes and ducking (one undo step). */
fun EditorModel.runAutoMix() {
    val ui = autoMixUi
    if (ui.working != null || locked) return
    val inputs = AutoMixAnalyzer.inputs(project)
    if (inputs.isEmpty()) { layerUi.note = loc("There's no sound to mix yet."); return }
    ui.working = 0.0
    val total = inputs.size.toDouble()
    ui.job = autoMixScope.launch {
        val found = try {
            AutoMixAnalyzer.analyze(inputs) { n -> if (ui.working != null) ui.working = n / total }
        } finally {
            ui.working = null
        }
        if (ui.job?.isCancelled == true) return@launch
        ui.job = null
        if (found.isEmpty()) { layerUi.note = loc("There's no sound to mix yet."); return@launch }
        val old = project.autoMix
        val sources = found.map { src ->
            val o = old?.sources?.firstOrNull { it.id == src.id } ?: return@map src
            // Remove goes back to before the first mix; a category the user picked stays
            src.copy(before = o.before, category = if (o.category != o.guessed) o.category else src.category)
        }
        mutate { p -> AutoMixEdits.apply(AutoMixState(autoMixSettings, sources, emptyList()), p) }
        layerUi.note = loc("Mixed")
    }
}

fun EditorModel.cancelAutoMix() { autoMixUi.job?.cancel(); autoMixUi.job = null; autoMixUi.working = null }

/** Heard wrong: mix this sound as another category. */
fun EditorModel.setAutoMixCategory(id: UUID, c: MixCategory) {
    val st = project.autoMix ?: return
    if (st.sources.none { it.id == id && it.category != c }) return
    mutate { p -> AutoMixEdits.apply(st.copy(sources = st.sources.map { if (it.id == id) it.copy(category = c) else it }), p) }
}

/** Back to the volumes from before Auto Mix, no ducking, no master stage. */
fun EditorModel.removeAutoMix() {
    if (project.autoMix == null) return
    mutate { p -> AutoMixEdits.remove(p) }
}

/** The plain edits (AutoMixTest). */
object AutoMixEdits {
    /** Volumes and ducks from the sources and settings, into the project (muted or off since: stays that way). */
    fun apply(state: AutoMixState, p: Project): Project {
        val v = AutoMixPlan.volumes(state.sources, state.settings)
        return p.copy(
            clips = p.clips.map { c -> v[c.id]?.takeIf { c.volume > 0.001 && !c.isOff }?.let { c.copy(volume = it) } ?: c },
            audio = p.audio.map { a -> v[a.id]?.takeIf { a.volume > 0.001 && !a.isOff }?.let { a.copy(volume = it) } ?: a },
            autoMix = state.copy(ducks = AutoMixPlan.ducks(state.sources, state.settings)),
        )
    }

    fun remove(p: Project): Project {
        val st = p.autoMix ?: return p
        val before = st.sources.associate { it.id to it.before }
        return p.copy(
            clips = p.clips.map { c -> before[c.id]?.takeIf { c.volume > 0.001 }?.let { c.copy(volume = it) } ?: c },
            audio = p.audio.map { a -> before[a.id]?.takeIf { a.volume > 0.001 }?.let { a.copy(volume = it) } ?: a },
            autoMix = null,
        )
    }
}

// MARK: Panel

/** Auto Mix: pick where the video goes, one tap mixes for it. What was heard is folded away. */
@Composable
fun AutoMixSheet(model: EditorModel) {
    val st = model.project.autoMix
    val working = model.autoMixUi.working
    var details by remember { mutableStateOf(false) }
    Text(loc("Auto Mix"), color = Color.White, fontWeight = FontWeight.Black, fontSize = 20.sp)
    Row(Modifier.fillMaxWidth().background(Theme.panel2, RoundedCornerShape(12.dp)).padding(12.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Icon(Icons.Filled.Lightbulb, null, tint = Theme.accent)
        Text(loc("Best to use when the whole project is finished, right before export."), color = Color.White,
             fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
    }
    if (working != null) {
        Row(Modifier.fillMaxWidth().height(52.dp).background(Theme.accent.copy(alpha = 0.7f), RoundedCornerShape(50)).padding(horizontal = 18.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            CircularProgressIndicator(Modifier.size(20.dp), color = Color.Black, strokeWidth = 2.dp)
            Text(locf("Listening… %lld %%", (working * 100).toInt()), color = Color.Black, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
            Icon(Icons.Filled.Close, loc("Cancel"), tint = Color.Black, modifier = Modifier.clickable { model.cancelAutoMix() })
        }
    }
    // the platforms, two a row, lime when the project is mixed for it
    LoudnessTarget.entries.chunked(2).forEach { row ->
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            for (t in row) {
                val on = st?.settings?.target == t
                Column(Modifier.weight(1f).heightIn(min = 54.dp)
                    .background(if (on) Theme.accent else Theme.panel2, RoundedCornerShape(14.dp))
                    .clickable(enabled = working == null) { model.autoMix(t) }.padding(8.dp),
                    horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
                    val ink = (if (on) Color.Black else Color.White).copy(alpha = if (working != null) 0.5f else 1f)
                    Text(loc(t.title), color = ink, fontWeight = FontWeight.Bold, fontSize = 14.sp, maxLines = 1)
                    Text(t.lufs?.let { locf("%lld LUFS", it.toInt()) } ?: loc("Loudness stays"), color = ink.copy(alpha = ink.alpha * 0.65f),
                         fontWeight = FontWeight.SemiBold, fontSize = 12.sp, maxLines = 1)
                }
            }
            if (row.size == 1) Spacer(Modifier.weight(1f))
        }
    }
    if (st != null && st.sources.isNotEmpty() && working == null) {
        Row(Modifier.fillMaxWidth().clickable { details = !details }, verticalAlignment = Alignment.CenterVertically) {
            Text(loc("What Auto Mix heard"), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
            Icon(if (details) Icons.Filled.KeyboardArrowUp else Icons.Filled.KeyboardArrowDown, null, tint = Theme.muted)
        }
        if (details) {
            for (src in st.sources) HeardRow(model, src)
            Text(loc("Tap a category to fix what was heard wrong."), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
        }
        Text(loc("Remove Auto Mix"), color = Red, fontWeight = FontWeight.SemiBold,
             textAlign = androidx.compose.ui.text.style.TextAlign.Center,
             modifier = Modifier.fillMaxWidth().height(44.dp).background(Theme.panel2, RoundedCornerShape(50))
                 .clickable { model.removeAutoMix() }.padding(top = 11.dp))
    }
}

@Composable
private fun HeardRow(model: EditorModel, src: AutoMixSource) {
    var open by remember { mutableStateOf(false) }
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Column(Modifier.weight(1f)) {
            Text(src.name, color = Color.White, fontWeight = FontWeight.SemiBold, maxLines = 1)
            val l = if (src.category == MixCategory.dialogue) (src.speechLUFS ?: src.lufs) else src.lufs
            Text(l?.let { locf("Was %lld LUFS", it.roundToInt()) } ?: loc("Silent"), color = Theme.muted, fontSize = 12.sp)
        }
        Box {
            Text(loc(src.category.title), color = Color.White, fontWeight = FontWeight.Bold, maxLines = 1,
                 modifier = Modifier.background(Theme.panel2, RoundedCornerShape(50)).clickable { open = true }
                     .padding(horizontal = 12.dp, vertical = 6.dp))
            DropdownMenu(open, { open = false }) {
                for (c in MixCategory.entries) DropdownMenuItem(
                    text = { Text((if (c == src.category) "✓ " else "") + loc(c.title)) },
                    onClick = { open = false; model.setAutoMixCategory(src.id, c) })
            }
        }
    }
}
