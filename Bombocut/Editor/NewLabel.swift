import SwiftUI

/// The lime NEW on a new feature (`WhatsNew` says which). Only the word: no star, crown or lock, it must not look like
/// something to pay for (Krystof 2026-12-24).
struct NewLabel: View {
    var body: some View {
        Text(loc("NEW"))
            .font(.system(size: 8)).fontWeight(.heavy)
            .foregroundStyle(.black)
            .lineLimit(1).fixedSize()
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(Theme.accent, in: Capsule())
            .allowsHitTesting(false)
            // a word, not letters one by one
            .accessibilityLabel(loc("NEW").lowercased())
    }

    /// What VoiceOver says for a button that can carry the label.
    static func spoken(_ title: String, new: Bool) -> String {
        loc(title) + (new ? ", " + loc("NEW").lowercased() : "")
    }
}

extension View {
    /// The label over the top right corner of a small button in a panel, so the button stays as wide as it was.
    func newInCorner(_ new: Bool, x: CGFloat = 4) -> some View {
        overlay(alignment: .topTrailing) { if new { NewLabel().offset(x: x, y: -7) } }
    }
}

/// What a view asks about the labels: none in Bombo's practice project and none while a guide runs.
@MainActor
struct NewLabels: DynamicProperty {
    @ObservedObject private var news = WhatsNew.shared
    @ObservedObject private var guide = HelperLock.shared
    @Environment(\.helperPractice) private var practice

    nonisolated init() {}

    func shows(_ thing: NewThing) -> Bool { Self.shows(thing, showing: news.showing, practice: practice, guide: guide.on) }

    func tapped(_ thing: NewThing) { if !practice { news.tapped(thing) } }

    static func shows(_ thing: NewThing, showing: Set<NewThing>, practice: Bool, guide: Bool) -> Bool {
        !practice && !guide && showing.contains(thing)
    }
}

/// Where a tool with the label is in the bottom bar.
struct NewToolSpot: Equatable {
    enum Side { case left, inView, right }
    let tool: String
    let side: Side

    /// `seen`: the part of the bar on screen, measured from the tool's left edge. A tool half under the edge isn't in
    /// view yet.
    static func side(width: CGFloat, seen: ClosedRange<CGFloat>) -> Side {
        if seen.upperBound < width + 8 { return .right }
        return seen.lowerBound > width * 0.6 ? .left : .inView
    }

    /// The tool the arrow on the right edge goes to: the nearest one further right. None when a new one is in view.
    static func arrow(_ spots: [NewToolSpot]) -> String? {
        if spots.contains(where: { $0.side == .inView }) { return nil }
        return spots.first { $0.side == .right }?.tool
    }
}

/// The new tools of the bar in their order.
struct NewToolSpots: PreferenceKey {
    static let defaultValue: [NewToolSpot] = []
    static func reduce(value: inout [NewToolSpot], nextValue: () -> [NewToolSpot]) { value += nextValue() }
}

/// The label at the top right of a tool's icon, which stays as it was. It also tells the bar where the tool is.
struct NewToolMark: View {
    let tool: String
    /// Higher up over a tool that is on, so it stays off its plate.
    var top: CGFloat = 1

    var body: some View {
        GeometryReader { g in
            let seen = g.bounds(of: .scrollView(axis: .horizontal)) ?? CGRect(origin: .zero, size: CGSize(width: 1000, height: 1))
            NewLabel()
                .offset(x: 39, y: top)
                .preference(key: NewToolSpots.self,
                            value: [NewToolSpot(tool: tool, side: NewToolSpot.side(width: g.size.width, seen: seen.minX...seen.maxX))])
        }
        .allowsHitTesting(false)
    }
}

/// On the right edge of the bar when a new tool is further along it: a tap goes there.
struct NewToolArrow: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Text(loc("NEW")).font(.system(size: 9)).fontWeight(.heavy).lineLimit(1).fixedSize()
                Image(systemName: "chevron.right").font(.system(size: 8, weight: .black))
            }
            .foregroundStyle(.black)
            .padding(.leading, 7).padding(.trailing, 6).padding(.vertical, 4)
            .background(Theme.accent, in: Capsule())
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(loc("Show what's new"))
    }
}
