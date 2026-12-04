// Ported from Bombocut/Editor/EditorModel.swift setAudioSpeed / reverseAudio and MotionBlurSheet's sound panel
// speed row (iOS 1.4): a sound faster or slower (pitch kept), or played backwards.
package cz.krechler.bombocut.editor

import cz.krechler.bombocut.model.AudioReverse

/** The speeds the sound panel offers (iOS AudioSheet.speeds). */
val soundSpeeds = listOf(0.5, 0.75, 1.0, 1.25, 1.5, 2.0)

/** Faster or slower: the same stretch of the file (as far as the file and the video allow). */
fun EditorModel.setAudioSpeed(id: java.util.UUID, v: Double) {
    val a = project.audio.firstOrNull { it.id == id } ?: return
    if (kotlin.math.abs(a.speed - v) <= 0.001) return
    val span = a.duration * a.speed
    val fileLeft = (a.sourceDuration - a.inPoint) / v
    val room = maxOf(0.2, duration - a.start)
    changeAudio(id) { it.copy(speed = v, duration = minOf(span / v, fileLeft, room)) }
}

/** Back to forwards: the part that plays, mirrored back onto the original file. */
fun EditorModel.unreverseAudio(id: java.util.UUID) {
    val a = project.audio.firstOrNull { it.id == id } ?: return
    val fwd = a.reverse ?: return
    val span = a.duration * a.speed
    val back = a.sourceDuration - (a.inPoint + span)
    changeAudio(id) { it.copy(file = fwd.file, sourceDuration = fwd.sourceDuration,
                              inPoint = back.coerceIn(0.0, maxOf(0.0, fwd.sourceDuration - span)), reverse = null) }
}

/** The reversed copy (`file`, `length` s) stands in: the same stretch plays backwards. */
fun EditorModel.setAudioReversed(id: java.util.UUID, file: String, length: Double) {
    val cur = project.audio.firstOrNull { it.id == id } ?: return
    val flipped = length - (cur.inPoint + cur.duration * cur.speed)
    changeAudio(id) { it.copy(reverse = AudioReverse(cur.file, cur.sourceDuration), file = file, sourceDuration = length,
                              inPoint = flipped.coerceIn(0.0, maxOf(0.0, length - cur.duration * cur.speed))) }
}
