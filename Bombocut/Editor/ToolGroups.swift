import SwiftUI

/// The tools by what they work on. Every device: a soft color per group on the icons (Krystof 2026-11-30).
/// The bottom tool bar sorts its tools into these groups on every device (Krystof 2026-12-05: "ať ty barvičky
/// k něčemu jsou"), so tools of one color always sit together, groups in the same order in every state of the bar.
/// The Mac makes each group a category button (block 26).
enum ToolGroup: Int, Comparable {
    // order in the bar (Krystof 2026-11-30: text and captions right after cutting, the look after the frame).
    // `rare`: tools used now and then (Krystof 2026-12-15: "Přesun ikonky pozpátku, zmrazit a kopírovat jako
    // overlay až na konec bottom bar (poslední nech disable)"), after everything else, before Disable. The Mac
    // has no such group: its bar is category buttons, so they stay in Cut (`of`).
    // `other` is no category any more (block 29, Krystof 2026-12-02: "Ostatní zrušit"): only Disable / Enable is
    // in it, and it stands on its own at the end of the bar.
    case cut, text, frame, look, sound, rare, other

    /// The one switch for the group colors. Off: every icon stays white (the lime accent still marks what's on).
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
        case "Split", "Merge", "Slip", "Speed", "Duplicate",
             "Stack", "Open stack", "Close stack", "Unstack", "Layers", "To layer", "To main track", "BPM":
            return .cut
        case "Freeze", "Reverse", "Forward", "Copy as overlay":
            return Device.mac ? .cut : .rare
        case "Adjust", "Filters", "Effects", "Mask", "Chroma Key", "Stabilize", "Motion blur", "Transition", "In / Out", "Composite",
             "Opacity", "Adjustment", "Overlay", "GIFs", "Color", "Background":
            return .look
        case "Transform", "Crop", "AutoZoom", "Track", "Fill", "Reset", "Aspect":
            return .frame
        case "Area":
            return Device.mac ? .frame : .other
        case "Text", "Edit", "Edit text", "Style", "Translate", "Presets", "Regenerate", "Import SRT", "Export",
             "Captions":
            return .text
        case "Volume", "Speech", "Autotune", "Remove silence", "Sound from video", "Fades", "Beats", "Audio", "Add sound", "Sound library", "Voiceover",
             "Auto Mix":
            return .sound
        default:
            return .other
        }
    }

    /// Mac (block 26): the name of the group's category button in the tool bar.
    var title: String {
        switch self {
        case .cut: return "Cut"
        case .text: return "Text & captions"
        case .frame: return "Frame"
        case .look: return "Look"
        case .sound: return "Sound"
        case .rare, .other: return "Other"
        }
    }

    /// Mac (block 26): the category button's icon.
    var icon: String {
        switch self {
        case .cut: return "scissors"
        case .text: return "text.bubble"
        case .frame: return "crop"
        case .look: return "paintpalette"
        case .sound: return "waveform"
        case .rare, .other: return "ellipsis.circle"
        }
    }

    /// Debug: `-macOpenCategory look` opens that category for screenshots (`scripts/mac-kritik.sh`).
    var key: String {
        switch self {
        case .cut: return "cut"
        case .text: return "text"
        case .frame: return "frame"
        case .look: return "look"
        case .sound: return "sound"
        case .rare, .other: return "other"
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
}

extension ContainerValues {
    @Entry var toolGroup: ToolGroup? = nil
}

extension View {
    /// Marks a tool that isn't a `ToolButton` (a menu) with its group.
    func toolGroup(_ label: String) -> some View { containerValue(\.toolGroup, ToolGroup.of(label)) }
}

/// Mac: one tool as a menu entry, for the menu bar's Clip menu (block 25a, K-1). Every tool in the bar carries one
/// (`ToolButton` by itself, menus with `.toolItem`), so the menu always lists exactly what the bar has.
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
        case ToolLabel.addSound: return "music.note"
        case ToolLabel.soundLibrary: return "music.note.list"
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

/// Mac: a tool (or a submenu of its entries) in the Clip menu.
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

/// Mac: tools sorted into the bar's groups, a divider between groups (the Clip menu).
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

/// The row of tools. Grouped (Mac, block 26): sorted by group. Cutting (the everyday tools) stays in the row; every
/// other group is one category button in its color, and its tools open in a small panel above the bar when the
/// pointer is over it (or on a click). A group with a single tool shows that tool, a category for one tool is only
/// a detour. If even that doesn't fit `room` (Largest size on a small screen), cutting folds into a category too.
/// The full list goes up as `ToolItemsKey` (the Clip menu). iPhone and iPad grouped: every tool in the row, sorted
/// by group, each group in its own order. Not grouped: the plain row, as written (the voiceover, slip and pick bars).
struct ToolRow<Content: View>: View {
    var grouped: Bool
    /// Mac: the width the row may take (code points), nil = as wide as it likes.
    var room: CGFloat? = nil
    /// Mac: what the tools are for (the selection), handed up with them.
    var key = ""
    @ViewBuilder var content: Content
    @Environment(\.mac) private var mac
    @State private var cats = ToolCategories()

    private var spacing: CGFloat { 4 }
    private var lineWidth: CGFloat { 1 + 2 * mac.pt(6) }

    var body: some View {
        if grouped {
            Group(subviews: content) { subs in
                let groups = Self.groups(subs)
                // iPhone and iPad: no categories, all the tools in the row (it scrolls)
                let plain = !Device.mac
                let foldCut = !plain && !fits(groups, foldCut: false)
                HStack(spacing: spacing) {
                    ForEach(Array(groups.enumerated()), id: \.element.group) { n, g in
                        // one faint line after cutting, the categories are buttons of their own
                        if !plain, n > 0, groups[n - 1].group == .cut, !foldCut { line }
                        // Disable / Enable (`other`) is always its own button, never a category (block 29)
                        if !plain, n > 0, g.group == .other { line }
                        if plain || g.tools.count == 1 || g.group == .other || (g.group == .cut && !foldCut) {
                            ForEach(g.tools) { $0 }
                        } else {
                            ToolCategory(group: g.group, tools: g.tools, state: cats)
                        }
                    }
                }
                .coordinateSpace(.named(ToolCategory.space))
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { cats.rowWidth = $0 }
                .preference(key: ToolItemsKey.self,
                            value: ToolList(key: key, items: subs.compactMap(\.containerValues.toolItem).sortedByGroup))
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

    /// The row fits `room`: cutting's tools one by one (or folded), one button for every other group.
    private func fits(_ groups: [ToolSet], foldCut: Bool) -> Bool {
        guard let room, room > 0 else { return true }
        var buttons = 0
        var cats = 0
        var hasLine = false
        for g in groups {
            // cutting tool by tool (unless folded), every other group is one button (its category or its one tool)
            if g.group == .cut && !foldCut { buttons += g.tools.count; hasLine = groups.count > 1 }
            else if g.group == .other { buttons += g.tools.count }
            else { buttons += 1 }
            if g.tools.count > 1 && g.group != .other && (g.group != .cut || foldCut) { cats += 1 }
        }
        let w = CGFloat(buttons) * mac.toolWidth + CGFloat(cats) * mac.categoryExtra + CGFloat(max(0, buttons - 1)) * spacing + (hasLine ? lineWidth + spacing : 0)
        return w <= room
    }

    struct ToolSet {
        let group: ToolGroup
        var tools: [Subview]
    }

    /// The tools by group, in the bar's order; each group keeps its tools' own order.
    static func groups(_ subs: SubviewsCollection) -> [ToolSet] {
        var out: [ToolSet] = []
        for s in subs {
            let g = s.containerValues.toolGroup ?? .other
            if let i = out.firstIndex(where: { $0.group == g }) { out[i].tools.append(s) } else { out.append(ToolSet(group: g, tools: [s])) }
        }
        return out.sorted { $0.group < $1.group }
    }
}

extension Array where Element == ToolItem {
    /// In the bar's order: by group, each group in its own order.
    var sortedByGroup: [ToolItem] {
        enumerated().sorted { a, b in
            a.element.group != b.element.group ? a.element.group < b.element.group : a.offset < b.offset
        }.map(\.element)
    }
}

/// Mac: which category of the tool bar is open, and the pointer's comings and goings that open and close it.
/// Open on hover after a short wait (0.25 s, passing over the bar doesn't flash panels), straight away on a click or when
/// another category is already open (like the menu bar); closed a moment after the pointer leaves both the button
/// and its panel, so a slightly crooked path up into the panel doesn't lose it.
@MainActor @Observable
final class ToolCategories {
    var open: ToolGroup?
    /// A menu inside the panel was clicked (Audio, Import SRT, Export): the pointer leaves the panel for the menu,
    /// so leaving doesn't close it until the pointer has been back.
    var holding = false
    /// The row's width, so a panel opens toward the middle of the bar.
    var rowWidth: CGFloat = 0
    @ObservationIgnored private var over: Set<String> = []
    @ObservationIgnored private var wait: Task<Void, Never>?
    @ObservationIgnored private var openedAt = Date.distantPast

    init() {
        #if DEBUG
        // screenshots: `-macOpenCategory look`
        if let k = UserDefaults.standard.string(forKey: "macOpenCategory") {
            open = [ToolGroup.cut, .text, .frame, .look, .sound, .other].first { $0.key == k }
        }
        #endif
    }

    func hover(_ g: ToolGroup, panel: Bool, _ inside: Bool) {
        let spot = "\(g.rawValue)\(panel ? "p" : "b")"
        wait?.cancel()
        if inside {
            over.insert(spot)
            holding = false
            guard open != g, !panel else { return }
            if open != nil { show(g); return }
            wait = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                self?.show(g)
            }
        } else {
            over.remove(spot)
            guard over.isEmpty, open != nil, !holding else { return }
            wait = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled, let self, self.over.isEmpty, !self.holding else { return }
                self.show(nil)
            }
        }
    }

    /// A click on the category: opens it. A click on the open one closes it, unless the pointer opened it just now
    /// (then the click was meant to open it, block 26 critic K-9).
    func click(_ g: ToolGroup) {
        wait?.cancel()
        if open == g, Date().timeIntervalSince(openedAt) > 0.6 { show(nil) } else if open != g { show(g) }
    }

    /// A tool in the panel is pressed: hold the panel while the press (or the menu it opens) goes on.
    func pressed() {
        wait?.cancel()
        holding = true
    }

    /// A tool in the panel was clicked: a plain tool closes the panel, a menu keeps it while the menu is open.
    func used(menu: Bool) {
        wait?.cancel()
        if menu {
            holding = true
        } else {
            // after the tool's own action
            Task { @MainActor [weak self] in self?.show(nil) }
        }
    }

    private func show(_ g: ToolGroup?) {
        holding = false
        openedAt = Date()
        withAnimation(.easeOut(duration: 0.14)) { open = g }
    }
}

/// Mac: one category of the tool bar (Text & captions, Frame, Look, Sound...): a button in the group's color, and
/// the group's tools in a rounded panel just above it while it is open. Lime when one of its tools is on.
struct ToolCategory: View {
    let group: ToolGroup
    let tools: [Subview]
    let state: ToolCategories
    @Environment(\.mac) private var mac
    @State private var midX: CGFloat = 0
    @State private var panelHeight: CGFloat = 0

    static let space = "toolRow"

    private var isOpen: Bool { state.open == group }
    private var items: [ToolItem] { tools.compactMap(\.containerValues.toolItem) }
    private var anyOn: Bool { items.contains(where: \.on) }
    private var color: Color { group.tint ?? .white }

    var body: some View {
        Button { state.click(group) } label: { label }
            .buttonStyle(.plain)
            .onHover { state.hover(group, panel: false, $0) }
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.space)).midX } action: { midX = $0 }
            .overlay(alignment: overlayAlignment) {
                if isOpen {
                    panel
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { panelHeight = $0 }
                        // the panel's bottom on the button's top, reaching a little down so the way up is unbroken
                        .offset(y: -panelHeight + mac.pt(4))
                        .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: panelAnchor)))
                }
            }
            .zIndex(isOpen ? 1 : 0)
            .hoverEffect(.highlight)
            .help(loc(group.title) + ": " + items.map { loc($0.label) }.joined(separator: ", "))
            .accessibilityLabel(loc(group.title))
            .accessibilityHint(items.map { loc($0.label) }.joined(separator: ", "))
    }

    /// The category: icon and name, on a soft pill of its color (lighter while open). Lime when a tool in it is on.
    private var label: some View {
        ToolLabel(icon: group.icon, label: group.title, tint: anyOn ? Theme.accent : color, shrink: 1)
            .overlay(alignment: .topTrailing) {
                // a small arrow: there is more behind this button
                Image(systemName: "chevron.up")
                    .font(.system(size: mac.pt(9), weight: .heavy))
                    .foregroundStyle((anyOn ? Theme.accent : color).opacity(isOpen ? 1 : 0.8))
                    .padding(.top, mac.pt(4))
                    .padding(.trailing, mac.pt(7))
            }
            // a little wider than a tool: room for a two-word name, and it reads as a button of its own
            .padding(.horizontal, mac.categoryExtra / 2)
            .background {
                RoundedRectangle(cornerRadius: mac.pt(10), style: .continuous)
                    .fill(color.opacity(isOpen ? 0.22 : 0.09))
            }
    }

    /// Left half of the row: the panel grows to the right of the button, right half to the left, so it stays over
    /// the bar's middle and never runs out of the window.
    private var leftHalf: Bool { state.rowWidth <= 0 || midX < state.rowWidth / 2 }
    private var overlayAlignment: Alignment { leftHalf ? .topLeading : .topTrailing }
    private var panelAnchor: UnitPoint { leftHalf ? .bottomLeading : .bottomTrailing }

    private var panel: some View {
        HStack(spacing: 4) {
            ForEach(tools) { tool in
                let menu = !(tool.containerValues.toolItem?.children.isEmpty ?? true)
                // on press already (a menu opens on press and takes the pointer away), then on release
                tool.simultaneousGesture(DragGesture(minimumDistance: 0)
                    .onChanged { _ in state.pressed() }
                    .onEnded { _ in state.used(menu: menu) })
            }
        }
        .padding(.horizontal, mac.toolPanelPadding)
        .padding(.vertical, mac.pt(6))
        .background {
            RoundedRectangle(cornerRadius: mac.toolPanelRadius, style: .continuous)
                .fill(Theme.panel2)
                .overlay {
                    RoundedRectangle(cornerRadius: mac.toolPanelRadius, style: .continuous)
                        .strokeBorder(color.opacity(0.7), lineWidth: 1.5)
                }
                .shadow(color: .black.opacity(0.45), radius: mac.pt(14), y: mac.pt(4))
        }
        .fixedSize()
        .offset(x: leftHalf ? -mac.toolPanelPadding : mac.toolPanelPadding)
        .onHover { state.hover(group, panel: true, $0) }
    }
}
