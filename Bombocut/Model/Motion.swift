import Foundation
import CoreGraphics

/// Camera path measured from the footage: the cumulative alignment that puts each frame back onto the first
/// (shift as a fraction of the frame size, Core Image y-up; turn in radians; zoom as a log scale).
struct PathSample: Codable, Hashable {
    var extra = Extra()
    var t: Double   // source seconds
    var x: Double
    var y: Double
    var a = 0.0     // rotation (older analyses: shift only)
    var z = 0.0     // log scale
}

extension PathSample {
    enum CodingKeys: String, CodingKey { case extra, t, x, y, a, z }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        t = try c.decode(Double.self, forKey: .t)
        x = try c.decode(Double.self, forKey: .x)
        y = try c.decode(Double.self, forKey: .y)
        a = try c.decodeIfPresent(Double.self, forKey: .a) ?? 0
        z = try c.decodeIfPresent(Double.self, forKey: .z) ?? 0
        extra = try c.decode(Extra.self, forKey: .extra)
    }
}

enum StabMode: String, Codable, CaseIterable {
    case smooth, locked

    var title: String { self == .smooth ? "Smooth" : "Locked" }
}

struct Stabilization: Codable, Hashable {
    var extra = Extra()
    var strength = 0.6          // 0...1, how calm the result is (Smooth)
    var path: [PathSample]
    var mode = StabMode.smooth  // Locked: as if on a tripod, as far as the zoom allows
    var maxZoom = 0.15          // most it may zoom in to hide the moving edges
    // The new stabilizer (iOS 1.6 01). nil on everything analyzed before it: that is drawn exactly as it was until it
    // is analyzed again. The fields above stay filled for 1.5 and Android (`steady` keeps the two together).
    var motion: StabMotion?     // what the camera did, every frame
    var way: StabWay?           // nil: automatic
    var power: Double?          // 0...1, how much of the shake goes
    var movingZoom: Bool?       // the zoom changes through the clip instead of one for all of it
    var fixWobble: Bool?        // straightens the wobble of the line by line readout
    var gyro: SteadyGyro?       // by the camera's gyro or by the picture, only where the camera wrote one (Sony)
    var evenSharp: Bool?        // the frames the shake blurred get closer to the sharp ones (`EvenPlan`), nil: off

    enum CodingKeys: String, CodingKey { case extra, strength, path, mode, maxZoom, motion, way, power, movingZoom, fixWobble, gyro, evenSharp }

    init(strength: Double, path: [PathSample], mode: StabMode = .smooth, maxZoom: Double = 0.15) {
        self.strength = strength
        self.path = path
        self.mode = mode
        self.maxZoom = maxZoom
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        strength = try c.decodeIfPresent(Double.self, forKey: .strength) ?? 0.6
        path = try c.decodeIfPresent([PathSample].self, forKey: .path) ?? []
        mode = (try? c.decodeIfPresent(StabMode.self, forKey: .mode)) ?? .smooth
        maxZoom = try c.decodeIfPresent(Double.self, forKey: .maxZoom) ?? 0.15
        motion = try? c.decodeIfPresent(StabMotion.self, forKey: .motion)
        way = try? c.decodeIfPresent(StabWay.self, forKey: .way)
        power = try? c.decodeIfPresent(Double.self, forKey: .power)
        movingZoom = try? c.decodeIfPresent(Bool.self, forKey: .movingZoom)
        fixWobble = try? c.decodeIfPresent(Bool.self, forKey: .fixWobble)
        gyro = try? c.decodeIfPresent(SteadyGyro.self, forKey: .gyro)
        evenSharp = try? c.decodeIfPresent(Bool.self, forKey: .evenSharp)
        extra = try c.decode(Extra.self, forKey: .extra)
    }

    /// Per-frame corrections (shake and roll removed, intended moves kept, never more than the zoom allows)
    /// and the one zoom for the whole clip that hides the edges. `aspect`: frame width / height.
    func curve(aspect: Double = 16.0 / 9) -> StabCurve? {
        if way == .subject { return nil }
        if let motion, isNew {
            // worked out beside; the path's ends tell where on the clip's (or the Stack's) time it belongs
            var c = StabCurve(t: path.count > 1 ? [path[0].t, path[path.count - 1].t] : [], x: [], y: [], a: [], z: [], crop: 1)
            c.steady = SteadyJob.of(motion, steady)
            return c
        }
        guard path.count > 2 else { return nil }
        let n = path.count
        let dt = max((path[n - 1].t - path[0].t) / Double(n - 1), 1.0 / 120)
        let raw: [[Double]] = [path.map(\.x), path.map(\.y), path.map(\.a), path.map(\.z)]

        // where the camera should be: a gentle version of its path, or one fixed spot
        let target: [[Double]]
        switch mode {
        case .smooth:
            let sigma = (0.15 + strength * 1.6) / dt
            target = raw.map { Self.gauss($0, sigma: sigma) }
        case .locked:
            target = raw.map { v in Array(repeating: v.reduce(0, +) / Double(n), count: n) }
        }
        var c = (0..<4).map { k in zip(raw[k], target[k]).map { $0 - $1 } }

        // never more correction than the zoom limit hides: shrink it where needed, smoothly over time
        let limit = 1 + max(0, maxZoom)
        var f = [Double](repeating: 1, count: n)
        for i in 0..<n {
            let p = StabPose(x: c[0][i], y: c[1][i], a: c[2][i], z: c[3][i], crop: 1)
            if Self.zoomNeeded(p, aspect: aspect) <= limit { continue }
            var lo = 0.0, hi = 1.0
            for _ in 0..<24 {
                let m = (lo + hi) / 2
                if Self.zoomNeeded(p.scaled(m), aspect: aspect) <= limit { lo = m } else { hi = m }
            }
            f[i] = lo
        }
        let w = max(1, Int((0.25 / dt).rounded()))
        f = (0..<n).map { i in f[max(0, i - w)...min(n - 1, i + w)].min() ?? 1 }
        f = Self.gauss(f, sigma: 0.12 / dt).enumerated().map { min($0.element, 1) }
        for k in 0..<4 { for i in 0..<n { c[k][i] *= f[i] } }

        var crop = 1.0
        for i in 0..<n {
            crop = max(crop, Self.zoomNeeded(StabPose(x: c[0][i], y: c[1][i], a: c[2][i], z: c[3][i], crop: 1), aspect: aspect))
        }
        return StabCurve(t: path.map(\.t), x: c[0], y: c[1], a: c[2], z: c[3], crop: min(crop, limit + 0.02))
    }

    /// Gaussian smoothing that holds the ends.
    static func gauss(_ v: [Double], sigma: Double) -> [Double] {
        let n = v.count
        guard n > 1, sigma > 0.01 else { return v }
        let radius = min(n - 1, Int((sigma * 2.5).rounded(.up)))
        let weights = (0...radius).map { k in exp(-Double(k * k) / (2 * sigma * sigma)) }
        return (0..<n).map { i in
            var s = 0.0, sw = 0.0
            for k in -radius...radius {
                let j = min(max(i + k, 0), n - 1)
                s += v[j] * weights[abs(k)]
                sw += weights[abs(k)]
            }
            return s / sw
        }
    }

    /// How much the corrected frame has to be zoomed so no edge shows (1 = none).
    static func zoomNeeded(_ p: StabPose, aspect A: Double) -> Double {
        // frame A x 1 around its center; corrected point = R(a) e^z q + t, then zoomed by `crop` around the center
        let tx = p.x * A, ty = p.y
        let ca = cos(-p.a), sa = sin(-p.a), ez = exp(p.z)
        func fits(_ crop: Double) -> Bool {
            for (cx, cy) in [(-A / 2, -0.5), (A / 2, -0.5), (A / 2, 0.5), (-A / 2, 0.5)] {
                let ux = cx / crop - tx, uy = cy / crop - ty
                let qx = (ca * ux - sa * uy) / ez, qy = (sa * ux + ca * uy) / ez
                if abs(qx) > A / 2 + 1e-9 || abs(qy) > 0.5 + 1e-9 { return false }
            }
            return true
        }
        if fits(1) { return 1 }
        var lo = 1.0, hi = 4.0
        for _ in 0..<30 {
            let m = (lo + hi) / 2
            if fits(m) { hi = m } else { lo = m }
        }
        return hi
    }
}

/// One frame's correction: shift (fraction of the frame), turn (radians), zoom (log), and the clip's zoom.
struct StabPose: Hashable {
    var x: Double
    var y: Double
    var a: Double
    var z: Double
    var crop: Double
    /// The new stabilizer's correction (perspective, line by line), instead of all the above.
    var warp: SteadyWarp? = nil

    func scaled(_ f: Double) -> StabPose { StabPose(x: x * f, y: y * f, a: a * f, z: z * f, crop: crop) }
}

struct StabCurve: Hashable {
    var t: [Double]
    var x: [Double]
    var y: [Double]
    var a: [Double]
    var z: [Double]
    var crop: Double
    /// The new stabilizer's corrections; `t` is then only where the first and the last frame of the analysis are.
    var steady: SteadyJob? = nil

    /// `between`: the picture isn't a frame of the footage but one made between two (smooth slow motion, a Stack).
    func pose(at s: Double, between: Bool = false) -> StabPose {
        if let steady {
            guard let c = steady.curve else { return StabPose(x: 0, y: 0, a: 0, z: 0, crop: 1) }
            return StabPose(x: 0, y: 0, a: 0, z: 0, crop: 1, warp: c.warp(at: Self.shown(measured(s, c)), between: between))
        }
        guard let first = t.first, let last = t.last else { return StabPose(x: 0, y: 0, a: 0, z: 0, crop: crop) }
        func at(_ i: Int) -> StabPose { StabPose(x: x[i], y: y[i], a: a[i], z: z[i], crop: crop) }
        if s <= first { return at(0) }
        if s >= last { return at(t.count - 1) }
        var lo = 0, hi = t.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if t[mid] <= s { lo = mid } else { hi = mid }
        }
        let f = (s - t[lo]) / max(t[hi] - t[lo], 1e-9)
        func mix(_ v: [Double]) -> Double { v[lo] + (v[hi] - v[lo]) * f }
        return StabPose(x: mix(x), y: mix(y), a: mix(a), z: mix(z), crop: crop)
    }
}

extension StabCurve {
    /// Times in a composition are whole ticks (`CompositionBuilder.timescale`): a clip starting right on a frame can begin
    /// a hair before it, and then the frame before is the one on screen. The correction has to be that one's.
    static func shown(_ s: Double) -> Double { (s * 60000 - 0.001).rounded() / 60000 }

    /// The time of the analysis at time s: the same, unless the record was moved or stretched since (a Stack trimmed at
    /// its start, or its speed changed).
    private func measured(_ s: Double, _ c: SteadyCurve) -> Double { Self.measured(s, ends: t, of: c.t) }

    /// `ends`: where the first and the last frame of the analysis are now, `frames`: where they were measured.
    static func measured(_ s: Double, ends t: [Double], of frames: [Double]) -> Double {
        guard t.count == 2, let a = frames.first, let b = frames.last, t[1] - t[0] > 1e-6 else { return s }
        if abs(a - t[0]) < 1e-6 && abs(b - t[1]) < 1e-6 { return s }
        return a + (s - t[0]) * (b - a) / (t[1] - t[0])
    }
}

/// Where the tracked subject is (normalized source coordinates, top-left origin).
struct TrackSample: Codable, Hashable {
    var extra = Extra()
    var t: Double
    var x: Double   // center
    var y: Double
    var w: Double
    var h: Double
}

enum FollowMode: String, Codable, CaseIterable {
    case off, center, inPlace

    var title: String {
        switch self {
        case .off: return "Off"
        case .center: return "Keep centered"
        case .inPlace: return "Keep in place"
        }
    }
}

/// What holding a subject still needs to know besides where it is.
struct SubjectHold: Codable, Hashable {
    var extra = Extra()
    /// Seconds one frame of the footage lasts (nil: not known yet, or a composed picture that has none of its own).
    var frame: Double?
    /// A Stack: where one shot ends and the next one starts, on its time.
    var cuts: [Double]?

    /// The cut after a up to b.
    func cut(_ a: Double, _ b: Double) -> Double? { cuts?.first { $0 > a + 1e-6 && $0 <= b + 1e-6 } }
}

struct Tracking: Codable, Hashable {
    var extra = Extra()
    var samples: [TrackSample]
    var mode = FollowMode.center
    var smooth = 0.5    // 0...1
    var anchor: Double? // source time where the subject was picked ("keep in place" holds it there)
    var noBorders: Bool? // zoom in so the picture always covers the canvas while following
    /// Retain size: source time of the frame whose subject size is kept through the clip (zooming in as it gets
    /// smaller and out as it gets bigger, borders may show); nil when off.
    var retain: Double?
    /// Stabilize > On subject since 25 December 2026: the subject really stands still. Its shake is followed frame by frame
    /// (`smooth` 0) and the zoom that hides the edges goes around it. nil: as before, which followed only its slow moves
    /// and zoomed around the middle of the picture, so it went on shaking.
    var hold: SubjectHold?

    /// Smoothed subject centers, ready for the compositor.
    func curve() -> TrackCurve? {
        guard mode != .off, samples.count > 1 else { return nil }
        let n = samples.count
        let dt = max((samples[n - 1].t - samples[0].t) / Double(n - 1), 1.0 / 120)
        let radius = min(n - 1, Int((((hold != nil ? 0 : 0.05) + smooth * 0.7) / dt).rounded()))
        var xs = [Double](repeating: 0, count: n), ys = [Double](repeating: 0, count: n)
        var sizes = [Double](repeating: 0, count: retain == nil ? 0 : n)
        for i in 0..<n {
            var sx = 0.0, sy = 0.0, ss = 0.0, c = 0.0
            for k in -radius...radius {
                let j = min(max(i + k, 0), n - 1)
                sx += samples[j].x
                sy += samples[j].y
                if retain != nil { ss += log(max(samples[j].w * samples[j].h, 1e-6)) }
                c += 1
            }
            xs[i] = sx / c
            ys[i] = sy / c
            // the box's size (smoothed in log, so the zoom eases as evenly in as out)
            if retain != nil { sizes[i] = exp(ss / c / 2) }
        }
        if let hold, radius == 0 {
            // only what trembles from one frame to the next (the tracker's own), not the hand, and never over a cut
            for i in 0..<n {
                let b = samples[i]
                let a = i > 0 && hold.cut(samples[i - 1].t, b.t) == nil ? samples[i - 1] : b
                let c = i < n - 1 && hold.cut(b.t, samples[i + 1].t) == nil ? samples[i + 1] : b
                xs[i] = (a.x + 2 * b.x + c.x) / 4
                ys[i] = (a.y + 2 * b.y + c.y) / 4
            }
            // (its size by itself trembles more: as smooth as ever)
            let wide = min(n - 1, max(1, Int((0.05 / dt).rounded())))
            for i in sizes.indices {
                var ss = 0.0
                for k in -wide...wide { let q = samples[min(max(i + k, 0), n - 1)]; ss += log(max(q.w * q.h, 1e-6)) }
                sizes[i] = exp(ss / Double(2 * wide + 1) / 2)
            }
        }
        var curve = TrackCurve(t: samples.map(\.t), x: xs, y: ys, mode: mode, anchor: anchor ?? samples[0].t,
                               noBorders: noBorders ?? false)
        curve.hold = hold
        if let r = retain {
            curve.size = sizes
            curve.retain = true
            curve.refSize = curve.sizeAt(r)
        }
        return curve.withSpan()
    }

    func box(at s: Double) -> TrackSample? {
        guard !samples.isEmpty else { return nil }
        if s <= samples[0].t { return samples[0] }
        var lo = 0, hi = samples.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if samples[mid].t <= s { lo = mid } else { hi = mid - 1 }
        }
        return samples[lo]
    }
}

struct TrackCurve: Hashable {
    var t: [Double]
    var x: [Double]
    var y: [Double]
    var mode: FollowMode
    var anchor: Double
    var noBorders = false
    /// Retain size: the subject's (smoothed) size at each sample, and the size to keep.
    var size: [Double] = []
    var retain = false
    var refSize = 0.0
    /// Largest distance (fraction of the picture) the subject wanders from where it is held, over the clip.
    var span: (x: Double, y: Double) { (spanX, spanY) }
    private(set) var spanX = 0.0
    private(set) var spanY = 0.0
    /// The subject stands still (`Tracking.hold`); between which places of the footage it goes.
    var hold: SubjectHold?
    private(set) var low = SIMD2<Double>(0.5, 0.5), high = SIMD2<Double>(0.5, 0.5)

    func withSpan() -> TrackCurve {
        var c = self
        let ref = mode == .center ? (x: 0.5, y: 0.5) : start
        c.spanX = x.map { abs($0 - ref.x) }.max() ?? 0
        c.spanY = y.map { abs($0 - ref.y) }.max() ?? 0
        if hold != nil, let x0 = x.min(), let x1 = x.max(), let y0 = y.min(), let y1 = y.max() {
            c.low = SIMD2(x0, y0)
            c.high = SIMD2(x1, y1)
        }
        return c
    }

    /// `between`: the picture isn't a frame of the footage but one made between two (smooth slow motion).
    func at(_ s: Double, between: Bool = false) -> (x: Double, y: Double) {
        guard let first = t.first, let last = t.last else { return (0.5, 0.5) }
        if let hold { return held(s, hold, between: between) }
        if s <= first { return (x[0], y[0]) }
        if s >= last { return (x[x.count - 1], y[y.count - 1]) }
        var lo = 0, hi = t.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if t[mid] <= s { lo = mid } else { hi = mid }
        }
        let f = (s - t[lo]) / max(t[hi] - t[lo], 1e-9)
        return (x[lo] + (x[hi] - x[lo]) * f, y[lo] + (y[hi] - y[lo]) * f)
    }

    /// The place on the frame that is on screen at time s, which a video shows until its next one starts. A bit later or
    /// sooner is another moment of the shake: the subject would tremble whenever the two don't fall together (24 frames a
    /// second in a video of 30, slow motion).
    private func held(_ s: Double, _ hold: SubjectHold, between: Bool) -> (x: Double, y: Double) {
        let now = StabCurve.shown(s) + 1e-7
        var lo = 0, hi = t.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if t[mid] <= now { lo = mid } else { hi = mid - 1 }
        }
        guard now > t[lo], lo + 1 < t.count else { return (x[lo], y[lo]) }
        var at = s
        // (fast footage is tracked on every second frame or so: the frames between are found by its rate)
        if let frame = hold.frame, frame > 1e-4, !between { at = t[lo] + ((now - t[lo]) / frame + 0.002).rounded(.down) * frame }
        if let cut = hold.cut(t[lo], t[lo + 1]) { return at < cut - 1e-6 ? (x[lo], y[lo]) : (x[lo + 1], y[lo + 1]) }
        let f = min(max((at - t[lo]) / max(t[lo + 1] - t[lo], 1e-9), 0), 1)
        return (x[lo] + (x[lo + 1] - x[lo]) * f, y[lo] + (y[lo + 1] - y[lo]) * f)
    }

    var start: (x: Double, y: Double) { at(anchor) }

    func sizeAt(_ s: Double) -> Double {
        guard size.count == t.count, let first = t.first, let last = t.last else { return 0 }
        if s <= first { return size[0] }
        if s >= last { return size[size.count - 1] }
        var lo = 0, hi = t.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if t[mid] <= s { lo = mid } else { hi = mid }
        }
        let f = (s - t[lo]) / max(t[hi] - t[lo], 1e-9)
        return size[lo] + (size[hi] - size[lo]) * f
    }

    /// Everything the compositor needs at source time s.
    func follow(at s: Double, between: Bool = false) -> Follow {
        var grow = 0.0
        if retain, refSize > 0 {
            let now = sizeAt(s)
            grow = now > 0 ? min(max(refSize / now, 0.25), 4) : 1
        }
        return (at(s, between: between), start, mode, noBorders && !retain, span, grow, hold != nil ? (low, high) : nil)
    }
}

/// Following a tracked subject at one moment: where it is now and where it is held, how (mode), whether the
/// picture must cover the canvas (fill), how far it wanders (span), the zoom that keeps its size (grow, 0 = off), and
/// between which places it goes when it has to stand still (hold).
typealias Follow = (now: (x: Double, y: Double), start: (x: Double, y: Double), mode: FollowMode, fill: Bool,
                    span: (x: Double, y: Double), grow: Double, hold: (low: SIMD2<Double>, high: SIMD2<Double>)?)

/// Cut the subject out of the frame (Apple Vision, on the phone) to treat the background separately.
struct SubjectMask: Codable, Hashable {
    var extra = Extra()
    enum Kind: String, Codable, CaseIterable {
        case person, subject, custom, magic
        /// What the Mask panel offers. Custom (painted objects) is held back until it is steadier; a project that
        /// already has one keeps it (and can switch it off). Magic Mask (an optional model, `MagicMask`) is offered
        /// on moving footage.
        static let offered: [Kind] = [.person, .subject]
        var title: String {
            switch self {
            case .person: return "People"
            case .subject: return "Main subject"
            case .custom: return "Custom"
            case .magic: return "Magic Mask"
            }
        }
        /// Painted on one frame (strokes in `picks`), not found by itself on every frame.
        var painted: Bool { self == .custom || self == .magic }
    }
    var kind = Kind.person
    var blur = 0.0          // 0...1 background blur
    var dim = 0.0           // 0...1 background darkening (1 = black)
    var desaturate = 0.0    // 0...1 background to black & white
    var feather = 0.0       // 0...1 edge softness (0: the sharp edge Vision finds)
    var grow = 0.0          // -1...1 pull the edge in (−) or push it out (+)
    var invert = false      // treat the background as the subject
    var picks: MaskPicks?   // custom: the objects painted over (and followed through the clip); magic: the strokes
    var magic: MagicTrack?  // magic: the analysis of the clip (masks in `MagicMaskStore`)

    init(kind: Kind = .person, blur: Double = 0, dim: Double = 0, desaturate: Double = 0) {
        self.kind = kind
        self.blur = blur
        self.dim = dim
        self.desaturate = desaturate
    }

    enum CodingKeys: String, CodingKey { case extra, kind, blur, dim, desaturate, feather, grow, invert, picks, magic }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        kind = (try? c.decodeIfPresent(Kind.self, forKey: .kind)) ?? .person
        blur = try c.decodeIfPresent(Double.self, forKey: .blur) ?? 0
        dim = try c.decodeIfPresent(Double.self, forKey: .dim) ?? 0
        desaturate = try c.decodeIfPresent(Double.self, forKey: .desaturate) ?? 0
        feather = try c.decodeIfPresent(Double.self, forKey: .feather) ?? 0.15
        grow = try c.decodeIfPresent(Double.self, forKey: .grow) ?? 0
        invert = try c.decodeIfPresent(Bool.self, forKey: .invert) ?? false
        picks = try? c.decodeIfPresent(MaskPicks.self, forKey: .picks)
        magic = try? c.decodeIfPresent(MagicTrack.self, forKey: .magic)
        extra = try c.decode(Extra.self, forKey: .extra)
    }
}

/// One brush stroke of a custom mask: keep (+) or remove (−) what it touches. Points are normalized on
/// the upright source picture (top-left origin), flat x0, y0, x1, y1, …
struct MaskStroke: Codable, Hashable {
    var extra = Extra()
    var add: Bool
    var xy: [Double]
}

/// Where the picked objects are at one moment: a few points inside each kept (and each removed) object,
/// flat x, y like a stroke. Made by following the strokes through the clip (`Analyzer.followPicks`).
struct PickSample: Codable, Hashable {
    var extra = Extra()
    var t: Double           // source seconds
    var keep: [Double]
    var drop: [Double]
}

/// Custom mask: objects picked by painting on one frame. Apple Vision splits every frame into objects
/// (people, bikes, animals, things in front); the ones the strokes touch are the subject, and they are
/// followed frame to frame by overlap.
struct MaskPicks: Codable, Hashable {
    var extra = Extra()
    var anchor: Double                  // source seconds of the frame the strokes were painted on
    var strokes: [MaskStroke] = []
    var samples: [PickSample] = []      // empty: only the painted frame is known yet (photos never need more)

    /// Followed through the clip yet (painting again clears it).
    var followed: Bool { !samples.isEmpty }

    var isEmpty: Bool { strokes.allSatisfy { !$0.add } }

    /// Points that pick the objects at source time s: the strokes on their own frame (or with nothing
    /// followed yet), otherwise the two samples around s.
    func points(at s: Double) -> (keep: [CGPoint], drop: [CGPoint]) {
        func pts(_ f: [Double]) -> [CGPoint] {
            stride(from: 0, to: f.count - 1, by: 2).map { CGPoint(x: f[$0], y: f[$0 + 1]) }
        }
        if samples.isEmpty || abs(s - anchor) < 0.02 {
            var k: [CGPoint] = [], d: [CGPoint] = []
            for st in strokes { if st.add { k += pts(st.xy) } else { d += pts(st.xy) } }
            return (k, d)
        }
        var lo = 0, hi = samples.count - 1
        if s <= samples[lo].t { return (pts(samples[lo].keep), pts(samples[lo].drop)) }
        if s >= samples[hi].t { return (pts(samples[hi].keep), pts(samples[hi].drop)) }
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if samples[mid].t <= s { lo = mid } else { hi = mid }
        }
        let a = samples[lo], b = samples[hi]
        return (pts(a.keep) + pts(b.keep), pts(a.drop) + pts(b.drop))
    }
}
