import Foundation

// The parts of the video (VideoParts.swift) stay with their clips through every edit on the Mac.

extension Project {
    /// After an edit: every part begins where the first of its clips that stayed in place begins now. A part whose clips
    /// are all gone is gone. A part the edit itself moved stays where the edit put it.
    mutating func holdParts(since old: Project) {
        guard let was = old.parts, !was.isEmpty, var now = parts, !now.isEmpty else { return }
        guard clips != old.clips || overlays != old.overlays || audio != old.audio else { return }
        let spans = Dictionary(old.partSpans.map { ($0.part.id, ($0.part.start, $0.end)) }, uniquingKeysWith: { a, _ in a })
        let move = PartMove(old, self)
        var gone: Set<UUID> = []
        for k in now.indices {
            guard let (a, b) = spans[now[k].id], a == now[k].start else { continue }
            if let t = move.start(a, b) { now[k].start = t } else { gone.insert(now[k].id) }
        }
        now.removeAll { gone.contains($0.id) }
        // (what was put in at the very start belongs to the first part)
        if let first = was.first, first.start == 0, let k = now.indices.min(by: { now[$0].start < now[$1].start }), now[k].id == first.id { now[k].start = 0 }
        let long = duration, order = Dictionary(was.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        now.sort { ($0.start, order[$0.id] ?? .max) < ($1.start, order[$1.id] ?? .max) }
        // two at the same place: the first has nothing left
        setParts(now.indices.filter { k in now[k].start < long - 0.001 && !(k + 1 < now.count && now[k + 1].start - now[k].start < 0.001) }.map { now[$0] })
    }
}

/// Where a stretch of the old timeline begins in the new one.
private struct PartMove {
    private struct Shot { var id: UUID, media: String, from: Double, to: Double, clip: Clip }
    private let old: [Shot], new: [Shot], oldIDs: Set<UUID>, moved: Set<UUID>
    private let was: Project, now: Project

    init(_ a: Project, _ b: Project) {
        (was, now) = (a, b)
        func shots(_ p: Project) -> [Shot] {
            zip(p.clips, p.clipStarts).filter { !$0.0.isGap }.map { Shot(id: $0.id, media: $0.mediaFile, from: $1, to: $1 + $0.duration, clip: $0) }
        }
        (old, new) = (shots(a), shots(b))
        oldIDs = Set(old.map(\.id))
        moved = Self.moved(old.map(\.id), new.map(\.id))
    }

    /// The ones that changed their place among the others: the fewest that explain the new order.
    private static func moved(_ a: [UUID], _ b: [UUID]) -> Set<UUID> {
        let at = Dictionary(b.enumerated().map { ($1, $0) }, uniquingKeysWith: { x, _ in x }), kept = a.filter { at[$0] != nil }, v = kept.map { at[$0]! }
        guard zip(v, v.dropFirst()).contains(where: { $0 > $1 }) else { return [] }
        // the longest run that kept its order stayed
        var tails: [Int] = [], before = Array(repeating: -1, count: v.count)
        for i in v.indices {
            var lo = 0, hi = tails.count
            while lo < hi { let m = (lo + hi) / 2; if v[tails[m]] < v[i] { lo = m + 1 } else { hi = m } }
            if lo > 0 { before[i] = tails[lo - 1] }
            if lo == tails.count { tails.append(i) } else { tails[lo] = i }
        }
        var stay: Set<UUID> = [], k = tails.last ?? -1
        while k >= 0 { stay.insert(kept[k]); k = before[k] }
        return Set(kept).subtracting(stay)
    }

    func start(_ a: Double, _ b: Double) -> Double? {
        let tick = 0.002
        var second: Double?, any = false
        for c in old where c.to > a + tick && c.from < b - tick {
            any = true
            guard let t = place(c, from: a) else { continue }
            if !moved.contains(c.id) { return t }
            second = second ?? t
        }
        if let second { return second }
        if any { return nil }
        // nothing on the first track there: what lies higher or is heard holds it
        func things(_ p: Project) -> [(id: UUID, at: Double)] { p.overlays.map { ($0.id, $0.start) } + p.audio.map { ($0.id, $0.start) } }
        let here = things(was).filter { $0.at >= a - tick && $0.at < b - tick }.sorted { $0.at < $1.at }
        let there = Dictionary(things(now).map { ($0.id, $0.at) }, uniquingKeysWith: { x, _ in x })
        if let x = here.first(where: { there[$0.id] != nil }) { return max(0, there[x.id]! + a - x.at) }
        if !here.isEmpty { return nil }
        // an empty place: as far behind the clip before it as it was
        guard let c = old.last(where: { $0.to <= a + tick }), let n = new.first(where: { $0.id == c.id }) else { return a }
        return n.to + a - c.to
    }

    /// Where the footage of `c` from `a` (seconds of the old timeline) on plays now.
    private func place(_ c: Shot, from a: Double) -> Double? {
        let same = new.first { $0.id == c.id }
        if a <= c.from + 0.002, let same { return same.from }
        // (pieces cut off it have ids of their own)
        let pieces = new.filter { $0.id == c.id || !oldIDs.contains($0.id) && $0.media == c.media }
        let src = c.clip.inPoint + c.clip.retime.source(atLocal: max(0, a - c.from)) - c.clip.retime.source(atLocal: 0)
        if let same, same.media != c.media { return same.from + (same.to - same.from) * max(0, a - c.from) / max(0.001, c.to - c.from) }
        let ahead = pieces.filter { $0.clip.outPoint > src + 0.01 && $0.clip.inPoint < c.clip.outPoint - 0.01 }.sorted { $0.clip.inPoint < $1.clip.inPoint }
        guard let n = ahead.first else { return nil }
        return n.clip.inPoint >= src ? n.from : n.from + n.clip.retime.local(atSource: src)
    }
}
