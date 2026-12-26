import CoreImage
import CoreGraphics
import UIKit

/// Draws the clip effects (ClipFX) for the frame compositor. Light on purpose: one Core Image pass for the
/// mosaic, a few placements of the same picture for the shake's motion blur (fewer while editing).
enum FXRenderer {
    /// The clip's placement moved by the shake at `u` seconds into the clip, zoomed in so no edge shows.
    static func shaken(_ base: ClipTransform, _ s: CameraShakeFX, at u: Double, size: CGSize) -> ClipTransform {
        let o = ShakeMotion.offset(s, at: u)
        var t = base
        t.x += o.x
        t.y += o.y
        t.rotation += o.rotation
        t.scale *= ShakeMotion.zoom(s, aspect: Double(size.width / max(size.height, 1)))
        return t
    }

    /// Moments across the shutter around `local` (a 180° shutter at 30 fps stays open 1/60 s). How many depends
    /// on how far the picture travels while the shutter is open (`travel(a, b)`: pixels between moments a and b):
    /// a copy every few pixels, so a fast move blurs into a smooth smear instead of a row of visible copies.
    /// Fewer while editing (keeps the preview fluid), more in the export.
    static func shutterTimes(_ local: Double, shutter: Double, preview: Bool,
                             travel: ((Double, Double) -> Double)? = nil) -> [Double] {
        let open = (1.0 / 30) * min(max(shutter, 0), 360) / 360
        guard open > 0.0001 else { return [local] }
        let a = local - open / 2, b = local + open / 2
        // through the middle too: a move that speeds up or turns around still counts its whole path
        let n = shutterSamples(travel.map { $0(a, local) + $0(local, b) } ?? 0, preview: preview)
        return (0..<n).map { k in a + open * Double(k) / Double(n - 1) }
    }

    /// Sub-frames for a move of `pixels` across the open shutter: one copy per 4 px while editing (3 to 16),
    /// per 1.5 px in the export (7 to 64).
    static func shutterSamples(_ pixels: Double, preview: Bool) -> Int {
        let step = preview ? 4.0 : 1.5
        let lo = preview ? 3 : 7, hi = preview ? 16 : 64
        guard pixels.isFinite, pixels > 0 else { return lo }
        return min(max(Int((pixels / step).rounded(.up)) + 1, lo), hi)
    }

    /// Pixels the frame's edge moves between two placements: the shift plus what turning and zooming move a corner.
    static func pixels(dx: Double, dy: Double, turn: Double = 0, zoom: Double = 0, size: CGSize) -> Double {
        let w = Double(size.width), h = Double(size.height)
        let corner = hypot(w, h) / 2
        return hypot(dx * w, dy * h) + abs(turn) * corner + abs(zoom) * corner
    }

    /// The pictures averaged (motion blur from sub-frames).
    static func average(_ images: [CIImage]) -> CIImage {
        guard let first = images.first else { return CIImage.empty() }
        guard images.count > 1 else { return first }
        let w = CGFloat(1) / CGFloat(images.count)
        // Core Image's color matrix works on un-premultiplied color and premultiplies after it: scaling only the
        // alpha scales the whole pixel by w (scaling the color too made it w * w, the picture 1/n as bright)
        func part(_ i: CIImage) -> CIImage {
            i.applyingFilter("CIColorMatrix", parameters: [
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: w),
            ])
        }
        // added in pairs (a balanced tree), so 64 sub-frames stay a shallow filter graph instead of a 64 deep chain
        var level = images.map(part)
        while level.count > 1 {
            var next: [CIImage] = []
            next.reserveCapacity((level.count + 1) / 2)
            var k = 0
            while k + 1 < level.count {
                next.append(level[k + 1].applyingFilter("CIAdditionCompositing",
                                                        parameters: [kCIInputBackgroundImageKey: level[k]]))
                k += 2
            }
            if k < level.count { next.append(level[k]) }
            level = next
        }
        return level[0]
    }

    /// EFF-06 Drop Shadow: the placed picture (its alpha: crop, zoomed out, moving) cast as a soft shadow in the
    /// shadow's color, moved the way it falls, under the picture. `scale`: how big the picture is drawn, so the
    /// shadow grows and shrinks with it like the one under a text.
    static func dropShadow(_ img: CIImage, _ s: DropShadowFX, scale: Double, size: CGSize) -> CIImage {
        let ext = img.extent
        let a = CGFloat(unit(s.opacity) * unit(s.color.a))
        guard a > 0.001, !ext.isEmpty, size.width > 1, size.height > 1 else { return img }
        let g = s.geometry(size: size, scale: scale)
        // the picture's shape in one color (Core Image's color matrix works on un-premultiplied color: the bias
        // sets the color, the alpha keeps the shape)
        var shadow = img.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: a),
            "inputBiasVector": CIVector(x: CGFloat(unit(s.color.r)), y: CGFloat(unit(s.color.g)), z: CGFloat(unit(s.color.b)), w: 0),
        ])
        if g.radius > 0.3 {
            shadow = shadow.applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: min(g.radius, 200)])
        }
        shadow = shadow.transformed(by: CGAffineTransform(translationX: g.dx, y: g.dy))
        return img.composited(over: shadow)
    }

    /// iOS 1.5 07 Contact Shadow: the picture standing on a floor, its shadow under it (see `contactShadowOnly`).
    static func contactShadow(_ img: CIImage, _ s: ContactShadowFX, size: CGSize) -> CIImage {
        guard let shadow = contactShadowOnly(of: img, s, size: size) else { return img }
        return img.composited(over: shadow)
    }

    /// The contact shadow alone for `shape` (its alpha, placed on the canvas, all of it: a part outside the frame
    /// casts too, iOS 1.5.2 27): flipped (or laid back) at its lowest
    /// point, squashed and leaned (`ContactShadowFX.transform`), black, fading and getting softer toward its far end.
    /// nil when there is nothing to cast (no shape on the canvas, no opacity).
    static func contactShadowOnly(of shape: CIImage, _ s: ContactShadowFX, size: CGSize) -> CIImage? {
        let a = CGFloat(unit(s.opacity))
        let frame = CGRect(origin: .zero, size: size)
        guard a > 0.001, size.width > 1, size.height > 1,
              let span = ContactFloor.span(shape, in: frame), span.top - span.floor > 1 else { return nil }
        let height = span.top - span.floor
        // the shape in black, all of it, also what is outside the frame (only what is above the floor: a soft edge
        // below it would flip up into the object)
        let area = ContactFloor.area(shape, in: frame)
        var shadow = shape
            .cropped(to: CGRect(x: area.minX, y: span.floor, width: area.width, height: height))
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: a),
            ])
            .transformed(by: s.transform(floor: span.floor))
        let tip = s.tip(floor: span.floor, height: height)
        guard abs(tip - span.floor) > 0.5 else { return nil }
        // fading toward the far end (the same at every height: the gradient runs straight up or down)
        let keep = CGFloat(1 - unit(s.fade))
        if keep < 0.999 {
            let fade = CIFilter(name: "CILinearGradient", parameters: [
                "inputPoint0": CIVector(x: 0, y: span.floor),
                "inputPoint1": CIVector(x: 0, y: tip),
                "inputColor0": CIColor(red: 1, green: 1, blue: 1, alpha: 1),
                "inputColor1": CIColor(red: 1, green: 1, blue: 1, alpha: keep),
            ])?.outputImage
            if let fade { shadow = shadow.applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: fade]) }
        }
        // softer away from the contact: a sixth of the blur where it touches, all of it at the far end
        let radius = s.radius(height: height, side: Double(min(size.width, size.height)))
        if radius > 0.3 {
            let ramp = CIFilter(name: "CILinearGradient", parameters: [
                "inputPoint0": CIVector(x: 0, y: span.floor),
                "inputPoint1": CIVector(x: 0, y: tip),
                "inputColor0": CIColor(red: 0.17, green: 0.17, blue: 0.17, alpha: 1),
                "inputColor1": CIColor(red: 1, green: 1, blue: 1, alpha: 1),
            ])?.outputImage?.maskLevel
            if let ramp {
                shadow = shadow.applyingFilter("CIMaskedVariableBlur", parameters: [
                    "inputMask": ramp, kCIInputRadiusKey: min(radius, 150)])
            }
        }
        return shadow.cropped(to: frame)
    }

    /// The clip's picture in squares (a tenth of a percent to 8 % of its width each): the old Mosaic Blur, and
    /// Censor Blur's Squares.
    static func mosaic(_ img: CIImage, blockSize: Double) -> CIImage {
        let ext = img.extent
        guard ext.width.isFinite, ext.height.isFinite, ext.width > 1, ext.height > 1 else { return img }
        let block = max(2, ext.width * (0.006 + 0.074 * min(max(blockSize, 0), 1)))
        return img.clampedToExtent()
            .applyingFilter("CIPixellate", parameters: [
                kCIInputScaleKey: block,
                kCIInputCenterKey: CIVector(x: ext.midX, y: ext.midY),
            ])
            .cropped(to: ext)
    }

    // MARK: Censor Blur (iOS 1.5 09)

    /// The whole picture censored (squares or blur), before any area.
    static func censored(_ img: CIImage, _ c: CensorFX) -> CIImage {
        let ext = img.extent
        guard ext.width.isFinite, ext.height.isFinite, ext.width > 1, ext.height > 1 else { return img }
        switch c.style {
        case .pixels:
            return mosaic(img, blockSize: c.blockSize)
        case .blur:
            let side = min(ext.width, ext.height)
            let radius = max(2, side * (0.01 + 0.07 * min(max(c.blockSize, 0), 1)))
            return img.clampedToExtent().applyingGaussianBlur(sigma: radius).cropped(to: ext)
        }
    }

    /// Censor Blur on an upright picture whose extent starts at 0, 0 (`size` big): the whole of it, or only its
    /// areas (drawn box, faces) and the people in it (`people`: their cut-out, white = person, or nil).
    static func censor(_ img: CIImage, _ c: CensorFX, regions: [CensorRegion], people: CIImage?, size: CGSize) -> CIImage {
        if c.coversWhole { return censored(img, c) }
        let frame = CGRect(origin: .zero, size: size)
        guard size.width > 4, size.height > 4 else { return img }
        guard let mask = censorMask(c, regions: regions, people: people, size: size) else { return img }
        let covered = censored(img, c)
        return covered.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: img,
            kCIInputMaskImageKey: mask,
        ]).cropped(to: frame)
    }

    /// Censor stripe: a solid bar over each pair of eyes (on a picture whose extent starts at 0, 0).
    static func eyeBars(_ img: CIImage, _ bars: [EyeBar], color: RGBA) -> CIImage {
        guard !bars.isEmpty else { return img }
        let ext = img.extent
        let fill = CIColor(red: color.r, green: color.g, blue: color.b, alpha: 1)
        var out = img
        for b in bars where b.length > 1 && b.thickness > 1 {
            let bar = CIImage(color: fill)
                .cropped(to: CGRect(x: -b.length / 2, y: -b.thickness / 2, width: b.length, height: b.thickness))
                .transformed(by: CGAffineTransform(rotationAngle: b.angle)
                    .concatenating(CGAffineTransform(translationX: b.center.x, y: b.center.y)))
            out = bar.composited(over: out)
        }
        return out.cropped(to: ext)
    }

    /// White where the picture is covered (areas with their soft edge, people), nil when nothing is.
    static func censorMask(_ c: CensorFX, regions: [CensorRegion], people: CIImage?, size: CGSize) -> CIImage? {
        let frame = CGRect(origin: .zero, size: size)
        let side = Double(min(size.width, size.height))
        let soft = CGFloat(side * 0.06 * min(max(c.feather, 0), 1))
        var mask: CIImage?
        func add(_ m: CIImage) {
            mask = mask.map { m.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: $0]) } ?? m
        }
        for r in regions {
            let px = CensorGeometry.pixels(r.rect, in: size)
            guard px.width >= 1, px.height >= 1, px.intersects(frame) else { continue }
            add(shape(px, ellipse: r.ellipse, soft: soft))
        }
        if let people {
            var m = people
            if soft > 0.5 { m = m.clampedToExtent().applyingGaussianBlur(sigma: Double(soft) * 0.5) }
            add(m.cropped(to: frame))
        }
        guard let mask else { return nil }
        return mask.composited(over: CIImage(color: .black).cropped(to: frame)).cropped(to: frame)
    }

    /// One white shape on black (a rectangle or an ellipse filling `r`), its edge blurred by `soft` pixels
    /// (inward and outward alike, so the shape's middle line stays where it was drawn).
    static func shape(_ r: CGRect, ellipse: Bool, soft: CGFloat) -> CIImage {
        let stretch = max(r.width, r.height) / max(min(r.width, r.height), 1)
        let pad = soft * 3 * stretch + 2
        let area = r.insetBy(dx: -pad, dy: -pad)
        var m: CIImage
        if ellipse {
            // a circle of radius 100 made soft at the edge, then stretched to the box (the edge stays even enough)
            let k = 100 / max(min(r.width, r.height) / 2, 1)
            let e = min(2 * soft * k, 180)
            let r1 = 100 + e / 2 + 0.5
            let g = CIFilter(name: "CIRadialGradient", parameters: [
                "inputCenter": CIVector(x: 0, y: 0),
                "inputRadius0": max(0, 100 - e / 2),
                "inputRadius1": r1,
                "inputColor0": CIColor.white,
                "inputColor1": CIColor.black,
            ])?.outputImage ?? CIImage(color: .white)
            m = g.cropped(to: CGRect(x: -r1 - 2, y: -r1 - 2, width: 2 * r1 + 4, height: 2 * r1 + 4))
                .transformed(by: CGAffineTransform(scaleX: r.width / 200, y: r.height / 200)
                    .concatenating(CGAffineTransform(translationX: r.midX, y: r.midY)))
            m = m.composited(over: CIImage(color: .black).cropped(to: area))
        } else {
            m = CIImage(color: .white).cropped(to: r).composited(over: CIImage(color: .black).cropped(to: area))
            if soft > 0.5 { m = m.clampedToExtent().applyingGaussianBlur(sigma: Double(soft) * 0.5).cropped(to: area) }
        }
        return m.maskLevel.cropped(to: area)
    }

    // MARK: EFF-03 VHS Overlay

    /// Gaussian Blur (iOS 1.5.2): the whole finished picture softened, its edges held (the frame doesn't go dark
    /// at its sides).
    static func gaussian(_ img: CIImage, _ g: GaussianBlurFX, size: CGSize) -> CIImage {
        let sigma = g.sigma(short: Double(min(size.width, size.height)))
        guard sigma > 0.3 else { return img }
        return img.clampedToExtent().applyingGaussianBlur(sigma: min(sigma, 300))
            .cropped(to: CGRect(origin: .zero, size: size))
    }

    /// Invert Color (iOS 1.5.2): the chosen channels (R, G, B) turned to their negative, 1 - c. Only the colors:
    /// CIColorMatrix works on the colors without their alpha (it takes it out and puts it back), so a see-through
    /// part stays see-through and a soft edge keeps its own color, no dark rim.
    static func invert(_ img: CIImage, _ v: InvertColorFX) -> CIImage {
        guard v.any else { return img }
        func k(_ on: Bool) -> CGFloat { on ? -1 : 1 }
        func b(_ on: Bool) -> CGFloat { on ? 1 : 0 }
        return img.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: k(v.red), y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: k(v.green), z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: k(v.blue), w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputBiasVector": CIVector(x: b(v.red), y: b(v.green), z: b(v.blue), w: 0)])
            .invertedAroundWhite(r: v.red, g: v.green, b: v.blue)
    }

    /// The looks of a whole finished picture, in their order (VHS, Dadcam, Low Quality, Lens Blur, Helios, Gaussian
    /// Blur, Invert Color, Wiggle, Paper Texture): a clip's,
    /// a Stack's or what an adjustment layer covers (iOS 1.5 24). Other kinds are left to their own step (the lenses,
    /// Lens distortion and Fisheye, bend the picture before it gets here).
    /// `memo`/`t`: the layer's name and the frame's time, for `BokehRenderer` (nil: no subject mask kept); the name
    /// is also Wiggle's and Paper Texture's seed.
    static func frameLooks(_ img: CIImage, _ fxs: [ClipFX], at local: Double, size: CGSize, preview: Bool,
                           memo: String? = nil, t: Double = 0) -> CIImage {
        var image = img
        for (i, f) in fxs.enumerated() {
            switch f.kind {
            case .vhs: image = vhs(image, f.vhsSettings, at: local, size: size)
            case .dadcam: image = DadcamRenderer.render(image, f.dadcamSettings, at: local, size: size)
            case .lowQuality: image = LowQualityRenderer.render(image, f.lowQualitySettings, at: local, size: size)
            case .gaussianBlur: image = gaussian(image, f.gaussianSettings, size: size)
            case .invertColor: image = invert(image, f.invertSettings)
            case .wiggle: image = WiggleRenderer.render(image, f.wiggleSettings, at: local, size: size, key: memo ?? "", steps: fxs.steps)
            case .paper: image = PaperRenderer.render(image, f.paperSettings, at: local, size: size, key: memo ?? "", steps: fxs.steps)
            default:
                if let b = f.bokeh {
                    image = BokehRenderer.render(image, b, size: size, preview: preview, saving: PowerSaver.on,
                                                 memo: memo.map { "\($0) \(i)" }, at: t)
                }
            }
        }
        return image
    }

    /// An adjustment layer's effects on everything under it (iOS 1.5 24): the whole frame shaken like a camera
    /// (with its motion blur; the edges show the project's background unless Hide edges zooms in), then the looks.
    static func wholeFrame(_ img: CIImage, _ fxs: [ClipFX], at local: Double, size: CGSize, preview: Bool,
                           memo: String? = nil, t: Double = 0) -> CIImage {
        let frame = CGRect(origin: .zero, size: size)
        var image = img
        if let sh = fxs.shake, sh.intensity > 0.001 {
            let still = ClipTransform()
            // (Hide edges on: no edge comes into the picture)
            let whole = sh.autoZoom ? img : img.bounded(to: frame)
            func shook(_ u: Double) -> CIImage {
                FrameCompositor.place(whole, prefTransform: .identity, fill: false,
                                      transform: shaken(still, sh, at: u, size: size), in: size)
            }
            let times = shutterTimes(local, shutter: sh.shutter, preview: preview) { a, b in
                let p = shaken(still, sh, at: a, size: size), q = shaken(still, sh, at: b, size: size)
                return pixels(dx: q.x - p.x, dy: q.y - p.y, turn: q.rotation - p.rotation, zoom: q.scale - p.scale, size: size)
            }
            let moved = sh.shutter > 1 ? average(times.map(shook)) : shook(local)
            image = moved.composited(over: CIImage(color: StackStore.shared.background).cropped(to: frame)).cropped(to: frame)
        }
        // Lens distortion and Fisheye: everything under the layer through that lens
        image = LensRenderer.frame(image, fxs, size: size, ground: StackStore.shared.background)
        return frameLooks(image, fxs, at: local, size: size, preview: preview, memo: memo, t: t).cropped(to: frame)
    }


    /// The finished clip picture (the whole frame) as if played from a VHS tape: `VHSRenderer` (iOS 1.5.2, the whole
    /// chain of a real tape). `t`: seconds into the clip. `shapeOnly`: only what moves and blurs the picture (a
    /// layer's see-through edge, `LayerAlpha`). `whole`: a whole frame (dark edges, the torn bottom strip).
    /// `clock`: the tape's date and time in this frame (`RecordedDate`), nil: today.
    static func vhs(_ img: CIImage, _ v: VHSFX, at t: Double, size: CGSize, shapeOnly: Bool = false, whole: Bool = true,
                    clock: Date? = nil) -> CIImage {
        VHSRenderer.render(img, v, at: t, size: size, shapeOnly: shapeOnly, whole: whole, clock: clock)
    }

    private static func unit(_ x: Double) -> Double { min(max(x, 0), 1) }
}
