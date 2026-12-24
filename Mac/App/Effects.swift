import AVFoundation
import SwiftUI
@testable import Bombocut

// MARK: - Putting them on

extension Session {
    /// The cut a transition would go on: at the start of the selected clip, otherwise the nearest one on any track.
    var joint: Project.Joint? { joint(near: stage.time) }
    func joint(near t: Double, on lane: Int? = nil) -> Project.Joint? {
        let shut = Set(p.joints.map(\.lane)).filter { p.lockedLane($0) }, all = p.joints.filter { (lane == nil || $0.lane == lane) && !shut.contains($0.lane) }
        if lane == nil, let id = pickedCut, let j = all.first(where: { $0.id == id }) { return j }
        // (a Stack: the cut before its first clip, or the one after its last)
        if lane == nil, let x = pickedStack, let r = p.stackRange(x) {
            if let j = all.first(where: { $0.id == p.clips[r.lowerBound].id }) { return j }
            if r.upperBound + 1 < p.clips.count, let j = all.first(where: { $0.id == p.clips[r.upperBound + 1].id }) { return j }
        }
        if lane == nil, picked.count == 1, let j = all.first(where: { picked.contains($0.id) }) { return j }
        // (a cut of the track the selected clip lies on comes before the others)
        let own = lane == nil ? Set(p.overlayLanes.filter { picked.contains($0.key) }.values).union(p.clips.contains { picked.contains($0.id) } ? [1] : []) : []
        let near = all.filter { own.contains($0.lane) }
        return (near.isEmpty ? all : near).min { (abs($0.time - t), -$0.lane) < (abs($1.time - t), -$1.lane) }
    }

    private func with(_ id: String?) -> (LookFilter?) -> LookFilter? {
        { was in id.map { i in var f = FilterLibrary.pick(i); if let k = was?.strength { f.strength = k }; return f } }
    }
    func tryLook(_ id: String?) {
        guard !stage.playing else { return }
        let ids = aimed, f = with(id)
        if let r = coat {
            guard id != nil || coatLayer != nil else { return }
            return tryDress(r) { $0.filter = f($0.filter) }
        }
        preview(still: true) { $0.eachLook(ids) { $0.filter = f($0.filter) } }
    }
    func look(_ id: String?, on: Set<UUID>? = nil) {
        let r = on == nil ? coat : nil, layer = r == nil ? nil : coatLayer
        let ids = on ?? layer.map { [$0.id] } ?? aimed, f = with(id), what = id == nil ? L("Filter off", "Filtr pryč") : "\(Tool.oneFilter) \(FilterLibrary.def(id!).map { loc($0.name) } ?? "")"
        guard id != nil else {
            if r != nil, layer == nil { return sayNoLayer() }
            undress(ids, what) { $0.filter = nil }
            return
        }
        if let r { return dress(r, what) { $0.filter = f($0.filter) } }
        change(what, still: true) { $0.eachLook(ids) { $0.filter = f($0.filter) } }
        if picked.isDisjoint(with: ids) { picked = ids }
    }
    /// Nothing lies over the marked part, so there is nothing to take off: clips are changed when they are picked.
    private func sayNoLayer() {
        Desk.shared.say(L("There is nothing over the marked part. To change the clips themselves, select them.", "Přes označený úsek nic není. Když chceš změnit samotné klipy, vyber je."))
    }
    func lookEverywhere(_ f: LookFilter) {
        let r = part, ids = r.map { Set(pictures(in: $0).map(\.id)) } ?? Set(p.footage.map(\.clip.id))
        change(r == nil ? L("Filter on the whole video", "Filtr na celé video") : L("Filter on the marked part", "Filtr na označený úsek"), still: true) { q in q.eachLook(ids) { $0.filter = f } }
        sayWhole(ids, r)
    }

    func addLUTs(_ urls: [URL]) {
        let n = LUTLibrary.add(urls)
        if n > 0 { UserDefaults.standard.set(0, forKey: "macEffects"); lutsAdded += 1 }
        Desk.shared.say(n == 0 ? L("This LUT can't be read. It has to be a .cube file.", "Tenhle LUT nejde přečíst. Musí to být soubor .cube.") : Tongue.count(n, ("LUT is", "LUTs are"), ("LUT je", "LUTy jsou", "LUTů je")) + L(" in My LUTs and looks.", " v Moje LUTy a looky."), bad: n == 0)
    }

    func transition(_ c: CutTransition?, at id: UUID? = nil) {
        if id == nil, let some = cutsInPart {
            guard !some.isEmpty else { return Desk.shared.say(L("There is no cut in the marked part.", "V označeném úseku žádný střih není."), bad: true) }
            return transitions(c, on: some)
        }
        guard let id = id ?? joint?.id else { return Desk.shared.say(L("A transition needs two clips next to each other.", "Přechod potřebuje dva klipy vedle sebe."), bad: true) }
        let long = trackEnds
        arrange(c == nil ? L("Transition off", "Přechod pryč") : L("Transition \(c!.name)", "Přechod \(c!.name)")) { try $0.setCut(id, c) }
        sayShorter(long)
        if let c { Session.used(c) }
        if let start = p.joints.first(where: { $0.id == id })?.time, c != nil {
            pickCut(before: id)
            // a look at it right away
            let a = max(0, start - (c!.duration / 2 + 0.6))
            Task { await stage.settled(); stage.play(from: a, to: start + c!.duration / 2 + 0.6) }
        }
    }
    /// Where the picture tracks end.
    private var trackEnds: [Int: Double] { p.picture.lanes.compactMapValues { $0.last?.end } }
    /// A transition needs footage behind the cut. Where there is none the clips overlap and what comes after moves up.
    private func sayShorter(_ was: [Int: Double]) { if let t = shorter(was) { Desk.shared.say(t) } }
    private func shorter(_ was: [Int: Double]) -> String? {
        let now = trackEnds, d = was.map { $0.value - (now[$0.key] ?? $0.value) }.max() ?? 0
        guard d > 0.02 else { return nil }
        let n = String(format: "%.1f", d).replacingOccurrences(of: ".", with: L(".", ","))
        return L("There is no spare footage at the cut, so the clips overlap and the rest came \(n) s sooner.", "Záběry nemají za střihem nic navíc, proto se překryjí a zbytek se posunul o \(n) s dřív.")
    }
    /// On all cuts, or on all of them in the marked part.
    func transitionEverywhere(_ c: CutTransition) {
        if let r = part { return transitions(c, on: cuts(in: r)) }
        let long = trackEnds, ids = Set(openJoints.map(\.id))
        defer { sayShorter(long) }
        arrange(L("Transition on all cuts", "Přechod na všechny střihy")) { q in
            for j in q.joints where ids.contains(j.id) && !q.lockedLane(j.lane) { try q.setCut(j.id, c) }
        }
    }
    /// On these cuts of the marked part at once. nil takes them off.
    private func transitions(_ c: CutTransition?, on some: [Project.Joint]) {
        let long = trackEnds, ids = some.map(\.id), n = some.count, shut = p.locked
        following {
            arrange(c == nil ? L("Transitions off", "Přechody pryč") : L("Transition \(c!.name) in the marked part", "Přechod \(c!.name) v označeném úseku")) { q in
                let there = Set(q.joints.map(\.id)), was = q
                for id in ids where there.contains(id) { try q.setCut(id, c) }
                q.keepLooks(since: was, but: shut)
            }
        }
        guard Desk.shared.says?.bad != true else { return }
        Desk.shared.say((c == nil ? L("Transitions in the marked part are off.", "Přechody v označeném úseku jsou pryč.")
            : L("\(c!.name) is on \(Tongue.count(n, ("cut", "cuts"), ("", "", ""))) in the marked part.", "\(c!.name): \(Tongue.count(n, ("", ""), ("střih", "střihy", "střihů"))) v označeném úseku."))
            + (shorter(long).map { " " + $0 } ?? ""))
        if let c, let t = p.joints.first(where: { $0.id == ids[0] })?.time {
            Task { await stage.settled(); stage.play(from: max(0, t - c.duration / 2 - 0.6), to: t + c.duration / 2 + 0.6) }
        }
    }

    /// On, or off when all of them have it.
    func effect(_ k: FXKind, on: Set<UUID>? = nil) {
        let text = on == nil ? lettered : [], r = on == nil && text.isEmpty ? coat : nil, layer = r == nil ? nil : coatLayer
        let ids = on ?? layer.map { [$0.id] } ?? (r == nil ? text.isEmpty ? aimed : text : [])
        guard !ids.isEmpty || r != nil else { return }
        guard on != nil || fits(k) else { return Desk.shared.say(L("\(loc(k.name)) doesn't work on this.", "\(loc(k.name)) na tomhle nefunguje."), bad: true) }
        let has = !ids.isEmpty && p.looks(ids).allSatisfy { $0.fxs.contains { $0.kind == k } }, plain = ClipFX.remembered(k), aimed = k.isCensorOfFaces(plain)
        // (faces are found in footage and under an adjustment layer, a text or a drawn thing is covered whole)
        let faces = Set(p.footage.filter { !$0.clip.still }.map(\.clip.id) + p.overlays.filter(\.isAdjustment).map(\.id))
        if has { return undress(ids, L("Effect off", "Efekt pryč")) { $0.fxs.removeAll { $0.kind == k } } }
        let what = L("Effect \(loc(k.name))", "Efekt \(loc(k.name))"), put: (inout Looks) -> Void = { x in if !x.fxs.contains(where: { $0.kind == k }) { x.fxs.append(r != nil || faces.contains(x.id) ? aimed : plain) } }
        if let r { return dress(r, what, put) }
        change(what, still: true) { $0.eachLook(ids, put) }
        if picked.isDisjoint(with: ids) { picked = ids }
        if k == .censor || k == .censorBar { findFaces(ids, k) }
    }

    /// Finds the faces (or the eyes) in the footage, so the squares sit on them.
    /// `owner`: the effect it is for (eyes are looked for by the bar and by squares over the eyes).
    func findFaces(_ ids: Set<UUID>, _ k: FXKind, for owner: FXKind? = nil) {
        let owner = owner ?? k, some = p.footage.map(\.clip).filter { ids.contains($0.id) && !$0.still }.map(\.id)
        for (n, id) in some.enumerated() {
            search("\(id)\(k)\(owner)", id) { [self] c, stop, told in
                var faces: CensorFaceTrack?, eyes: CensorEyeTrack?
                if k == .censorBar { eyes = try await Task.detached { try await CensorAnalysis.eyes(file: c.mediaFile, from: c.inPoint, to: c.outPoint, progress: told, isCancelled: { stop.isSet }) }.value }
                else { faces = try await Task.detached { try await CensorAnalysis.faces(file: c.mediaFile, from: c.inPoint, to: c.outPoint, progress: told, isCancelled: { stop.isSet }) }.value }
                await exported()
                guard !stop.isSet else { return }
                if faces?.faces.isEmpty ?? true, eyes?.eyes.isEmpty ?? true, n == some.count - 1 { Desk.shared.say(k == .censorBar ? L("I found no eyes in it.", "Žádné oči jsem v tom nenašel.") : L("I found no face in it.", "Žádnou tvář jsem v tom nenašel."), bad: true) }
                change(L("Follow the faces", "Sledovat tváře"), still: true) { [faces, eyes] q in
                    q.editClips([id]) { c in
                        guard let n = c.fxs.firstIndex(where: { $0.kind == owner }) else { return }
                        var x = c.fxs[n].censorSettings
                        if let faces { x.faceTrack = faces }
                        if let eyes { x.eyeTrack = eyes }
                        c.fxs[n].censor = x
                    }
                }
            }
        }
    }
}

/// Searches through footage, one after another. The same one asked for again takes the place of the older one.
@MainActor
final class Searches {
    fileprivate var stops: [String: (stop: Following.Stop, clip: UUID)] = [:]
    fileprivate var last: Task<Void, Never>?
    func stop(_ gone: (UUID) -> Bool = { _ in true }) { for (k, x) in stops where gone(x.clip) { x.stop.set(); stops[k] = nil } }
}
extension Session {
    /// `body` gets the clip as it is when its turn comes.
    func search(_ key: String, _ id: UUID, _ body: @escaping (Clip, Following.Stop, @escaping @Sendable (Double) -> Void) async throws -> Void) {
        let stop = Following.Stop(), all = searches, before = all.last
        all.stops[key]?.stop.set()
        all.stops[key] = (stop, id)
        if hunting == nil { hunting = 0 }
        all.last = job { [self] in
            await before?.value
            defer { if all.stops[key]?.stop === stop { all.stops[key] = nil }; if all.stops.isEmpty { hunting = nil } }
            guard !stop.isSet, let c = p.clipAnywhere(id) else { return }
            hunting = 0
            do { try await body(c, stop) { f in Task { @MainActor in if !stop.isSet, self.hunting != nil { self.hunting = f } } } } catch { if !(error is CancellationError), !stop.isSet { Desk.shared.say(inWords(error), bad: true) } }
        }
    }
    /// While a video is being made nothing may change: what was found waits until it is done.
    func exported() async { while export?.running == true { try? await Task.sleep(for: .milliseconds(300)) } }
    /// Work for clips that are in no timeline any more.
    func dropWork() {
        guard !searches.stops.isEmpty || !steady.part.isEmpty else { return }
        let there = Set(doc.project.videos.flatMap { v in v.clips.map(\.id) + v.overlays.map(\.id) + v.stacks.map(\.id) })
        searches.stop { !there.contains($0) }
        steady.stop(Set(steady.part.keys).subtracting(there))
    }
}

extension FXKind {
    /// Censoring starts on the faces, not on the whole picture.
    fileprivate func isCensorOfFaces(_ f: ClipFX) -> ClipFX {
        guard self == .censor else { return f }
        var n = f, c = f.censorSettings
        (c.area, c.faces) = (.none, true)
        n.censor = c
        return n
    }
}
