package cz.krechler.bombocut.editor

import androidx.compose.ui.graphics.Color

/**
 * Port of Bombocut/Editor/ToolGroups.swift (iOS 7f5e280): the tools by what they work on,
 * with a soft color per group on the icons (Krystof 2026-11-30). The order in the bar stays as it is.
 */
enum class ToolGroup {
    // same order as on iOS (text and captions right after cutting, the look after the frame)
    CUT, TEXT, FRAME, LOOK, SOUND, OTHER;

    /** Soft icon color of the group, null = white. Cutting stays white: it's the everyday group. */
    val tint: Color?
        get() {
            if (!colorsOn) return null
            return when (this) {
                LOOK -> Color(0.80f, 0.74f, 1.0f)   // lavender: how the picture looks
                FRAME -> Color(0.62f, 0.84f, 1.0f)  // sky: where it sits in the frame
                TEXT -> Color(1.0f, 0.70f, 0.80f)   // pink: words
                SOUND -> Color(1.0f, 0.82f, 0.56f)  // amber: sound
                CUT, OTHER -> null
            }
        }

    companion object {
        /** The one switch for the group colors. Off: every icon stays white (the lime accent still marks what's on). */
        var colorsOn: Boolean = true

        /** Which group a tool belongs to, by its (English) label. Same list as iOS. */
        fun of(label: String): ToolGroup = when (label) {
            "Split", "Merge", "Slip", "Speed", "Freeze", "Reverse", "Forward", "Duplicate", "Copy as overlay",
            "Stack", "Open stack", "Close stack", "Unstack", "Layers", "BPM" -> CUT
            "Adjust", "Filters", "Effects", "Mask", "Stabilize", "Motion blur", "Transition", "Composite",
            "Opacity", "Adjustment", "Overlay", "Background" -> LOOK
            "Transform", "Crop", "AutoZoom", "Track", "Fill", "Reset", "Aspect" -> FRAME
            "Text", "Edit", "Edit text", "Style", "Translate", "Presets", "Regenerate", "Export", "Captions",
            "Import SRT" -> TEXT
            "Volume", "Speech", "Remove silence", "Sound from video", "Fades", "Beats", "Audio", "Add sound", "Sound library", "Voiceover",
            "Auto Mix" -> SOUND
            else -> OTHER
        }

        /** The icon color: the group's soft color, unless the tool shows its own (lime = on). */
        fun iconTint(label: String, tint: Color): Color =
            if (tint == Color.White) of(label).tint ?: tint else tint
    }
}
