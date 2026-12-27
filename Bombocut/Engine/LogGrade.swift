import CoreImage
import Foundation
import simd

/// Adjust and the filter on a picture, in the order the app has: Adjust first, then the filter or LUT, then (elsewhere)
/// the effects. The one way in for the clips, the Stacks, the layers, their mask export and the filter tiles, in the
/// preview and in the export, so they all show the same colors.
///
/// Ordinary footage, and Adjust set before iOS 1.6, goes the way it always did (`EffectsRenderer.color`, then
/// `FilterRenderer.apply`), to the bit. Log footage (`LogCurve.of`) is adjusted in the light of the scene and over its
/// whole range (`LogMath`, drawn here on the GPU in floating point), so the filter gets a picture with everything still
/// in it.
enum LogGrade {
    /// `log`: what the footage was shot in (`Clip.log`, `Overlay.log`); a LOG filter on the picture says it too.
    static func apply(_ img: CIImage, _ e: Effects, _ f: LookFilter?, log: LogCurve?) -> CIImage {
        let curve = LogCurve.of(f, file: log)
        guard let curve, e.hasColor, !e.countsOldWay else {
            // the color wheels are new in 1.6: on finished colors also next to Adjust from an older version
            if curve != nil, e.hasWheels, FilterRenderer.converts(f) {
                var rest = e, last = Effects()
                last.wheels = e.wheels
                rest.wheels = Effects.flatWheels
                return EffectsRenderer.color(FilterRenderer.apply(EffectsRenderer.color(img, rest), f, log: curve), last)
            }
            return FilterRenderer.apply(EffectsRenderer.color(img, e), f, log: curve)
        }
        let (before, after) = e.halves(converted: FilterRenderer.converts(f))
        let log = before.hasColor ? color(img, before, curve) : img
        return EffectsRenderer.color(FilterRenderer.apply(log, f, log: curve), after)
    }

    /// Adjust alone, on a picture in `log` (nil: an ordinary one).
    static func adjusted(_ img: CIImage, _ e: Effects, log: LogCurve?) -> CIImage {
        guard let log, e.hasColor, !e.countsOldWay else { return EffectsRenderer.color(img, e) }
        return color(img, e, log)
    }

    /// A frame of a log video out of `AVAssetImageGenerator`, for the filter tiles and the picture shown while a clip is
    /// moved: its numbers read as the edit reads them. (Going by the image's own color space moves them: a grey card's
    /// 105 of 255 to about 120, a stop on a log curve.)
    static func frame(_ cg: CGImage) -> CIImage {
        CIImage(cgImage: cg.copy(colorSpace: FrameCompositor.videoSpace) ?? cg)
    }

    /// The finished picture of such a frame, in the colors the player shows the edit's numbers in.
    static func shown(_ img: CIImage) -> CGImage? {
        let cg = context.createCGImage(img, from: img.extent, format: .RGBA8, colorSpace: FrameCompositor.videoSpace)
        return cg.map { $0.copy(colorSpace: StillVideo.space) ?? $0 }
    }

    /// Works in the numbers of the video itself, like the compositor.
    private static let context = CIContext(options: [.workingColorSpace: FrameCompositor.videoSpace, .cacheIntermediates: false])

    /// `LogMath` on the GPU: the light, the saturation and the contrast in one step, then the tones of each channel as a
    /// table over a range wide enough for anything the first step can make.
    private static func color(_ img: CIImage, _ e: Effects, _ curve: LogCurve) -> CIImage {
        let m = LogMath(e, curve)
        var out = img
        if m.usesLight || m.contrast != 1 || m.saturation != 1 {
            func row(_ i: Int) -> CIVector {
                CIVector(x: m.light.columns.0[i], y: m.light.columns.1[i], z: m.light.columns.2[i])
            }
            let sony: Double = curve == .appleLog ? 0 : 1
            let how = CIVector(x: sony, y: m.usesLight ? 1 : 0, z: m.saturation, w: m.contrast)
            // the numbers of the log are Rec. 709's as the LUTs read them (that is the working space, only an HDR
            // export has another one)
            let numbers = img.matchedFromWorkingSpace(to: space) ?? img
            let done = plain?.apply(extent: img.extent, arguments: [numbers, row(0), row(1), row(2), how, curve.grey])
            out = done.map { $0.matchedToWorkingSpace(from: space) ?? $0 } ?? out
        }
        if m.hasTone {
            out = out.applyingFilter("CIColorCurves", parameters: [
                "inputCurvesData": table(m),
                "inputCurvesDomain": CIVector(x: tableRange.lowerBound, y: tableRange.upperBound),
                "inputColorSpace": space,
            ])
        }
        if e.hasHSL { out = keepingRange(out) { EffectsRenderer.hsl($0, e) } }
        return e.hasWheels ? EffectsRenderer.wheels(out, e) : out
    }

    private static let space = CGColorSpace(name: CGColorSpace.itur_709)!

    // MARK: Step 1 and 2: light, saturation, contrast

    /// The curves in the numbers `SLog3` and `LogCurve` have them in. `how`: Sony or Apple, whether the light changes,
    /// saturation, contrast.
    private static let plain = CIColorKernel(source: """
    vec3 bomboLogLight(vec3 y, float sony)
    {
        vec3 code = y * 1023.0;
        vec3 sonyHigh = pow(vec3(10.0), (code - vec3(420.0)) / 261.5) * 0.19 - vec3(0.01);
        vec3 sonyLow = (code - vec3(95.0)) * (0.01125 / 76.2102946929);
        vec3 appleHigh = exp2((y - vec3(0.69336945)) / 0.08550479) - vec3(0.00964052);
        vec3 appleLow = sqrt(max(y, vec3(0.0)) / 47.28711236) - vec3(0.05641088);
        return sony > 0.5 ? mix(sonyLow, sonyHigh, step(vec3(171.2102946929), code))
                          : mix(appleLow, appleHigh, step(vec3(0.20855537), y));
    }
    vec3 bomboLogSignal(vec3 x, float sony)
    {
        vec3 sonyHigh = (vec3(420.0) + log2(max(x + vec3(0.01), vec3(1e-6)) / 0.19) * (261.5 / 3.32192809)) / 1023.0;
        vec3 sonyLow = (x * (76.2102946929 / 0.01125) + vec3(95.0)) / 1023.0;
        vec3 appleHigh = log2(max(x + vec3(0.00964052), vec3(1e-6))) * 0.08550479 + vec3(0.69336945);
        vec3 r = max(x + vec3(0.05641088), vec3(0.0));
        vec3 appleLow = r * r * 47.28711236;
        return sony > 0.5 ? mix(sonyLow, sonyHigh, step(vec3(0.01125), x)) : mix(appleLow, appleHigh, step(vec3(0.01), x));
    }
    kernel vec4 bomboLogPlain(__sample s, vec3 r, vec3 g, vec3 b, vec4 how, float grey)
    {
        vec4 p = unpremultiply(s);
        vec3 c = p.rgb;
        if (how.y > 0.5) {
            vec3 l = bomboLogLight(c, how.x);
            c = bomboLogSignal(vec3(dot(l, r), dot(l, g), dot(l, b)), how.x);
        }
        float y = dot(c, vec3(0.2125, 0.7154, 0.0721));
        c = vec3(y) + (c - vec3(y)) * how.z;
        c = vec3(grey) + (c - vec3(grey)) * how.w;
        return premultiply(vec4(c, p.a));
    }
    """)

    // MARK: Step 3: the tones as a table

    /// Exposure +2 EV with full contrast reaches 1.53, noise under black never gets under -0.4.
    static let tableRange: ClosedRange<Double> = -0.5...2
    private static let tableSize = 1024
    private struct TableKey: Hashable { var e: [Double]; var curve: LogCurve }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var tables: [TableKey: Data] = [:]

    private static func table(_ m: LogMath) -> Data {
        let e = m.effects
        // everything the table is made of (the curves' points last, a list may be longer)
        let numbers: [Double] = [e.shadows, e.highlights, m.top, m.bottom, m.bend]
        let points: [Double] = [e.curve, e.curveR, e.curveG, e.curveB].flatMap { [Double($0.count)] + $0 }
        let key = TableKey(e: numbers + points, curve: m.curve)
        lock.lock()
        if let d = tables[key] { lock.unlock(); return d }
        lock.unlock()
        let n = tableSize
        let from: Double = tableRange.lowerBound, span: Double = tableRange.upperBound - tableRange.lowerBound
        var table = [Float](repeating: 0, count: n * 3)
        let same = e.curveR == e.curveG && e.curveG == e.curveB
        for i in 0..<n {
            let y: Double = from + span * Double(i) / Double(n - 1)
            let r = Float(m.tone(y, e.curveR))
            table[i * 3] = r
            table[i * 3 + 1] = same ? r : Float(m.tone(y, e.curveG))
            table[i * 3 + 2] = same ? r : Float(m.tone(y, e.curveB))
        }
        let data = table.withUnsafeBufferPointer { Data(buffer: $0) }
        lock.lock()
        if tables.count > 24 { tables.removeAll() }
        tables[key] = data
        lock.unlock()
        return data
    }

    // MARK: HSL without cutting

    /// `change` works on 0...1 only (a color cube): what is over or under goes around it.
    private static func keepingRange(_ img: CIImage, _ change: (CIImage) -> CIImage) -> CIImage {
        guard let around else { return change(img) }
        return around.apply(extent: img.extent, arguments: [change(img), img]) ?? change(img)
    }

    private static let around = CIColorKernel(source: """
    kernel vec4 bomboAround(__sample done, __sample was)
    {
        vec3 c = unpremultiply(was).rgb;
        vec4 d = unpremultiply(done);
        return premultiply(vec4(d.rgb + c - clamp(c, 0.0, 1.0), d.a));
    }
    """)
}
