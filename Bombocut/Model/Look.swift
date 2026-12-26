import Foundation
import CoreGraphics

/// Color + finishing effects for a clip. Every field is keyframable.
struct Effects: Codable, Hashable {
    var extra = Extra()
    var exposure = 0.0      // -1...1  (±2 EV)
    var contrast = 0.0      // -1...1
    var saturation = 0.0    // -1...1
    var temperature = 0.0   // -1...1  cool ... warm
    var tint = 0.0          // -1...1  green ... magenta
    var highlights = 0.0    // -1...1
    var shadows = 0.0       // -1...1
    var vignette = 0.0      //  0...1
    var aberration = 0.0    //  0...1  chromatic aberration
    var grain = 0.0         //  0...1  animated film grain
    var grainSize = 0.4     //  0...1
    var bloom = 0.0         //  0...1  soft glow around bright parts
    var bloomSize = 0.4     //  0...1  how far the glow spreads
    var bloomThreshold = 0.0 // 0...1  how bright a part must be to glow (0: everything glows a little)
    var halation = 0.0      //  0...1  red film glow around highlights
    var halationSize = 0.4  //  0...1  how far it glows (0.4 = the original)
    var halationThreshold = 0.5 // 0...1  how bright a part must be to glow (0.5 = the original)
    var clarity = 0.0       // -1...1  local contrast in the midtones (− = soft, dreamy)
    var texture = 0.0       // -1...1  fine detail (− = smoother skin and surfaces)
    var motionBlur = 0.0    //  old projects only: motion blur now lives on the clip (Clip.motionBlur)
    /// How the light and color part is counted on log footage (see `Effects.newestMath`). In the file only next to
    /// adjustments that count the new way: a project without them, or from before iOS 1.6, reads and writes as it did.
    var math = Effects.newestMath

    /// Tone curves as points (see `ToneCurve`): `curve` acts on all channels, then each channel's own.
    static let flatCurve: [Double] = [0, 0, 1, 1]
    var curve = Effects.flatCurve
    var curveR = Effects.flatCurve
    var curveG = Effects.flatCurve
    var curveB = Effects.flatCurve

    /// HSL per color band (see `HSLBand`): hue shift, saturation and lightness, each -1...1.
    static let flatHSL = [Double](repeating: 0, count: 8)
    var hslHue = Effects.flatHSL
    var hslSat = Effects.flatHSL
    var hslLum = Effects.flatHSL

    init() {}

    var hasCurves: Bool {
        curve != Self.flatCurve || curveR != Self.flatCurve || curveG != Self.flatCurve || curveB != Self.flatCurve
    }
    var hasHSL: Bool { hslHue != Self.flatHSL || hslSat != Self.flatHSL || hslLum != Self.flatHSL }

    var hasColor: Bool {
        exposure != 0 || contrast != 0 || saturation != 0 || temperature != 0 || tint != 0 || highlights != 0 || shadows != 0
            || hasCurves || hasHSL
    }
    var hasCanvasFX: Bool { vignette > 0 || aberration > 0 || grain > 0 || bloom > 0 || halation > 0 || clarity != 0 || texture != 0 }

    static func lerp(_ a: Effects, _ b: Effects, _ f: Double) -> Effects {
        func m(_ x: Double, _ y: Double) -> Double { x + (y - x) * f }
        var e = Effects()
        e.exposure = m(a.exposure, b.exposure)
        e.contrast = m(a.contrast, b.contrast)
        e.saturation = m(a.saturation, b.saturation)
        e.temperature = m(a.temperature, b.temperature)
        e.tint = m(a.tint, b.tint)
        e.highlights = m(a.highlights, b.highlights)
        e.shadows = m(a.shadows, b.shadows)
        e.vignette = m(a.vignette, b.vignette)
        e.aberration = m(a.aberration, b.aberration)
        e.grain = m(a.grain, b.grain)
        e.grainSize = m(a.grainSize, b.grainSize)
        e.bloom = m(a.bloom, b.bloom)
        e.bloomSize = m(a.bloomSize, b.bloomSize)
        e.bloomThreshold = m(a.bloomThreshold, b.bloomThreshold)
        e.halation = m(a.halation, b.halation)
        e.halationSize = m(a.halationSize, b.halationSize)
        e.halationThreshold = m(a.halationThreshold, b.halationThreshold)
        e.clarity = m(a.clarity, b.clarity)
        e.texture = m(a.texture, b.texture)
        func ms(_ x: [Double], _ y: [Double]) -> [Double] {
            guard x.count == y.count else { return f < 0.5 ? x : y }
            return zip(x, y).map { m($0, $1) }
        }
        e.curve = ms(a.curve, b.curve)
        e.curveR = ms(a.curveR, b.curveR)
        e.curveG = ms(a.curveG, b.curveG)
        e.curveB = ms(a.curveB, b.curveB)
        e.hslHue = ms(a.hslHue, b.hslHue)
        e.hslSat = ms(a.hslSat, b.hslSat)
        e.hslLum = ms(a.hslLum, b.hslLum)
        e.math = min(a.math, b.math)
        e.extra = f < 0.5 ? a.extra : b.extra
        return e
    }

    enum CodingKeys: String, CodingKey {
        case math
        case extra, exposure, contrast, saturation, temperature, tint, highlights, shadows, vignette, aberration, grain, grainSize
        case motionBlur, bloom, halation, clarity, texture, curve, curveR, curveG, curveB, hslHue, hslSat, hslLum
        case bloomSize, bloomThreshold, halationSize, halationThreshold
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        func v(_ k: CodingKeys, _ def: Double = 0) throws -> Double { try c.decodeIfPresent(Double.self, forKey: k) ?? def }
        exposure = try v(.exposure)
        contrast = try v(.contrast)
        saturation = try v(.saturation)
        temperature = try v(.temperature)
        tint = try v(.tint)
        highlights = try v(.highlights)
        shadows = try v(.shadows)
        vignette = try v(.vignette)
        aberration = try v(.aberration)
        grain = try v(.grain)
        grainSize = try v(.grainSize, 0.4)
        motionBlur = try v(.motionBlur)
        bloom = try v(.bloom)
        bloomSize = try v(.bloomSize, 0.4)
        bloomThreshold = try v(.bloomThreshold)
        halation = try v(.halation)
        halationSize = try v(.halationSize, 0.4)
        halationThreshold = try v(.halationThreshold, 0.5)
        clarity = try v(.clarity)
        texture = try v(.texture)
        func arr(_ k: CodingKeys, _ def: [Double]) -> [Double] {
            guard let a = try? c.decodeIfPresent([Double].self, forKey: k), a.count == def.count else { return def }
            return a
        }
        func curveArr(_ k: CodingKeys) -> [Double] {
            guard let a = try? c.decodeIfPresent([Double].self, forKey: k) else { return Self.flatCurve }
            if a == [0, 0.25, 0.5, 0.75, 1] { return Self.flatCurve }   // the old straight line
            if a.count == 5 { return ToneCurve.upgraded(a) }
            return a.count >= 4 && a.count % 2 == 0 ? a : Self.flatCurve
        }
        curve = curveArr(.curve)
        curveR = curveArr(.curveR)
        curveG = curveArr(.curveG)
        curveB = curveArr(.curveB)
        hslHue = arr(.hslHue, Self.flatHSL)
        hslSat = arr(.hslSat, Self.flatHSL)
        hslLum = arr(.hslLum, Self.flatHSL)
        extra = try c.decode(Extra.self, forKey: .extra)
        // adjustments without the mark were made before iOS 1.6
        let mark = try? c.decodeIfPresent(Int.self, forKey: .math)
        math = hasColor ? max(mark ?? 1, 1) : Self.newestMath
    }

    /// Like the built-in encoding, but `math` only when there is something it counts and it isn't the old way.
    func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode(extra, forKey: .extra)
        if hasColor && math >= 2 { try c.encode(math, forKey: .math) }
        try c.encode(exposure, forKey: .exposure)
        try c.encode(contrast, forKey: .contrast)
        try c.encode(saturation, forKey: .saturation)
        try c.encode(temperature, forKey: .temperature)
        try c.encode(tint, forKey: .tint)
        try c.encode(highlights, forKey: .highlights)
        try c.encode(shadows, forKey: .shadows)
        try c.encode(vignette, forKey: .vignette)
        try c.encode(aberration, forKey: .aberration)
        try c.encode(grain, forKey: .grain)
        try c.encode(grainSize, forKey: .grainSize)
        try c.encode(motionBlur, forKey: .motionBlur)
        try c.encode(bloom, forKey: .bloom)
        try c.encode(bloomSize, forKey: .bloomSize)
        try c.encode(bloomThreshold, forKey: .bloomThreshold)
        try c.encode(halation, forKey: .halation)
        try c.encode(halationSize, forKey: .halationSize)
        try c.encode(halationThreshold, forKey: .halationThreshold)
        try c.encode(clarity, forKey: .clarity)
        try c.encode(texture, forKey: .texture)
        try c.encode(curve, forKey: .curve)
        try c.encode(curveR, forKey: .curveR)
        try c.encode(curveG, forKey: .curveG)
        try c.encode(curveB, forKey: .curveB)
        try c.encode(hslHue, forKey: .hslHue)
        try c.encode(hslSat, forKey: .hslSat)
        try c.encode(hslLum, forKey: .hslLum)
    }
}

/// Everything about how a clip looks at one moment: placement, opacity, effects.
struct Look: Codable, Hashable {
    var extra = Extra()
    var transform = ClipTransform()
    var opacity = 1.0
    var effects = Effects()

    static func lerp(_ a: Look, _ b: Look, _ f: Double) -> Look {
        var l = Look()
        l.transform = ClipTransform.lerp(a.transform, b.transform, f)
        l.opacity = a.opacity + (b.opacity - a.opacity) * f
        l.effects = Effects.lerp(a.effects, b.effects, f)
        l.extra = f < 0.5 ? a.extra : b.extra
        return l
    }
}

/// The Adjust panel's tabs; each one's reset only puts back what that tab shows.
enum LookTab: Int {
    case basic, advanced, effects

    /// Back to neutral: this tab's values only.
    func reset(_ l: inout Look) {
        switch self {
        case .basic:
            for p in LookParam.basic { p.set(&l, p.neutral) }
        case .advanced:
            l.effects.curve = Effects.flatCurve
            l.effects.curveR = Effects.flatCurve
            l.effects.curveG = Effects.flatCurve
            l.effects.curveB = Effects.flatCurve
            l.effects.hslHue = Effects.flatHSL
            l.effects.hslSat = Effects.flatHSL
            l.effects.hslLum = Effects.flatHSL
        case .effects:
            for p in LookParam.effects + LookParam.effects.flatMap(\.subParams) { p.set(&l, p.neutral) }
        }
    }
}

/// How a change speeds up and slows down between two keyframes. "Ease" (smooth) is the usual one.
enum Ease: String, Codable, Hashable, CaseIterable {
    case linear, smooth, quad, bezier

    var title: String {
        switch self {
        case .linear: return "Linear"
        case .smooth: return "Ease"
        case .quad: return "Quad"
        case .bezier: return "Bezier"
        }
    }

    /// Progress 0...1 shaped by the curve: slow at the start (in), at the end (out) or both.
    func apply(_ f: Double, _ dir: EaseDir = .both) -> Double {
        let f = min(max(f, 0), 1)
        switch self {
        case .linear:
            return f
        case .smooth:
            switch dir {
            case .both: return f * f * (3 - 2 * f)
            case .in: return 1 - cos(f * .pi / 2)
            case .out: return sin(f * .pi / 2)
            }
        case .quad:
            switch dir {
            case .both: return f < 0.5 ? 2 * f * f : 1 - pow(-2 * f + 2, 2) / 2
            case .in: return f * f
            case .out: return 1 - (1 - f) * (1 - f)
            }
        case .bezier:
            switch dir {
            case .both: return Self.cubicBezier(f, 0.65, 0, 0.35, 1)
            case .in: return Self.cubicBezier(f, 0.6, 0, 0.9, 0.45)
            case .out: return Self.cubicBezier(f, 0.1, 0.55, 0.4, 1)
            }
        }
    }

    /// CSS-style cubic Bézier from (0, 0) to (1, 1) through control points (x1, y1), (x2, y2): y for a given x.
    static func cubicBezier(_ x: Double, _ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) -> Double {
        func bx(_ t: Double) -> Double { 3 * (1 - t) * (1 - t) * t * x1 + 3 * (1 - t) * t * t * x2 + t * t * t }
        func by(_ t: Double) -> Double { 3 * (1 - t) * (1 - t) * t * y1 + 3 * (1 - t) * t * t * y2 + t * t * t }
        var lo = 0.0, hi = 1.0, t = x
        for _ in 0..<24 {
            t = (lo + hi) / 2
            if bx(t) < x { lo = t } else { hi = t }
        }
        return by(t)
    }
}

/// Where the easing slows the change: at the start, at the end, or both.
enum EaseDir: String, Codable, Hashable, CaseIterable {
    case `in`, out, both
    var title: String {
        switch self {
        case .in: return "In"
        case .out: return "Out"
        case .both: return "Both"
        }
    }
}

struct Keyframe: Codable, Hashable, Identifiable {
    var extra = Extra()
    var id = UUID()
    var t: Double           // source time in seconds, so trims and speed changes keep it on the same frame
    var look: Look
    var ease: Ease = .smooth // easing towards the next keyframe
    var easeDir: EaseDir?    // nil = both
    /// The crop (mask shape) at this keyframe. nil: the clip's fixed crop (keyframes from before crops had keys).
    var crop: CropRect?
}

/// What the compositor needs to know about a clip's appearance.
struct LookState: Hashable {
    var fill: Bool
    var look: Look
    var keyframes: [Keyframe]
    var stab: StabCurve? = nil
    /// The sharpness of its frames is evened out (nil: off).
    var even: EvenSource? = nil
    var track: TrackCurve? = nil
    var mask: SubjectMask? = nil
    var motionBlur = 0.0
    var blurDirection = BlurDirection.both
    var anim = AnimPair()
    var autoZoom: AutoZoom? = nil
    var crop: CropRect? = nil
    var filter: LookFilter? = nil
    /// The log its footage was shot in (nil: ordinary footage).
    var log: LogCurve? = nil
    var key: ChromaKey? = nil
    var spin: SpinPlan? = nil
    /// Anamorphic de-squeeze: the picture is this much wider than its pixels.
    var desqueeze: CGFloat = 1
    /// The clip's video effects (Effects panel), in order.
    var fxs: [ClipFX] = []

    /// The most the clip is ever made bigger by its own scale and keyframes.
    var biggestScale: Double { keyframes.reduce(look.transform.scale) { max($0, $1.look.transform.scale) } }

    func look(atSource s: Double) -> Look {
        guard let first = keyframes.first else { return look }
        if keyframes.count == 1 || s <= first.t { return first.look }
        let last = keyframes[keyframes.count - 1]
        if s >= last.t { return last.look }
        var i = 0
        while i < keyframes.count - 2 && s > keyframes[i + 1].t { i += 1 }
        let a = keyframes[i], b = keyframes[i + 1]
        var f = (s - a.t) / max(b.t - a.t, 1e-9)
        f = min(max(f, 0), 1)
        f = a.ease.apply(f, a.easeDir ?? .both)
        return Look.lerp(a.look, b.look, f)
    }

    /// The crop at a source time: the fixed one, or, once a keyframe has its own crop, the keyframes' crops
    /// (a keyframe without one uses the fixed crop) blended with the same easing as the look.
    func crop(atSource s: Double) -> CropRect? {
        guard keyframes.contains(where: { $0.crop != nil }) else { return crop }
        func value(_ k: Keyframe) -> CropRect { k.crop ?? crop ?? CropRect() }
        let first = keyframes[0], last = keyframes[keyframes.count - 1]
        let out: CropRect
        if keyframes.count == 1 || s <= first.t {
            out = value(first)
        } else if s >= last.t {
            out = value(last)
        } else {
            var i = 0
            while i < keyframes.count - 2 && s > keyframes[i + 1].t { i += 1 }
            let a = keyframes[i], b = keyframes[i + 1]
            var f = (s - a.t) / max(b.t - a.t, 1e-9)
            f = a.ease.apply(min(max(f, 0), 1), a.easeDir ?? .both)
            out = CropRect.lerp(value(a), value(b), f)
        }
        // (a curve with too few points yet still is what the Crop panel shows and adds to, inbox 2026-12-23)
        return out == CropRect() ? nil : out
    }
}

/// The sliders in the Adjust sheet.
enum LookParam: String, CaseIterable, Identifiable {
    case exposure, contrast, saturation, temperature, tint, highlights, shadows
    case vignette, aberration, grain, grainSize, opacity, bloom, halation, clarity, texture, bloomSize, bloomThreshold
    case halationSize, halationThreshold

    var id: String { rawValue }

    /// Basic tab (light and color) and Effects tab (lens and film).
    static let basic: [LookParam] = [.exposure, .contrast, .saturation, .temperature, .tint, .highlights, .shadows, .opacity]
    static let effects: [LookParam] = [.clarity, .texture, .bloom, .halation, .vignette, .aberration, .grain]

    /// Extra controls shown under an effect's own slider (they belong to it, no chip of their own).
    var subParams: [LookParam] {
        switch self {
        case .bloom: return [.bloomSize, .bloomThreshold]
        case .halation: return [.halationSize, .halationThreshold]
        case .grain: return [.grainSize]
        default: return []
        }
    }

    /// The name under its effect ("Size" under Bloom).
    var subTitle: String {
        switch self {
        case .bloomSize, .grainSize: return "Size"
        case .bloomThreshold, .halationThreshold: return "Threshold"
        case .halationSize: return "Radius"
        default: return title
        }
    }

    var title: String {
        switch self {
        case .exposure: return "Exposure"
        case .contrast: return "Contrast"
        case .saturation: return "Saturation"
        case .temperature: return "Temp"
        case .tint: return "Tint"
        case .highlights: return "Highlights"
        case .shadows: return "Shadows"
        case .vignette: return "Vignette"
        case .aberration: return "Chroma"
        case .grain: return "Grain"
        case .grainSize: return "Grain size"
        case .opacity: return "Opacity"
        case .bloom: return "Bloom"
        case .bloomSize: return "Bloom size"
        case .bloomThreshold: return "Bloom threshold"
        case .halation: return "Halation"
        case .halationSize: return "Halation radius"
        case .halationThreshold: return "Halation threshold"
        case .clarity: return "Clarity"
        case .texture: return "Texture"
        }
    }

    var icon: String {
        switch self {
        case .exposure: return "plusminus.circle"
        case .contrast: return "circle.lefthalf.filled"
        case .saturation: return "drop.fill"
        case .temperature: return "thermometer.medium"
        case .tint: return "paintpalette"
        case .highlights: return "sun.max.fill"
        case .shadows: return "moon.fill"
        case .vignette: return "camera.aperture"
        case .aberration: return "camera.filters"
        case .grain: return "circle.grid.3x3.fill"
        case .grainSize: return "circle.grid.2x2"
        case .opacity: return "square.on.square"
        case .bloom: return "sparkles"
        case .bloomSize: return "arrow.up.left.and.arrow.down.right.circle"
        case .bloomThreshold: return "sun.max.circle"
        case .halation: return "sun.haze.fill"
        case .halationSize: return "circle.dashed"
        case .halationThreshold: return "sun.max.circle"
        case .clarity: return "diamond.lefthalf.filled"
        case .texture: return "circle.hexagongrid.fill"
        }
    }

    var range: ClosedRange<Double> {
        switch self {
        case .vignette, .aberration, .grain, .grainSize, .opacity, .bloom, .halation, .bloomSize, .bloomThreshold,
             .halationSize, .halationThreshold: return 0...1
        default: return -1...1
        }
    }

    var neutral: Double {
        switch self {
        case .opacity: return 1
        case .grainSize, .bloomSize, .halationSize: return 0.4
        case .halationThreshold: return 0.5
        default: return 0
        }
    }

    func get(_ l: Look) -> Double {
        switch self {
        case .exposure: return l.effects.exposure
        case .contrast: return l.effects.contrast
        case .saturation: return l.effects.saturation
        case .temperature: return l.effects.temperature
        case .tint: return l.effects.tint
        case .highlights: return l.effects.highlights
        case .shadows: return l.effects.shadows
        case .vignette: return l.effects.vignette
        case .aberration: return l.effects.aberration
        case .grain: return l.effects.grain
        case .grainSize: return l.effects.grainSize
        case .opacity: return l.opacity
        case .bloom: return l.effects.bloom
        case .bloomSize: return l.effects.bloomSize
        case .bloomThreshold: return l.effects.bloomThreshold
        case .halation: return l.effects.halation
        case .halationSize: return l.effects.halationSize
        case .halationThreshold: return l.effects.halationThreshold
        case .clarity: return l.effects.clarity
        case .texture: return l.effects.texture
        }
    }

    func set(_ l: inout Look, _ v: Double) {
        let v = min(max(v, range.lowerBound), range.upperBound)
        switch self {
        case .exposure: l.effects.exposure = v
        case .contrast: l.effects.contrast = v
        case .saturation: l.effects.saturation = v
        case .temperature: l.effects.temperature = v
        case .tint: l.effects.tint = v
        case .highlights: l.effects.highlights = v
        case .shadows: l.effects.shadows = v
        case .vignette: l.effects.vignette = v
        case .aberration: l.effects.aberration = v
        case .grain: l.effects.grain = v
        case .grainSize: l.effects.grainSize = v
        case .opacity: l.opacity = v
        case .bloom: l.effects.bloom = v
        case .bloomSize: l.effects.bloomSize = v
        case .bloomThreshold: l.effects.bloomThreshold = v
        case .halation: l.effects.halation = v
        case .halationSize: l.effects.halationSize = v
        case .halationThreshold: l.effects.halationThreshold = v
        case .clarity: l.effects.clarity = v
        case .texture: l.effects.texture = v
        }
    }

    /// "+35", "-20", "80"
    func display(_ v: Double) -> String {
        let n = Int((v * 100).rounded())
        if range.lowerBound < 0 && n > 0 { return "+\(n)" }
        return "\(n)"
    }
}

/// Which neighbouring frames motion blur smears towards.
enum BlurDirection: String, Codable, CaseIterable, Hashable {
    case both, forward, backward

    var title: String {
        switch self {
        case .both: return "Both ways"
        case .forward: return "Forward"
        case .backward: return "Backward"
        }
    }
}

/// The color bands of the HSL editor (hue centers in degrees).
enum HSLBand: Int, CaseIterable, Identifiable {
    case red, orange, yellow, green, aqua, blue, purple, magenta
    var id: Int { rawValue }

    var hue: Double { [0, 30, 60, 120, 180, 225, 270, 315][rawValue] }

    var title: String {
        switch self {
        case .red: return "Red"
        case .orange: return "Orange"
        case .yellow: return "Yellow"
        case .green: return "Green"
        case .aqua: return "Aqua"
        case .blue: return "Blue"
        case .purple: return "Purple"
        case .magenta: return "Magenta"
        }
    }
}

/// Smooth curve through the 5 points of a tone curve (monotone, so it never overshoots).
/// A tone curve stored flat as x0, y0, x1, y1, … (sorted by x, at least two points). Older projects kept
/// five heights at fixed inputs (0, ¼, ½, ¾, 1); those still read the same.
enum ToneCurve {
    static func points(_ c: [Double]) -> [(x: Double, y: Double)] {
        if c.count == 5 { return zip([0, 0.25, 0.5, 0.75, 1.0], c).map { ($0, $1) } }
        guard c.count >= 4, c.count % 2 == 0 else { return [(0, 0), (1, 1)] }
        return stride(from: 0, to: c.count, by: 2).map { (c[$0], c[$0 + 1]) }
    }

    static func flat(_ p: [(Double, Double)]) -> [Double] { p.flatMap { [$0.0, $0.1] } }

    /// Older five-height curves as points.
    static func upgraded(_ c: [Double]) -> [Double] { c.count == 5 ? flat(points(c).map { ($0.x, $0.y) }) : c }

    /// Smooth curve through the points without overshoot (monotone cubic); flat before the first and after the last.
    static func value(_ c: [Double], _ x: Double) -> Double {
        let p = points(c)
        let n = p.count
        let x = min(max(x, 0), 1)
        if x <= p[0].x { return min(max(p[0].y, 0), 1) }
        if x >= p[n - 1].x { return min(max(p[n - 1].y, 0), 1) }
        var d = [Double](repeating: 0, count: n - 1)
        for i in 0..<(n - 1) {
            let h = p[i + 1].x - p[i].x
            d[i] = h > 1e-9 ? (p[i + 1].y - p[i].y) / h : 0
        }
        var m = [Double](repeating: 0, count: n)
        m[0] = d[0]
        m[n - 1] = d[n - 2]
        if n > 2 { for i in 1..<(n - 1) { m[i] = d[i - 1] * d[i] <= 0 ? 0 : (d[i - 1] + d[i]) / 2 } }
        for i in 0..<(n - 1) {
            if abs(d[i]) < 1e-12 { m[i] = 0; m[i + 1] = 0; continue }
            let a = m[i] / d[i], b = m[i + 1] / d[i]
            let s = a * a + b * b
            if s > 9 { let t = 3 / s.squareRoot(); m[i] = t * a * d[i]; m[i + 1] = t * b * d[i] }
        }
        var k = 0
        while k < n - 2 && x > p[k + 1].x { k += 1 }
        let h = p[k + 1].x - p[k].x
        guard h > 1e-9 else { return p[k + 1].y }
        let t = (x - p[k].x) / h
        let t2 = t * t, t3 = t2 * t
        let y = (2 * t3 - 3 * t2 + 1) * p[k].y + (t3 - 2 * t2 + t) * h * m[k]
            + (-2 * t3 + 3 * t2) * p[k + 1].y + (t3 - t2) * h * m[k + 1]
        return min(max(y, 0), 1)
    }
}

/// AutoZoom (like Dynamic Zoom in DaVinci): the clip slowly zooms in or out from its first frame to its last.
/// It works like two keyframes sitting on the clip's ends, so it follows when the clip is trimmed or sped up.
struct AutoZoom: Codable, Hashable {
    var extra = Extra()
    /// One framing: how close (1 = the clip as placed) and where the view is centered, as canvas fractions from the
    /// clip's middle (+ = right / down). The clip goes from the start framing on its first frame to the end framing
    /// on its last.
    struct Framing: Codable, Hashable {
        var extra = Extra()
        var zoom = 1.0
        var x = 0.0
        var y = 0.0
    }

    var start = Framing()
    var end = Framing(zoom: 1.2)
    var ease = Ease.linear
    var easeDir: EaseDir?      // nil = both

    enum CodingKeys: String, CodingKey { case extra, start, end, ease, easeDir, zoomIn, amount, focusX, focusY }

    init() {}

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        ease = (try? c.decodeIfPresent(Ease.self, forKey: .ease)) ?? .linear
        easeDir = try? c.decodeIfPresent(EaseDir.self, forKey: .easeDir)
        if let s = try? c.decodeIfPresent(Framing.self, forKey: .start), let e = try? c.decodeIfPresent(Framing.self, forKey: .end) {
            start = s
            end = e
        } else {
            // earlier projects: from the clip as placed to `amount` closer around a focus point (or back)
            let zoomIn = try c.decodeIfPresent(Bool.self, forKey: .zoomIn) ?? true
            let amount = try c.decodeIfPresent(Double.self, forKey: .amount) ?? 0.2
            let fx = try c.decodeIfPresent(Double.self, forKey: .focusX) ?? 0
            let fy = try c.decodeIfPresent(Double.self, forKey: .focusY) ?? 0
            let z = 1 + amount
            let tight = Framing(zoom: z, x: fx * (1 - 1 / z), y: fy * (1 - 1 / z))
            start = zoomIn ? Framing() : tight
            end = zoomIn ? tight : Framing()
        }
        extra = try c.decode(Extra.self, forKey: .extra)
    }

    func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode(extra, forKey: .extra)
        try c.encode(start, forKey: .start)
        try c.encode(end, forKey: .end)
        try c.encode(ease, forKey: .ease)
        try c.encodeIfPresent(easeDir, forKey: .easeDir)
    }

    /// The framing at progress p (0 = first frame, 1 = last): zoom in even steps (log scale, a steady push), the
    /// view's center in a straight line.
    func framing(at p: Double) -> Framing {
        let f = ease.apply(min(max(p, 0), 1), easeDir ?? .both)
        let z0 = max(start.zoom, 0.05), z1 = max(end.zoom, 0.05)
        return Framing(zoom: exp(log(z0) + (log(z1) - log(z0)) * f),
                       x: start.x + (end.x - start.x) * f,
                       y: start.y + (end.y - start.y) * f)
    }

    /// Cut in two at progress p: the first runs to the framing there, the second carries on from it.
    func halves(at p: Double) -> (AutoZoom, AutoZoom) {
        var a = self, b = self
        let m = framing(at: p)
        a.end = m
        b.start = m
        return (a, b)
    }

    /// The clip's placement at progress p: zoomed around the view's center.
    func apply(_ t: ClipTransform, at p: Double) -> ClipTransform {
        let f = framing(at: p)
        var out = t
        out.scale *= f.zoom
        out.x -= f.zoom * f.x
        out.y -= f.zoom * f.y
        return out
    }
}

/// Crop of a clip's own picture (upright, before stabilization, tracking and masks): how much goes from each side
/// (fractions of the width / height), a soft edge and rounded corners. Outside it the clip is see-through.
struct CropRect: Codable, Hashable {
    var extra = Extra()
    var left = 0.0
    var top = 0.0
    var right = 0.0
    var bottom = 0.0
    var softness = 0.0          // 0...1 feathered edge
    var radius = 0.0            // 0...1 rounded corners (1 = as round as the short side allows)
    /// Which shape keeps the picture: the rectangle above, an ellipse, or a drawn curve. Each keeps its own
    /// settings, so switching back finds them as they were.
    var kind = CropKind.rect
    var ellipse: CropEllipse?   // nil: a circle in the middle
    var points: [CropPoint] = []
    var feather = 0.0           // 0...1 soft edge of the ellipse / curve
    var invert = false          // ellipse / curve: keep the outside instead
    /// Curve: Choppy (true) joins the points with straight lines and sharp corners, Smooth (false) with a rounded
    /// line through them. New crops are Choppy; a crop saved before this choice existed stays Smooth.
    var choppy = true
    /// Curve (iOS 1.5.2 30): the outline was finished, by tapping its first point or by drawing it in one stroke.
    /// While it is open a tap adds the next point after the last one; once closed a tap on its line adds a point
    /// there. The mask itself always joins the last point back to the first. A curve saved before this was closed.
    var closed = false
    /// Mirrored left to right / upside down. Lives with the crop (same panel, same picture coordinates): the crop
    /// stays on the footage's own pixels and the mirror is the first step of placing the picture on the canvas.
    var flipX = false
    var flipY = false

    var mirrored: Bool { flipX || flipY }
    /// Placement scale for the mirror (-1 on a flipped axis).
    var flipScale: (x: CGFloat, y: CGFloat) { (flipX ? -1 : 1, flipY ? -1 : 1) }

    /// Nothing to keep: no shape and no mirror.
    var isEmpty: Bool { keepsAll && !mirrored }

    /// The shape keeps the whole picture (a mirror alone draws no crop mask).
    var keepsAll: Bool {
        switch kind {
        case .rect: return left < 0.0005 && top < 0.0005 && right < 0.0005 && bottom < 0.0005 && softness < 0.001 && radius < 0.001
        case .ellipse: return false
        case .curve: return points.count < 3
        }
    }

    /// The kept part, normalized, top-left origin.
    var rect: CGRect { CGRect(x: left, y: top, width: max(0.01, 1 - left - right), height: max(0.01, 1 - top - bottom)) }

    /// The ellipse on a picture of this width / height ratio (the default is a circle).
    func ellipse(aspect: Double) -> CropEllipse {
        if let e = ellipse { return e }
        let a = max(aspect, 0.01)
        // a circle 60 % of the short side across
        return a >= 1 ? CropEllipse(rx: 0.3 / a, ry: 0.3) : CropEllipse(rx: 0.3, ry: 0.3 * a)
    }

    init() {}

    enum CodingKeys: String, CodingKey { case extra, left, top, right, bottom, softness, radius, kind, ellipse, points, feather, invert, choppy, closed, flipX, flipY }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        left = try c.decodeIfPresent(Double.self, forKey: .left) ?? 0
        top = try c.decodeIfPresent(Double.self, forKey: .top) ?? 0
        right = try c.decodeIfPresent(Double.self, forKey: .right) ?? 0
        bottom = try c.decodeIfPresent(Double.self, forKey: .bottom) ?? 0
        softness = try c.decodeIfPresent(Double.self, forKey: .softness) ?? 0
        radius = try c.decodeIfPresent(Double.self, forKey: .radius) ?? 0
        kind = (try? c.decodeIfPresent(CropKind.self, forKey: .kind)) ?? .rect
        ellipse = try? c.decodeIfPresent(CropEllipse.self, forKey: .ellipse)
        points = (try? c.decodeIfPresent([CropPoint].self, forKey: .points)) ?? []
        feather = (try? c.decodeIfPresent(Double.self, forKey: .feather)) ?? 0
        invert = (try? c.decodeIfPresent(Bool.self, forKey: .invert)) ?? false
        // saved before Smooth / Choppy: a curve already drawn was smooth, so it stays that way (a new one is Choppy)
        choppy = (try? c.decodeIfPresent(Bool.self, forKey: .choppy)) ?? (points.count < 3)
        // saved before the open / closed outline (iOS 1.5.2 30): a curve with a shape was a closed one
        closed = (try? c.decodeIfPresent(Bool.self, forKey: .closed)) ?? (points.count >= 3)
        flipX = (try? c.decodeIfPresent(Bool.self, forKey: .flipX)) ?? false
        flipY = (try? c.decodeIfPresent(Bool.self, forKey: .flipY)) ?? false
        extra = try c.decode(Extra.self, forKey: .extra)
    }
}

extension CropRect {
    /// Between two crops: edges, softness, corners, the ellipse and the soft edge move smoothly. The shape kind,
    /// Invert and the mirror switch at the second keyframe, and a curve only moves when both have the same points.
    static func lerp(_ a: CropRect, _ b: CropRect, _ f: Double) -> CropRect {
        if f <= 0 { return a }
        if f >= 1 { return b }
        guard a.kind == b.kind else { return a }
        func mix(_ x: Double, _ y: Double) -> Double { x + (y - x) * f }
        var c = a
        c.left = mix(a.left, b.left)
        c.top = mix(a.top, b.top)
        c.right = mix(a.right, b.right)
        c.bottom = mix(a.bottom, b.bottom)
        c.softness = mix(a.softness, b.softness)
        c.radius = mix(a.radius, b.radius)
        c.feather = mix(a.feather, b.feather)
        if let ea = a.ellipse ?? b.ellipse, let eb = b.ellipse ?? a.ellipse {
            c.ellipse = CropEllipse(extra: ea.extra, cx: mix(ea.cx, eb.cx), cy: mix(ea.cy, eb.cy), rx: mix(ea.rx, eb.rx), ry: mix(ea.ry, eb.ry))
        }
        if a.points.count == b.points.count {
            c.points = zip(a.points, b.points).map { CropPoint(extra: $0.extra, x: mix($0.x, $1.x), y: mix($0.y, $1.y)) }
        }
        return c
    }

    /// A crop change on keyframes: on the keyframe that `isHere` finds, or on a new one at source time `s`
    /// (with the look `look` there). `now` is the crop showing there before the change.
    static func edit(_ keys: inout [Keyframe], now: CropRect?, at s: Double, look: Look,
                     isHere: (Keyframe) -> Bool, _ change: (inout CropRect) -> Void) {
        if let k = keys.firstIndex(where: isHere) {
            var r = keys[k].crop ?? now ?? CropRect()
            change(&r)
            keys[k].crop = r
        } else {
            var r = now ?? CropRect()
            change(&r)
            var kf = Keyframe(t: s, look: look)
            kf.crop = r
            keys.append(kf)
            keys.sort { $0.t < $1.t }
        }
    }
}

extension Optional where Wrapped == CropRect {
    /// Placement scale for the mirror of an optional crop.
    var flipScale: (x: CGFloat, y: CGFloat) { self?.flipScale ?? (1, 1) }
}

enum CropKind: String, Codable, CaseIterable {
    case rect, ellipse, curve
}

/// An ellipse on the picture: its middle and its radii, as parts of the picture's width and height (top-left origin).
struct CropEllipse: Codable, Hashable {
    var extra = Extra()
    var cx = 0.5
    var cy = 0.5
    var rx = 0.3
    var ry = 0.3
}

/// A point of a drawn curve, as parts of the picture's width and height (top-left origin).
struct CropPoint: Codable, Hashable {
    var extra = Extra()
    var x: Double
    var y: Double
}

/// The closed line through a curve's points, in any coordinates: Smooth is a rounded line through them
/// (Catmull-Rom as cubic Béziers), Choppy straight lines with sharp corners.
enum CropCurve {
    /// The outline through the points. `open`: the line stops at the last point (a curve still being drawn).
    static func path(_ pts: [CGPoint], choppy: Bool = false, open: Bool = false) -> CGPath {
        let p = CGMutablePath()
        let n = pts.count
        guard n >= 2 else { return p }
        p.move(to: pts[0])
        guard n >= 3 else { p.addLine(to: pts[1]); return p }
        if open {
            if choppy {
                for i in 1..<n { p.addLine(to: pts[i]) }
                return p
            }
            // the same rounded line, its ends held at the first and the last point
            for i in 0..<(n - 1) {
                let p0 = pts[max(i - 1, 0)], p1 = pts[i], p2 = pts[i + 1], p3 = pts[min(i + 2, n - 1)]
                let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
                let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
                p.addCurve(to: p2, control1: c1, control2: c2)
            }
            return p
        }
        if choppy {
            for i in 1..<n { p.addLine(to: pts[i]) }
            p.closeSubpath()
            return p
        }
        for i in 0..<n {
            let p0 = pts[(i - 1 + n) % n], p1 = pts[i], p2 = pts[(i + 1) % n], p3 = pts[(i + 2) % n]
            let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
            let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
            p.addCurve(to: p2, control1: c1, control2: c2)
        }
        p.closeSubpath()
        return p
    }
}
