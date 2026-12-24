import Foundation

/// One thing an edit changed. Read off by comparing the project before and after, so every change is seen the same
/// way: a command, an undo, or an edit made on the iPhone meanwhile.
enum Touch: Codable, Hashable {
    enum Part: String, Codable { case gone, split, start, end, order, volume, speed, off, look }
    case clip(UUID, Part)
    /// This stretch of footage plays more or fewer times than before (seconds in the source).
    case footage(String, Double, Double)
    case line(UUID)
    case layer(UUID)
    case sound(UUID)
    /// The canvas, the background, caption styles and the rest.
    case project

    func meets(_ other: Touch) -> Bool {
        if case let .footage(m, a, b) = self, case let .footage(n, c, d) = other { return m == n && a < d - 0.001 && c < b - 0.001 }
        return self == other
    }
}

extension Project {
    /// Everything that is different in this project compared with `old`. Things that only slid along with the footage
    /// (captions, texts, sounds) don't count.
    func touches(since old: Project) -> Set<Touch> {
        var out: Set<Touch> = []
        let was = Dictionary(old.clips.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let now = Dictionary(clips.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for c in old.clips where now[c.id] == nil { out.insert(.clip(c.id, .gone)) }
        for c in clips {
            guard let o = was[c.id] else {
                // a new clip plays footage an old one played and doesn't any more: that one was split
                for o in old.clips where o.mediaFile == c.mediaFile {
                    guard let left = now[o.id] else { continue }
                    let lost = [(o.inPoint, min(left.inPoint, o.outPoint)), (max(left.outPoint, o.inPoint), o.outPoint)]
                    if lost.contains(where: { min($0.1, c.outPoint) - max($0.0, c.inPoint) > 0.02 }) { out.insert(.clip(o.id, .split)) }
                }
                continue
            }
            guard c != o else { continue }
            if c.inPoint != o.inPoint || c.mediaFile != o.mediaFile { out.insert(.clip(c.id, .start)) }
            if c.outPoint != o.outPoint || c.mediaFile != o.mediaFile { out.insert(.clip(c.id, .end)) }
            if c.volume != o.volume { out.insert(.clip(c.id, .volume)) }
            if c.speed != o.speed || c.speedCurve != o.speedCurve { out.insert(.clip(c.id, .speed)) }
            if c.isOff != o.isOff { out.insert(.clip(c.id, .off)) }
            // (a cut next to a clip changes its fades and animations by itself, that alone is not a change of its look)
            let sameEdges = c.inPoint == o.inPoint && c.outPoint == o.outPoint
            if c.withoutTiming != o.withoutTiming || sameEdges && (c.fadeIn, c.fadeOut) != (o.fadeIn, o.fadeOut)
                || sameEdges && (c.anim != o.anim || c.cut != o.cut) { out.insert(.clip(c.id, .look)) }
        }
        for id in Self.moved(old.clips.map(\.id).filter { now[$0] != nil }, clips.map(\.id).filter { was[$0] != nil }) { out.insert(.clip(id, .order)) }
        out.formUnion(Self.footage(old.clips, clips))

        func lines(_ p: Project) -> [UUID: [String]] {
            Dictionary(p.captionTracks.flatMap(\.cues).map { ($0.id, [$0.text, $0.disabled == true ? "off" : ""]) }, uniquingKeysWith: { a, _ in a })
        }
        let (l0, l1) = (lines(old), lines(self))
        for (id, v) in l0 where l1[id] != v { out.insert(.line(id)) }
        for id in l1.keys where l0[id] == nil { out.insert(.line(id)) }

        func layers(_ p: Project) -> [UUID: Overlay] {
            Dictionary(p.overlays.map { o in
                var o = o
                (o.start, o.track, o.lane, o.log) = (0, nil, nil, nil)
                o.clip?.clip.log = nil   // (looked up in the file, nobody's edit)
                return (o.id, o)
            }, uniquingKeysWith: { a, _ in a })
        }
        let (o0, o1) = (layers(old), layers(self))
        for (id, v) in o0 where o1[id] != v { out.insert(.layer(id)) }
        for id in o1.keys where o0[id] == nil { out.insert(.layer(id)) }
        // a layer that sits on another moment of the footage now: it moved by itself, or the footage under it went
        let places = (old: old.places, new: self.places), began = Dictionary(old.overlays.map { ($0.id, $0.start) }, uniquingKeysWith: { a, _ in a })
        for o in overlays {
            guard let start = began[o.id] else { continue }
            if let a = old.locate(start + 0.001, places.old), let b = locate(o.start + 0.001, places.new), a.media != b.media || abs(a.src - b.src) > 0.05 { out.insert(.layer(o.id)) }
        }

        func sounds(_ p: Project) -> [UUID: AudioItem] {
            Dictionary(p.audio.map { a in var a = a; (a.start, a.lane) = (0, nil); return (a.id, a) }, uniquingKeysWith: { a, _ in a })
        }
        let (s0, s1) = (sounds(old), sounds(self))
        for (id, v) in s0 where s1[id] != v { out.insert(.sound(id)) }
        for id in s1.keys where s0[id] == nil { out.insert(.sound(id)) }

        if videoSize != old.videoSize { out.insert(.project) }
        if canvas != old.canvas || background != old.background || captionTracks.map(\.style) != old.captionTracks.map(\.style)
            || captionTracks.map(\.language) != old.captionTracks.map(\.language) || name != old.name || parts?.map({ [$0.name, String($0.color)] }) != old.parts?.map({ [$0.name, String($0.color)] }) || autoMix?.settings != old.autoMix?.settings { out.insert(.project) }
        return out
    }

    /// The ids that changed their place among the others: the fewest that explain the new order. When it could have been
    /// one or the other (two neighbours swapped), both.
    static func moved(_ a: [UUID], _ b: [UUID]) -> [UUID] {
        guard a != b else { return [] }
        let at = Dictionary(b.enumerated().map { ($1, $0) }, uniquingKeysWith: { x, _ in x })
        // how long a run in the kept order ends at each place, and (from the other side) starts there
        func runs(_ v: [Int]) -> [Int] {
            var tails: [Int] = []
            return v.map { x in
                var lo = 0, hi = tails.count
                while lo < hi { let m = (lo + hi) / 2; if tails[m] < x { lo = m + 1 } else { hi = m } }
                if lo == tails.count { tails.append(x) } else { tails[lo] = x }
                return lo + 1
            }
        }
        let v = a.map { at[$0] ?? -1 }, ends = runs(v), begins = Array(runs(v.reversed().map { -$0 }).reversed())
        let longest = ends.max() ?? 0
        // what every longest run goes through stayed, the rest moved
        var through: [Int: Int] = [:]
        for i in a.indices where ends[i] + begins[i] - 1 == longest { through[ends[i], default: 0] += 1 }
        return a.indices.filter { ends[$0] + begins[$0] - 1 != longest || through[ends[$0]] != 1 }.map { a[$0] }
    }

    /// Stretches of footage the main track plays a different number of times.
    static func footage(_ a: [Clip], _ b: [Clip]) -> [Touch] {
        var marks: [String: [(at: Double, by: Int)]] = [:]
        for (clips, sign) in [(a, -1), (b, 1)] {
            for c in clips { marks[c.mediaFile, default: []] += [(c.inPoint, sign), (c.outPoint, -sign)] }
        }
        var out: [Touch] = []
        for (media, list) in marks {
            var count = 0, from = 0.0
            for m in list.sorted(by: { $0.at < $1.at }) {
                if count != 0, m.at - from > 0.001 {
                    if case let .footage(n, x, y)? = out.last, n == media, from - y < 0.001 { out[out.count - 1] = .footage(media, x, m.at) } else { out.append(.footage(media, from, m.at)) }
                }
                count += m.by
                from = m.at
            }
        }
        return out
    }
}

extension Clip {
    /// The clip without what the other parts of `Touch` say, and without what a cut next to it changes by itself (the
    /// small sound fade on the new edge, the animation that stays at the outer end).
    var withoutTiming: Clip {
        var c = self
        (c.inPoint, c.outPoint, c.speed, c.speedCurve, c.volume, c.disabled) = (0, 0, 1, nil, 1, nil)
        (c.fadeIn, c.fadeOut, c.anim, c.cut, c.stackBlur, c.outerSpeed) = (0, 0, AnimPair(), nil, 0, 1)
        (c.mediaFile, c.log) = ("", nil)
        return c
    }
}

extension EditCommand {
    /// What has to be as it was when the edit was thought up. Someone touched it meanwhile: a person decides again.
    var needs: Set<Touch> {
        switch self {
        case let .cut(m, a, b): [.footage(m, a, b)]
        case let .split(c, at, _): [.clip(c, .gone), .clip(c, .split)]
        case let .trim(c, side, _): [.clip(c, .gone), .clip(c, side == .start ? .start : .end)]
        case let .delete(c): [.clip(c, .gone), .clip(c, .split), .clip(c, .start), .clip(c, .end)]
        case let .move(c, after): Set([.clip(c, .gone), .clip(c, .order), .clip(c, .split)] + (after.map { [.clip($0, .gone), .clip($0, .split)] } ?? []))
        case let .insert(_, _, _, _, after, _, _): Set(after.map { [.clip($0, .gone), .clip($0, .split)] } ?? [])
        case let .volume(c, _): [.clip(c, .gone), .clip(c, .split), .clip(c, .volume)]
        case let .speed(c, _): [.clip(c, .gone), .clip(c, .split), .clip(c, .speed)]
        case let .off(c, _): [.clip(c, .gone), .clip(c, .split), .clip(c, .off)]
        case let .caption(l, _), let .deleteCaption(l): [.line(l)]
        case let .addText(_, _, c, _, _), let .addPicture(_, c, _): [.clip(c, .gone)]
        case let .lowerThird(t): [.clip(t.clip, .gone)]
        case let .deleteLayer(l), let .textStyle(l, _), let .placeText(l, _, _), let .stick(l, _), let .area(l, _, _): [.layer(l)]
        case let .range(c, _, _): [.clip(c, .gone), .clip(c, .split), .clip(c, .start), .clip(c, .end)]
        case let .filter(c, _), let .adjust(c, _), let .effects(c, _), let .composite(c, _, _), let .moves(c, _), let .track(c, _), let .steady(c, _), let .crop(c, _): [.clip(c, .gone), .clip(c, .split), .clip(c, .look), .layer(c)]
        case let .frame(c, _, _), let .transition(c, _), let .fades(c, _, _), let .voice(c, _): [.clip(c, .gone), .clip(c, .split), .clip(c, .look)]
        case let .layer(_, s): [.clip(s.first, .gone), .clip(s.last, .gone)]
        case let .audioFX(c, _, _): [.clip(c, .gone), .clip(c, .split), .clip(c, .look), .layer(c), .sound(c)]
        case let .addSound(_, c, _): [.clip(c, .gone)]
        case let .moveSound(s, c, _): [.sound(s), .clip(c, .gone)]
        case let .sound(s, _), let .deleteSound(s), let .beats(s, _): [.sound(s)]
        case .captions, .captionStyle, .captionTrack, .deleteCaptionTrack, .nameStyle, .canvas, .size: [.project]
        case let .parts(l): Set(l.map { .clip($0.clip, .gone) })
        case let .over(x): [.clip(x.clip, .gone)]
        case let .clean(l): Set(l.map { .footage($0.media, $0.from, $0.to) })
        case let .stack(_, l): Set(l.flatMap { [.clip($0, .gone), .layer($0)] })
        case .mix, .tempo, .tidy, .cameras, .show, .hear, .onCamera, .kind, .unstack, .stackLook: []
        }
    }

    /// The clip or layer this edit makes, if it says so itself (a cut in the middle makes one too, with a made id).
    var makes: UUID? {
        switch self {
        case let .split(_, _, new), let .insert(_, _, _, _, _, new, _), let .addText(new, _, _, _, _): new
        case let .addSound(a, _, _): a.id
        case let .addPicture(o, _, _): o.id
        case let .lowerThird(t): t.new
        case let .over(x): x.new
        case let .layer(new, _): new
        case let .stack(new, _): new
        default: nil
        }
    }

    /// Everything it names. Must exist when the edit runs.
    var names: Set<UUID> {
        switch self {
        case .cut: []
        case let .split(c, _, _), let .trim(c, _, _), let .delete(c), let .volume(c, _), let .speed(c, _), let .off(c, _), let .addText(_, _, c, _, _), let .range(c, _, _), let .filter(c, _), let .adjust(c, _),
             let .effects(c, _), let .composite(c, _, _), let .moves(c, _), let .track(c, _), let .steady(c, _), let .crop(c, _), let .frame(c, _, _), let .transition(c, _), let .fades(c, _, _), let .voice(c, _), let .addSound(_, c, _), let .addPicture(_, c, _): [c]
        case let .moveSound(s, c, _): [s, c]
        case let .lowerThird(t): [t.clip]
        case let .layer(_, s): [s.first, s.last]
        case let .move(c, after): Set([c] + (after.map { [$0] } ?? []))
        case let .insert(_, _, _, _, after, _, _): Set(after.map { [$0] } ?? [])
        case let .caption(l, _), let .deleteCaption(l), let .deleteLayer(l), let .textStyle(l, _), let .placeText(l, _, _), let .stick(l, _), let .area(l, _, _), let .sound(l, _), let .deleteSound(l): [l]
        case let .audioFX(l, _, _): [l]
        case let .beats(l, _), let .unstack(l), let .stackLook(l, _): [l]
        case let .stack(_, l): Set(l)
        case let .captions(p): Set(p.part.map { [$0.first, $0.last] } ?? [])
        case let .over(x): [x.clip]
        case let .parts(l): Set(l.map(\.clip))
        case .captionStyle, .captionTrack, .deleteCaptionTrack, .nameStyle, .canvas, .size, .mix, .tempo, .tidy, .cameras, .show, .hear, .onCamera, .kind, .clean: []
        }
    }
}
