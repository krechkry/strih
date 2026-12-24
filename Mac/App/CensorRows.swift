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
        for id in ids where p.clipAnywhere(id)?.still == false {
            search("\(id)area", id) { [self] c, stop, told in
                guard let x = c.fxs.first(.censor)?.censorSettings, x.area.drawn else { return }
                let t = try await Task.detached { try await CensorAnalysis.area(file: c.mediaFile, from: c.inPoint, to: c.outPoint, anchor: x.anchor, box: x.followed, progress: told, isCancelled: { stop.isSet }) }.value
                await exported()
                guard !stop.isSet else { return }
                change(L("Follow the area", "Sledovat oblast"), still: true) { q in q.editClips([id]) { c in if let k = c.fxs.firstIndex(where: { $0.kind == .censor }) { var y = c.fxs[k].censorSettings; y.areaTrack = t; c.fxs[k].censor = y } } }
            }
        }
    }
}

/// What of censoring isn't a plain setting: the area, what is looked for and what was found.
struct CensorRows: View {
    let s: Session, f: ClipFX, ids: Set<UUID>, part: FXRow.CensorPart
    let set: (@escaping (inout ClipFX) -> Void) -> Void
    private var c: CensorFX { f.censorSettings }
    private func put(_ b: @escaping (inout CensorFX) -> Void) { set { var n = $0.censorSettings; b(&n); $0.censor = n } }
    private var live: Bool { s.picksLayer }
    /// The footage it is on, when it is one clip that moves.
    private var one: (clip: Clip, at: Double)? { ids.count == 1 ? ids.first.flatMap { s.censored($0) }.flatMap { $0.clip.still ? nil : $0 } : nil }

    var body: some View {
        switch part {
        case .area: drawn
        case .found: found; if f.kind == .censor { looking }
        case .eyes:
            if !live, let x = one { again(c.eyeState(file: x.clip.mediaFile, t0: x.clip.inPoint, t1: x.clip.outPoint), loc("Find eyes again")) { s.hunt(.eyes, ids, .censorBar) } }
            looking
        }
    }
    @ViewBuilder private var looking: some View {
        if let h = s.hunting {
            VStack(alignment: .leading, spacing: 4) { Text(L("Looking through the clip…", "Procházím klip…")).font(.small).foregroundStyle(Ink.soft); Bar(part: h) }
        }
    }
    @ViewBuilder private var drawn: some View {
        // (with only faces covered no area is picked, as on the iPhone)
        PickRow(title: loc("Area"), value: c.area, all: (c.area == .none ? [(.none, L("Only what is below", "Jen co je níž"))] : []) + [CensorArea.whole, .rect, .ellipse].map { ($0, loc($0.title)) }) { v in area(v) }
        if c.area.drawn {
            Text(loc("Move and resize the area on the picture.")).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
            if !live, let x = one {
                SwitchRow(title: loc("Follow the area"), on: c.track, note: loc("The area moves with what is under it, the picture stays still")) { v in put { $0.track = v }; if v { s.hunt(.area, ids, .censor) } }
                if c.track {
                    SwitchRow(title: loc("Pick what to follow"), on: c.target != nil, note: loc("A second box: put it on the thing to follow, the area keeps its own place")) { v in target(v) }
                    SwitchRow(title: loc("Grow and shrink with it"), on: c.scale, note: loc("Off: the area keeps its size and only moves")) { v in put { $0.scale = v } }
                    again(c.areaState(file: x.clip.mediaFile, t0: x.clip.inPoint, t1: x.clip.outPoint), loc("Follow again")) { s.hunt(.area, ids, .censor) }
                }
            }
        }
    }
    /// What is looked for. Faces and eyes only where there is footage to look through, people in any picture.
    @ViewBuilder private var found: some View {
        let moves = live || !s.pickedClips.filter({ !$0.still }).isEmpty
        if moves {
            SwitchRow(title: loc("Censor faces"), on: c.faces, note: loc(live ? "Finds the faces in the picture under the layer, frame by frame" : "Finds every face in the clip and covers each one as it moves")) { v in only(\.faces, v); if v, !live { s.hunt(.faces, ids, .censor) } }
            if c.faces, !live, let x = one { again(c.faceState(file: x.clip.mediaFile, t0: x.clip.inPoint, t1: x.clip.outPoint), loc("Find faces again")) { s.hunt(.faces, ids, .censor) } }
        }
        SwitchRow(title: loc("Censor people"), on: c.people, note: loc("Covers whole people, frame by frame")) { v in only(\.people, v) }
        if moves {
            SwitchRow(title: loc("Blur only the eyes"), on: c.eyeBlur, note: loc("Squares or blur over the eyes of every person, cat and dog")) { v in only(\.eyeBlur, v); if v, !live { s.hunt(.eyes, ids, .censor) } }
            if c.eyeBlur, !live, let x = one { again(c.eyeState(file: x.clip.mediaFile, t0: x.clip.inPoint, t1: x.clip.outPoint), loc("Find eyes again")) { s.hunt(.eyes, ids, .censor) } }
        }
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
        // (a new box is put on something first, then it is looked for)
        if !on { s.hunt(.area, ids, .censor) }
    }
}
// MARK: - The area in the picture

/// The covered area and, when it follows something else, the box on that thing: moved and sized with the mouse.
@MainActor
final class CensorHand: PictureHand {
    let s: Session
    init(s: Session) { self.s = s }
    /// In parts of the footage: so it fits on a turned picture too.
    private var held: (target: Bool, ex: Int, ey: Int, was: CGRect, from: CGPoint, at: CGPoint, moved: Bool)?

    struct Shown { var id: UUID, c: CensorFX, file: String? = nil, at = 0.0, sight: Sight? = nil }
    /// What is censored now with a drawn area, and how its picture lies (nil: the finished frame).
    static func shown(_ s: Session) -> Shown? {
        guard !s.stage.playing, s.inPicture == nil, s.picked.count == 1, s.shownPage == .adjust, let id = s.picked.first, let x = s.p.looks([id]).first?.fxs.first(.censor)?.censorSettings, x.area.drawn, !s.isAway([id]) else { return nil }
        if let o = s.p.overlays.first(where: { $0.id == id }), o.isAdjustment { return Shown(id: id, c: x) }
        guard let q = s.sight(id) else { return nil }
        if let c = s.censored(id) { return Shown(id: id, c: x, file: c.clip.mediaFile, at: c.at, sight: q) }
        guard let o = s.p.overlays.first(where: { $0.id == id }) else { return nil }
        return Shown(id: id, c: x, file: o.kind.mediaFile, at: o.sourceTime(at: s.stage.time), sight: q)
    }
    private func seen(_ x: Shown, _ r: CGRect, _ p: CGPoint) -> CGPoint { r.point(x.sight?.seen(p) ?? p) }
    private func own(_ x: Shown, _ r: CGRect, _ m: CGPoint) -> CGPoint { let q = r.part(m); return x.sight?.own(q) ?? q }
    private func area(_ x: Shown) -> CGRect { x.c.areaBox(at: x.at, file: x.file) }
    private func target(_ x: Shown) -> CGRect? { x.c.track ? x.c.targetBox(at: x.at, file: x.file) : nil }
    private func grips(_ x: Shown, _ r: CGRect, _ b: CGRect) -> [CGPoint] { CGRect.edges.map { ex, ey in seen(x, r, CGPoint(x: b.midX + Double(ex) * b.width / 2, y: b.midY + Double(ey) * b.height / 2)) } }

    func down(_ m: CGPoint, in r: CGRect, _ e: Press) -> Bool {
        guard let x = Self.shown(s) else { return false }
        let o = own(x, r, m)
        for (t, q) in [(true, target(x)), (false, area(x))] {
            guard let q else { continue }
            let g = grips(x, r, q)
            if let n = g.indices.min(by: { g[$0].far(m) < g[$1].far(m) }), g[n].far(m) < 11 { held = (t, CGRect.edges[n].0, CGRect.edges[n].1, q, o, m, false); return true }
            if q.contains(o) { held = (t, 0, 0, q, o, m, false); return true }
        }
        return false
    }
    func dragged(_ m: CGPoint, in r: CGRect, _ e: Press) {
        guard var h = held, let x = Self.shown(s) else { return }
        if !h.moved, h.at.far(m) < 3 { return }
        h.moved = true
        held = h
        let o = own(x, r, m)
        var b = h.was
        if h.ex == 0, h.ey == 0 { b = b.offsetBy(dx: o.x - h.from.x, dy: o.y - h.from.y) } else {
            let a = [h.ex < 0 ? o.x : b.minX, h.ex > 0 ? o.x : b.maxX].map { min(1, max(0, $0)) }.sorted(), v = [h.ey < 0 ? o.y : b.minY, h.ey > 0 ? o.y : b.maxY].map { min(1, max(0, $0)) }.sorted()
            b = CGRect(x: a[0], y: v[0], width: a[1] - a[0], height: v[1] - v[0])
        }
        // (kept on the picture with its size, not cut off at its edge)
        let new = CensorBox(b).tidy
        s.preview(still: true) { p in
            p.eachLook([x.id]) { l in
                guard let k = l.fxs.firstIndex(where: { $0.kind == .censor }) else { return }
                var c = l.fxs[k].censorSettings
                if h.target { (c.target, c.anchor) = (new, x.at) } else {
                    c.box = new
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
        if x.c.track, h.target || x.c.target == nil { s.hunt(.area, [x.id], .censor) }
    }
    func marks(in r: CGRect) -> HandMarks {
        var k = HandMarks()
        guard let x = Self.shown(s) else { return k }
        let b = area(x)
        func corners(_ b: CGRect) -> [CGPoint] { [CGPoint(x: b.minX, y: b.minY), CGPoint(x: b.maxX, y: b.minY), CGPoint(x: b.maxX, y: b.maxY), CGPoint(x: b.minX, y: b.maxY)].map { seen(x, r, $0) } }
        k.line.addLines(between: x.c.area == .ellipse ? (0..<72).map { i in let a = Double(i) / 36 * .pi; return seen(x, r, CGPoint(x: b.midX + cos(a) * b.width / 2, y: b.midY + sin(a) * b.height / 2)) } : corners(b))
        k.line.closeSubpath()
        k.dots.grips(grips(x, r, b))
        if let t = target(x) { k.dashes.addLines(between: corners(t)); k.dashes.closeSubpath(); k.dots.grips(grips(x, r, t)) }
        return k
    }
    func cursors(in r: CGRect) -> [(CGRect, NSCursor)] {
        guard let x = Self.shown(s) else { return [] }
        var out: [(CGRect, NSCursor)] = []
        for q in [area(x), target(x)].compactMap({ $0 }) {
            let g = grips(x, r, q), a = g.map(\.x), b = g.map(\.y)
            out.append((CGRect(x: a.min()!, y: b.min()!, width: a.max()! - a.min()!, height: b.max()! - b.min()!).insetBy(dx: 7, dy: 7), .openHand))
            for (n, g) in g.enumerated() { out.append((CGRect(x: g.x - 9, y: g.y - 9, width: 18, height: 18), CGRect.cursor(CGRect.edges[n].0, CGRect.edges[n].1))) }
        }
        return out
    }
}
