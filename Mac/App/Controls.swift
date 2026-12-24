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
    /// More things are selected and each has another value: it says so instead of showing the first one.
    var mixed = false
    /// The slider changes each by the same (0 is as they are). What is written is for all of them, it goes here.
    var written: ((Double) -> Void)?
    let live: (Double) -> Void
    let done: () -> Void
    @State private var text = ""
    @State private var now: Double?
    /// The number as it was before somebody wrote into it. nil: nobody writes.
    @State private var was: String?
    @State private var id = UUID()
    @FocusState private var typing: Bool

    private func shown(_ v: Double) -> String {
        let r = pow(10, Double(digits)), x = (v * times * r).rounded() / r
        return String(format: "%.\(digits)f", locale: Locale(identifier: Tongue.czech ? "cs" : "en"), x == 0 ? 0 : x)
    }
    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 12.5)).foregroundStyle(Ink.soft).lineLimit(1).minimumScaleFactor(0.85).frame(width: 84, alignment: .leading)
            Slide(value: Binding { now ?? value } set: { v in now = v; live(v) }, range: range, zero: zero) { now = nil; done() }.accessibilityLabel(title)
            let differs = mixed && now == nil && !typing
            HStack(spacing: 1) {
                TextField("", text: $text).textFieldStyle(.plain).multilineTextAlignment(.trailing).font(.system(size: 12).monospacedDigit()).focused($typing)
                    .onSubmit { keep(); typing = false }.onExitCommand { was = nil; typing = false }.onChange(of: typing) { _, on in on ? begin() : end() }
                    .opacity(differs ? 0 : 1).overlay(alignment: .center) { if differs { Text(L("mixed", "různé")).font(.system(size: 11.5)).foregroundStyle(Ink.soft).fixedSize().allowsHitTesting(false) } }
                    .accessibilityLabel(title).accessibilityValue(differs ? L("mixed", "různé") : text)
                if !unit.isEmpty, !differs { Text(unit).font(.system(size: 11)).foregroundStyle(Ink.faint) }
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
    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 12.5)).foregroundStyle(Ink.soft).frame(width: 84, alignment: .leading)
            Menu { ForEach(all, id: \.0) { v, n in Button(n) { set(v) } } } label: { Pull(text: all.first { $0.0 == value }?.1 ?? "") }.menuStyle(.button).buttonStyle(Plain()).fixedSize()
            Spacer(minLength: 0)
        }.frame(height: 28)
    }
}
