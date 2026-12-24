import SwiftUI
@testable import Bombocut

/// How fast the clips play: one speed, or a curve that changes it along the way.
struct SpeedPart: View {
    let s: Session, some: [Clip]
    var body: some View {
        let c = some[0], ids = Set(some.map(\.id)), name = Tool.speed.name
        func set(_ v: Double) { s.setSpeed(some.map(\.id), v) }
        let mixed = some.contains { abs($0.speed - c.speed) > 0.004 || $0.hasCurve != c.hasCurve }
        let slow = c.retime.segs.contains { $0.outLen > $0.srcLen * 1.05 }, other = c.hasCurve || abs(c.speed - 1) > 0.001
        return Fold(tool: .speed, changed: c.isSpeedChanged, reset: { set(1) }, fixed: true) {
            Choice(pick: Binding { c.hasCurve } set: { v in
                if v != c.hasCurve { if v { s.change(name, still: true) { $0.editClips(ids) { $0.speedCurve = SpeedCurve.flat($0.speed) } } } else { set(c.usualSpeed) } }
            }, all: [(false, loc("Constant")), (true, L("Curve", "Křivka"))], wide: true)
            if c.hasCurve {
                CurveGraph(s: s, c: c, ids: ids)
                SwitchRow(title: loc("Stick to frames"), on: c.sticksCurve, note: loc(c.sticksCurve ? "Trimming keeps the points on their frames" : "The curve stretches with the clip")) { v in s.change(loc("Stick to frames"), still: true) { $0.editClips(ids) { $0.curveSticks = v } } }
                Text(L("Drag the points: up is faster, down is slower. A click on the line adds a point, a double click takes it away.", "Táhni za body: nahoru zrychlí, dolů zpomalí. Klik na čáru přidá bod, dvojklik ho smaže."))
                    .font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
            } else {
                Choice(pick: Binding { mixed ? -1 : c.speed } set: { set($0) }, all: [(0.25, "¼"), (0.5, "½"), (1, "1×"), (1.5, L("1.5×", "1,5×")), (2, "2×"), (4, "4×")], wide: true)
                Dial(title: L("Exactly", "Přesně"), value: c.speed, range: 0.1...100, zero: 1, unit: "%", mixed: mixed, scale: .speed, live: { v in s.trySpeed(some.map(\.id), v) }, done: { s.keepSpeed(some.map(\.id)) })
            }
            // (the speed that makes it exactly this long)
            if some.count == 1 {
                SecondsRow(title: L("Length", "Délka"), value: c.duration, note: L("The speed changes to fit it.", "Rychlost se jí přizpůsobí.")) { v in s.arrange(name) { [close = s.closeGaps] q in q.retime([c.id], close: close) { $0.fit(v) } } }
            }
            // (always there, so everybody knows that slow motion has them)
            Group {
                SwitchRow(title: loc("Smooth slow motion"), on: c.smoothSlowMo, note: L("Makes up the frames in between.", "Domyslí snímky mezi těmi natočenými."), why: slow ? nil : c.smoothSlowMo ? L("Starts to work once the clip is slowed down.", "Začne platit, až klip zpomalíš.") : L("Works once the clip is slowed down.", "Půjde zapnout, až klip zpomalíš.")) { v in s.change(loc("Smooth slow motion"), still: true) { $0.editClips(ids) { $0.smoothSlowMo = v } } }
                SwitchRow(title: loc("Keep pitch"), on: c.pitchCorrect, note: L("Voices don't sound higher or lower.", "Hlasy nebudou znít výš ani hloub."), why: other ? nil : c.pitchCorrect ? L("Starts to work once the speed is changed.", "Začne platit, až změníš rychlost.") : L("Works once the speed is changed.", "Půjde zapnout, až změníš rychlost.")) { v in s.change(loc("Keep pitch"), still: true) { $0.editClips(ids) { $0.pitchCorrect = v } } }
            }
        }
    }
}

/// The speed along the clip: from left to right its footage, up faster, down slower, the line in the middle is as filmed.
struct CurveGraph: View {
    let s: Session, c: Clip, ids: Set<UUID>
    /// The point in the hand. `moved`: it was really dragged.
    @State private var held: (n: Int, moved: Bool)?
    @State private var points: [SpeedPoint]?
    static let most = 10.0

    /// 0 at the top (10 times faster), 1 at the bottom (10 times slower).
    static func y(_ v: Double) -> Double { min(1, max(0, 0.5 - log10(max(v, 0.001)) / 2)) }
    static func v(_ y: Double) -> Double {
        let v = pow(10, (0.5 - min(1, max(0, y))) * 2)
        return abs(log10(v)) < 0.04 ? 1 : (v * 100).rounded() / 100
    }
    /// A point for a place on the line: at least a little away from the others.
    static func adding(_ u: Double, to p: [SpeedPoint]) -> (points: [SpeedPoint], n: Int)? {
        guard u > 0.02, u < 0.98, !p.contains(where: { abs($0.t - u) < 0.03 }) else { return nil }
        let all = (p + [SpeedPoint(t: u, v: SpeedCurve.value(p, at: u))]).sorted { $0.t < $1.t }
        return (all, all.firstIndex { $0.t == u }!)
    }
    /// The ends stay at the ends, the others between their neighbours.
    static func moving(_ n: Int, to u: Double, _ v: Double, in p: [SpeedPoint]) -> [SpeedPoint] {
        var q = p
        if n > 0, n < p.count - 1 { q[n].t = min(max(u, p[n - 1].t + 0.02), p[n + 1].t - 0.02) }
        q[n].v = v
        return q
    }

    private func keep(_ p: [SpeedPoint]) { points = p; s.peek { [ids] in $0.retime(Array(ids), close: s.closeGaps) { $0.speedCurve = p } } }

    var body: some View {
        let p = points ?? c.speedCurve ?? SpeedCurve.flat(c.speed), len = max(0.001, c.outPoint - c.inPoint)
        let start = s.p.clipStart(c.id) ?? 0, t = s.stage.time - start
        let head = t >= 0 && t <= c.duration ? (c.retime.source(atLocal: t) - c.inPoint) / len : nil
        GeometryReader { g in
            // (the first and the last point are whole too)
            let e = 30.0, w = Double(g.size.width) - e - 9, h = Double(g.size.height)
            let x0 = { (u: Double) -> Double in e + u * w }
            SwiftUI.Canvas { x, _ in
                for (v, name) in [(4.0, "4×"), (1, "1×"), (0.25, "¼")] {
                    let y = min(max(Self.y(v) * h, 0.5), h - 0.5)
                    x.stroke(Path { $0.move(to: CGPoint(x: e, y: y)); $0.addLine(to: CGPoint(x: e + w, y: y)) }, with: .color(Ink.text.opacity(v == 1 ? 0.28 : 0.10)), lineWidth: 1)
                    x.draw(Text(name).font(.system(size: 9.5)).foregroundStyle(Ink.faint), at: CGPoint(x: e - 7, y: min(max(y, 8), h - 8)), anchor: .trailing)
                }
                if let head { x.stroke(Path { $0.move(to: CGPoint(x: x0(head), y: 0)); $0.addLine(to: CGPoint(x: x0(head), y: h)) }, with: .color(Ink.pick.opacity(0.5)), lineWidth: 1) }
                x.stroke(Path { q in
                    for k in 0...120 { let u = Double(k) / 120, at = CGPoint(x: x0(u), y: Self.y(SpeedCurve.value(p, at: u)) * h); k == 0 ? q.move(to: at) : q.addLine(to: at) }
                }, with: .color(Ink.pick), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                for (n, d) in p.enumerated() {
                    let r = held?.n == n ? 6.0 : 4.5, dot = Path(ellipseIn: CGRect(x: x0(d.t) - r, y: Self.y(d.v) * h - r, width: 2 * r, height: 2 * r))
                    x.fill(dot, with: .color(held?.n == n ? Ink.pick : Ink.text))
                }
                if let n = held?.n, p.indices.contains(n) {
                    let name = String(format: p[n].v < 1 ? "%.2f×" : "%.1f×", locale: Locale(identifier: Tongue.czech ? "cs" : "en"), p[n].v)
                    x.draw(Text(name).font(.system(size: 11, weight: .semibold).monospacedDigit()).foregroundStyle(Ink.text), at: CGPoint(x: min(max(x0(p[n].t), e + 14), e + w - 14), y: Self.y(p[n].v) * h + (Self.y(p[n].v) < 0.2 ? 16 : -16)))
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { m in
                if held == nil {
                    func far(_ n: Int) -> Double { hypot(x0(p[n].t) - m.startLocation.x, Self.y(p[n].v) * h - m.startLocation.y) }
                    let near = p.indices.min { far($0) < far($1) }
                    if let n = near, far(n) < 12 {
                        if NSApp.currentEvent?.clickCount == 2, n > 0, n < p.count - 1 { var q = p; q.remove(at: n); keep(q); held = (-1, true); return }
                        held = (n, false)
                    } else {
                        let u = (m.startLocation.x - e) / w
                        guard abs(Self.y(SpeedCurve.value(p, at: u)) * h - m.startLocation.y) < 12, let new = Self.adding(u, to: p) else { held = (-1, false); return }
                        keep(new.points)
                        held = (new.n, true)
                    }
                }
                guard let k = held, k.n >= 0, p.indices.contains(k.n), k.moved || hypot(m.translation.width, m.translation.height) > 2, hypot(m.translation.width, m.translation.height) > 0 else { return }
                held?.moved = true
                keep(Self.moving(k.n, to: (m.location.x - e) / w, Self.v(m.location.y / h), in: points ?? p))
            }.onEnded { _ in
                if held?.moved == true { s.keepPreview(L("Speed curve", "Rychlostní křivka"), settled: true) }
                (held, points) = (nil, nil)
            })
        }
        .frame(height: 132).background(RoundedRectangle(cornerRadius: 6).fill(Ink.control)).clipShape(RoundedRectangle(cornerRadius: 6))
        .accessibilityElement().accessibilityLabel(L("Speed curve", "Rychlostní křivka"))
    }
}

extension Session {
    // A slower clip pushes what comes after it away. When it goes back towards its own speed, it gives that room back,
    // also when gaps stay open: nobody asked for a hole. A clip faster than it was filmed leaves one, as always.

    private func speedChange(_ ids: [UUID], _ v: Double) -> (inout Project) throws -> Void {
        { [close = closeGaps, pushed] q in
            for id in ids {
                if !close, let room = pushed[id], room > 0.001, let c = q.clipAnywhere(id) {
                    let own = c.sourceSpan, now = c.duration, back = min(room, now - max(own / max(v, 0.1), own))
                    if back > 0.001 { try q.setSpeed([id], own / (now - back), close: true) }
                }
                try q.setSpeed([id], v, close: close)
            }
        }
    }
    func trySpeed(_ ids: [UUID], _ v: Double) { peek(speedChange(ids, v)) }
    func setSpeed(_ ids: [UUID], _ v: Double) { let was = doc.project; if arrange(Tool.speed.name, speedChange(ids, v)) { notePush(ids, was) } }
    func keepSpeed(_ ids: [UUID]) { let was = doc.project; if keepPreview(Tool.speed.name, settled: true) { notePush(ids, was) } }
    /// How far what follows went by it.
    private func notePush(_ ids: [UUID], _ was: Project) {
        let a = was.picture, b = doc.project.picture
        for id in ids {
            guard let (lane, x) = a.find(id), let (_, y) = b.find(id), let next = a.lanes[lane]?.filter({ $0.start >= x.end - 0.002 }).min(by: { $0.start < $1.start }), let (_, n) = b.find(next.id) else { continue }
            pushed[id] = max(0, (pushed[id] ?? 0) + (n.start - next.start) - (y.start - x.start))
        }
    }
}

extension Clip {
    /// So fast that it lasts this long: a curve goes faster or slower as a whole.
    mutating func fit(_ length: Double) {
        guard length > 0.01, !still else { return }
        guard hasCurve else { speed = min(max(sourceSpan / (length * max(outerSpeed, 0.01)), 0.1), 100); return }
        for _ in 0..<6 {
            let d = duration
            guard d > 0, abs(d - length) > 1e-4, let p = speedCurve else { break }
            speedCurve = p.map { SpeedPoint(t: $0.t, v: min(max($0.v * d / length, SpeedCurve.minV), SpeedCurve.maxV)) }
        }
    }
    /// How long what is used of its footage plays at its own speed.
    var sourceSpan: Double { outPoint - inPoint }
    /// One speed instead of a curve, as long as the curve made it.
    var usualSpeed: Double { hasCurve ? min(4, max(0.1, (sourceSpan / max(0.01, duration) * 100).rounded() / 100)) : speed }
    /// It plays at another speed than it was filmed. (A curve that is still flat changes nothing.)
    var isSpeedChanged: Bool { if let c = speedCurve, hasCurve { c.contains { abs($0.v - 1) > 0.01 } } else { abs(speed - 1) > 0.001 } }
}
