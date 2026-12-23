// What the Basic interface leaves out of the editor (the `pro` checks in iOS EditorView, SpeedSheet, OverlaySheet, Sheets
// and TimelineView). One place, asked by the tool bar and the panels.
package cz.krechler.bombocut.editor

import androidx.compose.runtime.staticCompositionLocalOf
import cz.krechler.bombocut.app.UIMode
import cz.krechler.bombocut.model.Project

/** Labels of the tools the bar leaves out right now (ToolButton asks). */
val LocalHiddenTools = staticCompositionLocalOf<Set<String>> { emptySet() }

object BasicMode {
    /** On a clip and a Stack; the clip quick menu leaves the same ones out (iOS QuickAction.pro). */
    val clipTools = setOf("Adjust", "AutoZoom", "Track", "Mask", "Chroma Key", "Stabilize", "Motion blur", "Transition", "Copy as overlay", "Sound from video")
    /** On a text, picture or video layer. Transition and Composite stay. */
    val layerTools = setOf("Adjust", "AutoZoom", "Mask", "Chroma Key", "Track")
    /** With nothing picked. */
    val emptyTools = setOf("Adjustment", "Stack", "Overlay")

    enum class Picked { clip, layer, adjustment, nothing, other }

    fun hidden(pro: Boolean, picked: Picked): Set<String> = if (pro) emptySet() else when (picked) {
        Picked.clip -> clipTools
        Picked.layer -> layerTools
        Picked.nothing -> emptyTools
        // an adjustment layer is all about Adjust; sounds and captions have nothing to hide
        Picked.adjustment, Picked.other -> emptySet()
    }

    fun picked(m: EditorModel): Picked = when {
        m.selectedAudioID != null || m.selectedCue != null -> Picked.other
        m.selectedOverlay != null -> if (m.selectedOverlay?.isAdjustment == true) Picked.adjustment else Picked.layer
        m.selectedStackID != null || m.selectedClipID != null -> Picked.clip
        else -> Picked.nothing
    }

    fun hidden(m: EditorModel): Set<String> = hidden(UIMode.isPro, picked(m))

    /** The + Overlay beside the timeline: with everything on, or when the project has pictures already. */
    fun overlayLane(p: Project): Boolean = UIMode.isPro || p.overlays.any { !it.isText }

    /** Panels whose "Apply to" row Basic leaves out. */
    fun hides(kind: ApplyKind): Boolean = !UIMode.isPro && (kind == ApplyKind.speed || kind == ApplyKind.volume)
    fun hides(kind: LayerApply): Boolean = !UIMode.isPro && kind == LayerApply.speed

    /** A text's panel: no Style in Basic. */
    val textTabs: List<TextTab> get() = if (UIMode.isPro) TextTab.entries else TextTab.entries - TextTab.style
}
