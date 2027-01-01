import SwiftUI

/// One big two-sided switch (only one side can be on): a lighter grey pill slides to the picked side, the other
/// side is dimmed. Kept quiet on purpose (no lime): it is a setting, not the panel's main action. Tap a side to
/// pick it (no drag: it often sits in a ScrollView).
struct TwoSideToggle: View {
    let left: (title: String, icon: String)
    let right: (title: String, icon: String)
    @Binding var leftOn: Bool

    var body: some View {
        SidesToggle(sides: [left, right], picked: leftOn ? 0 : 1) { leftOn = $0 == 0 }
    }
}

/// The same switch with any number of sides (an empty icon: only the title).
struct SidesToggle: View {
    let sides: [(title: String, icon: String)]
    let picked: Int
    /// The sides with the NEW label (`WhatsNew`).
    var new: Set<Int> = []
    let pick: (Int) -> Void
    private let inset: CGFloat = 4
    private let height: CGFloat = 42

    var body: some View {
        GeometryReader { g in
            let one: CGFloat = (g.size.width - inset * 2) / CGFloat(max(sides.count, 1))
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 11)
                    .fill(Color.white.opacity(0.16))
                    .frame(width: one, height: height)
                    .offset(x: one * CGFloat(picked))
                HStack(spacing: 0) {
                    ForEach(sides.indices, id: \.self) { i in
                        side(sides[i], on: i == picked, new: new.contains(i), width: one) { pick(i) }
                    }
                }
            }
            .padding(inset)
        }
        .frame(height: height + inset * 2)
        .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 15))
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: picked)
        .sensoryFeedback(.selection, trigger: picked)
    }

    private func side(_ s: (title: String, icon: String), on: Bool, new: Bool, width: CGFloat,
                      _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if s.icon.isEmpty { Text(loc(s.title)) } else { Label(loc(s.title), systemImage: s.icon) }
            }
                .font(.subheadline.weight(.bold))
                .foregroundStyle(on ? Color.white : Color.white.opacity(0.4))
                .lineLimit(1).minimumScaleFactor(0.7)
                .padding(.horizontal, 6)
                .frame(width: width, height: height)
                .contentShape(Rectangle())
                .newInCorner(new, x: -2)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(NewLabel.spoken(s.title, new: new))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A sideways number wheel: the numbers slide under a lime mark in the middle, the one there is picked
/// (a tick for each number passed). Tap a number to roll to it. The value is applied once the wheel rests,
/// so a fast spin is one change, not twenty; with `live`, every number passed shows right away too (the
/// preview follows the finger) and `set` still comes once, when it rests.
struct NumberWheel: View {
    let values: [Int]
    let value: Int
    var live: ((Int) -> Void)? = nil
    /// How a number reads on the wheel (Remove silence: hundredths of a second as "0.4"); plain digits by default.
    var text: ((Int) -> String)? = nil
    /// Width of one number (wider for decimals).
    var itemW: CGFloat = 48
    let set: (Int) -> Void

    @State private var shown: Int?
    /// Live changes shown but not set yet.
    @State private var dirty = false
    private let height: CGFloat = 50

    var body: some View {
        GeometryReader { g in
            let side: CGFloat = max(0, (g.size.width - itemW) / 2)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 0) {
                    ForEach(values, id: \.self) { v in number(v) }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, side, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $shown, anchor: .center)
            .background {
                RoundedRectangle(cornerRadius: 11).fill(Theme.accent)
                    .frame(width: itemW - 4, height: height - 8)
            }
            .mask {
                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.18),
                                       .init(color: .black, location: 0.82), .init(color: .clear, location: 1)],
                               startPoint: .leading, endPoint: .trailing)
            }
        }
        .frame(height: height)
        .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 15))
        .onAppear { shown = nearest(value) }
        .onChange(of: value) { if shown != nearest(value) { shown = nearest(value) } }
        .sensoryFeedback(.selection, trigger: shown)
        .task(id: shown) {
            guard let s = shown else { return }
            if let live {
                if s != nearest(value) { live(s); dirty = true }
                guard dirty else { return }
            } else if s == nearest(value) {
                return
            }
            try? await Task.sleep(for: .milliseconds(350))
            if Task.isCancelled { return }
            dirty = false
            set(s)
        }
        .onDisappear {
            // closed before the wheel came to rest: keep what it shows
            if dirty, let s = shown { dirty = false; set(s) }
        }
    }

    private func number(_ v: Int) -> some View {
        let on = v == shown
        return Text(verbatim: text?(v) ?? "\(v)")
            .font(.title3.weight(.heavy).monospacedDigit())
            .lineLimit(1).minimumScaleFactor(0.6)
            .foregroundStyle(on ? Color.black : Color.white)
            .frame(width: itemW, height: height)
            .contentShape(Rectangle())
            .onTapGesture { withAnimation(.snappy) { shown = v } }
            .visualEffect { content, proxy in
                let w: CGFloat = proxy.bounds(of: .scrollView)?.width ?? 1
                let mid: CGFloat = proxy.frame(in: .scrollView).midX
                let d: CGFloat = min(1, abs(mid - w / 2) / max(w / 2, 1))
                return content.scaleEffect(1 - d * 0.3)
            }
    }

    private func nearest(_ v: Int) -> Int { values.min { abs($0 - v) < abs($1 - v) } ?? v }
}
