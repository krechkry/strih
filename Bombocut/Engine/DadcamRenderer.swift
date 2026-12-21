import CoreImage
import CoreGraphics

/// EFF-05 Dadcam: the clip's finished picture as if shot on an early 2000s camcorder. All Core Image, and all of
/// it at the camcorder's own resolution (at most 720 lines), so it costs about the same on a 4K clip as on a small
/// one and the preview matches the export. In order, like the light goes through a cheap camera:
/// 1. shrink to 144 ... 720 lines (detail goes mushy)
/// 2. color and a light crush of the deepest shadows (highlights clip only where the original clips)
/// 3. a soft glow on the edges of bright parts (never brighter than the picture) and small star streaks from
///    the points that are fully blown out in the original
/// 4. the dirty lens: smudges lit only where there is light (backlight, bright sky), almost gone in the dark
/// 5. box blur (soft, square edged) and the in camera over-sharpening (hard halos)
/// 6. chroma shift, chromatic aberration and fine noise, then back up to the canvas size (bilinear, soft)
enum DadcamRenderer {
    /// `shapeOnly` (iOS 1.5.2, a layer's see-through edge, `LayerAlpha`): only the shrink, the soft blur and the
    /// fringes (no color, glow, stars, dirt, sharpening or noise): run on the layer's alpha as a gray picture.
    static func render(_ img: CIImage, _ d: DadcamFX, at t: Double, size: CGSize, shapeOnly: Bool = false) -> CIImage {
        let rect = CGRect(origin: .zero, size: size)
        let k = CGFloat(unit(d.strength))
        guard k > 0.001, size.width > 8, size.height > 8 else { return img }
        let s = CGFloat(DadcamLook.workScale(Double(size.width), Double(size.height), d.resolution))
        let low = CGSize(width: size.width * s, height: size.height * s)
        let lowRect = CGRect(origin: .zero, size: low)
        let short = min(low.width, low.height)
        // sizes are set for 480 lines; a smaller camcorder (or a small preview canvas) scales them down, 576 / 720 up
        let px = short / 480

        // 1. shrink (Lanczos averages the detail away instead of aliasing it)
        var out = img.cropped(to: rect)
        if s < 0.999 {
            out = out.clampedToExtent()
                .applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: s, kCIInputAspectRatioKey: 1])
                .cropped(to: lowRect)
        }

        if shapeOnly {
            out = out.clampedToExtent()
                .applyingFilter("CIBoxBlur", parameters: [kCIInputRadiusKey: max(1, 2 * px * k)])
                .cropped(to: lowRect)
            out = fringes(out, k: k, px: px, size: low)
            if s < 0.999 { out = out.clampedToExtent().transformed(by: CGAffineTransform(scaleX: 1 / s, y: 1 / s)) }
            return out.cropped(to: rect)
        }

        let source = out

        // 2. color: a bit more (cheap) saturation, warm or neutral, the deepest shadows crushed
        out = grade(out, d, k: k).cropped(to: lowRect)

        // 3. glow: the bright parts bleed a little over their edges into darker surroundings. Lighten (the
        // brighter of the picture and a small blur of it) at the glow's opacity: a flat area stays as it is and
        // nothing gets brighter than the brightest pixel near it, so it adds no gain and blows nothing out.
        let glow = CGFloat(unit(d.glow)) * k
        if glow > 0.001 {
            let soft = out.clampedToExtent()
                .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: max(1, 3.5 * px)])
            let lighter = soft.applyingFilter("CILightenBlendMode", parameters: [kCIInputBackgroundImageKey: out])
            out = out.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: lighter, kCIInputTimeKey: 0.8 * glow])
                .cropped(to: lowRect)
        }
        let stars = CGFloat(unit(d.stars)) * k
        if stars > 0.001 {
            // Worked out at half the size (cheap; the streaks are soft anyway). Only small lights that are fully
            // blown out in the original (before the color), by brightness (so only white lights star), single
            // bright pixels (grass, noise) already averaged away by the shrink, and nothing where much of the
            // surroundings is blown out too (a big bright area, the sky along the horizon). CIBoxBlur's radius is
            // its whole width.
            let h: CGFloat = 0.5
            let halfRect = CGRect(x: 0, y: 0, width: low.width * h, height: low.height * h)
            // (exactly half with bilinear sampling: each pixel the average of four)
            let small = source.clampedToExtent().transformed(by: CGAffineTransform(scaleX: h, y: h))
            let hot = gained(luma(small), gain: 1 / 0.015, from: 0.985)
            let crowded = gained(hot.applyingFilter("CIBoxBlur", parameters: [kCIInputRadiusKey: max(3, 20 * px)]), gain: 5, from: 0.22)
            let points = hot.applyingFilter("CIMultiplyCompositing", parameters: [
                kCIInputBackgroundImageKey: crowded.applyingFilter("CIColorInvert"),
            ]).cropped(to: halfRect)
            // across, and longer up and down (the CCD's vertical smear under a bright light)
            let across = points.applyingFilter("CIMotionBlur", parameters: [kCIInputRadiusKey: 8 * px, kCIInputAngleKey: 0])
            let down = points.applyingFilter("CIMotionBlur", parameters: [kCIInputRadiusKey: 13 * px, kCIInputAngleKey: CGFloat.pi / 2])
            let streaks = scaled(across, 2.2 * stars)
                .applyingFilter("CILinearDodgeBlendMode", parameters: [kCIInputBackgroundImageKey: scaled(down, 2.8 * stars)])
                .transformed(by: CGAffineTransform(scaleX: 1 / h, y: 1 / h))
            out = add(streaks, to: out, lowRect)
        }

        // 4. the dirty lens, lit by the light in the picture
        let dirt = CGFloat(unit(d.dirt)) * k
        if dirt > 0.001 {
            out = add(lensDirt(out, amount: Double(dirt), size: low), to: out, lowRect)
        }

        // 5. soft, square edged blur, then the camera's sharpening on top of it
        out = out.clampedToExtent()
            .applyingFilter("CIBoxBlur", parameters: [kCIInputRadiusKey: max(1, 2 * px * k)])
        let sharp = CGFloat(unit(d.sharpen)) * k
        if sharp > 0.001 {
            out = out.applyingFilter("CIUnsharpMask", parameters: [kCIInputRadiusKey: max(1, 2.4 * px), kCIInputIntensityKey: 2.2 * sharp])
        }
        out = out.cropped(to: lowRect)

        // 6. colors a pixel off and fringed toward the edges, fine noise
        out = fringes(out, k: k, px: px, size: low)
        out = noise(out, k: k, frame: Int((t * 30).rounded(.down)), size: low)

        // back to the canvas size: bilinear, so the low resolution reads as soft, not as blocks
        if s < 0.999 {
            out = out.clampedToExtent().transformed(by: CGAffineTransform(scaleX: 1 / s, y: 1 / s))
        }
        return out.cropped(to: rect)
    }

    // MARK: Parts (internal for the tests)

    /// Saturation and color cast, then the shadow crush (DadcamLook.clip): one color pass. Warm only takes away
    /// (less blue, a touch less green), so it never pushes a channel over white.
    static func grade(_ img: CIImage, _ d: DadcamFX, k: CGFloat) -> CIImage {
        let c = DadcamLook.clip(Double(k))
        let g = CGFloat(1 / (c.white - c.black)), b = -CGFloat(c.black) * g
        let warm = d.color == .warm
        let r = g, gr = g * (warm ? 1 - 0.01 * k : 1), bl = g * (warm ? 1 - 0.07 * k : 1)
        return img
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1 + 0.08 * k])
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: r, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: gr, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: bl, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                "inputBiasVector": CIVector(x: b, y: b, z: b, w: 0),
            ])
            .applyingFilter("CIColorClamp")
    }

    /// The lens dirt layer to add on top: smudges (box blurred into soft rectangles) times the light around them,
    /// plus a thin haze of the same light (the flare veil over the whole dirty glass). Black where it is dark.
    static func lensDirt(_ img: CIImage, amount: Double, size: CGSize) -> CIImage {
        let rect = CGRect(origin: .zero, size: size)
        let a = CGFloat(unit(amount))
        let short = min(size.width, size.height)
        // the light: worked out at an eighth of the size (cheap), spread wide. Two parts: a bright picture overall
        // (backlight, sky), and the blown out parts (a sun, a lamp) lighting the glass around them even in the dark.
        // (CIBoxBlur's radius is its whole width.)
        let q: CGFloat = 0.125
        // (bilinear: what it misses between samples the wide blur after it does not care about)
        let tiny = img.clampedToExtent().transformed(by: CGAffineTransform(scaleX: q, y: q))
        func spread(_ i: CIImage) -> CIImage {
            i.applyingFilter("CIBoxBlur", parameters: [kCIInputRadiusKey: max(2, short * q * 0.3)])
                .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: short * q * 0.06])
        }
        let overall = gained(spread(tiny), gain: 1.4, from: 0.6)
        let around = gained(spread(highlights(tiny, from: 0.9)), gain: 6, from: 0)
        let lit = around.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: overall])
            .transformed(by: CGAffineTransform(scaleX: 1 / q, y: 1 / q))
            .cropped(to: rect)
        guard let smudges = dirtTexture(size) else { return scaled(lit, 0.08 * a).cropped(to: rect) }
        let veil = smudges.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: lit])
        return scaled(veil, 0.45 * a).cropped(to: rect)
    }

    // MARK: Helpers

    private static func unit(_ x: Double) -> Double { min(max(x, 0), 1) }

    /// Only what is above `from`, stretched back to 0...1 (keeps its color). Opaque, infinite.
    private static func highlights(_ img: CIImage, from: CGFloat) -> CIImage {
        gained(img.clampedToExtent(), gain: 1 / (1 - from), from: from)
    }

    /// Brightness as gray (Rec. 709 weights).
    private static func luma(_ img: CIImage) -> CIImage {
        let w = CIVector(x: 0.2126, y: 0.7152, z: 0.0722, w: 0)
        return img.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": w, "inputGVector": w, "inputBVector": w, "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
        ])
    }

    private static func gained(_ img: CIImage, gain: CGFloat, from: CGFloat) -> CIImage {
        img.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: gain, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: gain, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: gain, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputBiasVector": CIVector(x: -from * gain, y: -from * gain, z: -from * gain, w: 0),
        ]).applyingFilter("CIColorClamp")
    }

    /// The color times `x` (stays opaque).
    private static func scaled(_ img: CIImage, _ x: CGFloat) -> CIImage {
        img.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: x, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: x, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: x, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
        ])
    }

    /// Light added on top (linear dodge keeps the picture opaque, unlike plain addition).
    private static func add(_ layer: CIImage, to img: CIImage, _ rect: CGRect) -> CIImage {
        layer.cropped(to: rect)
            .applyingFilter("CILinearDodgeBlendMode", parameters: [kCIInputBackgroundImageKey: img])
            .applyingFilter("CIColorClamp")
            .cropped(to: rect)
    }

    /// Red a pixel to the right and a little bigger, blue a little smaller (fringes grow toward the edges).
    private static func fringes(_ img: CIImage, k: CGFloat, px: CGFloat, size: CGSize) -> CIImage {
        let rect = CGRect(origin: .zero, size: size)
        let src = img.clampedToExtent()
        func channel(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CIImage {
            src.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: r, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: g, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: b, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            ])
        }
        func grown(_ i: CIImage, _ z: CGFloat, dx: CGFloat) -> CIImage {
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            return i.transformed(by: CGAffineTransform(translationX: -c.x, y: -c.y)
                .concatenating(CGAffineTransform(scaleX: z, y: z))
                .concatenating(CGAffineTransform(translationX: c.x + dx, y: c.y)))
        }
        let ca = 0.006 * k
        let red = grown(channel(1, 0, 0), 1 + ca, dx: 1.2 * px * k)
        let blue = grown(channel(0, 0, 1), 1 - ca * 0.7, dx: -0.4 * px * k)
        return channel(0, 1, 0)
            .applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: red])
            .applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: blue])
            .cropped(to: rect)
    }

    /// Fine gray sensor noise, a new pattern each frame (the same frame always gets the same one).
    private static func noise(_ img: CIImage, k: CGFloat, frame: Int, size: CGSize) -> CIImage {
        let rect = CGRect(origin: .zero, size: size)
        guard let random = CIFilter(name: "CIRandomGenerator")?.outputImage else { return img }
        let h = UInt64(truncatingIfNeeded: frame &* 2_654_435_761)
        let amp = 0.11 * k
        let gray = random
            .transformed(by: CGAffineTransform(translationX: -CGFloat(h % 997), y: -CGFloat((h / 997) % 991)))
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: amp, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: amp, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: amp, y: 0, z: 0, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                "inputBiasVector": CIVector(x: 0.5 - amp / 2, y: 0.5 - amp / 2, z: 0.5 - amp / 2, w: 0),
            ])
            .cropped(to: rect)
        return gray.applyingFilter("CISoftLightBlendMode", parameters: [kCIInputBackgroundImageKey: img]).cropped(to: rect)
    }

    // MARK: The dirt texture

    private static let lock = NSLock()
    private static let bakeContext = CIContext(options: [.workingColorSpace: NSNull(), .cacheIntermediates: false])
    nonisolated(unsafe) private static var textures: [String: CIImage] = [:]

    /// The dirt on the glass at this size, ready to multiply by the light: always the same (fixed seed), drawn and
    /// blurred once and kept (a few at most, each at most 720 lines, so about 1 MB each). Big faint smudges, a fingerprint and dust specks; procedural,
    /// no outside images.
    static func dirtTexture(_ size: CGSize) -> CIImage? {
        let w = Int(size.width.rounded()), h = Int(size.height.rounded())
        guard w > 4, h > 4, w <= 4096, h <= 4096 else { return nil }
        let key = "\(w)x\(h)"
        lock.lock()
        if let hit = textures[key] { lock.unlock(); return hit }
        lock.unlock()
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        var seed: UInt64 = 0x5DADCA11
        func r() -> CGFloat {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return CGFloat((seed >> 33) % 100_000) / 100_000
        }
        let W = CGFloat(w), H = CGFloat(h), S = min(W, H)
        // big faint smudges (greasy patches)
        for _ in 0..<26 {
            let rad = S * (0.05 + 0.15 * r())
            let c = CGPoint(x: W * r(), y: H * r())
            let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceGray(),
                               colors: [CGColor(gray: 0.25 + 0.45 * r(), alpha: 1), CGColor(gray: 0, alpha: 1)] as CFArray,
                               locations: [0, 1])!
            ctx.saveGState()
            ctx.setBlendMode(.lighten)
            ctx.translateBy(x: c.x, y: c.y)
            ctx.rotate(by: r() * .pi)
            ctx.scaleBy(x: 1, y: 0.4 + 0.6 * r())
            ctx.drawRadialGradient(g, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: rad, options: [])
            ctx.restoreGState()
        }
        // a fingerprint: a few arcs together
        let fp = CGPoint(x: W * (0.2 + 0.6 * r()), y: H * (0.2 + 0.6 * r()))
        ctx.setStrokeColor(gray: 0.55, alpha: 1)
        ctx.setLineWidth(max(1, S * 0.006))
        for i in 0..<9 {
            ctx.addArc(center: fp, radius: S * (0.012 + 0.011 * CGFloat(i)), startAngle: 0.3 + r() * 0.4,
                       endAngle: 2.6 + r() * 0.6, clockwise: false)
            ctx.strokePath()
        }
        // dust specks (become little bright squares when the light is behind them)
        for _ in 0..<70 {
            let rad = max(0.8, S * (0.002 + 0.007 * r() * r()))
            ctx.setFillColor(gray: 0.6 + 0.4 * r(), alpha: 1)
            ctx.fillEllipse(in: CGRect(x: W * r() - rad, y: H * r() - rad, width: rad * 2, height: rad * 2))
        }
        guard let cg = ctx.makeImage() else { return nil }
        // blurred into soft rectangles (a box kernel, like the camera's out of focus shapes), brightened, plus an
        // even film of grime (the haze); baked once, so a frame only multiplies it by the light
        let rect = CGRect(x: 0, y: 0, width: W, height: H)
        let soft = CIImage(cgImage: cg, options: [.colorSpace: NSNull()]).clampedToExtent()
            .applyingFilter("CIBoxBlur", parameters: [kCIInputRadiusKey: max(1, S * 0.04)])
            .applyingFilter("CIBoxBlur", parameters: [kCIInputRadiusKey: max(1, S * 0.012)])
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 1.6, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 1.6, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 1.6, y: 0, z: 0, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                "inputBiasVector": CIVector(x: 0.14, y: 0.14, z: 0.14, w: 0),
            ])
            .applyingFilter("CIColorClamp")
            .cropped(to: rect)
        guard let baked = bakeContext.createCGImage(soft, from: rect, format: .RGBA8, colorSpace: nil) else { return nil }
        let img = CIImage(cgImage: baked, options: [.colorSpace: NSNull()])
        lock.lock()
        if textures.count > 6 { textures.removeAll() }
        textures[key] = img
        lock.unlock()
        return img
    }
}
