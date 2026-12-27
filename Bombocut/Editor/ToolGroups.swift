import SwiftUI

/// The tools by what they work on. Every device: a soft color per group on the icons (Krystof 2026-11-30).
/// The bottom tool bar sorts its tools into these groups on every device (Krystof 2026-12-05: "ať ty barvičky
/// k něčemu jsou"), so tools of one color always sit together, groups in the same order in every state of the bar.
/// The Mac also draws a faint line between groups.
enum ToolGroup: Int, Comparable {
    // order in the bar (Krystof 2026-11-30: text and captions right after cutting, the look after the frame)
    // `rare`: tools used now and then (Krystof 2026-12-15: "Přesun ikonky pozpátku, zmrazit a kopírovat jako
    // overlay až na konec bottom bar (poslední nech disable)"), after everything else, before Disable
    case cut, text, frame, look, sound, rare, other

    /// The one switch for the group colors. Off: every icon stays white (a white plate still marks what's on).
    /// Debug builds can flip it for one run: `-macToolColors NO`.
    static var colorsOn: Bool {
        let d = UserDefaults.standard
        return d.object(forKey: "macToolColors") == nil ? true : d.bool(forKey: "macToolColors")
    }

    static func < (a: ToolGroup, b: ToolGroup) -> Bool { a.rawValue < b.rawValue }

    /// The bar's order: by group, each group keeps the order the tools are written in (a stable sort).
    static func sorted<T>(_ xs: [T], group: (T) -> ToolGroup) -> [T] {
        xs.enumerated().sorted { a, b in
            let ga = group(a.element), gb = group(b.element)
            return ga != gb ? ga < gb : a.offset < b.offset
        }.map(\.element)
    }

    /// Tool labels in the bar's order.
    static func sorted(labels: [String]) -> [String] { sorted(labels) { of($0) } }

    /// Which group a tool belongs to, by its (English) label.
    static func of(_ label: String) -> ToolGroup {
        switch label {
        case "Split", "Add", "Replace", "Merge", "Slip", "Speed", "Duplicate",
             "Group", "Open group", "Close group", "Ungroup", "Layers", "BPM", "Close gap":
            return .cut
        case "Freeze", "Reverse", "Forward", "Copy as overlay":
            return .rare
        case "Adjust", "Filters", "Effects", "Mask", "Chroma Key", "Stabilize", "Motion blur", "Transition", "Composite",
             "Opacity", "Adjustment", "Overlay", "GIFs", "Color", "Background":
            return .look
        case "Transform", "Crop", "AutoZoom", "Area", "Track", "Fill", "Reset", "Aspect":
            return .frame
        case "Text", "Edit", "Edit text", "Style", "Translate", "Presets", "Regenerate", "Export", "Captions",
             "Import SRT":
            return .text
        case "Volume", "Speech", "Audio FX", "Remove silence", "Sound from video", "Fades", "Beats", "Audio", "Add sound", "Sound library", "Voiceover",
             "Auto Mix":
            return .sound
        default:
            return .other
        }
    }

    /// Soft icon color of the group, nil = white. Cutting stays white: it's the everyday group.
    var tint: Color? {
        guard Self.colorsOn else { return nil }
        switch self {
        case .look: return Color(red: 0.80, green: 0.74, blue: 1.0)    // lavender: how the picture looks
        case .frame: return Color(red: 0.62, green: 0.84, blue: 1.0)   // sky: where it sits in the frame
        case .text: return Color(red: 1.0, green: 0.70, blue: 0.80)    // pink: words
        case .sound: return Color(red: 1.0, green: 0.82, blue: 0.56)   // amber: sound
        case .cut, .rare, .other: return nil
        }
    }

    /// Icon and word of a tool that is on: the group's color more than half way to white (Krystof 2026-12-25, "B3"; it
    /// was lime before).
    var lit: Color { tint?.mix(with: .white, by: 0.55, in: .device) ?? .white }
}
