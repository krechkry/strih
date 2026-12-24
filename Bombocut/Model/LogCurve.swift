import Foundation
import simd

/// The log a picture was recorded in: its curve (scene light to signal) and its colors. The project keeps it on a clip
/// and on a video layer (`log`), so Adjust can count in the light the camera saw (`LogMath`), whatever filter or LUT
/// comes after it.
enum LogCurve: String, Codable, Hashable, CaseIterable {
    case appleLog    // iPhone, Blackmagic Camera: Apple Log, Rec.2020
    case sLog3       // Sony S-Log3, S-Gamut3.Cine
    case sGamut3     // Sony S-Log3, S-Gamut3

    init(_ gamut: SLog3.Gamut) { self = gamut == .cine ? .sLog3 : .sGamut3 }

    /// CIE 1931 xy of its red, green and blue (white D65).
    var primaries: [SIMD2<Double>] {
        switch self {
        case .appleLog: return SLog3.rec2020
        case .sLog3: return SLog3.Gamut.cine.primaries
        case .sGamut3: return SLog3.Gamut.full.primaries
        }
    }

    /// Signal to scene light (0.18 = 18 % grey, 1 = diffuse white). Works past 0...1 too: nothing is cut.
    func light(_ y: Double) -> Double {
        guard self == .appleLog else { return SLog3.light(y) }
        if y >= Self.appleBend { return pow(2, (y - 0.69336945) / 0.08550479) - 0.00964052 }
        return (max(y, 0) / 47.28711236).squareRoot() - 0.05641088
    }

    /// Scene light to the signal.
    func signal(_ x: Double) -> Double { self == .appleLog ? SLog3.appleLog(x) : SLog3.signal(x) }

    /// The Apple Log signal where its curve turns from the square root near black to the logarithm (light 0.01).
    static let appleBend = 47.28711236 * (0.01 + 0.05641088) * (0.01 + 0.05641088)

    /// No light, 18 % grey: their signals. The brightest signal is 1.
    var black: Double { signal(0) }
    var grey: Double { signal(0.18) }

    /// The log a picture is in for Adjust: the LOG filter on it says it (it was picked for that log), otherwise what
    /// the file says. nil: an ordinary picture.
    static func of(_ filter: LookFilter?, file: LogCurve?) -> LogCurve? {
        filter.flatMap { FilterLibrary.logCurves[$0.id] } ?? file
    }
}

extension Effects {
    /// How the light and color part is counted on log footage. 1: before iOS 1.6, on the log signal itself like on any
    /// picture. 2: in the light of the scene and over the whole range of the log (`LogMath`). Ordinary footage is
    /// counted the same way in both.
    static let newestMath = 2

    /// Adjust set in a version before 1.6: the clip keeps looking as it did.
    var countsOldWay: Bool { math < 2 && hasColor }

    /// One way of counting for everything on a clip (its fixed look and all its keyframes): the old one as soon as one
    /// of them was set in an older version, so nothing jumps between two keyframes. Nothing set at all: the newest.
    static func settle(_ fixed: inout Effects, _ keys: inout [Keyframe]) {
        let old = fixed.countsOldWay || keys.contains { $0.look.effects.countsOldWay }
        func set(_ e: inout Effects) {
            let m = old ? 1 : max(e.math, newestMath)
            if e.math != m { e.math = m }
        }
        set(&fixed)
        for i in keys.indices { set(&keys[i].look.effects) }
    }
}

extension Effects {
    /// Adjust on log footage in its two halves. `before`: on the log, ahead of the filter or LUT that turns it into
    /// normal colors (`LogMath`). `after`: on the finished colors, counted like on ordinary footage: Saturation and HSL.
    /// There a color is what you see. In the log everything is near grey, so HSL has nothing to pick from, and strong
    /// saturation takes a channel under black before the LUT, which then breaks a blue screen or a red car.
    /// `converted` false (no filter that converts): the picture stays in the log, all of it goes on that.
    func halves(converted: Bool) -> (before: Effects, after: Effects) {
        guard converted else { return (self, Effects()) }
        var before = self, after = Effects()
        after.saturation = saturation
        after.hslHue = hslHue
        after.hslSat = hslSat
        after.hslLum = hslLum
        before.saturation = 0
        before.hslHue = Self.flatHSL
        before.hslSat = Self.flatHSL
        before.hslLum = Self.flatHSL
        return (before, after)
    }
}

extension Project {
    /// The log a Stack's picture is in, for the Stack's own Adjust: the one all its clips were shot in, as long as none of
    /// them has a filter (then it is a finished picture already). A LOG filter on the Stack itself says it too.
    func log(of s: ClipStack) -> LogCurve? {
        let ids = Set(s.clipIDs)
        let inside = clips.filter { ids.contains($0.id) }
        guard let first = inside.first?.log, inside.allSatisfy({ $0.log == first && $0.filter == nil }) else { return nil }
        return first
    }

    /// After every edit: each clip, layer and Stack counts its Adjust one way (see `Effects.settle`). A clip whose
    /// Adjust was reset to nothing starts again with the newest one.
    mutating func settleLooks() {
        for i in clips.indices { clips[i].settleLook() }
        for i in stacks.indices { stacks[i].settleLook() }
        for i in overlays.indices { overlays[i].settleLook() }
    }
}

extension Clip {
    mutating func settleLook() { Effects.settle(&effects, &keyframes) }
}

extension ClipStack {
    mutating func settleLook() { Effects.settle(&effects, &keyframes) }
}

extension Overlay {
    mutating func settleLook() {
        // (a whole clip in a layer: the layer shows the clip's own Adjust, both count the same way)
        if let c = clip?.clip, effects.isSame(as: (c.keyframes.first?.look ?? c.staticLook).effects) {
            var c = c
            c.settleLook()
            clip?.clip = c
            effects = (c.keyframes.first?.look ?? c.staticLook).effects
            return
        }
        var none: [Keyframe] = []
        Effects.settle(&effects, &none)
    }
}

/// Adjust on log footage (iOS 1.6): what the sliders do to a pixel of the log picture, before the filter or LUT that
/// turns it into normal colors. Written down here once, in plain numbers; the GPU does the same (`LogGrade`), the tests
/// hold the two together and Android ports this one.
///
/// In order:
/// 1. Exposure, Temp, Tint: in the light of the scene. The log is decoded, the light multiplied (+1 EV = twice the
///    light, one stop on the lens; the white balance as a change of the light's color in the camera's own colors) and
///    encoded again. A bright sky pulled down by a stop shows what the camera recorded there.
/// 2. Contrast around 18 % grey, on the log signal. Saturation around the brightness, only when no filter converts the
///    picture (see 4).
/// 3. Shadows, Highlights and the tone curves: the same shapes as on ordinary footage, laid over the whole range of the
///    log. Black is the left end, 18 % grey the place it has in a finished picture, the brightest thing the camera
///    could record (after Exposure and Contrast) the right end.
/// 4. After the filter or LUT that converts the log: Saturation and HSL, on the finished colors like on ordinary footage
///    (`Effects.halves`).
/// Nothing is cut in between: what goes over the top or under black comes back when a later slider brings it back.
struct LogMath {
    typealias RGB = SIMD3<Double>

    let curve: LogCurve
    /// Exposure and white balance: scene light in the camera's colors, times this.
    let light: simd_double3x3
    let usesLight: Bool
    let contrast: Double
    let saturation: Double
    /// The range Shadows, Highlights and the curves are laid over: the signals of black and of the brightest thing.
    let bottom: Double
    let top: Double
    /// Bends that range so 18 % grey sits at `greyAt`.
    let bend: Double
    let effects: Effects

    /// Where 18 % grey is in a finished Rec.709 picture (0...1): Shadows and Highlights are made around it.
    static let greyAt = 0.46
    /// Rec. 709 luma, the weights Saturation has on ordinary footage.
    static let luma = RGB(0.2125, 0.7154, 0.0721)

    init(_ e: Effects, _ curve: LogCurve) {
        self.curve = curve
        effects = e
        let gain: Double = pow(2, e.exposure * 2)
        usesLight = e.exposure != 0 || e.temperature != 0 || e.tint != 0
        light = Self.whiteBalance(e, curve) * gain
        let k: Double = 1 + e.contrast * 0.5
        contrast = k
        saturation = 1 + e.saturation
        let grey: Double = curve.grey, black: Double = curve.black
        // the brightest thing the camera could record moves with Exposure and Contrast, so does black with Contrast
        let peak: Double = curve.signal(curve.light(1) * gain)
        let high: Double = grey + (peak - grey) * k
        let low: Double = grey + (black - grey) * k
        top = max(1, high)
        bottom = min(black, low)
        bend = log(Self.greyAt) / log((grey - bottom) / (top - bottom))
    }

    /// The finished signal, before HSL and the filter.
    func value(_ c: RGB) -> RGB { tone(plain(c)) }

    /// Steps 1 and 2.
    func plain(_ c: RGB) -> RGB {
        var c = c
        if usesLight {
            let l = RGB(curve.light(c.x), curve.light(c.y), curve.light(c.z))
            let m: RGB = light * l
            c = RGB(curve.signal(m.x), curve.signal(m.y), curve.signal(m.z))
        }
        let y: Double = simd_dot(c, Self.luma)
        let grey: Double = curve.grey
        func one(_ v: Double) -> Double {
            let s: Double = y + (v - y) * saturation
            return grey + (s - grey) * contrast
        }
        return RGB(one(c.x), one(c.y), one(c.z))
    }

    // MARK: Shadows, Highlights, curves

    var hasTone: Bool { effects.shadows != 0 || effects.highlights != 0 || effects.hasCurves }

    /// Step 3.
    func tone(_ c: RGB) -> RGB {
        guard hasTone else { return c }
        return RGB(tone(c.x, effects.curveR), tone(c.y, effects.curveG), tone(c.z, effects.curveB))
    }

    /// One channel's signal through Shadows, Highlights, the curve of all channels and its own one.
    func tone(_ y: Double, _ own: [Double]) -> Double {
        let span: Double = top - bottom
        var t: Double = (y - bottom) / span
        let back: Double = 1 / bend
        if effects.shadows != 0 {
            let k: Double = Self.strength(effects.shadows)
            let u: Double = t > 0 ? pow(min(t, 1), bend) : 0
            t *= pow(1 + k * Self.fourth(1 - u), back)
        }
        if effects.highlights != 0, t > 0 {
            // the same curve turned around: it works from the bright end down
            let k: Double = Self.strength(-effects.highlights)
            let u: Double = pow(t, bend)
            let v: Double = 1 - (1 - u) * (1 + k * Self.fourth(min(u, 1)))
            t = pow(max(v, 0), back)
        }
        if effects.hasCurves {
            var u: Double = t < 0 ? -pow(-t, bend) : pow(t, bend)
            if effects.curve != Effects.flatCurve { u = Self.curve(effects.curve, u) }
            if own != Effects.flatCurve { u = Self.curve(own, u) }
            t = u < 0 ? -pow(-u, back) : pow(u, back)
        }
        return bottom + t * span
    }

    /// `ToneLift`'s: lifting is up to 3.4 times the deepest tones, darkening keeps a tenth of them.
    static func strength(_ amount: Double) -> Double {
        let a = min(max(amount, -1), 1)
        return a > 0 ? 2.4 * a : 0.9 * a
    }

    private static func fourth(_ x: Double) -> Double { let s = x * x; return s * s }

    /// A tone curve that goes on past its ends, so what is over the top or under black isn't cut there.
    static func curve(_ c: [Double], _ u: Double) -> Double {
        if u < 0 { return ToneCurve.value(c, 0) + u }
        if u > 1 { return ToneCurve.value(c, 1) + (u - 1) }
        return ToneCurve.value(c, u)
    }

    // MARK: White balance

    /// Temp and Tint as a matrix on scene light in the camera's colors. Temp under zero: the scene was lit by a lamp of
    /// down to 3500 K, show it as if by 6500 K (cooler). Over zero the same step the other way (warmer), so +1 takes
    /// back exactly what -1 did: a bulb or a daylight setting on the wrong scene is about one whole slider. The tint
    /// moves the light off the line of lamp colors, to green or to magenta.
    static func whiteBalance(_ e: Effects, _ curve: LogCurve) -> simd_double3x3 {
        guard e.temperature != 0 || e.tint != 0 else { return matrix_identity_double3x3 }
        let toXYZ = SLog3.toXYZ(curve.primaries)
        let from: RGB = bradford * white(6500 + min(e.temperature, 0) * 3000, e.tint * 60)
        let to: RGB = bradford * white(6500 - max(e.temperature, 0) * 3000, 0)
        let scale = simd_double3x3(diagonal: to / from)
        let adapt: simd_double3x3 = bradford.inverse * scale * bradford
        return toXYZ.inverse * adapt * toXYZ
    }

    /// The white of a light at `kelvin` (CIE XYZ, Y = 1): the line of lamp colors (Kim et al.), moved off it by the tint
    /// (how far one step of Core Image's tint goes, measured in shared/parity/colors.json; Android counts it like this).
    static func white(_ kelvin: Double, _ tint: Double) -> RGB {
        let t = min(max(kelvin, 1667), 25000)
        let t2: Double = t * t, t3: Double = t2 * t
        let x: Double
        if t <= 4000 {
            let a: Double = -0.2661239e9 / t3 - 0.2343589e6 / t2
            x = a + 0.8776956e3 / t + 0.179910
        } else {
            let a: Double = -3.0258469e9 / t3 + 2.1070379e6 / t2
            x = a + 0.2226347e3 / t + 0.240390
        }
        let k: [Double]
        if t <= 2222 { k = [-1.1063814, -1.34811020, 2.18555832, -0.20219683] }
        else if t <= 4000 { k = [-0.9549476, -1.37418593, 2.09137015, -0.16748867] }
        else { k = [3.0817580, -5.87338670, 3.75112997, -0.37001483] }
        let y: Double = ((k[0] * x + k[1]) * x + k[2]) * x + k[3]
        let d: Double = -2 * x + 12 * y + 3
        let u: Double = 4 * x / d - 0.000265 * tint
        let v: Double = 6 * y / d + 0.000195 * tint
        let q: Double = 2 * u - 8 * v + 4
        let xx: Double = 3 * u / q, yy: Double = 2 * v / q
        return RGB(xx / yy, 1, (1 - xx - yy) / yy)
    }

    private static let bradford = simd_double3x3(rows: [
        RGB(0.8951, 0.2664, -0.1614), RGB(-0.7502, 1.7135, 0.0367), RGB(0.0389, -0.0685, 1.0296),
    ])
}
