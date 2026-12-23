// In Media3's package because the switch isn't public.
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package androidx.media3.transformer

/** Whether the player starts the next clip's decoder ahead on a stand-in surface. */
fun CompositionPlayer.Builder.prewarming(on: Boolean): CompositionPlayer.Builder = setVideoPrewarmingEnabled(on)
