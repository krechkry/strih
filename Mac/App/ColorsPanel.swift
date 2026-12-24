import SwiftUI
@testable import Bombocut

// Colors of what is selected: light, film, curves and every color by itself, all that the iPhone's Adjust has.

struct ColorsPart: View {
    let s: Session, all: [Looks]
    let live: (@escaping (inout Looks) -> Void) -> Void, set: (String, @escaping (inout Looks) -> Void) -> Void
    private var one: Looks { all[0] }
    private func keep(_ what: String) -> () -> Void { { s.keepPreview(what, still: true) } }
    private func mix(_ k: LookParam) -> Bool { all.contains { abs($0.effects.value(k) - one.effects.value(k)) > 0.004 } }

    var body: some View {
        let every = Session.light + Session.film
        Fold(tool: .adjust, changed: every.contains { k in all.contains { !$0.effects.isPlain(k) } }, reset: { set(L("Reset the colors", "Vrátit barvy")) { l in for k in every + every.flatMap(\.subParams) { l.effects.put(k, k.neutral) } } }) {
            ForEach(Session.light) { dial($0) }
            Text("Film").font(.system(size: 11.5, weight: .medium)).foregroundStyle(Ink.faint).padding(.top, 6)
            ForEach(Session.film) { k in
                dial(k)
                // what belongs to it only once it is on
                if all.contains(where: { !$0.effects.isPlain(k) }) { ForEach(k.subParams) { sub in dial(sub, under: true) } }
            }
            SaveFilter(s: s, look: one.effects)
        }
        CurvesPart(all: all, live: live, set: set, keep: keep)
        BandsPart(all: all, live: live, set: set, keep: keep)
    }
    private func dial(_ k: LookParam, under: Bool = false) -> some View {
        Dial(title: under ? loc(k.subTitle) : loc(k.title), value: one.effects.value(k), range: k.range, zero: k.neutral, mixed: mix(k), live: { v in live { $0.effects.put(k, v) } }, done: keep(loc(k.title)))
            .padding(.leading, under ? 14 : 0)
    }
}

extension Effects {
    func value(_ k: LookParam) -> Double { k.get(Bombocut.Look(effects: self)) }
    mutating func put(_ k: LookParam, _ v: Double) { var l = Bombocut.Look(effects: self); k.set(&l, v); self = l.effects }
    func isPlain(_ k: LookParam) -> Bool { abs(value(k) - k.neutral) < 0.001 }
}

// MARK: - Curves

private struct CurvesPart: View {
    let all: [Looks]
    let live: (@escaping (inout Looks) -> Void) -> Void, set: (String, @escaping (inout Looks) -> Void) -> Void, keep: (String) -> () -> Void
    @State private var channel = 0
    private static let keys: [WritableKeyPath<Effects, [Double]>] = [\.curve, \.curveR, \.curveG, \.curveB]
    private static let colors: [Color] = [Ink.text, Color(red: 1, green: 0.32, blue: 0.3), Color(red: 0.25, green: 0.78, blue: 0.36), Color(red: 0.35, green: 0.55, blue: 1)]
    private var names: [String] { [L("All colors", "Všechny barvy"), loc("Red"), loc("Green"), loc("Blue")] }

    var body: some View {
        let e = all[0].effects, key = Self.keys[channel], name = loc("Curves")
        Fold(title: name, changed: all.contains { $0.effects.hasCurves }, open: false, reset: { set(name) { l in for k in Self.keys { l.effects[keyPath: k] = Effects.flatCurve } } }) {
            HStack(spacing: 6) {
                ForEach(0..<4, id: \.self) { c in ColorDot(color: Self.colors[c], on: c == channel, changed: e[keyPath: Self.keys[c]] != Effects.flatCurve, name: names[c]) { channel = c } }
                Spacer(minLength: 0)
                if e[keyPath: key] != Effects.flatCurve { Button(L("Straighten", "Narovnat")) { set(name) { $0.effects[keyPath: key] = Effects.flatCurve } }.buttonStyle(Plain(bare: true)) }
            }
            ToneGraph(points: e[keyPath: key], color: Self.colors[channel], live: { p in live { $0.effects[keyPath: key] = p } }, done: keep(name)).frame(height: 176)
            Text(L("Drag the line. A double click takes a point away.", "Táhni za čáru. Dvojklik bod smaže.")).font(.small).foregroundStyle(Ink.soft)
        }
    }
}

/// A round color to pick, with a mark when something is changed there.
private struct ColorDot: View {
    let color: Color, on: Bool, changed: Bool, name: String, go: () -> Void
    var body: some View {
        Button(action: go) {
            Circle().fill(color).frame(width: 18, height: 18).overlay(Circle().stroke(Ink.line)).padding(3).overlay(Circle().stroke(on ? Ink.pick : .clear, lineWidth: 2))
                .overlay(alignment: .topTrailing) { if changed, !on { Circle().fill(Ink.pick).frame(width: 6, height: 6) } }.contentShape(Circle())
        }.buttonStyle(.plain).help(name).accessibilityLabel(name).accessibilityValue(changed ? L("changed", "změněno") : "").accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The tone curve: a press on the line makes a point and holds it, a point can't pass the ones beside it.
struct ToneGraph: View {
    let points: [Double], color: Color
    let live: ([Double]) -> Void, done: () -> Void
    @State private var held: Int?
    /// While the mouse holds a point the curve is this one, what comes back from the video may be a moment late.
    @State private var work: [CGPoint]?
    @State private var last: (at: Date, k: Int?) = (.distantPast, nil)
    @State private var down = false

    private var pts: [CGPoint] { work ?? ToneCurve.points(points).map { CGPoint(x: $0.x, y: $0.y) } }
    private static func flat(_ q: [CGPoint]) -> [Double] { ToneCurve.flat(q.map { (Double($0.x), Double($0.y)) }) }

    var body: some View {
        GeometryReader { g in
            let size = g.size, p = pts, line = work.map(Self.flat) ?? points
            SwiftUI.Canvas { c, z in
                var grid = Path()
                for k in 1..<4 {
                    let x = z.width * CGFloat(k) / 4, y = z.height * CGFloat(k) / 4
                    grid.move(to: CGPoint(x: x, y: 0)); grid.addLine(to: CGPoint(x: x, y: z.height))
                    grid.move(to: CGPoint(x: 0, y: y)); grid.addLine(to: CGPoint(x: z.width, y: y))
                }
                c.stroke(grid, with: .color(Ink.line), lineWidth: 1)
                c.stroke(Path { q in q.move(to: CGPoint(x: 0, y: z.height)); q.addLine(to: CGPoint(x: z.width, y: 0)) }, with: .color(Ink.faint.opacity(0.6)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                c.stroke(Path { q in
                    q.addLines((0...96).map { i in let x = Double(i) / 96; return CGPoint(x: z.width * CGFloat(x), y: z.height * CGFloat(1 - ToneCurve.value(line, x))) })
                }, with: .color(color), lineWidth: 2)
                for (k, q) in p.enumerated() {
                    let r: CGFloat = held == k ? 6 : 4.5, at = CGPoint(x: z.width * q.x, y: z.height * (1 - q.y))
                    let dot = Path(ellipseIn: CGRect(x: at.x - r, y: at.y - r, width: 2 * r, height: 2 * r))
                    c.fill(dot, with: .color(held == k ? Ink.pick : Ink.panel))
                    c.stroke(dot, with: .color(held == k ? Ink.pick : color), lineWidth: 2)
                }
            }
            .background(RoundedRectangle(cornerRadius: 7).fill(Ink.back)).overlay(RoundedRectangle(cornerRadius: 7).stroke(Ink.line))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                if !down { down = true; return press(v.startLocation, size) }
                guard let k = held, var q = work, k < q.count else { return }
                let low = k > 0 ? q[k - 1].x + 0.01 : 0, high = k < q.count - 1 ? q[k + 1].x - 0.01 : 1
                q[k] = CGPoint(x: min(high, max(low, v.location.x / size.width)), y: min(1, max(0, 1 - v.location.y / size.height)))
                work = q
                live(Self.flat(q))
            }.onEnded { _ in
                if held != nil, work != nil { done() }
                (held, work, down) = (nil, nil, false)
            })
        }
        .accessibilityLabel(loc("Curves"))
    }
    private func press(_ m: CGPoint, _ size: CGSize) {
        var q = pts
        let near = q.indices.min { hypot(q[$0].x * size.width - m.x, (1 - q[$0].y) * size.height - m.y) < hypot(q[$1].x * size.width - m.x, (1 - q[$1].y) * size.height - m.y) }
        if let k = near, hypot(q[k].x * size.width - m.x, (1 - q[k].y) * size.height - m.y) < 11 {
            if last.k == k, Date().timeIntervalSince(last.at) < 0.35, k > 0, k < q.count - 1 {
                q.remove(at: k)
                live(Self.flat(q))
                done()
                last = (.distantPast, nil)
                return
            }
            last = (Date(), k)
            (held, work) = (k, q)
            return
        }
        let x = min(max(m.x / size.width, 0), 1)
        guard let i = q.firstIndex(where: { $0.x > x }), i > 0, x - q[i - 1].x > 0.02, q[i].x - x > 0.02 else { return }
        q.insert(CGPoint(x: x, y: CGFloat(ToneCurve.value(points, Double(x)))), at: i)
        last = (Date(), i)
        (held, work) = (i, q)
        live(Self.flat(q))
    }
}

// MARK: - Every color by itself

private struct BandsPart: View {
    let all: [Looks]
    let live: (@escaping (inout Looks) -> Void) -> Void, set: (String, @escaping (inout Looks) -> Void) -> Void, keep: (String) -> () -> Void
    @State private var band = HSLBand.red
    var body: some View {
        let e = all[0].effects, name = L("Color by color", "Barva po barvě")
        Fold(title: name, changed: all.contains { $0.effects.hasHSL }, open: false, reset: { set(name) { ($0.effects.hslHue, $0.effects.hslSat, $0.effects.hslLum) = (Effects.flatHSL, Effects.flatHSL, Effects.flatHSL) } }) {
            HStack(spacing: 0) {
                ForEach(HSLBand.allCases) { b in
                    let k = b.rawValue
                    ColorDot(color: Color(hue: b.hue / 360, saturation: 0.85, brightness: 0.95), on: b == band, changed: e.hslHue[k] != 0 || e.hslSat[k] != 0 || e.hslLum[k] != 0, name: loc(b.title)) { band = b }.frame(maxWidth: .infinity)
                }
            }
            row(loc("Hue"), \.hslHue)
            row(loc("Saturation"), \.hslSat)
            row(loc("Luminance"), \.hslLum)
        }
    }
    private func row(_ name: String, _ key: WritableKeyPath<Effects, [Double]>) -> some View {
        let k = band.rawValue, v = all[0].effects[keyPath: key][k]
        return Dial(title: name, value: v, range: -1...1, zero: 0, mixed: all.contains { abs($0.effects[keyPath: key][k] - v) > 0.004 }, live: { n in live { $0.effects[keyPath: key][k] = n } }, done: keep(loc(band.title)))
    }
}

// MARK: - Save as a filter

/// The colors as a filter for every project, and which of its sliders stay at hand when it is used.
private struct SaveFilter: View {
    let s: Session, look: Effects
    @State private var open = false
    @State private var name = ""
    @State private var picked: Set<LookParam> = []
    var body: some View {
        let changed = MyFilter.changed(look), can = !changed.isEmpty || look.hasCurves || look.hasHSL
        if can {
            Button { (name, picked, open) = ("", [], true) } label: { Label(loc("Save as filter"), systemImage: "square.and.arrow.down") }.buttonStyle(Plain()).padding(.top, 4)
                .popover(isPresented: $open, arrowEdge: .leading) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(loc("Save as filter")).font(.head)
                        TextField(usual, text: $name).textFieldStyle(.roundedBorder).onSubmit(save)
                        if !changed.isEmpty {
                            Text(L("What can still be changed when you use it", "Co na něm půjde ještě měnit")).font(.small).foregroundStyle(Ink.soft)
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(changed) { p in Toggle(loc(p.title), isOn: Binding { picked.contains(p) } set: { v in if v { picked.insert(p) } else { picked.remove(p) } }).toggleStyle(.checkbox).font(.body13) }
                            }
                        }
                        HStack { Spacer(); Button(loc("Cancel")) { open = false }.buttonStyle(Plain()); Button(loc("Save"), action: save).buttonStyle(Main()) }
                    }.padding(14).frame(width: 260)
                }
        }
    }
    private var usual: String { String(format: loc("My filter %lld"), MyFilterStore.load().count + 1) }
    private func save() {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        MyFilterStore.add(MyFilter(id: "my:" + UUID().uuidString, name: n.isEmpty ? usual : n, effects: MyFilter.look(look), sliders: MyFilter.changed(look).filter(picked.contains).map(\.rawValue)))
        open = false
        s.lutsAdded += 1
        Desk.shared.say(L("It is in Effects, Filters, in every project.", "Je v Efekty, Filtry, ve všech projektech."))
    }
}
