// Picking on the timeline (iOS PickSession, PaintSelect): which clips, layers, sounds or cuts a setting goes to, what goes
// into a new Stack, what a Stack holds, which clips captions listen to. One set of rules for all of them: a tap adds or
// takes away, a drag up or down paints over the clips, a hold then slide picks everything it passes, All, and a check
// with a live count.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.app.locf
import cz.krechler.bombocut.model.isGap
import cz.krechler.bombocut.model.isCut
import cz.krechler.bombocut.model.footage
import cz.krechler.bombocut.model.layerFits
import cz.krechler.bombocut.model.stack
import java.util.UUID
import kotlin.math.abs

/** What is being picked (one of them at a time). */
enum class PickKind { apply, cuts, captions, stack, stackLayers }

val EditorModel.pickKind: PickKind?
    get() = when {
        applyPick != null -> if (applyPick!!.cuts) PickKind.cuts else PickKind.apply
        captionPick != null -> PickKind.captions
        stackPick != null -> PickKind.stack
        stackLayersPick != null -> PickKind.stackLayers
        else -> null
    }

/** Everything picked so far. */
val EditorModel.pickedIDs: Set<UUID>
    get() = applyPick?.picked ?: captionPick ?: stackPick ?: stackLayersPick?.second ?: emptySet()

/** Picking anything that is a clip (or a cut): the strip takes drags over the clips. */
val EditorModel.picksClips: Boolean
    get() = when (pickKind) {
        null -> false
        PickKind.apply -> applyPick!!.target == PickTarget.clips || applyPick!!.target == PickTarget.any
        else -> true
    }

private fun EditorModel.putPicked(ids: Set<UUID>) {
    when (pickKind) {
        PickKind.apply, PickKind.cuts -> applyPick = applyPick?.copy(picked = ids)
        PickKind.captions -> captionPick = ids
        PickKind.stack -> stackPick = ids
        PickKind.stackLayers -> stackLayersPick = stackLayersPick?.copy(second = ids)
        null -> {}
    }
}

private fun EditorModel.refuse(text: String) { tick(Tick.warning); toast(loc(text)) }

/** What a drag over the clips may pick: not the source, and only what can take the setting. */
fun EditorModel.canPick(id: UUID): Boolean = (project.clips.none { it.id == id && it.isGap }) && (applyPick?.let { it.source != id && it.can(id) } ?: true)

/** A tap on `id` while picking: adds it or takes it away, or says why it can't. */
fun EditorModel.togglePick(id: UUID) {
    if (project.clips.any { it.id == id && it.isGap }) return   // an empty place takes nothing
    val picked = pickedIDs
    when (pickKind) {
        null -> return
        PickKind.stackLayers -> { toggleStackMember(id); return }
        PickKind.apply, PickKind.cuts -> {
            val a = applyPick!!
            if (id == a.source) return
            if (id !in picked && !a.can(id)) { refuse("This one can't take it."); return }
        }
        else -> {}
    }
    putPicked(if (id in picked) picked - id else picked + id)
    tick(Tick.select)
}

/** A Stack's Layers: a tap puts a clip or a layer in, or takes it out. A clip goes in with the clips between (a Stack
 *  holds neighbours) and leaves only from an end; a layer must sit over the clips. */
private fun EditorModel.toggleStackMember(id: UUID) {
    val (sid, picked) = stackLayersPick ?: return
    if (project.clips.any { it.id == id }) {
        if (id in picked && !canLeaveStack(id, picked)) { refuse("Only a clip at either end can leave the Stack."); return }
        stackLayersPick = sid to stackPickTidied(sid, if (id in picked) picked - id else picked + id)
    } else if (id in picked) {
        stackLayersPick = sid to picked - id
    } else {
        if (stackAsPicked(sid, picked + id)?.second != 0) { refuse("Only a layer over the Stack's clips can join it."); return }
        stackLayersPick = sid to picked + id
    }
    tick(Tick.select)
}

/** The clips between the picked ones picked too, the layers no longer over the clips let go (with a note). */
private fun EditorModel.stackPickTidied(sid: UUID, ids: Set<UUID>, quiet: Boolean = false): Set<UUID> {
    val (st, dropped) = stackAsPicked(sid, ids) ?: return ids
    if (dropped > 0 && !quiet) toast(loc("Only a layer over the Stack's clips can join it."))
    return (st.clipIDs + st.layerIDs).toSet()
}

/** A drag over the clips: `ids` are the clips picked now; the layers and Stacks picked by tapping stay picked. */
fun EditorModel.setPicked(ids: Set<UUID>) {
    val clips = project.clips.mapTo(HashSet()) { it.id }
    val mine = ids.filterTo(HashSet()) { it in clips }
    val rest = pickedIDs.filter { it !in clips }
    when (pickKind) {
        PickKind.stackLayers -> { val (sid, _) = stackLayersPick!!; stackLayersPick = sid to stackPickTidied(sid, mine + rest) }
        PickKind.apply, PickKind.cuts -> putPicked(mine.filterTo(HashSet()) { canPick(it) } + rest)
        else -> putPicked(mine.filterTo(HashSet()) { canPick(it) } + rest)
    }
}

/** All: everything that can be picked. */
fun EditorModel.pickAll() {
    when (pickKind) {
        null -> return
        PickKind.stackLayers -> {
            // its clips stay, every layer over them joins (a Stack of layers only: every layer over its time)
            val (sid, picked) = stackLayersPick!!
            val clips = project.clips.map { it.id }.filterTo(HashSet()) { it in picked }
            val st = project.stacks.firstOrNull { it.id == sid }
            val all = if (clips.isEmpty() && st != null) picked + project.overlays.filter { project.layerFits(it, st) }.map { it.id }
                      else clips + project.overlays.map { it.id }
            stackLayersPick = sid to stackPickTidied(sid, all, quiet = true)
        }
        PickKind.apply -> applyPick = everyone(applyPick!!)
        PickKind.cuts -> putPicked(project.clips.indices.drop(1).filter { project.isCut(it - 1) }.map { project.clips[it].id }.filterTo(HashSet()) { canPick(it) })
        PickKind.stack, PickKind.captions -> {
            // a Stack from one clip or none: the layers too (iOS 1.6 05)
            val layers = if (pickKind == PickKind.stack && project.footage.size < 2) project.overlays.map { it.id } else emptyList()
            putPicked((project.footage.map { it.id } + layers).toHashSet())
        }
    }
    tick(Tick.select)
}

/** The pick can be applied: a Stack needs two clips, or one clip and a layer, or two layers; a Stack's Layers something
 *  left in it (Unstack takes it apart); captions listen to all the clips when none is picked; the rest one. */
val EditorModel.pickIsEnough: Boolean
    get() {
        val ids = pickedIDs
        val clips = project.clips.count { it.id in ids }
        val layers = project.overlays.count { it.id in ids }
        return when (pickKind) {
            null -> false
            PickKind.stack -> clips >= 2 || clips == 1 && layers > 0 || clips == 0 && layers >= 2
            PickKind.stackLayers -> clips + layers > 0
            PickKind.captions -> true
            else -> ids.isNotEmpty()
        }
    }

/** How many the check's count says. */
val EditorModel.pickCount: Int get() = pickedIDs.size

val EditorModel.pickHint: String
    get() = when (pickKind) {
        PickKind.captions -> "Tap the clips to listen to"
        PickKind.stack -> "Tap clips and layers to put together"
        PickKind.stackLayers -> "Tap to add or take out"
        PickKind.cuts, PickKind.apply -> applyPick!!.hint
        null -> ""
    }

/** The clips a drag picked, all of them between where it began and where the finger is (iOS PaintSelect). `adds`: the
 *  first one wasn't picked yet (a hold only ever adds). */
class PaintPick(private val ids: List<UUID>, private val base: Set<UUID>, private val anchor: Int, private val adds: Boolean,
                private val can: (UUID) -> Boolean) {
    fun upTo(j: Int): Set<UUID> {
        val s = base.toMutableSet()
        for (k in minOf(anchor, j)..maxOf(anchor, j)) if (can(ids[k])) { if (adds) s += ids[k] else s -= ids[k] }
        return s
    }

    companion object {
        /** A drag across: over what is picked already it takes away. */
        fun across(ids: List<UUID>, base: Set<UUID>, anchor: Int, can: (UUID) -> Boolean) =
            if (can(ids[anchor])) PaintPick(ids, base, anchor, ids[anchor] !in base, can) else null
        fun held(ids: List<UUID>, base: Set<UUID>, anchor: Int, can: (UUID) -> Boolean) = PaintPick(ids, base, anchor, true, can)
    }
}

/** Which clip is under timeline second `t` (past the end: the last one); while picking cuts: the clip after the nearest
 *  cut, which carries its transition. */
fun pickIndex(starts: List<Double>, t: Double, cuts: Boolean): Int? {
    if (starts.isEmpty()) return null
    if (cuts) return if (starts.size < 2) null else (1 until starts.size).minByOrNull { abs(starts[it] - t) }
    return starts.indexOfLast { it <= t }.coerceAtLeast(0)
}

/** The bar under the timeline while picking (iOS pickBar): Cancel, what to do, All, and the check with a live count
 *  (faded until there is enough). */
@Composable
fun PickBar(model: EditorModel, cancel: () -> Unit, done: () -> Unit) {
    val ok = model.pickIsEnough
    val n = model.pickCount
    Row(Modifier.fillMaxWidth().height(76.dp).padding(horizontal = 12.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        BarPill(loc("Cancel"), false, onClick = cancel)
        Text(loc(model.pickHint), color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = 13.sp, lineHeight = 16.sp,
             textAlign = TextAlign.Center, maxLines = 3, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
        BarPill(loc("All"), false) { model.pickAll() }
        BarPill(if (model.pickKind == PickKind.stack) locf("Stack (%lld)", n) else locf("Apply (%lld)", n), true,
                Modifier.alpha(if (ok) 1f else 0.4f)) { if (ok) done() }
    }
}

@Composable
private fun BarPill(text: String, lime: Boolean, modifier: Modifier = Modifier, onClick: () -> Unit) =
    Text(text, color = if (lime) Color.Black else Color.White, fontWeight = FontWeight.Bold, fontSize = 14.sp, maxLines = 1,
         modifier = modifier.background(if (lime) Theme.accent else Theme.panel2, RoundedCornerShape(50))
             .clickable(onClick = onClick).padding(horizontal = 14.dp, vertical = 11.dp))

/** The check: what was picked is used (iOS finishPick). Captions go back to their panel: `openCaptions`. */
fun EditorModel.finishPick(openCaptions: () -> Unit) {
    when (pickKind) {
        null -> {}
        PickKind.apply, PickKind.cuts -> finishApplyPick()
        PickKind.captions -> { captionClips = captionPick?.ifEmpty { null }; captionPick = null; openCaptions() }
        PickKind.stack -> { val ids = stackPick!!; stackPick = null; stackClips(ids) }
        PickKind.stackLayers -> { val (sid, ids) = stackLayersPick!!; stackLayersPick = null; setStackMembers(sid, ids) }
    }
}

fun EditorModel.cancelPick(openCaptions: () -> Unit) {
    when (pickKind) {
        null -> {}
        PickKind.apply, PickKind.cuts -> applyPick = null
        PickKind.captions -> { captionPick = null; openCaptions() }
        PickKind.stack -> stackPick = null
        PickKind.stackLayers -> stackLayersPick = null
    }
}
