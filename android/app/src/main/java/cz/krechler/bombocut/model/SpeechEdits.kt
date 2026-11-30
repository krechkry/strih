// Ported from Bombocut/Editor/EditorModel.swift (iOS 1.3.2): the plain edits of Speech and Reverse for sounds, as
// pure functions (SpeechEditsTest). setSpeech / setAudioSpeech store nothing when nothing is set; Apply to all
// copies one clip's (or sound's) settings; reverseAudio swaps in the reversed copy and mirrors the played stretch.
package cz.krechler.bombocut.model

import java.util.UUID

object SpeechEdits {
    /** What is stored: nothing when nothing is set (iOS `fx.isActive ? fx : nil`). */
    fun stored(fx: SpeechFX): SpeechFX? = fx.takeIf { it.isActive }

    fun setClip(p: Project, id: UUID, fx: SpeechFX): Project =
        p.copy(clips = p.clips.map { if (it.id == id) it.copy(speech = stored(fx)) else it })

    fun setSound(p: Project, id: UUID, fx: SpeechFX): Project =
        p.copy(audio = p.audio.map { if (it.id == id) it.copy(speech = stored(fx)) else it })

    /** One clip's speech settings to the others in `to` (photos have no sound: left alone). */
    fun clipToAll(p: Project, from: UUID, to: Set<UUID>): Project {
        val s = p.clips.firstOrNull { it.id == from } ?: return p
        return p.copy(clips = p.clips.map { if (it.id in to && it.id != from && !it.still) it.copy(speech = s.speech) else it })
    }

    /** One sound's speech settings to the others in `to`. */
    fun soundToAll(p: Project, from: UUID, to: Set<UUID>): Project {
        val s = p.audio.firstOrNull { it.id == from } ?: return p
        return p.copy(audio = p.audio.map { if (it.id in to && it.id != from) it.copy(speech = s.speech) else it })
    }

    /**
     * Playing backwards: `file` (`length` seconds) is the reversed copy of the sound's file. The stretch that plays
     * is the same sound, mirrored onto the reversed file. Its place, length, speed, fades and speech stay.
     */
    fun reversed(a: AudioItem, file: String, length: Double): AudioItem {
        val span = a.duration * a.speed
        val flipped = length - (a.inPoint + span)
        return a.copy(reverse = AudioReverse(a.file, a.sourceDuration), file = file, sourceDuration = length,
                      inPoint = flipped.coerceIn(0.0, maxOf(0.0, length - span)))
    }

    /** Forward again: the part that plays, mirrored back onto the forward file. */
    fun forward(a: AudioItem): AudioItem {
        val fwd = a.reverse ?: return a
        val span = a.duration * a.speed
        val back = a.sourceDuration - (a.inPoint + span)
        return a.copy(file = fwd.file, sourceDuration = fwd.sourceDuration,
                      inPoint = back.coerceIn(0.0, maxOf(0.0, fwd.sourceDuration - span)), reverse = null)
    }
}
