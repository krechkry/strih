import SwiftUI
@testable import Bombocut

/// A value with its name, a slider and a number that can be typed. A double click on the slider puts it back.
struct Dial: View {
    let title: String
    let value: Double
    let range: ClosedRange<Double>
    var zero: Double?
    /// How the number reads: 0.5 as 50, with "%" after it.
    var times = 100.0, unit = "", digits = 0
    let live: (Double) -> Void
    let done: () -> Void
    @State private var text = ""
    @State private var now: Double?
    @FocusState private var typing: Bool

    private func shown(_ v: Double) -> String {
        let r = pow(10, Double(digits)), x = (v * times * r).rounded() / r
        return String(format: "%.\(digits)f", locale: Locale(identifier: Tongue.czech ? "cs" : "en"), x == 0 ? 0 : x)
    }
    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 12.5)).foregroundStyle(Ink.soft).lineLimit(1).minimumScaleFactor(0.85).frame(width: 84, alignment: .leading)
            Slide(value: Binding { now ?? value } set: { v in now = v; live(v) }, range: range, zero: zero) { now = nil; done() }.accessibilityLabel(title)
            HStack(spacing: 1) {
                TextField("", text: $text).textFieldStyle(.plain).multilineTextAlignment(.trailing).font(.system(size: 12).monospacedDigit()).focused($typing)
                    .onSubmit { commit(); typing = false }.onExitCommand { typing = false }.onChange(of: typing) { _, on in if on { text = shown(value) } else { text = shown(now ?? value) } }
                    .accessibilityLabel(title)
                if !unit.isEmpty { Text(unit).font(.system(size: 11)).foregroundStyle(Ink.faint) }
            }
            .padding(.horizontal, 5).frame(width: 50, height: 22).background(RoundedRectangle(cornerRadius: 5).fill(typing ? Ink.control : .clear)).overlay(RoundedRectangle(cornerRadius: 5).stroke(typing ? Ink.pick : Ink.line))
        }
        .frame(height: 26)
        .onAppear { text = shown(value) }
        .onChange(of: value) { _, v in if !typing { text = shown(v) } }
        .onChange(of: now) { _, v in if let v, !typing { text = shown(v) } }
    }
    private func commit() {
        guard let v = Double(text.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: CharacterSet(charactersIn: " %"))) else { return text = shown(value) }
        live(range.clamp(v / times))
        done()
    }
}

/// A part of a panel with a name, open or closed.
struct Fold<Content: View>: View {
    let title: String
    var changed = false
    @State var open = true
    var reset: (() -> Void)?
    /// It can go away as a whole (an effect, a transition).
    var remove: (() -> Void)?
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Button { withAnimation(.easeOut(duration: 0.12)) { open.toggle() } } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).rotationEffect(.degrees(open ? 90 : 0)).foregroundStyle(Ink.faint)
                        Text(title).font(.system(size: 13, weight: .semibold))
                        if changed { Circle().fill(Ink.pick).frame(width: 5, height: 5) }
                        Spacer(minLength: 0)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                if changed, let reset { Button { reset() } label: { Image(systemName: "arrow.counterclockwise").font(.system(size: 11)) }.buttonStyle(Plain(bare: true)).help(L("Back to how it was", "Vrátit na původní")).accessibilityLabel(L("Reset", "Vrátit") + " " + title) }
                if let remove { Button { remove() } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .medium)) }.buttonStyle(Plain(bare: true)).help(L("Take away", "Odebrat")).accessibilityLabel(L("Take away", "Odebrat") + " " + title) }
            }.frame(height: 26)
            if open { content }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1) }
    }
}

struct SwitchRow: View {
    let title: String, on: Bool
    var note: String?
    let set: (Bool) -> Void
    var body: some View {
        Button { set(!on) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 12.5)).foregroundStyle(Ink.text)
                    if let note { Text(note).font(.system(size: 11)).foregroundStyle(Ink.faint).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true) }
                }
                Spacer(minLength: 8)
                Knob(on: on)
            }.frame(minHeight: 26).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(title).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A color: the usual ones at hand, any other one behind the last dot.
struct ColorRow: View {
    let title: String, color: RGBA
    let live: (RGBA) -> Void
    let done: () -> Void
    @State private var wait: Task<Void, Never>?
    private static let some: [RGBA] = [.white, .black, .lime, .subtitleYellow, .vibrantRed]
    var body: some View {
        HStack(spacing: 5) {
            Text(title).font(.system(size: 12.5)).foregroundStyle(Ink.soft).lineLimit(1).minimumScaleFactor(0.85).frame(width: 84, alignment: .leading)
            ForEach(Self.some, id: \.self) { c in
                Button { live(c); done() } label: {
                    Circle().fill(c.color).frame(width: 17, height: 17).overlay(Circle().stroke(Ink.line, lineWidth: 1))
                        .padding(2).overlay(Circle().stroke(c.near(color) ? Ink.pick : .clear, lineWidth: 1.5))
                }.buttonStyle(.plain).accessibilityLabel(title)
            }
            Spacer(minLength: 0)
            ColorPicker("", selection: Binding { color.color } set: { c in
                live(RGBA(c))
                wait?.cancel()
                wait = Task { try? await Task.sleep(for: .milliseconds(500)); if !Task.isCancelled { done() } }
            }, supportsOpacity: false).labelsHidden().controlSize(.small).fixedSize().accessibilityLabel(L("Another color", "Jiná barva"))
        }.frame(height: 26)
    }
}

extension RGBA {
    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: a) }
    init(_ c: Color) {
        let n = NSColor(c).usingColorSpace(.sRGB) ?? .white
        self.init(r: n.redComponent, g: n.greenComponent, b: n.blueComponent)
    }
}

/// The label of a menu: what is picked and a sign that there is more.
struct Pull: View {
    let text: String
    var body: some View { HStack(spacing: 7) { Text(text); Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(Ink.faint) } }
}

/// A menu that shows what is picked.
struct PickRow<T: Hashable>: View {
    let title: String, value: T
    let all: [(T, String)]
    let set: (T) -> Void
    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 12.5)).foregroundStyle(Ink.soft).frame(width: 84, alignment: .leading)
            Menu { ForEach(all, id: \.0) { v, n in Button(n) { set(v) } } } label: { Pull(text: all.first { $0.0 == value }?.1 ?? "") }.menuStyle(.button).buttonStyle(Plain()).fixedSize()
            Spacer(minLength: 0)
        }.frame(height: 28)
    }
}
