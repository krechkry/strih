import CoreImage

/// Wiggle (iOS 1.5.2 37): the picture moved pixel by pixel by a smooth noise that changes over time
/// (`WiggleNoise`, the same math in Swift for the tests). One Core Image warp kernel: each pixel of the result takes
/// the picture from a spot a little beside it, its colors and its alpha together (Core Image keeps the colors
/// multiplied by the alpha, so one sample moves both). On a layer with see-through parts (a GIF, a cut-out, a text)
/// the edge moves with the rest, out into the see-through part too: the layer's room is made bigger by the reach
/// and nothing is cut back to the old shape.
///
/// Held shapes (Hold frames) change at moments of the clip and the smooth noise runs on seconds, never on the
/// export's frames, so 24, 30 and 60 fps wiggle alike, and each clip or layer has its own seed from its name
/// (`WiggleFX.seed`), so the preview and the export are the same picture. `steps`, `lead`: Stop Motion on the same
/// clip or layer, so both jump together (`HoldFrames.index`).
enum WiggleRenderer {
    /// The whole finished picture of a clip, a Stack or what an adjustment layer covers, `size` big at 0, 0: its
    /// edges held (the frame's border pixels carried out), so no black comes in at the sides.
    static func render(_ img: CIImage, _ w: WiggleFX, at t: Double, size: CGSize, key: String,
                       steps: FrameSteps? = nil, lead: Double = 0) -> CIImage {
        let frame = CGRect(origin: .zero, size: size)
        guard let out = warp(img.clampedToExtent(), w, phase: w.phase(at: t, steps: steps, lead: lead),
                             short: Double(min(size.width, size.height)),
                             seed: WiggleFX.seed(key), extent: frame) else { return img }
        return out.cropped(to: frame)
    }

    /// A layer's own picture (at 0, 0, `box` big, see-through around it). `short`: the canvas's short side in the
    /// layer's pixels, so a small sticker wiggles as far and in waves as big as the clip under it. The result is
    /// bigger by the reach on each side (the edge can move out), the layer's picture still at 0, 0.
    static func layer(_ img: CIImage, _ w: WiggleFX, at t: Double, box: CGSize, short: Double, key: String,
                      steps: FrameSteps? = nil) -> CIImage {
        let reach = w.reach(short: short)
        guard reach > 0.05 else { return img }
        let pad = CGFloat(min(reach, Double(max(box.width, box.height))).rounded(.up)) + 2
        let room = CGRect(origin: .zero, size: box).insetBy(dx: -pad, dy: -pad)
        // outside the layer the picture is see-through (not carried out): that is where the edge wobbles into
        let own = img.cropped(to: CGRect(origin: .zero, size: box))
        return warp(own, w, phase: w.phase(at: t, steps: steps), short: short, seed: WiggleFX.seed(key), extent: room) ?? img
    }

    /// The warp itself over `extent`, the noise at `z` in its time (nil: nothing to move).
    static func warp(_ src: CIImage, _ w: WiggleFX, phase z: Float, short: Double, seed: Int, extent: CGRect) -> CIImage? {
        let reach = w.reach(short: short)
        guard reach > 0.05, let k = kernel, extent.width.isFinite, extent.height.isFinite,
              extent.width > 0, extent.height > 0 else { return nil }
        let wl = w.wavelength(short: short)
        let r = CGFloat(reach) + 2
        return k.apply(extent: extent, roiCallback: { _, rect in rect.insetBy(dx: -r, dy: -r) }, image: src,
                       arguments: [CIVector(x: CGFloat(1 / wl), y: CGFloat(reach), z: CGFloat(z), w: CGFloat(seed))])
    }

    // g: 1 / wavelength, reach in pixels, the noise's place in time, seed
    // (wgh / wgv / wgtwo are `WiggleNoise.hash` / `value` / one channel of `offset`, kept the same)
    static let source = """
    float wgh(vec3 p, float s) {
        p = vec3(p.x + s * 13.0, p.y + s * 7.0, p.z - 1024.0 * floor(p.z / 1024.0));
        p = fract(p * 0.1031);
        p += dot(p, p.zyx + 31.32);
        return fract((p.x + p.y) * p.z);
    }
    float wgv(vec3 p, float s) {
        vec3 i = floor(p);
        vec3 f = p - i;
        vec3 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
        float a0 = mix(mix(wgh(i, s), wgh(i + vec3(1.0, 0.0, 0.0), s), u.x),
                       mix(wgh(i + vec3(0.0, 1.0, 0.0), s), wgh(i + vec3(1.0, 1.0, 0.0), s), u.x), u.y);
        float a1 = mix(mix(wgh(i + vec3(0.0, 0.0, 1.0), s), wgh(i + vec3(1.0, 0.0, 1.0), s), u.x),
                       mix(wgh(i + vec3(0.0, 1.0, 1.0), s), wgh(i + vec3(1.0, 1.0, 1.0), s), u.x), u.y);
        return mix(a0, a1, u.z);
    }
    float wgtwo(vec2 q, float z, float s) {
        float a = wgv(vec3(q, z), s) * 2.0 - 1.0;
        float b = wgv(vec3(q * 2.03 + vec2(5.2, 1.3), z * 2.0), s) * 2.0 - 1.0;
        return (a + 0.5 * b) / 1.5;
    }
    kernel vec2 bombowiggle(vec4 g)
    {
        vec2 dc = destCoord();
        vec2 q = dc * g.x;
        float dx = wgtwo(q, g.z, g.w);
        float dy = wgtwo(q, g.z + 337.0, g.w);
        return dc + g.y * vec2(dx, dy);
    }
    """

    static let kernel: CIWarpKernel? = CIWarpKernel(source: source)
}
