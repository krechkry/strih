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
            ])?.outputImage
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
        return m.cropped(to: area)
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
    }

    /// The looks of a whole finished picture, in their order (VHS, Dadcam, Low Quality, Lens Blur, Helios, Gaussian
    /// Blur, Invert Color): a clip's,
    /// a Stack's or what an adjustment layer covers (iOS 1.5 24). Other kinds are left to their own step.
    /// `memo`/`t`: the layer's name and the frame's time, for `BokehRenderer` (nil: no subject mask kept).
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
            func shook(_ u: Double) -> CIImage {
                FrameCompositor.place(img, prefTransform: .identity, fill: false,
                                      transform: shaken(still, sh, at: u, size: size), in: size)
            }
            let times = shutterTimes(local, shutter: sh.shutter, preview: preview) { a, b in
                let p = shaken(still, sh, at: a, size: size), q = shaken(still, sh, at: b, size: size)
                return pixels(dx: q.x - p.x, dy: q.y - p.y, turn: q.rotation - p.rotation, zoom: q.scale - p.scale, size: size)
            }
            let moved = sh.shutter > 1 ? average(times.map(shook)) : shook(local)
            image = moved.composited(over: CIImage(color: StackStore.shared.background).cropped(to: frame)).cropped(to: frame)
        }
        return frameLooks(image, fxs, at: local, size: size, preview: preview, memo: memo, t: t).cropped(to: frame)
    }


    /// The finished clip picture (the whole frame) as if played from a VHS tape. All of it in Core Image, a handful
    /// of passes: soft sideways detail, colors bleeding to the right, a wobble and a few torn lines, the tracking
    /// band, tape static, scanlines and the VCR's screen text. `t`: seconds into the clip (the tape look changes
    /// 30 times a second, like the real thing).
    /// `shapeOnly` (iOS 1.5.2, a layer's see-through edge, `LayerAlpha`): only what blurs and moves the picture
    /// (the soft detail, the bleeding colors, the wobble and tears, the tracking band's shifts), no static, lines or
    /// screen text: run on the layer's alpha as a gray picture, it gives the shape the look moves the edge to.
    static func vhs(_ img: CIImage, _ v: VHSFX, at t: Double, size: CGSize, shapeOnly: Bool = false) -> CIImage {
        let rect = CGRect(origin: .zero, size: size)
        let k = CGFloat(unit(v.intensity))
        guard k > 0.001, size.width > 8, size.height > 8 else { return img }
        let w = size.width, h = size.height
        let frame = Int((t * 30).rounded(.down))
        var out = img.clampedToExtent()

        // little detail sideways (VHS has about a third of the sharpness of DVD across the picture)
        let soft = w * 0.0022 * k
        if soft > 0.4 {
            out = out.applyingFilter("CIMotionBlur", parameters: [kCIInputRadiusKey: soft, kCIInputAngleKey: 0])
        }

        // colors bleeding: red pushed and smeared to the right, blue a little to the left
        let bleed = w * 0.007 * CGFloat(unit(v.bleed)) * k
        if bleed > 0.4 {
            func channel(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CIImage {
                out.applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: r, y: 0, z: 0, w: 0),
                    "inputGVector": CIVector(x: 0, y: g, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: b, w: 0),
                    "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                ])
            }
            let red = channel(1, 0, 0).transformed(by: CGAffineTransform(translationX: bleed, y: 0))
                .applyingFilter("CIMotionBlur", parameters: [kCIInputRadiusKey: bleed * 1.5, kCIInputAngleKey: 0])
            let blue = channel(0, 0, 1).transformed(by: CGAffineTransform(translationX: -bleed * 0.5, y: 0))
                .applyingFilter("CIMotionBlur", parameters: [kCIInputRadiusKey: bleed, kCIInputAngleKey: 0])
            // each channel alone is opaque and black in the other two: the per-channel maximum puts them together
            out = channel(0, 1, 0)
                .applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: red])
                .applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: blue])
        }

        // the picture wobbles a little sideways, and now and then a few lines tear off
        let jit = CGFloat(unit(v.jitter)) * k
        if jit > 0.001 {
            let wobble = CGFloat(rand(frame, 1) - 0.5) * w * 0.004 * jit
            out = out.transformed(by: CGAffineTransform(translationX: wobble, y: 0))
            let tears = Int(rand(frame, 2) * 3.0 * Double(jit) + 0.35)
            for n in 0..<tears {
                let y = CGFloat(rand(frame, 10 + n)) * h
                let band = h * CGFloat(0.006 + 0.03 * rand(frame, 20 + n))
                let dx = CGFloat(rand(frame, 30 + n) - 0.5) * w * 0.05 * jit
                let strip = out.transformed(by: CGAffineTransform(translationX: dx, y: 0))
                    .cropped(to: CGRect(x: 0, y: y, width: w, height: band))
                out = strip.composited(over: out)
            }
        }

        // the tracking band: a strip near the bottom where the picture tears and the static is thick
        if v.tracking {
            let a = CGFloat(unit(v.trackingAmount)) * k
            if a > 0.001 {
                let bandH = h * (0.035 + 0.07 * a)
                // it drifts up and down slowly, sometimes higher up
                let drift = 0.5 + 0.5 * sin(t * 0.8) * cos(t * 0.31)
                let y0 = h * 0.01 + h * 0.14 * CGFloat(drift)
                let rows = 5
                for r in 0..<rows {
                    let ry = y0 + bandH * CGFloat(r) / CGFloat(rows)
                    let dx = CGFloat(rand(frame, 40 + r) - 0.3) * w * 0.06 * a
                    let strip = out.transformed(by: CGAffineTransform(translationX: dx, y: 0))
                        .cropped(to: CGRect(x: 0, y: ry, width: w, height: bandH / CGFloat(rows) + 1))
                    out = strip.composited(over: out)
                }
                if !shapeOnly, let streaks = streaks(frame: frame, size: size, density: 0.88 - 0.1 * Double(a), salt: 7) {
                    let inBand = streaks.cropped(to: CGRect(x: 0, y: y0, width: w, height: bandH))
                        .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.9 * a)])
                    out = inBand.applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: out])
                }
            }
        }

        out = out.cropped(to: rect)
        if shapeOnly { return out }

        // tape static: fine gray noise all over, plus a few bright streaks
        let nz = CGFloat(unit(v.noise)) * k
        if nz > 0.001, let random = CIFilter(name: "CIRandomGenerator")?.outputImage {
            let h64 = UInt64(truncatingIfNeeded: frame &* 2_654_435_761)
            let cell = max(1, h / 400)
            let gray = random
                .transformed(by: CGAffineTransform(translationX: -CGFloat(h64 % 997), y: -CGFloat((h64 / 997) % 991)))
                .transformed(by: CGAffineTransform(scaleX: cell * 2.5, y: cell))
                .applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: 0.6, y: 0, z: 0, w: 0),
                    "inputGVector": CIVector(x: 0.6, y: 0, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0.6, y: 0, z: 0, w: 0),
                    "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                    "inputBiasVector": CIVector(x: 0.2, y: 0.2, z: 0.2, w: 0),
                ])
                .cropped(to: rect)
            let noisy = gray.applyingFilter("CIOverlayBlendMode", parameters: [kCIInputBackgroundImageKey: out]).cropped(to: rect)
            out = out.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: noisy, kCIInputTimeKey: min(1, nz * 0.6)])
            if let streaks = streaks(frame: frame, size: size, density: 0.985 - 0.012 * Double(nz), salt: 3) {
                let faint = streaks.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.55 * nz)])
                out = faint.applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: out])
            }
            out = out.cropped(to: rect)
        }

        // scanlines: about 240 dark lines across the picture (never thinner than 2 pixels a pair)
        let sl = CGFloat(unit(v.scanlines)) * k
        if sl > 0.001 {
            let pair = max(2, h / 240)
            let dark = 1 - 0.45 * sl
            let lines = CIFilter(name: "CIStripesGenerator", parameters: [
                "inputCenter": CIVector(x: 0, y: 0),
                "inputColor0": CIColor(red: dark, green: dark, blue: dark),
                "inputColor1": CIColor(red: 1, green: 1, blue: 1),
                "inputWidth": pair / 2,
                "inputSharpness": 0.4,
            ])?.outputImage?
                .transformed(by: CGAffineTransform(rotationAngle: .pi / 2))
                .cropped(to: rect)
            if let lines {
                out = lines.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: out]).cropped(to: rect)
            }
        }

        // the VCR's screen text: PLAY / REC top left, the date bottom right
        let textH = h * 0.05
        let pad = CGPoint(x: w * 0.07, y: h * 0.07)
        if v.text != .off {
            // REC's dot blinks once a second
            let label = v.text == .play ? "PLAY \u{25B6}" : (Int(t * 2) % 2 == 0 ? "\u{25CF} REC" : "  REC")
            if let osd = osdText(label, height: textH) {
                out = osd.transformed(by: CGAffineTransform(translationX: pad.x, y: h - pad.y - osd.extent.height))
                    .composited(over: out)
            }
        }
        if v.date, let osd = osdText(dateStamp(), height: textH) {
            out = osd.transformed(by: CGAffineTransform(translationX: w - pad.x - osd.extent.width, y: pad.y))
                .composited(over: out)
        }
        return out.cropped(to: rect)
    }

    private static func unit(_ x: Double) -> Double { min(max(x, 0), 1) }

    /// A number in 0..<1 for this frame and slot: the same every time the frame is drawn (preview = export).
    private static func rand(_ frame: Int, _ slot: Int) -> Double {
        var h = UInt64(bitPattern: Int64(frame &* 73_856_093 ^ slot &* 19_349_663))
        h ^= h >> 33
        h = h &* 0xff51afd7ed558ccd
        h ^= h >> 33
        h = h &* 0xc4ceb9fe1a85ec53
        h ^= h >> 33
        return Double(h % 1_000_000) / 1_000_000
    }

    /// White horizontal streaks where the noise is above `density` (0.98: a few, 0.85: many), new every frame.
    private static func streaks(frame: Int, size: CGSize, density: Double, salt: Int) -> CIImage? {
        guard let random = CIFilter(name: "CIRandomGenerator")?.outputImage else { return nil }
        let rect = CGRect(origin: .zero, size: size)
        let h64 = UInt64(truncatingIfNeeded: (frame &+ salt &* 7_919) &* 2_654_435_761)
        let gain = CGFloat(1 / max(1 - density, 0.002))
        let bias = -CGFloat(density) * gain
        let cellY = max(1, size.height / 300)
        return random
            .transformed(by: CGAffineTransform(translationX: -CGFloat(h64 % 997), y: -CGFloat((h64 / 997) % 991)))
            .transformed(by: CGAffineTransform(scaleX: size.width / 18, y: cellY))
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: gain, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: gain, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: gain, y: 0, z: 0, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                "inputBiasVector": CIVector(x: bias, y: bias, z: bias, w: 0),
            ])
            .applyingFilter("CIColorClamp")
            .applyingFilter("CIMotionBlur", parameters: [kCIInputRadiusKey: size.width * 0.01, kCIInputAngleKey: 0])
            .cropped(to: rect)
    }

    private static let osdLock = NSLock()
    nonisolated(unsafe) private static var osdCache: [String: CIImage] = [:]

    /// VCR screen text: white blocky letters with a hard dark shadow, made once per text and size.
    private static func osdText(_ text: String, height: CGFloat) -> CIImage? {
        let key = "\(text)|\(Int(height))"
        osdLock.lock()
        if let hit = osdCache[key] { osdLock.unlock(); return hit }
        osdLock.unlock()
        let font = UIFont.monospacedSystemFont(ofSize: max(8, height), weight: .heavy)
        let shadow = NSShadow()
        shadow.shadowColor = UIColor.black.withAlphaComponent(0.8)
        shadow.shadowOffset = CGSize(width: height * 0.06, height: height * 0.06)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.white, .shadow: shadow, .kern: height * 0.06]
        let str = NSAttributedString(string: text, attributes: attrs)
        let box = str.size()
        let canvas = CGSize(width: ceil(box.width + height * 0.2), height: ceil(box.height + height * 0.2))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let picture = UIGraphicsImageRenderer(size: canvas, format: format).image { _ in str.draw(at: .zero) }
        guard let cg = picture.cgImage else { return nil }
        let img = CIImage(cgImage: cg)
        osdLock.lock()
        if osdCache.count > 16 { osdCache.removeAll() }
        osdCache[key] = img
        osdLock.unlock()
        return img
    }

    private static let dateFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "MMM. d yyyy"
        return f
    }()

    /// Today, the way a camcorder stamps it ("NOV. 29 2026").
    private static func dateStamp() -> String {
        osdLock.lock()
        defer { osdLock.unlock() }
        return dateFormat.string(from: Date()).uppercased()
    }
}
