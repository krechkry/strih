// Port of AudioMix in Bombocut/App/BombocutApp.swift: whether music from other apps (Spotify...) keeps playing while you
// edit. Set in Settings; the editor's player asks when it is built.
@file:androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
package cz.krechler.bombocut.engine

import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.transformer.CompositionPlayer
import cz.krechler.bombocut.model.Defaults

object AudioMix {
    const val key = "mixWithOtherAudio"
    var on: Boolean
        get() = Defaults.store.bool(key) ?: false
        set(v) = Defaults.store.set(key, v)

    /** On: the player takes no audio focus, the other app is never stopped. Off: it pauses while the editor plays. */
    fun apply(b: CompositionPlayer.Builder): CompositionPlayer.Builder =
        b.setAudioAttributes(AudioAttributes.Builder().setUsage(C.USAGE_MEDIA).setContentType(C.AUDIO_CONTENT_TYPE_MOVIE).build(), !on)
}
