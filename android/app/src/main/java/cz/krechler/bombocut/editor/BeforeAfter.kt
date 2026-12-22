// Before / after: hold the eye (or the picture) and the preview shows everything without its adjustments, filters and
// effects, until the finger lifts (iOS EditorModel hasAnyEffects, setEffectsBypassed).
package cz.krechler.bombocut.editor

import cz.krechler.bombocut.model.Effects
import cz.krechler.bombocut.model.Project

private val Effects.shows: Boolean get() = hasColor || hasCanvasFX

/** The eye shows only when there is something to compare: Adjust, a filter or an effect anywhere in the project. */
val Project.hasAnyEffects: Boolean
    get() = clips.any { c -> c.effects.shows || c.keyframes.any { it.look.effects.shows } || c.filter != null || c.fxs.isNotEmpty() } ||
        overlays.any { it.effects.shows || it.filter != null || it.shownFXs.isNotEmpty() } ||
        stacks.any { it.effects.shows || it.filter != null || it.shownFXs.isNotEmpty() }

/** The project without any adjustment, filter or effect (only the preview draws it). An adjustment layer then does
 *  nothing, like on iOS. */
fun Project.withoutEffects(): Project {
    val none = Effects()
    return copy(
        clips = clips.map { c -> c.copy(effects = none, filter = null, fx = null, moreFX = null,
                                        keyframes = c.keyframes.map { it.copy(look = it.look.copy(effects = none)) }) },
        overlays = overlays.map { it.copy(effects = none, filter = null, fx = null, moreFX = null) },
        stacks = stacks.map { s -> s.copy(effects = none, filter = null, fx = null, moreFX = null,
                                          keyframes = s.keyframes.map { it.copy(look = it.look.copy(effects = none)) }) })
}
