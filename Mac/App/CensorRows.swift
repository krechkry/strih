import SwiftUI
@testable import Bombocut

// Covering a part of the picture: all of it, a drawn area that can follow what is under it, faces, eyes, whole people.

extension CensorFX {
    /// Only a part is covered, picked in this clip.
    var isAimed: Bool { faces || people || eyeBlur || track || target != nil }
}
extension Session {
    enum Hunt { case faces, eyes, area }
    /// The one censored clip that is in the picture now, with the second of its footage there.
    func censored(_ id: UUID) -> (clip: Clip, at: Double)? {
        guard let c = p.clipAnywhere(id), let a = p.clipStart(id) else { return nil }
        return (c, c.retime.source(atLocal: min(max(0, stage.time - a), c.duration)))
    }
    func hunt(_ h: Hunt, _ ids: Set<UUID>, _ k: FXKind) {
        switch h {
        case .faces: findFaces(ids, .censor)
        case .eyes: findFaces(ids, .censorBar, for: k)
        case .area: followArea(ids)
        }
    }
    /// The drawn area goes with what is under it. The picture stays.
    func followArea(_ ids: Set<UUID>) {
        let some = p.footage.map(\.clip).filter { c in ids.contains(c.id) && !c.still && c.fxs.first(.censor)?.censorSettings.area.drawn == true }
        guard !some.isEmpty, hunting == nil else { return }
        hunting = 0
        _ = job { [self] in
            defer { hunting = nil }
            for (n, c) in some.enumerated() {
                guard let x = c.fxs.first(.censor)?.censorSettings else { continue }
                do {
                    let t = try await Task.detached { try await CensorAnalysis.area(file: c.mediaFile, from: c.inPoint, to: c.outPoint, anchor: x.anchor, box: x.followed, progress: { f in Task { @MainActor in if self.hunting != nil { self.hunting = (Double(n) + f) / Double(some.count) } } }, isCancelled: { false }) }.value
                    change(L("Follow the area", "Sledovat oblast"), still: true) { q in q.editClips([c.id]) { c in if let k = c.fxs.firstIndex(where: { $0.kind == .censor }) { var y = c.fxs[k].censorSettings; y.areaTrack = t; c.fxs[k].censor = y } } }
                } catch { Desk.shared.say(inWords(error), bad: true) }
            }
        }
    }
}

struct CensorRows: View {
    let s: Session, f: ClipFX, ids: Set<UUID>
    let set: (@escaping (inout ClipFX) -> Void) -> Void
    private var c: CensorFX { f.censorSettings }
    private func put(_ b: @escaping (inout CensorFX) -> Void) { set { var n = $0.censorSettings; b(&n); $0.censor = n } }
    private var live: Bool { s.picksLayer }
    /// The footage it is on, when it is one clip that moves.
    private var one: (clip: Clip, at: Double)? { ids.count == 1 ? ids.first.flatMap { s.censored($0) }.flatMap { $0.clip.still ? nil : $0 } : nil }

    var body: some View {
        if f.kind == .censorBar { bar } else { blur }
        if let h = s.hunting {
            VStack(alignment: .leading, spacing: 4) { Text(L("Looking through the clip…", "Procházím klip…")).font(.small).foregroundStyle(Ink.soft); Bar(part: h) }
        }
    }
    @ViewBuilder private var bar: some View {
        BarColor(color: c.barColor) { v in put { $0.barColor = v } }
        if !live, let x = one { again(c.eyeState(file: x.clip.mediaFile, t0: x.clip.inPoint, t1: x.clip.outPoint), loc("Find eyes again")) { s.hunt(.eyes, ids, .censorBar) } }
    }
    @ViewBuilder private var blur: some View {
        PickRow(title: L("With", "Čím"), value: c.style, all: CensorStyle.allCases.map { ($0, loc($0.title)) }) { v in put { $0.style = v } }
        PickRow(title: L("Cover", "Zakrýt"), value: c.area, all: [(.none, L("Only what is below", "Jen co je níž")), (.whole, L("Whole picture", "Celý obraz")), (.rect, loc("Rectangle")), (.ellipse, loc("Ellipse"))]) { v in area(v) }
        if c.area.drawn {
            Text(L("Move it and size it in the picture.", "Posuneš a zvětšíš ho v obraze.")).font(.small).foregroundStyle(Ink.soft)
            if !live, let x = one {
                SwitchRow(title: loc("Follow the area"), on: c.track, note: loc("The area moves with what is under it, the picture stays still")) { v in put { $0.track = v }; if v { s.hunt(.area, ids, .censor) } }
                if c.track {
                    SwitchRow(title: loc("Pick what to follow"), on: c.target != nil, note: loc("A second box: put it on the thing to follow, the area keeps its own place")) { v in target(v) }
                    SwitchRow(title: loc("Grow and shrink with it"), on: c.scale) { v in put { $0.scale = v } }
                    again(c.areaState(file: x.clip.mediaFile, t0: x.clip.inPoint, t1: x.clip.outPoint), loc("Follow again")) { s.hunt(.area, ids, .censor) }
                }
            }
        }
        SwitchRow(title: loc("Censor faces"), on: c.faces) { v in only(\.faces, v); if v, !live { s.hunt(.faces, ids, .censor) } }
        if c.faces, !live, let x = one { again(c.faceState(file: x.clip.mediaFile, t0: x.clip.inPoint, t1: x.clip.outPoint), loc("Find faces again")) { s.hunt(.faces, ids, .censor) } }
        SwitchRow(title: loc("Censor people"), on: c.people) { v in only(\.people, v) }
        SwitchRow(title: loc("Blur only the eyes"), on: c.eyeBlur) { v in only(\.eyeBlur, v); if v, !live { s.hunt(.eyes, ids, .censor) } }
        if c.eyeBlur, !live, let x = one { again(c.eyeState(file: x.clip.mediaFile, t0: x.clip.inPoint, t1: x.clip.outPoint), loc("Find eyes again")) { s.hunt(.eyes, ids, .censor) } }
    }
    /// The clip got longer or the box was moved since: it has to look once more.
    @ViewBuilder private func again(_ st: CensorTrackState, _ name: String, _ go: @escaping () -> Void) -> some View {
        if st != .ready, s.hunting == nil { Button { go() } label: { Label(st == .none ? loc("Analyze") : name, systemImage: "viewfinder") }.buttonStyle(Plain()).help(loc(st == .none ? "Not analyzed yet." : "The clip or the area changed since the last analysis.")) }
    }
    private func area(_ a: CensorArea) {
        let at = one?.at ?? 0
        put { c in
            if a.drawn, !c.area.drawn { c.anchor = at }
            c.area = a
            if a == .whole { (c.faces, c.people, c.eyes, c.eyeBlur) = (false, false, false, false) }
            if !a.drawn { (c.track, c.target, c.boxAt) = (false, nil, nil) }
        }
    }
    /// One of the things that are found. With the whole picture covered nothing of it would be seen.
    private func only(_ k: WritableKeyPath<CensorFX, Bool>, _ on: Bool) {
        put { c in
            c[keyPath: k] = on
            if on, c.area == .whole { c.area = .none }
            if !on, !c.faces, !c.people, !c.eyes, !c.eyeBlur, c.area == .none { c.area = .whole }
        }
    }
    private func target(_ on: Bool) {
        guard let x = one else { return }
        put { c in
            let here = CensorBox(c.areaBox(at: x.at, file: x.clip.mediaFile)).tidy
            c.box = here
            (c.target, c.anchor, c.boxAt) = (on ? here : nil, x.at, on ? x.at : nil)
        }
        s.hunt(.area, ids, .censor)
    }
}
private struct BarColor: View {
    let color: RGBA, set: (RGBA) -> Void
    @State private var now: RGBA?
    var body: some View { ColorRow(title: L("Color", "Barva"), color: now ?? color, live: { now = $0 }, done: { if let c = now { set(c) }; now = nil }) }
}

// MARK: - The area in the picture

/// The covered area and, when it follows something else, the box on that thing: moved and sized with the mouse.
@MainActor
final class CensorHand: PictureHand {
    let s: Session
    init(s: Session) { self.s = s }
    private var held: (target: Bool, ex: Int, ey: Int, was: CGRect, from: CGPoint, moved: Bool)?

    /// What is censored now with a drawn area, and how its picture lies.
    static func shown(_ s: Session) -> (id: UUID, c: CensorFX, file: String?, at: Double, sight: Sight?)? {
        guard !s.stage.playing, s.inPicture == nil, s.picked.count == 1, s.shownPage == .adjust, let id = s.picked.first, let x = s.p.looks([id]).first?.fxs.first(.censor)?.censorSettings, x.area.drawn, !s.isAway([id]) else { return nil }
        if let o = s.p.overlays.first(where: { $0.id == id }), o.isAdjustment { return (id, x, nil, 0, nil) }
        guard let c = s.censored(id), let q = s.sight(id) else { return nil }
        return (id, x, c.clip.mediaFile, c.at, q)
    }
    private func boxes(_ r: CGRect) -> (area: CGRect, target: CGRect?)? {
        guard let x = Self.shown(s) else { return nil }
        func put(_ b: CGRect) -> CGRect { r.points(x.sight?.seen(b) ?? b) }
        let t = x.c.track && x.c.target != nil ? x.c.target!.rect : nil
        return (put(x.c.areaBox(at: x.at, file: x.file)), t.map(put))
    }
    private func grips(_ b: CGRect) -> [CGPoint] { CGRect.edges.map { ex, ey in CGPoint(x: b.midX + Double(ex) * b.width / 2, y: b.midY + Double(ey) * b.height / 2) } }

    func down(_ m: CGPoint, in r: CGRect, _ e: Press) -> Bool {
        guard let b = boxes(r) else { return false }
        for (t, q) in [(true, b.target), (false, b.area)] {
            guard let q else { continue }
            let g = grips(q)
            if let n = g.indices.min(by: { g[$0].far(m) < g[$1].far(m) }), g[n].far(m) < 11 { held = (t, CGRect.edges[n].0, CGRect.edges[n].1, q, m, false); return true }
            if q.contains(m) { held = (t, 0, 0, q, m, false); return true }
        }
        return false
    }
    func dragged(_ m: CGPoint, in r: CGRect, _ e: Press) {
        guard var h = held, let x = Self.shown(s) else { return }
        if !h.moved, h.from.far(m) < 3 { return }
        h.moved = true
        held = h
        var b = h.was
        if h.ex == 0, h.ey == 0 { b = b.offsetBy(dx: m.x - h.from.x, dy: m.y - h.from.y) } else {
            let a = [h.ex < 0 ? m.x : b.minX, h.ex > 0 ? m.x : b.maxX].sorted(), v = [h.ey < 0 ? m.y : b.minY, h.ey > 0 ? m.y : b.maxY].sorted()
            b = CGRect(x: a[0], y: v[0], width: max(10, a[1] - a[0]), height: max(10, v[1] - v[0]))
        }
        let q = r.parts(b)
        guard let own = x.sight == nil ? q : x.sight?.own(q) else { return }
        s.preview(still: true) { p in
            p.eachLook([x.id]) { l in
                guard let k = l.fxs.firstIndex(where: { $0.kind == .censor }) else { return }
                var c = l.fxs[k].censorSettings
                if h.target { (c.target, c.anchor) = (CensorBox(own).tidy, x.at) } else {
                    c.box = CensorBox(own).tidy
                    if c.target == nil { c.anchor = x.at } else { c.boxAt = x.at }
                }
                l.fxs[k].censor = c
            }
        }
    }
    func up(_ m: CGPoint, in r: CGRect, _ e: Press) {
        defer { held = nil }
        guard let h = held, h.moved, let x = Self.shown(s) else { return }
        s.keepPreview(loc(FXKind.censor.name), still: true)
        // (what it follows was moved: look once more)
        if x.c.track, x.file != nil, h.target || x.c.target == nil { s.hunt(.area, [x.id], .censor) }
    }
    func marks(in r: CGRect) -> HandMarks {
        var k = HandMarks()
        guard let b = boxes(r), let x = Self.shown(s) else { return k }
        if x.c.area == .ellipse { k.line.addEllipse(in: b.area) } else { k.line.addRect(b.area) }
        k.dots.grips(grips(b.area))
        if let t = b.target { k.dashes.addRect(t); k.dots.grips(grips(t)) }
        return k
    }
    func cursors(in r: CGRect) -> [(CGRect, NSCursor)] {
        guard let b = boxes(r) else { return [] }
        var out: [(CGRect, NSCursor)] = []
        for q in [b.area, b.target].compactMap({ $0 }) {
            out.append((q.insetBy(dx: 7, dy: 7), .openHand))
            for (n, g) in grips(q).enumerated() { out.append((CGRect(x: g.x - 9, y: g.y - 9, width: 18, height: 18), CGRect.cursor(CGRect.edges[n].0, CGRect.edges[n].1))) }
        }
        return out
    }
}
