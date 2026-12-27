import Foundation
import simd

/// Color wheels (Adjust > Advanced, iOS 1.6 16): Shadows, Midtones and Highlights, each with a color and a brightness, like
/// the primaries (lift, gamma, gain) in DaVinci Resolve. The third step of Advanced: curves, HSL, wheels.
enum ColorWheel: Int, CaseIterable, Identifiable {
    case shadows, midtones, highlights
    var id: Int { rawValue }

    var title: String { ["Shadows", "Midtones", "Highlights"][rawValue] }
}

/// Where one wheel is set. `x`, `y`: the color, as a point in a circle of radius 1. The angle is the hue (red at 0, yellow
/// at 60 degrees, green at 120...), the distance how much of it. `light`: the brightness, -1...1. All 0: nothing changes.
struct WheelPoint: Hashable {
    var x = 0.0
    var y = 0.0
    var light = 0.0

    var isNeutral: Bool { x == 0 && y == 0 && light == 0 }
    var amount: Double { (x * x + y * y).squareRoot() }
    /// 0..<360
    var hue: Double {
        let d: Double = atan2(y, x) * 180 / .pi
        return d < 0 ? d + 360 : d
    }

    /// The same brightness with this color; past the rim it stays on the rim.
    func color(_ x: Double, _ y: Double) -> WheelPoint {
        let r: Double = (x * x + y * y).squareRoot()
        let k: Double = r > 1 ? 1 / r : 1
        return WheelPoint(x: x * k, y: y * k, light: light)
    }

    func color(hue: Double, amount: Double) -> WheelPoint {
        let a: Double = hue * .pi / 180
        return color(cos(a) * amount, sin(a) * amount)
    }
}

extension Effects {
    /// The wheels as they are in the file: x, y, light of Shadows, then Midtones, then Highlights.
    static let flatWheels = [Double](repeating: 0, count: 9)

    var hasWheels: Bool { wheels != Self.flatWheels }

    subscript(wheel: ColorWheel) -> WheelPoint {
        get {
            let i: Int = wheel.rawValue * 3
            return WheelPoint(x: wheels[i], y: wheels[i + 1], light: wheels[i + 2])
        }
        set {
            let i: Int = wheel.rawValue * 3
            wheels[i] = newValue.x
            wheels[i + 1] = newValue.y
            wheels[i + 2] = newValue.light
        }
    }
}

/// What the wheels do to a pixel, in plain numbers: the GPU does the same (`EffectsRenderer.wheels`), the tests hold the
/// two together, Android and the Mac port this one. Works on the picture as the eye sees it (sRGB, 0...1, light above
/// white goes on past 1 and is never cut).
///
/// Each wheel works on its part of the brightness, fading smoothly into the others:
/// - Shadows: all of it at black, (1 - v)^2, nothing at white
/// - Midtones: all of it in the middle, 16 v^2 (1 - v)^2, nothing at black and white
/// - Highlights: v^2, nothing at black, all of it at white and more above it
///
/// The brightness moves each channel by its own value, like a curve. The color is added by the brightness of the
/// pixel and has none of its own: a gray gets a tint and stays as bright as it was.
struct WheelMath {
    typealias RGB = SIMD3<Double>

    static let luma = RGB(0.2126, 0.7152, 0.0722)
    /// A wheel at its rim, and its brightness at the end of the slider. Any mix of the three still rises from dark to
    /// bright: no gradient turns around or gets a step.
    static let colorAmount: [Double] = [0.11, 0.14, 0.16]
    static let lightAmount: [Double] = [0.15, 0.15, 0.22]

    /// What is added where the wheel has its full weight.
    let color: [RGB]
    let light: [Double]

    init(_ e: Effects) {
        let points: [WheelPoint] = ColorWheel.allCases.map { e[$0] }
        color = points.indices.map { Self.tint(points[$0].x, points[$0].y) * Self.colorAmount[$0] }
        light = points.indices.map { points[$0].light * Self.lightAmount[$0] }
    }

    /// The color of a point on the wheel without any brightness.
    static func tint(_ x: Double, _ y: Double) -> RGB {
        let half: Double = -0.5 * x
        let side: Double = 0.8660254037844386 * y
        let c = RGB(x, half + side, half - side)
        return c - RGB(repeating: simd_dot(c, luma))
    }

    /// How much Shadows, Midtones and Highlights count at this brightness.
    static func weights(_ v: Double) -> RGB {
        let a: Double = min(max(v, 0), 1)
        let b: Double = 1 - a
        let over: Double = max(v - 1, 0)
        return RGB(b * b, 16 * a * a * b * b, a * a + 2 * over)
    }

    func value(_ c: RGB) -> RGB {
        let l = RGB(light[0], light[1], light[2])
        let w: RGB = Self.weights(simd_dot(c, Self.luma))
        var out: RGB = c
        for k in 0..<3 { out[k] += simd_dot(Self.weights(c[k]), l) }
        for k in 0..<3 { out += color[k] * w[k] }
        return out
    }
}
