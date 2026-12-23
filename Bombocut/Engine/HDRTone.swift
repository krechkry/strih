import CoreGraphics
import CoreImage

/// An HDR export works on frames in HLG, where plain white (paper, a mask's "all of it") sits at 0.75, not 1:
/// Core Image turns every white made in the app into that number. As a picture it is right, as an amount it is a
/// quarter short: a clip with Chroma Key or a soft crop came out 25 % see-through, VHS 25 % darker than the
/// preview (inbox 2026-12-23). These put such pictures back to the numbers they have in the preview and in an SDR
/// export. Anywhere else white is 1 and they change nothing, not even by rounding.
enum HDRTone {
    /// Where plain white sits for whoever draws the picture.
    private static let white = CIImage(color: .white)

    fileprivate static func run(_ k: CIColorKernel?, _ img: CIImage, _ more: [Any] = []) -> CIImage {
        guard !img.extent.isEmpty, let out = k?.apply(extent: img.extent, arguments: [img, white] + more) else { return img }
        return out
    }

    /// HLG's curve and the one Core Image uses for Rec. 709 (a plain power of 1.961), both for light where white is 1.
    private static let curves = """
    vec3 bomboHLGToVideo(vec3 e)
    {
        vec3 x = max(e, vec3(0.0));
        vec3 low = x * x / 3.0;
        vec3 high = (exp((x - vec3(0.55991073)) / 0.17883277) + vec3(0.28466892)) / 12.0;
        return pow(max(mix(low, high, step(vec3(0.5), x)) / 0.26496256, vec3(0.0)), vec3(1.0 / 1.961));
    }
    vec3 bomboVideoToHLG(vec3 v)
    {
        vec3 l = pow(max(v, vec3(0.0)), vec3(1.961)) * 0.26496256;
        vec3 high = 0.17883277 * log(max(12.0 * l - vec3(0.28466892), vec3(1e-6))) + vec3(0.55991073);
        return mix(sqrt(3.0 * l), high, step(vec3(1.0 / 12.0), l));
    }

    """

    /// Amounts mixed from black and white by the app (a gradient, a blurred shape): only stretched back.
    fileprivate static let level = CIColorKernel(source: """
    kernel vec4 bomboLevel(__sample m, __sample w)
    {
        if (w.r > 0.99) { return m; }
        return vec4(m.rgb / w.r, m.a);
    }
    """)

    /// Grays that came in as a picture (a mask from Vision, a drawn shape, a color cube): each gray put back.
    fileprivate static let gray = CIColorKernel(source: curves + """
    kernel vec4 bomboGray(__sample m, __sample w)
    {
        if (w.r > 0.99) { return m; }
        return vec4(clamp(bomboHLGToVideo(m.rgb), 0.0, 1.0), m.a);
    }
    """)

    /// A picture whose channels in `on` were turned over as 1 - x: turned over around white instead.
    fileprivate static let negative = CIColorKernel(source: curves + """
    kernel vec4 bomboNegative(__sample m, __sample w, vec3 on)
    {
        if (w.r > 0.99) { return m; }
        vec3 back = clamp(bomboHLGToVideo(vec3(1.0) - m.rgb), 0.0, 1.0);
        return vec4(mix(m.rgb, bomboVideoToHLG(vec3(1.0) - back), on), m.a);
    }
    """)

    /// The VCR's screen text, drawn in the preview's numbers onto the tape picture, which goes through the sRGB
    /// curve on its way to the canvas: the value that ends up as bright (against white) as in the preview.
    fileprivate static let tapeInk = CIColorKernel(source: curves + """
    kernel vec4 bomboTapeInk(__sample m, __sample w)
    {
        if (w.r > 0.99 || m.a < 0.001) { return m; }
        vec3 v = clamp(m.rgb / m.a, 0.0, 1.0);
        vec3 shown = mix(v / 12.92, pow((v + vec3(0.055)) / 1.055, vec3(2.4)), step(vec3(0.04045), v));
        vec3 h = bomboVideoToHLG(shown);
        vec3 tape = mix(h * 12.92, 1.055 * pow(max(h, vec3(1e-6)), vec3(1.0 / 2.4)) - vec3(0.055), step(vec3(0.0031308), h));
        return vec4(tape * m.a, m.a);
    }
    """)
}

extension CIImage {
    /// A mask or an amount drawn from the app's black and white (a solid, a gradient, a blurred shape), as amounts 0...1.
    var maskLevel: CIImage { HDRTone.run(HDRTone.level, self) }
    /// A mask that is a picture (Vision's cut-out, a drawn shape, the key's matte), as amounts 0...1.
    var maskGray: CIImage { HDRTone.run(HDRTone.gray, self) }
    /// After an invert (1 - x) of the channels in `on`: white turned to black in an HDR export too.
    func invertedAroundWhite(r: Bool = true, g: Bool = true, b: Bool = true) -> CIImage {
        HDRTone.run(HDRTone.negative, self, [CIVector(x: r ? 1 : 0, y: g ? 1 : 0, z: b ? 1 : 0)])
    }
    /// The VHS screen text, as bright on the tape as in the preview.
    var tapeInk: CIImage { HDRTone.run(HDRTone.tapeInk, self) }
}
