import SwiftUI

/// Mac only: the tool bar between the player and the timeline sorts its tools into groups by what they work on,
/// with a faint line between groups and (optional) a soft color per group on the icons.
/// iPhone and iPad keep their own order and white icons.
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
             "Stack", "Open stack", "Close stack", "Unstack", "Layers":
            return .cut
        case "Adjust", "Filters", "Effects", "Mask", "Stabilize", "Motion blur", "Transition", "Composite",
             "Opacity", "Adjustment", "Overlay", "Background":
            return .look
        case "Transform", "AutoZoom", "Track", "Fill", "Reset", "Aspect":
            return .frame
        case "Text", "Edit", "Edit text", "Style", "Translate", "Presets", "Regenerate", "Export", "Captions":
            return .text
        case "Volume", "Speech", "Remove silence", "Sound from video", "Fades", "Beats", "Audio", "Voiceover",
             "Auto Mix":
            return .sound
        default:
            return .other
        }
    }

    /// Soft icon color of the group, nil = white. Cutting stays white: it's the everyday group.
    var tint: Color? {
        guard Device.mac, Self.colorsOn else { return nil }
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

/// Mac: one tool as a menu entry, for the tool bar's More menu and the menu bar's Clip menu (block 25a, K-1).
/// Every tool in the bar carries one (`ToolButton` by itself, menus with `.toolItem`), so the menus always list
/// exactly what the bar has.
struct ToolItem: Equatable {
    var label: String
    var icon: String
    var enabled = true
    /// Lime in the bar (the tool's thing is on): a check in the menu.
    var on = false
    /// A tool that is a menu in the bar (Audio, Import SRT, Export): its entries, as a submenu.
    var children: [ToolItem] = []
    var action: (() -> Void)?

    var group: ToolGroup { ToolGroup.of(label) }

    /// An SF Symbol for menus (the bar's own two drawn icons aren't symbols).
    var symbol: String {
        switch icon {
        case ToolLabel.adjustmentLayer: return "slider.horizontal.3"
        case ToolLabel.autoMix: return "music.note"
        default: return icon
        }
    }

    /// The same tools (the actions can't be compared, a new selection gives new labels anyway).
    static func == (a: ToolItem, b: ToolItem) -> Bool {
        a.label == b.label && a.icon == b.icon && a.enabled == b.enabled && a.on == b.on && a.children == b.children
    }
}

extension ContainerValues {
    @Entry var toolItem: ToolItem? = nil
}

extension View {
    /// Mac: what this tool is as a menu entry (a menu in the bar gives its entries as `children`).
    func toolItem(_ item: ToolItem) -> some View { containerValue(\.toolItem, item) }
}

/// Mac: every tool the bar shows now, in the bar's order, handed up to the editor for the Clip menu. `key` says
/// what is selected, so two Stacks (same tools, other actions) still count as a change.
struct ToolList: Equatable {
    var key = ""
    var items: [ToolItem] = []
}

struct ToolItemsKey: PreferenceKey {
    static let defaultValue = ToolList()
    static func reduce(value: inout ToolList, nextValue: () -> ToolList) {
        let next = nextValue()
        if !next.items.isEmpty { value = next }
    }
}

/// Mac: a tool (or a submenu of its entries) in the More menu and the Clip menu.
struct ToolMenuEntry: View {
    let item: ToolItem

    var body: some View {
        if item.children.isEmpty {
            Button { item.action?() } label: {
                if item.on {
                    Label(loc(item.label), systemImage: "checkmark")
                } else {
                    Label(loc(item.label), systemImage: item.symbol)
                }
            }
            .disabled(!item.enabled || item.action == nil)
        } else {
            Menu {
                ForEach(Array(item.children.enumerated()), id: \.offset) { _, c in ToolMenuEntry(item: c) }
            } label: {
                Label(loc(item.label), systemImage: item.symbol)
            }
            .disabled(!item.enabled)
        }
    }
}

/// Mac: tools sorted into the bar's groups, a divider between groups (the More menu, the Clip menu).
struct ToolMenuSections: View {
    let items: [ToolItem]

    var body: some View {
        let groups = Self.split(items)
        ForEach(Array(groups.enumerated()), id: \.offset) { _, g in
            Section {
                ForEach(Array(g.enumerated()), id: \.offset) { _, item in ToolMenuEntry(item: item) }
            }
        }
    }

    static func split(_ items: [ToolItem]) -> [[ToolItem]] {
        var out: [[ToolItem]] = []
        var last: ToolGroup?
        for i in items {
            if out.isEmpty || i.group != last { out.append([]) }
            out[out.count - 1].append(i)
            last = i.group
        }
        return out
    }
}

/// The row of tools. Grouped (Mac): sorted by group, each group keeps its own order, a faint line between groups.
/// With `room` (Mac): what doesn't fit goes under a More button at the row's end (Krystof 2026-12-01: More, not two
/// rows), in groups, and nothing is ever hidden without a trace. The full list goes up as `ToolItemsKey`.
/// Not grouped: the plain row, exactly as before.
struct ToolRow<Content: View>: View {
    var grouped: Bool
    /// Mac: the width the row may take (code points), nil = as wide as it likes (it scrolls).
    var room: CGFloat? = nil
    /// Mac: what the tools are for (the selection), handed up with them.
    var key = ""
    @ViewBuilder var content: Content
    @Environment(\.mac) private var mac

    private var spacing: CGFloat { 4 }
    private var lineWidth: CGFloat { 1 + 2 * mac.pt(6) }

    var body: some View {
        if grouped {
            Group(subviews: content) { subs in
                let items = Self.items(subs)
                let shown = fitting(items)
                let rest = items.dropFirst(shown)
                HStack(spacing: spacing) {
                    ForEach(items.prefix(shown)) { item in
                        if item.lineBefore { line }
                        item.view
                    }
                    if !rest.isEmpty {
                        line
                        more(rest.compactMap(\.view.containerValues.toolItem))
                    }
                }
                .preference(key: ToolItemsKey.self,
                            value: ToolList(key: key, items: items.compactMap(\.view.containerValues.toolItem)))
            }
        } else {
            HStack(spacing: spacing) { content }
        }
    }

    private var line: some View {
        RoundedRectangle(cornerRadius: 0.5)
            .fill(Color.white.opacity(0.10))
            .frame(width: 1, height: mac.pt(30))
            .padding(.horizontal, mac.pt(6))
    }

    /// How many of the tools fit in `room`, keeping space for the More button when not all of them do.
    private func fitting(_ items: [Item]) -> Int {
        guard let room, room > 0 else { return items.count }
        func width(_ list: ArraySlice<Item>) -> CGFloat {
            list.enumerated().reduce(0) { sum, e in
                sum + mac.toolWidth + (e.offset > 0 ? spacing : 0) + (e.element.lineBefore && e.offset > 0 ? lineWidth + spacing : 0)
            }
        }
        if width(items[...]) <= room { return items.count }
        let left = room - mac.moreWidth - lineWidth - 2 * spacing
        var n = 0
        while n < items.count, width(items.prefix(n + 1)) <= left { n += 1 }
        return n
    }

    /// The tools that didn't fit, in their groups.
    private func more(_ tools: [ToolItem]) -> some View {
        Menu {
            ToolMenuSections(items: tools)
        } label: {
            // lime when a tool under it is on (its effect, fades, beats...), so it never hides that
            ToolLabel(icon: "ellipsis.circle", label: "More", tint: tools.contains(where: \.on) ? Theme.accent : .white)
        }
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .help(tools.map { loc($0.label) }.joined(separator: ", "))
        .accessibilityLabel(loc("More tools"))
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
