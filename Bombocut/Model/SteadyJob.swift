import CoreGraphics
import Foundation

// The new stabilizer in the project (iOS 1.6 01): working its curve out beside the editor, the record older versions
// can still read, and how a point of the footage moves with it.

/// The corrections of one analysis with one set of settings, worked out beside. Whoever needs them waits for them, so a
/// frame is never drawn with somebody else's correction, and a slider being dragged never holds the editor up.
final class SteadyJob: Hashable, @unchecked Sendable {
    let motion: StabMotion
    let set: SteadySettings
    private let state = NSCondition()
    private var started = false, finished = false
    private var result: SteadyCurve?

    private init(_ motion: StabMotion, _ set: SteadySettings) {
        self.motion = motion
        self.set = set
    }

    /// The corrections (waits for them, or works them out right here when nobody has started yet).
    var curve: SteadyCurve? {
        state.lock()
        while started && !finished { state.wait() }
        if finished { defer { state.unlock() }; return result }
        started = true
        state.unlock()
        let c = motion.curve(set)
        finish(c)
        return c
    }

    /// Only if they are there already.
    var ready: SteadyCurve? {
        state.lock()
        defer { state.unlock() }
        return result
    }

    private func finish(_ c: SteadyCurve?) {
        state.lock()
        result = c
        finished = true
        state.broadcast()
        state.unlock()
        Self.keep(self)
    }

    /// Starts working. The work stops when nobody wants this one any more (the slider is already somewhere else).
    private func start() {
        let motion = motion, set = set
        Self.queue.async { [weak self] in
            guard let begun = self?.begin(), begun else { return }
            let c = motion.curve(set, isCancelled: { [weak self] in self == nil })
            self?.finish(c)
        }
    }

    private func begin() -> Bool {
        state.lock()
        defer { state.unlock() }
        if started { return false }
        started = true
        return true
    }

    static func == (l: SteadyJob, r: SteadyJob) -> Bool { l === r || (l.set == r.set && l.motion == r.motion) }

    func hash(into h: inout Hasher) {
        h.combine(set)
        h.combine(motion)
    }

    // MARK: One for each question

    private struct Key: Hashable {
        var motion: StabMotion
        var set: SteadySettings
    }

    private struct Weak { weak var job: SteadyJob? }

    private static let queue = DispatchQueue(label: "steady", qos: .userInitiated, attributes: .concurrent)
    private static let lock = NSLock()
    private static var jobs: [Key: Weak] = [:]
    private static var recent: [SteadyJob] = []

    /// The same analysis with the same settings is worked out once, whoever asks.
    static func of(_ motion: StabMotion, _ set: SteadySettings) -> SteadyJob {
        let key = Key(motion: motion, set: set)
        lock.lock()
        if let j = jobs[key]?.job { lock.unlock(); return j }
        let j = SteadyJob(motion, set)
        jobs[key] = Weak(job: j)
        if jobs.count > 64 { jobs = jobs.filter { $0.value.job != nil } }
        lock.unlock()
        j.start()
        return j
    }

    /// The last few stay for a while (undo, a panel closing and opening).
    private static func keep(_ j: SteadyJob) {
        lock.lock()
        // (what falls out is let go after the lock: it may be the last one holding it)
        var gone: [SteadyJob] = []
        recent.append(j)
        if recent.count > 6 { gone = [recent.removeFirst()] }
        lock.unlock()
        withExtendedLifetime(gone) {}
    }
}

extension Stabilization {
    /// A fresh analysis with the settings the clip had (or the usual ones).
    init(_ motion: StabMotion, like old: Stabilization? = nil) {
        // an analysis from before 1.6 had other sliders: only what means the same is kept
        var set = SteadySettings()
        if let old {
            if old.motion != nil {
                set = old.steady
                if set.way == .subject { set.way = .auto }
            } else {
                if old.mode == .locked { set.way = .tripod }
                if abs(old.maxZoom - 0.15) > 0.001 { set.maxZoom = old.maxZoom }
            }
        }
        self.init(strength: set.calm, path: motion.plainPath(), mode: .smooth, maxZoom: set.maxZoom)
        self.motion = motion
        // the same footage: a wobble known before (or straightened by hand) and not found this time stays
        if let was = old?.motion, was.wobbles, !motion.wobbles, motion.byHand != nil, abs(was.aspect - motion.aspect) < 0.01 {
            self.motion?.readout = was.readout
        }
        steady = set
        if let old { (extra, gyro, evenSharp) = (old.extra, old.gyro?.wish, old.evenSharp) }
    }

    /// The new stabilizer's settings (`strength`, `mode` and `maxZoom` are shared with the versions before it).
    var steady: SteadySettings {
        get {
            SteadySettings(way: way ?? .auto, power: power ?? 1, calm: strength, maxZoom: maxZoom,
                           movingZoom: movingZoom ?? false, fixWobble: fixWobble ?? true)
        }
        set {
            way = newValue.way
            power = newValue.power
            strength = newValue.calm
            maxZoom = newValue.maxZoom
            movingZoom = newValue.movingZoom
            fixWobble = newValue.fixWobble
            mode = newValue.way == .tripod ? .locked : .smooth
        }
    }

    /// Another mode. A record from before 1.6 keeps its own two; only holding a subject instead switches it off.
    mutating func use(_ w: StabWay) {
        if isNew { steady.way = w } else { way = w == .subject ? .subject : nil }
    }

    /// Analyzed by 1.6 or later, and the analysis can be read.
    var isNew: Bool { motion?.readable ?? false }
}

extension StabMotion {
    /// The parts are there and fit together (without unpacking them).
    var readable: Bool {
        func bytes(_ s: String) -> Int {
            let n = s.utf8.count
            guard n > 0, n % 4 == 0 else { return -1 }
            return n / 4 * 3 - s.utf8.suffix(2).filter { $0 == UInt8(ascii: "=") }.count
        }
        let a = bytes(times), b = bytes(moves)
        return a % 8 == 0 && a / 8 > 2 && b == a * 4 && aspect.isFinite && aspect > 0.05 && aspect < 20
    }

    /// The camera path the way it was kept before 1.6 (shift, turn and zoom, up to 30 a second): 1.5 and Android
    /// stabilize with it as they did.
    func plainPath() -> [PathSample] {
        guard let (t, moves, _) = frames else { return [] }
        let basis = StabBasis(aspect: aspect), starts = Set(cuts)
        func short(_ v: Double) -> Double { (v * 1e6).rounded() / 1e6 }
        var out: [PathSample] = []
        var x = 0.0, y = 0.0, a = 0.0, z = 0.0, next = -Double.infinity
        for i in t.indices {
            if i > 0 && !starts.contains(i) {
                let m = basis.move(moves[i]), p = m.apply(0, 0)
                x -= p.x / aspect
                y -= p.y
                a -= atan2(m.d - m.b, m.a + m.e)
                z -= log(max(m.size, 1e-6))
            }
            // always the first and the last one: the record's place in time is told by them
            guard t[i] + 1e-4 >= next || i == t.count - 1 else { continue }
            next = t[i] + 1.0 / 30
            out.append(PathSample(t: t[i], x: short(x), y: short(y), a: short(a), z: short(z)))
        }
        return out
    }
}

extension SteadyWarp {
    /// The same on a picture that is `k` times wider for its height than the measured one (stretched pixels).
    func stretched(_ k: Double) -> SteadyWarp {
        guard abs(k - 1) > 0.004 else { return self }
        func wide(_ m: Mat3) -> Mat3 { Mat3(a: m.a, b: m.b * k, c: m.c * k, d: m.d / k, e: m.e, f: m.f, g: m.g / k, h: m.h, i: m.i) }
        return SteadyWarp(aspect: aspect * k, forward: wide(forward), terms: terms.map(wide), lx: lx / k, ly: ly)
    }

    /// For a picture of `size` pixels.
    func on(_ size: CGSize) -> SteadyWarp {
        guard size.width > 0, size.height > 0 else { return self }
        return stretched(Double(size.width / size.height) / aspect)
    }

    /// Footage pixels -> corrected picture pixels (y up), as the closest plain transform: for boxes and strokes on the
    /// screen. The picture itself is drawn exactly.
    func plain(_ size: CGSize) -> CGAffineTransform {
        let w = on(size), A = w.aspect
        // least squares over a grid (its sums are those of an even grid around 0, 0)
        var c = (x: 0.0, y: 0.0), xx = 0.0, yy = 0.0, ax = 0.0, bx = 0.0, ay = 0.0, by = 0.0, n = 0.0
        for iy in -2...2 {
            for ix in -2...2 {
                let x = Double(ix) / 4 * A, y = Double(iy) / 4
                let p = w.target(x, y)
                c.x += p.x; c.y += p.y
                xx += x * x; yy += y * y
                ax += p.x * x; bx += p.x * y
                ay += p.y * x; by += p.y * y
                n += 1
            }
        }
        let h = Double(size.height)
        return CGAffineTransform(translationX: -size.width / 2, y: -size.height / 2)
            .concatenating(CGAffineTransform(a: ax / xx, b: ay / xx, c: bx / yy, d: by / yy, tx: c.x / n * h, ty: c.y / n * h))
            .concatenating(CGAffineTransform(translationX: size.width / 2, y: size.height / 2))
    }

    /// Where a point of the footage (pixels, y up) goes, exactly.
    func moved(_ p: CGPoint, _ size: CGSize) -> CGPoint {
        let h = Double(size.height)
        guard h > 0 else { return p }
        let q = on(size).target((Double(p.x) - Double(size.width) / 2) / h, (Double(p.y) - h / 2) / h)
        return CGPoint(x: q.x * h + Double(size.width) / 2, y: q.y * h + h / 2)
    }
}

extension StabPose {
    /// Footage pixels -> corrected picture pixels (y up): undo the shake (zoom, turn, shift around the frame's middle),
    /// then zoom in just enough to hide the edges. For the new stabilizer the closest plain transform.
    func plain(_ size: CGSize) -> CGAffineTransform {
        if let warp { return warp.plain(size) }
        let w = size.width, h = size.height
        return CGAffineTransform(translationX: -w / 2, y: -h / 2)
            .concatenating(CGAffineTransform(scaleX: exp(z), y: exp(z)))
            .concatenating(CGAffineTransform(rotationAngle: a))
            .concatenating(CGAffineTransform(translationX: x * w, y: y * h))
            .concatenating(CGAffineTransform(scaleX: crop, y: crop))
            .concatenating(CGAffineTransform(translationX: w / 2, y: h / 2))
    }

    /// Where a point of the footage goes, exactly.
    func moved(_ p: CGPoint, _ size: CGSize) -> CGPoint { warp?.moved(p, size) ?? p.applying(plain(size)) }
}
