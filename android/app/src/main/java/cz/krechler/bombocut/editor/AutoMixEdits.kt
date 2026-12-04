// Ported from Bombocut/Editor/AutoMixSheet.swift (iOS 1.4): Auto Mix's model actions and panel. One tap on a
// platform mixes for it: listens first unless the sounds are the same as last time, then sets the volumes and the
// ducking (one undo step). Remove goes back to the volumes from before.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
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
import cz.krechler.bombocut.model.AutoMixSource
import cz.krechler.bombocut.model.AutoMixState
import cz.krechler.bombocut.model.LoudnessTarget
import cz.krechler.bombocut.model.MixCategory
import cz.krechler.bombocut.model.Project
import java.util.UUID

/** Volumes and ducks from the sources and settings, into the project (iOS applyAutoMix). A sound muted since the
 *  listening stays muted. */
fun applyAutoMix(state: AutoMixState, p: Project): Project {
    val v = AutoMixPlan.volumes(state.sources, state.settings)
    return p.copy(
        clips = p.clips.map { c -> v[c.id]?.takeIf { c.volume > 0.001 }?.let { c.copy(volume = it) } ?: c },
        audio = p.audio.map { a -> v[a.id]?.takeIf { a.volume > 0.001 }?.let { a.copy(volume = it) } ?: a },
        autoMix = state.copy(ducks = AutoMixPlan.ducks(state.sources, state.settings)),
    )
}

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
    val st = AutoMixState((old?.settings ?: cz.krechler.bombocut.model.AutoMixSettings()).copy(target = target), sources)
    mutate { applyAutoMix(st, it) }
}

fun EditorModel.setAutoMixTarget(target: LoudnessTarget) {
    val st = project.autoMix ?: return
    if (st.settings.target == target) return
    mutate { applyAutoMix(st.copy(settings = st.settings.copy(target = target)), it) }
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

/** The panel: where the video goes (one tap mixes for it), what was heard, Remove. */
@Composable
fun AutoMixSheet(model: EditorModel, working: Double?, run: (LoudnessTarget) -> Unit, cancel: () -> Unit) {
    val st = model.project.autoMix
    val gap = Arrangement.spacedBy(8.dp)
    @Composable
    fun pill(label: String, on: Boolean, tap: () -> Unit) {
        Text(label, color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold,
             modifier = Modifier.background(if (on) Theme.accent else Theme.panel2, RoundedCornerShape(50))
                 .clickable(onClick = tap).padding(horizontal = 14.dp, vertical = 8.dp))
    }
    Text(loc("Auto Mix"), color = Color.White, fontWeight = FontWeight.Black, fontSize = 18.sp)
    Text(loc("Best to use when the whole project is finished, right before export."), color = Theme.muted, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
    if (working != null) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(locf("Listening… %lld %%", Math.round(working * 100)), color = Color.White, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
            pill(loc("Cancel"), false, cancel)
        }
        return
    }
    FlowRow(horizontalArrangement = gap, verticalArrangement = gap) {
        for (t in LoudnessTarget.entries) pill(loc(t.title), st?.settings?.target == t) {
            if (st != null && sameSounds(st, model.project)) model.setAutoMixTarget(t) else run(t)
        }
    }
    if (st != null) {
        Text(loc("What Auto Mix heard"), color = Color.White, fontWeight = FontWeight.Black)
        Text(loc("Tap a category to fix what was heard wrong."), color = Theme.muted, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
        for (src in st.sources) {
            Text(src.name + "  " + (src.lufs?.let { locf("Was %lld LUFS", Math.round(it)) } ?: loc("Silent")),
                 color = Color.White, fontWeight = FontWeight.Bold, fontSize = 14.sp)
            Row(horizontalArrangement = gap) {
                for (c in MixCategory.entries) pill(loc(c.title), src.category == c) { model.setAutoMixCategory(src.id, c) }
            }
        }
        pill(loc("Remove Auto Mix"), false) { model.removeAutoMix() }
    }
}
