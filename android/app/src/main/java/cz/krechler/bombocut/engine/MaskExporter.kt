// Ported from Bombocut/Engine/MaskExporter.swift (iOS 1.4): a clip's subject mask as a file to use elsewhere,
// exactly as the clip looks in the editor (placement, keyframes, stabilization, tracking, crop, AutoZoom, Adjust,
// speed) on a canvas of the project's shape. Matte: the subject white on black (H.264, like iOS). Transparent video:
// Android phones have no encoder for video with transparency (iOS writes HEVC with alpha), so the subject goes onto
// a pure green screen instead (H.264), which any editor, and BOMBOCUT's own Chroma key, makes see-through again.
package cz.krechler.bombocut.engine

import android.content.Context
import cz.krechler.bombocut.model.ChromaKey
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.RGBA

object MaskExporter {
    /** The green the cut-out sits on, and the key that takes it away again (Use as overlay). */
    val screen = listOf(0.0, 1.0, 0.0)
    val screenKey = ChromaKey(color = RGBA(0.0, 1.0, 0.0), strength = 0.75, softness = 0.2, spill = 1.0, edge = -0.15)

    /** The one-clip project that renders it: the clip alone (silent), the background black (matte) or green. */
    fun project(p: Project, c: Clip, mode: MaskOut): Project = p.copy(
        clips = listOf(c.copy(volume = 0.0, cut = null, fadeIn = 0.0, fadeOut = 0.0, key = null, anim = cz.krechler.bombocut.model.AnimPair())),
        overlays = emptyList(), audio = emptyList(), captionTracks = emptyList(), stacks = emptyList(), autoMix = null,
        background = if (mode == MaskOut.matte) listOf(0.0, 0.0, 0.0) else screen,
    )

    /** Full HD at the clip's rate (30 a second), like iOS's 1920 long side. */
    private val preset = ExportPreset("mask", "Mask", 1080, 30.0, 16.0)

    suspend fun run(context: Context, p: Project, c: Clip, mode: MaskOut, progress: (Double) -> Unit): Exporter.Result =
        Exporter.render(context, project(p, c, mode), preset, mask = mode, progress = progress)
}
