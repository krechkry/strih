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
