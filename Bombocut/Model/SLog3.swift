import Foundation
import simd

/// Sony S-Log3 footage to normal colours (Rec.709). The curve and the gamuts are the ones Sony publishes in
/// "Technical Summary for S-Gamut3.Cine/S-Log3 and S-Gamut3/S-Log3" (Sony, 2014): the code value 420 of 1023 is
/// 18 % grey, 95 is black, 598 is 90 % white, and both gamuts have the white point of Rec.709 (D65), so no
/// chromatic adaptation is needed.
///
/// The picture then goes through the very looks the app has for Apple Log (the bundled Log*.cube files), so a Sony
/// clip and an iPhone clip on one timeline feel related. S-Log3 reaches 1.7 stops higher than Apple Log, so
/// everything above diffuse white is eased into that room first: nothing bright is cut off.
enum SLog3 {
    /// The colours the camera recorded with the curve.
    enum Gamut: String, Hashable, CaseIterable {
        case cine   // S-Gamut3.Cine
        case full   // S-Gamut3

        /// CIE 1931 xy of red, green and blue (Sony's technical summary).
        var primaries: [SIMD2<Double>] {
            switch self {
            case .cine: return [SIMD2(0.766, 0.275), SIMD2(0.225, 0.800), SIMD2(0.089, -0.087)]
            case .full: return [SIMD2(0.730, 0.280), SIMD2(0.140, 0.855), SIMD2(0.100, -0.050)]
            }
        }

        /// Linear camera colours to linear Rec.709 / Rec.2020.
        var toRec709: simd_double3x3 { SLog3.toXYZ(SLog3.rec709).inverse * SLog3.toXYZ(primaries) }
        var toRec2020: simd_double3x3 { SLog3.toXYZ(SLog3.rec2020).inverse * SLog3.toXYZ(primaries) }
    }

    static let rec709: [SIMD2<Double>] = [SIMD2(0.640, 0.330), SIMD2(0.300, 0.600), SIMD2(0.150, 0.060)]
    static let rec2020: [SIMD2<Double>] = [SIMD2(0.708, 0.292), SIMD2(0.170, 0.797), SIMD2(0.131, 0.046)]
    private static let d65 = SIMD2(0.3127, 0.3290)

    /// The matrix from linear RGB with these primaries (white D65) to CIE XYZ.
    static func toXYZ(_ p: [SIMD2<Double>]) -> simd_double3x3 {
        func xyz(_ c: SIMD2<Double>) -> SIMD3<Double> { SIMD3(c.x / c.y, 1, (1 - c.x - c.y) / c.y) }
        let m = simd_double3x3(xyz(p[0]), xyz(p[1]), xyz(p[2]))
        let s = m.inverse * xyz(d65)
        return simd_double3x3(m.columns.0 * s.x, m.columns.1 * s.y, m.columns.2 * s.z)
    }

    // MARK: Curves

    /// S-Log3 signal (0...1 = code 0...1023) to scene light (0.18 = 18 % grey, 1 = diffuse white).
    static func light(_ y: Double) -> Double {
        let code = y * 1023
        if code >= 171.2102946929 { return pow(10, (code - 420) / 261.5) * (0.18 + 0.01) - 0.01 }
        return (code - 95) * 0.01125 / (171.2102946929 - 95)
    }

    /// Scene light to the S-Log3 signal.
    static func signal(_ x: Double) -> Double {
        if x >= 0.01125 { return (420 + log10((x + 0.01) / (0.18 + 0.01)) * 261.5) / 1023 }
        return (x * (171.2102946929 - 95) / 0.01125 + 95) / 1023
    }

    /// Scene light to the Apple Log signal (Apple, "Apple Log Profile" white paper), the input of the bundled looks.
    static func appleLog(_ x: Double) -> Double {
        let r0 = -0.05641088, rt = 0.01, c = 47.28711236, b = 0.00964052, g = 0.08550479, d = 0.69336945
        if x >= rt { return g * log2(x + b) + d }
        return x > r0 ? c * (x - r0) * (x - r0) : 0
    }

    /// Diffuse white and S-Log3's brightest value, as Apple Log signals.
    private static let knee = appleLog(1), top = appleLog(light(1))

    /// The Apple Log signal with S-Log3's extra highlights eased in: unchanged up to diffuse white, then bending
    /// smoothly so S-Log3's brightest value lands exactly on 1.
    static func eased(_ x: Double) -> Double {
        let p = appleLog(x)
        guard p > knee else { return p }
        let u = min((p - knee) / (top - knee), 1), slope = (top - knee) / (1 - knee)
        return knee + (1 - knee) * (slope * u + (1 - slope) * u * u)
    }

    // MARK: LUTs

    /// The conversion as a LUT: S-Log3 in `gamut` to a finished Rec.709 picture, with the look of one of the Apple
    /// Log LUTs. `neutral`: that LUT is one tone curve on linear Rec.709 (Log Neutral), so the exact matrix is used
    /// and only the curve is read from it; otherwise the picture goes in as Apple Log (Rec.2020).
    static func lut(_ gamut: Gamut, look: CubeLUT, neutral: Bool) -> CubeLUT {
        if neutral {
            let m = gamut.toRec709
            let curve = (0..<look.size).map { i in Double(look.data[((i * look.size + i) * look.size + i) * 4 + 1]) }
            return CubeLUT.make(65) { c in
                let rgb = m * SIMD3(light(c[0]), light(c[1]), light(c[2]))
                return (smooth(curve, eased(rgb.x)), smooth(curve, eased(rgb.y)), smooth(curve, eased(rgb.z)))
            }
        }
        let m = gamut.toRec2020
        return CubeLUT.make(33) { c in
            let rgb = m * SIMD3(light(c[0]), light(c[1]), light(c[2]))
            return look.sample(eased(rgb.x), eased(rgb.y), eased(rgb.z))
        }
    }

    /// Reads a rising curve between its points without corners (monotone cubic, so it never swings over).
    static func smooth(_ v: [Double], _ x: Double) -> Double {
        let n = v.count
        let u = min(max(x, 0), 1) * Double(n - 1), i = min(Int(u), n - 2), t = u - Double(i)
        func step(_ k: Int) -> Double { v[min(max(k + 1, 1), n - 1)] - v[min(max(k, 0), n - 2)] }
        func tangent(_ k: Int) -> Double {
            let a = step(k - 1), b = step(k)
            return a * b <= 0 ? 0 : 2 * a * b / (a + b)
        }
        let a = v[i], b = v[i + 1], ta = tangent(i), tb = tangent(i + 1)
        let t2 = t * t, t3 = t2 * t
        return (2 * t3 - 3 * t2 + 1) * a + (t3 - 2 * t2 + t) * ta + (3 * t2 - 2 * t3) * b + (t3 - t2) * tb
    }
}
