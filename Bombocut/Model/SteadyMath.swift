import Foundation

// The math of the stabilizer (iOS 1.6 01). Plain Doubles on purpose, so the Android port can copy it line by line.
//
// Where things are in a picture: X to the right, Y up, 0, 0 in the middle, one unit = the picture's height. So a
// 16:9 picture goes from -0.889 to 0.889 across and from -0.5 to 0.5 up, whatever its pixels.

/// A 3 x 3 matrix (rows a b c, d e f, g h i): a move of the picture with perspective.
struct Mat3: Hashable, Sendable {
    var a = 1.0, b = 0.0, c = 0.0
    var d = 0.0, e = 1.0, f = 0.0
    var g = 0.0, h = 0.0, i = 1.0

    static let identity = Mat3()
    static let zero = Mat3(a: 0, b: 0, c: 0, d: 0, e: 0, f: 0, g: 0, h: 0, i: 0)

    // (named, not + - *: every operator of its own makes the compiler try more on every sum in the whole app, and the
    // older one on GitHub then gives up on long ones)

    /// The moves one after another: first `r`, then this one.
    @inline(__always) func times(_ r: Mat3) -> Mat3 {
        let l = self
        return Mat3(a: l.a * r.a + l.b * r.d + l.c * r.g, b: l.a * r.b + l.b * r.e + l.c * r.h, c: l.a * r.c + l.b * r.f + l.c * r.i,
             d: l.d * r.a + l.e * r.d + l.f * r.g, e: l.d * r.b + l.e * r.e + l.f * r.h, f: l.d * r.c + l.e * r.f + l.f * r.i,
             g: l.g * r.a + l.h * r.d + l.i * r.g, h: l.g * r.b + l.h * r.e + l.i * r.h, i: l.g * r.c + l.h * r.f + l.i * r.i)
    }

    @inline(__always) func plus(_ r: Mat3) -> Mat3 {
        let l = self
        return Mat3(a: l.a + r.a, b: l.b + r.b, c: l.c + r.c, d: l.d + r.d, e: l.e + r.e, f: l.f + r.f,
             g: l.g + r.g, h: l.h + r.h, i: l.i + r.i)
    }

    @inline(__always) func times(_ s: Double) -> Mat3 {
        Mat3(a: a * s, b: b * s, c: c * s, d: d * s, e: e * s, f: f * s, g: g * s, h: h * s, i: i * s)
    }

    var det: Double { a * (e * i - f * h) - b * (d * i - f * g) + c * (d * h - e * g) }

    var inverse: Mat3 {
        let q = det
        guard abs(q) > 1e-18 else { return .identity }
        let k = 1 / q
        return Mat3(a: (e * i - f * h) * k, b: (c * h - b * i) * k, c: (b * f - c * e) * k,
                    d: (f * g - d * i) * k, e: (a * i - c * g) * k, f: (c * d - a * f) * k,
                    g: (d * h - e * g) * k, h: (b * g - a * h) * k, i: (a * e - b * d) * k)
    }

    /// Where the point goes.
    @inline(__always) func apply(_ x: Double, _ y: Double) -> (x: Double, y: Double) {
        let w = g * x + h * y + i
        let k = 1 / (abs(w) < 1e-9 ? 1e-9 : w)
        return ((a * x + b * y + c) * k, (d * x + e * y + f) * k)
    }

    /// How much bigger the middle of the picture gets.
    var size: Double {
        let k = 1 / (abs(i) < 1e-12 ? 1e-12 : i)
        let u = c * k, v = f * k
        return abs((a - u * g) * (e - v * h) - (b - u * h) * (d - v * g)).squareRoot() * abs(k)
    }

    /// The same move with its last number 1 (a matrix and its multiples move points the same way).
    var normalized: Mat3 { abs(i) < 1e-12 ? self : times(1 / i) }

    var values: [Double] { [a, b, c, d, e, f, g, h, i] }

    var largest: Double { values.reduce(0) { max($0, abs($1)) } }

    static func scale(_ s: Double) -> Mat3 { Mat3(a: s, e: s) }

    /// The move made by going along `self` (a rate of moving) for one unit of time.
    var exp: Mat3 {
        var halvings = 0
        var m = self
        while m.largest > 0.25 && halvings < 30 { m = m.times(0.5); halvings += 1 }
        var out = Mat3.identity, term = Mat3.identity
        for k in 1...9 {
            term = term.times(m).times(1 / Double(k))
            out = out.plus(term)
        }
        for _ in 0..<halvings { out = out.times(out) }
        return out
    }

    /// The rate that makes this move in one unit of time (moves of ordinary video: far from turning upside down).
    var log: Mat3 {
        let q = det
        guard q > 1e-9 else { return .zero }
        let m = times(1 / cbrt(q))
        var l = m.plus(Mat3.identity.times(-1))
        if l.largest > 0.6 {
            // a big move: through its square root
            var y = m, z = Mat3.identity
            for _ in 0..<20 {
                let yi = y.inverse, zi = z.inverse
                y = y.plus(zi).times(0.5)
                z = z.plus(yi).times(0.5)
            }
            return y.log.times(2)
        }
        for _ in 0..<8 {
            let e = l.times(-1).exp.times(m).plus(Mat3.identity.times(-1))
            l = l.plus(e)
            if e.largest < 1e-13 { break }
        }
        return l
    }
}

/// The eight ways a picture can move from frame to frame, in this order: shift x, shift y, turn, zoom, two ways of
/// skewing, two ways of tilting (perspective). They are chosen so that none does the work of another on a picture of
/// this shape, and each is measured the same: 1 = the picture's points move by one picture height on average (rms).
struct StabBasis: Hashable, Sendable {
    static let count = 8

    let aspect: Double
    /// Average X² and Y² over the picture.
    let mx: Double, my: Double
    /// How much of a skew looks like a zoom (or a turn) on a picture that isn't square.
    let k: Double
    /// Average (rms) move of the picture's points by each way at strength 1, before evening out.
    let nTurn: Double, nSkew: Double, nTiltX: Double, nTiltY: Double
    /// How much a turn of the camera (seen as a shift) also tilts the picture: 1 / focal length² in picture heights.
    /// With it the two shifts are real turns of the camera, perspective included. 0: plain shifts.
    let lens: Double

    init(aspect: Double, lens: Double = 0) {
        let A = min(max(aspect, 0.05), 20)
        self.aspect = A
        self.lens = lens
        mx = A * A / 12
        my = 1.0 / 12
        k = (mx - my) / (mx + my)
        nTurn = (mx + my).squareRoot()
        nSkew = ((mx + my) * (1 - k * k)).squareRoot()
        let xx = A * A * A * A / 80, yy = 1.0 / 80, xy = mx * my
        nTiltX = (xx - mx * mx + xy).squareRoot()
        nTiltY = (yy - my * my + xy).squareRoot()
    }

    /// Strengths -> the rate of moving as a matrix.
    func matrix(_ p: StabVec) -> Mat3 {
        let s1 = p[4] / nSkew, s2 = p[5] / nSkew
        // a camera turn that shifts the picture's middle by x tilts it by -lens x
        let ux = p[0] / (1 + mx * lens), uy = p[1] / (1 + my * lens)
        let gx = p[6] / nTiltX - lens * ux, gy = p[7] / nTiltY - lens * uy
        let z = p[3] / nTurn - k * s1, r = p[2] / nTurn - k * s2
        return Mat3(a: z + s1, b: s2 - r, c: p[0] + mx * gx,
                    d: s2 + r, e: z - s1, f: p[1] + my * gy,
                    g: gx, h: gy, i: 0)
    }

    /// The other way round.
    func strengths(_ m: Mat3) -> StabVec {
        let l00 = m.a - m.i, l11 = m.e - m.i
        let z = (l00 + l11) / 2, s1 = (l00 - l11) / 2, r = (m.d - m.b) / 2, s2 = (m.d + m.b) / 2
        var out = StabVec()
        out[0] = m.c - mx * m.g
        out[1] = m.f - my * m.h
        out[2] = (r + k * s2) * nTurn
        out[3] = (z + k * s1) * nTurn
        out[4] = s1 * nSkew
        out[5] = s2 * nSkew
        out[6] = (m.g + lens * out[0] / (1 + mx * lens)) * nTiltX
        out[7] = (m.h + lens * out[1] / (1 + my * lens)) * nTiltY
        return out
    }

    /// The move made by these strengths.
    func move(_ p: StabVec) -> Mat3 { matrix(p).exp }

    /// The strengths of a move.
    func strengths(ofMove m: Mat3) -> StabVec { strengths(m.log) }

    /// How the point x, y moves by way number `j` at strength 1 (a small move).
    func field(_ j: Int, _ x: Double, _ y: Double) -> (x: Double, y: Double) {
        switch j {
        case 0:
            let g = lens / (1 + mx * lens)
            return (1 - g * (mx - x * x), g * x * y)
        case 1:
            let g = lens / (1 + my * lens)
            return (g * x * y, 1 - g * (my - y * y))
        case 2: return (-y / nTurn, x / nTurn)
        case 3: return (x / nTurn, y / nTurn)
        case 4: return ((1 - k) * x / nSkew, (-1 - k) * y / nSkew)
        case 5: return ((1 + k) * y / nSkew, (1 - k) * x / nSkew)
        case 6: return ((mx - x * x) / nTiltX, -x * y / nTiltX)
        default: return (-x * y / nTiltY, (my - y * y) / nTiltY)
        }
    }

    /// The point moved by strengths `p` (first order, small moves).
    func shift(_ p: StabVec, _ x: Double, _ y: Double) -> (x: Double, y: Double) {
        var sx = 0.0, sy = 0.0
        for j in 0..<Self.count where p[j] != 0 {
            let f = field(j, x, y)
            sx += p[j] * f.x
            sy += p[j] * f.y
        }
        return (sx, sy)
    }

}

/// What reading a picture out line by line does to it while it moves, as far as one move for the whole picture can
/// tell: the eight strengths it adds for each strength of speed and of bend.
struct StabReadout {
    let basis: StabBasis
    let rx: Double, ry: Double
    private var bySpeed: [StabVec] = [], byBend: [StabVec] = []

    /// A place at x, y (picture heights from the middle) is read `rx` x + `ry` y seconds after the middle.
    init(_ basis: StabBasis, rx: Double, ry: Double) {
        self.basis = basis
        self.rx = rx
        self.ry = ry
        let n = 12, A = basis.aspect
        for way in 0..<4 {
            var s = StabVec(), b = StabVec()
            for iy in 0..<n {
                for ix in 0..<n {
                    let x = ((Double(ix) + 0.5) / Double(n) - 0.5) * A, y = (Double(iy) + 0.5) / Double(n) - 0.5
                    let f = basis.field(way, x, y), late = rx * x + ry * y
                    for j in 0..<StabBasis.count {
                        let g = basis.field(j, x, y)
                        let same = f.x * g.x + f.y * g.y
                        s[j] += late * same
                        b[j] += late * late / 2 * same
                    }
                }
            }
            bySpeed.append(s.times(1 / Double(n * n)))
            byBend.append(b.times(1 / Double(n * n)))
        }
    }

    func adds(speed: StabVec, bend: StabVec) -> StabVec {
        var out = StabVec()
        for j in 0..<4 { out = out.plus(bySpeed[j].times(speed[j])).plus(byBend[j].times(bend[j])) }
        return out
    }
}

/// Eight numbers without an array behind them (the solver and the per-frame curves make a lot of them).
struct StabVec: Hashable, Sendable {
    var v: (Double, Double, Double, Double, Double, Double, Double, Double) = (0, 0, 0, 0, 0, 0, 0, 0)

    init() {}

    init(_ a: [Double]) { for j in 0..<min(8, a.count) { self[j] = a[j] } }

    @inline(__always) subscript(_ j: Int) -> Double {
        get { withUnsafeBytes(of: v) { $0.load(fromByteOffset: j * 8, as: Double.self) } }
        set { withUnsafeMutableBytes(of: &v) { $0.storeBytes(of: newValue, toByteOffset: j * 8, as: Double.self) } }
    }

    static func == (l: StabVec, r: StabVec) -> Bool { l.array == r.array }

    func hash(into h: inout Hasher) { for j in 0..<8 { h.combine(self[j]) } }

    var array: [Double] { (0..<8).map { self[$0] } }

    func plus(_ r: StabVec) -> StabVec { var o = self; for j in 0..<8 { o[j] += r[j] }; return o }
    func minus(_ r: StabVec) -> StabVec { var o = self; for j in 0..<8 { o[j] -= r[j] }; return o }
    func times(_ s: Double) -> StabVec { var o = self; for j in 0..<8 { o[j] *= s }; return o }

    /// Only the first `d` ways.
    func first(_ d: Int) -> StabVec { var o = self; for j in d..<max(d, 8) { o[j] = 0 }; return o }

    /// Average move of the picture's points, in picture heights.
    var size: Double { array.reduce(0) { $0 + $1 * $1 }.squareRoot() }
}
