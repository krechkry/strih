import CoreImage
import Foundation

/// Draws a stabilized frame on the GPU: perspective and the line by line straightening in one go, sharply resampled.
/// The same for the preview and the export (`FrameCompositor.place`).
enum SteadyRenderer {
    /// `img`: the upright picture, its corner at 0, 0. The result has the same size, around it and where the footage
    /// doesn't reach it is see-through.
    static func render(_ img: CIImage, _ warp: SteadyWarp, size: CGSize) -> CIImage {
        let frame = CGRect(origin: .zero, size: size), w = warp.on(size)
        guard let kernel, size.width > 1, size.height > 1 else { return img.transformed(by: w.plain(size)).cropped(to: frame) }
        // (one term: the others are nothing)
        let t = w.terms + [Mat3](repeating: .zero, count: 4 - w.terms.count)
        var args: [Any] = [img.clampedToExtent(), CIVector(x: size.width, y: size.height, z: w.lx, w: w.ly)]
        for m in t {
            args.append(CIVector(x: m.a, y: m.b, z: m.c))
            args.append(CIVector(x: m.d, y: m.e, z: m.f))
            args.append(CIVector(x: m.g, y: m.h, z: m.i))
        }
        let reads = frame.insetBy(dx: -4, dy: -4)
        // drawn a bit bigger and cropped after that: on an iPhone Core Image skips a crop it takes for useless, and a kernel
        // that reads a clamped picture then draws its edge pixels on and on, all around a clip made smaller (Mac doesn't)
        return kernel.apply(extent: reads, roiCallback: { _, _ in reads }, arguments: args)?.cropped(to: frame) ?? img
    }

    static let kernel: CIKernel? = CIKernel(source: """
    kernel vec4 bombosteady(sampler src, vec4 size,
                            vec3 a0, vec3 a1, vec3 a2, vec3 b0, vec3 b1, vec3 b2,
                            vec3 c0, vec3 c1, vec3 c2, vec3 d0, vec3 d1, vec3 d2)
    {
        // picture heights from the middle, y up
        vec3 q = vec3((destCoord() - 0.5 * size.xy) / size.y, 1.0);
        float k = 1.0 / dot(a2, q);
        vec2 p = vec2(dot(a0, q), dot(a1, q)) * k;
        // when this line was read depends on where it is in the footage: twice around settles it
        float m = clamp(dot(size.zw, p), -1.0, 1.0);
        vec3 r2 = a2 + m * (b2 + m * (c2 + m * d2));
        p = vec2(dot(a0 + m * (b0 + m * (c0 + m * d0)), q), dot(a1 + m * (b1 + m * (c1 + m * d1)), q)) / dot(r2, q);
        m = clamp(dot(size.zw, p), -1.0, 1.0);
        r2 = a2 + m * (b2 + m * (c2 + m * d2));
        p = vec2(dot(a0 + m * (b0 + m * (c0 + m * d0)), q), dot(a1 + m * (b1 + m * (c1 + m * d1)), q)) / dot(r2, q);
        vec2 x = p * size.y + 0.5 * size.xy;

        // Catmull-Rom in nine reads: moving a picture by parts of a pixel would soften it otherwise
        vec2 c = floor(x - 0.5) + 0.5;
        vec2 f = x - c;
        vec2 w0 = f * (-0.5 + f * (1.0 - 0.5 * f));
        vec2 w1 = 1.0 + f * f * (-2.5 + 1.5 * f);
        vec2 w2 = f * (0.5 + f * (2.0 - 1.5 * f));
        vec2 w3 = f * f * (-0.5 + 0.5 * f);
        vec2 w12 = w1 + w2;
        vec2 x0 = c - 1.0, x3 = c + 2.0, x12 = c + w2 / w12;
        vec4 o = sample(src, samplerTransform(src, vec2(x0.x, x0.y))) * w0.x * w0.y;
        o += sample(src, samplerTransform(src, vec2(x12.x, x0.y))) * w12.x * w0.y;
        o += sample(src, samplerTransform(src, vec2(x3.x, x0.y))) * w3.x * w0.y;
        o += sample(src, samplerTransform(src, vec2(x0.x, x12.y))) * w0.x * w12.y;
        o += sample(src, samplerTransform(src, vec2(x12.x, x12.y))) * w12.x * w12.y;
        o += sample(src, samplerTransform(src, vec2(x3.x, x12.y))) * w3.x * w12.y;
        o += sample(src, samplerTransform(src, vec2(x0.x, x3.y))) * w0.x * w3.y;
        o += sample(src, samplerTransform(src, vec2(x12.x, x3.y))) * w12.x * w3.y;
        o += sample(src, samplerTransform(src, vec2(x3.x, x3.y))) * w3.x * w3.y;
        // (the sharpening goes a little past see-through and solid)
        o.a = clamp(o.a, 0.0, 1.0);
        // nothing past the footage's own edge (a pixel over it is only rounding)
        vec2 past = clamp(min(x, size.xy - x) + 1.5, 0.0, 1.0);
        // nor out of the frame, whoever asks for it (the crop after this makes the edge itself, smooth when it is turned)
        vec2 d = destCoord();
        vec2 out_ = step(vec2(-2.0), min(d, size.xy - d));
        return o * past.x * past.y * out_.x * out_.y;
    }
    """)
}
