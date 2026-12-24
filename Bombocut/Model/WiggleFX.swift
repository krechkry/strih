import Foundation

/// Wiggle (iOS 1.5.2 37, Krystof 2026-12-22: "displacement driven by a noise map that sets the image in motion, a
/// layer of imperfection"): every pixel is moved a little by a smooth noise that changes over time, like a hand
/// drawn picture that boils. The whole picture moves, its alpha too: on a GIF, a cut-out or a text the edge wobbles
/// out into the see-through part (`WiggleRenderer`).
///
/// Two sliders, 0...1: Amount (how far, a part of the picture's short side, so it looks the same at any resolution)
/// and Size (from a fine shimmer to big waves). Hold frames (iOS 1.5.2 45): one shape stands for that many frames,
/// then jumps to a new one, like stop motion (`HoldFrames`). At 0 it flows smoothly as it did at first, and only
/// then Speed (0...1, 0: a still warp) means something.
struct WiggleFX: Codable, Hashable {
    var extra = Extra()
    var amount = 0.3              // how far the pixels move
    var size = 0.4                // how big the waves of the noise are
    var speed = 0.35              // how fast the smooth noise changes (0: it holds still)
    var hold = HoldFrames.usual   // how many frames one shape stands (0: it flows smoothly)

    init(amount: Double = 0.3, size: Double = 0.4, speed: Double = 0.35, hold: Int = HoldFrames.usual) {
        self.amount = amount; self.size = size; self.speed = speed; self.hold = hold
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let base = WiggleFX()
        amount = (try? c.decodeIfPresent(Double.self, forKey: .amount)) ?? base.amount
        size = (try? c.decodeIfPresent(Double.self, forKey: .size)) ?? base.size
        speed = (try? c.decodeIfPresent(Double.self, forKey: .speed)) ?? base.speed
        // saved before Hold frames was there: it flowed smoothly and still does
        hold = (try? c.decodeIfPresent(Int.self, forKey: .hold)) ?? 0
        extra = try c.decode(Extra.self, forKey: .extra)
    }

    static func unit(_ v: Double) -> Double { v.isFinite ? min(max(v, 0), 1) : 0 }

    /// The farthest a pixel moves, in pixels, on a picture whose short side is `short`: up to 8 % of it (about 86 px
    /// on a 1080 picture), gentle at the bottom of the slider. Most pixels move about a quarter of it.
    func reach(short: Double) -> Double {
        let a = Self.unit(amount)
        guard a > 0.001, short.isFinite, short > 0 else { return 0 }
        return short * 0.08 * pow(a, 1.5)
    }

    /// The length of one wave of the noise, in pixels: 1.5 % of the short side (a fine shimmer) up to 60 % (big
    /// slow waves), even steps on the slider.
    func wavelength(short: Double) -> Double {
        guard short.isFinite, short > 0 else { return 1 }
        return max(short * 0.015 * pow(40, Self.unit(size)), 1)
    }

    /// It flows smoothly instead of jumping from shape to shape.
    var isSmooth: Bool { hold <= 0 }

    /// How many times a second the smooth noise turns into a new one (0: a still warp, up to 6).
    var rate: Double { 6 * pow(Self.unit(speed), 1.6) }

    /// Where the noise is in time at `local` seconds into the clip or layer. Held shapes sit on whole steps of the
    /// noise, where nothing of the shape before is left. `steps`, `lead`: see `HoldFrames.index`.
    func phase(at local: Double, steps: FrameSteps? = nil, lead: Double = 0) -> Float {
        isSmooth ? WiggleNoise.phase(local, rate: rate)
            : WiggleNoise.phase(Double(HoldFrames.index(local, hold: hold, steps: steps, lead: lead)), rate: 1)
    }

    /// The settings used last, for a new Wiggle (nil: none yet). Ones kept from before Hold frames was there get
    /// the usual hold: a new Wiggle is stop motion until somebody sets it to flow.
    static var last: WiggleFX? {
        guard var w = FXMemory.load(WiggleFX.self, .wiggle) else { return nil }
        if !FXMemory.has("hold", .wiggle) { w.hold = HoldFrames.usual }
        return w
    }

    /// Each clip or layer wiggles its own way (the name of the clip or layer, `key`), the same in the preview and
    /// the export: a fixed hash (FNV-1a), never Swift's `hashValue`, which changes every launch.
    static func seed(_ key: String) -> Int {
        var h: UInt32 = 2_166_136_261
        for b in key.utf8 { h = (h ^ UInt32(b)) &* 16_777_619 }
        return Int(h % 251)
    }
}

/// The noise that moves the picture (the same math as the Core Image kernel in `WiggleRenderer`, in Float like
/// the GPU, so the tests can check the picture against it): two octaves of smooth 3D value noise over (x, y, time),
/// one for the sideways move and one for the up and down move.
enum WiggleNoise {
    /// The time axis repeats after this many noise steps, so the numbers stay small in a long video (the repeat is
    /// seamless, see `hash`).
    static let period: Float = 1024

    /// Where the noise is in time: `t` seconds at `rate` steps a second, kept under `period`.
    static func phase(_ t: Double, rate: Double) -> Float {
        guard t.isFinite, rate.isFinite, rate > 0 else { return 0 }
        let z = (t * rate).truncatingRemainder(dividingBy: Double(period))
        return Float(z < 0 ? z + Double(period) : z)
    }

    private static func fract(_ x: Float) -> Float { x - x.rounded(.down) }

    /// A random number 0...1 for one corner of the noise grid. The seed moves the grid (13 and 7 cells a step), the
    /// time corner is taken modulo `period`.
    static func hash(_ x: Float, _ y: Float, _ z: Float, seed: Float) -> Float {
        var p = (x + seed * 13, y + seed * 7, z - period * (z / period).rounded(.down))
        p = (fract(p.0 * 0.1031), fract(p.1 * 0.1031), fract(p.2 * 0.1031))
        let d = p.0 * (p.2 + 31.32) + p.1 * (p.1 + 31.32) + p.2 * (p.0 + 31.32)
        p = (p.0 + d, p.1 + d, p.2 + d)
        return fract((p.0 + p.1) * p.2)
    }

    /// Smooth value noise 0...1 at (x, y, z) in grid cells.
    static func value(_ x: Float, _ y: Float, _ z: Float, seed: Float) -> Float {
        let ix = x.rounded(.down), iy = y.rounded(.down), iz = z.rounded(.down)
        let fx = x - ix, fy = y - iy, fz = z - iz
        func s(_ f: Float) -> Float { f * f * f * (f * (f * 6 - 15) + 10) }
        let ux = s(fx), uy = s(fy), uz = s(fz)
        func mix(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }
        func layer(_ k: Float) -> Float {
            let a = hash(ix, iy, iz + k, seed: seed), b = hash(ix + 1, iy, iz + k, seed: seed)
            let c = hash(ix, iy + 1, iz + k, seed: seed), d = hash(ix + 1, iy + 1, iz + k, seed: seed)
            return mix(mix(a, b, ux), mix(c, d, ux), uy)
        }
        return mix(layer(0), layer(1), uz)
    }

    /// The move at (x, y, z) in grid cells: -1...1 sideways and up, two octaves (the second twice as fine and fast,
    /// half as strong). The up and down move is the same noise further on in time (337 steps, odd, so its twice as
    /// fast second octave is not the sideways one either). The time axis repeats seamlessly: `period` steps, and the
    /// second octave's twice as fast time still lands on whole periods.
    static func offset(_ x: Float, _ y: Float, _ z: Float, seed: Int) -> (dx: Float, dy: Float) {
        let s = Float(seed)
        func two(_ zz: Float) -> Float {
            let a = value(x, y, zz, seed: s) * 2 - 1
            let b = value(x * 2.03 + 5.2, y * 2.03 + 1.3, zz * 2, seed: s) * 2 - 1
            return (a + 0.5 * b) / 1.5
        }
        return (two(z), two(z + 337))
    }
}
