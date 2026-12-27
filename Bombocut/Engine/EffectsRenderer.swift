import CoreImage
import UIKit

/// Live appearance of every clip in the open project. The compositor reads it for each frame,
/// so effect, keyframe and transform edits show up instantly without rebuilding the video.
final class LookStore: @unchecked Sendable {
    static let shared = LookStore()
    private let lock = NSLock()
    private var states: [UUID: LookState] = [:]
    private var outline: UUID?
    private var framing: UUID?
    private var cropping: UUID?
    private var bypass = false

    /// Holding the eye on the preview: the editor shows every clip, overlay and Stack without its Adjust, filter and Effects library
    /// effects (color, film, Camera Shake, VHS, shadows...), to compare. Never in exports.
    var bypassEffects: Bool {
        get { lock.lock(); defer { lock.unlock() }; return bypass }
        set { lock.lock(); bypass = newValue; lock.unlock() }
    }

    private var keyOff = false
    private var matte: UUID?

    /// The eyedropper is picking a key color: every chroma key is off in the preview, so the screen shows.
    var bypassKey: Bool {
        get { lock.lock(); defer { lock.unlock() }; return keyOff }
        set { lock.lock(); keyOff = newValue; lock.unlock() }
    }

    /// The clip, Stack or layer whose chroma key matte is shown in black and white (Mask panel). Never in exports.
    var keyMatte: UUID? {
        get { lock.lock(); defer { lock.unlock() }; return matte }
        set { lock.lock(); matte = newValue; lock.unlock() }
    }

    /// The chroma key to draw for this clip, Stack or layer in the preview / export.
    func key(_ k: ChromaKey?, preview: Bool) -> ChromaKey? {
        preview && bypassKey ? nil : k
    }

    /// The clip whose crop is being edited: the preview shows its whole picture, the crop frame is drawn over it.
    var cropEditClip: UUID? {
        get { lock.lock(); defer { lock.unlock() }; return cropping }
        set { lock.lock(); cropping = newValue; lock.unlock() }
    }

    /// The clip the AutoZoom panel is showing unzoomed (paused, panel open). Never in exports.
    var framingClip: UUID? {
        get { lock.lock(); defer { lock.unlock() }; return framing }
        set { lock.lock(); framing = newValue; lock.unlock() }
    }

    /// The clip whose subject mask gets a lime outline in the preview (the Mask panel is open). Never in exports.
    var outlineClip: UUID? {
        get { lock.lock(); defer { lock.unlock() }; return outline }
        set { lock.lock(); outline = newValue; lock.unlock() }
    }

    func update(_ clips: [Clip]) {
        var d: [UUID: LookState] = [:]
        for c in clips { d[c.id] = c.lookState }
        lock.lock()
        states = d
        lock.unlock()
    }

    /// Fast path while dragging: new look / keyframes for one clip, keeping its stabilization and tracking curves.
    func patch(_ c: Clip) {
        lock.lock()
        if var s = states[c.id] {
            s.fill = c.fill
            s.look = c.staticLook
            s.keyframes = c.keyframes
            s.mask = c.mask
            s.autoZoom = c.autoZoom
            s.crop = c.crop
            s.filter = c.filter
            s.log = c.log
            s.key = c.key
            states[c.id] = s
            lock.unlock()
        } else {
            lock.unlock()
            let s = c.lookState
            lock.lock()
            states[c.id] = s
            lock.unlock()
        }
    }

    func state(_ id: UUID) -> LookState? {
        lock.lock()
        defer { lock.unlock() }
        return states[id]
    }

    func clear() {
        lock.lock()
        states = [:]
        lock.unlock()
    }
}

/// The Stacks of the open project, by clip: the compositor puts a Stack's layer on its clips' pictures.
final class StackStore: @unchecked Sendable {
    static let shared = StackStore()
    private let lock = NSLock()
    private var byClip: [UUID: Layer] = [:]

    struct Layer {
        var id: UUID
        var start: Double
        var duration: Double
        var stack: ClipStack
        /// The log its picture is in: its clips' one, when none of them has a filter that already converts it.
        var log: LogCurve? = nil
        var stab: StabCurve? = nil     // on Stack time, canvas aspect
        var even: EvenSource? = nil    // its picture's sharpness is evened out
        var track: TrackCurve? = nil
    }

    /// The project's background (the empty space around the clips), drawn under every clip.
    private var bg = CIColor.black
    var background: CIColor { lock.lock(); defer { lock.unlock() }; return bg }
    /// What there is instead of the plain color.
    private var drop = Backdrop()
    var backdrop: Backdrop { lock.lock(); defer { lock.unlock() }; return drop }

    func update(_ p: Project) {
        let b = p.background.map { CIColor(red: $0[0], green: $0[1], blue: $0[2]) } ?? CIColor.black
        lock.lock(); bg = b; drop = p.backdrop; lock.unlock()
        var d: [UUID: Layer] = [:]
        for s in p.stacks where s.hasLayer {
            guard let t = p.stackTime(s) else { continue }
            let l = Layer(id: s.id, start: t.start, duration: max(t.end - t.start, 0.01), stack: s, log: p.log(of: s),
                          stab: s.stabilization?.curve(aspect: p.canvas.aspect), even: s.stabilization?.even, track: s.tracking?.curve())
            for id in s.clipIDs { d[id] = l }
        }
        lock.lock()
        byClip = d
        lock.unlock()
    }

    func layer(_ clipID: UUID) -> Layer? {
        lock.lock()
        defer { lock.unlock() }
        return byClip[clipID]
    }
}

/// Core Image implementation of the effects (GPU, per frame).
enum EffectsRenderer {
    /// Color adjustments, applied to the clip before it is placed on the canvas. On ordinary footage; log footage is
    /// adjusted in the light of the scene (`LogGrade`, which comes here for the rest).
    static func color(_ img: CIImage, _ e: Effects) -> CIImage {
        guard e.hasColor else { return img }
        var out = img
        if e.exposure != 0 {
            out = out.applyingFilter("CIExposureAdjust", parameters: ["inputEV": e.exposure * 2])
        }
        if e.contrast != 0 || e.saturation != 0 {
            out = out.applyingFilter("CIColorControls", parameters: [
                "inputContrast": 1 + e.contrast * 0.5,
                "inputSaturation": 1 + e.saturation,
                "inputBrightness": 0,
            ])
        }
        if e.temperature != 0 || e.tint != 0 {
            // Telling Core Image the scene was lit by a bluer light warms the picture, and vice versa.
            out = out.applyingFilter("CITemperatureAndTint", parameters: [
                "inputNeutral": CIVector(x: 6500 + e.temperature * 3000, y: e.tint * 60),
                "inputTargetNeutral": CIVector(x: 6500, y: 0),
            ])
        }
        if e.highlights != 0 || e.shadows != 0 { out = shadowsHighlights(out, e) }
        if e.hasCurves { out = curves(out, e) }
        if e.hasHSL { out = hsl(out, e) }
        if e.hasWheels { out = wheels(out, e) }
        return out
    }

    // MARK: Shadows / Highlights

    /// Shadows and Highlights as one tone curve, in sRGB like the eye sees it.
    private static func shadowsHighlights(_ img: CIImage, _ e: Effects) -> CIImage {
        let n = 256
        var table = [Float](repeating: 0, count: n * 3)
        for i in 0..<n {
            let v = Float(ToneLift.value(Double(i) / Double(n - 1), shadows: e.shadows, highlights: e.highlights))
            table[i * 3] = v
            table[i * 3 + 1] = v
            table[i * 3 + 2] = v
        }
        let data = table.withUnsafeBufferPointer { Data(buffer: $0) }
        return img.applyingFilter("CIColorCurves", parameters: [
            "inputCurvesData": data,
            "inputCurvesDomain": CIVector(x: 0, y: 1),
            "inputColorSpace": srgb,
        ])
    }

    // MARK: Curves

    /// The tone curves as one lookup table (all channels first, then each channel's own), in sRGB like the eye sees it.
    private static func curves(_ img: CIImage, _ e: Effects) -> CIImage {
        let n = 256
        var table = [Float](repeating: 0, count: n * 3)
        for i in 0..<n {
            let x = Double(i) / Double(n - 1)
            let m = ToneCurve.value(e.curve, x)
            table[i * 3] = Float(ToneCurve.value(e.curveR, m))
            table[i * 3 + 1] = Float(ToneCurve.value(e.curveG, m))
            table[i * 3 + 2] = Float(ToneCurve.value(e.curveB, m))
        }
        let data = table.withUnsafeBufferPointer { Data(buffer: $0) }
        return img.applyingFilter("CIColorCurves", parameters: [
            "inputCurvesData": data,
            "inputCurvesDomain": CIVector(x: 0, y: 1),
            "inputColorSpace": srgb,
        ])
    }

    private static let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

    // MARK: HSL

    private static let cubeSize = 25
    private static let cubeLock = NSLock()
    private static var cubes: [[Double]: Data] = [:]

    /// Hue / saturation / lightness per color band, as a 3D color lookup table (made once per setting).
    static func hsl(_ img: CIImage, _ e: Effects) -> CIImage {
        // two decimals are plenty, and keyframes in between then mostly hit the cache
        let key = (e.hslHue + e.hslSat + e.hslLum).map { ($0 * 100).rounded() / 100 }
        cubeLock.lock()
        var data = cubes[key]
        cubeLock.unlock()
        if data == nil {
            let made = makeCube(hue: Array(key[0..<8]), sat: Array(key[8..<16]), lum: Array(key[16..<24]))
            cubeLock.lock()
            if cubes.count > 24 { cubes.removeAll() }
            cubes[key] = made
            cubeLock.unlock()
            data = made
        }
        return img.applyingFilter("CIColorCubeWithColorSpace", parameters: [
            "inputCubeDimension": cubeSize,
            "inputCubeData": data!,
            "inputColorSpace": srgb,
        ])
    }

    /// How much each band applies to a hue: full at its center, fading out towards the neighbouring bands.
    private static func weights(_ h: Double) -> [Double] {
        let centers = HSLBand.allCases.map(\.hue)
        var w = [Double](repeating: 0, count: centers.count)
        for i in centers.indices {
            let a = centers[i], b = centers[(i + 1) % centers.count] + (i + 1 == centers.count ? 360 : 0)
            var hh = h
            if hh < a { hh += 360 }
            if hh >= a && hh < b {
                let f = (hh - a) / (b - a)
                let s = f * f * (3 - 2 * f)
                w[i] = 1 - s
                w[(i + 1) % centers.count] = s
                break
            }
        }
        return w
    }

    private static func makeCube(hue: [Double], sat: [Double], lum: [Double]) -> Data {
        let n = cubeSize
        var cube = [Float](repeating: 0, count: n * n * n * 4)
        var o = 0
        for bi in 0..<n {
            for gi in 0..<n {
                for ri in 0..<n {
                    let r = Double(ri) / Double(n - 1), g = Double(gi) / Double(n - 1), b = Double(bi) / Double(n - 1)
                    let mx = max(r, g, b), mn = min(r, g, b)
                    var l = (mx + mn) / 2
                    let d = mx - mn
                    var out = (r, g, b)
                    if d > 1e-5 {
                        var s = d / (1 - abs(2 * l - 1))
                        var h: Double
                        if mx == r { h = 60 * ((g - b) / d).truncatingRemainder(dividingBy: 6) }
                        else if mx == g { h = 60 * ((b - r) / d + 2) }
                        else { h = 60 * ((r - g) / d + 4) }
                        if h < 0 { h += 360 }
                        let w = weights(h)
                        var dh = 0.0, ds = 0.0, dl = 0.0
                        for k in 0..<8 where w[k] > 0 { dh += w[k] * hue[k]; ds += w[k] * sat[k]; dl += w[k] * lum[k] }
                        // grays have no hue: the less color, the less it changes
                        let chroma = min(1, s)
                        h = (h + dh * 30).truncatingRemainder(dividingBy: 360)
                        if h < 0 { h += 360 }
                        s = min(1, max(0, s * (1 + ds)))
                        l = min(1, max(0, l + dl * 0.25 * chroma))
                        let c = (1 - abs(2 * l - 1)) * s
                        let x = c * (1 - abs((h / 60).truncatingRemainder(dividingBy: 2) - 1))
                        let m = l - c / 2
                        let (r1, g1, b1): (Double, Double, Double) = {
                            switch Int(h / 60) % 6 {
                            case 0: return (c, x, 0)
                            case 1: return (x, c, 0)
                            case 2: return (0, c, x)
                            case 3: return (0, x, c)
                            case 4: return (x, 0, c)
                            default: return (c, 0, x)
                            }
                        }()
                        out = (r1 + m, g1 + m, b1 + m)
                    }
                    cube[o] = Float(out.0); cube[o + 1] = Float(out.1); cube[o + 2] = Float(out.2); cube[o + 3] = 1
                    o += 4
                }
            }
        }
        return cube.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    // MARK: Color wheels

    /// The color wheels (`WheelMath`), in sRGB like the eye sees it. A few sums per pixel that Core Image joins with the
    /// steps around them, no table: nothing to make while a finger drags or a keyframe moves, no steps in a gradient,
    /// and light above white (HDR, log) goes through.
    static func wheels(_ img: CIImage, _ e: Effects) -> CIImage {
        guard let wheelKernel, !img.extent.isEmpty else { return img }
        let m = WheelMath(e)
        let args: [CIVector] = (0..<3).map { k in
            CIVector(x: m.color[k].x, y: m.color[k].y, z: m.color[k].z, w: m.light[k])
        }
        let seen: CIImage = img.matchedFromWorkingSpace(to: wideSRGB) ?? img
        guard let done = wheelKernel.apply(extent: img.extent, arguments: [seen] + args) else { return img }
        return done.matchedToWorkingSpace(from: wideSRGB) ?? done
    }

    private static let wideSRGB = CGColorSpace(name: CGColorSpace.extendedSRGB)!

    private static let wheelKernel = CIColorKernel(source: """
    kernel vec4 bomboWheels(__sample s, vec4 low, vec4 mid, vec4 high)
    {
        vec4 p = unpremultiply(s);
        vec3 c = p.rgb;
        vec4 v = vec4(c, dot(c, vec3(0.2126, 0.7152, 0.0722)));
        vec4 a = clamp(v, 0.0, 1.0);
        vec4 b = vec4(1.0) - a;
        vec4 inLow = b * b;
        vec4 inMid = 16.0 * a * a * b * b;
        vec4 inHigh = a * a + 2.0 * max(v - vec4(1.0), vec4(0.0));
        c += inLow.rgb * low.a + inMid.rgb * mid.a + inHigh.rgb * high.a;
        c += inLow.a * low.rgb + inMid.a * mid.rgb + inHigh.a * high.rgb;
        return premultiply(vec4(c, p.a));
    }
    """)

    /// Lens and film effects, applied to the finished canvas.
    static func canvas(_ img: CIImage, _ e: Effects, size: CGSize, frame: Int) -> CIImage {
        guard e.hasCanvasFX else { return img }
        let rect = CGRect(origin: .zero, size: size)
        var out = img
        if e.clarity != 0 || e.texture != 0 { out = detail(out, clarity: e.clarity, texture: e.texture, size: size) }
        if e.aberration > 0 { out = aberration(out, amount: e.aberration, size: size) }
        if e.vignette > 0 {
            let r = hypot(size.width, size.height) / 2
            out = out.applyingFilter("CIVignetteEffect", parameters: [
                "inputCenter": CIVector(x: size.width / 2, y: size.height / 2),
                "inputRadius": r * (1.05 - 0.45 * e.vignette),
                "inputIntensity": e.vignette,
                "inputFalloff": 0.6,
            ])
        }
        if e.halation > 0 {
            out = halation(out, amount: e.halation, radius: e.halationSize, threshold: e.halationThreshold, size: size)
        }
        if e.bloom > 0 { out = bloom(out, amount: e.bloom, size: e.bloomSize, threshold: e.bloomThreshold, canvas: size) }
        if e.grain > 0 { out = grain(out, amount: e.grain, size: e.grainSize, canvas: size, frame: frame) }
        return out.cropped(to: rect)
    }

    /// Texture (fine detail, small radius) and clarity (midtone punch, large radius): unsharp masking up,
    /// a blend towards a blurred copy down. Radii follow the canvas, so a preview and a 4K export look alike.
    static func detail(_ img: CIImage, clarity: Double, texture: Double, size: CGSize) -> CIImage {
        let rect = CGRect(origin: .zero, size: size)
        let short = Double(min(size.width, size.height))
        var out = img
        func soften(_ i: CIImage, sigma: Double, amount: Double) -> CIImage {
            let blurred = i.clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: rect)
            return i.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: blurred,
                                                                        kCIInputTimeKey: min(1, amount)]).cropped(to: rect)
        }
        func sharpen(_ i: CIImage, radius: Double, amount: Double) -> CIImage {
            i.clampedToExtent().applyingFilter("CIUnsharpMask", parameters: [kCIInputRadiusKey: radius,
                                                                            kCIInputIntensityKey: amount]).cropped(to: rect)
        }
        if texture > 0 { out = sharpen(out, radius: short * 0.0025, amount: texture * 1.4) }
        if texture < 0 { out = soften(out, sigma: short * 0.0022, amount: -texture * 0.85) }
        if clarity > 0 { out = sharpen(out, radius: short * 0.03, amount: clarity * 0.55) }
        if clarity < 0 { out = soften(out, sigma: short * 0.012, amount: -clarity * 0.5) }
        return out
    }

    /// Bloom: a soft glow around the bright parts (Core Image's bloom, the look at threshold 0). `size` sets how
    /// far it spreads (0.4 is the original 3 % of the short side). `threshold` keeps that same glow only around parts
    /// brighter than it: the bloomed picture is blended in through a mask made from the (blurred) brightness, which
    /// is all white at 0, so the look changes smoothly from 0 up and never adds anything on top.
    static func bloom(_ img: CIImage, amount: Double, size: Double, threshold: Double, canvas: CGSize) -> CIImage {
        let rect = CGRect(origin: .zero, size: canvas)
        let radius = Double(min(canvas.width, canvas.height)) * (0.005 + 0.0625 * min(max(size, 0), 1))
        let bloomed = img.clampedToExtent().applyingFilter("CIBloom", parameters: [
            kCIInputRadiusKey: radius, kCIInputIntensityKey: amount * 1.1,
        ]).cropped(to: rect)
        let t = min(max(threshold, 0), 1)
        guard t > 0.001 else { return bloomed }
        // mask: 1 where the (spread) brightness is at least the threshold, fading to 0 a little below it
        let w = 0.2
        let lw = CIVector(x: 0.2126 / w, y: 0.7152 / w, z: 0.0722 / w, w: 0)
        let bias = 1 - t / w
        let mask = img.clampedToExtent()
            .applyingGaussianBlur(sigma: radius * 0.5)
            .cropped(to: rect)
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": lw, "inputGVector": lw, "inputBVector": lw,
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                "inputBiasVector": CIVector(x: bias, y: bias, z: bias, w: 0),
            ])
            .applyingFilter("CIColorClamp", parameters: [
                "inputMinComponents": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputMaxComponents": CIVector(x: 1, y: 1, z: 1, w: 1),
            ])
        return bloomed.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: img, kCIInputMaskImageKey: mask,
        ]).cropped(to: rect)
    }

    /// Film halation: the brightest parts glow red-orange into their surroundings. `threshold` sets where the
    /// glow starts (0.5: brightness 0.55 up, the original), `radius` how far it spreads (0.4: 1.4 % of the short
    /// side, the original).
    static func halation(_ img: CIImage, amount: Double, radius: Double, threshold: Double, size: CGSize) -> CIImage {
        let rect = CGRect(origin: .zero, size: size)
        let a = CGFloat(amount)
        let knee = halationKnee(threshold)
        let blur = min(size.width, size.height) * CGFloat(0.002 + 0.03 * min(max(radius, 0), 1))
        let glow = img
            .applyingFilter("CIColorControls", parameters: ["inputSaturation": 0, "inputContrast": 1, "inputBrightness": 0])
            .applyingFilter("CIToneCurve", parameters: [
                "inputPoint0": CIVector(x: 0, y: 0),
                "inputPoint1": CIVector(x: knee[0], y: 0),
                "inputPoint2": CIVector(x: knee[1], y: 0.08),
                "inputPoint3": CIVector(x: knee[2], y: 0.5),
                "inputPoint4": CIVector(x: 1, y: 1),
            ])
            .clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: blur])
            .cropped(to: rect)
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 1.0 * a, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0.3 * a, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 0.12 * a, y: 0, z: 0, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            ])
        return glow.applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: img]).cropped(to: rect)
    }

    /// Where the halation tone curve bends: the start moves with the threshold (0.15 at 0, 0.55 at 0.5, 0.95 at 1),
    /// the other two points keep their place in what's left above it.
    static func halationKnee(_ threshold: Double) -> [CGFloat] {
        let start = 0.15 + 0.8 * min(max(threshold, 0), 1)
        let span = 1 - start
        return [CGFloat(start), CGFloat(start + span * 0.2 / 0.45), CGFloat(start + span * 0.35 / 0.45)]
    }

    /// Red and green pushed outwards from the center, like a cheap lens.
    private static func aberration(_ img: CIImage, amount: Double, size: CGSize) -> CIImage {
        let k = CGFloat(amount) * 0.01
        let cx = size.width / 2, cy = size.height / 2
        func channel(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CIImage {
            img.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: r, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: g, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: b, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            ])
        }
        func scaled(_ i: CIImage, _ s: CGFloat) -> CIImage {
            i.transformed(by: CGAffineTransform(translationX: -cx, y: -cy)
                .concatenating(CGAffineTransform(scaleX: s, y: s))
                .concatenating(CGAffineTransform(translationX: cx, y: cy)))
        }
        let r = scaled(channel(1, 0, 0), 1 + 2 * k)
        let g = scaled(channel(0, 1, 0), 1 + k)
        let b = channel(0, 0, 1)
        // each channel image is opaque and black in the other two channels, so the per-component maximum
        // puts the picture back together with alpha 1 (adding them gave alpha 3, and fixing that afterwards
        // through a color matrix divided the colors by 3: the darkening)
        return b.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: g])
            .applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: r])
            .cropped(to: CGRect(origin: .zero, size: size))
    }

    /// Monochrome noise that changes every frame, soft-light blended.
    /// Film grain: gray (monochrome) noise laid over the picture in Overlay mode, so it lives in the midtones
    /// and leaves pure black and white alone. Its size follows the canvas, so the preview and a 4K export match.
    private static func grain(_ img: CIImage, amount: Double, size: Double, canvas: CGSize, frame: Int) -> CIImage {
        let rect = CGRect(origin: .zero, size: canvas)
        // one grain: 0.07 % to 0.6 % of the short side (about 0.8 to 6.5 px at 1080)
        let short = min(canvas.width, canvas.height)
        let cell = max(0.5, short * (0.0007 + 0.0053 * CGFloat(min(max(size, 0), 1))))
        let h = UInt64(truncatingIfNeeded: frame &* 2_654_435_761)
        let ox = CGFloat(h % 997), oy = CGFloat((h / 997) % 991)
        guard let noise = CIFilter(name: "CIRandomGenerator")?.outputImage else { return img }
        var mono = noise
            .transformed(by: CGAffineTransform(translationX: -ox, y: -oy))
            .transformed(by: CGAffineTransform(scaleX: cell, y: cell))
            .applyingFilter("CIColorMatrix", parameters: [
                // one channel for all three: gray, no color speckles; squeezed around mid-gray (neutral in Overlay)
                "inputRVector": CIVector(x: 0.7, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0.7, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 0.7, y: 0, z: 0, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                "inputBiasVector": CIVector(x: 0.15, y: 0.15, z: 0.15, w: 0),
            ])
        // rounder grains instead of square pixels
        if cell > 1.2 { mono = mono.applyingGaussianBlur(sigma: Double(cell) * 0.35) }
        mono = mono.cropped(to: rect)
        let blended = mono.applyingFilter("CIOverlayBlendMode", parameters: [kCIInputBackgroundImageKey: img]).cropped(to: rect)
        return img.applyingFilter("CIDissolveTransition", parameters: [
            kCIInputTargetImageKey: blended,
            "inputTime": min(1, amount * 0.7),
        ])
    }

    /// Color effects baked into a still (for the live transform overlay).
    static func still(_ image: UIImage, _ e: Effects, _ f: LookFilter? = nil, log: LogCurve? = nil) -> UIImage {
        guard e.hasColor || f != nil, let cg = image.cgImage else { return image }
        if LogCurve.of(f, file: log) != nil {
            let out = LogGrade.apply(LogGrade.frame(cg), e, f, log: log)
            return LogGrade.shown(out).map { UIImage(cgImage: $0) } ?? image
        }
        let out = LogGrade.apply(CIImage(cgImage: cg), e, f, log: log)
        guard let rendered = stillContext.createCGImage(out, from: out.extent) else { return image }
        return UIImage(cgImage: rendered)
    }

    private static let stillContext = CIContext()
}

/// The Shadows / Highlights tone curve (0...1 in, 0...1 out, always rising).
/// Shadows + lifts the dark tones a lot (most around 10 to 30 %), fades out through the mid tones and
/// leaves white alone; black only lifts a little, so the picture doesn't go grey. Shadows - pushes the
/// dark tones down toward black. Highlights is the same curve mirrored onto the bright end:
/// + brightens the bright tones, - pulls them back (recovers a bright sky).
enum ToneLift {
    static func value(_ x: Double, shadows: Double, highlights: Double) -> Double {
        var y = min(max(x, 0), 1)
        if shadows != 0 { y = lift(y, shadows) }
        if highlights != 0 { y = 1 - lift(1 - y, -highlights) }
        return min(max(y, 0), 1)
    }

    /// Brightens (amount > 0) or darkens (amount < 0) the low end: x * (1 + k * (1 - x)^4).
    /// Lifting is up to 3.4x the value in the deepest tones; darkening keeps at least a tenth of it,
    /// so the curve never turns back down.
    private static func lift(_ x: Double, _ amount: Double) -> Double {
        let a = min(max(amount, -1), 1)
        let k = a > 0 ? 2.4 * a : 0.9 * a
        return x * (1 + k * pow(1 - x, 4))
    }
}
