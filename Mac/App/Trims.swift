import CoreGraphics
import Foundation
@testable import Bombocut

// What the mouse takes hold of on the timeline besides the clips themselves, as plain arithmetic: edges of transitions,
// keyframes, points of a speed curve and what plays inside a clip (see TrimsTests).

// MARK: Transitions

/// How long the transition on a cut can be, worked out once when an edge of it is taken.
struct JoinPull {
    let joint: Project.Joint
    private(set) var cut: CutTransition
    /// Footage left behind the end of the first clip and before the start of the second one, in seconds of the video,
    /// and the most a transition takes from each.
    private let tail: Double, head: Double, capA: Double, capB: Double
    /// The length it has now. (One that is written longer than the clips allow counts as long as it can be seen.)
    private(set) var now = 0.5
    private(set) var least = 0.1, most = 3.0
    enum Stop { case footage, short, most }
    private var stop = Stop.most, give = 0.0

    init?(_ j: Project.Joint) {
        guard var c = j.cut else { return nil }
        c.handles = true   // (projects from before had them overlap: a changed transition uses the footage past the cut)
        (joint, cut) = (j, c)
        (tail, head) = (j.before.tailHandle, j.after.headHandle)
        (capA, capB) = (j.before.duration * 0.45, j.after.duration * 0.45)
        if c.style == nil, c.kind == .smooth { (least, most) = (0.04, 0.6) }
        let full = shape(c.duration)
        func same(_ d: Double) -> Bool { let x = shape(d); return abs(x.ahead - full.ahead) < 1e-6 && abs(x.behind - full.behind) < 1e-6 }
        let short = same(0) ? c.duration : Self.edge(0, c.duration) { !same($0) }
        now = c.duration - short < 1e-4 ? c.duration : short
        // no longer than where the two would have to give up more of what is seen
        give = full.shrink
        let limit = max(most, now)
        if shape(limit).shrink > give + 1e-4 { (most, stop) = (Self.edge(now, limit) { shape($0).shrink <= give + 1e-4 }, .footage) } else { most = limit }
        least = min(least, now)
    }
    /// Where something stops being true between two lengths.
    private static func edge(_ a: Double, _ b: Double, _ holds: (Double) -> Bool) -> Double {
        var (a, b) = (a, b)
        for _ in 0..<40 { let m = (a + b) / 2; if holds(m) { a = m } else { b = m } }
        return a
    }
    /// As long as it is really seen when it is written `d` long.
    func seen(_ d: Double) -> Double { let s = shape(d); return s.ahead + s.behind }
    /// It can be exactly this long, and nothing else gets shorter by it.
    func fits(_ d: Double) -> Bool { d >= least - 0.001 && d <= most + 0.001 && seen(d) > d - 0.02 }

    /// The same sums as `Project.cutShape`, without asking the clips again. `ahead` and `behind`: from the start of the
    /// second clip.
    func shape(_ d: Double) -> (ahead: Double, behind: Double, shrink: Double) {
        var t = min(tail, d / 2), h = min(head, d / 2)
        t = min(tail, d - h)
        h = min(head, d - t)
        t = min(t, capB)
        h = min(h, capA)
        let s = max(0, min(d - t - h, capB - t, capA - h))
        return (h, s + t, s)
    }

    /// An edge pulled by the hand, `out` seconds away from the cut (less than 0: towards it). It goes with the mouse as
    /// long as there is footage on its side. `stop`: it would go further, but it can't.
    func pulled(leading: Bool, _ out: Double, frame: Double) -> (length: Double, stop: Stop?) {
        func edge(_ d: Double) -> Double { let s = shape(d); return leading ? s.ahead : s.behind }
        // (longer by whole frames: each edge goes by half of one)
        let step = frame, way = out < 0 ? -1.0 : 1
        var d = now, gone = 0.0
        while gone < abs(out) - step / 4 {
            let n = min(most, max(least, d + way * step)), by = abs(edge(n) - edge(d))
            if abs(n - d) < 1e-9 { return (d, way > 0 ? stop : nil) }
            // (its side is used up: longer it can't get this way, and shorter the other side goes first)
            if by < 1e-9, way > 0 { return (d, leading ? (edge(d) > head - 1e-6 ? .footage : .short) : edge(d) > tail - 1e-6 ? .footage : .short) }
            gone += by < 1e-9 ? step : by
            d = n
        }
        return (d, nil)
    }
}

extension Project.Joint {
    /// The same cut after the one between `a` and `b` moved by `d`: the transition can lie elsewhere on it then, there is
    /// more footage on one side and less on the other.
    func rolled(_ a: UUID, _ b: UUID, by d: Double) -> Project.Joint {
        var j = self
        if before.id == a { j.before = before.trimmed(toLength: before.duration + d, leading: false) }
        if before.id == b { j.before = before.trimmed(toLength: before.duration - d, leading: true) }
        if after.id == a { j.after = after.trimmed(toLength: after.duration + d, leading: false) }
        if after.id == b { j.after = after.trimmed(toLength: after.duration - d, leading: true) }
        guard id == b else { return j }
        j.start += d
        // (on V1 the second one starts sooner by what the two overlap)
        if lane == 1 { j.start += Project.cutShape(cut, before, after).shrink - Project.cutShape(cut, j.before, j.after).shrink }
        return j
    }
}

// MARK: Keyframes

extension Project {
    /// Two keyframes of one clip are never closer (see `setKey`, under 0.025 s they are the same moment).
    static let keysApart = 0.04

    /// Which of these keyframes are there, with whose they are and when.
    func marks(of keys: Set<UUID>) -> [(owner: UUID, mark: KeyMark)] {
        guard !keys.isEmpty else { return [] }
        let some = clips.filter { !$0.keyframes.isEmpty }.map(\.id) + overlays.filter { !$0.keys.isEmpty || !($0.clip?.clip.keyframes.isEmpty ?? true) }.map(\.id) + stacks.filter { !$0.keyframes.isEmpty }.map(\.id)
        return some.flatMap { id in keyMarks(id).filter { keys.contains($0.id) }.map { (id, $0) } }
    }

    /// How far these can go together: each stays in its clip and between the keyframes that stay.
    func keyRoom(_ keys: Set<UUID>) -> ClosedRange<Double> { keyWalls(keys).room }
    /// `clip`: on that side it is the clip itself that ends, not another keyframe that is in the way.
    func keyWalls(_ keys: Set<UUID>) -> (room: ClosedRange<Double>, clip: (before: Bool, after: Bool)) {
        var lo = -Double.infinity, hi = Double.infinity, before = false, after = false
        for id in Set(marks(of: keys).map(\.owner)) {
            guard let start = clipStart(id), let long = clipAnywhere(id)?.duration ?? overlays.first(where: { $0.id == id })?.duration ?? stack(named: id).flatMap(stackTime).map({ $0.end - $0.start }) else { continue }
            let all = keyMarks(id).sorted { $0.at < $1.at }
            for (n, k) in all.enumerated() where keys.contains(k.id) {
                let a = n > 0 && !keys.contains(all[n - 1].id) ? all[n - 1].at + Self.keysApart : n > 0 ? -.infinity : start
                let b = n + 1 < all.count && !keys.contains(all[n + 1].id) ? all[n + 1].at - Self.keysApart : n + 1 < all.count ? .infinity : start + long
                if a - k.at > lo { (lo, before) = (a - k.at, n == 0) }
                if b - k.at < hi { (hi, after) = (b - k.at, n + 1 == all.count) }
            }
        }
        return (lo.isFinite || hi.isFinite ? min(0, lo)...max(0, hi) : 0...0, (before, after))
    }

    /// These keyframes earlier or later, with everything they hold. `by` goes as far as there is room.
    mutating func moveKeys(_ keys: Set<UUID>, by: Double) {
        let d = keyRoom(keys).clamp(by)
        guard abs(d) > 1e-6 else { return }
        for id in Set(marks(of: keys).map(\.owner)) {
            if stackKeys(id, at: .infinity, { s, long in
                for k in s.keyframes.indices where keys.contains(s.keyframes[k].id) { s.keyframes[k].t = min(max(0, s.keyframes[k].t + d), long) }
                s.keyframes.sort { $0.t < $1.t }
            }) { continue }
            if clipAnywhere(id) != nil {
                editClips([id]) { c in
                    let rt = c.retime
                    for k in c.keyframes.indices where keys.contains(c.keyframes[k].id) { c.keyframes[k].t = rt.source(atLocal: min(max(0, rt.local(atSource: c.keyframes[k].t) + d), rt.outDuration)) }
                    c.keyframes.sort { $0.t < $1.t }
                }
            } else if let k = overlays.firstIndex(where: { $0.id == id }) {
                for n in overlays[k].keys.indices where keys.contains(overlays[k].keys[n].id) { overlays[k].keys[n].t = min(max(0, overlays[k].keys[n].t + d), overlays[k].duration) }
                overlays[k].keys.sort { $0.t < $1.t }
            }
        }
    }
}

// MARK: Slip

extension Project {
    func canSlip(_ ids: Set<UUID>) -> Bool { audio.contains { ids.contains($0.id) && $0.canSlip } || ids.contains { clipAnywhere($0)?.canSlip == true } }
    /// How far what plays in these can go, in seconds of the video. More than 0: to the right, something earlier comes in.
    /// A transition keeps the footage it plays over, so nothing on the track moves.
    func slipRoom(_ ids: Set<UUID>) -> ClosedRange<Double> {
        var some = ids.compactMap { clipAnywhere($0)?.slipRoom } + audio.filter { ids.contains($0.id) }.compactMap(\.slipRoom)
        for j in joints where j.cut != nil && (ids.contains(j.id) || ids.contains(j.before.id)) {
            let s = Self.cutShape(j.cut, j.before, j.after)
            if ids.contains(j.id), s.head > 0 { some.append(-.infinity...max(0, j.after.headHandle - s.head)) }
            if ids.contains(j.before.id), s.tail > 0 { some.append(min(0, s.tail - j.before.tailHandle)...(.infinity)) }
        }
        guard !some.isEmpty else { return 0...0 }
        return min(0, some.map(\.lowerBound).max()!)...max(0, some.map(\.upperBound).min()!)
    }
    /// What plays in these moves and they stay where they are, all by the same.
    mutating func slip(_ ids: Set<UUID>, by: Double) {
        let d = slipRoom(ids).clamp(by)
        guard abs(d) > 1e-6 else { return }
        editClips(ids) { $0 = $0.slipped(by: d) }
        for k in audio.indices where ids.contains(audio[k].id) { audio[k] = audio[k].slipped(by: d) }
    }
}
extension Clip {
    /// Seconds of the footage in one second of the video, for the whole clip.
    private var pace: Double { (outPoint - inPoint) / max(0.001, duration) }
    var slipRoom: ClosedRange<Double>? { canSlip ? (outPoint - sourceDuration) / pace...inPoint / pace : nil }
    /// (its curve stays with the clip as its keyframes do, so it is just as long)
    func slipped(by d: Double) -> Clip {
        guard canSlip else { return self }
        var c = self
        c.slip(to: inPoint - d * pace)
        c.speedCurve = speedCurve
        return c
    }
}
extension AudioItem {
    var slipRoom: ClosedRange<Double>? { canSlip ? min(0, inPoint + duration * speed - sourceDuration) / speed...inPoint / speed : nil }
    func slipped(by d: Double) -> AudioItem { guard canSlip else { return self }; var a = self; a.inPoint = min(max(0, inPoint - d * speed), max(0, sourceDuration - duration * speed)); return a }
}

// MARK: The speed curve

enum Bend {
    /// Where a speed is, 0 at the top and 1 at the bottom. Small changes are seen well and ten times faster still fits.
    static func y(_ v: Double) -> Double {
        let l = log10(max(0.01, v))
        return 0.5 - 0.52 * l / (abs(l) + 0.35)
    }
    static func v(_ y: Double) -> Double {
        let f = max(-0.741, min(0.741, (0.5 - y) / 0.52)), v = pow(10, 0.35 * f / (1 - abs(f)))
        return abs(log10(v)) < 0.03 ? 1 : (min(10, max(0.1, v)) * 100).rounded() / 100
    }
    /// The nearest speed people say: half, twice, four times, and tenths between them.
    static func even(_ v: Double) -> Double {
        if let n = [0.25, 0.5, 1, 2, 3, 4, 5, 8].first(where: { abs(log10(v / $0)) < 0.025 }) { return n }
        return v > 1 ? (v * 10).rounded() / 10 : (v * 20).rounded() / 20
    }
    /// 2,5× and 0,4×
    @MainActor static func name(_ v: Double) -> String {
        var t = String(format: v < 0.995 ? "%.2f" : "%.1f", v)
        while t.contains("."), t.hasSuffix("0") || t.hasSuffix(".") { t.removeLast() }
        return t.replacingOccurrences(of: ".", with: L(".", ",")) + "×"
    }
    /// There is room for the hand between the points of a clip this wide. (On a short one they would be in the way of
    /// moving it.)
    static func takes(_ c: Clip, _ wide: CGFloat) -> Bool {
        guard c.hasCurve, !c.still, let n = c.speedCurve?.count else { return false }
        return wide >= 48 * CGFloat(max(1, n - 1))
    }
    /// A second of the clip as the points have it, 0 to 1 of the footage.
    static func place(_ c: Clip, _ rt: Retime, at local: Double) -> Double {
        let source = rt.source(atLocal: min(max(0, local), rt.outDuration))
        return (source - c.inPoint) / max(0.001, c.outPoint - c.inPoint)
    }
    /// How fast it goes at this second of the clip.
    static func speed(_ c: Clip, _ rt: Retime, at local: Double) -> Double { SpeedCurve.value(c.speedCurve ?? [], at: place(c, rt, at: local)) }
    /// What transitions cover at the start and at the end of a clip, in points of the screen.
    struct Ends: Equatable { var start: CGFloat = 0, end: CGFloat = 0 }
    /// The points as they lie on a clip `size` big. The first and the last one stand a little inside, always on the line:
    /// the edges are for trimming.
    static func dots(_ c: Clip, _ rt: Retime, head: Double, px: Double, _ size: CGSize, ends: Ends = Ends()) -> [CGPoint] {
        guard let p = c.speedCurve, c.hasCurve, p.count > 1 else { return [] }
        let len = c.outPoint - c.inPoint, last = p.count - 1
        var xs = p.map { CGFloat((rt.local(atSource: c.inPoint + $0.t * len) - head) * px) }
        // (never past the point next to them)
        let low = max(15, ends.start + 15), high = size.width - max(15, ends.end + 15)
        xs[0] = max(xs[0], min(low, xs[1] - 14))
        xs[last] = min(xs[last], max(high, xs[last - 1] + 14))
        return xs.enumerated().map { n, x in
            let v = n == 0 || n == last ? speed(c, rt, at: Double(x) / px + head) : p[n].v
            return CGPoint(x: x, y: CGFloat(y(v)) * size.height)
        }
    }
}

/// A point of a curve in the hand. Up and down is how fast, along is where: which of the two, the first move says.
struct BendPull {
    var id: UUID, n: Int, points: [SpeedPoint], from: CGPoint
    /// The height of the picture on the clip and how much of the footage one point of the screen is there.
    var high: Double, along: Double
    var up: Bool?
    private var last: CGPoint?, gone = CGPoint.zero
    init(id: UUID, n: Int, points: [SpeedPoint], from: CGPoint, high: Double, along: Double) {
        (self.id, self.n, self.points, self.from, self.high, self.along) = (id, n, points, from, high, along)
    }
    /// `fine`: a fifth of the way of the mouse, and it catches nowhere.
    mutating func points(at: CGPoint, fine: Bool = false) -> [SpeedPoint] {
        let was = last ?? from, k = fine ? 0.2 : 1
        gone.x += (at.x - was.x) * k
        gone.y += (at.y - was.y) * k
        last = at
        let inner = n > 0 && n < points.count - 1
        if up == nil { up = !inner || abs(gone.y) >= abs(gone.x) }
        let old = points[n]
        var q = points
        if up! {
            let v = Bend.v(Bend.y(old.v) + Double(gone.y) / high)
            q[n].v = fine ? v : Bend.even(v)
        } else if inner {
            q[n].t = min(max(old.t + Double(gone.x) * along, points[n - 1].t + 0.02), points[n + 1].t - 0.02)
        }
        return q
    }
}
