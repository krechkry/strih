// Port of Bombocut/Editor/EditEffort.swift: how much of the editor went into a project, measured in functions used
// (cutting, sound, keyframes, tracking...), not in single adjustments. Picks the meme on the export done screen.
package cz.krechler.bombocut.model

import kotlin.math.abs

object EditEffort {
    enum class Function(val used: (Project) -> Boolean) {
        cutting({ p -> p.footage.size > 1 || p.footage.any { it.inPoint > 0.05 || it.outPoint < it.sourceDuration - 0.05 } }),
        speed({ p -> p.clips.any { abs(it.speed - 1) > 0.001 || it.hasCurve || it.smoothSlowMo } }),
        sound({ p -> p.audio.isNotEmpty() || p.clips.any { abs(it.volume - 1) > 0.001 } || p.overlays.any { it.kind.isVideo && abs(it.volume - 1) > 0.001 } }),
        color({ p -> p.clips.any { c -> c.effects.hasColor || c.filter != null || c.keyframes.any { it.look.effects.hasColor } } }),
        effects({ p -> p.clips.any { c -> c.motionBlurOn || c.effects.hasCanvasFX || c.keyframes.any { it.look.effects.hasCanvasFX } } }),
        keyframes({ p -> p.clips.any { it.keyframes.isNotEmpty() } || p.overlays.any { it.keys.isNotEmpty() } }),
        // a new project starts at the first clip's shape, so a different canvas was picked on purpose
        framing({ p ->
            val a = p.footage.firstOrNull()?.aspect
            a != null && a > 0 && abs(a - p.canvas.aspect) / p.canvas.aspect > 0.01 || p.clips.any { it.fill || !it.transform.isIdentity || abs(it.opacity - 1) > 0.001 }
        }),
        stabilize({ p -> p.clips.any { it.stabilization != null } }),
        tracking({ p -> p.clips.any { it.tracking != null } }),
        mask({ p -> p.clips.any { it.mask != null } }),
        animation({ p -> p.clips.any { !it.anim.isNone } || p.overlays.any { !it.anim.isNone } }),
        overlays({ p -> p.overlays.isNotEmpty() }),
        captions({ p -> p.captions?.cues?.isNotEmpty() == true }),
    }

    /** Most effort first; the sticker ids of the memes. */
    enum class Tier(val memes: List<String>) {
        low(listOf("suspicious", "deadpan", "nerdCat", "investigating")),
        mid(listOf("ipodFloat", "smugCat", "thumbsUpCat")),
        high(listOf("explosionCat", "absoluteCinema", "trainDuo", "shocked")),
    }

    /** Share of the functions needed for each tier (13 functions: 6 or more is high, 3 to 5 mid). */
    const val highShare = 0.45
    const val midShare = 0.2
    private const val lastKey = "exportDoneMeme"

    fun used(p: Project): List<Function> = Function.entries.filter { it.used(p) }
    fun share(p: Project): Double = used(p).size.toDouble() / Function.entries.size
    fun tier(p: Project): Tier = share(p).let { if (it >= highShare) Tier.high else if (it >= midShare) Tier.mid else Tier.low }

    /** One of the tier's memes, never the same one twice in a row. */
    fun doneMeme(p: Project): String {
        val pool = tier(p).memes
        val last = Defaults.store.string(lastKey)
        val pick = pool.filter { it != last }.ifEmpty { pool }.random()
        Defaults.store.set(lastKey, pick)
        return pick
    }
}
