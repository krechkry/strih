// Ported from Bombocut/Model/CutButtons.swift (iOS 1.4, b661718d): the round buttons on the cuts of the main track
// (when nothing is selected). One tap puts a transition there, or opens the one that is there.
// Grey: a plain cut. White: a transition.
package cz.krechler.bombocut.model

/** A button between clip `cut` and clip `cut + 1`. */
data class CutButton(val cut: Int, val hasTransition: Boolean)

object CutButtons {
    /** A clip narrower than this (dp) on screen: no button on its cuts. */
    const val minClipWidth = 44.0
    /** The drawn circle and the area that takes the tap (dp). */
    const val size = 24.0
    const val hitSize = 38.0
}

/** The cuts that get a button: every pair of neighbouring clips, except inside a closed Stack (it acts as one clip)
 *  and where either clip is drawn narrower than `minWidth` (zoomed far out the buttons would cover the clips). */
fun Project.cutButtons(pxPerSec: Double, minWidth: Double = CutButtons.minClipWidth): List<CutButton> {
    if (clips.size < 2) return emptyList()
    val out = ArrayList<CutButton>()
    for (k in 0 until clips.size - 1) {
        val a = clips[k]; val b = clips[k + 1]
        val st = stack(of = a.id)
        if (st != null && !st.open && b.id in st.clipIDs) continue
        if (a.duration * pxPerSec < minWidth || b.duration * pxPerSec < minWidth) continue
        out.add(CutButton(k, b.cut != null))
    }
    return out
}

/** The default transition (a crossfade of `length` seconds) on cut k when it has none; null when it has one or
 *  there is no such cut. */
fun Project.withDefaultTransition(cut: Int, length: Double): Project? {
    if (cut < 0 || cut + 1 >= clips.size || clips[cut + 1].cut != null) return null
    return copy(clips = clips.toMutableList().also { it[cut + 1] = it[cut + 1].copy(cut = CutTransition(MotionAnim.fade, length)) })
}

/** Where the button on cut k sits (timeline seconds): on the cut, or on the middle of its transition. */
fun Project.cutButtonTime(cut: Int): Double {
    val k = cut + 1
    val start = clipStarts.getOrNull(k) ?: return 0.0
    val sh = cutShape(k)
    val span = sh.head + sh.shrink + sh.tail
    return if (span > 1e-6) start - sh.head + span / 2 else start
}

/** Half a button on the video's start or end (iOS 19 EdgeButton): the way in from black / out to black. */
data class EdgeButton(val start: Boolean, val hasTransition: Boolean)

/** Whose way in (start) or out (end) the video's edge is: the first / last clip, or its closed Stack. */
sealed class EdgeOwner {
    data class OfClip(val index: Int) : EdgeOwner()
    data class OfStack(val index: Int) : EdgeOwner()
}

fun Project.edgeOwner(start: Boolean): EdgeOwner? {
    if (clips.isEmpty()) return null
    val i = if (start) 0 else clips.size - 1
    val st = stack(of = clips[i].id)
    if (st != null && !st.open) stacks.indexOfFirst { it.id == st.id }.takeIf { it >= 0 }?.let { return EdgeOwner.OfStack(it) }
    return EdgeOwner.OfClip(i)
}

/** The way in / out at the video's start or end (from / to black). */
fun Project.edgeAnim(start: Boolean): MotionAnim = when (val o = edgeOwner(start)) {
    is EdgeOwner.OfClip -> if (start) clips[o.index].anim.inAnim else clips[o.index].anim.outAnim
    is EdgeOwner.OfStack -> if (start) stacks[o.index].anim.inAnim else stacks[o.index].anim.outAnim
    null -> MotionAnim.none
}

/** The two half buttons, unless the clip there is drawn narrower than `minWidth`. */
fun Project.edgeButtons(pxPerSec: Double, minWidth: Double = CutButtons.minClipWidth): List<EdgeButton> {
    val first = clips.firstOrNull() ?: return emptyList()
    val last = clips.last()
    val out = ArrayList<EdgeButton>()
    if (first.duration * pxPerSec >= minWidth) out += EdgeButton(true, edgeAnim(true) != MotionAnim.none)
    if (last.duration * pxPerSec >= minWidth) out += EdgeButton(false, edgeAnim(false) != MotionAnim.none)
    return out
}

/** A fade of `length` seconds from black (start) or to black (end) when that edge has no way in / out; null otherwise. */
fun Project.withDefaultEdgeTransition(start: Boolean, length: Double): Project? {
    if (edgeAnim(start) != MotionAnim.none) return null
    fun put(a: AnimPair) = if (start) a.copy(inAnim = MotionAnim.fade, inDur = length) else a.copy(outAnim = MotionAnim.fade, outDur = length)
    return when (val o = edgeOwner(start)) {
        is EdgeOwner.OfClip -> copy(clips = clips.toMutableList().also { it[o.index] = it[o.index].copy(anim = put(it[o.index].anim)) })
        is EdgeOwner.OfStack -> copy(stacks = stacks.toMutableList().also { it[o.index] = it[o.index].copy(anim = put(it[o.index].anim)) })
        null -> null
    }
}
