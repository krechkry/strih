import SwiftUI
@testable import Bombocut

// Tracking: a clip follows somebody or something in it, a text, a GIF, a picture or the area of an adjustment layer
// sticks to a place of the video. It is marked with the mouse in the picture, the way the iPhone does it with a finger.

/// One marking and following, from the first click to the end.
@MainActor @Observable
final class Follow {
    /// `subject`: the clip follows something in itself. `place`: the thing sticks to the video under it.
    enum Goal: Hashable { case subject, place }
    enum Phase { case mark, finding, adjust, going }
    /// What is selected.
    let id: UUID
    var goal: Goal { didSet { if goal != oldValue { (phase, box, lost) = (.mark, nil, nil) } } }
    /// Both, when it is a clip over another one.
    let goals: [Goal]
    var phase = Phase.mark
    /// Around what was marked, and around it while it is followed. In parts of the picture of the video.
    var box: CGRect?
    var live: CGRect?
    var part = 0.0
    /// Where it was lost, which way it was going and what waits after that.
    struct Lost { var forward: Bool; var rest: [TrackFix.Lost] }
    var lost: Lost?
    @ObservationIgnored fileprivate var task: Task<Void, Never>?
    @ObservationIgnored fileprivate var stop = Following.Stop()
    /// Boxes set by hand on single frames after it was lost.
    @ObservationIgnored fileprivate var byHand: [TrackSample] = []
    /// What this run has found so far, when it is stopped.
    @ObservationIgnored fileprivate var soFar: [TrackSample] = []
    @ObservationIgnored fileprivate var shown = Date.distantPast
    /// Where the playhead was when it began.
    @ObservationIgnored fileprivate var from = 0.0

    /// For stabilizing: what is followed stays in its place and the picture fills the frame.
    @ObservationIgnored fileprivate var steady = false

    init(_ id: UUID, _ goals: [Goal], _ first: Goal) { (self.id, self.goals, goal) = (id, goals, first) }

    /// Something was marked roughly: a click, or a box around it.
    func mark(_ r: CGRect, tap: Bool, _ s: Session) {
        guard phase == .mark || phase == .adjust else { return }
        let A = s.p.canvas.aspect, mid = CGPoint(x: r.midX, y: r.midY)
        if goal == .place {
            guard s.footageUnder(id, mid) != nil else { return Desk.shared.say(s.noFootage(id), bad: true) }
            box = tap ? Following.patch(mid, aspect: A) : r
            phase = .adjust
            return
        }
        guard let q = s.sight(id), let c = s.p.steered(id) else { return }
        let own = q.own(mid)
        guard own.x > 0, own.x < 1, own.y > 0, own.y < 1, let rough = tap ? CGRect(x: own.x - 0.01, y: own.y - 0.01, width: 0.02, height: 0.02) : q.own(r) else {
            return Desk.shared.say(L("Mark something in the picture of this clip.", "Označ něco v obraze tohohle klipu."), bad: true)
        }
        let t = c.own(s.stage.time)
        box = tap ? Following.patch(mid, aspect: A, side: 0.12) : r
        phase = .finding
        task?.cancel()
        task = Task {
            // (the system gets its eyes ready the first time, nobody waits for that for long)
            let found = await Self.first(within: 8) { try? await Analyzer.detectSubject(c.source, at: t, rough: rough) }
            guard !Task.isCancelled, phase == .finding else { return }
            // (nothing it knows: what was drawn counts, or a box around the click)
            let whole = CGRect(x: 0, y: 0, width: 1, height: 1)
            box = (found.map { q.seen($0) } ?? (tap ? Following.patch(mid, aspect: A, side: 0.3) : r)).intersection(whole)
            phase = .adjust
        }
    }
    /// What comes out, or nil when it takes too long. (It ends by itself later, nobody waits for it.)
    private static func first(within s: Double, _ go: @escaping @Sendable () async -> CGRect?) async -> CGRect? {
        final class Once: @unchecked Sendable {
            private let lock = NSLock()
            private var c: CheckedContinuation<CGRect?, Never>?
            init(_ c: CheckedContinuation<CGRect?, Never>) { self.c = c }
            func give(_ r: CGRect?) { let x = lock.withLock { let x = c; c = nil; return x }; x?.resume(returning: r) }
        }
        return await withCheckedContinuation { c in
            let once = Once(c)
            Task.detached(priority: .userInitiated) { once.give(await go()) }
            Task.detached { try? await Task.sleep(for: .seconds(s)); once.give(nil) }
        }
    }
    func again() { task?.cancel(); (phase, box) = (.mark, nil) }
}

extension Session {
    /// Something to follow for what is selected.
    var canFollow: Bool {
        guard picked.count == 1, let id = picked.first else { return false }
        if p.steered(id) != nil { return true }
        guard let o = p.overlays.first(where: { $0.id == id }) else { return false }
        return !o.isAdjustment || o.hasDrawnArea
    }
    var isFollowing: Bool { steeredPicks.contains { $0.tracking != nil } || pickedLayers.contains { $0.pin != nil } }

    fileprivate func footageUnder(_ id: UUID, _ x: CGPoint) -> Clip? {
        p.footage(at: stage.time, x, under: id) { LookStore.shared.state($0.id) ?? OverlayStore.shared.clipState($0.id) ?? $0.lookState }
    }
    fileprivate func noFootage(_ id: UUID) -> String {
        p.overlays.first { $0.id == id }?.isAdjustment == true ? loc("Put the adjustment layer over a video clip to track it") : loc("Put the overlay over a video clip to track it")
    }

    /// Marking begins. `again`: only this kind, something else is followed instead of what was.
    func startFollow(_ again: Follow.Goal? = nil, steady: Bool = false) {
        guard canFollow, let id = picked.first else { return }
        endFollow()
        let o = p.overlays.first { $0.id == id }, c = p.steered(id)
        stage.pause()
        dropPreview()
        show([id])
        var goals: [Follow.Goal] = c == nil ? [] : [.subject]
        let under = o != nil && [0.5, 0.1, 0.9].contains { x in [0.5, 0.1, 0.9].contains { y in footageUnder(id, CGPoint(x: x, y: y)) != nil } }
        if under { goals.append(.place) }
        guard !goals.isEmpty else { return Desk.shared.say(noFootage(id), bad: true) }
        if let again { goals = goals.filter { $0 == again } }
        guard !goals.isEmpty else { return Desk.shared.say(noFootage(id), bad: true) }
        // a clip over the whole picture follows what is in it, a small one or a logo sticks to what is under it
        let whole = c != nil && (sight(id).map { q in [0.03, 0.97].allSatisfy { x in [0.03, 0.97].allSatisfy { y in let z = q.own(CGPoint(x: x, y: y)); return z.x >= 0 && z.x <= 1 && z.y >= 0 && z.y <= 1 } } } ?? false)
        follow = Follow(id, goals, goals.count == 1 ? goals[0] : whole ? .subject : .place)
        follow?.steady = steady
        inPicture = .track(id)
        hideFollowed()
    }
    /// The thing that will stick isn't in the way while its place is marked.
    func hideFollowed() {
        let h = follow.flatMap { $0.goal == .place && $0.phase != .going ? $0.id : nil }
        guard OverlayStore.shared.hidden != h else { return }
        OverlayStore.shared.hidden = h
        stage.show(played(p))
    }
    /// Esc, another thing was picked or it plays: whatever was found stays.
    func endFollow() {
        guard let f = follow else { return }
        f.stop.set()
        f.task?.cancel()
        // (the way that was finished counts, and what was set by hand)
        let left = f.byHand + f.soFar, fresh = f.lost == nil && !f.soFar.isEmpty
        follow = nil
        OverlayStore.shared.hidden = nil
        guard !left.isEmpty, let c = p.steered(f.id) else { return }
        var t = c.tracking ?? Tracking(samples: [], anchor: left[0].t)
        if f.steady { t.standStill(cuts: c.isStack ? c.cuts : nil) }
        let all = Tracking.row((fresh ? [] : t.samples) + left)
        if all.count > 1 { keep(all, t, f.id) }
    }
    /// Enter, or the button by the picture.
    func goFollow() {
        guard let f = follow, f.phase == .adjust, let b = f.box, b.width > 0.004, b.height > 0.004 else { return }
        f.goal == .place ? stick(f, b) : followSubject(f, b)
    }
    private func keep(_ all: [TrackSample], _ was: Tracking, _ id: UUID) {
        change(Tool.track.name, still: true) { q in q.steer([id]) { var t = $1 ?? was; t.samples = all; $1 = t } }
    }

    // MARK: Something in the clip

    private func followSubject(_ f: Follow, _ b: CGRect) {
        if f.lost == nil { f.from = stage.time }
        guard let c = p.steered(f.id), let q = sight(f.id)?.own(b) else { return Desk.shared.say(L("The box has to be in the picture of the clip.", "Rámeček musí být v obraze klipu."), bad: true) }
        let at = c.own(stage.time)
        if c.isStack { f.byHand = []; return runStack(f, c, from: at, q) }
        if let l = f.lost {
            f.lost = nil
            run(f, c, from: at, q, [l.forward], l.rest, fresh: false)
        } else {
            f.byHand = []
            run(f, c, from: at, q, [true, false], [], fresh: true)
        }
    }
    /// From `at` both ways (or the one that is left) until it is lost. What was found is kept each time.
    private func run(_ f: Follow, _ c: Steered, from at: Double, _ box: CGRect, _ ways: [Bool], _ rest: [TrackFix.Lost], fresh: Bool) {
        (f.phase, f.part, f.live, f.soFar) = (.going, 0, sight(f.id)?.seen(box), [])
        let stop = f.stop, id = f.id
        f.task = job { [self] in
            do {
                var runs: [(way: Bool, run: TrackRun)] = [], left: [TrackFix.Lost] = []
                for (n, way) in ways.enumerated() {
                    if runs.contains(where: { $0.run.lostAt != nil }) { left.append(TrackFix.Lost(t: at, forward: way, box: box)); continue }
                    let end = way ? c.to : c.from, share = 1 / Double(ways.count)
                    let r = try await Task.detached(priority: .userInitiated) {
                        guard case .file(let file) = c.source else { throw CancellationError() }
                        return try await Analyzer.trackRun(file: file, from: at, to: end, box: box, memory: TrackMemory.frames, method: .current, stopWhenLost: true,
                                                    live: { t, b in Task { @MainActor in self.seeFollowed(f, c, t, b) } },
                                                    progress: { x in Task { @MainActor in f.part = (Double(n) + x) * share } }, isCancelled: { stop.isSet })
                    }.value
                    runs.append((way, r))
                    if follow === f { f.soFar += r.samples }
                }
                guard follow === f, let now = p.steered(id) else { return }
                f.soFar = []
                let done = runs.map(\.way), over = (done.contains(false) ? c.from : at)...(done.contains(true) ? c.to : at)
                var t = fresh ? Tracking(samples: [], mode: now.tracking.map { $0.mode == .off ? .center : $0.mode } ?? .center, smooth: now.tracking?.smooth ?? 0.5, anchor: at, noBorders: now.tracking?.noBorders) : now.tracking ?? Tracking(samples: [], anchor: at)
                t.samples = Tracking.row(t.samples + f.byHand)
                f.byHand = []
                if f.steady { t.standStill(cuts: c.isStack ? c.cuts : nil) }
                t = t.joined(runs.flatMap(\.run.samples), over: over)
                if t.samples.count > 1 { change(Tool.track.name, still: true) { [steady = f.steady] q in q.steer([id]) { $1 = t; if steady { $0?.use(.subject) } } } }
                let lost = runs.compactMap { r in r.run.lostAt.map { TrackFix.Lost(t: $0, forward: r.way) } } + left + rest
                guard follow === f else { return }
                guard let first = lost.first else { return followed(f) }
                if let b = first.box { return run(f, c, from: first.t, b, [first.forward], Array(lost.dropFirst()), fresh: false) }
                // the playhead waits where it was lost, with the last good box
                (f.phase, f.live, f.lost) = (.adjust, nil, .init(forward: first.forward, rest: Array(lost.dropFirst())))
                stage.seek(stage.grid(c.seen(first.t)))
                if let x = t.box(at: first.t) { f.box = sight(id)?.seen(CGRect(x: x.x - x.w / 2, y: x.y - x.h / 2, width: x.w, height: x.h)) }
            } catch {
                if !(error is CancellationError) { Desk.shared.say(inWords(error), bad: true) }
                if follow === f { inPicture = nil }
            }
        }
    }
    /// A whole Stack at once: after each of its cuts it is looked for again.
    private func runStack(_ f: Follow, _ c: Steered, from at: Double, _ box: CGRect) {
        (f.phase, f.part, f.live) = (.going, 0, sight(f.id)?.seen(box))
        let stop = f.stop, id = f.id
        f.task = job { [self] in
            do {
                let found = try await Task.detached(priority: .userInitiated) {
                    try await Analyzer.track(c.source, from: c.from, to: c.to, anchor: at, box: box, cuts: c.cuts, memory: TrackMemory.frames, method: .current, progress: { x in Task { @MainActor in f.part = x } }, isCancelled: { stop.isSet })
                }.value
                guard follow === f, let now = p.steered(id) else { return }
                var t = Tracking(samples: found, mode: now.tracking.map { $0.mode == .off ? .center : $0.mode } ?? .center, smooth: now.tracking?.smooth ?? 0.5, anchor: at, noBorders: now.tracking?.noBorders)
                if f.steady { t.standStill(cuts: c.isStack ? c.cuts : nil) }
                change(Tool.track.name, still: true) { [t, steady = f.steady] q in q.steer([id]) { $1 = t; if steady { $0?.use(.subject) } } }
                followed(f)
            } catch {
                if !(error is CancellationError) { Desk.shared.say(inWords(error), bad: true) }
                if follow === f { inPicture = nil }
            }
        }
    }
    /// The picture goes along with what is followed, some times a second.
    private func seeFollowed(_ f: Follow, _ c: Steered, _ t: Double, _ b: CGRect) {
        guard follow === f, f.phase == .going, Date().timeIntervalSince(f.shown) > 0.08 else { return }
        f.shown = Date()
        let at = c.seen(t)
        stage.seek(at)
        f.live = sight(f.id, at: at)?.seen(b)
    }
    private func followed(_ f: Follow) {
        if f.steady { learnHold(f.id) }
        inPicture = nil
        stage.seek(f.from)
        point(f.steady ? .steady : .track)
    }
    /// After it was lost: the box counts for this frame, then the next one shows.
    func stepFollow(_ d: Int) {
        guard let f = follow, f.lost != nil, let b = f.box, let c = p.steered(f.id), let q = sight(f.id)?.own(b) else { return }
        let at = c.own(stage.time)
        f.byHand = f.byHand.filter { abs($0.t - at) > 0.5 / 30 } + [TrackSample(t: at, x: q.midX, y: q.midY, w: q.width, h: q.height)]
        stage.seek(stage.grid(min(max(c.seen(c.from), stage.time + Double(d) * stage.frame), c.seen(c.to))))
    }

    // MARK: A place of the video

    private func stick(_ f: Follow, _ b: CGRect) {
        guard let o = p.overlays.first(where: { $0.id == f.id }), let c = footageUnder(f.id, CGPoint(x: b.midX, y: b.midY)), let start = p.clipStart(c.id), let q = sight(c.id)?.own(b) else { return Desk.shared.say(noFootage(f.id), bad: true) }
        f.from = stage.time
        let now = stage.time, at = c.retime.source(atLocal: min(max(0, now - start), c.duration)), (from, to) = Following.needed(c, start: start, o.start, o.end, anchor: at), stop = f.stop
        // picked again: it stays where it is seen now
        let here = o.pin != nil && o.keys.isEmpty ? OverlayStore.shared.shown(o, at: now) : nil
        (f.phase, f.part, f.live) = (.going, 0, b)
        hideFollowed()
        f.task = job { [self] in
            do {
                let found = try await Task.detached(priority: .userInitiated) {
                    try await Analyzer.pin(file: c.mediaFile, from: from, to: to, anchor: at, box: q, progress: { x in Task { @MainActor in f.part = x } }, isCancelled: { stop.isSet })
                }.value
                guard follow === f else { return }
                var pin = OverlayPin(media: c.mediaFile, ref: at, samples: found, box: q.size)
                if let was = o.pin { (pin.position, pin.rotation, pin.scale) = (was.position, was.rotation, was.scale) }
                change(Tool.track.name, still: true) { [pin, id = f.id] q in
                    try q.apply(.stick(layer: id, pin))
                    if let here, let k = q.overlays.firstIndex(where: { $0.id == id }) { q.overlays[k].transform = here }
                }
                followed(f)
            } catch {
                if !(error is CancellationError) { Desk.shared.say(inWords(error), bad: true) }
                if follow === f { inPicture = nil }
            }
        }
    }

    /// A thing that sticks got longer, or the clip under it was slipped: the part nobody has followed yet is followed
    /// quietly and joined to what is known.
    func fillPins() {
        guard follow == nil, draft == nil, !pinning else { return }
        let missing = OverlayStore.shared.missingPins
        guard !missing.isEmpty else { return }
        for o in p.overlays {
            guard let gap = missing[o.id], let pin = o.pin, let media = p.pinMedia(pin), let first = pin.samples.first, let last = pin.samples.last,
                  let long = p.footage.first(where: { $0.clip.mediaFile == media })?.clip.sourceDuration else { continue }
            let key = "\(o.id)/\(pin.ref)/\(Int((gap.low ?? 0) * 10))/\(Int((gap.high ?? 0) * 10))"
            guard pinsTried.insert(key).inserted else { continue }
            var ways: [(from: Double, to: Double, seed: PinSample)] = []
            if let a = gap.low, a < first.t { ways.append((max(0, a - 0.5), first.t, first)) }
            if let b = gap.high, b > last.t { ways.append((last.t, min(long, b + 0.5), last)) }
            guard !ways.isEmpty else { continue }
            pinning = true
            let id = o.id, side = CGSize(width: pin.box?.first ?? 0.15, height: pin.box?.last ?? 0.15)
            _ = job { [self, ways] in
                defer { pinning = false }
                var more: [PinSample] = []
                for w in ways {
                    let z = exp(w.seed.z), a = min(side.width * z, 0.9), b = min(side.height * z, 0.9)
                    let box = CGRect(x: min(max(w.seed.x - a / 2, 0), 1 - a), y: min(max(w.seed.y - b / 2, 0), 1 - b), width: a, height: b)
                    guard let got = try? await Task.detached(priority: .utility, operation: { try await Analyzer.pin(file: media, from: w.from, to: w.to, anchor: w.seed.t, box: box, progress: { _ in }, isCancelled: { false }) }).value else { continue }
                    more += got.filter { $0.t < first.t - 1e-3 || $0.t > last.t + 1e-3 }.map { PinSample(t: $0.t, x: $0.x, y: $0.y, a: $0.a + w.seed.a, z: $0.z + w.seed.z) }
                }
                guard !more.isEmpty else { return }
                await exported()
                let all = (pin.samples + more).sorted { $0.t < $1.t }
                let ok = fill(Tool.track.name) { q in
                    // (both halves of a split thing follow the same place)
                    for k in q.overlays.indices { if let x = q.overlays[k].pin, q.pinMedia(x) == media, abs(x.ref - pin.ref) < 1e-6, x.samples.count <= all.count, x.samples.first?.x == pin.samples.first?.x || q.overlays[k].id == id { q.overlays[k].pin?.samples = all } }
                }
                // (somebody was just doing something: once more after that)
                if !ok { pinsTried.remove(key) }
            }
            return
        }
    }
}

// MARK: - By the picture

/// What to do now, and the way on. Under the picture, like the line of a crop.
struct FollowLine: View {
    let s: Session, f: Follow
    var body: some View {
        HStack(spacing: 10) {
            switch f.phase {
            case .mark:
                if f.goals.count > 1 {
                    Choice(pick: Binding { f.goal } set: { f.goal = $0; s.hideFollowed() }, all: [(.subject, L("In this clip", "V tomhle klipu")), (.place, L("In the video under it", "Ve videu pod ním"))]).fixedSize()
                }
                say(hint)
                Button(loc("Cancel")) { s.inPicture = nil }.buttonStyle(Plain()).help("Esc")
            case .finding:
                ProgressView().controlSize(.small)
                say(loc("Finding it…"))
                Button(loc("Cancel")) { s.inPicture = nil }.buttonStyle(Plain()).help("Esc")
            case .adjust:
                say(f.lost == nil ? L("Fit the box, or mark something else.", "Dolaď rámeček, nebo označ něco jiného.") : L("Lost here. Mark it again and go on.", "Tady se to ztratilo. Označ to znovu a pokračuj."))
                if f.lost != nil {
                    HStack(spacing: 0) {
                        step("chevron.left", -1, loc("Previous frame"))
                        step("chevron.right", 1, loc("Next frame"))
                    }
                    Button(L("Enough", "Stačí")) { s.inPicture = nil }.buttonStyle(Plain()).help(L("Keeps what was followed so far. Esc", "Nechá, co se zatím našlo. Esc"))
                } else { Button(loc("Cancel")) { s.inPicture = nil }.buttonStyle(Plain()).help("Esc") }
                Button(f.lost == nil ? L("Follow", "Sledovat") : loc("Continue")) { s.goFollow() }.buttonStyle(Main()).help("Enter")
            case .going:
                say(L("Following…", "Sleduju…"))
                Bar(part: f.part).frame(width: 120)
                Text("\(Int(f.part * 100)) %").font(.system(size: 12).monospacedDigit()).foregroundStyle(Ink.soft).frame(width: 38, alignment: .trailing)
                Button(L("Stop", "Zrušit")) { s.inPicture = nil }.buttonStyle(Plain()).help("Esc")
            }
        }
        .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 7).frame(minHeight: 42)
        .background(RoundedRectangle(cornerRadius: 11).fill(Ink.control)).overlay(RoundedRectangle(cornerRadius: 11).stroke(Ink.line)).onTop("mode")
        .shadow(color: .black.opacity(0.25), radius: 14, y: 6)
    }
    private var hint: String {
        if f.goal == .subject { return L("Click what to follow, or draw a box around it.", "Klikni na to, co sledovat, nebo to orámuj.") }
        return s.p.overlays.first { $0.id == f.id }?.isAdjustment == true ? L("Click the place the area should go with, or draw a box around it.", "Klikni na místo, se kterým má oblast jet, nebo ho orámuj.")
            : L("Click the place it should stick to, or draw a box around it.", "Klikni na místo, kterého se má držet, nebo ho orámuj.")
    }
    private func say(_ t: String) -> some View { Text(t).font(.body13).lineLimit(1).fixedSize() }
    private func step(_ icon: String, _ d: Int, _ name: String) -> some View {
        Button { s.stepFollow(d) } label: { Image(systemName: icon).font(.system(size: 11, weight: .semibold)) }.buttonStyle(Plain(bare: true)).help(L("Keeps the box on this frame and shows another one", "Nechá rámeček na tomhle snímku a ukáže vedlejší")).accessibilityLabel(name)
    }
}

// MARK: - On the right

/// What the selected thing follows. There only once it follows something.
struct FollowPart: View {
    let s: Session, id: UUID
    var body: some View {
        let c = s.p.steered(id), o = s.p.overlays.first { $0.id == id }
        // (what holds a subject for Stabilize is set there)
        if let c, let t = c.tracking, !c.holds || c.stabilization == nil && s.added[id]?.contains(.steady) != true { subject(t, c) }
        if let pin = o?.pin { place(pin, o!, alone: c?.tracking == nil) }
    }

    private func set(_ body: @escaping (inout Tracking) -> Void) { s.change(Tool.track.name, still: true) { [id] q in q.steer([id]) { if var t = $1 { body(&t); $1 = t } } } }
    private func subject(_ t: Tracking, _ c: Steered) -> some View {
        Fold(tool: .track, remove: { s.change(L("Remove", "Odebrat") + ": " + Tool.track.name, still: true) { [id] in $0.steer([id]) { $1 = nil } } }) {
            PickRow(title: loc("Follow"), value: t.mode, all: [(.center, loc("Keep centered")), (.inPlace, loc("Keep in place")), (.off, loc("Off"))]) { v in set { $0.mode = v } }
            if t.mode != .off {
                PickRow(title: loc("Edges"), value: t.retain != nil ? 2 : t.noBorders == true ? 1 : 0, all: [(0, loc("Keep borders")), (1, loc("Fill, no borders")), (2, loc("Retain size"))]) { v in
                    let here = c.own(s.stage.time)
                    set { ($0.noBorders, $0.retain) = (v == 1 ? true : nil, v == 2 ? here : nil) }
                }
                if let r = t.retain { size(r, c) }
                Dial(title: loc("Smoothness"), value: t.smooth, range: 0...1, zero: 0.5, unit: "%", live: { v in s.preview(still: true) { [id] q in q.steer([id]) { $1?.smooth = v } } }, done: { s.keepPreview(loc("Smoothness"), still: true) })
            }
            Button { s.startFollow(.subject) } label: { Label(loc("Pick again"), systemImage: "viewfinder") }.buttonStyle(Plain())
        }
    }
    @ViewBuilder private func size(_ r: Double, _ c: Steered) -> some View {
        let on = abs(c.seen(r) - s.stage.time) < 0.5 / 30 + 1e-3
        if on { Text(loc("The subject keeps its size from this frame")).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true) }
        else { Button(L("Keep the size from this frame", "Držet velikost z tohohle snímku")) { let here = c.own(s.stage.time); set { $0.retain = here } }.buttonStyle(Plain()) }
    }

    private func pin(_ body: @escaping (inout OverlayPin) -> Void) { s.change(Tool.track.name, still: true) { [id] q in if let k = q.overlays.firstIndex(where: { $0.id == id }), var x = q.overlays[k].pin { body(&x); q.overlays[k].pin = x } } }
    private func place(_ x: OverlayPin, _ o: Overlay, alone: Bool) -> some View {
        let off = { s.change(L("Remove", "Odebrat") + ": " + Tool.track.name, still: true) { [id] q in try q.apply(.stick(layer: id, nil)) }; () }
        return Fold(title: L("Sticks to the video", "Drží se videa"), tool: alone ? .track : nil, remove: off) {
            SwitchRow(title: loc("Position"), on: x.position) { v in pin { $0.position = v } }
            SwitchRow(title: loc("Rotation"), on: x.rotation) { v in pin { $0.rotation = v } }
            SwitchRow(title: loc("Scale"), on: x.scale) { v in pin { $0.scale = v } }
            Text(o.isAdjustment ? L("Move or size the area whenever you want, it keeps going with its place.", "Oblast můžeš kdykoliv posunout i zvětšit, dál jede se svým místem.") : L("Move or size it whenever you want, it keeps holding on to its place.", "Kdykoliv to můžeš posunout i zvětšit, dál se to drží svého místa."))
                .font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
            Button { s.startFollow(.place) } label: { Label(loc("Pick again"), systemImage: "viewfinder") }.buttonStyle(Plain())
        }
    }
}
