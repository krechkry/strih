import SwiftUI

/// The tools by what they work on. Every device: a soft color per group on the icons (Krystof 2026-11-30).
/// Mac only: the tool bar between the player and the timeline also sorts its tools into these groups,
/// with a faint line between groups. iPhone and iPad keep their own order.
enum ToolGroup: Int, Comparable {
    // order in the bar (Krystof 2026-11-30: text and captions right after cutting, the look after the frame)
    case cut, text, frame, look, sound, other

    /// The one switch for the group colors. Off: every icon stays white (the lime accent still marks what's on).
    /// Debug builds can flip it for one run: `-macToolColors NO`.
    static var colorsOn: Bool {
        let d = UserDefaults.standard
        return d.object(forKey: "macToolColors") == nil ? true : d.bool(forKey: "macToolColors")
    }

    static func < (a: ToolGroup, b: ToolGroup) -> Bool { a.rawValue < b.rawValue }

    /// Which group a tool belongs to, by its (English) label.
    static func of(_ label: String) -> ToolGroup {
        switch label {
        case "Split", "Merge", "Slip", "Speed", "Freeze", "Reverse", "Forward", "Duplicate", "Copy as overlay",
             "Stack", "Open stack", "Close stack", "Unstack", "Layers", "BPM":
            return .cut
        case "Adjust", "Filters", "Effects", "Mask", "Stabilize", "Motion blur", "Transition", "Composite",
             "Opacity", "Adjustment", "Overlay", "Background":
            return .look
        case "Transform", "Crop", "AutoZoom", "Track", "Fill", "Reset", "Aspect":
            return .frame
        case "Text", "Edit", "Edit text", "Style", "Translate", "Presets", "Regenerate", "Export", "Captions",
             "Import SRT":
            return .text
        case "Volume", "Speech", "Autotune", "Remove silence", "Sound from video", "Fades", "Beats", "Audio", "Add sound", "Sound library", "Voiceover",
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
        case .cut, .other: return nil
        }
    }
}

extension ContainerValues {
    @Entry var toolGroup: ToolGroup? = nil
}

extension View {
    /// Marks a tool that isn't a `ToolButton` (a menu) with its group.
    func toolGroup(_ label: String) -> some View { containerValue(\.toolGroup, ToolGroup.of(label)) }
}

/// The row of tools. Grouped (Mac): sorted by group, each group keeps its own order, a faint line between groups.
/// Not grouped: the plain row, exactly as before.
struct ToolRow<Content: View>: View {
    var grouped: Bool
    @ViewBuilder var content: Content

    var body: some View {
        if grouped {
            Group(subviews: content) { subs in
                let items = Self.items(subs)
                HStack(spacing: 4) {
                    ForEach(items) { item in
                        if item.lineBefore {
                            RoundedRectangle(cornerRadius: 0.5)
                                .fill(Color.white.opacity(0.10))
                                .frame(width: 1, height: 30)
                                .padding(.horizontal, 7)
                        }
                        item.view
                    }
                }
            }
        } else {
            HStack(spacing: 4) { content }
        }
    }

    private struct Item: Identifiable {
        let view: Subview
        let lineBefore: Bool
        var id: Subview.ID { view.id }
    }

    private static func items(_ subs: SubviewsCollection) -> [Item] {
        let sorted = subs.enumerated().sorted { a, b in
            let ga = a.element.containerValues.toolGroup ?? .other
            let gb = b.element.containerValues.toolGroup ?? .other
            return ga != gb ? ga < gb : a.offset < b.offset
        }.map(\.element)
        var out: [Item] = []
        var last: ToolGroup?
        for s in sorted {
            let g = s.containerValues.toolGroup ?? .other
            out.append(Item(view: s, lineBefore: last != nil && last != g))
            last = g
        }
        return out
    }
}
