// The timeline side of Freeze frame (Bombocut/Editor/EditorModel.swift freezeFrame, iOS 1.3.2), apart from the
// picture so the tests can check it: where the held frame goes and what happens to its clip and Stack.
package cz.krechler.bombocut.model

import java.util.UUID

/**
 * `still` (the frame at source time `src` of clip `clipID`, the playhead at timeline time `t`) put in between the two
 * halves of its clip, or before / after it when the frame is at its very start / end. Null when the clip is gone.
 */
fun Project.withFreezeFrame(clipID: UUID, src: Double, t: Double, still: Clip): Project? {
    val k = clips.indexOfFirst { it.id == clipID }.takeIf { it >= 0 } ?: return null
    val cur = clips[k]
    var a = cur
    var b = cur
    val cutHere = src - cur.inPoint > 0.05 && cur.outPoint - src > 0.05
    if (cutHere) {
        a = a.copy(outPoint = src, anim = a.anim.copy(outAnim = MotionAnim.none))
        b = b.copy(id = UUID.randomUUID(), inPoint = src, cut = null, anim = b.anim.copy(inAnim = MotionAnim.none))
        if (cur.hasCurve) {
            val u = (src - cur.inPoint) / (cur.outPoint - cur.inPoint)
            a = a.copy(speedCurve = cur.subCurve(0.0, u))
            b = b.copy(speedCurve = cur.subCurve(u, 1.0))
        }
    }
    val atEnd = !cutHere && src - cur.inPoint > 0.05
    val stack = stack(cur.id)
    val stackLocalAt = stack?.let { stackTime(it) }?.let { t - it.first }
    val list = clips.toMutableList()
    var p = if (cutHere) {
        list[k] = a
        list.add(k + 1, still)
        list.add(k + 2, b)
        copy(clips = list).joinStack(b.id, cur.id)
    } else {
        list.add(if (atEnd) k + 1 else k, still)
        copy(clips = list)
    }
    p = p.joinStack(still.id, cur.id)
    // the Stack's keyframes after the frozen frame stay with their footage
    val s = stack?.let { st -> p.stacks.indexOfFirst { it.id == st.id } } ?: -1
    if (s >= 0 && stackLocalAt != null) {
        val held = p.clips.first { it.id == still.id }
        p = p.copy(stacks = p.stacks.toMutableList().also { it[s] = it[s].insertTime(stackLocalAt, held.duration) })
    }
    return p
}

/** The held frame's clip: a still like a photo, 2 s, looking like the frame it came from, silent. */
fun Clip.freezeClip(mediaFile: String, width: Int, height: Int, src: Double): Clip =
    StillVideo.clip(mediaFile, width, height, duration = StillVideo.defaultDuration)
        .withStaticLook(look(src))
        .copy(fill = fill, mask = mask, volume = 0.0)
