import CoreImage
import CoreGraphics

/// Draws the transition looks (CutStyle) for the frame compositor, from the two clips' finished pictures (the
/// whole frame each). Core Image only, a few passes per frame; the same frame always looks the same, so the
/// preview matches the export.
enum CutStyleRenderer {
    /// `local`: seconds into the transition, `length`: how long it is. `mask`: the clip coming in, for the
    /// looks that cut its subject out (Flash Mask, Subject Slide In).
    /// `frame`: how far apart the video's frames are, in seconds (Inverted Frame's red lasts one).
    static func draw(_ s: CutStyle, out: CIImage, into: CIImage, local: Double, length: Double, size: CGSize,
                     preview: Bool, background: CIImage, mask: CutMaskSource? = nil, frame: Double = 1.0 / 30) -> CIImage {
        let rect = CGRect(origin: .zero, size: size)
        guard size.width > 4, size.height > 4 else { return into }
        let len = max(length, 1e-3)
        let p = min(max(local / len, 0), 1)
        let img: CIImage
        switch s.kind {
        case .flash: img = flash(s.flashSettings, out: out, into: into, p: p, size: size)
        case .shake: img = shake(s.shakeSettings, out: out, into: into, local: local, length: len, size: size,
                                 preview: preview, background: background)
        case .lightLeak: img = leak(s.leakSettings, out: out, into: into, p: p, size: size)
        case .glitch: img = glitch(s.glitchSettings, out: out, into: into, p: p, local: local, size: size)
        case .flashMask: img = flashMask(s.flashMaskSettings, out: out, into: into, local: local, length: len, size: size,
                                            source: mask)
        case .invertFrame: img = invertFrame(s.invertSettings, out: out, into: into, local: local, length: len,
                                                frame: frame, size: size)
        case .subjectSlideUp, .subjectSlideDown, .subjectSlideLeft, .subjectSlideRight: img = subjectSlide(s.slideInSettings, out: out, into: into, local: local, length: len,
                                               size: size, preview: preview, background: background, source: mask)
        }
        return img.composited(over: background).cropped(to: rect)
    }

    // MARK: TRANS-01 Flash

    private static func flash(_ f: FlashCut, out: CIImage, into: CIImage, p: Double, size: CGSize) -> CIImage {
        let rect = CGRect(origin: .zero, size: size)
        let pk = min(max(f.peak, 0.1), 0.9)
        // the clips switch at the brightest moment, hidden under the flash
        var img = p < pk ? out : into
        let a = CutStyleCurve.flash(p, peak: pk)
        let glow = a * unit(f.glow)
        if glow > 0.01 {
            img = img.clampedToExtent().applyingFilter("CIBloom", parameters: [
                kCIInputRadiusKey: Double(min(size.width, size.height)) * 0.04,
                kCIInputIntensityKey: glow * 1.5,
            ]).cropped(to: rect)
        }
        let k = a * unit(f.intensity)
        guard k > 0.001 else { return img }
        // brighter first, then over to the flash color
        img = img.applyingFilter("CIExposureAdjust", parameters: ["inputEV": k * 2])
        let color = CIImage(color: CIColor(red: f.color.r, green: f.color.g, blue: f.color.b)).cropped(to: rect)
        return img.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: color,
                                                                      kCIInputTimeKey: min(1, k)]).cropped(to: rect)
    }

    // MARK: TRANS-02 Camera Shake

    /// The shake's move `u` seconds into the transition: offset (canvas fractions), turn (radians), zoom.
    static func shakePose(_ s: ShakeCut, at u: Double, length: Double, aspect: Double)
        -> (dx: Double, dy: Double, turn: Double, zoom: Double) {
        let env = CutStyleCurve.shake(u / max(length, 1e-3))
        let amp = unit(s.intensity) * env
        guard amp > 0.0001 else { return (0, 0, 0, 1) }
        let hz = 6 + unit(s.frequency) * 14
        let reach = 0.06
        let dx = noise(u * hz, s.seed, 0) * reach * amp
        let dy = noise(u * hz * 1.07, s.seed, 1) * reach * amp
        let maxTurn = 4 * Double.pi / 180 * unit(s.rotation)
        let turn = noise(u * hz * 0.8, s.seed, 2) * maxTurn * amp
        // just big enough that no edge shows at this strength (the noise stays within -1...1)
        let a = max(aspect, 1 / max(aspect, 0.01))
        let cover = cos(maxTurn * amp) + a * sin(maxTurn * amp)
        return (dx, dy, turn, (1 + 2 * reach * amp) * cover)
    }

    private static func shake(_ s: ShakeCut, out: CIImage, into: CIImage, local: Double, length: Double, size: CGSize,
                              preview: Bool, background: CIImage) -> CIImage {
        let rect = CGRect(origin: .zero, size: size)
        let aspect = Double(size.width / max(size.height, 1))
        func moved(_ u: Double) -> CIImage {
            // the cut in the middle, at the hardest hit
            let base = u < length / 2 ? out : into
            let o = shakePose(s, at: u, length: length, aspect: aspect)
            guard o.zoom > 1.0001 || abs(o.dx) > 1e-5 || abs(o.dy) > 1e-5 else { return base }
            let cx = size.width / 2, cy = size.height / 2
            let tr = CGAffineTransform(translationX: -cx, y: -cy)
                .concatenating(CGAffineTransform(rotationAngle: CGFloat(o.turn)))
                .concatenating(CGAffineTransform(scaleX: CGFloat(o.zoom), y: CGFloat(o.zoom)))
                .concatenating(CGAffineTransform(translationX: cx + CGFloat(o.dx) * size.width,
                                                 y: cy - CGFloat(o.dy) * size.height))
            return base.transformed(by: tr).composited(over: background).cropped(to: rect)
        }
        guard s.shutter > 1, s.intensity > 0.001 else { return moved(local) }
        // real motion blur: the picture at moments across the shutter, averaged
        let times = FXRenderer.shutterTimes(local, shutter: s.shutter, preview: preview) { a, b in
            let p = shakePose(s, at: min(max(a, 0), length), length: length, aspect: aspect)
            let q = shakePose(s, at: min(max(b, 0), length), length: length, aspect: aspect)
            return FXRenderer.pixels(dx: q.dx - p.dx, dy: q.dy - p.dy, turn: q.turn - p.turn, zoom: q.zoom - p.zoom,
                                     size: size)
        }
        return FXRenderer.average(times.map { moved(min(max($0, 0), length)) }).cropped(to: rect)
    }

    // MARK: TRANS-03 Film Light Leak

    private static func leak(_ l: LeakCut, out: CIImage, into: CIImage, p: Double, size: CGSize) -> CIImage {
        let rect = CGRect(origin: .zero, size: size)
        let w = Double(size.width), h = Double(size.height)
        // the clips swap quickly under the brightest moment
        let swap = smooth((p - 0.44) / 0.12)
        var img = swap <= 0 ? out : (swap >= 1 ? into : out.applyingFilter("CIDissolveTransition", parameters: [
            kCIInputTargetImageKey: into, kCIInputTimeKey: swap]).cropped(to: rect))
        let env = CutStyleCurve.flash(p, peak: 0.5)
        let k = env * unit(l.intensity)
        guard k > 0.002 else { return img }
        let colors = l.palette.colors
        let n = min(max(l.count, 1), 6)
        let travel = 0.8 + 1.8 * unit(l.speed)
        var light = CIImage(color: .black).cropped(to: rect)
        for i in 0..<n {
            let r = { (slot: Int) in rand(l.seed, i * 16 + slot) }
            let bw = w * (0.22 + 0.4 * r(0)), bh = h * (0.45 + 0.9 * r(1))
            let cy = h * r(2)
            // each patch races across at its own pace, some the other way
            var f = 0.5 + (p - 0.5) * travel * (0.7 + 0.6 * r(3)) + (r(4) - 0.5) * 0.5
            if r(5) > 0.7 { f = 1 - f }
            let cx = -bw / 2 + (w + bw) * f
            let c = colors[i % colors.count]
            let b = k * (0.55 + 0.45 * r(6))
            let patch = CIImage(color: CIColor(red: c.r * b, green: c.g * b, blue: c.b * b))
                .cropped(to: CGRect(x: cx - bw / 2, y: cy - bh / 2, width: bw, height: bh))
            light = patch.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: light])
        }
        // soft edges: one blur for all of them, then a warm wash over the whole frame at the peak
        light = light.clampedToExtent().applyingGaussianBlur(sigma: min(w, h) * 0.12).cropped(to: rect)
        let wash = colors[0]
        let ww = k * k * 0.35
        light = CIImage(color: CIColor(red: wash.r * ww, green: wash.g * ww, blue: wash.b * ww)).cropped(to: rect)
            .applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: light])
        img = light.applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: img]).cropped(to: rect)
        return img
    }

    // MARK: TRANS-04 Glitch Flash

    private static func glitch(_ g: GlitchCut, out: CIImage, into: CIImage, p: Double, local: Double, size: CGSize) -> CIImage {
        let rect = CGRect(origin: .zero, size: size)
        let w = size.width, h = size.height
        let before = p < 0.5
        let src = before ? out : into
        let other = before ? into : out
        // 0 at both ends, 1 at the switch: the picture breaks up into it and builds back after it
        let chaos = pow(1 - abs(p - 0.5) / 0.5, 1.4)
        guard chaos > 0.02 else { return src }
        let frame = Int((local * 30).rounded(.down))
        let maxBlock = w * CGFloat(0.02 + 0.1 * unit(g.blockSize))
        // the blocks grow in steps (a glitch, not a smooth zoom)
        let steps = 5.0
        let block = max(2, maxBlock * CGFloat((chaos * steps).rounded(.up) / steps))
        func blocks(_ i: CIImage) -> CIImage {
            i.clampedToExtent().applyingFilter("CIPixellate", parameters: [
                kCIInputScaleKey: block, kCIInputCenterKey: CIVector(x: 0, y: 0),
            ]).cropped(to: rect)
        }
        var img = blocks(src)
        let mixed = blocks(other)
        // rows of blocks jump sideways; near the switch some rows already show the other clip
        let rnd = unit(g.randomness)
        let rows = Int(2 + 10 * rnd * chaos)
        for r in 0..<rows {
            let y = (CGFloat(rand(g.seed &+ frame, r * 4)) * h / block).rounded(.down) * block
            let tall = block * CGFloat(1 + Int(rand(g.seed &+ frame, r * 4 + 1) * 3))
            let shift = (CGFloat(rand(g.seed &+ frame, r * 4 + 2) - 0.5) * 12 * CGFloat(rnd)).rounded() * block
            let fromOther = rand(g.seed &+ frame, r * 4 + 3) < 0.45 * chaos
            let strip = (fromOther ? mixed : img).transformed(by: CGAffineTransform(translationX: shift, y: 0))
                .cropped(to: CGRect(x: 0, y: y, width: w, height: tall))
            img = strip.composited(over: img)
        }
        img = img.cropped(to: rect)
        // red and blue pulled apart
        let split = w * 0.025 * CGFloat(unit(g.rgbSplit) * chaos)
        if split > 0.5 {
            func channel(_ r: CGFloat, _ gg: CGFloat, _ b: CGFloat) -> CIImage {
                img.applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: r, y: 0, z: 0, w: 0),
                    "inputGVector": CIVector(x: 0, y: gg, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: b, w: 0),
                    "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                ])
            }
            let red = channel(1, 0, 0).transformed(by: CGAffineTransform(translationX: split, y: 0))
            let blue = channel(0, 0, 1).transformed(by: CGAffineTransform(translationX: -split, y: 0))
            img = channel(0, 1, 0)
                .applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: red])
                .applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: blue])
                .cropped(to: rect)
        }
        // a white flash at the switch
        if g.flash {
            let a = max(0, 1 - abs(p - 0.5) / 0.09)
            if a > 0.001 {
                let white = CIImage(color: .white).cropped(to: rect)
                img = img.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: white,
                                                                              kCIInputTimeKey: a * 0.85]).cropped(to: rect)
            }
        }
        return img
    }

    // MARK: TRANS-05 Flash Mask

    /// The frozen silhouettes of Flash Mask.
    private static let frozen = CutMasks()

    /// Finds people or the main subject in a picture (Vision; tests put their own in, the simulator has none).
    nonisolated(unsafe) static var finder: (CIImage, CGRect, SubjectMask.Kind) -> CIImage? = {
        SubjectMasker.shared.mask(for: $0, frame: $1, kind: $2)
    }

    private static func find(_ image: CIImage, _ rect: CGRect, _ subject: SubjectMask.Kind) -> CIImage? {
        finder(image, rect, subject.painted ? .subject : subject)?.cropped(to: rect)
    }

    private static func slot(_ s: CutMaskSource, _ size: CGSize) -> String {
        "\(s.slot)|\(Int(size.width))x\(Int(size.height))"
    }

    private struct SubjectKey: Hashable {
        let picture: AnyHashable
        let subject: SubjectMask.Kind
    }

    /// The silhouette mask (white = the person) of the clip coming in, frozen: the first frame it shows after the cut,
    /// the same one wherever the playhead is and in the export. It stands over the clip going out; then
    /// `flashMaskLive` takes over from that very frame. Nil when nobody is in the picture, decided once: the whole
    /// transition is then only the flash.
    static func flashMaskShape(_ f: FlashMaskCut, into: CIImage, size: CGSize, source: CutMaskSource?) -> CIImage? {
        let rect = CGRect(origin: .zero, size: size)
        func search() -> CIImage? {
            guard let m = find(source?.still?() ?? into, rect, f.subject), covers(m, rect) else { return nil }
            return m
        }
        guard let source else { return search() }
        return frozen.mask(slot(source, size), SubjectKey(picture: source.key, subject: f.subject), make: search)
    }

    /// The masks following the clip coming in, for both looks. Also told when the editor plays (`EditorModel`).
    static let live = LiveCutMasks()

    /// The silhouette once the clip coming in shows, `local` seconds into the transition: in this frame of it, so it
    /// moves with the person (Krystof 2026-12-12: the video ran ahead of the still one). `still`: the frozen one.
    static func flashMaskLive(_ f: FlashMaskCut, into: CIImage, size: CGSize, local: Double, still: CIImage,
                              source: CutMaskSource?) -> CIImage? {
        let rect = CGRect(origin: .zero, size: size)
        func search() -> CIImage? {
            guard let m = find(source?.now?() ?? into, rect, f.subject), covers(m, rect) else { return nil }
            return m
        }
        guard let source else { return search() }
        return live.mask("flash|" + slot(source, size), SubjectKey(picture: source.key, subject: f.subject), at: local,
                         start: source.still == nil ? nil : (still, source.stillAt), frame: source.preview ? source.frame : nil,
                         make: search)
    }

    private static let probe = CIContext(options: [.workingColorSpace: NSNull(), .cacheIntermediates: false])

    /// Whether a mask has anybody in it: person segmentation answers even for an empty room, all black. Under
    /// half a percent of the picture white counts as nobody.
    static func covers(_ mask: CIImage, _ rect: CGRect) -> Bool {
        guard rect.width > 0, rect.height > 0 else { return false }
        let mean = mask.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: rect)])
        var px = [UInt8](repeating: 0, count: 4)
        probe.render(mean, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                     format: .RGBA8, colorSpace: nil)
        return Double(px[0]) / 255 > 0.005
    }

    /// How dark the clip going out gets under the lit silhouette, at full light (`a` = 1): a share of its picture.
    static let flashMaskDim = 0.65

    /// The clip going out, dimmed under the silhouette lighting up (`a` 0...1). A plain multiply on the picture as
    /// the compositor holds it (Rec. 709 / HLG encoded, not linear light): the exposure filter used before took
    /// the encoded values down to a third, so mid-tones went almost black and the transition flashed a black frame
    /// with only the white cutout (Krystof 2026-12-05). Now the clip stays clearly visible under the silhouette.
    static func dimmed(_ out: CIImage, _ a: Double, rect: CGRect) -> CIImage {
        let k = CGFloat(1 - (1 - flashMaskDim) * min(max(a, 0), 1))
        guard k < 0.999 else { return out }
        return out.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: k, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: k, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: k, w: 0)]).cropped(to: rect)
    }

    private static func flashMask(_ f: FlashMaskCut, out: CIImage, into: CIImage, local: Double, length: Double, size: CGSize,
                                  source: CutMaskSource?) -> CIImage {
        let rect = CGRect(origin: .zero, size: size)
        let short = Double(min(size.width, size.height))
        let cut = f.cutPart, p = min(max(local / length, 0), 1)
        let shown = f.showsInto(local, length: length)
        let color = CIImage(color: CIColor(red: f.color.r, green: f.color.g, blue: f.color.b)).cropped(to: rect)
        guard let still = flashMaskShape(f, into: into, size: size, source: source) else {
            // nobody in the clip coming in: no silhouette, only the flash. It builds up over the clip going out,
            // then the hard cut under its brightest moment and it fades off the clip coming in.
            let k: Double
            if !shown {
                k = 0.6 * pow(min(1, p / cut), 3)
            } else {
                k = pow(1 - min(1, max(0, p - cut) / max((1 - cut) * min(max(f.flashLength, 0.1), 1), 1e-3)), 2)
            }
            let base = shown ? into : out
            let amount = max(unit(f.flash), 0.35) * k
            guard amount > 0.001 else { return base }
            let bright = base.applyingFilter("CIExposureAdjust", parameters: ["inputEV": amount * 2]).cropped(to: rect)
            return bright.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: color,
                                                                             kCIInputTimeKey: min(1, amount * 0.9)])
                .cropped(to: rect)
        }
        let clear = CIImage(color: .clear).cropped(to: rect)
        /// The glowing silhouette over `base`, `a` of the way in, at `scale` (from the middle).
        func lit(_ base: CIImage, _ a: Double, scale: Double, mask: CIImage) -> CIImage {
            guard a > 0.001 else { return base }
            var m = mask
            if abs(scale - 1) > 0.001 {
                let cx = size.width / 2, cy = size.height / 2
                m = m.transformed(by: CGAffineTransform(translationX: -cx, y: -cy)
                    .concatenating(CGAffineTransform(scaleX: CGFloat(scale), y: CGFloat(scale)))
                    .concatenating(CGAffineTransform(translationX: cx, y: cy)))
                    .composited(over: CIImage(color: .black).cropped(to: rect)).cropped(to: rect)
            }
            let shape = color.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: clear,
                                                                            kCIInputMaskImageKey: m]).cropped(to: rect)
            var img = base
            let g = unit(f.glow)
            if g > 0.01 {
                let halo = shape.clampedToExtent().applyingGaussianBlur(sigma: short * (0.01 + 0.05 * g)).cropped(to: rect)
                    .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(0.6 + 0.9 * g))])
                img = halo.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: img]).cropped(to: rect)
            }
            img = shape.composited(over: img).cropped(to: rect)
            return base.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: img,
                                                                           kCIInputTimeKey: min(1, a)]).cropped(to: rect)
        }
        if !shown {
            // the silhouette lights up gradually over the clip going out (ease-in: slow at first, then faster),
            // which dims a little so the silhouette stands out
            let fade = cut * min(max(f.fadeIn, 0), 1)
            let a = fade < 0.005 ? 1 : pow(min(1, p / fade), 2)
            let scale = f.pop ? 0.86 + 0.14 * a + 0.04 * sin(.pi * a) : 1
            return lit(dimmed(out, a, rect: rect), a, scale: scale, mask: still)
        }
        // the hard cut: the clip coming in, the silhouette fading off it and a flash on top
        let q = min(1, max(0, p - cut) / max((1 - cut) * min(max(f.flashLength, 0.1), 1), 1e-3))
        // (the mask is looked for only as long as it shows)
        let a = pow(1 - q, 2)
        var img = into
        if a > 0.001, let mask = flashMaskLive(f, into: into, size: size, local: local, still: still, source: source) {
            img = lit(into, a, scale: 1, mask: mask)
        }
        let k = unit(f.flash) * pow(1 - q, 2)
        guard k > 0.001 else { return img }
        img = img.applyingFilter("CIExposureAdjust", parameters: ["inputEV": k * 2])
        return img.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: color,
                                                                      kCIInputTimeKey: min(1, k * 0.9)]).cropped(to: rect)
    }

    // MARK: TRANS-08 Inverted Frame

    /// The picture's colors inverted (a film negative), with `t.tintAmount` of the tint color multiplied in.
    static func negative(_ i: CIImage, _ t: InvertCut, rect: CGRect) -> CIImage {
        var neg = i.applyingFilter("CIColorInvert").invertedAroundWhite().cropped(to: rect)
        let k = unit(t.tintAmount)
        if k > 0.001 {
            let color = CIImage(color: CIColor(red: t.tint.r, green: t.tint.g, blue: t.tint.b)).cropped(to: rect)
            let tinted = color.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: neg])
                .cropped(to: rect)
            neg = neg.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: tinted,
                                                                          kCIInputTimeKey: k]).cropped(to: rect)
        }
        return neg
    }

    /// The picture with pure red over it in Multiply: what a red layer on Multiply gives (only the red channel
    /// stays), on the picture as the compositor holds it, like the layers' own blend modes.
    static func red(_ i: CIImage, rect: CGRect) -> CIImage {
        let none = CIVector(x: 0, y: 0, z: 0, w: 0)
        return i.applyingFilter("CIColorMatrix", parameters: ["inputGVector": none, "inputBVector": none]).cropped(to: rect)
    }

    private static func invertFrame(_ t: InvertCut, out: CIImage, into: CIImage, local: Double, length: Double,
                                    frame: Double, size: CGSize) -> CIImage {
        let rect = CGRect(origin: .zero, size: size)
        let amount: Double
        switch t.shown(local, length: length, frame: frame) {
        case .out: return out
        case .red: return red(out, rect: rect)
        case .into(let negative): amount = negative
        }
        guard amount > 0.001 else { return into }
        let neg = negative(into, t, rect: rect)
        guard amount < 0.999 else { return neg }
        return into.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: neg,
                                                                       kCIInputTimeKey: amount]).cropped(to: rect)
    }

    // MARK: TRANS-09 Subject Slide In

    /// Whether the clip coming in has anybody in it, decided once per transition (in its first moment) so the
    /// transition doesn't switch between the subject and the whole picture halfway.
    private static let slideMasks = CutMasks()

    /// The mask (white = the subject) of this frame of `into` (every frame its own, the subject plays as it slides),
    /// nil when nobody is in the clip: then the whole picture slides in.
    static func slideInShape(_ s: SlideInCut, into: CIImage, size: CGSize, local: Double = 0, source: CutMaskSource?) -> CIImage? {
        let rect = CGRect(origin: .zero, size: size)
        guard let source else {
            guard let m = find(into, rect, s.subject), covers(m, rect) else { return nil }
            return m
        }
        let id = slot(source, size), key = SubjectKey(picture: source.key, subject: s.subject)
        let first = slideMasks.mask(id, key) {
            guard let m = find(source.still?() ?? into, rect, s.subject), covers(m, rect) else { return nil }
            return m
        }
        // nobody in its first moment
        guard let first else { return nil }
        // (lost for longer: nothing of the subject, not its shape from another place)
        return live.mask("slide|" + id, key, at: local, start: source.still == nil ? nil : (first, source.stillAt), frame: nil,
                         make: { find(into, rect, s.subject) }) ?? CIImage(color: .black).cropped(to: rect)
    }

    private static func subjectSlide(_ s: SlideInCut, out: CIImage, into: CIImage, local: Double, length: Double,
                                     size: CGSize, preview: Bool, background: CIImage, source: CutMaskSource?) -> CIImage {
        let rect = CGRect(origin: .zero, size: size)
        let p = min(max(local / length, 0), 1)
        let pose = s.pose(p)
        // what stays behind the subject: the clip going out, the rest of the clip coming in filling in over it
        var behind = out
        if pose.fill > 0.001 {
            behind = pose.fill >= 0.999 ? into : out.applyingFilter("CIDissolveTransition", parameters: [
                kCIInputTargetImageKey: into, kCIInputTimeKey: pose.fill]).cropped(to: rect)
        }
        let mask = slideInShape(s, into: into, size: size, local: local, source: source)
        let layer: CIImage
        if let mask {
            layer = into.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: rect),
                kCIInputMaskImageKey: mask]).bounded(to: rect)
        } else {
            layer = into.bounded(to: rect)
        }
        func placed(_ u: Double) -> CIImage {
            let o = s.pose(min(max(u / length, 0), 1))
            guard abs(o.dx) > 1e-5 || abs(o.dy) > 1e-5 else { return layer }
            // + dy is down on the canvas, Core Image's y goes up
            return layer.transformed(by: CGAffineTransform(translationX: CGFloat(o.dx) * size.width,
                                                           y: -CGFloat(o.dy) * size.height))
        }
        guard abs(pose.dx) > 1e-5 || abs(pose.dy) > 1e-5 else { return layer.composited(over: behind).cropped(to: rect) }
        var moving = placed(local)
        if s.shutter > 1 {
            // real motion blur: the subject at moments across the shutter, averaged
            let times = FXRenderer.shutterTimes(local, shutter: s.shutter, preview: preview) { a, b in
                let pa = s.pose(min(max(a / length, 0), 1)), pb = s.pose(min(max(b / length, 0), 1))
                return FXRenderer.pixels(dx: pb.dx - pa.dx, dy: pb.dy - pa.dy, size: size)
            }
            if times.count > 1 {
                moving = FXRenderer.average(times.map { placed($0).composited(over: CIImage(color: .clear).cropped(to: rect))
                    .cropped(to: rect) }).cropped(to: rect)
            }
        }
        return moving.composited(over: behind).cropped(to: rect)
    }

    // MARK: Helpers

    private static func unit(_ x: Double) -> Double { min(max(x, 0), 1) }

    private static func smooth(_ x: Double) -> Double {
        let t = min(max(x, 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// A number in 0..<1 for this seed and slot, the same every time.
    static func rand(_ seed: Int, _ slot: Int) -> Double {
        var h = UInt64(bitPattern: Int64(seed &* 73_856_093 ^ slot &* 19_349_663 ^ 0x5bd1e995))
        h ^= h >> 33
        h = h &* 0xff51afd7ed558ccd
        h ^= h >> 33
        h = h &* 0xc4ceb9fe1a85ec53
        h ^= h >> 33
        return Double(h % 1_000_000) / 1_000_000
    }

    /// Smooth noise in -1...1 (a few sines with odd ratios and the seed's phases).
    private static func noise(_ u: Double, _ seed: Int, _ channel: Int) -> Double {
        let a = sin(u * 1.0 + rand(seed, channel * 3) * 2 * .pi)
        let b = sin(u * 2.31 + rand(seed, channel * 3 + 1) * 2 * .pi) * 0.5
        let c = sin(u * 5.17 + rand(seed, channel * 3 + 2) * 2 * .pi) * 0.25
        return (a + b + c) / 1.75
    }
}
