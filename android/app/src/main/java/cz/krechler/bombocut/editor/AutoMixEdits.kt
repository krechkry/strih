// Ported from Bombocut/Editor/AutoMixSheet.swift (iOS 1.5): Auto Mix's model actions and panel. One tap on a
// platform mixes for it: listens first unless the sounds are the same as last time, then sets the volumes and the
// ducking (one undo step). Remove goes back to the volumes from before.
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
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.QueueMusic
import androidx.compose.material.icons.filled.Air
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.ExpandLess
import androidx.compose.material.icons.filled.ExpandMore
import androidx.compose.material.icons.filled.Lightbulb
import androidx.compose.material.icons.filled.Movie
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.filled.RecordVoiceOver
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
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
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
import java.util.UUID

/** Volumes and ducks from the sources and settings, into the project (iOS applyAutoMix). A sound muted or switched off
 *  since the listening stays that way. */
fun applyAutoMix(state: AutoMixState, p: Project): Project {
    val v = AutoMixPlan.volumes(state.sources, state.settings)
    return p.copy(
        clips = p.clips.map { c -> v[c.id]?.takeIf { c.volume > 0.001 && !c.isOff }?.let { c.copy(volume = it) } ?: c },
        audio = p.audio.map { a -> v[a.id]?.takeIf { a.volume > 0.001 && !a.isOff }?.let { a.copy(volume = it) } ?: a },
        autoMix = state.copy(ducks = AutoMixPlan.ducks(state.sources, state.settings)),
    )
}

/** The settings shown in the panel (iOS autoMixSettings): the platform of the project's mix, else the last one used
 *  anywhere; the rest is always the standard mix. */
var EditorModel.autoMixSettings: AutoMixSettings
    get() = AutoMixSettings(target = project.autoMix?.settings?.target ?: Defaults.store.string("autoMixSettings")
        ?.let { runCatching { BomboJson.decodeFromString(AutoMixSettings.serializer(), it).target }.getOrNull() } ?: AutoMixSettings().target)
    /** Remembered for next time; a project already mixed is mixed again with it right away (no listening again). */
    set(v) {
        rememberAutoMix(v)
        val st = project.autoMix ?: return
        if (st.settings != v) mutate { applyAutoMix(st.copy(settings = v), it) }
    }

fun rememberAutoMix(s: AutoMixSettings) = Defaults.store.set("autoMixSettings", BomboJson.encodeToString(AutoMixSettings.serializer(), s))

/** The sounds Auto Mix listened to are still the ones that play, where they were. */
fun sameSounds(st: AutoMixState, p: Project): Boolean {
    val now = AutoMixAnalyzer.inputs(p)
    if (now.size != st.sources.size) return false
    return now.all { i -> st.sources.any { it.id == i.id && kotlin.math.abs(it.span.start - i.timelineStart) < 0.01 && kotlin.math.abs(it.span.end - i.timelineEnd) < 0.01 } }
}

/** Mixed from what was heard (`found`), keeping the volumes from before the first mix and categories the user picked. */
fun EditorModel.mixed(found: List<AutoMixSource>, target: LoudnessTarget) {
    val old = project.autoMix
    val sources = found.map { src ->
        val o = old?.sources?.firstOrNull { it.id == src.id } ?: return@map src
        src.copy(before = o.before, category = if (o.category != o.guessed) o.category else src.category)
    }
    val st = AutoMixState(AutoMixSettings(target = target), sources)
    mutate { applyAutoMix(st, it) }
}

fun EditorModel.setAutoMixCategory(id: UUID, c: MixCategory) {
    val st = project.autoMix ?: return
    val i = st.sources.indexOfFirst { it.id == id }.takeIf { it >= 0 } ?: return
    if (st.sources[i].category == c) return
    mutate { applyAutoMix(st.copy(sources = st.sources.toMutableList().also { it[i] = it[i].copy(category = c) }), it) }
}

/** Back to the volumes from before Auto Mix, no ducking, no master stage. */
fun EditorModel.removeAutoMix() {
    val st = project.autoMix ?: return
    val before = st.sources.associate { it.id to it.before }
    mutate { p ->
        p.copy(clips = p.clips.map { c -> before[c.id]?.takeIf { c.volume > 0.001 }?.let { c.copy(volume = it) } ?: c },
               audio = p.audio.map { a -> before[a.id]?.takeIf { a.volume > 0.001 }?.let { a.copy(volume = it) } ?: a },
               autoMix = null)
    }
}

/** The panel: where the video goes (one tap mixes for it), what was heard folded away, Remove. */
@Composable
fun AutoMixSheet(model: EditorModel, working: Double?, run: (LoudnessTarget) -> Unit, cancel: () -> Unit) {
    val st = model.project.autoMix
    var details by remember { mutableStateOf(false) }
    Text(loc("Auto Mix"), color = Color.White, fontWeight = FontWeight.Black, fontSize = 20.sp)
    Row(Modifier.fillMaxWidth().background(Theme.panel2, RoundedCornerShape(12.dp)).padding(12.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Icon(Icons.Filled.Lightbulb, null, tint = Theme.accent, modifier = Modifier.size(20.dp))
        Text(loc("Best to use when the whole project is finished, right before export."), color = Color.White, fontSize = 15.sp, lineHeight = 19.sp, fontWeight = FontWeight.SemiBold)
    }
    if (working != null) Row(Modifier.fillMaxWidth().height(52.dp).background(Theme.accent.copy(alpha = 0.7f), RoundedCornerShape(50)).padding(horizontal = 18.dp),
                             verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        CircularProgressIndicator(color = Color.Black, strokeWidth = 2.dp, modifier = Modifier.size(20.dp))
        Text(locf("Listening… %lld %%", Math.round(working * 100)), color = Color.Black, fontWeight = FontWeight.Bold, fontSize = 17.sp, modifier = Modifier.weight(1f))
        Icon(Icons.Filled.Close, loc("Cancel"), tint = Color.Black, modifier = Modifier.size(36.dp).clickable(onClick = cancel).padding(8.dp))
    }
    // like the export presets: lime when the project is mixed for it
    Column(Modifier.alpha(if (working != null) 0.5f else 1f), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        for (pair in LoudnessTarget.entries.chunked(2)) Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            for (t in pair) {
                val on = st?.settings?.target == t
                Column(Modifier.weight(1f).heightIn(min = 54.dp).clip(RoundedCornerShape(14.dp)).background(if (on) Theme.accent else Theme.panel2)
                           .clickable(enabled = working == null) {
                               // the same sounds as at the last listening: only the platform changes, right away
                               if (st != null && sameSounds(st, model.project)) { model.autoMixSettings = AutoMixSettings(target = t); model.toast(loc("Mixed")) }
                               else { rememberAutoMix(AutoMixSettings(target = t)); run(t) }
                           }.padding(horizontal = 10.dp, vertical = 8.dp),
                       horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
                    val ink = if (on) Color.Black else Color.White
                    Text(loc(t.title), color = ink, fontWeight = FontWeight.Bold, fontSize = 15.sp, maxLines = 1)
                    Text(t.lufs?.let { locf("%lld LUFS", it.toLong()) } ?: loc("Loudness stays"), color = ink.copy(alpha = 0.65f), fontWeight = FontWeight.SemiBold, fontSize = 12.sp, maxLines = 1)
                }
            }
            if (pair.size == 1) Spacer(Modifier.weight(1f))
        }
    }
    if (st == null || st.sources.isEmpty() || working != null) return
    Row(Modifier.fillMaxWidth().clickable { details = !details }.padding(vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(loc("What Auto Mix heard"), color = Theme.muted, fontWeight = FontWeight.Bold, fontSize = 15.sp, modifier = Modifier.weight(1f))
        Icon(if (details) Icons.Filled.ExpandLess else Icons.Filled.ExpandMore, null, tint = Theme.muted)
    }
    if (details) {
        for (src in st.sources) HeardRow(model, src)
        Text(loc("Tap a category to fix what was heard wrong."), color = Theme.muted, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
    }
    Box(Modifier.fillMaxWidth().height(44.dp).clip(RoundedCornerShape(50)).background(Theme.panel2).clickable { model.removeAutoMix() }, contentAlignment = Alignment.Center) {
        Text(loc("Remove Auto Mix"), color = Color(0xFFFF453A), fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
    }
}

private val MixCategory.icon: ImageVector get() = when (this) {
    MixCategory.dialogue -> Icons.Filled.RecordVoiceOver
    MixCategory.music -> Icons.Filled.MusicNote
    MixCategory.effects -> Icons.Filled.AutoAwesome
    MixCategory.ambience -> Icons.Filled.Air
}

@Composable
private fun HeardRow(model: EditorModel, src: AutoMixSource) {
    var menu by remember(src.id) { mutableStateOf(false) }
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Icon(if (src.isClip) Icons.Filled.Movie else Icons.AutoMirrored.Filled.QueueMusic, null, tint = Theme.muted, modifier = Modifier.size(22.dp))
        Column(Modifier.weight(1f)) {
            Text(src.name, color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = 15.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            val l = if (src.category == MixCategory.dialogue) src.speechLUFS ?: src.lufs else src.lufs
            Text(l?.let { locf("Was %lld LUFS", Math.round(it)) } ?: loc("Silent"), color = Theme.muted, fontSize = 12.sp)
        }
        Box {
            Row(Modifier.height(32.dp).clip(RoundedCornerShape(50)).background(Theme.panel2).clickable { menu = true }.padding(horizontal = 12.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Icon(src.category.icon, null, tint = Color.White, modifier = Modifier.size(15.dp))
                Text(loc(src.category.title), color = Color.White, fontWeight = FontWeight.Bold, fontSize = 15.sp, maxLines = 1)
            }
            DropdownMenu(menu, { menu = false }) {
                for (c in MixCategory.entries) DropdownMenuItem({ Text(loc(c.title)) }, { menu = false; model.setAutoMixCategory(src.id, c) },
                    leadingIcon = { Icon(if (c == src.category) Icons.Filled.Check else c.icon, null) })
            }
        }
    }
}
