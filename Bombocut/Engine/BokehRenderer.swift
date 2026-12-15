import CoreImage
import CoreGraphics

/// Lens Blur and Helios (iOS 1.5 16): a gather bokeh in one Core Image kernel. Each pixel averages the picture over
/// a disc shaped like the lens's aperture (round or 5 to 9 blades), with the bright parts lifted first so a light
/// opens up into a bright disc instead of fading into a smear. On the disc: a brighter rim, onion rings, red and
/// blue edges, a cat eye cut toward the frame's edges, and for Helios the disc squashed toward the center and
/// stretched along the circles around it (the swirl).
///
/// Speed: the blur is worked out on a smaller copy of the picture (a disc only needs so many samples across), so
/// a big blur costs about the same as a small one and a 4K clip about the same as 1080p. The editor uses fewer
/// samples (fewer still on Battery saver), the export more. The sharp parts (the subject, Helios's middle) come
/// from the full size picture, blended in over the blur.
///
/// The kernel is Core Image Kernel Language, compiled when first used: no Metal toolchain needed to build the
/// app. If it ever fails to compile, Core Image's own round bokeh (CIBokehBlur) stands in.
enum BokehRenderer {
    static func render(_ img: CIImage, _ p: BokehParams, size: CGSize, preview: Bool, saving: Bool = false) -> CIImage {
        let rect = CGRect(origin: .zero, size: size)
        guard !p.isOff, size.width > 8, size.height > 8 else { return img }
        let mask: CIImage? = p.subject.flatMap {
            SubjectMasker.shared.mask(for: img.cropped(to: rect), frame: rect, kind: $0.maskKind, accurate: !preview)
        }
        return render(img, p, size: size, rings: rings(preview: preview, saving: saving), mask: mask)
    }

    /// Sample rings across the disc: 6 in the editor (5 on Battery saver), 10 in the export.
    static func rings(preview: Bool, saving: Bool) -> Int { preview ? (saving ? 5 : 6) : 10 }

    /// How much the picture is shrunk to work on: the disc's radius ends up at most ~1.8 pixels per ring (no gaps
    /// between samples), never bigger than the picture.
    static func workScale(radiusPx: Double, rings: Int) -> Double {
        guard radiusPx > 0 else { return 1 }
        return min(1, Double(max(rings, 1)) * 1.8 / radiusPx)
    }

    /// The bokeh with a known subject mask (white = keep sharp), nil for none.
    static func render(_ img: CIImage, _ p: BokehParams, size: CGSize, rings: Int, mask: CIImage?) -> CIImage {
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
            work = work.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: s, kCIInputAspectRatioKey: 1])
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
            let args: [Any] = [
                work, lowMask ?? CIImage(color: .black),
                CIVector(x: low.width / 2, y: low.height / 2, z: CGFloat(hd), w: CGFloat(rWork)),
                CIVector(x: CGFloat(p.blades), y: CGFloat(p.rotation), z: CGFloat(rings), w: lowMask == nil ? 0 : 1),
                CIVector(x: CGFloat(min(max(p.highlight, 0), 0.97)), y: CGFloat(p.rim), z: CGFloat(p.onion), w: CGFloat(p.fringe)),
                CIVector(x: CGFloat(p.squash), y: CGFloat(p.stretch), z: CGFloat(p.sharp), w: CGFloat(p.falloff)),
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

        // what stays sharp: Helios's middle (the same smooth step the kernel grows the disc with) and the subject
        var keep: CIImage?
        if p.falloff > 0 {
            let hdFull = Double(hypot(size.width, size.height)) / 2
            keep = CIFilter(name: "CIRadialGradient", parameters: [
                "inputCenter": CIVector(x: size.width / 2, y: size.height / 2),
                "inputRadius0": max(0, p.sharp * hdFull),
                "inputRadius1": (p.sharp + p.falloff * 0.6) * hdFull,
                "inputColor0": CIColor.white, "inputColor1": CIColor.black,
            ])?.outputImage?.cropped(to: rect)
        }
        if let m = mask?.cropped(to: rect) {
            keep = keep.map { $0.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: m]) } ?? m
        }
        guard let keep else { return blurred }
        return base.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: blurred,
                                                                   kCIInputMaskImageKey: keep]).cropped(to: rect)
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
    // helios: squash, stretch (at the corner), sharp radius, falloff (both of the half diagonal; falloff 0: none)
    // extra: cat eye, uneven
    static let source = """
    kernel vec4 bombobokeh(sampler src, sampler msk, vec4 geo, vec4 shape, vec4 look, vec4 helios, vec4 extra)
    {
        vec2 dc = destCoord();
        vec2 rel = (dc - geo.xy) / geo.z;
        float d = length(rel);
        vec2 u = d > 0.0001 ? rel / d : vec2(1.0, 0.0);
        vec2 tg = vec2(-u.y, u.x);
        float grow = helios.w > 0.0 ? smoothstep(helios.z, helios.z + helios.w, d) : 1.0;
        float R = geo.w * grow;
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
        float squash = 1.0 - helios.x * min(d, 1.0);
        float stretch = 1.0 + helios.y * min(d, 1.0);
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
                if (length(o + cat) > outer) { continue; }
                vec2 oo = u * dot(o, u) * squash + tg * dot(o, tg) * stretch;
                vec2 p = dc + oo * R;
                vec4 c = sample(src, samplerTransform(src, p));
                float mw = useMask > 0.5 ? 1.0 - sample(msk, samplerTransform(msk, p)).r : 1.0;
                vec3 cc = clamp(c.rgb, 0.0, 1.0);
                vec3 hdr = cc / (vec3(1.0001) - cc * a) + (c.rgb - cc);
                float edge = rho / outer;
                float w = mw * max(0.05, 1.0 + look.y * 2.5 * smoothstep(0.62, 0.98, edge)
                          + look.z * 0.6 * sin(edge * 28.0)
                          + extra.y * 0.8 * dot(dir, vec2(0.6, 0.8)) * edge) + 0.00001;
                vec3 inside = vec3(smoothstep(outer + 0.06, outer - 0.06, rho),
                                   smoothstep(1.06, 0.94, rho),
                                   smoothstep(1.0 - fr + 0.06, 1.0 - fr - 0.06, rho));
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
