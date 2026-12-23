import CoreImage
import CoreGraphics

/// Lens Blur and Helios (iOS 1.5 16): a gather bokeh in one Core Image kernel. Each pixel averages the picture over
/// a disc shaped like the lens's aperture (round or 5 to 9 blades), with the bright parts lifted first so a light
/// opens up into a bright disc instead of fading into a smear. On the disc: a brighter rim, onion rings, red and
/// blue edges, and a cat eye cut toward the frame's edges.
///
/// Helios (reworked 2026-12-15 after Krystof's test, see docs/decisions.md): the picture is not smeared around the
/// center. The background gets a plain round bokeh, and only the shape of each disc changes across the frame, like
/// the real Helios 44: toward the edges the lens barrel clips every disc from both sides (optical vignetting), so it
/// turns into a cat's eye whose long side runs along the circles around the center, and it gets a little longer
/// still toward the corners. The discs also grow a bit toward the edges (field curvature). Bright points show it
/// best: rows of tangential ovals with bright rims, which together read as the swirl.
///
/// Speed: the blur is worked out on a smaller copy of the picture (a disc only needs so many samples across), so
/// a big blur costs about the same as a small one and a 4K clip about the same as 1080p. The editor uses fewer
/// samples (fewer still on Battery saver), the export more. The sharp parts (the subject, Helios's middle) come
/// from the full size picture, blended in over the blur.
///
/// The kernel is Core Image Kernel Language, compiled when first used: no Metal toolchain needed to build the
/// app. If it ever fails to compile, Core Image's own round bokeh (CIBokehBlur) stands in.
enum BokehRenderer {
    /// `memo`: which effect this is (its layer and place in the effects), so while playing the subject mask of a
    /// frame can serve the next one or two (`HeavyFX.subjectMask`); `t` the frame's time. nil: found every frame.
    static func render(_ img: CIImage, _ p: BokehParams, size: CGSize, preview: Bool, saving: Bool = false,
                       memo: String? = nil, at t: Double = 0) -> CIImage {
        guard !p.isOff, size.width > 8, size.height > 8 else { return img }
        return render(img, p, size: size, quality: quality(preview: preview, saving: saving), accurate: !preview,
                      memo: preview ? memo : nil, at: t)
    }

    /// Rings and subject mask: the export's (10 rings, Vision's accurate mask), the paused editor's (6, 5 on
    /// Battery saver, balanced mask) or, while playing, lighter ones within a budget per frame (`HeavyFX`, 1.5).
    static func quality(preview: Bool, saving: Bool) -> HeavyFX.Quality {
        guard preview else { return HeavyFX.Quality(rings: 10, maskDetail: 512, fastMask: false, fastShrink: false) }
        return HeavyFX.shared.previewQuality(full: saving ? 5 : 6, saving: saving)
    }

    /// Sample rings across the disc (see `quality`).
    static func rings(preview: Bool, saving: Bool) -> Int { quality(preview: preview, saving: saving).rings }

    /// The bokeh at a given quality, finding the subject (Use subject, Helios's people) itself.
    static func render(_ img: CIImage, _ p: BokehParams, size: CGSize, quality q: HeavyFX.Quality, accurate: Bool,
                       memo: String? = nil, at t: Double = 0) -> CIImage {
        let rect = CGRect(origin: .zero, size: size)
        let mask: CIImage? = p.subject.flatMap { subject in
            HeavyFX.shared.subjectMask(memo.map { "\($0) \(subject.maskKind) \(Int(size.width))x\(Int(size.height))" },
                                       at: t, reuse: q.maskReuse) {
                SubjectMasker.shared.mask(for: img.cropped(to: rect), frame: rect, kind: subject.maskKind,
                                          detail: q.maskDetail, accurate: accurate, fast: q.fastMask)
            }
        }
        return render(img, p, size: size, rings: q.rings, mask: mask, fastShrink: q.fastShrink)
    }

    /// A layer with see-through parts (iOS 1.5.2, `LayerAlpha`): the bokeh on its colors (`img`, opaque) and the
    /// same discs on its alpha as a gray picture (`matte`), with one subject mask for both, so the edge blurs where
    /// the picture blurs and stays sharp where the subject (or Helios's middle) stays sharp. The matte's discs are
    /// plain (no lifted highlights, rims, rings, fringes or uneven sides: they change brightness, not the shape)
    /// and take half the rings (an alpha is smooth).
    static func renderWithShape(_ img: CIImage, matte: CIImage, _ p: BokehParams, size: CGSize, preview: Bool,
                                saving: Bool = false, memo: String? = nil, at t: Double = 0) -> (CIImage, CIImage) {
        guard !p.isOff, size.width > 8, size.height > 8 else { return (img, matte) }
        let q = quality(preview: preview, saving: saving)
        let rect = CGRect(origin: .zero, size: size)
        let mask: CIImage? = p.subject.flatMap { subject in
            HeavyFX.shared.subjectMask((preview ? memo : nil).map { "\($0) \(subject.maskKind) \(Int(size.width))x\(Int(size.height))" },
                                       at: t, reuse: q.maskReuse) {
                SubjectMasker.shared.mask(for: img.cropped(to: rect), frame: rect, kind: subject.maskKind,
                                          detail: q.maskDetail, accurate: !preview, fast: q.fastMask)
            }
        }
        var plain = p
        plain.highlight = 0
        plain.rim = 0
        plain.onion = 0
        plain.fringe = 0
        plain.uneven = 0
        return (render(img, p, size: size, rings: q.rings, mask: mask, fastShrink: q.fastShrink),
                render(matte, plain, size: size, rings: max(3, q.rings / 2), mask: mask, fastShrink: q.fastShrink))
    }

    /// How much the picture is shrunk to work on: the disc's radius ends up at most ~1.8 pixels per ring (no gaps
    /// between samples), never bigger than the picture.
    static func workScale(radiusPx: Double, rings: Int) -> Double {
        guard radiusPx > 0 else { return 1 }
        return min(1, Double(max(rings, 1)) * 1.8 / radiusPx)
    }

    /// How many pictures samples the kernel reads for a frame (the blur's work; a slow chip takes time in step).
    /// Per pixel of the small copy: the middle plus 6, 12, 18... samples on each ring.
    static func kernelSamples(size: CGSize, radiusPx: Double, rings: Int) -> Double {
        let s = workScale(radiusPx: radiusPx, rings: rings)
        let px = max(8, (Double(size.width) * s).rounded()) * max(8, (Double(size.height) * s).rounded())
        return px * Double(1 + 3 * rings * (rings + 1))
    }

    /// The bokeh with a known subject mask (white = keep sharp), nil for none.
    /// `fastShrink`: the small copy made by halving (playing, `HeavyFX`) instead of Lanczos, which on the GPU
    /// costs more than the blur itself.
    static func render(_ img: CIImage, _ p: BokehParams, size: CGSize, rings: Int, mask: CIImage?,
                       fastShrink: Bool = false) -> CIImage {
        let rect = CGRect(origin: .zero, size: size)
        let short = Double(min(size.width, size.height))
        let R = p.radius * short
        guard R >= 0.5 else { return img }
        let s = CGFloat(workScale(radiusPx: R, rings: rings))
        let low = CGSize(width: max(8, (size.width * s).rounded()), height: max(8, (size.height * s).rounded()))
        let lowRect = CGRect(origin: .zero, size: low)
        let sx = low.width / size.width, sy = low.height / size.height
        let rWork = R * Double(s)

        let base = img.cropped(to: rect)
        var work = base.clampedToExtent()
        if s < 0.999 {
            work = (fastShrink ? halved(work, rect: rect, scale: s)
                : work.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: s, kCIInputAspectRatioKey: 1]))
                .cropped(to: lowRect)
            // (rounded to whole pixels: a hair of stretch so it covers exactly the small frame)
            let e = work.extent
            work = work.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY)
                .concatenating(CGAffineTransform(scaleX: low.width / max(e.width, 1), y: low.height / max(e.height, 1))))
                .cropped(to: lowRect)
        }
        // a hair of softening fills the gaps between the samples of the outer rings
        let spacing = rWork / Double(max(rings, 1))
        work = work.clampedToExtent()
        if spacing > 0.8 { work = work.applyingGaussianBlur(sigma: spacing * 0.45) }

        let lowMask = mask.map {
            $0.cropped(to: rect).transformed(by: CGAffineTransform(scaleX: sx, y: sy)).clampedToExtent()
        }
        var blurred: CIImage
        if let k = kernel {
            let hd = Double(hypot(low.width, low.height)) / 2
            let reach = CGFloat(rWork * (1 + p.fringe) * (1 + max(p.stretch, 0)) * 1.25 + 2)
            let helios = p.helios
                ? CIVector(x: CGFloat(p.vesica), y: CGFloat(p.stretch), z: CGFloat(p.center), w: 1)
                : CIVector(x: 0, y: 0, z: 1, w: 0)
            let args: [Any] = [
                work, lowMask ?? CIImage(color: .black),
                CIVector(x: low.width / 2, y: low.height / 2, z: CGFloat(hd), w: CGFloat(rWork)),
                CIVector(x: CGFloat(p.blades), y: CGFloat(p.rotation), z: CGFloat(rings), w: lowMask == nil ? 0 : 1),
                CIVector(x: CGFloat(min(max(p.highlight, 0), 0.97)), y: CGFloat(p.rim), z: CGFloat(p.onion), w: CGFloat(p.fringe)),
                helios,
                CIVector(x: CGFloat(p.catEye), y: CGFloat(p.uneven), z: 0, w: 0),
            ]
            blurred = k.apply(extent: lowRect, roiCallback: { _, r in r.insetBy(dx: -reach, dy: -reach) }, arguments: args)
                ?? fallback(work, rWork, p, lowRect)
        } else {
            blurred = fallback(work, rWork, p, lowRect)
        }
        if s < 0.999 {
            blurred = blurred.clampedToExtent()
                .transformed(by: CGAffineTransform(scaleX: 1 / sx, y: 1 / sy))
        }
        blurred = blurred.cropped(to: rect)

        // what stays sharp: Helios's middle (Sharp area, 0: none) and the subject
        var keep: CIImage?
        if p.sharp > 0 {
            let hdFull = Double(hypot(size.width, size.height)) / 2
            keep = CIFilter(name: "CIRadialGradient", parameters: [
                "inputCenter": CIVector(x: size.width / 2, y: size.height / 2),
                "inputRadius0": max(0, p.sharp * hdFull),
                "inputRadius1": (p.sharp + max(p.falloff, 0.01)) * hdFull,
                "inputColor0": CIColor.white, "inputColor1": CIColor.black,
            ])?.outputImage?.maskLevel.cropped(to: rect)
        }
        if let m = mask?.cropped(to: rect) {
            keep = keep.map { $0.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: m]) } ?? m
        }
        guard let keep else { return blurred }
        return base.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: blurred,
                                                                   kCIInputMaskImageKey: keep]).cropped(to: rect)
    }

    /// `img` (clamped, so the edges stay) shrunk to `s` by halving it (each half averages 2 x 2 pixels), then the
    /// last bit in one go: far cheaper than Lanczos and, under a blur, looks the same.
    static func halved(_ img: CIImage, rect: CGRect, scale s: CGFloat) -> CIImage {
        var x = img.clampedToExtent().cropped(to: rect.insetBy(dx: -8, dy: -8))
        var k: CGFloat = 1
        while k * 0.5 >= s * 1.01 {
            x = x.transformed(by: CGAffineTransform(scaleX: 0.5, y: 0.5)).insertingIntermediate()
            k *= 0.5
        }
        return x.transformed(by: CGAffineTransform(scaleX: s / k, y: s / k))
    }

    /// Core Image's own round bokeh, if the kernel isn't there.
    private static func fallback(_ work: CIImage, _ r: Double, _ p: BokehParams, _ rect: CGRect) -> CIImage {
        work.applyingFilter("CIBokehBlur", parameters: [kCIInputRadiusKey: min(r, 500), "inputRingAmount": p.rim * 0.5,
                                                        "inputRingSize": 0.1, "inputSoftness": 1])
            .cropped(to: rect)
    }

    // geo: center x, y, half diagonal, radius (work px)
    // shape: blades (0 round), rotation, rings, use the mask (subject pixels give nothing to the background)
    // look: highlight lift, rim, onion rings, fringe
    // helios: cat's eye at the corner (how far apart the two clipping circles sit, in disc radii), extra stretch
    //         along the circle at the corner, disc size in the middle (part of the full size), on (1) or off (0)
    // extra: cat eye, uneven
    static let source = """
    kernel vec4 bombobokeh(sampler src, sampler msk, vec4 geo, vec4 shape, vec4 look, vec4 helios, vec4 extra)
    {
        vec2 dc = destCoord();
        vec2 rel = (dc - geo.xy) / geo.z;
        float d = length(rel);
        vec2 u = d > 0.0001 ? rel / d : vec2(1.0, 0.0);
        vec2 tg = vec2(-u.y, u.x);
        bool hel = helios.w > 0.5;
        float dd = min(d, 1.0);
        float R = geo.w * (hel ? mix(helios.z, 1.0, smoothstep(0.0, 1.0, dd)) : 1.0);
        // Helios: the two circles that clip the disc sit cv apart along the radius; what is left is a cat's eye
        // hw wide (across) and hl long (along the circle), stretched a little more by st
        float cv = hel ? helios.x * pow(clamp((d - 0.08) / 0.92, 0.0, 1.0), 1.15) : 0.0;
        float hw = 1.0 - cv * 0.5;
        float hl = sqrt(max(1.0 - cv * cv * 0.25, 0.0));
        float st = 1.0 + helios.y * dd * dd;
        vec4 orig = sample(src, samplerTransform(src, dc));
        if (R < 0.6) { return orig; }
        float useMask = shape.w;
        float n = shape.x;
        float seg = n > 2.5 ? 6.2831853 / n : 1.0;
        float cosHalf = n > 2.5 ? cos(3.14159265 / n) : 1.0;
        float a = look.x;
        float fr = look.w;
        float outer = 1.0 + fr;
        float rings = shape.z;
        vec2 cat = rel * extra.x * 1.1;
        float spin = fract(sin(dot(dc, vec2(12.9898, 78.233))) * 43758.5453) * 6.2831853;
        float top = 1.0 / (1.0001 - a);
        vec3 acc = vec3(0.0);
        vec3 wsum = vec3(0.0);
        for (float i = 0.0; i <= 12.0; i += 1.0) {
            if (i > rings) { break; }
            float rho = rings > 0.0 ? i / rings * outer : 0.0;
            float cnt = max(1.0, i * 6.0);
            for (float j = 0.0; j < 72.0; j += 1.0) {
                if (j >= cnt) { break; }
                float ang = (j + 0.5 * mod(i, 2.0)) / cnt * 6.2831853 + spin;
                float pr = 1.0;
                if (n > 2.5) {
                    float q = mod(ang - shape.y, seg) - seg * 0.5;
                    pr = cosHalf / cos(q);
                }
                vec2 dir = vec2(cos(ang), sin(ang));
                vec2 o = dir * rho * pr;
                float rr = rho;
                vec2 oo = o;
                if (hel) {
                    // the disc's samples squeezed into the oval around the cat's eye, then cut to the cat's eye;
                    // rr: where the sample sits between the eye's middle and its edge (for the rim)
                    float ra = dot(o, u) * hw;
                    float ta = dot(o, tg) * hl;
                    rr = length(vec2(abs(ra) + cv * 0.5, ta));
                    if (rr > outer) { continue; }
                    oo = u * ra + tg * ta * st;
                } else if (length(o + cat) > outer) { continue; }
                vec2 p = dc + oo * R;
                vec4 c = sample(src, samplerTransform(src, p));
                float mw = useMask > 0.5 ? 1.0 - sample(msk, samplerTransform(msk, p)).r : 1.0;
                vec3 cc = clamp(c.rgb, 0.0, 1.0);
                vec3 hdr = cc / (vec3(1.0001) - cc * a) + (c.rgb - cc);
                float edge = rr / outer;
                float w = mw * max(0.05, 1.0 + look.y * 2.5 * smoothstep(0.62, 0.98, edge)
                          + look.z * 0.6 * sin(edge * 28.0)
                          + extra.y * 0.8 * dot(dir, vec2(0.6, 0.8)) * edge) + 0.00001;
                vec3 inside = vec3(smoothstep(outer + 0.06, outer - 0.06, rr),
                                   smoothstep(1.06, 0.94, rr),
                                   smoothstep(1.0 - fr + 0.06, 1.0 - fr - 0.06, rr));
                vec3 ww = w * inside;
                acc += hdr * ww;
                wsum += ww;
            }
        }
        vec3 hdr = acc / max(wsum, vec3(0.00001));
        vec3 hc = min(hdr, vec3(top));
        vec3 col = hc / (vec3(1.0) + hc * a) + max(hdr - vec3(top), vec3(0.0));
        return vec4(col, orig.a);
    }
    """

    /// Compiled once (Core Image Kernel Language: deprecated by Apple but still supported, and it builds without
    /// the Metal toolchain).
    static let kernel: CIKernel? = CIKernel(source: source)
}
