import Foundation

// The parts of the video (VideoParts.swift) stay with their clips through every edit on the Mac. One rule: when the
// clips behind an edge stay where they were in time, the edge stays, too. When they go elsewhere, it goes along.

/// What the hand holds while an edit runs. From the timeline alone nobody knows which of two clips that changed places
/// was the one that was dragged.
final class HeldThings: @unchecked Sendable {
    var ids = Set<UUID>()
    /// The parts lie where they belong already (what was shown while the hand moved is written now).
    var held = false
    /// Stacks whose clips are edited one by one now. nil: nobody said (a model, a test), then all of them.
    var open: Set<UUID>?
}

extension Project {
    @TaskLocal static var hand: HeldThings?

    /// After an edit: every part begins where its footage begins now. A part with no time left is gone. A part the edit
    /// itself moved stays where the edit put it.
    /// `opens`: what was put in right where a part begins belongs to it, not to the one before.
    mutating func holdParts(since old: Project, carried: Set<UUID> = [], opens: Bool = true) {
        guard let was = old.parts, !was.isEmpty, var now = parts, !now.isEmpty else { return }
        guard clips != old.clips || overlays != old.overlays || audio != old.audio else { return }
        let spans = Dictionary(old.partSpans.map { ($0.part.id, ($0.part.start, $0.end)) }, uniquingKeysWith: { a, _ in a })
        let move = PartMove(old, self, carried, opens)
        for k in now.indices {
            guard let (a, b) = spans[now[k].id], a == now[k].start else { continue }
            let t = move.start(a, b)
            if abs(t - a) > 0.001 { now[k].start = t }
        }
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
    private let old: [Shot], new: [Shot], at: [UUID: Shot], oldIDs: Set<UUID>, moved: Set<UUID>
    private let was: Project, now: Project, edges: [Double], opens: Bool
    /// Clips whose whole part goes elsewhere with them.
    private var travel: Set<UUID> = []
    private let tick = 0.002

    init(_ a: Project, _ b: Project, _ carried: Set<UUID>, _ opens: Bool) {
        (was, now, self.opens) = (a, b, opens)
        func shots(_ p: Project) -> [Shot] {
            zip(p.clips, p.clipStarts).filter { !$0.0.isGap }.map { Shot(id: $0.id, media: $0.mediaFile, from: $1, to: $1 + $0.duration, clip: $0) }
        }
        (old, new) = (shots(a), shots(b))
        at = Dictionary(new.map { ($0.id, $0) }, uniquingKeysWith: { x, _ in x })
        oldIDs = Set(old.map(\.id))
        edges = (a.parts ?? []).map(\.start)
        let there = at
        let taken = Set(old.filter { c in carried.contains(c.id) && there[c.id].map { abs($0.from - c.from) > 0.002 } ?? false }.map(\.id))
        moved = taken.union(Self.moved(old.filter { !taken.contains($0.id) }, there))
        guard !moved.isEmpty else { return }
        for (part, end) in a.partSpans where along(old.last { $0.from <= part.start + tick && $0.to > part.start + tick }, part.start, end) != nil {
            travel.formUnion(old.filter { $0.from > part.start - tick && $0.from < end - tick }.map(\.id))
        }
    }

    /// The ones that changed their place among the others: the fewest that explain the new order. Those that play at the
    /// same time as before stayed for sure.
    private static func moved(_ old: [Shot], _ at: [UUID: Shot]) -> Set<UUID> {
        let kept = old.filter { at[$0.id] != nil }, v = kept.map { at[$0.id]!.from }
        guard zip(v, v.dropFirst()).contains(where: { $0 > $1 }) else { return [] }
        let still = zip(kept, v).filter { abs($0.from - $1) < 0.002 }.map(\.1)
        func before(_ t: Double) -> Int { still.count { $0 < t - 0.002 } }
        let some = kept.indices.filter { before(kept[$0].from) == before(v[$0]) }
        // the longest run that kept its order stayed
        var tails: [Int] = [], back = Array(repeating: -1, count: v.count)
        for i in some {
            var lo = 0, hi = tails.count
            while lo < hi { let m = (lo + hi) / 2; if v[tails[m]] < v[i] { lo = m + 1 } else { hi = m } }
            if lo > 0 { back[i] = tails[lo - 1] }
            if lo == tails.count { tails.append(i) } else { tails[lo] = i }
        }
        var stay: Set<UUID> = [], k = tails.last ?? -1
        while k >= 0 { stay.insert(kept[k].id); k = back[k] }
        return Set(kept.map(\.id)).subtracting(stay)
    }
    private func stays(_ c: Shot) -> Bool { at[c.id] != nil && !moved.contains(c.id) }

    func start(_ a: Double, _ b: Double) -> Double {
        let c = old.last { $0.from <= a + tick && $0.to > a + tick }
        let prev = old.last { $0.from < a - tick && stays($0) }
        if let c, !moved.contains(c.id), let t = held(c, a, prev) { return t }
        if let t = along(c, a, b) { return t }
        if let c, let n = at[c.id], abs(c.from - a) <= tick, n.from < a - tick, n.to > a + tick, prev.map({ at[$0.id]!.from < n.from }) ?? true { return n.from }

        // what is behind it tells, and what is before it never goes into it
        let low = prev.map { at[$0.id]!.to } ?? 0
        if let next = old.first(where: { $0.from > a - tick && stays($0) }) {
            let n = at[next.id]!
            var t = min(a, n.from)
            if abs(n.from - next.from) > tick, abs(n.to - next.to) > tick {
                // (an empty place between them stays as long as it was)
                let ends = old.filter { $0.to > a + tick && $0.from < next.from - tick }.map(\.to)
                t = n.from - (next.from - min(next.from, ends.max() ?? a))
            }
            return max(0, t, min(low, n.from))
        }
        // nothing on the first track there: what lies higher or is heard holds it
        func things(_ p: Project) -> [(id: UUID, at: Double)] { p.overlays.map { ($0.id, $0.start) } + p.audio.map { ($0.id, $0.start) } }
        let there = Dictionary(things(now), uniquingKeysWith: { x, _ in x })
        let by = things(was).filter { $0.at >= a - tick && $0.at < b - tick && there[$0.id] != nil }.sorted { $0.at < $1.at }.map { there[$0.id]! - $0.at }
        if let first = by.first { return max(low, by.contains { abs($0) < tick } ? a : a + first) }
        guard let prev, let n = at[prev.id] else { return a }
        // an empty place at the end
        let end = n.to - prev.to, whole = now.duration - was.duration
        return max(low, a + (abs(end - whole) < tick ? end : n.from - prev.from))
    }

    /// The clip the part begins with (`c`) is still in its place among the others.
    private func held(_ c: Shot, _ a: Double, _ prev: Shot?) -> Double? {
        // (pieces cut off it have ids of their own)
        let pieces = new.filter { $0.id == c.id || !oldIDs.contains($0.id) && $0.media == c.media && $0.clip.outPoint > c.clip.inPoint + 0.01 && $0.clip.inPoint < c.clip.outPoint - 0.01 }
        let same = at[c.id], tail = pieces.contains { abs($0.to - c.to) < tick }
        if a <= c.from + tick {
            guard let t = same?.from ?? pieces.min(by: { $0.clip.inPoint < $1.clip.inPoint })?.from else { return nil }
            guard t > a + tick else { return t }
            if tail {
                // its start was cut off, or the cut before it was moved
                guard let prev, abs(prev.to - a) < tick || prev.to > a, let n = at[prev.id], abs(n.to - prev.to - (t - a)) < tick else { return a }
                return t
            }
            let first = new.first { n in abs(n.from - a) < tick && (!oldIDs.contains(n.id) || moved.contains(n.id) && !travel.contains(n.id)) }
            if opens, let first, prev.map({ abs(at[$0.id]!.to - $0.to) < tick && $0.media != first.media }) ?? true { return a }
            return t
        }
        if let same, same.media != c.media { return same.from + (same.to - same.from) * (a - c.from) / max(0.001, c.to - c.from) }
        let src = c.clip.inPoint + c.clip.retime.source(atLocal: a - c.from) - c.clip.retime.source(atLocal: 0)
        let own = pieces.filter { $0.clip.inPoint <= src + 0.001 && $0.clip.outPoint > src + 0.01 }.map { (id: $0.id, t: $0.from + $0.clip.retime.local(atSource: src)) }
        if let x = own.first(where: { $0.id == c.id }) ?? own.min(by: { abs($0.t - a) < abs($1.t - a) }) { return x.t }
        if tail { return a }
        return pieces.filter { $0.clip.inPoint >= src }.map(\.from).min()
    }

    /// All clips of the part were taken elsewhere: it goes with them, unless they lie inside of another part now.
    private func along(_ c: Shot?, _ a: Double, _ b: Double) -> Double? {
        let mine = old.filter { ($0.id == c?.id || $0.from > a - tick) && $0.from < b - tick && at[$0.id] != nil }
        guard let first = mine.first, mine.allSatisfy({ moved.contains($0.id) }), let n = at[first.id] else { return nil }
        func part(_ s: Shot?) -> Int? { s.flatMap { s in old.first { $0.id == s.id } }.map { s in edges.lastIndex { $0 <= s.from + tick } ?? -1 } }
        let before = new.last { $0.from < n.from - tick && oldIDs.contains($0.id) && !moved.contains($0.id) }
        let after = new.first { $0.from > n.from + tick && oldIDs.contains($0.id) && !moved.contains($0.id) }
        if let x = part(before), let y = part(after), x == y { return nil }
        if first.from < a - tick { return held(first, a, nil) }
        return max(0, before?.to ?? 0, n.from - (first.from - a))
    }
}
