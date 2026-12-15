import CoreImage
import CoreGraphics

/// Low Quality (iOS 1.5 17): the picture as a cheap toy digital camera makes it. All Core Image, and all of it at
/// the low resolution, so a strong Pixelation is cheap. In order, like the light goes through such a camera:
/// 1. shrink (Lanczos: the detail is averaged away, it doesn't sparkle)
/// 2. sharpness loss (a soft cheap lens)
/// 3. color loss: colors bleed past the edges, washed out, milky blacks, fewer colors (banding)
/// 4. the in camera over-sharpening (hard halos)
/// 5. sensor noise (a new pattern every frame, the same for the same frame: preview = export)
/// 6. back up with nearest neighbor, so the pixels read as blocks
/// An HDR export works on the encoded HLG picture (0...1), like Dadcam and VHS, so the highlights stay at the top.
enum LowQualityRenderer {
    /// `short`: the canvas's short side measured in this picture's pixels (nil: the picture is the canvas, a clip).
    /// `layer`: the picture has see-through parts (a text, a sticker): they stay see-through, the edges get the
    /// same blocks and softness as the rest.
    static func render(_ img: CIImage, _ q: LowQualityFX, at t: Double, size: CGSize, short: CGFloat? = nil,
                       layer: Bool = false) -> CIImage {
        let rect = CGRect(origin: .zero, size: size)
        guard !q.isOff, size.width > 4, size.height > 4, size.width.isFinite, size.height.isFinite else { return img }
        let canvasShort = Double(short ?? min(size.width, size.height))
        guard canvasShort.isFinite, canvasShort > 1 else { return img }
        let s = LowQualityLook.workScale(pixelation: q.pixelation, short: canvasShort)
        let lw = max(1, (size.width * CGFloat(s)).rounded()), lh = max(1, (size.height * CGFloat(s)).rounded())
        let sx = lw / size.width, sy = lh / size.height
        let lowRect = CGRect(x: 0, y: 0, width: lw, height: lh)
        // the canvas's short side in low pixels: sizes below are set for a 1080 line canvas
        let lowShort = CGFloat(canvasShort) * sy
        func around(_ i: CIImage) -> CIImage { layer ? i : i.clampedToExtent() }

        // 1. shrink
        var out = img.cropped(to: rect)
        if s < 0.999 {
            out = around(out)
                .applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: sy, kCIInputAspectRatioKey: sx / sy])
                .cropped(to: lowRect)
        }

        // 2. sharpness loss
        let blur = CGFloat(LowQualityLook.blurRadius(q.blur, short: canvasShort)) * sy
        if blur > 0.3 {
            out = around(out).applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: blur]).cropped(to: lowRect)
        }
        let shape = out   // a layer's see-through parts as they are now (blocky and soft like the rest)

        // 3. color loss
        let c = LowQualityLook.unit(q.colorLoss)
        if c > 0.01 {
            let k = CGFloat(c)
            // the color (not the brightness) smeared a little past the edges, like a cheap compressor does
            let bleedRadius = max(0.6, k * 5 * lowShort / 1080)
            let smeared = out.clampedToExtent()
                .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: bleedRadius])
                .cropped(to: lowRect)
            out = smeared.applyingFilter("CIColorBlendMode", parameters: [kCIInputBackgroundImageKey: out]).cropped(to: lowRect)
            let lift = CGFloat(LowQualityLook.lift(c))
            out = out
                .applyingFilter("CIColorControls", parameters: [
                    kCIInputSaturationKey: LowQualityLook.saturation(c), kCIInputContrastKey: LowQualityLook.contrast(c),
                ])
                .applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: 1 - lift, y: 0, z: 0, w: 0),
                    "inputGVector": CIVector(x: 0, y: 1 - lift, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: 1 - lift, w: 0),
                    "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                    "inputBiasVector": CIVector(x: lift, y: lift, z: lift, w: 0),
                ])
                .applyingFilter("CIColorPosterize", parameters: ["inputLevels": LowQualityLook.levels(c)])
                .cropped(to: lowRect)
        }

        // 4. over-sharpening
        let sharp = CGFloat(LowQualityLook.unit(q.sharpen))
        if sharp > 0.01 {
            out = around(out)
                .applyingFilter("CIUnsharpMask", parameters: [kCIInputRadiusKey: max(1, 2.5 * lowShort / 1080),
                                                             kCIInputIntensityKey: 2.5 * sharp])
                .cropped(to: lowRect)
        }

        // 5. noise
        let n = CGFloat(LowQualityLook.unit(q.noise))
        if n > 0.01 {
            out = noise(out, amount: n, frame: Int((t * 30).rounded(.down)), rect: lowRect)
        }

        if layer {
            out = out.applyingFilter("CIBlendWithAlphaMask", parameters: [
                kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: lowRect),
                kCIInputMaskImageKey: shape,
            ]).cropped(to: lowRect)
        }

        // 6. back up as blocks
        if s < 0.999 {
            out = out.samplingNearest().transformed(by: CGAffineTransform(scaleX: 1 / sx, y: 1 / sy))
        }
        return out.cropped(to: rect)
    }

    /// Fine noise, mostly in the brightness, a little in the color (soft light, so it shows most in the mid tones).
    static func noise(_ img: CIImage, amount n: CGFloat, frame: Int, rect: CGRect) -> CIImage {
        guard let random = CIFilter(name: "CIRandomGenerator")?.outputImage else { return img }
        let f = abs(frame)
        let shift = CGAffineTransform(translationX: CGFloat((f &* 7919) % 997), y: CGFloat((f &* 104_729) % 991))
        let a = 0.35 * n, ch = 0.4 * a
        let grain = random.transformed(by: shift).cropped(to: rect)
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: a + ch, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: a, y: ch, z: 0, w: 0),
                "inputBVector": CIVector(x: a, y: 0, z: ch, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                "inputBiasVector": CIVector(x: 0.5 - (a + ch) / 2, y: 0.5 - (a + ch) / 2, z: 0.5 - (a + ch) / 2, w: 0),
            ])
            .cropped(to: rect)
        return grain.applyingFilter("CISoftLightBlendMode", parameters: [kCIInputBackgroundImageKey: img]).cropped(to: rect)
    }
}
