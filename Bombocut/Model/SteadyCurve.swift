import Foundation

// The measured motion of a shot, how it is saved, and the corrections made from it (iOS 1.6 01).

/// What the camera did, measured on every frame of the footage. Kept with the clip, so changing the mode or a slider
/// never needs another analysis.
struct StabMotion: Codable, Hashable {
    var extra = Extra()
    /// Picture width / height.
    var aspect: Double
    /// Source seconds of every frame, packed (64-bit).
    var times: String
    /// How the picture moved since the frame before, packed: eight strengths a frame (`StabBasis`, 32-bit).
    var moves: String
    /// How sure each of them is, packed: one byte a frame (0: not measured, filled in from its neighbours).
    var sure: String
    /// Frames where another shot starts (nothing is measured across them).
    var cuts: [Int] = []
    /// When a place in the picture is read out, after the middle of it: seconds for one picture height to the right
    /// and up. 0, 0: all at once (or it can't be told).
    var readout: [Double] = [0, 0]
    /// When `readout` couldn't be told: the best guess of it, for straightening the wobble by hand. 0, 0: there is nothing
    /// to straighten (a composed picture).
    var guess: [Double]?
    /// How the picture moves while each frame is read out, when it is known better than the moves tell (a gyro),
    /// packed: speed and bend (`SteadyFrame`) of the first four ways, 32-bit. A version that doesn't know it works them
    /// out from the moves like for any other footage.
    var within: String?
    /// How sharp each frame is, packed: two bytes a frame (`EvenPlan` evens it out). nil: measured before that existed.
    var sharp: String?

    init(aspect: Double, t: [Double], moves m: [StabVec], sure: [Double], cuts: [Int], readout: [Double], guess: [Double]? = nil) {
        self.aspect = aspect
        times = t.withUnsafeBufferPointer { Data(buffer: $0) }.base64EncodedString()
        let f = m.flatMap { v in (0..<8).map { Float(v[$0]) } }
        moves = f.withUnsafeBufferPointer { Data(buffer: $0) }.base64EncodedString()
        self.sure = Data(sure.map { UInt8(min(max($0, 0), 1) * 255) }).base64EncodedString()
        self.cuts = cuts
        self.readout = readout
        self.guess = guess
    }

    /// The wobble was found, or straightened by hand already.
    var wobbles: Bool { readout.contains { $0 != 0 } }

    /// What straightening it by hand goes by (nil: nothing to straighten).
    var byHand: [Double]? {
        if wobbles { return readout }
        let g = guess ?? Self.usualReadout(aspect)
        return g.count == 2 && g.contains { $0 != 0 } ? g : nil
    }

    /// An ordinary camera: 8 ms along the shorter side of the picture, from its top (a phone held upright: from the right).
    static func usualReadout(_ aspect: Double) -> [Double] { aspect >= 1 ? [0, -0.008] : [-0.008 / max(aspect, 0.1), 0] }

    // (the packed parts are long: their ends tell two analyses apart well enough for a hash)
    func hash(into h: inout Hasher) {
        h.combine(aspect); h.combine(cuts); h.combine(readout)
        h.combine(times.utf8.count); h.combine(moves.utf8.count)
        for c in moves.utf8.suffix(48) { h.combine(c) }
    }

    /// Unpacked; nil when the parts don't fit together.
    var frames: (t: [Double], moves: [StabVec], sure: [Double])? {
        guard let a = Data(base64Encoded: times), let b = Data(base64Encoded: moves), a.count % 8 == 0 else { return nil }
        let n = a.count / 8
        guard n > 0, b.count == n * 32 else { return nil }
        let t = a.withUnsafeBytes { r in (0..<n).map { r.loadUnaligned(fromByteOffset: $0 * 8, as: Double.self) } }
        let m = b.withUnsafeBytes { r in
            (0..<n).map { i -> StabVec in
                var v = StabVec()
                for j in 0..<8 {
                    let x = Double(r.loadUnaligned(fromByteOffset: (i * 8 + j) * 4, as: Float.self))
                    v[j] = x.isFinite ? x : 0
                }
                return v
            }
        }
        let s = Data(base64Encoded: sure).map { $0.map { Double($0) / 255 } } ?? []
        return (t, m, s.count == n ? s : [Double](repeating: 1, count: n))
    }

    /// `within`, unpacked; nil when there is none or it doesn't fit the frames.
    func readingOut(_ n: Int) -> (speed: [StabVec], bend: [StabVec])? {
        guard let d = within.flatMap({ Data(base64Encoded: $0) }), n > 0, d.count == n * 32 else { return nil }
        var speed = [StabVec](repeating: StabVec(), count: n), bend = speed
        d.withUnsafeBytes { r in
            for i in 0..<n {
                for j in 0..<4 {
                    let v = Double(r.loadUnaligned(fromByteOffset: (i * 8 + j) * 4, as: Float.self))
                    let b = Double(r.loadUnaligned(fromByteOffset: (i * 8 + 4 + j) * 4, as: Float.self))
                    speed[i][j] = v.isFinite ? v : 0
                    bend[i][j] = b.isFinite ? b : 0
                }
            }
        }
        return (speed, bend)
    }

    /// First and one past the last frame of each shot.
    func shots(_ n: Int) -> [Range<Int>] {
        let marks = [0] + cuts.filter { $0 > 0 && $0 < n }.sorted() + [n]
        return zip(marks, marks.dropFirst()).compactMap { $0 < $1 ? $0..<$1 : nil }
    }
}

/// How the shake is taken out.
enum StabWay: String, Codable, CaseIterable {
    case auto          // picks one of the others by what was measured
    case perspective   // shift, turn, zoom and perspective
    case flat          // shift, turn and zoom
    case shift         // only shift
    case tripod        // stands still, as far as the zoom allows
    case subject       // nothing from the camera: the clip's tracking holds a subject in its place
}

/// Everything the person sets.
struct SteadySettings: Hashable {
    var way = StabWay.auto
    /// 0...1: how much of the shake goes (1 all of it).
    var power = 1.0
    /// 0...1: how slowly the camera may change its mind. (0.15 since 25 December 2026, Krystof on his own handheld shots:
    /// 0.5 was far too much. What is saved in a project stays.)
    var calm = 0.15
    /// The most it may zoom in; it takes only as much as the shot needs. (0.1 since 26 December 2026, Krystof: 0.25 was far
    /// too much for most clips. 54 of the 74 measured ones need no more, on the rest a bit more of the shake stays, without
    /// jerks. What is saved in a project stays.)
    var maxZoom = 0.1
    /// The zoom changes through the clip (only as much as each part needs) instead of one for all of it.
    var movingZoom = false
    /// Straightens the wobble of cameras that read the picture out line by line.
    var fixWobble = true
}

/// One frame's correction: the picture's points go through `move` (after the lines are straightened), then the zoom
/// around the middle.
struct SteadyFrame: Hashable {
    var c = StabVec()          // correction strengths
    var zoom = 1.0             // the zoom that hides the edges
    var speed = StabVec()      // how the picture moves while it is read out, strengths a second
    var bend = StabVec()       // and how that changes, a second squared
}

/// The corrections of a whole clip, ready to draw.
struct SteadyCurve: Hashable {
    var aspect: Double
    /// The terms the corrections are in and those of the readout (`StabBasis.lens`).
    var lens: Double
    var camera: Double
    var t: [Double]
    var frames: [SteadyFrame]
    var readout: (x: Double, y: Double)
    /// What `auto` picked (or what was asked for).
    var way: StabWay
    /// The biggest zoom in it.
    var zoom: Double
    /// How much of the time the correction leans on the edge of what the zoom hides (0...1): a lot of it means the
    /// shake is bigger than the zoom allows and some of it had to stay.
    var pressed = 0.0

    static func == (l: SteadyCurve, r: SteadyCurve) -> Bool {
        l.aspect == r.aspect && l.lens == r.lens && l.readout == r.readout && l.way == r.way && l.t == r.t && l.frames == r.frames
    }

    func hash(into h: inout Hasher) {
        h.combine(aspect); h.combine(way); h.combine(zoom); h.combine(t.count)
        h.combine(frames.first); h.combine(frames.last); h.combine(frames.count > 2 ? frames[frames.count / 2] : nil)
    }

    /// The frame on screen at source time s: the last one that started (a video shows a frame until the next one).
    func index(at s: Double) -> Int { Self.index(at: s, in: t) }

    static func index(at s: Double, in t: [Double]) -> Int {
        guard let first = t.first, s > first else { return 0 }
        var lo = 0, hi = t.count - 1
        let x = s + 1e-7
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if t[mid] <= x { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    /// `between`: the picture is a new one made between two frames (smooth slow motion), not a frame of the footage.
    func warp(at s: Double, between: Bool = false) -> SteadyWarp {
        guard !frames.isEmpty else { return SteadyWarp(basis: StabBasis(aspect: aspect), camera: StabBasis(aspect: aspect), frame: SteadyFrame(), readout: (0, 0)) }
        let i = index(at: s)
        var f = frames[i]
        if between, i + 1 < frames.count, t[i + 1] > t[i] {
            let k = min(max((s - t[i]) / (t[i + 1] - t[i]), 0), 1)
            let q = frames[i + 1]
            f.c = f.c.times(1 - k).plus(q.c.times(k))
            f.zoom += (q.zoom - f.zoom) * k
            f.speed = f.speed.times(1 - k).plus(q.speed.times(k))
            f.bend = f.bend.times(1 - k).plus(q.bend.times(k))
        }
        return SteadyWarp(basis: StabBasis(aspect: aspect, lens: lens), camera: StabBasis(aspect: aspect, lens: camera), frame: f,
                          readout: readout)
    }
}

/// How one frame is drawn: where each point of the footage goes and back. In picture heights from the middle, Y up.
struct SteadyWarp: Hashable {
    let aspect: Double
    /// Straightened picture -> corrected picture, zoom included.
    let forward: Mat3
    /// Corrected picture -> footage for a line read out at moment m (-1 the first, 0 the middle, 1 the last):
    /// terms[0] + m terms[1] + m² terms[2] + m³ terms[3]. Just one when the lines need nothing.
    let terms: [Mat3]
    /// Which moment a place of the footage is read at: lx · x + ly · y.
    let lx: Double, ly: Double

    init(aspect: Double, forward: Mat3, terms: [Mat3], lx: Double, ly: Double) {
        self.aspect = aspect
        self.forward = forward
        self.terms = terms
        self.lx = lx
        self.ly = ly
    }

    /// From matrices worked out elsewhere (a gyro): corrected picture -> footage at evenly spaced moments of the
    /// readout, the first line to the last.
    init(aspect: Double, lines: [Mat3], lx: Double, ly: Double) {
        self.aspect = aspect
        self.lx = lx
        self.ly = ly
        let l = lines.map(\.normalized)
        terms = l.count < 2 ? [l.first ?? .identity] : Self.fit(l)
        forward = terms[0].inverse
    }

    init(basis: StabBasis, camera: StabBasis, frame f: SteadyFrame, readout r: (x: Double, y: Double)) {
        let forward = Mat3.scale(f.zoom).times(basis.move(f.c))
        let back = forward.inverse
        // the longest it is before or after the middle: at a corner
        let most = abs(r.x) * basis.aspect / 2 + abs(r.y) / 2
        if most > 1e-6 && (f.speed.size > 1e-6 || f.bend.size > 1e-6) {
            let lines = (0..<7).map { k -> Mat3 in
                let tau = most * (Double(k) / 3 - 1)
                return camera.move(f.speed.times(tau).plus(f.bend.times(tau * tau / 2))).times(back)
            }
            self.init(aspect: basis.aspect, lines: lines, lx: r.x / most, ly: r.y / most)
        } else {
            self.init(aspect: basis.aspect, lines: [back], lx: 0, ly: 0)
        }
    }

    /// The cubic closest to evenly spaced matrices (least squares).
    private static func fit(_ l: [Mat3]) -> [Mat3] {
        let n = l.count, d = min(4, n)
        var a = [[Double]](repeating: [Double](repeating: 0, count: d), count: d)
        var b = [Mat3](repeating: .zero, count: d)
        for (i, m) in l.enumerated() {
            let x = Double(i) / Double(n - 1) * 2 - 1
            let p = (0..<d).map { pow(x, Double($0)) }
            for r in 0..<d {
                for c in 0..<d { a[r][c] += p[r] * p[c] }
                b[r] = b[r].plus(m.times(p[r]))
            }
        }
        for i in 0..<d {
            let k = 1 / a[i][i]
            for c in 0..<d { a[i][c] *= k }
            b[i] = b[i].times(k)
            for r in 0..<d where r != i {
                let q = a[r][i]
                for c in 0..<d { a[r][c] -= q * a[i][c] }
                b[r] = b[r].plus(b[i].times(-q))
            }
        }
        return b
    }

    /// Corrected picture -> footage at one moment of the readout.
    func line(_ m: Double) -> Mat3 {
        guard terms.count > 1 else { return terms[0] }
        let x = min(max(m, -1), 1)
        var out = terms[terms.count - 1]
        for k in stride(from: terms.count - 2, through: 0, by: -1) { out = terms[k].plus(out.times(x)) }
        return out
    }

    /// Where a point of the corrected picture is in the footage.
    func source(_ x: Double, _ y: Double) -> (x: Double, y: Double) {
        var p = terms[0].apply(x, y)
        guard terms.count > 1 else { return p }
        // the moment it was read depends on where it is in the footage: a few times around settles it
        for _ in 0..<3 { p = line(lx * p.x + ly * p.y).apply(x, y) }
        return p
    }

    /// No edge of the footage shows: all around the finished picture there is footage (half a pixel of 1080 is nothing).
    var fillsPicture: Bool {
        let w = aspect / 2 + 0.0005, h = 0.5005
        func inside(_ x: Double, _ y: Double) -> Bool {
            let p = source(x, y)
            return abs(p.x) <= w && abs(p.y) <= h
        }
        for k in 0..<8 {
            let u = Double(k) / 8 - 0.5
            guard inside(u * aspect, -0.5), inside(-u * aspect, 0.5), inside(-aspect / 2, -u), inside(aspect / 2, u) else { return false }
        }
        return true
    }

    /// Where a point of the footage goes.
    func target(_ x: Double, _ y: Double) -> (x: Double, y: Double) {
        guard terms.count > 1 else { return forward.apply(x, y) }
        return line(lx * x + ly * y).inverse.apply(x, y)
    }
}

extension StabMotion {
    /// How fast the picture moves on each frame (a second) and how that changes, worked out from many frames around:
    /// a quick tremble is much faster in the moment than two neighbouring frames tell.
    static func speeds(_ moves: [StabVec], t: [Double], shots: [Range<Int>]) -> (speed: [StabVec], bend: [StabVec]) {
        let twice = repeated(moves, shots)
        guard twice.contains(true) else { return evenSpeeds(moves, t: t, shots: shots) }
        // worked out on the frames the camera really took, evenly spaced as it took them; a repeated one looks the same
        // as the one before it
        let kept = twice.indices.filter { !twice[$0] }
        var time = [Double](repeating: 0, count: kept.count), parts: [Range<Int>] = [], first = 0
        for shot in shots {
            let m = twice[shot].reduce(0) { $0 + ($1 ? 0 : 1) }
            let dt = (t[shot.upperBound - 1] - t[shot.lowerBound]) / Double(max(shot.count - 1, 1)) * Double(shot.count) / Double(max(m, 1))
            for i in 0..<m { time[first + i] = Double(i) * dt }
            parts.append(first..<(first + m))
            first += m
        }
        let s = evenSpeeds(kept.map { moves[$0] }, t: time, shots: parts)
        var speed = [StabVec](repeating: StabVec(), count: moves.count), bend = speed, k = -1
        for i in moves.indices {
            if !twice[i] { k += 1 }
            speed[i] = s.speed[k]
            bend[i] = s.bend[k]
        }
        return (speed, bend)
    }

    /// Frames that show the same picture as the one before (24 frames a second kept as 30, a slow shutter at a high
    /// frame rate): the picture stops on them although it moves on both sides. Only when the clip is full of them.
    static func repeated(_ moves: [StabVec], _ shots: [Range<Int>]) -> [Bool] {
        var out = [Bool](repeating: false, count: moves.count), still = 0, moving = 0
        for shot in shots where shot.count > 4 {
            let sizes = shot.map { $0 == shot.lowerBound ? 0 : moves[$0].size }
            for i in 1..<shot.count {
                let around = sizes[max(1, i - 3)...min(shot.count - 1, i + 3)].max() ?? 0
                // (well above what is only noise)
                guard around > 0.0006 else { continue }
                moving += 1
                if sizes[i] < around * 0.08 { out[shot.lowerBound + i] = true; still += 1 }
            }
        }
        return still * 8 > moving && still > 5 ? out : [Bool](repeating: false, count: moves.count)
    }

    private static func evenSpeeds(_ moves: [StabVec], t: [Double], shots: [Range<Int>]) -> (speed: [StabVec], bend: [StabVec]) {
        let n = moves.count, reach = 6
        var speed = [StabVec](repeating: StabVec(), count: n), bend = speed
        // the slope and the bend of the smoothest curve through evenly spaced points (a windowed sinc)
        var k1 = [Double](repeating: 0, count: reach + 1), k2 = k1
        for k in 1...reach {
            let win = pow(cos(.pi * Double(k) / Double(2 * reach + 2)), 2), sign = k % 2 == 1 ? 1.0 : -1.0
            k1[k] = sign / Double(k) * win
            k2[k] = 2 * sign / Double(k * k) * win
        }
        // exact on a straight line and on a parabola
        let line = (1...reach).reduce(0.0) { $0 + 2 * Double($1) * k1[$1] }
        let curve = (1...reach).reduce(0.0) { $0 + Double($1 * $1) * k2[$1] }
        for k in 1...reach { k1[k] /= line; k2[k] /= curve }
        for shot in shots where shot.count > 2 {
            let m = shot.count, o = shot.lowerBound
            let dt = max((t[shot.upperBound - 1] - t[o]) / Double(m - 1), 1e-4)
            var path = [StabVec](repeating: StabVec(), count: m)
            for i in 1..<m { path[i] = path[i - 1].plus(moves[o + i].first(4)) }
            func at(_ i: Int) -> StabVec {
                // past the ends it goes on the way it came, mirrored
                if i < 0 { return path[0].times(2).minus(path[min(-i, m - 1)]) }
                if i >= m { return path[m - 1].times(2).minus(path[max(2 * m - 2 - i, 0)]) }
                return path[i]
            }
            for i in 0..<m {
                var a = StabVec(), b = StabVec()
                let mid = path[i].times(2)
                for k in 1...reach {
                    let l = at(i - k), r = at(i + k)
                    a = a.plus(r.minus(l).times(k1[k]))
                    b = b.plus(r.plus(l).minus(mid).times(k2[k]))
                }
                speed[o + i] = a.times(1 / dt)
                bend[o + i] = b.times(1 / (dt * dt))
            }
        }
        return (speed, bend)
    }

    /// The camera's own motion: the measured one without what the line by line readout added, and how the picture
    /// moves while it is read out. All in the terms of `basis`.
    static func straightened(_ moves: [StabVec], t: [Double], shots: [Range<Int>], basis: StabBasis, readout r: (x: Double, y: Double))
        -> (moves: [StabVec], speed: [StabVec], bend: [StabVec]) {
        guard r.x != 0 || r.y != 0 else {
            let none = [StabVec](repeating: StabVec(), count: moves.count)
            return (moves, none, none)
        }
        var out = moves
        let (speed, bend) = speeds(moves, t: t, shots: shots)
        let lines = StabReadout(basis, rx: r.x, ry: r.y)
        for shot in shots where shot.count > 2 {
            var before = lines.adds(speed: speed[shot.lowerBound], bend: bend[shot.lowerBound])
            for i in (shot.lowerBound + 1)..<shot.upperBound {
                let now = lines.adds(speed: speed[i], bend: bend[i])
                out[i] = moves[i].minus(now.minus(before))
                before = now
            }
        }
        return (out, speed, bend)
    }

    /// How much the picture tilts when the camera turns (`StabBasis.lens`), from the shake itself: a wide lens tilts a
    /// lot, a long one hardly. 0 when the clip doesn't tell.
    static func lens(_ m: [StabVec], sure: [Double], shots: [Range<Int>], basis: StabBasis) -> Double {
        var rows: [(x: Double, g: Double)] = []
        for shot in shots {
            for i in shot.dropFirst() where sure[i] > 0.3 {
                let gx = m[i][6] / basis.nTiltX, gy = m[i][7] / basis.nTiltY
                rows.append((m[i][0] + basis.mx * gx, -gx))
                rows.append((m[i][1] + basis.my * gy, -gy))
            }
        }
        guard rows.count > 20 else { return 0 }
        var k = 0.0, scale = Double.infinity
        for _ in 0..<10 {
            var xx = 0.0, xg = 0.0
            for r in rows {
                let e = r.g - k * r.x
                let w = scale.isFinite ? 1 / (1 + e * e / (scale * scale)) : 1
                xx += w * r.x * r.x
                xg += w * r.x * r.g
            }
            guard xx > 1e-10 else { return 0 }
            k = xg / xx
            let off = rows.map { abs($0.g - k * $0.x) }.sorted()
            scale = max(off[off.count / 2] * 2, 1e-7)
        }
        // from a very wide lens (half the height) to none at all
        return min(max(k, 0), 4)
    }

    /// The corrections for these settings.
    func curve(_ set: SteadySettings, isCancelled: () -> Bool = { false }) -> SteadyCurve? {
        guard let (t, raw, sure) = frames, t.count > 2 else { return nil }
        let n = t.count
        let plain = StabBasis(aspect: aspect)
        let parts = shots(n)
        // a shift is a turn of the camera: in those terms the tilt goes with it
        let camera = StabBasis(aspect: aspect, lens: Self.lens(raw, sure: sure, shots: parts, basis: plain))
        let r = set.fixWobble && readout.count == 2 ? (x: readout[0], y: readout[1]) : (x: 0, y: 0)
        var (moves, speed, bend) = Self.straightened(raw.map { camera.strengths(plain.matrix($0)) }, t: t, shots: parts,
                                                     basis: camera, readout: r)
        let way = set.way == .auto ? Self.pick(moves: moves, sure: sure, t: t, shots: parts, basis: camera, set: set) : set.way
        var basis = camera
        if way != .tripod {
            // plain shifts, the tilt that comes with them is part of the shape: on a wide lens turning the picture with
            // the camera would eat up the corners and leave little room for the shake itself
            basis = plain
            moves = moves.map { plain.strengths(camera.matrix($0)) }
        }

        var frames = [SteadyFrame](repeating: SteadyFrame(), count: n)
        if r.x != 0 || r.y != 0 {
            if let known = readingOut(n) { (speed, bend) = known }
            for i in 0..<n { frames[i].speed = speed[i]; frames[i].bend = bend[i] }
        }
        var biggest = 1.0, pressed = 0
        for shot in parts {
            pressed += Self.steady(shot, moves: moves, sure: sure, t: t, basis: basis, camera: camera, way: way, set: set, readout: r, frames: &frames,
                        isCancelled: isCancelled)
            for i in shot { biggest = max(biggest, frames[i].zoom) }
        }
        return SteadyCurve(aspect: aspect, lens: basis.lens, camera: camera.lens, t: t, frames: frames, readout: r, way: way, zoom: biggest,
                           pressed: Double(pressed) / Double(n))
    }

    /// Works out one shot. Where the camera points (shift and turn) goes through the tunnel the zoom makes. The shape of
    /// the picture (zoom, skew, tilt) is calmed first on its own: in the tunnel it would be bent just to make room.
    /// Returns how many frames lean on the edge of the zoom there is.
    private static func steady(_ shot: Range<Int>, moves: [StabVec], sure: [Double], t: [Double], basis: StabBasis, camera: StabBasis, way: StabWay,
                               set: SteadySettings, readout r: (x: Double, y: Double), frames: inout [SteadyFrame],
                               isCancelled: () -> Bool) -> Int {
        let n = shot.count, o = shot.lowerBound
        guard n > 2 else { return 0 }
        let dt = max((t[shot.upperBound - 1] - t[o]) / Double(n - 1), 1e-3)
        let d: Int
        switch way {
        case .shift: d = 2
        case .flat: d = 4
        case .perspective, .tripod, .auto, .subject: d = 8
        }
        let k = min(d, 3)
        let limit = 1 + max(0.005, set.maxZoom)
        let w = weights(way, calm: set.calm, d: d)

        let step = (0..<n).map { basis.move(moves[o + $0]) }
        var c = [StabVec](repeating: StabVec(), count: n)
        // where the shape has to let go: frames measured badly, and those where it alone would need too much zoom
        var looser = (0..<n).map { i -> Double in 1 + 60 * pow(1 - min(sure[o + i] * 1.4, 1), 2) }
        looser = spread(looser, Int((0.12 / dt).rounded(.up)))
        var own = 1.0
        for round in 0..<3 {
            if isCancelled() { return 0 }
            // how the corrected picture moves with the corrections so far (exactly, not as a sum), less their own part
            var flat = [StabVec](repeating: StabVec(), count: n)
            var w0 = basis.move(c[0])
            for i in 1..<n {
                let w1 = basis.move(c[i])
                flat[i] = basis.strengths(ofMove: w1.times(step[i]).times(w0.inverse)).minus(c[i]).plus(c[i - 1])
                w0 = w1
            }
            func solve(_ ways: Range<Int>, limits: SteadyLimits, looser: [Double]? = nil) -> [StabVec]? {
                let q = ways.count
                var moved = [Double](repeating: 0, count: n * q)
                for i in 0..<n { for j in ways { moved[i * q + j - ways.lowerBound] = flat[i][j] } }
                let x = SteadyPath.solve(moved: moved, d: q, dt: dt,
                                         weights: .init(loose: Array(w.loose[ways]), tension: Array(w.tension[ways]), stiffness: Array(w.stiffness[ways])),
                                         limits: limits, looser: looser, isCancelled: isCancelled)
                guard x.allSatisfy(\.isFinite) else { return nil }
                return (0..<n).map { i in
                    var v = StabVec()
                    for j in ways { v[j] = x[i * q + j - ways.lowerBound] }
                    return v
                }
            }
            var next = [StabVec](repeating: StabVec(), count: n)
            if d > k {
                let room = 1 + (limit - 1) * 0.45
                for _ in 0..<14 {
                    if isCancelled() { return 0 }
                    guard let shape = solve(k..<d, limits: SteadyLimits(frames: n, rows: 0, d: d - k), looser: looser) else { break }
                    next = shape
                    var over = [Double](repeating: 1, count: n), any = false
                    for i in 0..<n {
                        var f = frames[o + i]
                        f.c = shape[i]
                        // (zooming in or out on its own counts too: it would make room for anything)
                        let own = basis.move(shape[i]).size
                        let z = zoomNeeded(f, basis: basis, camera: camera, readout: r) * max(own, 1 / own)
                        // nor may it lean so much that straight things visibly lean with it
                        var lean = 0.0
                        for j in 4..<max(4, d) { lean += shape[i][j] * shape[i][j] }
                        let much = max((z - 1) / (room - 1), lean.squareRoot() / 0.025)
                        if much > 1 { over[i] = min(4, much * much * 1.3); any = true }
                    }
                    if !any { break }
                    over = spread(over, Int((0.25 / dt).rounded(.up)))
                    for i in 0..<n { looser[i] *= over[i] }
                }
            }
            // what the shape zooms by itself comes off the zoom there is for the rest
            own = next.reduce(1) { max($0, basis.move($1).size) }
            for i in 0..<n { for j in 0..<k { next[i][j] = c[i][j] } }
            let lim = limits(next, frames: frames, o: o, basis: basis, camera: camera, d: k, limit: limit / own - 0.002, readout: r)
            guard let turned = solve(0..<k, limits: lim) else { break }
            var change = 0.0
            for i in 0..<n {
                for j in 0..<k { next[i][j] = turned[i][j] }
                change = max(change, next[i].minus(c[i]).size)
            }
            c = next
            if round > 0 && change < 2e-4 { break }
        }

        let power = min(max(set.power, 0), 1)
        var need = [Double](repeating: 1, count: n)
        for i in 0..<n {
            frames[o + i].c = c[i].times(power)
            need[i] = zoomNeeded(frames[o + i], basis: basis, camera: camera, readout: r)
        }
        let most = min(need.max() ?? 1, limit / own + 0.02)
        let edge = 1 + max(limit / own - 1, 0.001) * 0.85, pressed = need.count { $0 >= edge }
        let z = set.movingZoom ? easedZoom(need, dt: dt, most: most, calm: set.calm) : [Double](repeating: most, count: n)
        for i in 0..<n { frames[o + i].zoom = z[i] }
        // An edge must never show, and what is above is only close to what is drawn (a quick swing while the lines are read
        // out is off by many pixels): where one would, everything lets go around that place, down to the footage as it is.
        func eased(_ f: SteadyFrame, _ k: Double) -> SteadyFrame {
            var f = f
            f.c = f.c.times(k)
            f.speed = f.speed.times(k)
            f.bend = f.bend.times(k)
            return f
        }
        func shows(_ f: SteadyFrame) -> Bool { !SteadyWarp(basis: basis, camera: camera, frame: f, readout: r).fillsPicture }
        for round in 0..<6 {
            var loose = [Double](repeating: 1, count: n), any = false
            for i in 0..<n where shows(frames[o + i]) {
                any = true
                var lo = 0.0, hi = 1.0
                // (the last time around there is no more trying)
                for _ in 0..<(round < 5 ? 10 : 0) {
                    let m = (lo + hi) / 2
                    if shows(eased(frames[o + i], m)) { hi = m } else { lo = m }
                }
                loose[i] = lo > 0.01 ? 1 / lo : 100
                if round == 5 { frames[o + i] = eased(frames[o + i], 0) }
            }
            if !any || round == 5 { break }
            loose = spread(loose, Int((0.25 / dt).rounded(.up)))
            for i in 0..<n where loose[i] > 1 { frames[o + i] = eased(frames[o + i], loose[i] >= 100 ? 0 : 1 / loose[i]) }
        }
        return pressed
    }

    /// Each frame gets the highest of its neighbours, less and less the further they are.
    private static func spread(_ v: [Double], _ reach: Int) -> [Double] {
        guard reach > 0, v.contains(where: { $0 > 1 }) else { return v }
        var out = v
        for i in v.indices where v[i] > 1 {
            for k in max(0, i - reach)...min(v.count - 1, i + reach) {
                let f = 0.5 + 0.5 * cos(.pi * Double(abs(k - i)) / Double(reach + 1))
                out[k] = max(out[k], pow(v[i], f))
            }
        }
        return out
    }

    /// The string's tension and stiffness for how calm it should be.
    static func weights(_ way: StabWay, calm: Double, d: Int) -> SteadyPath.Weights {
        // `hold`: seconds over which the string pulls straight, `ease`: seconds it takes to turn
        let s = min(max(calm, 0), 1)
        var hold = 0.12 * pow(80, s), ease = 0.06 + 0.34 * s
        if way == .tripod { hold = 12; ease = 0.12 }
        var loose = [Double](repeating: way == .tripod ? 0.01 : 1, count: 8)
        let ten = hold * hold
        var tension = [Double](repeating: ten, count: 8), stiffness = [Double](repeating: ten * ease * ease, count: 8)
        if way != .tripod {
            // the shape of the picture (zoom, and skew and tilt that don't come from turning the camera): only what
            // comes and goes quickly is shake, the rest is the place itself (walking closer, going around)
            for j in 3..<8 {
                let quick = j == 3 ? 0.2 + 0.4 * s : 0.12 + 0.25 * s
                loose[j] = 1
                tension[j] = 0
                stiffness[j] = pow(quick, 4)
            }
        }
        return SteadyPath.Weights(loose: Array(loose.prefix(d)), tension: Array(tension.prefix(d)), stiffness: Array(stiffness.prefix(d)))
    }

    /// The tunnel around corrections `c`: each corner of the zoomed frame stays inside the footage.
    private static func limits(_ c: [StabVec], frames: [SteadyFrame], o: Int, basis: StabBasis, camera: StabBasis, d: Int, limit: Double,
                               readout r: (x: Double, y: Double)) -> SteadyLimits {
        let n = c.count, A = basis.aspect
        let rows = 8
        var out = SteadyLimits(frames: n, rows: rows, d: d)
        for i in 0..<n {
            let back = basis.move(c[i].times(-1))
            var row = 0
            for (sx, sy) in [(-1.0, -1.0), (1.0, -1.0), (1.0, 1.0), (-1.0, 1.0)] {
                let q = back.apply(sx * A / 2 / limit, sy * 0.5 / limit)
                let p = footage(q, frames[o + i], camera, r)
                var gx = 0.0, gy = 0.0
                for j in 0..<d {
                    let f = basis.field(j, q.x, q.y)
                    // the point moves against the correction
                    out.g[(i * rows + row) * d + j] = -sx * f.x
                    out.g[(i * rows + row + 1) * d + j] = -sy * f.y
                    gx -= sx * f.x * c[i][j]
                    gy -= sy * f.y * c[i][j]
                }
                out.h[i * rows + row] = max(A / 2 - sx * p.x + gx, 1e-5)
                out.h[i * rows + row + 1] = max(0.5 - sy * p.y + gy, 1e-5)
                row += 2
            }
        }
        return out
    }

    /// A point of the straightened picture in the footage (its line was read a bit sooner or later).
    @inline(__always) private static func footage(_ q: (x: Double, y: Double), _ f: SteadyFrame, _ basis: StabBasis,
                                                  _ r: (x: Double, y: Double)) -> (x: Double, y: Double) {
        guard r.x != 0 || r.y != 0 else { return q }
        let tau = r.x * q.x + r.y * q.y
        let m = basis.shift(f.speed.times(tau).plus(f.bend.times(tau * tau / 2)), q.x, q.y)
        return (q.x + m.x, q.y + m.y)
    }

    /// How much a corrected frame has to be zoomed so none of its edges shows (1: not at all).
    static func zoomNeeded(_ f: SteadyFrame, basis: StabBasis, camera: StabBasis, readout r: (x: Double, y: Double)) -> Double {
        let A = basis.aspect
        let back = basis.move(f.c.times(-1))
        func fits(_ z: Double) -> Bool {
            for (sx, sy) in [(-1.0, -1.0), (1.0, -1.0), (1.0, 1.0), (-1.0, 1.0), (0.0, 1.0), (0.0, -1.0), (1.0, 0.0), (-1.0, 0.0)] {
                let p = footage(back.apply(sx * A / 2 / z, sy * 0.5 / z), f, camera, r)
                if abs(p.x) > A / 2 + 1e-9 || abs(p.y) > 0.5 + 1e-9 { return false }
            }
            return true
        }
        if fits(1) { return 1 }
        var lo = 1.0, hi = 4.0
        for _ in 0..<24 {
            let m = (lo + hi) / 2
            if fits(m) { hi = m } else { lo = m }
        }
        return hi
    }

    /// A zoom that is never less than each frame needs and changes slowly: the same string, held above the needs.
    static func easedZoom(_ need: [Double], dt: Double, most: Double, calm: Double) -> [Double] {
        let n = need.count
        guard n > 2, most > 1.0005 else { return [Double](repeating: most, count: n) }
        let lift = need.map { log($0) }, top = log(most)
        // x = zoom over what is needed; the string follows x + lift
        var moved = [Double](repeating: 0, count: n)
        for i in 1..<n { moved[i] = lift[i] - lift[i - 1] }
        var lim = SteadyLimits(frames: n, rows: 2, d: 1)
        for i in 0..<n {
            lim.g[i * 2] = -1
            lim.h[i * 2] = 1e-6
            lim.g[i * 2 + 1] = 1
            lim.h[i * 2 + 1] = max(top - lift[i], 0) + 1e-6
        }
        let hold = 2.5 + 2 * calm
        let w = SteadyPath.Weights(loose: [1], tension: [hold * hold], stiffness: [hold * hold * 0.6])
        let x = SteadyPath.solve(moved: moved, d: 1, dt: dt, weights: w, limits: lim)
        return (0..<n).map { max(exp(lift[$0] + x[$0]), need[$0]) }
    }

    /// The mode for `auto`: still when the camera stood and only trembled, without perspective when the picture didn't
    /// give enough to tell it.
    static func pick(moves: [StabVec], sure: [Double], t: [Double], shots: [Range<Int>], basis: StabBasis, set: SteadySettings) -> StabWay {
        guard sure.sorted()[sure.count / 2] > 0.55 else { return .flat }
        for shot in shots where shot.count > 2 {
            // where the camera went, without the tremble
            var at = Mat3.identity, path: [StabVec] = []
            for i in shot { if i > shot.lowerBound { at = basis.move(moves[i]).times(at) }; path.append(basis.strengths(ofMove: at)) }
            let dt = max((t[shot.upperBound - 1] - t[shot.lowerBound]) / Double(shot.count - 1), 1e-3)
            let reach = max(1, Int(0.4 / dt))
            var low = path[0], high = path[0]
            for i in stride(from: 0, to: path.count, by: max(1, reach / 4)) {
                let k = max(0, i - reach)..<min(path.count, i + reach + 1)
                let mid = k.reduce(StabVec()) { $0.plus(path[$1]) }.times(1 / Double(k.count))
                for j in 0..<8 { low[j] = min(low[j], mid[j]); high[j] = max(high[j], mid[j]) }
            }
            if high.minus(low).size > min(0.04, set.maxZoom * 0.2) { return .perspective }
        }
        return .tripod
    }
}
