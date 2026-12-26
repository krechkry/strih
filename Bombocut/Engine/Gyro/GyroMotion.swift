import Foundation
import ImageIO
import simd

// What the camera's gyro says, put the way the stabilizer from the picture keeps it (`StabMotion`): the moves between
// frames and how the picture moves while it is read out. Everything after that (modes, sliders, zoom, drawing) is the
// same code, and an iPhone that opens the project draws it too.

/// The gyro of one file next to the picture measured from the same frames.
struct GyroMotion {
    /// Its zero, and the focal length of a lens that doesn't write it, found so that it agrees with the picture.
    struct Fit {
        var options = CameraPath.Options()
        /// Millimetres the picture says (nil: the lens wrote its own, or somebody typed them).
        var focal: Double?
        /// Both halves of the clip say about the same millimetres.
        var focalSure = true
        /// How much of the shake of the picture is left when the gyro's is taken away: 0 nothing, 1 all of it.
        var left = 1.0
        /// The same of its quick part.
        var leftQuick = 1.0
        /// The shake itself, parts of the picture's height: all of it and its quick part.
        var shake = 0.0, quick = 0.0
    }

    let motion: SonyMotion
    /// Its path as written, others are made from it (the zero and the lens change, what the sensor did is the same).
    private let base: CameraPath
    /// Seconds of the file for each frame of the analysis, and which frame of the gyro it is.
    let t: [Double]
    private let at: [Int]
    /// Frames the camera wrote something about. The odd one without it (a damaged packet, one frame more at the end) goes
    /// on like its neighbours.
    private let known: [Bool]
    let orientation: CGImagePropertyOrientation
    /// The analysis is of a copy that plays backwards.
    let backwards: Bool
    let aspect: Double

    /// `times`: the frames of the analysis in seconds of the camera's own file. Nil when they aren't its frames.
    init?(_ motion: SonyMotion, times: [Double], orientation: CGImagePropertyOrientation = .up, backwards: Bool = false) {
        guard times.count > 12, motion.frames.count > 12, motion.fps > 1, motion.width > 0, motion.height > 0 else { return nil }
        let own = motion.frames.map(\.time)
        var found: [Int] = [], near: [Bool] = []
        for t in times {
            var lo = 0, hi = own.count - 1
            while lo < hi { let m = (lo + hi) / 2; if own[m] < t { lo = m + 1 } else { hi = m } }
            if lo > 0, abs(own[lo - 1] - t) < abs(own[lo] - t) { lo -= 1 }
            found.append(lo)
            near.append(abs(own[lo] - t) < 0.4 / motion.fps)
        }
        // (a reversed copy shows its first frame from 0, wherever between two frames the clip was cut)
        if backwards, near.count > 1, near[1], found[1] + 1 < own.count { (found[0], near[0]) = (found[1] + 1, true) }
        // another clock, or another file
        guard near.count(where: { !$0 }) <= max(2, near.count / 50) else { return nil }
        self.motion = motion
        base = CameraPath(motion)
        t = times
        at = found
        known = near
        self.orientation = orientation
        self.backwards = backwards
        let turned = orientation == .left || orientation == .right
        let w = Double(motion.width), h = Double(motion.height)
        aspect = turned ? h / w : w / h
    }

    // MARK: Pixels of the file and places of the stabilizer (upright, heights from the middle, y up)

    private var toPlace: simd_double3x3 {
        let w = Double(motion.width), h = Double(motion.height), cx = (w - 1) / 2, cy = (h - 1) / 2
        switch orientation {
        case .down: return simd_double3x3(rows: [SIMD3(-1 / h, 0, cx / h), SIMD3(0, 1 / h, -cy / h), SIMD3(0, 0, 1)])
        case .right: return simd_double3x3(rows: [SIMD3(0, -1 / w, cy / w), SIMD3(-1 / w, 0, cx / w), SIMD3(0, 0, 1)])
        case .left: return simd_double3x3(rows: [SIMD3(0, 1 / w, -cy / w), SIMD3(1 / w, 0, -cx / w), SIMD3(0, 0, 1)])
        default: return simd_double3x3(rows: [SIMD3(1 / h, 0, -cx / h), SIMD3(0, -1 / h, cy / h), SIMD3(0, 0, 1)])
        }
    }

    /// Seconds from the first row of the picture to the last one.
    private var reading: Double {
        guard let f = motion.frames.first, f.sensor.y > 0 else { return 0 }
        return f.readout * f.cropSize.y / f.sensor.y
    }

    /// `StabMotion.readout`: when a place is read, after the middle of the picture, a height to the right and up. Backwards
    /// the last line is the first one.
    var readout: [Double] {
        let r = backwards ? -reading : reading
        switch orientation {
        case .down: return [0, r]
        case .right: return [-r / aspect, 0]
        case .left: return [r / aspect, 0]
        default: return [0, -r]
        }
    }

    private static func mat(_ m: simd_double3x3) -> Mat3 {
        Mat3(a: m[0][0], b: m[1][0], c: m[2][0], d: m[0][1], e: m[1][1], f: m[2][1], g: m[0][2], h: m[1][2], i: m[2][2])
    }

    // MARK: The camera's own moves

    /// How the picture moved since the frame before, without anything the reading of the lines adds.
    private func moves(_ path: CameraPath, _ basis: StabBasis) -> [StabVec] {
        let place = toPlace, row = Double(motion.height - 1) / 2
        let from = at.map { path.toPixel(frame: $0, row: row) }
        var out = [StabVec](repeating: StabVec(), count: at.count)
        for i in 1..<at.count where at[i] != at[i - 1] {
            out[i] = basis.strengths(ofMove: Self.mat(place * from[i] * from[i - 1].inverse * place.inverse))
        }
        return out
    }

    /// How the picture moves while a frame is read out: speed and bend of the first four ways, a second.
    private func within(_ path: CameraPath, _ basis: StabBasis) -> (speed: [StabVec], bend: [StabVec]) {
        let place = toPlace, back = place.inverse, h = Double(motion.height), mid = (h - 1) / 2, half = reading / 2
        var speed: [StabVec] = [], bend: [StabVec] = []
        guard half > 1e-6 else { let none = [StabVec](repeating: StabVec(), count: at.count); return (none, none) }
        for n in at {
            let whole = path.toPixel(frame: n, row: mid).inverse
            var a = StabVec(), b = StabVec(), aa = 0.0, bb = 0.0
            for k in -3...3 where k != 0 {
                let part = Double(k) / 3, tau = part * half * (backwards ? -1 : 1), bow = tau * tau / 2
                let v = basis.strengths(ofMove: Self.mat(place * path.toPixel(frame: n, row: mid + part * h / 2) * whole * back)).first(4)
                a = a.plus(v.times(tau)); aa += tau * tau
                b = b.plus(v.times(bow)); bb += bow * bow
            }
            speed.append(a.times(1 / aa))
            bend.append(b.times(1 / bb))
        }
        return (speed, bend)
    }

    /// The analysis from the gyro. `like`: the one from the picture, its cuts hold here too.
    func analysis(_ o: CameraPath.Options, cuts: [Int] = [], shown: [Double]? = nil) -> StabMotion {
        let path = base.with(o), basis = StabBasis(aspect: aspect), times = shown ?? t
        var own = moves(path, basis)
        let sure = t.indices.map { known[$0] && ($0 == 0 || known[$0 - 1]) ? 1.0 : 0 }
        SteadyMeasure.fill(&own, sure, cuts)
        var m = StabMotion(aspect: aspect, t: times, moves: own, sure: sure, cuts: cuts, readout: readout)
        // The picture's moves have in them what reading line by line adds, and `curve` takes that away again. So it is put
        // in here: the moves that, straightened, are the camera's own.
        let shots = m.shots(t.count), r = (x: readout[0], y: readout[1])
        var seen = own
        for _ in 0..<12 {
            let camera = StabBasis(aspect: aspect, lens: StabMotion.lens(seen, sure: sure, shots: shots, basis: basis))
            let left = StabMotion.straightened(seen.map { camera.strengths(basis.matrix($0)) }, t: times, shots: shots, basis: camera, readout: r).moves
            var most = 0.0
            for i in seen.indices {
                let e = own[i].minus(basis.strengths(camera.matrix(left[i])))
                seen[i] = seen[i].plus(e)
                most = max(most, e.size)
            }
            if most < 1e-7 { break }
        }
        m = StabMotion(aspect: aspect, t: times, moves: seen, sure: sure, cuts: cuts, readout: readout)
        let (speed, bend) = within(path, basis)
        let packed = zip(speed, bend).flatMap { s, b in (0..<4).map { Float(s[$0]) } + (0..<4).map { Float(b[$0]) } }
        m.within = packed.withUnsafeBufferPointer { Data(buffer: $0) }.base64EncodedString()
        return m
    }

    // MARK: Together with the picture

    /// Finds the gyro's zero (and the focal length when the lens doesn't write it) so that its moves are those of the
    /// picture. `picture`: the analysis of the same frames, `typed`: millimetres somebody gave.
    func fit(to picture: StabMotion, typed: Double? = nil) -> Fit? {
        guard let (_, raw, sure) = picture.frames, raw.count == t.count, abs(picture.aspect / aspect - 1) < 0.02 else { return nil }
        let basis = StabBasis(aspect: aspect), shots = picture.shots(raw.count), r = (x: readout[0], y: readout[1])
        let lens = StabMotion.lens(raw, sure: sure, shots: shots, basis: basis), camera = StabBasis(aspect: aspect, lens: lens)
        let seen = StabMotion.straightened(raw.map { camera.strengths(basis.matrix($0)) }, t: picture.frames!.t, shots: shots, basis: camera, readout: r).moves
            .map { basis.strengths(camera.matrix($0)) }
        // frames that can be compared: measured, not the first of a shot, not the same exposure written twice
        let first = Set(shots.map(\.lowerBound))
        let good = raw.indices.filter { i in !first.contains(i) && sure[i] > 0.25 && known[i] && known[i - 1] && at[i] != at[i - 1] && apart(i) > 0.5 / motion.fps }
        guard good.count > 12 else { return nil }
        let written = motion.frames.contains { $0.focal != nil }
        // (measured on 59 clips with a manual 9 mm: the shortest swings tell the focal length best, there the camera turns
        // and hardly travels)
        let window = max(2, Int((0.15 * motion.fps).rounded()))

        func solve(_ start: Double?) -> (fit: Fit, cost: Double)? {
            var o = CameraPath.Options()
            if !written { o.focal = start }
            let free = !written && typed == nil
            var same = true
            for _ in 0..<(free ? 6 : 3) {
                let own = moves(base.with(o), basis)
                // which way each part of the zero moves the picture
                let step = 0.002
                let more = (0..<3).map { k -> [StabVec] in var q = o; q.bias[k] += step; return moves(base.with(q), basis) }
                var miss = good.map { seen[$0].minus(own[$0]) }
                if free {
                    // the focal length from the quick part alone: a camera that travels looks like one that turns
                    let g = quick(own, good, window), p = quick(seen, good, window)
                    var up = 0.0, down = 0.0
                    let off = zip(p, g).map { ($0.minus($1)).first(2).size }, limit = max(Self.middle(off) * 2, 1e-6)
                    for i in g.indices {
                        let e = off[i] / limit, w = 1 / (1 + e * e)
                        up += w * (p[i][0] * g[i][0] + p[i][1] * g[i][1])
                        down += w * (g[i][0] * g[i][0] + g[i][1] * g[i][1])
                    }
                    guard down > 1e-14, let f = o.focal else { return nil }
                    let half = g.count / 2, parts = [0..<half, half..<g.count].map { r -> Double in
                        var a = 0.0, b = 0.0
                        for i in r {
                            let e = off[i] / limit, w = 1 / (1 + e * e)
                            a += w * (p[i][0] * g[i][0] + p[i][1] * g[i][1])
                            b += w * (g[i][0] * g[i][0] + g[i][1] * g[i][1])
                        }
                        return a / max(b, 1e-14)
                    }
                    same = parts[0] > 0 && parts[1] > 0 && max(parts[0] / parts[1], parts[1] / parts[0]) < 1.35
                    let k = min(max(up / down, 0.5), 2)
                    guard up > 0 else { return nil }
                    o.focal = min(max(f * k, 3), 1200)
                    miss = good.map { seen[$0].minus(own[$0].times(k)) }
                }
                // the zero: what is left on most of the frames, in shift and turn
                var A = [[Double]](repeating: [0, 0, 0], count: 3), b = [0.0, 0, 0]
                let mids = (0..<3).map { j in Self.middle(miss.map { $0[j] }) }
                let spread = (0..<3).map { j in max(Self.middle(miss.map { abs($0[j] - mids[j]) }) * 1.5, 1e-7) }
                for (n, i) in good.enumerated() {
                    for j in 0..<3 {
                        let e = (miss[n][j] - mids[j]) / spread[j], w = 1 / (1 + e * e) / (spread[j] * spread[j])
                        let slope = (0..<3).map { (more[$0][i][j] - own[i][j]) / step }
                        for x in 0..<3 { for y in 0..<3 { A[x][y] += w * slope[x] * slope[y] }; b[x] += w * slope[x] * miss[n][j] }
                    }
                }
                guard let d = Self.solve3(A, b) else { return nil }
                o.bias += d
            }
            var out = Fit(options: o, focal: free ? o.focal : nil, focalSure: same)
            let own = moves(base.with(o), basis)
            (out.shake, out.quick) = swing(seen, sure, shots, nil)
            let rest = swing(seen, sure, shots, own)
            (out.left, out.leftQuick) = (rest.all / max(out.shake, 1e-9), rest.quick / max(out.quick, 1e-9))
            return (out, rest.all)
        }
        if written || typed != nil { return solve(typed)?.fit }
        // (from a few beginnings: far from the right one it could settle elsewhere)
        return [8.0, 24, 80].compactMap(solve).min { $0.cost < $1.cost }?.fit
    }

    /// Seconds between the exposures of a frame and the one before it.
    private func apart(_ i: Int) -> Double {
        let a = motion.frames[at[i - 1]], b = motion.frames[at[i]]
        return abs(b.time + b.start - a.time - a.start)
    }

    /// The moves less their average around.
    private func quick(_ m: [StabVec], _ good: [Int], _ window: Int) -> [StabVec] {
        var sums = [StabVec()]
        for i in good { sums.append(sums[sums.count - 1].plus(m[i])) }
        return good.indices.map { n in
            let a = max(0, n - window), b = min(good.count, n + window + 1)
            return m[good[n]].minus(sums[b].minus(sums[a]).times(1 / Double(b - a)))
        }
    }

    /// How much of the quick shake `own` leaves in the picture's, without the frames where the picture got lost. Nil: there
    /// is too little of it to tell.
    static func leaves(_ own: StabMotion, in picture: StabMotion, without lost: [Int]) -> Double? {
        guard let (t, p, _) = picture.frames, let (_, g, _) = own.frames, p.count == g.count, p.count > 12 else { return nil }
        let gone = Set(lost), reach = max(2, Int((0.12 / max((t[t.count - 1] - t[0]) / Double(t.count - 1), 1e-3)).rounded()))
        // from frame to frame, less what is slow
        func quick(_ v: [StabVec]) -> [StabVec] {
            var sums = [StabVec()]
            for (i, x) in v.enumerated() { sums.append(sums[i].plus(gone.contains(i) ? StabVec() : x.first(3))) }
            return v.indices.map { i in let a = max(0, i - reach), b = min(v.count, i + reach + 1); return v[i].first(3).minus(sums[b].minus(sums[a]).times(1 / Double(b - a))) }
        }
        let a = quick(p), b = quick(p.indices.map { p[$0].minus(g[$0]) })
        var all = 0.0, left = 0.0, n = 0.0
        for i in p.indices where !gone.contains(i) && !(max(0, i - reach)...min(p.count - 1, i + reach)).contains(where: gone.contains) { all += pow(a[i].size, 2); left += pow(b[i].size, 2); n += 1 }
        guard n > 12, (all / n).squareRoot() * 1080 > 0.6 else { return nil }
        return (left / all).squareRoot()
    }

    /// How much nine places of the picture swing around their calm way, less what `own` explains.
    private func swing(_ seen: [StabVec], _ sure: [Double], _ shots: [Range<Int>], _ own: [StabVec]?) -> (all: Double, quick: Double) {
        let basis = StabBasis(aspect: aspect)
        var all = 0.0, fast = 0.0, count = 0.0
        for shot in shots where shot.count > 12 {
            let dt = max(abs(t[shot.upperBound - 1] - t[shot.lowerBound]) / Double(shot.count - 1), 1e-3)
            for y in [-0.4, 0, 0.4] {
                for x in [-0.4 * aspect, 0, 0.4 * aspect] {
                    var p = SIMD2<Double>(), way: [SIMD2<Double>] = []
                    for i in shot {
                        if i > shot.lowerBound, sure[i] > 0 {
                            let d = basis.shift(own.map { seen[i].minus($0[i]) } ?? seen[i], x, y)
                            p += SIMD2(d.x, d.y)
                        }
                        way.append(p)
                    }
                    let calm = CameraPath.smooth(way, sigma: 0.25 / dt), near = CameraPath.smooth(way, sigma: 0.06 / dt)
                    for i in way.indices {
                        let a = way[i] - calm[i], b = way[i] - near[i]
                        all += (a * a).sum(); fast += (b * b).sum(); count += 1
                    }
                }
            }
        }
        return count > 0 ? ((all / count).squareRoot(), (fast / count).squareRoot()) : (0, 0)
    }

    private static func middle(_ v: [Double]) -> Double { v.isEmpty ? 0 : v.sorted()[v.count / 2] }

    private static func solve3(_ A: [[Double]], _ b: [Double]) -> SIMD3<Double>? {
        let m = simd_double3x3(rows: A.map { SIMD3($0[0], $0[1], $0[2]) })
        guard abs(m.determinant) > 0, m.determinant.isFinite else { return nil }
        let x = m.inverse * SIMD3(b[0], b[1], b[2])
        return x.x.isFinite && x.y.isFinite && x.z.isFinite ? x : nil
    }
}

// MARK: The better of the two, frame by frame

extension StabMotion {
    /// The picture's analysis with the gyro's moves on the frames where the picture got lost: a quick swing, blur, somebody
    /// in front of the lens. Everywhere else the picture is the better one, it also sees that the camera travels.
    /// `lost`: which frames those are (none: nothing changed). Nil: they don't belong together.
    func rescued(by g: StabMotion) -> (motion: StabMotion, lost: [Int])? {
        guard let (t, p, sure) = frames, let (_, own, theirs) = g.frames, own.count == p.count, p.count > 12 else { return nil }
        let n = p.count, starts = Set(shots(n).map(\.lowerBound))
        let d = p.indices.map { p[$0].minus(own[$0]) }
        func step(_ i: Int) -> Double { i > 0 ? max(t[i] - t[i - 1], 1e-3) : 1 }
        // far from each other: more than things passing by at different distances ever make
        func far(_ i: Int, _ calm: StabVec) -> Double {
            let e = d[i].minus(calm).first(4).size, limit = (0.46 * step(i) + 0.25 * own[i].first(4).size)
            return e / limit
        }
        func middle(_ v: [StabVec]) -> StabVec {
            var out = StabVec()
            guard !v.isEmpty else { return out }
            for j in 0..<8 { let s = v.map { $0[j] }.sorted(); out[j] = s[s.count / 2] }
            return out
        }
        // the slow difference is real (the camera travels), only what sticks out of it is a mistake
        let whole = middle(d)
        var good = p.indices.map { !starts.contains($0) && sure[$0] > 0.2 && far($0, whole) < 1 }
        let reach = max(4, Int((0.4 / max((t[n - 1] - t[0]) / Double(n - 1), 1e-3)).rounded()))
        var calm = [StabVec](repeating: StabVec(), count: n)
        for _ in 0..<2 {
            for i in 0..<n {
                let near = (max(0, i - reach)...min(n - 1, i + reach)).filter { good[$0] }
                calm[i] = near.count > 4 ? middle(near.map { d[$0] }) : StabVec()
            }
            good = p.indices.map { !starts.contains($0) && sure[$0] > 0.2 && far($0, calm[$0]) < 1 }
        }
        var share = [Double](repeating: 0, count: n)
        for i in 0..<n where !starts.contains(i) && theirs[i] > 0.5 {
            share[i] = sure[i] <= 0.2 ? 1 : min(max((far(i, calm[i]) - 1) / 0.6, 0), 1)
        }
        // (the tracker finds its feet again a frame later)
        let wide = share.indices.map { i in max(share[i], i > 0 ? share[i - 1] * 0.6 : 0, i < n - 1 ? share[i + 1] * 0.6 : 0) }
        share = share.indices.map { starts.contains($0) || theirs[$0] <= 0.5 ? 0 : wide[$0] }
        let lost = share.indices.filter { share[$0] > 0.05 }
        guard !lost.isEmpty else { return (self, []) }
        var m = p, s = sure
        for i in lost {
            m[i] = p[i].times(1 - share[i]).plus(own[i].plus(calm[i]).times(share[i]))
            s[i] = max(sure[i], share[i])
        }
        // (a hair more, so what is a whole byte stays the same one)
        var out = StabMotion(aspect: aspect, t: t, moves: m, sure: s.map { $0 + 1e-6 }, cuts: cuts, readout: readout, guess: guess)
        out.extra = extra
        out.sharp = sharp
        return (out, lost)
    }
}
