// Disable / Enable in the engine (iOS 1.3.x: CompositionBuilder skips disabled sounds and video layers and puts no
// sound of a disabled clip in; FrameCompositor draws a disabled clip as the background, OverlayRenderer skips layers).
// A disabled clip keeps its place on the timeline: its picture is black here (iOS: the project's background color,
// black unless set) and it plays no sound.
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package cz.krechler.bombocut.engine

import androidx.media3.common.Effect
import androidx.media3.effect.RgbAdjustment
import cz.krechler.bombocut.model.Clip

object ClipOff {
    private val black: RgbAdjustment by lazy {
        RgbAdjustment.Builder().setRedScale(0f).setGreenScale(0f).setBlueScale(0f).build()
    }

    /** What a disabled clip shows instead of its footage (null: it's on). */
    fun picture(c: Clip): Effect? = if (c.isOff) black else null

    /** The clip's volume as it plays (a disabled clip is silent). */
    fun volume(c: Clip): Double = if (c.isOff) 0.0 else c.volume
}
