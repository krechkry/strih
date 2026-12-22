package cz.krechler.bombocut.editor

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.ui.layout.layoutId

/**
 * Port of Bombocut/Editor/ToolGroups.swift (iOS 7f5e280): the tools by what they work on,
 * with a soft color per group on the icons (Krystof 2026-11-30). The bar sorts its tools into these groups (iOS 28,
 * Krystof 2026-12-05: "ať ty barvičky k něčemu jsou"), each group keeps the order the tools are written in.
 */
enum class ToolGroup {
    // same order as on iOS (text and captions right after cutting, the look after the frame)
    // RARE: tools used now and then (iOS, Krystof 2026-12-15: Reverse, Freeze, Copy as overlay at the end of the
    // bar, Disable stays last), after everything else, before Disable
    CUT, TEXT, FRAME, LOOK, SOUND, RARE, OTHER;

    /** Soft icon color of the group, null = white. Cutting stays white: it's the everyday group. */
    val tint: Color?
        get() {
            if (!colorsOn) return null
            return when (this) {
                LOOK -> Color(0.80f, 0.74f, 1.0f)   // lavender: how the picture looks
                FRAME -> Color(0.62f, 0.84f, 1.0f)  // sky: where it sits in the frame
                TEXT -> Color(1.0f, 0.70f, 0.80f)   // pink: words
                SOUND -> Color(1.0f, 0.82f, 0.56f)  // amber: sound
                CUT, RARE, OTHER -> null
            }
        }

    companion object {
        /** The one switch for the group colors. Off: every icon stays white (the lime accent still marks what's on). */
        var colorsOn: Boolean = true

        /** Which group a tool belongs to, by its (English) label. Same list as iOS. */
        fun of(label: String): ToolGroup = when (label) {
            "Split", "Merge", "Slip", "Speed", "Duplicate",
            "Stack", "Open stack", "Close stack", "Unstack", "Join stack", "Layers", "BPM" -> CUT
            "Freeze", "Reverse", "Forward", "Copy as overlay" -> RARE
            "Adjust", "Filters", "Effects", "Mask", "Chroma Key", "Stabilize", "Motion blur", "Transition", "Composite",
            "Opacity", "Adjustment", "Overlay", "Stickers", "Color", "Background" -> LOOK
            "Transform", "Crop", "AutoZoom", "Track", "Fill", "Reset", "Aspect" -> FRAME
            "Text", "Edit", "Edit text", "Style", "Translate", "Presets", "Regenerate", "Export", "Captions",
            "Import SRT" -> TEXT
            "Volume", "Speech", "Autotune", "Remove silence", "Sound from video", "Fades", "Beats", "Audio", "Add sound", "Sound library", "Voiceover",
            "Auto Mix" -> SOUND
            else -> OTHER
        }

        /** The bar's order: by group, each group in the order written (a stable sort). */
        fun <T> sorted(xs: List<T>, group: (T) -> ToolGroup): List<T> =
            xs.withIndex().sortedWith(compareBy({ group(it.value).ordinal }, { it.index })).map { it.value }

        fun sorted(labels: List<String>): List<String> = sorted(labels) { of(it) }

        /** The icon color: the group's soft color, unless the tool shows its own (lime = on). */
        fun iconTint(label: String, tint: Color): Color =
            if (tint == Color.White) of(label).tint ?: tint else tint
    }
}

/** iOS 28 SoundLibraryFeature.on: the Sound library waits for 1.5 (Add sound stays). Code and sounds stay. */
object SoundLibraryFeature { const val on = false }

/**
 * The row of tools sorted by group (iOS ToolRow grouped): each ToolButton marks its group with `layoutId`, anything
 * unmarked (a hint) counts as the last group; same order inside a group. Children are centered vertically.
 */
@androidx.compose.runtime.Composable
fun GroupedToolRow(hidden: Set<String> = emptySet(), content: @androidx.compose.runtime.Composable androidx.compose.foundation.layout.RowScope.() -> Unit) {
    androidx.compose.foundation.layout.Row {
        val scope = this
        androidx.compose.ui.layout.Layout(content = { androidx.compose.runtime.CompositionLocalProvider(LocalHiddenTools provides hidden) { scope.content() } }) { measurables, constraints ->
            val gap = 4.dp.roundToPx()
            val loose = constraints.copy(minWidth = 0, maxWidth = androidx.compose.ui.unit.Constraints.Infinity, minHeight = 0)
            val placeables = measurables.map { m -> ((m.layoutId as? ToolGroup) ?: ToolGroup.OTHER) to m.measure(loose) }
            val order = ToolGroup.sorted(placeables) { it.first }.map { it.second }
            val h = maxOf(constraints.minHeight, order.maxOfOrNull { it.height } ?: 0).let { if (constraints.hasBoundedHeight) maxOf(it, constraints.maxHeight) else it }
            val w = order.sumOf { it.width } + gap * maxOf(0, order.size - 1)
            layout(w, h) {
                var x = 0
                for (pl in order) { pl.placeRelative(x, (h - pl.height) / 2); x += pl.width + gap }
            }
        }
    }
}
