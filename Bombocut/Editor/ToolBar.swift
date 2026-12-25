import SwiftUI

/// Where the bottom bar was scrolled to, so the same thing can be done to one clip after another (Krystof 2026-12-25:
/// "aby si appka pamatovala kdes skončil třeba na 15s po dokliknutí mimo"). Every kind of thing has tools of its own,
/// so each has a place of its own. While something is selected its place holds, and for `keeps` seconds after that.
@MainActor
final class ToolBarMemory {
    static let keeps: TimeInterval = 15

    private struct Spot {
        var x: CGFloat
        /// When the last thing of this kind stopped being selected (nil: one is).
        var left: Date?
    }
    private var spots: [String: Spot] = [:]
    private var kind: String?
    /// Only the tests change it.
    var now: () -> Date = { Date() }

    /// Where the bar for this kind of thing starts.
    func start(_ kind: String) -> CGFloat { fresh(kind)?.x ?? 0 }

    private func fresh(_ kind: String) -> Spot? {
        guard let s = spots[kind] else { return nil }
        if let left = s.left, now().timeIntervalSince(left) > Self.keeps { return nil }
        return s
    }

    /// The bar was scrolled.
    func scrolled(_ kind: String, to x: CGFloat) {
        spots[kind] = Spot(x: max(0, x), left: kind == self.kind ? nil : spots[kind]?.left)
    }

    /// Another kind of thing is selected now. (Slip, picking and the voiceover have small bars of their own, the
    /// thing they are for stays selected under them.)
    func selected(_ kind: String) {
        guard kind != self.kind else { return }
        if let old = self.kind { spots[old]?.left = now() }
        self.kind = kind
        spots[kind] = fresh(kind).map { Spot(x: $0.x, left: nil) }
    }
}

/// The bottom bar's measures (Krystof 2026-12-25: little gray around Split and the bin, "ať je víc místa uprostřed").
enum ToolBarSize {
    static let height: CGFloat = 76
    static let tool = CGSize(width: 66, height: 60)
    /// The pinned Split, and the gap left of it.
    static let pinned: CGFloat = 48
    static let pinnedEdge: CGFloat = 6
    /// The soft edge the tools go under, on both sides.
    static let fade: CGFloat = 12
    /// Behind a tool that is on, its icon and its word.
    static let plate = CGSize(width: 60, height: 54)
    /// The NEW label over a tool that is on.
    static let newOverPlate: CGFloat = -7

    /// Where the plate starts: in the middle, or a little lower under a NEW label.
    static func plateTop(new: Bool) -> CGFloat { new ? 7 : (tool.height - plate.height) / 2 }
}

extension EnvironmentValues {
    /// The tool that stays on the bar's left end: narrower than the others.
    @Entry var toolPinned = false
}

extension ContainerValues {
    @Entry var toolGroup: ToolGroup? = nil
    /// The tool's English label.
    @Entry var toolLabel: String? = nil
}

extension View {
    /// Marks a tool that isn't a `ToolButton` (a menu) with its label and group.
    func toolGroup(_ label: String) -> some View {
        containerValue(\.toolGroup, ToolGroup.of(label)).containerValue(\.toolLabel, label)
    }
}

/// The bottom bar's tools. Grouped: sorted by group, each group keeps its own order, with `lines` a faint line between
/// groups (Mac). Not grouped: the plain row, as written (the voiceover, slip and pick bars).
struct ToolRow<Content: View>: View {
    /// What the bar is for: its place is kept under this name (nil: not kept).
    var kind: String?
    var memory: ToolBarMemory
    var grouped: Bool
    var lines: Bool = true
    /// The tool that stays on the left while the others go under it (Split of whatever is selected).
    var pinned: String?
    @ViewBuilder var content: Content

    /// Before the first tool.
    private static var edge: CGFloat { 10 }
    private static var gap: CGFloat { 4 }

    var body: some View {
        if grouped {
            Group(subviews: content) { subs in
                let pin = pinned.flatMap { p in subs.first { $0.containerValues.toolLabel == p } }
                let items = Self.items(subs.filter { $0.id != pin?.id }, lines: lines)
                HStack(spacing: 0) {
                    if let pin { pin.environment(\.toolPinned, true).padding(.leading, ToolBarSize.pinnedEdge) }
                    ToolStrip(kind: kind, memory: memory, lead: pin == nil ? Self.edge : Self.gap, under: pin != nil) {
                        HStack(spacing: Self.gap) {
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
                }
            }
        } else {
            ToolStrip(kind: kind, memory: memory, lead: Self.edge, under: false) {
                HStack(spacing: Self.gap) { content }
            }
        }
    }

    private struct Item: Identifiable {
        let view: Subview
        let lineBefore: Bool
        var id: Subview.ID { view.id }
    }

    private static func items(_ subs: [Subview], lines: Bool) -> [Item] {
        let sorted = ToolGroup.sorted(subs) { $0.containerValues.toolGroup ?? .other }
        var out: [Item] = []
        var last: ToolGroup?
        for s in sorted {
            let g = s.containerValues.toolGroup ?? .other
            out.append(Item(view: s, lineBefore: lines && last != nil && last != g))
            last = g
        }
        return out
    }
}

/// The part of the bar that scrolls. It opens where the bar for this kind of thing was left.
private struct ToolStrip<Content: View>: View {
    let kind: String?
    let memory: ToolBarMemory
    let lead: CGFloat
    /// A pinned tool stands left of it: what is scrolled under that one fades out.
    let under: Bool
    @ViewBuilder let content: Content
    @State private var position: ScrollPosition
    @State private var scrolled = false

    init(kind: String?, memory: ToolBarMemory, lead: CGFloat, under: Bool, @ViewBuilder content: () -> Content) {
        self.kind = kind
        self.memory = memory
        self.lead = lead
        self.under = under
        self.content = content()
        _position = State(initialValue: ScrollPosition(x: kind.map { memory.start($0) } ?? 0))
    }

    var body: some View {
        ScrollViewReader { scroller in
            ScrollView(.horizontal, showsIndicators: false) {
                content.padding(.leading, lead).padding(.trailing, 10)
                    // as high as the bar: a NEW label may stand a little over its tool
                    .frame(height: ToolBarSize.height)
            }
            .scrollPosition($position)
            .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.x + $0.contentInsets.leading }) { _, x in
                if let kind { memory.scrolled(kind, to: x) }
                if scrolled != (x > 3) { scrolled = x > 3 }
            }
            // the Helper points at a tool further along the bar: the bar scrolls to it
            .onReceive(HelperRouter.shared.reveals) { id in
                guard id.hasPrefix("tool.") else { return }
                withAnimation(.snappy(duration: 0.4)) { scroller.scrollTo(id, anchor: .center) }
            }
        }
        // only once something is under it: the first tool isn't dimmed for nothing
        .overlay(alignment: .leading) {
            if under {
                LinearGradient(colors: [Theme.panel, Theme.panel.opacity(0)], startPoint: .leading, endPoint: .trailing)
                    .frame(width: ToolBarSize.fade)
                .opacity(scrolled ? 1 : 0)
                .animation(.easeOut(duration: 0.12), value: scrolled)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }
}
