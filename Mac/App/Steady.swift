import SwiftUI
@testable import Bombocut

// Stabilizing, the iPhone's new one (1.6). The shake is measured in the background and everything else can go on; after
// that the sliders only count, nothing is measured again.

/// Clips whose shake is just being measured.
@MainActor @Observable
final class SteadyWork {
    fileprivate(set) var part: [UUID: Double] = [:]
    @ObservationIgnored fileprivate var stops: [UUID: Following.Stop] = [:]
    @ObservationIgnored fileprivate var last: Task<Void, Never>?
    func isOn(_ ids: Set<UUID>) -> Bool { ids.contains { part[$0] != nil } }
    func stop(_ ids: Set<UUID>) { for id in ids { stops[id]?.set(); part[id] = nil; stops[id] = nil } }
}

extension Session {
    /// A clip holds something in its place instead of the camera's shake going.
    static func holds(_ c: Clip) -> Bool { c.tracking.map { $0.mode == .inPlace && $0.noBorders == true } == true && c.stabilization.map { $0.way == .subject } ?? true }
    var steadyClips: [Clip] { pickedClips.filter { !$0.still && $0.gifLoop == nil } }

    /// One clip after another, in the background.
    func measureShake(_ ids: Set<UUID>) {
        for c in p.footage.map(\.clip) where ids.contains(c.id) && !c.still && steady.part[c.id] == nil {
            let id = c.id, stop = Following.Stop(), work = steady, before = work.last
            (work.part[id], work.stops[id]) = (0, stop)
            work.last = job { [self] in
                await before?.value
                defer { if work.stops[id] === stop { (work.part[id], work.stops[id]) = (nil, nil) } }
                guard !stop.isSet else { return }
                do {
                    let m = try await Task.detached(priority: .userInitiated) {
                        try await Analyzer.cameraMotion(.file(c.mediaFile), from: c.inPoint, to: c.outPoint, progress: { f in Task { @MainActor in if work.stops[id] === stop { work.part[id] = f } } }, isCancelled: { stop.isSet })
                    }.value
                    await exported()
                    guard !stop.isSet else { return }
                    change(Tool.steady.name, still: true) { q in
                        q.editClips([id]) { c in
                            let held = Self.holds(c)
                            c.stabilization = Stabilization(m, like: c.stabilization)
                            if held { c.tracking?.mode = .off }
                        }
                    }
                } catch { if !(error is CancellationError), !stop.isSet { Desk.shared.say(inWords(error), bad: true) } }
            }
        }
    }
    func steadyWay(_ w: StabWay, _ ids: Set<UUID>) {
        let some = p.footage.map(\.clip).filter { ids.contains($0.id) }
        if w == .subject, some.contains(where: { $0.tracking == nil }) {
            guard some.count == 1 else { return Desk.shared.say(L("Holding something in its place is set clip by clip.", "Držet věc na místě se nastavuje po jednom klipu."), bad: true) }
            return startFollow(.subject, steady: true)
        }
        change(Tool.steady.name, still: true) { q in
            q.editClips(ids) { c in
                let held = Self.holds(c)
                c.stabilization?.use(w)
                if w == .subject { if var t = c.tracking { (t.mode, t.noBorders, t.retain) = (.inPlace, true, nil); c.tracking = t } } else if held { c.tracking?.mode = .off }
            }
        }
    }
    func steadyOff(_ ids: Set<UUID>) {
        steady.stop(ids)
        guard p.footage.contains(where: { ids.contains($0.clip.id) && ($0.clip.stabilization != nil || Self.holds($0.clip)) }) else { return drop(.steady) }
        drop(.steady) { q in q.editClips(ids) { c in if Self.holds(c) { c.tracking = nil }; c.stabilization = nil } }
    }
}

struct SteadyPart: View {
    let s: Session, clips: [Clip], some: String?
    private var ids: Set<UUID> { Set(clips.map(\.id)) }
    private func put(_ q: inout Project, _ b: (inout Stabilization) -> Void) { q.editClips(ids) { if var x = $0.stabilization { b(&x); $0.stabilization = x } } }
    private func set(_ b: @escaping (inout Stabilization) -> Void) { s.change(Tool.steady.name, still: true) { put(&$0, b) } }
    private func dial(_ t: String, _ v: Double, _ r: ClosedRange<Double>, _ zero: Double, _ b: @escaping (inout Stabilization, Double) -> Void) -> some View {
        Dial(title: t, value: v, range: r, zero: zero, unit: "%", live: { n in s.preview(still: true) { put(&$0) { b(&$0, n) } } }, done: { s.keepPreview(Tool.steady.name, still: true) })
    }
    private func note(_ t: String) -> some View { Text(t).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true) }

    var body: some View {
        let one = clips.first { $0.stabilization != nil } ?? clips.first { Session.holds($0) } ?? clips[0], st = one.stabilization, held = Session.holds(one), done = clips.compactMap { s.steady.part[$0.id] }
        Fold(tool: .steady, remove: { s.steadyOff(ids) }, some: some) {
            if !done.isEmpty {
                note(L("Measuring the shake. You can go on working.", "Měřím, jak se obraz třese. Můžeš zatím pracovat dál."))
                HStack(spacing: 8) {
                    Bar(part: done.reduce(0, +) / Double(done.count))
                    Button(L("Stop", "Zrušit")) { s.steady.stop(ids) }.buttonStyle(Plain(bare: true))
                }
            } else if held { ways(.subject); note(loc("The picked subject stays where it is, the rest of the picture moves around it.")); subject(one) }
            else if let st {
                if st.isNew { ways(st.way ?? .auto); settings(st, one) } else { older(st) }
                if !covers(st, one) { note(L("The clip plays more than was measured.", "Klip hraje víc, než se změřilo.")) }
                again
            } else {
                note(L("Takes the shake out and zooms in a little, so no moving edge is seen.", "Odstraní třes a trochu přiblíží, aby nebyly vidět hýbající se okraje."))
                Button { s.measureShake(ids) } label: { Label(loc("Stabilize"), systemImage: "gyroscope") }.buttonStyle(Main())
            }
        }
    }
    private var again: some View { Button { s.measureShake(ids) } label: { Label(loc("Analyze again"), systemImage: "arrow.clockwise") }.buttonStyle(Plain()) }
    private func covers(_ st: Stabilization, _ c: Clip) -> Bool { guard let a = st.path.first?.t, let b = st.path.last?.t else { return true }; return c.inPoint > a - 0.15 && c.outPoint < b + 0.15 }
    private func ways(_ now: StabWay) -> some View { PickRow(title: L("Mode", "Režim"), value: now, all: StabWay.allCases.map { ($0, $0.name) }) { s.steadyWay($0, ids) } }

    @ViewBuilder private func settings(_ st: Stabilization, _ c: Clip) -> some View {
        let x = st.steady, usual = SteadySettings(), wobbles = st.motion?.readout.contains { $0 != 0 } ?? false
        SteadyZoom(st: st, aspect: c.aspect ?? 16.0 / 9)
        dial(L("Strength", "Síla"), x.power, 0...1, usual.power) { $0.steady.power = $1 }
        if x.way != .tripod { dial(loc("Calmness"), x.calm, 0...1, usual.calm) { $0.steady.calm = $1 } }
        dial(L("Max zoom", "Největší zoom"), x.maxZoom, 0.03...0.5, usual.maxZoom) { $0.steady.maxZoom = $1 }
        Choice(pick: Binding { x.movingZoom } set: { v in set { $0.steady.movingZoom = v } }, all: [(false, loc("Constant zoom")), (true, loc("Moving zoom"))], wide: true)
        SwitchRow(title: loc("Fix wobble"), on: wobbles && x.fixWobble, note: loc("Straightens the jelly look of quick moves"), why: wobbles ? nil : loc("No wobble found in this shot")) { v in set { $0.steady.fixWobble = v } }
    }
    @ViewBuilder private func subject(_ c: Clip) -> some View {
        if let t = c.tracking {
            Dial(title: loc("Smoothness"), value: t.smooth, range: 0...1, zero: 0.5, unit: "%", live: { v in s.preview(still: true) { [ids] q in q.editClips(ids) { $0.tracking?.smooth = v } } }, done: { s.keepPreview(Tool.steady.name, still: true) })
        }
        if clips.count == 1 { Button { s.startFollow(.subject, steady: true) } label: { Label(loc("Pick again"), systemImage: "viewfinder") }.buttonStyle(Plain()) }
    }
    /// Measured by an older version.
    @ViewBuilder private func older(_ st: Stabilization) -> some View {
        Choice(pick: Binding { st.mode } set: { v in set { $0.mode = v } }, all: StabMode.allCases.map { ($0, loc($0.title)) }, wide: true)
        if st.mode == .smooth { dial(L("Strength", "Síla"), st.strength, 0...1, 0.6) { $0.strength = $1 } }
        dial(L("Max zoom", "Největší zoom"), st.maxZoom, 0.03...0.4, 0.15) { $0.maxZoom = $1 }
        note(loc("Analyzed by an older version. Analyze again for the new stabilizer: calmer, without jerks and wobble, with more modes."))
    }
}

/// What the mode does and how much of the picture it cost. Counted beside, so nothing waits for it.
private struct SteadyZoom: View {
    let st: Stabilization, aspect: Double
    @State private var zoom: Double?
    @State private var short = false
    @State private var way: StabWay?
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(st.steady.way.hint + (st.steady.way == .auto && way != nil ? " " + String(format: loc("Now: %@."), way!.name) : "")).foregroundStyle(Ink.soft)
            if let zoom {
                Text(String(format: loc(short ? "Zoomed in %lld %%, all that Max zoom allows. With more of it this shot would be calmer." : "Zoomed in %lld %% to hide the moving edges."), Int((zoom * 100).rounded()))).foregroundStyle(short ? Ink.warn : Ink.soft)
            }
        }.font(.small).fixedSize(horizontal: false, vertical: true)
        .task(id: st) {
            guard let j = st.curve(aspect: aspect)?.steady else { return }
            let c = await Task.detached(priority: .userInitiated) { j.curve }.value
            if !Task.isCancelled { (zoom, way, short) = (c.map { $0.zoom - 1 }, c?.way, c?.isShort ?? false) }
        }
    }
}

extension StabWay {
    var name: String {
        switch self { case .auto: loc("Automatic"); case .perspective: loc("Perspective"); case .flat: loc("No perspective"); case .shift: loc("Shift only"); case .tripod: loc("Tripod"); case .subject: loc("On subject") }
    }
    /// When to use it.
    var hint: String {
        switch self {
        case .auto: loc("Picks the mode by how the camera moved.")
        case .perspective: loc("Evens out shift, turn, zoom and perspective. The best one for most handheld shots.")
        case .flat: loc("Evens out shift, turn and zoom. Try it when the picture leans or bends with Perspective.")
        case .shift: loc("Only moves the picture, never turns or bends it.")
        case .tripod: loc("Stands still as if on a tripod. For a camera that stayed in one place: in a walking shot the picture would lean.")
        case .subject: loc("The picked subject stays where it is, the rest of the picture moves around it.")
        }
    }
}
