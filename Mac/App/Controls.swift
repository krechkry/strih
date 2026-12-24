import SwiftUI
@testable import Bombocut

/// A value with its name, a slider and a number that can be typed. A double click on the slider puts it back.
struct Dial: View {
    let title: String
    let value: Double
    let range: ClosedRange<Double>
    var zero: Double?
    /// Where a double click takes it, when that isn't `zero`.
    var usual: Double?
    /// How the number reads: 0.5 as 50, with "%" after it.
    var times = 100.0, unit = "", digits = 0
    /// What it says instead of the number when that is 0.
    var atZero: String?
    /// More things are selected and each has another value: it says so instead of showing the first one.
    var mixed = false
    /// The slider changes each by the same (0 is as they are). What is written is for all of them, it goes here.
    var written: ((Double) -> Void)?
    /// Where the values lie along the slider, 0 to 1, when they aren't spread evenly.
    var scale: DialScale?
    let live: (Double) -> Void
    let done: () -> Void
    @State private var text = ""
    @State private var now: Double?
    /// The number as it was before somebody wrote into it. nil: nobody writes.
    @State private var was: String?
    @State private var id = UUID()
    @FocusState private var typing: Bool
    @Environment(\.nameWidth) private var wide

    private func place(_ v: Double) -> Double { scale.map { $0.place(v) } ?? v }
    private func shown(_ v: Double) -> String {
        let r = pow(10, Double(digits)), x = (v * times * r).rounded() / r
        return String(format: "%.\(digits)f", locale: Locale(identifier: Tongue.czech ? "cs" : "en"), x == 0 ? 0 : x)
    }
    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 12.5)).foregroundStyle(Ink.soft).lineLimit(1).minimumScaleFactor(0.85).frame(width: wide, alignment: .leading)
            Slide(value: Binding { place(now ?? value) } set: { v in let v = scale.map { $0.value(v) } ?? v; now = v; live(v) }, range: scale == nil ? range : 0...1, zero: zero.map(place), usual: usual.map(place)) { now = nil; done() }.accessibilityLabel(title)
            let differs = mixed && now == nil && !typing, says = differs ? L("mixed", "různé") : typing || abs(now ?? value) > 0.0001 ? nil : atZero
            HStack(spacing: 1) {
                TextField("", text: $text).textFieldStyle(.plain).multilineTextAlignment(.trailing).font(.system(size: 12).monospacedDigit()).focused($typing)
                    .onSubmit { keep(); typing = false }.onExitCommand { was = nil; typing = false }.onChange(of: typing) { _, on in on ? begin() : end() }
                    .opacity(says == nil ? 1 : 0).overlay(alignment: .center) { if let says { Text(says).font(.system(size: 11.5)).foregroundStyle(Ink.soft).lineLimit(1).minimumScaleFactor(0.7).allowsHitTesting(false) } }
                    .accessibilityLabel(title).accessibilityValue(says ?? text)
                if !unit.isEmpty, says == nil { Text(unit).font(.system(size: 11)).foregroundStyle(Ink.faint) }
            }
            .padding(.horizontal, 5).frame(width: 50, height: 22).background(RoundedRectangle(cornerRadius: 5).fill(typing ? Ink.control : .clear)).overlay(RoundedRectangle(cornerRadius: 5).stroke(typing ? Ink.pick : Ink.line))
            // (the unit and the edge of the box belong to the number too)
            .contentShape(Rectangle()).onTapGesture { typing = true }
        }
        .frame(height: 26)
        .onAppear { text = shown(value) }
        .onChange(of: value) { _, v in if !typing { text = shown(v) } }
        .onChange(of: now) { _, v in if let v, !typing { text = (written != nil && v * times > 0.5 ? "+" : "") + shown(v) } }
    }
    // A written number counts however the field is left: Enter, Tab or a click anywhere. Only Esc gives it up.
    private func begin() {
        text = mixed ? "" : shown(value)
        was = text
        Keys.writing = .init(id: id, leaves: true) { keep() }
        Keys.pickNumber()
    }
    private func end() {
        keep()
        Keys.wrote(id)
        was = nil
        text = shown(now ?? value)
    }
    private func keep() {
        guard let before = was, before != text else { return }
        was = text
        commit()
    }
    private func commit() {
        guard let v = Double(text.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: CharacterSet(charactersIn: " %"))) else { return text = shown(value) }
        if let written { written(v / times) } else { live(range.clamp(v / times)) }
        done()
    }
}

struct DialScale {
    let place: (Double) -> Double, value: (Double) -> Double
    /// Only these, as far from each other.
    static func steps(_ all: [Double]) -> DialScale {
        let last = Double(max(1, all.count - 1))
        return DialScale(place: { v in Double(all.indices.min { abs(all[$0] - v) < abs(all[$1] - v) } ?? 0) / last }, value: { p in all[min(max(Int((p * last).rounded()), 0), all.count - 1)] })
    }
    /// How fast: a third of the way is slower than filmed, the rest up to a hundred times faster. It stops at the speeds
    /// people say (the iPhone's slider is the same).
    private static func fast(_ v: Double) -> Double {
        let v = min(max(v, 0.1), 100)
        if v >= 1 { return 1 / 3 + log10(v) / 3 }
        return (1 - pow(-log10(v), 0.5)) / 3
    }
    static let speed = DialScale(place: { fast($0) }, value: { p in
        let p = min(max(p, 0), 1), l = p >= 1 / 3 ? p * 3 - 1 : -pow(1 - p * 3, 2), v = pow(10, l)
        if let t = [0.1, 0.25, 0.5, 1, 2, 4, 10, 25, 100].first(where: { abs(fast($0) - p) < 0.0125 }) { return t }
        return v >= 10 ? v.rounded() : (v * 100).rounded() / 100
    })
    static let stack = DialScale(place: { v in (log10(min(max(v, 0.05), 15)) - log10(0.05)) / (log10(15) - log10(0.05)) }, value: { p in
        let l = log10(0.05) + min(max(p, 0), 1) * (log10(15) - log10(0.05)), v = pow(10, l)
        if let t = [0.1, 0.25, 0.5, 1, 1.5, 2, 4, 10].first(where: { abs(log10($0) - l) < 0.025 }) { return t }
        return v >= 10 ? v.rounded() : (v * 100).rounded() / 100
    })
}

/// A length in seconds to write, without a slider.
struct SecondsRow: View {
    let title: String, value: Double
    var note: String?
    let set: (Double) -> Void
    @State private var text = ""
    @State private var was: String?
    @State private var id = UUID()
    @FocusState private var typing: Bool
    private func shown(_ v: Double) -> String { String(format: "%.2f", locale: Locale(identifier: Tongue.czech ? "cs" : "en"), v) }
    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 12.5)).foregroundStyle(Ink.soft).frame(width: 84, alignment: .leading)
            HStack(spacing: 1) {
                TextField("", text: $text).textFieldStyle(.plain).multilineTextAlignment(.trailing).font(.system(size: 12).monospacedDigit()).focused($typing).accessibilityLabel(title)
                    .onSubmit { keep(); typing = false }.onExitCommand { was = nil; typing = false }.onChange(of: typing) { _, on in on ? begin() : end() }
                Text("s").font(.system(size: 11)).foregroundStyle(Ink.faint)
            }.padding(.horizontal, 6).frame(width: 66, height: 22).background(RoundedRectangle(cornerRadius: 5).fill(typing ? Ink.control : .clear)).overlay(RoundedRectangle(cornerRadius: 5).stroke(typing ? Ink.pick : Ink.line))
                .contentShape(Rectangle()).onTapGesture { typing = true }
            if let note { Text(note).font(.small).foregroundStyle(Ink.soft).lineLimit(2).fixedSize(horizontal: false, vertical: true) }
            Spacer(minLength: 0)
        }.frame(minHeight: 26)
        .onAppear { text = shown(value) }.onChange(of: value) { _, v in if !typing { text = shown(v) } }
    }
    private func begin() { text = shown(value); was = text; Keys.writing = .init(id: id, leaves: true) { keep() }; Keys.pickNumber() }
    private func end() { keep(); Keys.wrote(id); was = nil; text = shown(value) }
    private func keep() {
        guard let before = was, before != text else { return }
        was = text
        if let v = TypedLength.read(text, now: value, frame: 1.0 / 30), v > 0.01 { set(v) } else { text = shown(value) }
    }
}

/// A part of a panel with a name, open or closed. The place of a tool carries its name and icon, opens when the tool is
/// pressed in the bar and stays as the person left it.
struct Fold<Content: View>: View {
    var title = ""
    var tool: Tool?
    var changed = false
    @State var open = true
    var reset: (() -> Void)?
    /// It can go away as a whole (an effect, a transition).
    var remove: (() -> Void)?
    /// The only section of its tab: always open.
    var fixed = false
    /// How many of the selected things have it, when not all do.
    var some: String?
    @ViewBuilder let content: Content
    @Environment(\.aim) private var aim
    @Environment(\.reveal) private var reveal
    @Environment(\.shut) private var shut

    private func flip(_ v: Bool) {
        withAnimation(.easeOut(duration: 0.12)) { open = v }
        if let tool { UserDefaults.standard.set(v, forKey: "macFold." + tool.rawValue) }
    }
    var body: some View {
        let name = tool?.name ?? title, open = open || fixed
        let all = VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Button { if !fixed { flip(!open); if !open, let tool { reveal?(tool) } } } label: {
                    HStack(spacing: 6) {
                        if !fixed { Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).rotationEffect(.degrees(open ? 90 : 0)).foregroundStyle(Ink.faint) }
                        if let tool { ToolIcon(tool: tool, size: 12).foregroundStyle(tool.group.tint).frame(width: 20) }
                        Text(name).font(.system(size: 13, weight: .semibold))
                        if changed { Circle().fill(Ink.pick).frame(width: 5, height: 5) }
                        if let some { Text(some).font(.system(size: 11)).foregroundStyle(Ink.soft).lineLimit(1) }
                        Spacer(minLength: 0)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(name)
                if changed, let reset { Button { reset() } label: { Image(systemName: "arrow.counterclockwise").font(.system(size: 11)) }.buttonStyle(Plain(bare: true)).help(L("Reset to the original", "Vrátit na původní")).accessibilityLabel(L("Reset", "Vrátit") + " " + name) }
                // (a cross takes the thing off the clip. What was only opened is closed by a word.)
                if let remove {
                    let what = L("Remove", "Odebrat")
                    Button { remove() } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .medium)) }.buttonStyle(Plain(bare: true)).help(what).accessibilityLabel(what + " " + name)
                } else if let shut { Button(loc("Done")) { shut() }.buttonStyle(Plain(bare: true)).help(L("Closes it, what you set stays.", "Zavře to, co nastavíš, zůstane.")).accessibilityLabel(L("Close", "Zavřít") + " " + name) }
            }.frame(height: 26)
            if open { content.environment(\.picked) { if let tool { reveal?(tool) } } }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1) }
        if let tool {
            all.place(tool, round: 0)
                .onAppear { if let was = UserDefaults.standard.object(forKey: "macFold." + tool.rawValue) as? Bool { self.open = was } }
                .onChange(of: aim, initial: true) { _, a in if a?.tool == tool, !self.open { flip(true) } }
        } else { all }
    }
}

/// "on 1 of 3" beside the name of a section that not all of the selected things have.
func onSome(_ n: Int, of all: Int) -> String? {
    n == 0 || n == all ? nil : L("on \(n) of \(all)", "jen na " + Tongue.count(n, ("", ""), ("klipu", "klipech", "klipech")))
}

/// A section opened by its name comes into view with all that is in it.
extension EnvironmentValues { @Entry var reveal: ((Tool) -> Void)? = nil
    /// A section that was only opened, closes again by its cross.
    @Entry var shut: (() -> Void)? = nil
    /// Somebody chose one of a few ways: a section can get longer by that and has to be seen whole again.
    @Entry var picked: (() -> Void)? = nil }

/// The rows of a panel. The place of the tool that was pressed in the bar comes into view.
struct Rows<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.aim) private var aim
    @Environment(\.colorScheme) private var look
    /// Something is hidden above.
    @State private var under = false
    var body: some View {
        ScrollViewReader { r in
            ScrollView { VStack(spacing: 0) { content } }
                .environment(\.reveal) { t in Task { try? await Task.sleep(for: .milliseconds(160)); withAnimation(.easeOut(duration: 0.2)) { r.scrollTo(t) } } }
                .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y > 3 } action: { _, v in under = v }
                .overlay(alignment: .top) { LinearGradient(colors: [.black.opacity(look == .dark ? 0.28 : 0.1), .clear], startPoint: .top, endPoint: .bottom).frame(height: 9).opacity(under ? 1 : 0).allowsHitTesting(false) }
                .onChange(of: aim, initial: true) { _, a in
                    guard let t = a?.tool else { return }
                    Task {
                        // (a section that was closed is open by then)
                        try? await Task.sleep(for: .milliseconds(140))
                        withAnimation(.easeOut(duration: 0.2)) { r.scrollTo(t, anchor: .top) }
                        // (what came in above it meanwhile has pushed it away)
                        try? await Task.sleep(for: .milliseconds(320))
                        withAnimation(.easeOut(duration: 0.15)) { r.scrollTo(t, anchor: .top) }
                    }
                }
        }
    }
}

/// A button that draws itself the same way when it can't be pressed.
struct Still: ButtonStyle { func makeBody(configuration c: Configuration) -> some View { c.label } }

struct SwitchRow: View {
    let title: String, on: Bool
    var note: String?
    /// Why it does nothing now: then it is grey and can't be pressed.
    var why: String?
    let set: (Bool) -> Void
    var body: some View {
        Button { set(!on) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 12.5)).foregroundStyle(why == nil ? Ink.text : Ink.faint)
                    if let note = why ?? note { Text(note).font(.system(size: 11)).foregroundStyle(Ink.faint).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true) }
                }
                Spacer(minLength: 8)
                Knob(on: on, grey: why != nil)
            }.frame(minHeight: 26).contentShape(Rectangle())
        }.buttonStyle(Still()).disabled(why != nil).accessibilityLabel(title).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A color: the usual ones at hand, any other one behind the last dot.
struct ColorRow: View {
    let title: String, color: RGBA
    let live: (RGBA) -> Void
    let done: () -> Void
    @State private var wait: Task<Void, Never>?
    private static let some: [RGBA] = [.white, .black, .lime, .subtitleYellow, .vibrantRed]
    /// The person's own colors, once they chose some (see `InkCard`).
    @AppStorage(FavoriteColors.key) private var own = ""
    @State private var card = false
    var body: some View {
        HStack(spacing: 5) {
            Text(title).font(.system(size: 12.5)).foregroundStyle(Ink.soft).lineLimit(1).minimumScaleFactor(0.85).frame(minWidth: 58, maxWidth: 84, alignment: .leading).layoutPriority(-1)
            ForEach(own.isEmpty || own == LikedInks.start ? Self.some : Array(LikedInks.decode(own).prefix(5)), id: \.self) { c in
                Button { live(c); done() } label: {
                    Circle().fill(c.color).frame(width: 17, height: 17).overlay(Circle().stroke(Ink.line, lineWidth: 1))
                        .padding(2).overlay(Circle().stroke(c.near(color) ? Ink.pick : .clear, lineWidth: 1.5))
                }.buttonStyle(.plain).accessibilityLabel(title)
            }
            Spacer(minLength: 0).layoutPriority(-2)
            Button { card = true } label: { Image(systemName: "heart").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(card ? Ink.pick : Ink.soft).frame(width: 18, height: 22).contentShape(Rectangle()) }.buttonStyle(.plain)
                .help(L("My colors", "Moje barvy")).accessibilityLabel(L("My colors", "Moje barvy")).popover(isPresented: $card, arrowEdge: .leading) { InkCard(color: color) { c in live(c); done() } }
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
    @Environment(\.nameWidth) private var wide
    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 12.5)).foregroundStyle(Ink.soft).lineLimit(1).minimumScaleFactor(0.85).frame(width: wide, alignment: .leading)
            Menu { ForEach(all, id: \.0) { v, n in Button(n) { set(v) } } } label: { Pull(text: all.first { $0.0 == value }?.1 ?? "") }.menuStyle(.button).buttonStyle(Plain()).fixedSize()
            Spacer(minLength: 0)
        }.frame(height: 28)
    }
}

private struct NameWidth: EnvironmentKey { static let defaultValue: CGFloat = 84 }
extension EnvironmentValues {
    /// How much room the names of rows have.
    var nameWidth: CGFloat { get { self[NameWidth.self] } set { self[NameWidth.self] = newValue } }
}
