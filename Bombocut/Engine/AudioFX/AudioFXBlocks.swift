import Foundation

// The small parts the audio effects are made of: filters, reading between samples, noise, a Fourier transform and
// a room. Foundation only.

/// One second-order filter (the RBJ cookbook shapes).
struct Biquad {
    var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
    private var z1 = 0.0, z2 = 0.0

    init() {}

    private init(_ b0: Double, _ b1: Double, _ b2: Double, _ a0: Double, _ a1: Double, _ a2: Double) {
        self.b0 = b0 / a0; self.b1 = b1 / a0; self.b2 = b2 / a0; self.a1 = a1 / a0; self.a2 = a2 / a0
    }

    @inline(__always) mutating func run(_ x: Double) -> Double {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }

    private static func angle(_ hz: Double, _ rate: Double) -> Double { 2 * .pi * min(max(hz, 5), rate * 0.49) / rate }

    static func low(_ hz: Double, q: Double = 0.7071, rate: Double) -> Biquad {
        let w = angle(hz, rate), c = cos(w), al = sin(w) / (2 * q)
        return Biquad((1 - c) / 2, 1 - c, (1 - c) / 2, 1 + al, -2 * c, 1 - al)
    }

    static func high(_ hz: Double, q: Double = 0.7071, rate: Double) -> Biquad {
        let w = angle(hz, rate), c = cos(w), al = sin(w) / (2 * q)
        return Biquad((1 + c) / 2, -(1 + c), (1 + c) / 2, 1 + al, -2 * c, 1 - al)
    }

    static func peak(_ hz: Double, db: Double, q: Double, rate: Double) -> Biquad {
        let w = angle(hz, rate), c = cos(w), al = sin(w) / (2 * q), g = pow(10, db / 40)
        return Biquad(1 + al * g, -2 * c, 1 - al * g, 1 + al / g, -2 * c, 1 - al / g)
    }

    static func lowShelf(_ hz: Double, db: Double, rate: Double) -> Biquad {
        let w = angle(hz, rate), c = cos(w), g = pow(10, db / 40), s = sin(w) / 2 * 2.0.squareRoot() * 2 * g.squareRoot()
        return Biquad(g * ((g + 1) - (g - 1) * c + s), 2 * g * ((g - 1) - (g + 1) * c), g * ((g + 1) - (g - 1) * c - s),
                      (g + 1) + (g - 1) * c + s, -2 * ((g - 1) + (g + 1) * c), (g + 1) + (g - 1) * c - s)
    }

    static func highShelf(_ hz: Double, db: Double, rate: Double) -> Biquad {
        let w = angle(hz, rate), c = cos(w), g = pow(10, db / 40), s = sin(w) / 2 * 2.0.squareRoot() * 2 * g.squareRoot()
        return Biquad(g * ((g + 1) + (g - 1) * c + s), -2 * g * ((g - 1) + (g + 1) * c), g * ((g + 1) + (g - 1) * c - s),
                      (g + 1) - (g - 1) * c + s, 2 * ((g - 1) - (g + 1) * c), (g + 1) - (g - 1) * c - s)
    }
}

/// Filters one after another on one side of a sound.
struct FilterBank {
    private var f: [Biquad]
    init(_ f: [Biquad]) { self.f = f }

    /// A steep cut (24 dB an octave) under `lo` and over `hi`, with these shapes between them.
    static func band(_ lo: Double, _ hi: Double, _ extra: [Biquad] = [], rate: Double) -> FilterBank {
        FilterBank([.high(lo, q: 0.541, rate: rate), .high(lo, q: 1.307, rate: rate)] + extra
                   + [.low(hi, q: 0.541, rate: rate), .low(hi, q: 1.307, rate: rate)])
    }

    @inline(__always) mutating func run(_ x: Double) -> Double {
        var y = x
        for i in f.indices { y = f[i].run(y) }
        return y
    }

    static func apply(_ f: [Biquad], to x: inout [Float]) {
        for var q in f {
            x.withUnsafeMutableBufferPointer { p in
                for i in p.indices { p[i] = Float(q.run(Double(p[i]))) }
            }
        }
    }
}

enum FXMath {
    /// `a` to `b` in equal steps for the ear (frequencies, times).
    @inline(__always) static func glide(_ a: Double, _ b: Double, _ t: Double) -> Double { a * pow(b / a, t) }
    @inline(__always) static func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
    @inline(__always) static func gain(_ db: Double) -> Double { pow(10, db / 20) }

    /// The sound between its samples (4 points). Silence outside.
    @inline(__always) static func read(_ x: UnsafeBufferPointer<Float>, _ at: Double) -> Double {
        let f = at.rounded(.down)
        let i = Int(f)
        guard i >= -2, i <= x.count + 1 else { return 0 }
        let t = at - f
        @inline(__always) func v(_ k: Int) -> Double { k >= 0 && k < x.count ? Double(x[k]) : 0 }
        let p0 = v(i - 1), p1 = v(i), p2 = v(i + 1), p3 = v(i + 2)
        let c1 = 0.5 * (p2 - p0), c2 = p0 - 2.5 * p1 + 2 * p2 - 0.5 * p3, c3 = 0.5 * (p3 - p0) + 1.5 * (p1 - p2)
        return ((c3 * t + c2) * t + c1) * t + p1
    }

    /// The middle of both sides.
    static func mono(_ s: FXSound) -> [Float] {
        if s.same { return s.l }
        var m = [Float](repeating: 0, count: s.count)
        for i in 0..<s.count { m[i] = 0.5 * (s.l[i] + s.r[i]) }
        return m
    }
}

/// Noise that is the same every time (the preview and the export must match).
struct FXNoise {
    private var s: UInt32
    init(_ seed: UInt32) { s = seed | 1 }

    /// -1 to 1.
    @inline(__always) mutating func next() -> Double {
        s ^= s << 13; s ^= s >> 17; s ^= s << 5
        return Double(Int32(bitPattern: s)) / Double(Int32.max)
    }

    /// One value for a place: the same place always gets the same one (0 to 1).
    static func at(_ place: Int, _ salt: UInt32) -> Double {
        var h = UInt32(truncatingIfNeeded: place) &* 0x9E37_79B1 ^ salt
        h ^= h >> 15; h = h &* 0x85EB_CA77
        h ^= h >> 13; h = h &* 0xC2B2_AE3D
        h ^= h >> 16
        return Double(h) / Double(UInt32.max)
    }
}

/// How loud a sound is moment by moment (fast up, slow down).
struct Follower {
    private let up: Double, down: Double
    private(set) var level = 0.0
    init(up: Double, down: Double, rate: Double) {
        self.up = 1 - exp(-1 / (rate * up)); self.down = 1 - exp(-1 / (rate * down))
    }

    @inline(__always) mutating func run(_ x: Double) -> Double {
        let v = abs(x)
        level += (v - level) * (v > level ? up : down)
        return level
    }
}

/// A Fourier transform (radix 2, in place).
struct FXFourier {
    let size: Int
    private let cosT: [Double], sinT: [Double], swap: [Int]

    init(_ size: Int) {
        self.size = size
        cosT = (0..<(size / 2)).map { cos(2 * .pi * Double($0) / Double(size)) }
        sinT = (0..<(size / 2)).map { sin(2 * .pi * Double($0) / Double(size)) }
        var rev = [Int](repeating: 0, count: size)
        let bits = size.trailingZeroBitCount
        for i in 0..<size {
            var v = i, o = 0
            for _ in 0..<bits { o = o << 1 | v & 1; v >>= 1 }
            rev[i] = o
        }
        swap = rev
    }

    /// Two real sounds go through at once: one as `re`, the other as `im`.
    func run(_ re: inout [Double], _ im: inout [Double], back: Bool = false) {
        re.withUnsafeMutableBufferPointer { re in
            im.withUnsafeMutableBufferPointer { im in
                for i in 0..<size where swap[i] > i {
                    let j = swap[i]
                    let a = re[i], b = im[i]
                    re[i] = re[j]; im[i] = im[j]
                    re[j] = a; im[j] = b
                }
                var len = 2
                while len <= size {
                    let half = len / 2, step = size / len
                    var i = 0
                    while i < size {
                        var k = 0
                        for j in i..<(i + half) {
                            let wr = cosT[k], wi = back ? sinT[k] : -sinT[k]
                            let xr = re[j + half] * wr - im[j + half] * wi
                            let xi = re[j + half] * wi + im[j + half] * wr
                            re[j + half] = re[j] - xr; im[j + half] = im[j] - xi
                            re[j] += xr; im[j] += xi
                            k += step
                        }
                        i += len
                    }
                    len *= 2
                }
            }
        }
    }
}

/// A room: first reflections, then a thick decay from eight delay lines that feed each other (the energy is spread
/// evenly between them), darker the longer it rings.
struct RoomSim {
    /// Seconds until the sound of the room is 60 dB down.
    var seconds: Double
    /// Size of the lines: 1 is a hall.
    var scale: Double
    /// Where the high end starts to die faster.
    var damp: Double
    /// Silence before the room answers.
    var delay: Double
    /// How strong the first reflections are against the decay.
    var early: Double

    nonisolated private static let lines = [0.0297, 0.0371, 0.0411, 0.0437, 0.0479, 0.0533, 0.0599, 0.0671]
    nonisolated private static let diffuse = [0.0047, 0.0036, 0.0127, 0.0093]
    nonisolated private static let taps: [(at: Double, g: Double, side: Double)] = [
        (0.0043, 0.84, -0.6), (0.0215, 0.50, 0.7), (0.0225, 0.49, -0.4), (0.0268, 0.38, 0.3),
        (0.0270, 0.38, -0.8), (0.0298, 0.35, 0.8), (0.0458, 0.27, -0.2), (0.0485, 0.26, 0.5),
    ]

    /// Only the room's sound (without the sound that made it), as long as `x`.
    func answer(to x: [Float], rate: Double) -> (l: [Float], r: [Float]) {
        let n = x.count
        var outL = [Float](repeating: 0, count: n), outR = outL
        guard n > 0 else { return (outL, outR) }
        var lens = Self.lines.map { max(8, Int($0 * scale * rate)) }
        for i in lens.indices { lens[i] |= 1 }
        let gains = lens.map { pow(10, -3 * Double($0) / rate / seconds) }
        let base = { () -> [Int] in var o = 0; return lens.map { l in defer { o += l }; return o } }()
        var ring = [Double](repeating: 0, count: lens.reduce(0, +))
        var pos = [Int](repeating: 0, count: 8), lp = [Double](repeating: 0, count: 8)
        let dampA = 1 - exp(-2 * .pi * damp / rate)
        let dLens = Self.diffuse.map { max(4, Int($0 * min(scale, 1.4) * rate)) | 1 }
        var dBuf = dLens.map { [Double](repeating: 0, count: $0) }
        var dPos = [Int](repeating: 0, count: 4)
        let wait = Int(delay * rate)
        let tapAt = Self.taps.map { wait + Int($0.at * scale * rate) }
        let tapL = Self.taps.map { $0.g * early * (1 - $0.side) / 1.4 }
        let tapR = Self.taps.map { $0.g * early * (1 + $0.side) / 1.4 }
        // no rumble into the room
        var hp = Biquad.high(110, rate: rate)
        let input: [Float] = x.map { Float(hp.run(Double($0))) }
        input.withUnsafeBufferPointer { inp in
        ring.withUnsafeMutableBufferPointer { ring in
        lp.withUnsafeMutableBufferPointer { lp in
            var v = (0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0)
            for i in 0..<n {
                var d = i >= wait ? Double(inp[i - wait]) : 0
                for k in 0..<4 {
                    let p = dPos[k]
                    let old = dBuf[k][p]
                    let g = k < 2 ? 0.75 : 0.625
                    let y = old - g * d
                    dBuf[k][p] = d + g * y
                    d = y
                    dPos[k] = p + 1 == dLens[k] ? 0 : p + 1
                }
                withUnsafeMutableBytes(of: &v) { raw in
                    let v = raw.bindMemory(to: Double.self)
                    for k in 0..<8 {
                        let o = ring[base[k] + pos[k]]
                        lp[k] += (o - lp[k]) * dampA
                        // the low end keeps its time, the high end goes sooner
                        v[k] = (0.25 * o + 0.75 * lp[k]) * gains[k]
                    }
                    let left = v[0] - v[2] + v[4] - v[6] + 0.5 * (v[1] - v[5])
                    let right = v[1] - v[3] + v[5] - v[7] + 0.5 * (v[2] - v[6])
                    var el = 0.0, er = 0.0
                    for t in 0..<8 where i >= tapAt[t] {
                        let e = Double(inp[i - tapAt[t]])
                        el += e * tapL[t]; er += e * tapR[t]
                    }
                    outL[i] = Float(0.5 * left + el)
                    outR[i] = Float(0.5 * right + er)
                    // spread evenly (Hadamard)
                    var h = 1
                    while h < 8 {
                        var j = 0
                        while j < 8 {
                            for k in j..<(j + h) {
                                let a = v[k], b = v[k + h]
                                v[k] = a + b; v[k + h] = a - b
                            }
                            j += 2 * h
                        }
                        h *= 2
                    }
                    for k in 0..<8 {
                        let feed = (k & 1 == 0 ? d : -d) * 0.5
                        ring[base[k] + pos[k]] = v[k] * 0.353_553_390_593 + feed + 1e-20
                        pos[k] = pos[k] + 1 == lens[k] ? 0 : pos[k] + 1
                    }
                }
            }
        }}}
        return (outL, outR)
    }
}
