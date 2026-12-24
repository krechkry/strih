import AppKit
import SwiftUI
@testable import Bombocut

extension Session {
    // MARK: The frames at a cut

    func show(_ k: Peek) {
        guard k != peek else { return }
        peek = k
    }

    func shape(_ w: Double, _ h: Double) { change(L("Shape", "Tvar videa")) { $0.canvas = Canvas(ratioW: w, ratioH: h) } }

    // MARK: Footage from the panel

    func putPicked(_ how: Put) {
        let some = sorted.filter { shelfPick.contains($0.file) }
        guard !some.isEmpty else { return }
        put(some, at: stage.time, how: how)
    }

    /// Clips lifted off the main track: they go over the video at the same moment.
    func liftOver(_ ids: Set<UUID>, by dt: Double) {
        let some = p.starts.filter { ids.contains($0.clip.id) && !$0.clip.isGap }, close = closeGaps
        guard !some.isEmpty, p.clips.filter({ !$0.isGap }).count > some.count else { return Desk.shared.say(L("Something has to stay under it.", "Pod ním musí něco zůstat."), bad: true) }
        change(L("Place over the video", "Dát přes video")) { q in
            let made = some.map { q.overlay(from: $0.clip, at: max(0, $0.start + dt)) }
            q.remove(ids, close: close)
            for var o in made { q.placeNewOverlay(&o); q.overlays.append(o) }
        }
        picked = ids
    }

    func toggleOff() {
        let ids = picked.isEmpty ? Set([p.clip(at: stage.time)?.clip.id].compactMap { $0 }) : picked
        let on = p.clips.contains { ids.contains($0.id) && !$0.isOff } || p.overlays.contains { ids.contains($0.id) && !$0.isOff } || p.audio.contains { ids.contains($0.id) && !$0.isOff }
            || p.captionTracks.contains { $0.cues.contains { ids.contains($0.id) && $0.disabled != true } }
        let v: Bool? = on ? true : nil
        change(on ? L("Switch off", "Vypnout") : L("Switch on", "Zapnout")) { q in
            for k in q.clips.indices where ids.contains(q.clips[k].id) && !q.clips[k].isGap { q.clips[k].disabled = v }
            for k in q.overlays.indices where ids.contains(q.overlays[k].id) { q.overlays[k].disabled = v }
            for k in q.audio.indices where ids.contains(q.audio[k].id) { q.audio[k].disabled = v }
            for id in ids { q.cue(id) { $0.disabled = v } }
        }
    }

    /// The sounds of one lane as the timeline shows them.
    func lane(_ n: Int) -> Set<UUID>? {
        var ends: [Double] = [], out: [Set<UUID>] = []
        for a in p.audio.sorted(by: { ($0.start, $0.id.uuidString) < ($1.start, $1.id.uuidString) }) {
            if let l = ends.firstIndex(where: { $0 <= a.start + 0.001 }) { ends[l] = a.end; out[l].insert(a.id) } else { ends.append(a.end); out.append([a.id]) }
        }
        return out.indices.contains(n) ? out[n] : nil
    }

    /// The sound of a clip as a thing of its own under it.
    func splitSound(_ id: UUID) {
        guard let (c, start) = p.starts.first(where: { $0.clip.id == id }) else { return }
        guard !c.hasCurve else { return Desk.shared.say(L("The clip has a speed curve, its sound stays with it.", "Klip má rychlostní křivku, zvuk zůstane v něm."), bad: true) }
        change(L("Sound on its own", "Oddělit zvuk")) { q in
            guard let k = q.index(id) else { return }
            var a = AudioItem(file: c.mediaFile, name: Files.name(c.mediaFile), sourceDuration: c.sourceDuration, start: start, duration: c.duration)
            a.id = .made(from: id.uuidString, "sound")
            a.inPoint = c.inPoint
            a.speed = c.rate
            a.volume = c.volume
            a.speech = c.speech
            q.audio.append(a)
            q.clips[k].volume = 0
        }
    }

    // MARK: The look from one clip to others

    struct Copied { var clip: Clip?; var layer: Overlay? }
    @MainActor static var copied: Copied?

    func copyLook() {
        let c = p.clips.first { picked.contains($0.id) } ?? p.clip(at: stage.time)?.clip
        guard let c else { return }
        Session.copied = Copied(clip: c)
        Desk.shared.say(L("The look of \(Files.name(c.mediaFile)) is copied. Select clips and paste it.", "Vzhled klipu \(Files.name(c.mediaFile)) je zkopírovaný. Vyber klipy a vlož ho."))
    }
    func pasteLook() {
        guard let from = Session.copied?.clip else { return }
        let ids = picked.isEmpty ? Set([p.clip(at: stage.time)?.clip.id].compactMap { $0 }) : picked
        change(L("Paste the look", "Vložit vzhled")) { q in
            for k in q.clips.indices where ids.contains(q.clips[k].id) && !q.clips[k].isGap {
                q.clips[k].effects = from.effects
                q.clips[k].filter = from.filter
                q.clips[k].fxs = from.fxs
                q.clips[k].opacity = from.opacity
            }
        }
    }

    // MARK: Menus

    func openItem(_ id: UUID) {
        for (k, t) in p.captionTracks.enumerated() where t.cues.contains(where: { $0.id == id }) { tab = .captions; picked = [id]; track = k; return }
        picked = [id]
    }

    func menu(for id: UUID?, at t: Double) -> NSMenu {
        let m = NSMenu()
        func add(_ a: Act) { let i = ClosureItem(a.title) { a.run() }; i.can = { a.isPossible }; m.addItem(i) }
        func add(_ title: String, _ go: @escaping () -> Void) { m.addItem(ClosureItem(title, go)) }
        guard let id else {
            add(.selectAll); add(.fit); m.addItem(.separator()); add(.snap); add(.close)
            return m
        }
        if let c = p.clips.first(where: { $0.id == id }) {
            if c.isGap { add(L("Close the gap", "Zavřít mezeru")) { [self] in picked = [id]; removePicked(close: true) }; return m }
            add(L("Cut here", "Rozdělit tady")) { [self] in change(Act.split.title) { try $0.split([id], at: t) } }
            add(.off)
            if !c.still && c.volume > 0 { add(L("Sound on its own", "Oddělit zvuk")) { [self] in splitSound(id) } }
            add(L("Place over the video", "Dát přes video")) { [self] in liftOver([id], by: 0) }
            m.addItem(.separator())
            add(.copyStyle); add(.pasteStyle)
            m.addItem(.separator())
            add(.delete)
            if closeGaps { add(L("Delete and leave a gap", "Smazat a nechat mezeru")) { [self] in removePicked(close: false) } } else { add(.deleteClose) }
            m.addItem(.separator())
            add(L("Show in Finder", "Ukázat ve Finderu")) { NSWorkspace.shared.activateFileViewerSelecting([Paths.mediaURL(c.mediaFile).resolvingSymlinksInPath()]) }
            return m
        }
        if p.audio.contains(where: { $0.id == id }) || p.overlays.contains(where: { $0.id == id }) {
            add(L("Cut here", "Rozdělit tady")) { [self] in change(Act.split.title) { try $0.split([id], at: t) } }
            add(.off)
            m.addItem(.separator())
        }
        add(.delete)
        return m
    }
}

extension Project {
    /// A clip as a layer over the video: the same size, look and movement (as the iPhone's Copy as overlay).
    func overlay(from c: Clip, at: Double) -> Overlay {
        let A = canvas.aspect, len = c.duration
        var o = Overlay(kind: .video(file: c.mediaFile, sourceDuration: c.sourceDuration, inPoint: c.inPoint), start: at, duration: len)
        o.id = c.id
        o.aspect = c.aspect ?? A
        o.desqueeze = c.desqueeze
        o.loop = c.reversed == nil ? c.loop : nil
        o.speed = min(max((c.outPoint - c.inPoint) / max(len, 0.01), 0.1), 10)
        if c.hasCurve { (o.speedCurve, o.curveIn, o.curveSpan) = (c.speedCurve, c.inPoint, c.outPoint - c.inPoint) }
        // (a layer starts at 70 % of the canvas)
        let k = Double(c.baseFraction(canvasAspect: A).width / max(o.baseFraction(canvasAspect: A).width, 1e-6))
        func placed(_ t: ClipTransform) -> ClipTransform { var n = t; n.scale = t.scale * k; return n }
        let first = c.keyframes.first?.look ?? c.staticLook
        o.transform = placed(first.transform)
        o.opacity = first.opacity
        o.effects = first.effects
        o.fxs = c.fxs
        let rt = c.retime
        o.keys = c.keyframes.map { OverlayKey(t: min(max(rt.local(atSource: $0.t), 0), len), transform: placed($0.look.transform), opacity: $0.look.opacity, ease: $0.ease, easeDir: $0.easeDir, crop: $0.crop) }
        o.volume = c.volume
        o.anim = c.anim
        if var m = c.mask { (m.blur, m.dim, m.desaturate) = (0, 0, 0); o.mask = m }
        (o.stabilization, o.tracking, o.crop, o.filter, o.autoZoom) = (c.stabilization, c.tracking, c.crop, c.filter, c.autoZoom)
        return o
    }

    mutating func cue(_ id: UUID, _ change: (inout CaptionCue) -> Void) {
        for k in captionTracks.indices { if let q = captionTracks[k].cues.firstIndex(where: { $0.id == id }) { change(&captionTracks[k].cues[q]); return } }
    }

    /// The clips put before another one (nil: to the end), the rest makes room.
    mutating func reorder(_ ids: Set<UUID>, before: UUID?) {
        let moving = clips.filter { ids.contains($0.id) }
        guard !moving.isEmpty, before.map({ !ids.contains($0) }) ?? true else { return }
        var rest = clips.filter { !ids.contains($0.id) }
        let at = before.flatMap { id in rest.firstIndex { $0.id == id } } ?? rest.count
        rest.insert(contentsOf: moving, at: at)
        // a transition stays only between two clips that were next to each other
        for k in rest.indices where rest[k].cut != nil {
            let was = index(rest[k].id)!
            if was == 0 || k == 0 || clips[was - 1].id != rest[k - 1].id { rest[k].cut = nil }
        }
        clips = rest
    }
}

extension CaptionCue {
    /// The whole line and its words `d` seconds later.
    mutating func shift(_ d: Double) {
        let d = max(d, -start)
        start += d; end += d
        for k in words.indices { words[k].start += d; words[k].end += d }
    }
}

extension Overlay {
    /// Shorter or longer from one side.
    func withLength(_ l: Double, leading: Bool) -> Overlay {
        let d = duration - l
        if d > 0 { return trimmed(head: leading ? d : 0, tail: leading ? 0 : d) ?? self }
        var o = self
        if leading {
            if case .video(let f, let long, let from) = kind { o.kind = .video(file: f, sourceDuration: long, inPoint: max(0, from + d * speed)) }
            o.start += d
            for k in o.keys.indices { o.keys[k].t -= d }
        }
        o.duration = l
        return o
    }
}
