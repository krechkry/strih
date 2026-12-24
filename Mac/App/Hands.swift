import AppKit
import SwiftUI
@testable import Bombocut

// What the keys, the menus and the mouse do on the timeline. Every picture track works the same (see Tracks.swift).

extension Project {
    /// Everything that can be selected.
    var things: Set<UUID> { ids.union(audio.map(\.id)).union(holes.map(\.id)).union(stacks.map(\.id)) }
    /// These after an edit: what is gone isn't picked any more. A picked cut stays as long as the two still touch.
    func still(_ picked: Set<UUID>, cut: UUID?) -> Set<UUID> {
        guard let cut, picked == [Self.mark(cutBefore: cut)] else { return picked.intersection(things) }
        return self.cut(before: cut) == nil ? [] : picked
    }

    mutating func cue(_ id: UUID, _ change: (inout CaptionCue) -> Void) {
        for k in captionTracks.indices { if let q = captionTracks[k].cues.firstIndex(where: { $0.id == id }) { change(&captionTracks[k].cues[q]); return } }
    }
}

extension Piece {
    /// As it is called on the timeline.
    @MainActor var name: String {
        switch self {
        case .clip(let c, _): return Files.name(c.mediaFile)
        case .layer(let o): return o.kind.mediaFile.map { Files.name($0) } ?? o.title.replacingOccurrences(of: "\n", with: " ")
        }
    }
}

extension Session {
    /// A change that says itself where everything lies. Captions stay on their words.
    @discardableResult
    func arrange(_ what: String, at: Double? = nil, _ body: @escaping (inout Project) throws -> Void) -> Bool {
        Project.aside = .init()
        let ok = change(what, at: at, settled: true) { q in
            let was = q
            try body(&q)
            q.captionTracks = q.captions(q.captionTracks, since: was)
        }
        if ok { sayAside() }
        return ok
    }
    /// Everything into tracks by what it is (see Tidy.swift). Nothing moves in time, the picture and the sound stay the same.
    func tidy() {
        let did = p.tidied().did
        if !did.isNothing {
            guard change(L("Tidy up the tracks", "Uklidit stopy"), settled: true, { $0 = $0.tidied().project }) else { return }
        }
        // (a track and its switches go through the whole video, so a part of it can't be tidied alone)
        let all = part == nil || did.isNothing ? "" : L(" Tracks go through the whole video, so it is tidy outside the marked part too.", " Stopy jdou přes celé video, uklizené je tedy i mimo označený úsek.")
        Desk.shared.say(did.sentence + all)
    }
    /// What gave way or stayed behind, so nothing on the other tracks changes without a word.
    func sayAside() {
        let a = Project.aside
        guard a != .init() else { return }
        let lanes = p.picture.lanes, ear = p.soundLanes, sorts = p.sorts(ear: ear)
        Project.aside = .init()
        let gone = lanes.sorted { $0.key < $1.key }.flatMap { l, some in some.filter { a.gone.contains($0.id) }.map { ($0.name, sorts.name(l)) } }
            + p.audio.filter { a.gone.contains($0.id) }.map { ($0.name, sorts.name(ear[$0.id] ?? 1, sound: true)) }
        if let (name, track) = gone.first {
            let more = gone.count - 1
            Desk.shared.say(more == 0 ? L("\(name) moved to \(track), its own track is taken there.", "\(name): přesunuto na stopu \(track), na původní je obsazeno.") : L("\(name) and \(more) more moved to free tracks, their own are taken there.", "\(name) a další (\(more)): přesunuto na volné stopy, původní jsou tam obsazené."))
        } else if a.fell {
            Desk.shared.say(L("The Stack came apart, a single clip was left on each side. Open it first and what you put in it joins it.", "Skupina se tím rozpadla, na každé straně zbyl jen jeden klip. Když ji napřed otevřeš, vložená věc se do ní přidá."))
        } else if a.parted {
            Desk.shared.say(L("The Stack parted there, so what you put in it stays by itself. In an open Stack it joins it.", "Skupina se tam rozdělila a co jsi dovnitř vložil, zůstalo samo. V otevřené skupině by se přidalo do ní."))
        } else if !a.stayed.isEmpty {
            let some = a.stayed.sorted().map { sorts.name($0, sound: true) }.joined(separator: ", ")
            Desk.shared.say(L("\(some) stayed as it was, a sound plays across that place.", "\(some) zůstává, jak byla: přes to místo tam hraje zvuk."))
        }
    }

    /// The same, only to look at (a slider that is held). `keepPreview(…, settled: true)` writes it.
    func peek(_ body: (inout Project) throws -> Void) {
        Project.aside = .init()
        preview(settled: true) { q in
            let was = q
            try body(&q)
            q.captionTracks = q.captions(q.captionTracks, since: was)
        }
    }

    /// These without what lies on a locked track. nil: nothing is left, the person hears why.
    func free(_ ids: Set<UUID>) -> Set<UUID>? {
        let some = ids.subtracting(p.locked)
        if some.isEmpty, !ids.isEmpty { sayLocked(); return nil }
        return some
    }
    func sayLocked(_ track: String? = nil) {
        Desk.shared.say(track.map { L("\($0) is locked. The lock is at the head of the track.", "Stopa \($0) je zamčená. Zámek je na jejím začátku.") } ?? L("The track is locked. The lock is at its head.", "Stopa je zamčená. Zámek je na jejím začátku."), bad: true)
    }
    /// What the hand means when nothing is selected: the clip that is seen under the playhead.
    private var underHand: Set<UUID> { p.folded(Set([p.clip(seenAt: stage.time)?.clip.id].compactMap { $0 }), open: openStacks) }

    // MARK: Footage onto the timeline

    enum Put: Equatable {
        case end, insert, overwrite, over
        /// On this picture track (1 is V1), with room made for it or over what is there.
        case track(Int, insert: Bool)
    }
    /// Footage onto the timeline: at the end, between (F9), over what is there (F10), on top of everything there (F12).
    /// `sound`: the track for sounds, nil the first free one.
    func put(_ new: [Shot], at t: Double, how: Put, sound: Int? = nil) {
        // (a logo in an empty video has nothing to lie over)
        let first = p.placedClips.isEmpty && p.overlays.isEmpty, above = first ? [] : new.filter { $0.isMark(how) }
        let marks = above.map { $0.made().asMark(on: p.canvas.aspect) }
        var clips = new.filter { $0.kind != .sound && !above.contains($0) }.map { $0.made() }
        let length = clips.reduce(0) { $0 + $1.duration }
        let at = stage.grid(max(0, t))
        let sounds = new.filter { $0.kind == .sound }.map { s in
            var a = AudioItem(file: s.file, name: s.name, sourceDuration: s.length, start: at, duration: (s.to ?? s.length) - (s.from ?? 0))
            a.inPoint = s.from ?? 0
            return a
        }
        let onTop = how == .over
        let lane: Int = if case .track(let n, _) = how { n } else if onTop { p.freeLane(at...(at + max(0.1, length))) } else { 1 }
        if !clips.isEmpty, p.lockedLane(lane) { return sayLocked(p.trackName(lane)) }
        if !sounds.isEmpty, let sound, p.lockedLane(sound, sound: true) { return sayLocked(p.trackName(sound, sound: true)) }
        // in a vlog a shot goes over the talk, not over the voice in it
        var hushed = false
        if p.isVlog, lane > 1 { for k in clips.indices where film(clips[k].mediaFile).map(Vlog.talks) != true && clips[k].volume > 0 && !clips[k].still { (clips[k].volume, hushed) = (0, true) } }
        let brought = clips
        let shape = first ? new.first { $0.kind != .sound && !$0.isWhole }?.size : nil
        let ok = arrange(L("Add footage", "Přidat záběr")) { q in
            if let shape { q.canvas = Media.canvas(for: shape) }
            switch how {
            case .end: q.bring(brought, at: q.picture.lanes[1]?.last?.end ?? 0, lane: 1, insert: false)
            case .insert: q.bring(brought, at: at, lane: 1, insert: true)
            case .overwrite: q.bring(brought, at: at, lane: 1, insert: false)
            case .over:
                q.bring(brought, at: at, lane: q.freeLane(at...(at + max(0.1, length))), insert: false)
                q.sortIn(Set(brought.map(\.id)))
            case .track(let n, let insert): q.bring(brought, at: at, lane: n, insert: insert)
            }
            var next = at
            for c in marks {
                let here = next...(next + c.duration)
                if case .track(let n, _) = how { q.bring([c], at: next, lane: q.freeLane(from: n, here), insert: false) } else { q.bring([c], at: next, lane: q.freeLane(here), insert: false); q.sortIn([c.id]) }
                next += c.duration
            }
            // music without a place given to it by the hand goes under the video, as from the Music panel
            let end = q.duration, by = if case .track = how { true } else { false }
            q.bringSounds(sounds.map { a in
                var a = a
                if !by, sound == nil, a.duration > 20, end > a.start + 1, a.end > end { a.duration = end - a.start; a.fadeOut = min(2, a.duration / 4) }
                return a
            }, lane: sound)
        }
        // one is ready to be worked on; several aren't selected, or the first one that is dragged would take all along
        if ok { picked = new.count == 1 ? Set((brought + marks).map(\.id) + sounds.map(\.id)) : [] }
        if ok, hushed { Desk.shared.say(L("Over the talk it plays without its own sound. You can turn it up on the right.", "Přes řeč hraje bez vlastního zvuku. Zesílíš ho vpravo.")) }
    }

    // MARK: Cutting

    func split() {
        let t = stage.time, who = picked
        // a line of the captions that is selected breaks there, the video doesn't
        if kind == .words, let q = captions?.cues.first(where: { who.contains($0.id) }) {
            guard t > q.start + 0.05, t < q.end - 0.05 else { return Desk.shared.say(L("Put the playhead inside the caption.", "Posuň playhead do titulku."), bad: true) }
            words(L("Break a line", "Rozdělit titulek")) { $0.splitCue(q.id, at: t) }
            return
        }
        split(who, at: t)
    }
    func split(_ who: Set<UUID>, at t: Double) {
        guard let who = free(who) else { return }
        arrange(L("Cut", "Rozdělit")) { [open = openStacks] in try $0.cut(who, at: t, open: open) }
        // (a Stack that was cut: its second half is in the hand, as on the iPhone)
        if let one = who.first, who.count == 1, p.stack(named: one) != nil { let new = UUID.made(from: one.uuidString, "split", String(t)); if p.stack(named: new) != nil { picked = [new] } }
    }

    /// `close` nil: by the switch.
    func removePicked(close: Bool? = nil) {
        if let range, picked.isEmpty { return removeRange(range, close: close) }
        if let id = pickedCut {
            guard p.cut(before: id)?.after.cut != nil else { return Desk.shared.say(L("A cut is picked, there is nothing to delete on it. Click on a clip.", "Vybraný je jen střih, na něm není co smazat. Klikni na klip.")) }
            return transition(nil, at: id)
        }
        if !keysInHand.isEmpty { return removePickedKeys() }
        guard var ids = held(picked), !ids.isEmpty else { return }
        if p.isRigged {
            ids = removeFromPodcast(ids)
            if ids.isEmpty { return }
        }
        if close ?? closeGaps, rigLocked() { return }
        let c = close ?? closeGaps, first = p.picture.all.filter { ids.contains($0.id) }.map(\.start).min()
        arrange(L("Delete", "Smazat"), at: c ? first.map { min($0, stage.time) } : nil) { $0.takeOut(ids, close: c) }
        picked = []
    }

    func removeRange(_ r: ClosedRange<Double>, close: Bool? = nil) {
        // (in a podcast there is nothing under it to be seen: it always closes up, in all cameras and microphones)
        let rigged = p.isRigged, c = close ?? closeGaps || rigged
        if c, rigLocked() { return }
        // (a step back returns the marks too)
        let had = Desk.shared.says
        guard shortening(to: nil, { arrange(L("Delete a part", "Smazat úsek"), at: r.lowerBound) { $0.takeOut(r, close: c) } }), Desk.shared.says == had || Desk.shared.says == nil else { return }
        Desk.shared.say(rigged ? L("The marked part is out of all cameras and microphones, \(r.long.length).", "Označený úsek je pryč ze všech kamer i mikrofonů, \(r.long.length).") : L("The marked part is out, \(r.long.length).", "Označený úsek je smazaný, \(r.long.length)."))
    }

    /// The edge of the selected things (or of the clip that is seen) comes to the playhead.
    func trimHere(leading: Bool) {
        let t = stage.time, close = closeGaps
        func under(_ a: Double, _ b: Double) -> Bool { t > a + 0.05 && t < b - 0.05 }
        func pieces(_ ids: Set<UUID>) -> [(id: UUID, start: Double, length: Double)] {
            let whole = p.stacks.filter { ids.contains($0.id) }.compactMap { x in p.stackTime(x).map { (id: x.id, start: $0.start, end: $0.end) } }
            return (p.picture.all.filter { ids.contains($0.id) }.map { (id: $0.id, start: $0.start, end: $0.end) } + whole).filter { under($0.start, $0.end) }.map { ($0.id, $0.start, leading ? $0.end - t : t - $0.start) }
        }
        guard let mine = free(picked) else { return }
        var some = pieces(mine)
        let sounds = p.audio.filter { mine.contains($0.id) && under($0.start, $0.end) }.map { ($0.id, leading ? $0.end - t : t - $0.start) }
        if some.isEmpty, sounds.isEmpty { guard let u = free(underHand) else { return }; some = pieces(u) }
        guard !some.isEmpty || !sounds.isEmpty else { return }
        let all = some, start = all.map(\.start).min()
        arrange(L("Trim", "Zkrátit"), at: leading && close ? start ?? t : t) { q in
            for x in all { q.pull(x.id, leading: leading, toLength: x.length, close: close) }
            for x in sounds { q.pullSound(x.0, leading: leading, toLength: x.1) }
        }
    }

    // MARK: Moving

    func nudge(_ frames: Int) {
        guard !picked.isEmpty else { return stage.step(frames) }
        if let id = pickedCut {
            // the cut itself, the video stays as long as it was
            guard let c = p.cut(before: id), !p.lockedLane(c.lane) else { return sayLocked() }
            let (a, b) = (c.before.id, c.after.id), by = p.cutRange(a, b).clamp(Double(frames) * stage.frame)
            if abs(by) > 1e-6 { arrange(L("Move the cut", "Posunout střih")) { $0.moveCut(a, b, by: by) } }
            return
        }
        guard let ids = free(picked) else { return }
        let d = Double(frames) * stage.frame
        if !keysInHand.isEmpty { return moveKeys(keysInHand, by: d) }
        if slipping, p.canSlip(ids) { return slip(ids, by: d) }
        arrange(L("Move", "Posunout")) { $0.carry(all: $0.inside(ids), by: d) }
    }

    /// Selected things to the nearest track up or down that is free there.
    func shift(_ up: Int) {
        guard pickedCut == nil, let ids = held(picked.isEmpty ? underHand : picked), !ids.isEmpty else { return }
        if p.wholeStacks(ids).contains(where: { !$0.isLayersOnly }) { return Desk.shared.say(L("A Stack stays on the first track. Put a clip over it, or open it.", "Skupina drží na první stopě. Klip můžeš dát nad ni, nebo ji otevři."), bad: true) }
        let pics = !p.picture.all.allSatisfy { !ids.contains($0.id) }
        guard let k = p.nearest(ids, way: up) else {
            let end = up > 0 ? L("It can't go higher from here.", "Výš už to odsud nejde.") : L("There is no room on the tracks below here.", "Na stopách pod tím tady není místo.")
            return Desk.shared.say(end, bad: true)
        }
        if pics { carry(ids.intersection(p.picture.all.map(\.id)), by: 0, up: k) } else { carry(ids, by: 0, down: k) }
    }

    /// Things moved by the hand or the keys, with `copy` the originals stay.
    func carry(_ ids: Set<UUID>, by d: Double, up: Int = 0, down: Int = 0, copy: Bool = false) {
        let ids = p.inside(ids), was = p, pics = was.picture.lanes.filter { $0.value.contains { ids.contains($0.id) } }.keys
        if let l = pics.map({ $0 + up }).first(where: { was.lockedLane(max(1, $0)) }) { return sayLocked(p.trackName(max(1, l))) }
        let low = was.soundLanes.filter { ids.contains($0.key) }.values
        if let l = low.map({ $0 + down }).first(where: { was.lockedLane(max(1, $0), sound: true) }) { return sayLocked(p.trackName(max(1, l), sound: true)) }
        // the highest thing alone on its track goes no higher, there would only be an empty track under it
        let stamp = copy ? UUID() : nil, close = closeGaps
        let what = copy ? L("Copy on the timeline", "Kopie na timeline") : up == 0 && down == 0 ? L("Move", "Posunout") : L("To another track", "Na jinou stopu")
        guard arrange(what, { $0.carry(all: ids, by: d, up: up, down: down, copy: stamp, close: close && !copy) }) else { return }
        moved(ids, stamp, was)
    }
    func tuck(_ ids: Set<UUID>, after prev: UUID?, before next: UUID?, on lane: Int, up: Int, copy: Bool) {
        let ids = p.inside(ids), was = p, stamp = copy ? UUID() : nil
        if was.lockedLane(lane) { return sayLocked(p.trackName(lane)) }
        guard arrange(copy ? L("Copy on the timeline", "Kopie na timeline") : L("Move the clip", "Přesunout klip"), { $0.tuck(ids, after: prev, before: next, on: lane, up: up, copy: stamp) }) else { return }
        moved(ids, stamp, was)
    }
    private func moved(_ ids: Set<UUID>, _ stamp: UUID?, _ was: Project) {
        if let stamp { picked = Set(ids.map { .made(from: $0.uuidString, "copy", stamp.uuidString) }).intersection(p.things) }
        // the one thing that can't go along
        let out = was.stacks.contains { k in (k.hasLayer || abs(k.speed - 1) > 0.001 || abs(k.volume - 1) > 0.001) && k.clipIDs.contains { ids.contains($0) } && k.clipIDs.contains { id in ids.contains(id) && !p.stacks.contains { $0.clipIDs.contains(id) } } }
        if out, stamp == nil { Desk.shared.say(L("The clip is out of its Stack: what the Stack did to it stays with the rest of the Stack.", "Klip je venku ze skupiny: co s ním dělala celá skupina, zůstalo na jejím zbytku.")) }
    }

    func jump(_ d: Int) {
        let e = stage.frame / 2, t = stage.time
        let cuts = (p.cutTimes + p.picture.all.flatMap { [$0.start, $0.end] }).sorted()
        stage.pause()
        if let to = d > 0 ? cuts.first(where: { $0 > t + e }) : cuts.last(where: { $0 < t - e }) { stage.seek(to) }
    }

    func mark(start: Bool) {
        guard let r = p.marking(range, start: start, at: stage.time) else {
            return Desk.shared.say(start ? L("The video ends here, there is nothing to mark.", "Tady video končí, není co označit.") : L("The video starts here, there is nothing to mark.", "Tady video začíná, není co označit."))
        }
        range = r
    }

    func pickAll() {
        if !pickedKeys.isEmpty { return pickedKeys = Set(picked.flatMap { p.keyMarks($0) }.map(\.id)) }
        picked = Set(p.picture.all.map(\.id) + p.audio.map(\.id)).subtracting(p.locked)
    }

    // MARK: Copies

    /// Things taken from the timeline, for another place or another project.
    struct Clipping {
        var pieces: [(lane: Int, piece: Piece)], sounds: [AudioItem], start: Double, stacks: [ClipStack] = []
    }
    static var clipping: Clipping?

    @discardableResult
    func copyPicked() -> Bool {
        let pic = p.picture, lane = p.soundLanes, picked = p.inside(picked)
        let some = pic.lanes.flatMap { l, some in some.filter { picked.contains($0.id) }.map { (lane: l, piece: $0) } }
        let sounds = p.audio.filter { picked.contains($0.id) }.map { a in var a = a; a.lane = lane[a.id]; return a }
        guard let first = (some.map(\.piece.start) + sounds.map(\.start)).min() else { return false }
        Session.clipping = Clipping(pieces: some, sounds: sounds, start: first, stacks: p.wholeStacks(picked))
        copyLook(quietly: true)
        // (from now on Cmd V means this, until something is copied in another app)
        Elsewhere.board.clearContents()
        Elsewhere.ours = Elsewhere.board.changeCount
        return true
    }
    func cutPicked() { pickedKeys = []; if copyPicked() { removePicked() } }

    /// At the playhead, everything on the track it came from. The playhead goes behind it, so it can be pasted again.
    func paste() {
        if let x = Elsewhere.now { return paste(x) }
        guard let c = Session.clipping else { return }
        let t = stage.time, stamp = UUID(), insert = closeGaps
        if let l = c.pieces.map(\.lane).first(where: { p.lockedLane($0) }) { return sayLocked(p.trackName(l)) }
        if let l = c.sounds.compactMap(\.lane).first(where: { p.lockedLane($0, sound: true) }) { return sayLocked(p.trackName(l, sound: true)) }
        let from = c.pieces.map(\.piece.start).min() ?? c.start
        let sounds = c.sounds.map { a in var n = a; n.id = .made(from: a.id.uuidString, "copy", stamp.uuidString); n.start = max(0, t + a.start - c.start); return n }
        let end = t + max(c.pieces.map(\.piece.end).max() ?? 0, c.sounds.map(\.end).max() ?? 0) - c.start
        let ok = arrange(L("Paste", "Vložit")) { q in
            if !c.pieces.isEmpty { q.paste(c.pieces, c.stacks, at: t + from - c.start, insert: insert, copy: stamp) }
            for a in sounds { q.bringSounds([a], lane: a.lane) }
        }
        guard ok else { return }
        picked = Set(c.pieces.map { .made(from: $0.piece.id.uuidString, "copy", stamp.uuidString) } + sounds.map(\.id)).intersection(p.things)
        stage.seek(end)
    }

    /// The selected clips once more, on a free track above and at the same moment.
    func copyOver() {
        let some = p.footage.filter { picked.contains($0.clip.id) }
        guard !some.isEmpty else { return }
        let new = some.map { x in var c = x.clip; c.id = UUID(); c.volume = 0; return Project.Placed(clip: c, start: x.start) }   // (the same sound twice would only be louder)
        if arrange(Tool.copyOver.name, { q in for x in new { q.bring([x.clip], at: x.start, lane: q.freeLane(x.start...x.end), insert: false) } }) { picked = Set(new.map(\.clip.id)) }
    }

    // MARK: On and off, the sound on its own

    func toggleOff() {
        let r = picked.isEmpty && pickedCut == nil ? part : nil
        let mine = r.map { Set(pictures(in: $0).map(\.id)) } ?? (picked.isEmpty ? Set([p.clip(seenAt: stage.time, off: true)?.clip.id].compactMap { $0 }) : picked)
        guard pickedCut == nil, let ids = held(mine), !ids.isEmpty else { return }
        if switchCameras(ids) { return }
        let on = p.clips.contains { ids.contains($0.id) && !$0.isOff } || p.overlays.contains { ids.contains($0.id) && !$0.isOff } || p.audio.contains { ids.contains($0.id) && !$0.isOff }
            || p.captionTracks.contains { $0.cues.contains { ids.contains($0.id) && $0.disabled != true } }
        let v: Bool? = on ? true : nil
        change(on ? L("Switch off", "Vypnout") : L("Switch on", "Zapnout"), settled: true) { q in
            for k in q.clips.indices where ids.contains(q.clips[k].id) && !q.clips[k].isGap { q.clips[k].disabled = v }
            for k in q.overlays.indices where ids.contains(q.overlays[k].id) { q.overlays[k].disabled = v }
            for k in q.audio.indices where ids.contains(q.audio[k].id) { q.audio[k].disabled = v }
            for id in ids { q.cue(id) { $0.disabled = v } }
        }
        sayWhole(ids, r)
    }

    /// The sound of a clip as a thing of its own under it.
    func splitSound(_ id: UUID) {
        guard let x = p.footage.first(where: { $0.clip.id == id }), free([id]) != nil else { return }
        let c = x.clip, start = x.start
        guard !c.hasCurve else { return Desk.shared.say(L("The clip has a speed curve, its sound stays with it.", "Klip má rychlostní křivku, zvuk zůstane v něm."), bad: true) }
        change(L("Sound on its own", "Oddělit zvuk"), settled: true) { q in
            guard q.clipAnywhere(id) != nil else { return }
            var a = AudioItem(file: c.mediaFile, name: Files.name(c.mediaFile), sourceDuration: c.sourceDuration, start: start, duration: c.duration)
            a.id = .made(from: id.uuidString, "sound")
            a.inPoint = c.inPoint
            a.speed = c.rate
            a.volume = c.volume
            (a.speech, a.audioFX) = (c.speech, c.audioFX)
            q.audio.append(a)
            q.editClips([id]) { $0.volume = 0 }
            q.sortIn([a.id])
        }
    }

    // MARK: The heads of the tracks

    func flip(_ w: Project.Switch, _ track: String) {
        let on = p.isOn(w, track), name = p.sorts().names[track] ?? track
        let what = switch w {
        case .hidden: on ? L("Show track \(name)", "Ukázat stopu \(name)") : L("Hide track \(name)", "Skrýt stopu \(name)")
        case .silent: on ? L("Sound of track \(name) on", "Zapnout zvuk stopy \(name)") : L("Sound of track \(name) off", "Ztlumit stopu \(name)")
        case .alone: on ? L("All tracks play", "Hrají všechny stopy") : L("Only track \(name) plays", "Hraje jen stopa \(name)")
        case .locked: on ? L("Unlock track \(name)", "Odemknout stopu \(name)") : L("Lock track \(name)", "Zamknout stopu \(name)")
        }
        if change(what, settled: true, { $0.flip(w, track) }) { picked.subtract(p.locked) }
    }
    /// nil: the track is called by what is on it again.
    func call(track: String, _ name: String?) {
        let was = p.tracks?.names[track]
        let new = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard new != was ?? "", !new.isEmpty || was != nil else { return }
        change(new.isEmpty ? L("Name of the track by what is on it", "Jméno stopy podle obsahu") : L("Rename the track", "Přejmenovat stopu"), settled: true) { $0.call(track: track, new) }
    }

    // MARK: The menu of the right button

    /// `cut`: the cut it was pressed on or close to, what it offers goes first.
    func menu(for id: UUID?, at t: Double, cut: Project.Joint? = nil) -> NSMenu {
        let m = NSMenu()
        if let cut {
            cutItems(cut).forEach(m.addItem)
            if id == nil { return m }
            m.addItem(.separator())
        }
        func add(_ a: Act) { let i = ClosureItem(a.titleNow) { a.run() }; i.can = { a.isPossible }; i.on = { a.isOn }; m.addItem(i) }
        func add(_ title: String, _ go: @escaping () -> Void) { m.addItem(ClosureItem(title, go)) }
        let line = { m.addItem(.separator()) }
        guard let id else {
            add(.paste); add(.selectAll); add(.fit); line(); add(.snap); add(.close); add(.allKeys)
            return m
        }
        if p.stack(named: id) != nil, picked.count == 1 { return stackMenu(id, at: t) }
        if p.gaps.contains(id) { add(L("Close the gap", "Zavřít mezeru")) { [self] in picked = [id]; removePicked(close: true) }; add(.paste); return m }
        let clip = p.clipAnywhere(id), layer = p.overlays.first { $0.id == id }, together = stackItems(id)
        if !together.isEmpty { together.forEach(m.addItem); line() }
        if p.stack(named: id) != nil { add(.duplicate); add(.off); line(); add(.cut); add(.copy); add(.paste); line(); add(.copyStyle); add(.pasteStyle); line(); add(.delete); return m }
        if clip != nil || layer != nil || p.audio.contains(where: { $0.id == id }) {
            add(L("Cut here", "Rozdělit tady")) { [self] in split([id], at: t) }
            add(.duplicate)
            if let clip, clip.canTurn {
                add(Tool.freeze.name) { [self] in picked = [id]; stage.seek(t); freeze() }
                add(clip.reversed == nil ? Tool.reverse.name : loc("Forward")) { [self] in picked = [id]; reverse() }
            }
            add(.off)
            if let clip, !clip.still, clip.volume > 0, clip.reversed == nil { add(L("Sound on its own", "Oddělit zvuk")) { [self] in splitSound(id) } }
            line()
            add(.cut); add(.copy); add(.paste)
            add(.trackUp); add(.trackDown)
            line()
        }
        if clip != nil || layer != nil || p.audio.contains(where: { $0.id == id }) { add(.copyStyle); add(.pasteStyle); line() }
        add(.delete)
        if clip != nil || layer != nil {
            if closeGaps { add(L("Delete and leave a gap", "Smazat a nechat mezeru")) { [self] in removePicked(close: false) } } else { add(.deleteClose) }
        }
        if let f = clip?.mediaFile ?? layer?.kind.mediaFile {
            line()
            add(L("Show in Finder", "Ukázat ve Finderu")) { NSWorkspace.shared.activateFileViewerSelecting([Paths.mediaURL(f).resolvingSymlinksInPath()]) }
        }
        return m
    }
}
