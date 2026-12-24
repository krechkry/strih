import Foundation

// Tidy (Krystof 2026-12-24: "bylo by fajn, kdyby existoval režim, že ti to automaticky srovnává"): the things on the
// timeline sorted into tracks by what they are (see TrackKind). The picture and the sound stay exactly as they were:
// every two layers seen at the same moment stay in the order they were, whatever it costs, and nothing moves in time.

/// What Tidy did, to be said in a sentence.
struct Tidied: Equatable {
    struct Over: Hashable { var top: TrackKind, low: TrackKind }
    /// How many things lie on a track with another number than before.
    var moved = 0
    /// How many tracks there were and are, V1 with them.
    var was = 0, now = 0
    /// Kinds that need more than one track, because some of it is seen or heard at the same time.
    var more: [TrackKind] = []
    /// A kind that stayed over one it belongs under, because they cover each other there.
    var crossed: [Over] = []
    /// The tracks of the first of them as the person sees them at the heads, the upper one first.
    var seen: [String] = []
    /// Locked tracks: what each was called and is called now, when tracks came or went under it.
    struct Lock: Equatable {
        var was: String, now: String
        /// The same as the person sees it, before and after.
        var seen: [String] = []
    }
    var locked: [Lock] = []
    /// Kinds on more tracks because the switches at their heads differ.
    var switched: [TrackKind] = []
    /// What the first track of the first of them is called at its head.
    var called: String?
    /// Names given by hand that are gone, because most of their things came to a track with another name.
    struct Unnamed: Equatable { var name: String, on: String }
    var unnamed: [Unnamed] = []
    /// The layers lie over each other so much that sorted they would need this many tracks: they stayed as they are.
    var tangled: Int?

    var isNothing: Bool { moved == 0 }
    /// Sorting may add this many tracks to the picture. More would be a worse mess than before.
    static let mostNew = 3
}

/// The things above the first track as knots (what goes to a track together) and what has to stay under what.
private struct Pile {
    struct Bits: Hashable {
        var w: [UInt64]
        init(_ n: Int) { w = Array(repeating: 0, count: (n + 63) / 64) }
        func has(_ k: Int) -> Bool { w[k >> 6] & (1 << UInt64(k & 63)) != 0 }
        mutating func add(_ k: Int) { w[k >> 6] |= 1 << UInt64(k & 63) }
        func inside(_ o: Bits) -> Bool { for k in w.indices where w[k] & ~o.w[k] != 0 { return false }; return true }
        func inside(_ a: Bits, or b: Bits) -> Bool { for k in w.indices where w[k] & ~(a.w[k] | b.w[k]) != 0 { return false }; return true }
        func meets(_ o: Bits) -> Bool { for k in w.indices where w[k] & o.w[k] != 0 { return true }; return false }
        var count: Int { w.reduce(0) { $0 + $1.nonzeroBitCount } }
    }
    /// Things that go to a track together. `sort`: only knots of the same sort can share a track.
    struct Knot { var items: [Int], sort: Int }
    /// How two things meet: seen at once, only touching (one track can have both), or never on one track though they
    /// aren't seen at once.
    enum Meeting { case over, near, apart }

    var knots: [Knot]
    var under: [Bits], near: [Bits], apart: [Bits]
    var bySort: [Int: [Int]]

    init(_ knots: [Knot], _ meetings: [(low: Int, high: Int, how: Meeting)], count: Int) {
        self.knots = knots
        let none = Bits(knots.count)
        (under, near, apart) = (knots.map { _ in none }, knots.map { _ in none }, knots.map { _ in none })
        var knot = Array(repeating: -1, count: count)
        for (k, x) in knots.enumerated() { for i in x.items { knot[i] = k } }
        for m in meetings {
            let (a, b) = (knot[m.low], knot[m.high])
            guard a != b, a >= 0, b >= 0 else { continue }
            switch m.how {
            case .over: under[b].add(a)
            case .near: near[b].add(a)
            case .apart: apart[a].add(b); apart[b].add(a)
            }
        }
        bySort = Dictionary(grouping: knots.indices, by: { knots[$0].sort })
    }

    /// Everything of one sort that can lie on the next track.
    func fill(_ sort: Int, over done: Bits) -> [Int] {
        var here: [Int] = [], mine = Bits(knots.count), more = true
        while more {
            more = false
            for k in bySort[sort] ?? [] where !done.has(k) && !mine.has(k) {
                guard under[k].inside(done), near[k].inside(done, or: mine), !apart[k].meets(mine) else { continue }
                here.append(k)
                mine.add(k)
                more = true
            }
        }
        return here
    }

    struct Way { var done: Bits, sorts: [Int], crossed: Int }

    /// The fewest tracks that hold everything, and of those the ones most in order.
    func best(_ rank: (Int) -> Int?) -> (tracks: [[Int]], sorts: [Int], cost: [Int])? {
        guard !knots.isEmpty else { return nil }
        let sorts = bySort.keys.sorted()
        var ways = [Way(done: Bits(knots.count), sorts: [], crossed: 0)]
        while true {
            var next: [Bits: Way] = [:]
            for w in ways {
                for s in sorts {
                    let some = fill(s, over: w.done)
                    guard !some.isEmpty else { continue }
                    var n = w
                    for k in some { n.done.add(k) }
                    if let r = rank(s) { n.crossed += w.sorts.count { rank($0).map { $0 > r } ?? false } }
                    n.sorts.append(s)
                    if let o = next[n.done], (o.crossed, o.sorts.count) < (n.crossed, n.sorts.count) || o.crossed == n.crossed && !n.sorts.lexicographicallyPrecedes(o.sorts) { continue }
                    next[n.done] = n
                }
            }
            guard !next.isEmpty else { return nil }
            let all = next.values.map { ($0, $0.done.count) }.sorted { a, b in
                if a.1 != b.1 { return a.1 > b.1 }
                if a.0.crossed != b.0.crossed { return a.0.crossed < b.0.crossed }
                return a.0.sorts.lexicographicallyPrecedes(b.0.sorts)
            }
            if let w = all.first, w.1 == knots.count {
                var done = Bits(knots.count), tracks: [[Int]] = []
                for s in w.0.sorts {
                    let some = fill(s, over: done)
                    for k in some { done.add(k) }
                    tracks.append(some)
                }
                return (tracks, w.0.sorts, [w.0.sorts.count, w.0.crossed])
            }
            ways = all.prefix(24).map(\.0)
        }
    }

    /// What lies lower than it has to, under a kind it belongs over, goes up to a track of its sort in a better place.
    func raised(_ tracks: [[Int]], _ sorts: [Int], _ rank: (Int) -> Int?) -> [[Int]] {
        var out = tracks, at = Array(repeating: 0, count: knots.count)
        for (t, some) in tracks.enumerated() { for k in some { at[k] = t } }
        func covered(_ t: Int) -> Int { sorts[t...].count { s in rank(s).flatMap { r in rank(sorts[t]).map { r < $0 } } ?? false } }
        for t in tracks.indices.reversed() where covered(t) > 0 {
            for k in tracks[t] {
                let top = knots.indices.filter { under[$0].has(k) }.map { at[$0] - 1 } + knots.indices.filter { near[$0].has(k) }.map { at[$0] }
                let high = min(top.min() ?? sorts.count - 1, sorts.count - 1)
                guard high > t, let to = ((t + 1)...high).first(where: { n in
                    sorts[n] == sorts[t] && covered(n) < covered(t) && !out[n].contains { apart[k].has($0) || near[$0].has(k) || near[k].has($0) }
                }) else { continue }
                out[t].removeAll { $0 == k }
                out[to].append(k)
                at[k] = to
            }
        }
        return out
    }

    /// How many things lie over a kind that belongs above them (`count`: things on each track).
    static func odd(_ count: [Int], _ sorts: [Int], _ rank: (Int) -> Int?) -> Int {
        sorts.indices.reduce(0) { n, t in
            guard count[t] > 0, let r = rank(sorts[t]) else { return n }
            return n + (sorts[..<t].indices.contains { count[$0] > 0 && (rank(sorts[$0]) ?? r) > r } ? count[t] : 0)
        }
    }

    /// The best way with everything in its place, and what it costs: tracks, tracks out of order, things out of place.
    func laid(_ rank: (Int) -> Int?) -> (tracks: [[Int]], sorts: [Int], cost: [Int])? {
        guard let b = best(rank) else { return nil }
        let up = raised(b.tracks, b.sorts, rank), count = up.map { $0.reduce(0) { $0 + knots[$1].items.count } }
        return (up, b.sorts, b.cost + [Self.odd(count, b.sorts, rank)])
    }
}

extension Project {
    /// Sorted into tracks. When there is nothing to tidy, the very same project comes back (`Tidied.isNothing`).
    func tidied(mostNew: Int = Tidied.mostNew) -> (project: Project, did: Tidied) {
        var q = self, did = Tidied()
        q.normalizeOverlays()
        let sorts = q.sorts(), lane = q.overlayLanes, ear = q.soundLanes
        let pics = q.sortedPictures(sorts, lane, mostNew, &did), heard = q.sortedSounds(sorts, ear, &did)
        func locks(_ lanes: [UUID: Int], _ new: [UUID: Int], sound: Bool) -> [Tidied.Lock] {
            let all = Dictionary(lanes.filter { q.lockedLane($0.value, sound: sound) }.map { ($0.value, new[$0.key] ?? $0.value) }, uniquingKeysWith: { a, _ in a })
            return all.sorted { $0.key < $1.key }.map { Tidied.Lock(was: Self.name($0.key, sound: sound), now: Self.name($0.value, sound: sound)) }
        }
        did.locked = locks(lane, pics?.lane ?? lane, sound: false) + locks(ear, heard?.lane ?? ear, sound: true)
        guard pics != nil || heard != nil else {
            did.seen = sorts.seen(did.crossed.first)
            did.called = did.switched.first.flatMap(sorts.first)
            return (self, did)
        }
        let newLane = pics?.lane ?? lane, newEar = heard?.lane ?? ear
        did.was = max(1, lane.values.max() ?? 1) + (ear.values.max() ?? 0)
        did.now = max(1, newLane.values.max() ?? 1) + (newEar.values.max() ?? 0)
        did.moved = newLane.count { $0.value != lane[$0.key] } + newEar.count { $0.value != ear[$0.key] }
        // every switch goes with what was on its track
        if var t = q.tracks {
            func named(_ l: [String], _ s: Int) -> [String] {
                var out: [String] = l.contains("V1") ? ["V1"] : []
                if let p = pics { out += p.switches.filter { $0.value & s != 0 }.map { Self.name($0.key) } } else { out += l.filter { $0.hasPrefix("V") && $0 != "V1" } }
                if let h = heard { out += h.switches.filter { $0.value & s != 0 }.map { Self.name($0.key, sound: true) } } else { out += l.filter { $0.hasPrefix("A") } }
                return Set(out).sorted()
            }
            (t.hidden, t.silent, t.alone, t.locked) = (named(t.hidden, 1), named(t.silent, 2), named(t.alone, 4), named(t.locked, 8))
            // (a name the person gave goes where most of what it was given to goes, of two on one track stays the one
            // with more of its things there)
            var names = t.names.filter { $0.key.hasPrefix("T") || $0.key == "V1" }
            var moves: [(name: String, from: String, to: String, count: Int)] = []
            for (track, n) in t.names where names[track] == nil {
                let sound = track.hasPrefix("A"), was = sound ? ear : lane, now = sound ? newEar : newLane
                var count: [Int: Int] = [:]
                for (id, l) in was where Self.name(l, sound: sound) == track { count[now[id] ?? l, default: 0] += 1 }
                guard let to = count.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }) else { continue }
                moves.append((n, track, Self.name(to.key, sound: sound), to.value))
            }
            for m in moves.sorted(by: { ($1.count, $0.from) < ($0.count, $1.from) }) {
                if let there = names[m.to] {
                    if there != m.name { did.unnamed.append(.init(name: m.name, on: there)) }
                } else { names[m.to] = m.name }
            }
            t.names = names
            q.tracks = t
        }
        if pics != nil { q.lieOn(newLane) }
        if heard != nil { for k in q.audio.indices { q.audio[k].lane = newEar[q.audio[k].id] } }
        q.applySwitches()
        let after = q.sorts()
        for k in did.locked.indices { did.locked[k].seen = [sorts.names[did.locked[k].was], after.names[did.locked[k].now]].compactMap { $0 } }
        did.seen = after.seen(did.crossed.first)
        did.called = did.switched.first.flatMap(after.first)
        return (q, did)
    }

    /// Every layer on this track. Those on one keep the order they had.
    mutating func lieOn(_ lane: [UUID: Int]) {
        let rows = Set(lane.values).sorted(by: >), row = Dictionary(rows.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        for k in overlays.indices {
            let l = lane[overlays[k].id] ?? 2
            (overlays[k].lane, overlays[k].track) = (l, row[l] ?? 0)
        }
        normalizeOverlays()
    }

    /// The switches of a track as one number: hidden 1, silent 2, alone 4, locked 8.
    private func switches(_ l: Int, sound: Bool = false) -> Int {
        guard let t = tracks else { return 0 }
        let n = Self.name(l, sound: sound)
        return (t.hidden.contains(n) ? 1 : 0) + (t.silent.contains(n) ? 2 : 0) + (t.alone.contains(n) ? 4 : 0) + (t.locked.contains(n) ? 8 : 0)
    }

    private typealias Sorted = (lane: [UUID: Int], switches: [Int: Int])

    /// How two things of the picture meet (`a` is drawn first). nil: they never see each other.
    private static func meeting(_ a: Overlay, _ b: Overlay) -> Pile.Meeting? {
        if a.start < b.end - 0.001, b.start < a.end - 0.001 { return .over }
        let tick = TimelineSnap.ticks
        if max(tick(a.start), tick(b.start)) < min(tick(a.end), tick(b.end)) { return .near }
        // (a transition that waits for somebody to touch it from the left would begin to play)
        if b.cutsIn, a.kind.isVideo, abs(b.start - a.end) < gapMin * 2 { return .apart }
        if a.cutsIn, b.kind.isVideo, abs(a.start - b.end) < gapMin * 2 { return .apart }
        return nil
    }

    private func sortedPictures(_ sorts: Sorts, _ lane: [UUID: Int], _ mostNew: Int, _ did: inout Tidied) -> Sorted? {
        // what lies on V1 itself: a shot belongs there, a title over an empty place goes up
        let first = switches(1), stays = overlays.indices.filter { lane[overlays[$0].id] == 1 && (first & 8 != 0 || sorts.of[overlays[$0].id] == .video) }
        let still = Set(stays), up = overlays.indices.filter { !still.contains($0) }
        guard !up.isEmpty else { return nil }
        func l(_ i: Int) -> Int { lane[overlays[i].id] ?? 2 }
        func kind(_ i: Int) -> TrackKind { sorts.of[overlays[i].id] ?? .texts }

        var meetings: [(low: Int, high: Int, how: Pile.Meeting)] = []
        for (n, j) in up.enumerated() { for i in up[..<n] { if let m = Self.meeting(overlays[i], overlays[j]) { meetings.append((i, j, m)) } } }

        // the rows as they are, and in them what holds together: all of a kind, those that touch, those a transition joins
        struct Row { var sort: Int, items: [Int], ways: [[[Int]]] }
        var rows: [Row] = [], kinds: [Int: TrackKind] = [:]
        for (n, all) in Dictionary(grouping: up, by: l).sorted(by: { $0.key < $1.key }) {
            let sw = switches(n)
            if sw & 8 != 0 {
                // a locked track is one thing nobody comes to
                let own = Set(all.map(kind)), s = 1024 + n * 16 + sw
                if own.count == 1 { kinds[s] = own.first }
                rows.append(Row(sort: s, items: all, ways: [[all]]))
                continue
            }
            for (k, some) in Dictionary(grouping: all, by: kind).sorted(by: { $0.key < $1.key }) {
                let s = k.rawValue * 16 + sw, index = Dictionary(some.map { (overlays[$0].id, $0) }, uniquingKeysWith: { a, _ in a })
                kinds[s] = k
                let chains = Self.chains(some.map { overlays[$0] }).map { $0.map { index[$0.id]! } }
                var runs: [[Int]] = []
                for c in chains {
                    if let last = runs.last?.last, abs(overlays[c[0]].start - overlays[last].end) < Self.gapMin { runs[runs.count - 1] += c } else { runs.append(c) }
                }
                rows.append(Row(sort: s, items: some, ways: [[some], runs, chains]))
            }
        }
        func rank(_ s: Int) -> Int? { kinds[s]?.rawValue }
        // (the same knots come in the same order however the tracks lie now, so a second run finds the same)
        func pile(_ way: [Int]) -> Pile {
            let knots = zip(rows, way).flatMap { r, w in r.ways[min(w, r.ways.count - 1)].map { Pile.Knot(items: $0, sort: r.sort) } }
            func key(_ k: Pile.Knot) -> (Double, Double, String) {
                let o = k.items.map { overlays[$0] }.min { ($0.start, $0.end, $0.id.uuidString) < ($1.start, $1.end, $1.id.uuidString) }!
                return (o.start, o.end, o.id.uuidString)
            }
            return Pile(knots.map { ($0, key($0)) }.sorted { $0.1 < $1.1 }.map(\.0), meetings, count: overlays.count)
        }
        var way = rows.map { $0.ways.count - 1 }
        guard let fine = pile(way).laid(rank) else { return nil }

        // as it is now
        let top = lane.values.max() ?? 1, now = (2...max(2, top)).map { n in Set(rows.filter { $0.items.contains { l($0) == n } }.map(\.sort)) }
        if top >= 2, !up.contains(where: { l($0) == 1 }), now.allSatisfy({ $0.count == 1 }) {
            let order = now.compactMap { rank($0.first!) }
            let crossed = order.indices.reduce(0) { n, j in n + order[..<j].count { $0 > order[j] } }
            let count = (2...top).map { n in up.count { l($0) == n } }
            if !fine.cost.lexicographicallyPrecedes([now.count, crossed, Pile.odd(count, now.map { $0.first! }, rank)]) {
                did.cross(now.map { kinds[$0.first!] })
                return nil
            }
        }

        // rows that can stay whole for the same price do, then at least what touches
        for k in rows.indices.sorted(by: { rows[$0].items.count > rows[$1].items.count }) where rows[k].ways.count > 1 {
            for w in 0..<(rows[k].ways.count - 1) {
                var other = way
                other[k] = w
                guard let b = pile(other).laid(rank), !fine.cost.lexicographicallyPrecedes(b.cost) else { continue }
                way = other
                break
            }
        }
        let p = pile(way)
        guard let b = p.laid(rank) else { return nil }
        let raised = b.tracks
        var out: [UUID: Int] = [:], sw: [Int: Int] = [:], order: [Int] = []
        guard raised.count(where: { !$0.isEmpty }) <= max(0, top - 1) + mostNew else { did.tangled = 1 + raised.count { !$0.isEmpty }; return nil }
        for i in stays { out[overlays[i].id] = 1 }
        for (t, some) in raised.enumerated() where !some.isEmpty {
            order.append(b.sorts[t])
            let n = order.count + 1
            for i in some.flatMap({ p.knots[$0].items }) { out[overlays[i].id] = n }
            sw[n] = b.sorts[t] % 16
        }
        did.cross(order.map { kinds[$0] })
        did.count(order.filter { $0 < 1024 }.map { (kinds[$0]!, $0 % 16) })
        return (out, sw)
    }

    private func sortedSounds(_ sorts: Sorts, _ ear: [UUID: Int], _ did: inout Tidied) -> Sorted? {
        guard !audio.isEmpty else { return nil }
        struct Row { var kind: TrackKind, sw: Int, from: Int, items: [AudioItem] }
        func meet(_ a: AudioItem, _ b: AudioItem) -> Bool { a.start < b.end - 0.001 && b.start < a.end - 0.001 }
        func free(_ a: [AudioItem], _ b: [AudioItem]) -> Bool { !a.contains { x in b.contains { meet(x, $0) } } }
        /// Two people who take turns, everybody on a track of their own: that is how it was cut.
        func turns(_ a: [AudioItem], _ b: [AudioItem]) -> Bool {
            func who(_ s: [AudioItem]) -> Set<String> { Set(s.map { $0.file.hasPrefix("voiceover-") ? "voiceover-" : $0.file }) }
            guard let a0 = a.map(\.start).min(), let a1 = a.map(\.end).max(), let b0 = b.map(\.start).min(), let b1 = b.map(\.end).max() else { return false }
            return a0 < b1 && b0 < a1 && who(a).isDisjoint(with: who(b))
        }
        var out: [Row] = []
        var groups: [Int: [Row]] = [:]
        for (l, all) in Dictionary(grouping: audio, by: { ear[$0.id] ?? 1 }).sorted(by: { $0.key < $1.key }) {
            let sw = switches(l, sound: true), by = Dictionary(grouping: all) { sorts.of[$0.id] ?? .sounds }
            if sw & 8 != 0 {
                let main = by.max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }!.key
                out.append(Row(kind: main, sw: sw, from: l, items: all))
                continue
            }
            for (k, some) in by { groups[k.rawValue * 16 + sw, default: []].append(Row(kind: k, sw: sw, from: l, items: some.sorted { ($0.start, $0.id.uuidString) < ($1.start, $1.id.uuidString) })) }
        }
        for (_, rows) in groups {
            var whole: [Row] = []
            for r in rows {
                if let k = whole.firstIndex(where: { free($0.items, r.items) && !(r.kind == .voice && turns($0.items, r.items)) }) { whole[k].items += r.items } else { whole.append(r) }
            }
            if rows[0].kind != .voice, whole.count > 1 {
                // piece by piece, the fewest tracks there can be; everything stays with what it lay with if it can
                var single: [(row: Row, ends: [Int: Double])] = []
                let all = rows.flatMap { r in r.items.map { (a: $0, from: r.from) } }.sorted { ($0.a.start, $0.a.id.uuidString) < ($1.a.start, $1.a.id.uuidString) }
                for (a, from) in all {
                    let open = single.indices.filter { free(single[$0].row.items, [a]) }
                    if let k = open.max(by: { (single[$0].ends[from] ?? -1, $1) < (single[$1].ends[from] ?? -1, $0) }) {
                        single[k].row.items.append(a)
                        single[k].row.from = min(single[k].row.from, from)
                        single[k].ends[from] = a.end
                    } else { single.append((Row(kind: rows[0].kind, sw: rows[0].sw, from: from, items: [a]), [from: a.end])) }
                }
                if single.count < whole.count { whole = single.map(\.row) }
            }
            out += whole
        }
        out.sort { ($0.kind.rawValue, $0.sw & 7, $0.from, $0.items[0].start) < ($1.kind.rawValue, $1.sw & 7, $1.from, $1.items[0].start) }
        var lane: [UUID: Int] = [:], sw: [Int: Int] = [:]
        for (k, r) in out.enumerated() {
            for a in r.items { lane[a.id] = k + 1 }
            sw[k + 1] = r.sw
        }
        guard lane != ear else { return nil }
        did.count(out.filter { $0.sw & 8 == 0 }.map { ($0.kind, $0.sw) })
        return (lane, sw)
    }
}

extension Tidied {
    /// What to say to the person: what happened, and what stayed where it was and why.
    var sentence: String {
        var out: [String] = []
        if let n = tangled {
            out.append(L("The picture tracks stayed as they are: so much lies over each other that sorting them would take \(n) tracks.", "Obrazové stopy zůstaly, jak jsou: tolik věcí leží přes sebe, že by srovnané zabraly \(n) stop."))
            if !isNothing { out.append(L("The sound is tidied.", "Zvuk je uklizený.")) }
        } else if isNothing {
            out.append(L("Nothing to tidy, the tracks are in order.", "Není co uklízet, stopy jsou srovnané."))
        } else {
            out.append(L("Tidied. The picture and the sound stayed the same.", "Uklizeno. Obraz i zvuk zůstaly stejné."))
        }
        if let c = crossed.first {
            let a = seen.first ?? c.top.name, b = seen.last ?? c.low.name
            out.append(L("\"\(a)\" stays above \"\(b)\", because they cover each other there.", "„\(a)“ zůstává nad stopou „\(b)“, protože se tam překrývají."))
        }
        let names = locked.map { l in
            let a = l.seen.first ?? l.was, b = l.seen.last ?? l.now
            return a == b ? a : L("\(a) (now \(b))", "\(a) (teď \(b))")
        }.joined(separator: ", ")
        if locked.count == 1 { out.append(L("\(names) is locked, nothing on it changed.", "Stopa \(names) je zamčená, nic se na ní nezměnilo.")) }
        if locked.count > 1 { out.append(L("\(names) are locked, nothing on them changed.", "Stopy \(names) jsou zamčené, nic se na nich nezměnilo.")) }
        if let k = switched.first, locked.isEmpty {
            let name = called ?? k.name
            out.append(L("\"\(name)\" has more tracks, because some of them are hidden, silent or alone.", "„\(name)“ má víc stop, protože některé z nich jsou skryté, ztlumené nebo sólo."))
        }
        if let u = unnamed.first {
            let more = unnamed.count - 1
            out.append(more == 0 ? L("The name \"\(u.name)\" is gone, its things are on \"\(u.on)\" now.", "Jméno „\(u.name)“ zmizelo, věci z té stopy jsou teď na stopě „\(u.on)“.")
                : L("The name \"\(u.name)\" and \(more) more are gone, their tracks were joined with others.", "Jméno „\(u.name)“ a další (\(more)) zmizela, ty stopy se spojily s jinými."))
        }
        return out.joined(separator: " ")
    }

    /// The same for a model, with everything.
    var words: String {
        func names(_ k: [TrackKind]) -> String { k.map { "\"\($0.name)\"" }.joined(separator: ", ") }
        var out = [isNothing ? "nothing to tidy" : "tidied, \(was) tracks before and \(now) now, \(moved) things on another track, the picture and the sound are the same"]
        if let n = tangled { out.append("the picture tracks stayed as they are, sorted they would be \(n)") }
        for c in crossed { out.append("\"\(c.top.name)\" stayed over \"\(c.low.name)\", they cover each other") }
        if !more.isEmpty { out.append("more tracks of \(names(more)), because some of it plays at the same time") }
        if !switched.isEmpty { out.append("more tracks of \(names(switched)), because their switches differ") }
        if !locked.isEmpty { out.append("locked and not touched: \(locked.map { $0.was == $0.now ? $0.was : "\($0.was), now \($0.now)" }.joined(separator: ", "))") }
        for u in unnamed { out.append("the name \"\(u.name)\" is gone, most of its things are on \"\(u.on)\" now") }
        return out.joined(separator: "; ")
    }
}

private extension Sorts {
    /// What the track of a kind closest to the line is called.
    func first(_ k: TrackKind) -> String? {
        let sound = [.voice, .music, .sounds].contains(k)
        return (sound ? sounds : pictures).filter { $0.value == k }.keys.min().map { name($0, sound: sound) }
    }
    /// The names of the highest track of the upper kind and of the nearest one under it with the lower kind.
    func seen(_ c: Tidied.Over?) -> [String] {
        guard let c, let low = pictures.filter({ $0.value == c.low }).keys.min() else { return [] }
        guard let top = pictures.filter({ $0.value == c.top && $0.key > low }).keys.max() else { return [] }
        let under = pictures.filter { $0.value == c.low && $0.key < top }.keys.max() ?? low
        return [name(top), name(under)]
    }
}

private extension Tidied {
    /// Kinds that lie over one they belong under (the tracks from the bottom up).
    mutating func cross(_ order: [TrackKind?]) {
        for (j, k) in order.enumerated() {
            guard let k else { continue }
            for case let x? in order[..<j] where x > k && !crossed.contains(Over(top: k, low: x)) { crossed.append(Over(top: k, low: x)) }
        }
    }
    /// Why there is more than one track of a kind.
    mutating func count(_ tracks: [(TrackKind, Int)]) {
        for (k, some) in Dictionary(grouping: tracks, by: \.0).sorted(by: { $0.key < $1.key }) {
            let ways = Set(some.map(\.1)).count
            if ways > 1 { switched.append(k) }
            if some.count > ways { more.append(k) }
        }
    }
}

// MARK: New things

extension Project {
    /// New things nobody put on a certain track go to the one of their kind, where there is room on it. When the tracks
    /// are in order and none has room, they get a new one in its right place. Anything else stays where it came.
    mutating func sortIn(_ new: Set<UUID>) {
        for o in overlays.filter({ new.contains($0.id) }).sorted(by: { $0.start < $1.start }) { sortIn(o) }
        for a in audio.filter({ new.contains($0.id) }).sorted(by: { $0.start < $1.start }) { sortIn(a) }
    }

    /// The tracks (without `id`) and what is on them, nil: different things. Locked ones don't count.
    private func laid(_ lane: [UUID: Int], _ s: Sorts, but id: UUID, sound: Bool) -> [Int: TrackKind?] {
        var out: [Int: Set<TrackKind>] = [:]
        for (x, l) in lane where x != id && !lockedLane(l, sound: sound) { out[l, default: []].insert(s.of[x] ?? .video) }
        return out.mapValues { $0.count == 1 ? $0.first : nil }
    }
    /// Every track has one kind of things and they follow each other as Tidy would lay them.
    private static func ordered(_ laid: [Int: TrackKind?]) -> Bool {
        let all = laid.sorted { $0.key < $1.key }.map(\.value)
        return !all.contains(nil) && zip(all, all.dropFirst()).allSatisfy { $0! <= $1! }
    }

    private mutating func sortIn(_ o: Overlay) {
        let s = sorts()
        guard let k = s.of[o.id], k != .video else { return }
        var lane = overlayLanes
        let own = lane[o.id] ?? 2, laid = laid(lane, s, but: o.id, sound: false).filter { $0.key > 1 }, ordered = Self.ordered(laid)
        let others = overlays.filter { $0.id != o.id }, met = others.compactMap { x in Self.meeting(x, o).map { (lane: lane[x.id] ?? 2, how: $0) } }
        // it is never put under what it should cover: in order that is its own kind and the lower ones, otherwise everything
        let top = met.filter { m in m.how != .apart && (!ordered || (laid[m.lane] ?? .video).map { $0 <= k } ?? true) }.map(\.lane).max() ?? 1
        let room = laid.filter { l, kind in kind == k && switches(l) == 0 && l > top && !met.contains { $0.lane == l && $0.how != .near } }.keys
        if let l = room.min() {
            guard l != own else { return }
            lane[o.id] = l
        } else {
            guard ordered else { return }
            let n = 1 + (laid.filter { $0.value! <= k }.keys.max() ?? 1)
            // alone on a track right there
            if own == n && !others.contains(where: { lane[$0.id] == n }) || holds(n, sound: false) { return }
            lane = lane.mapValues { $0 >= n ? $0 + 1 : $0 }
            lane[o.id] = n
            openName(n, sound: false)
        }
        lieOn(lane)
        applySwitches()
    }

    private mutating func sortIn(_ a: AudioItem) {
        let s = sorts()
        guard let k = s.of[a.id] else { return }
        var ear = soundLanes
        let own = ear[a.id] ?? 1, laid = laid(ear, s, but: a.id, sound: true), ordered = Self.ordered(laid)
        let others = audio.filter { $0.id != a.id }
        func free(_ l: Int) -> Bool { !others.contains { ear[$0.id] == l && $0.start < a.end - 0.001 && $0.end > a.start + 0.001 } }
        if let l = laid.filter({ $0.value == k && switches($0.key, sound: true) == 0 && free($0.key) }).keys.min() {
            guard l != own else { return }
            ear[a.id] = l
        } else {
            guard ordered else { return }
            let n = 1 + (laid.filter { $0.value! <= k }.keys.max() ?? 0)
            if own == n && !others.contains(where: { ear[$0.id] == n }) || holds(n, sound: true) { return }
            ear = ear.mapValues { $0 >= n ? $0 + 1 : $0 }
            ear[a.id] = n
            openName(n, sound: true)
        }
        for i in audio.indices { audio[i].lane = ear[audio[i].id] }
        applySwitches()
    }

    /// A locked track from `n` on: nothing opens under it, it doesn't move.
    private func holds(_ n: Int, sound: Bool) -> Bool {
        (tracks?.locked ?? []).contains { $0.hasPrefix(sound ? "A" : "V") && Int($0.dropFirst()) ?? 0 >= n }
    }

    /// The switches and the names of the tracks from `n` on belong to the next one.
    private mutating func openName(_ n: Int, sound: Bool) {
        guard var t = tracks else { return }
        func later(_ l: [String]) -> [String] {
            l.map { x in
                guard x.hasPrefix(sound ? "A" : "V"), let i = Int(x.dropFirst()), i >= n else { return x }
                return Self.name(i + 1, sound: sound)
            }
        }
        (t.hidden, t.silent, t.alone, t.locked) = (later(t.hidden), later(t.silent), later(t.alone), later(t.locked))
        t.names = Dictionary(t.names.map { (later([$0.key])[0], $0.value) }, uniquingKeysWith: { a, _ in a })
        tracks = t
    }
}
