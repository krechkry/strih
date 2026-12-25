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
    /// What a clip that isn't measured yet should go by and through which lens it was shot, once somebody said it.
    var wants: [UUID: SteadyGyro] = [:]
    func isOn(_ ids: Set<UUID>) -> Bool { ids.contains { part[$0] != nil } }
    func stop(_ ids: Set<UUID>) { for id in ids { stops[id]?.set(); part[id] = nil; stops[id] = nil } }
}

extension Session {
    /// One clip after another, in the background: the picture, and next to it the gyro of a camera that writes it down.
    func measureShake(_ ids: Set<UUID>) {
        shakeWork(ids, frees: true) { [self] c, stop, tell in
            let m = try await Task.detached(priority: .userInitiated) { try await Analyzer.cameraMotion(c.source, from: c.from, to: c.to, cuts: c.cuts, progress: tell, isCancelled: { stop.isSet }) }.value
            let was = p.steered(c.id)?.stabilization, wish = was?.gyro ?? steady.wants[c.id], plain = Stabilization(m, like: was)
            var made = plain
            if let clip = c.clip, let f = GyroFile(clip), await GyroCamera.of(clip) != nil {
                // (a disk that went away meanwhile: the picture is measured, that is enough)
                made = await Task.detached(priority: .userInitiated) { try? await SteadyBy.add(f, to: plain, by: wish?.by ?? .auto, typed: wish?.typed, stopped: { stop.isSet }) }.value ?? plain
            }
            steady.wants[c.id] = nil
            return ({ [made] st in
                var n = Stabilization(m, like: st)
                (n.motion, n.path, n.gyro) = (made.motion, made.path, made.gyro)
                st = n
            }, nil)
        }
    }
    /// The gyro put next to what is measured already. Only the camera's notes are read, that is quick.
    private func readGyro(_ ids: Set<UUID>, by: SteadyGyro.By?, typed: Double??) {
        shakeWork(ids, frees: false) { [self] c, stop, tell in
            guard let clip = c.clip, let f = GyroFile(clip), let st = p.steered(c.id)?.stabilization, st.isNew else { return ({ _ in }, nil) }
            tell(0.6)
            let mm = typed ?? st.gyro?.typed, by = by ?? st.gyro?.by ?? .auto
            let made = try await Task.detached(priority: .userInitiated) { try await SteadyBy.add(f, to: st, by: by, typed: mm, stopped: { stop.isSet }) }.value
            let sorry = by == .gyro && made.gyro?.by != .gyro ? SteadySource.says(made, await GyroCamera.of(clip)).why : nil
            // (a slider may have moved meanwhile)
            return ({ [made] st in if st?.isNew == true { (st!.motion, st!.path, st!.gyro) = (made.motion, made.path, made.gyro) } }, sorry)
        }
    }
    /// `frees`: something held in its place by Stabilize is let go. What goes gives back the change, and what to say after it.
    private func shakeWork(_ ids: Set<UUID>, frees: Bool, _ go: @escaping @MainActor (Steered, Following.Stop, @escaping @Sendable (Double) -> Void) async throws -> ((inout Stabilization?) -> Void, String?)) {
        for c in ids.compactMap({ p.steered($0) }).sorted(by: { $0.seen($0.from) < $1.seen($1.from) }) where steady.part[c.id] == nil {
            let id = c.id, stop = Following.Stop(), work = steady, before = work.last
            (work.part[id], work.stops[id]) = (0, stop)
            work.last = job { [self] in
                await before?.value
                defer { if work.stops[id] === stop { (work.part[id], work.stops[id]) = (nil, nil) } }
                guard !stop.isSet else { return }
                do {
                    let (put, sorry) = try await go(c, stop) { f in Task { @MainActor in if work.stops[id] === stop { work.part[id] = f } } }
                    await exported()
                    guard !stop.isSet else { return }
                    change(Tool.steady.name, still: true) { q in
                        let held = frees && q.steered(id)?.holds == true
                        q.steer([id]) { st, t in
                            put(&st)
                            if held { t?.mode = .off }
                        }
                    }
                    if let sorry { Desk.shared.say(sorry, bad: true) }
                } catch { if !(error is CancellationError), !stop.isSet { Desk.shared.say(inWords(error), bad: true) } }
            }
        }
    }
    /// By the gyro, by the picture or by the better of them. What is measured already only changes places.
    func steadyBy(_ by: SteadyGyro.By, _ ids: Set<UUID>) {
        let some = ids.compactMap { p.steered($0) }.filter { !$0.holds && $0.clip.flatMap(GyroFile.init) != nil }
        var made: [UUID: Stabilization] = [:], rest: Set<UUID> = []
        for c in some {
            guard var st = c.stabilization, st.isNew else { steady.wants[c.id, default: SteadyGyro(typed: GyroLens.last)].by = by; continue }
            // (measured by a phone or before the gyro was here: by the picture it goes already)
            if st.take(by) { made[c.id] = st } else if by != .picture { rest.insert(c.id) }
        }
        if !made.isEmpty { change(Tool.steady.name, still: true) { q in for (id, n) in made { q.steer([id]) { st, _ in (st?.motion, st?.gyro) = (n.motion, n.gyro); st?.path = n.path } } } }
        if !rest.isEmpty { readGyro(rest, by: by, typed: nil) }
    }
    /// Millimetres of a lens that doesn't write them. nil: what the picture says. The next clips begin with it.
    func steadyLens(_ mm: Double?, _ ids: Set<UUID>) {
        let mm = mm.map { GyroLens.range.clamp($0) }
        GyroLens.last = mm
        let done = ids.filter { p.steered($0)?.stabilization?.isNew == true }
        for id in ids.subtracting(done) { steady.wants[id, default: SteadyGyro()].typed = mm }
        if !done.isEmpty { readGyro(done, by: nil, typed: .some(mm)) }
    }

    func steadyWay(_ w: StabWay, _ ids: Set<UUID>) {
        let some = ids.compactMap { p.steered($0) }
        if w == .subject, some.contains(where: { $0.tracking == nil }) {
            guard some.count == 1 else { return Desk.shared.say(L("Holding something in its place is set clip by clip.", "Držet věc na místě se nastavuje po jednom klipu."), bad: true) }
            return startFollow(.subject, steady: true)
        }
        change(Tool.steady.name, still: true) { q in
            for id in ids {
                let held = q.steered(id)?.holds == true, cuts = q.steered(id).flatMap { $0.isStack ? $0.cuts : nil }
                q.steer([id]) { st, t in
                    let was = st?.way
                    st?.use(w)
                    guard w == .subject else { if held { t?.mode = .off }; return }
                    // (on already: nothing changes, also not for something picked in an older version)
                    if !held || (was ?? .subject) != .subject { t?.standStill(cuts: cuts) }
                }
            }
        }
        if w == .subject { for id in ids { learnHold(id) } }
    }
    /// How long a frame of the footage lasts, for what stands still in it. It says nothing new, so it is no step of its own.
    func learnHold(_ id: UUID) {
        guard let c = p.steered(id), !c.isStack, case .file(let file) = c.source, let h = c.tracking?.hold, h.frame == nil else { return }
        job { [self] in
            guard let frame = await Media.frameSeconds(Paths.mediaURL(file)), p.steered(id)?.tracking?.hold != nil else { return }
            fill(Tool.steady.name) { $0.steer([id]) { $1?.hold?.frame = frame } }
        }
    }
    func steadyOff(_ ids: Set<UUID>) {
        steady.stop(ids)
        guard ids.contains(where: { p.steered($0).map { $0.stabilization != nil || $0.holds } == true }) else { return drop(.steady) }
        drop(.steady) { q in for id in ids { let held = q.steered(id)?.holds == true; q.steer([id]) { if held { $1 = nil }; $0 = nil } } }
    }
}

extension Tracking {
    /// Held by Stabilize: it really stands still, its shake is followed frame by frame.
    mutating func standStill(cuts: [Double]?) {
        (mode, noBorders, retain) = (.inPlace, true, nil)
        if hold == nil { (hold, smooth) = (SubjectHold(cuts: cuts), 0) }
    }
}

struct SteadyPart: View {
    let s: Session, clips: [Steered], some: String?
    private var ids: Set<UUID> { Set(clips.map(\.id)) }
    private func put(_ q: inout Project, _ b: (inout Stabilization) -> Void) { q.steer(ids) { st, _ in if var x = st { b(&x); st = x } } }
    private func set(_ b: @escaping (inout Stabilization) -> Void) { s.change(Tool.steady.name, still: true) { put(&$0, b) } }
    private func dial(_ t: String, _ v: Double, _ r: ClosedRange<Double>, _ zero: Double, _ b: @escaping (inout Stabilization, Double) -> Void) -> some View {
        Dial(title: t, value: v, range: r, zero: zero, unit: "%", live: { n in s.preview(still: true) { put(&$0) { b(&$0, n) } } }, done: { s.keepPreview(Tool.steady.name, still: true) })
    }
    private func note(_ t: String) -> some View { Text(t).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true) }

    var body: some View {
        let one = clips.first { $0.stabilization != nil } ?? clips.first(where: \.holds) ?? clips[0], st = one.stabilization, held = one.holds, done = clips.compactMap { s.steady.part[$0.id] }
        Fold(tool: .steady, remove: { s.steadyOff(ids) }, some: some) {
            if !done.isEmpty {
                note(L("Measuring the shake. You can go on working.", "Měřím, jak se obraz třese. Můžeš zatím pracovat dál."))
                HStack(spacing: 8) {
                    Bar(part: done.reduce(0, +) / Double(done.count))
                    Button(L("Stop", "Zrušit")) { s.steady.stop(ids) }.buttonStyle(Plain(bare: true))
                }
            } else if held { ways(.subject); note(loc("The picked subject stays where it is, the rest of the picture moves around it.")); SteadySource(s: s, clips: clips, held: true); subject(one) }
            else if let st {
                if st.isNew { SteadySource(s: s, clips: clips); ways(st.way ?? .auto); settings(st, one) } else { older(st) }
                if !covers(st, one) { note(L("The clip plays more than was measured.", "Klip hraje víc, než se změřilo.")) }
                again
            } else {
                note(L("Takes the shake out and zooms in a little, so no moving edge is seen.", "Odstraní třes a trochu přiblíží, aby nebyly vidět hýbající se okraje."))
                SteadySource(s: s, clips: clips)
                Button { s.measureShake(ids) } label: { Label(loc("Stabilize"), systemImage: "gyroscope") }.buttonStyle(Main())
            }
        }
    }
    private var again: some View { Button { s.measureShake(ids) } label: { Label(loc("Analyze again"), systemImage: "arrow.clockwise") }.buttonStyle(Plain()) }
    private func covers(_ st: Stabilization, _ c: Steered) -> Bool { guard let a = st.path.first?.t, let b = st.path.last?.t else { return true }; return c.from > a - 0.15 && c.to < b + 0.15 }
    private func ways(_ now: StabWay) -> some View { PickRow(title: L("Mode", "Režim"), value: now, all: StabWay.allCases.map { ($0, $0.name) }) { s.steadyWay($0, ids) } }

    @ViewBuilder private func settings(_ st: Stabilization, _ c: Steered) -> some View {
        let x = st.steady, usual = SteadySettings(), wobbles = st.motion?.wobbles ?? false
        // (a Stack's picture is composed, it has no lines of its own)
        let byHand = c.isStack && !wobbles ? nil : st.motion?.byHand
        SteadyZoom(st: st, aspect: c.aspect)
        dial(L("Strength", "Síla"), x.power, 0...1, usual.power) { $0.steady.power = $1 }
        if x.way != .tripod { dial(loc("Calmness"), x.calm, 0...1, usual.calm) { $0.steady.calm = $1 } }
        dial(L("Max zoom", "Největší zoom"), x.maxZoom, 0.03...0.5, usual.maxZoom) { $0.steady.maxZoom = $1 }
        Choice(pick: Binding { x.movingZoom } set: { v in set { $0.steady.movingZoom = v } }, all: [(false, loc("Constant zoom")), (true, loc("Moving zoom"))], wide: true)
        SwitchRow(title: loc("Fix wobble"), on: wobbles && x.fixWobble, note: loc(wobbles ? "Straightens the jelly look of quick moves" : "Not found by itself, try turning it on"), why: byHand == nil ? loc("No wobble found in this shot") : nil) { v in
            set { $0.steady.fixWobble = v; if v, $0.motion?.wobbles == false, let r = $0.motion?.byHand { $0.motion?.readout = r } }
        }
    }
    @ViewBuilder private func subject(_ c: Steered) -> some View {
        if let t = c.tracking {
            Dial(title: loc("Smoothness"), value: t.smooth, range: 0...1, zero: t.hold != nil ? 0 : 0.5, unit: "%", live: { v in s.preview(still: true) { [ids] q in q.steer(ids) { $1?.smooth = v } } }, done: { s.keepPreview(Tool.steady.name, still: true) })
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
