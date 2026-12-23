import CoreImage
import CoreGraphics
import Foundation

/// VHS Overlay, iOS 1.5.2 (Krystof 2026-12-22: "make it look like a real VHS"): the picture goes through the whole
/// chain of a tape played on a VCR, worked out on a small picture the size of a tape's (about 480 lines), then
/// scaled back up, so it is soft the way a tape is and cheap to draw.
///
/// 1. down to tape size (480 lines on the short side), in gamma (like the signal)
/// 2. the tape (one Core Image kernel): every line jitters sideways and the whole picture drifts and now and then
///    jumps; the detail sideways is soft and edges get the light halo of a VCR's sharpness circuit; color is
///    blurred about 8 times more than brightness and runs to the right; blotchy color noise and fine streaky gray
///    noise; white dropouts (short streaks with a tail, now and then a long broken line); the tracking band; the
///    torn strip at the bottom (head switching); ragged black edges left and right (the line's start moves with
///    the jitter)
/// 3. the VCR's screen text (`VHSFont`, a pixel font drawn in code, white with a thin dark rim, no soft shadow)
/// 4. the TV (a second small kernel): a little soft, red a hair to the right and blue to the left, a slight shake
/// 5. back up to the frame's size, faint scanlines
///
/// Every random thing comes from the frame number (30 a second), so a frame looks the same in the preview and the
/// export. `shapeOnly` (a layer's see-through edge, `LayerAlpha`): only what moves and blurs the picture.
/// `whole`: the picture is a whole frame (a clip, a Stack, an adjustment layer): its edges go dark and its
/// bottom tears; a layer's picture doesn't.
enum VHSRenderer {
    /// The tape picture has about as many pixels as a 640 by 480 one (a 4:3 tape frame), whatever its shape: a
    /// phone's tall picture gets 416 by 739, a wide one 739 by 416.
    static let tapePixels: CGFloat = 640 * 480

    /// `clock`: the tape's date and time in this frame (when the footage was shot plus how far into it this frame
    /// is, `RecordedDate`); nil: the moment the app started plus `t` (a text, a Stack, an adjustment layer).
    static func render(_ img: CIImage, _ v: VHSFX, at t: Double, size: CGSize, shapeOnly: Bool = false,
                       whole: Bool = true, clock: Date? = nil) -> CIImage {
        let rect = CGRect(origin: .zero, size: size)
        let k = CGFloat(unit(v.intensity))
        guard k > 0.001, size.width > 8, size.height > 8 else { return img }
        let w = size.width, h = size.height
        let frame = Int((t * 30).rounded(.down))
        let seed = CGFloat(((frame % 4096) + 4096) % 4096)

        // 1. down to tape size
        let s = min(1, (tapePixels / (w * h)).squareRoot())
        let W = max(8, (w * s).rounded()), H = max(8, (h * s).rounded())
        let work = CGRect(x: 0, y: 0, width: W, height: H)
        let u = (W * H / tapePixels).squareRoot()    // one pixel of a full size tape picture
        var pic = img.clampedToExtent().cropped(to: rect)
        if !shapeOnly { pic = pic.applyingFilter("CILinearToSRGBToneCurve") }
        if s < 0.999 {
            pic = pic.applyingFilter("CILanczosScaleTransform", parameters: [
                kCIInputScaleKey: H / h, kCIInputAspectRatioKey: (W / w) / (H / h)])
        }
        pic = pic.cropped(to: work).clampedToExtent()

        // 2. the tape
        let soft = CGFloat(unit(v.softness)), bleed = CGFloat(unit(v.bleed))
        let jit = CGFloat(unit(v.jitter)) * k, nz = CGFloat(unit(v.noise)) * k
        let drops = CGFloat(unit(v.dropouts)) * k
        // the picture's softness and the colors' bleed go up quickly with the intensity (half way is a soft tape)
        let kk = k.squareRoot()
        let lumaR = u * (0.6 + 4 * soft) * kk
        let chromaR = u * (3 + 14 * bleed) * kk
        let chromaShift = u * (0.5 + 6 * bleed) * kk
        let ring = (0.3 + 0.6 * soft) * kk
        let lineJit = u * (0.4 + 3 * CGFloat(unit(v.jitter))) * k
        let frameDx = u * jit * (CGFloat(sin(t * 1.3) * 0.7 + sin(t * 3.7) * 0.3) + CGFloat(rand(frame, 1) - 0.5) * 0.9)
        let frameDy: CGFloat = whole && rand(frame, 2) < 0.025 * Double(jit) ? (1 + 3 * CGFloat(rand(frame, 3))) * u : 0
        var bandY: CGFloat = -1000, bandH: CGFloat = 1, band: CGFloat = 0
        if v.tracking {
            let a = CGFloat(unit(v.trackingAmount)) * k
            if a > 0.001 {
                bandH = H * (0.03 + 0.08 * a)
                // it drifts up and down slowly, sometimes higher up
                let drift = 0.5 + 0.5 * sin(t * 0.8) * cos(t * 0.31)
                bandY = H * 0.02 + H * 0.2 * CGFloat(drift)
                band = a
            }
        }
        let hsH = whole && v.bottomNoise ? H * 0.028 * min(1, k * 1.3) : 0
        let hsShift = u * 14 * k
        let edgeL: CGFloat = whole && v.edges ? W * 0.014 * k + u : -100_000
        let edgeR: CGFloat = whole && v.edges ? W - W * 0.012 * k - u : 100_000
        let dropP = 0.012 * pow(drops, 1.5)
        let lift = 0.045 * k
        let sat = 1 + 0.08 * k
        let chromaNoise = 0.15 * nz
        guard let tape = Self.tape else { return fallback(img, v, at: t, size: size, shapeOnly: shapeOnly, clock: clock) }
        let reach = chromaR + chromaShift + lumaR * 3 + lineJit * 2 + abs(frameDx) + hsShift * 1.3 + 16 * u * band + frameDy + 4
        pic = tape.apply(extent: work, roiCallback: { _, r in r.insetBy(dx: -reach, dy: -reach) }, arguments: [
            pic,
            CIVector(x: W, y: H, z: seed, w: u),
            CIVector(x: lumaR, y: chromaR, z: chromaShift, w: ring),
            CIVector(x: lineJit, y: frameDx, z: frameDy, w: nz),
            CIVector(x: bandY, y: bandH, z: band, w: dropP),
            CIVector(x: hsH, y: hsShift, z: edgeL, w: edgeR),
            CIVector(x: lift, y: sat, z: chromaNoise, w: shapeOnly ? 1 : 0),
        ]) ?? pic
        pic = pic.cropped(to: work)

        if !shapeOnly {
            // 3. the VCR's screen text
            pic = osd(v, at: t, clock: clock, work: work, u: u).tapeInk.composited(over: pic).cropped(to: work)
            // 4. the TV
            if let tv = Self.tv {
                let fringe = u * (0.5 + 2 * bleed) * kk
                let r = u * 1.5 + fringe + 2
                pic = tv.apply(extent: work, roiCallback: { _, rr in rr.insetBy(dx: -r, dy: -1) }, arguments: [
                    pic.clampedToExtent(),
                    CIVector(x: u * 1.1 * kk, y: fringe, z: u * 0.5 * jit, w: seed),
                ]) ?? pic
            }
        }

        // 5. back up
        var out = pic.clampedToExtent()
        if s < 0.999 {
            out = out.applyingFilter("CILanczosScaleTransform", parameters: [
                kCIInputScaleKey: h / H, kCIInputAspectRatioKey: (w / W) / (h / H)])
        }
        out = out.cropped(to: rect)
        if shapeOnly { return out }
        out = out.applyingFilter("CISRGBToneCurveToLinear").cropped(to: rect)

        // faint scanlines: one dark line per tape line pair
        let sl = CGFloat(unit(v.scanlines)) * k
        if sl > 0.001 {
            let pair = max(2, h / H * 2)
            let dark = 1 - 0.3 * sl
            if let lines = CIFilter(name: "CIStripesGenerator", parameters: [
                "inputCenter": CIVector(x: 0, y: 0),
                "inputColor0": CIColor(red: dark, green: dark, blue: dark),
                "inputColor1": CIColor(red: 1, green: 1, blue: 1),
                "inputWidth": pair / 2,
                "inputSharpness": 0.25,
            ])?.outputImage?.transformed(by: CGAffineTransform(rotationAngle: .pi / 2)).cropped(to: rect) {
                out = lines.maskGray.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: out]).cropped(to: rect)
            }
        }
        return out
    }

    /// Without the kernels (should not happen): the picture soft, with the screen text.
    private static func fallback(_ img: CIImage, _ v: VHSFX, at t: Double, size: CGSize, shapeOnly: Bool, clock: Date?) -> CIImage {
        let rect = CGRect(origin: .zero, size: size)
        let soft = img.clampedToExtent()
            .applyingFilter("CIMotionBlur", parameters: [kCIInputRadiusKey: size.width * 0.002, kCIInputAngleKey: 0])
            .cropped(to: rect)
        if shapeOnly { return soft }
        let u = (size.width * size.height / tapePixels).squareRoot()
        return osd(v, at: t, clock: clock, work: rect, u: u).composited(over: soft).cropped(to: rect)
    }

    private static func unit(_ x: Double) -> Double { min(max(x, 0), 1) }

    /// A number in 0..<1 for this frame and slot: the same every time the frame is drawn (preview = export).
    static func rand(_ frame: Int, _ slot: Int) -> Double {
        var h = UInt64(bitPattern: Int64(frame &* 73_856_093 ^ slot &* 19_349_663))
        h ^= h >> 33
        h = h &* 0xff51afd7ed558ccd
        h ^= h >> 33
        h = h &* 0xc4ceb9fe1a85ec53
        h ^= h >> 33
        return Double(h % 1_000_000) / 1_000_000
    }

    // MARK: screen text

    /// The tape's clock when the footage has no date of its own: the moment the app started (today's date, the
    /// same in the preview and the export).
    static let sessionStart = Date()

    /// The tape's clock at `t` seconds: `clock` when the footage gave one, else from when the app started.
    static func clock(_ clock: Date?, at t: Double) -> Date {
        clock ?? sessionStart.addingTimeInterval(max(0, t))
    }

    private static let formatLock = NSLock()
    private static let dateFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "MMM dd.yy"
        return f
    }()
    private static let timeFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "h:mm a"
        return f
    }()
    private static let codeFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    /// "DEC 22.26", "3:48 PM", "15:48:47:26" (the last two digits: the frame).
    static func stamps(at t: Double, clock c: Date? = nil) -> (date: String, time: String, code: String) {
        let d = clock(c, at: t)
        formatLock.lock()
        defer { formatLock.unlock() }
        // the frame: from the clock itself (it runs with the footage)
        let frames = Int((d.timeIntervalSince1970 * 30).rounded(.down)) % 30
        return (dateFormat.string(from: d).uppercased(), timeFormat.string(from: d).uppercased(),
                codeFormat.string(from: d) + String(format: ":%02d", frames))
    }

    /// The screen text laid out like the reference VCR: top left the cassette and a green TBC (PLAY) or a red
    /// blinking dot and REC; top right SP (with ▶ when playing) and the clock under it; bottom right the date;
    /// a timecode in a black box at the bottom in the middle. In the tape picture's own pixels.
    static func osd(_ v: VHSFX, at t: Double, clock: Date? = nil, work: CGRect, u: CGFloat) -> CIImage {
        var out = CIImage.empty()
        let W = work.width, H = work.height
        // one dot of the font: a letter about 24 tape pixels high
        let dot = max(1, (3.4 * u).rounded())
        let line = 7 * dot
        let mx = (W * 0.085).rounded(), top = (H * 0.11).rounded()
        func put(_ text: String, color: VHSFont.Ink, x: CGFloat, yTop: CGFloat, right: Bool = false, box: Bool = false) {
            guard let img = VHSFont.image(text, dot: dot, ink: color, box: box) else { return }
            let e = img.extent
            let px = right ? x - e.width : x
            let py = H - yTop - e.height
            out = img.transformed(by: CGAffineTransform(translationX: px.rounded(), y: py.rounded())).composited(over: out)
        }
        let row2 = top + line + 2 * dot
        switch v.text {
        case .off: break
        case .play:
            put("\u{1}", color: .white, x: mx, yTop: top)
            put("TBC", color: .green, x: mx, yTop: row2)
            put("SP \u{25B6}", color: .white, x: W - mx, yTop: top, right: true)
        case .rec:
            // the dot blinks once a second
            if Int((max(0, t) * 2).rounded(.down)) % 2 == 0 { put("\u{25CF}", color: .red, x: mx, yTop: top) }
            put("REC", color: .white, x: mx + 8 * dot, yTop: top)
            put("SP", color: .white, x: W - mx, yTop: top, right: true)
        }
        let st = stamps(at: t, clock: clock)
        if v.time { put(st.time, color: .white, x: W - mx, yTop: v.text == .off ? top : row2, right: true) }
        if v.timecode {
            let wcode = VHSFont.width(st.code, dot: dot) + 4 * dot
            put(st.code, color: .white, x: ((W - wcode) / 2).rounded(), yTop: H * 0.76, box: true)
        }
        if v.date { put(st.date, color: .white, x: W - mx, yTop: H * 0.86 - line, right: true) }
        return out.cropped(to: work)
    }

    // MARK: kernels

    /// Core Image Kernel Language, like `BokehRenderer` (compiled when first used, no Metal toolchain to build).
    static let hash = """
    float vh13(vec3 p3) { p3 = fract(p3 * 0.1031); p3 += dot(p3, p3.zyx + 31.32); return fract((p3.x + p3.y) * p3.z); }
    """

    // g: tape size W, H, frame seed, one tape pixel
    // bl: brightness blur radius, color blur radius, color shift right, sharpness halo
    // jt: line jitter, whole picture sideways, whole picture up, noise
    // tk: tracking band bottom, height, strength; dropout chance
    // hs: bottom strip height, its shift; left and right edge where the black starts
    // tn: black lift, color saturation, color noise, shape only (1)
    static let tapeSource = hash + """
    vec3 vtap(sampler s, vec2 p, vec4 g, vec4 hs) {
        vec3 c = sample(s, samplerTransform(s, p)).rgb;
        float keep = smoothstep(hs.z - 0.75, hs.z + 0.75, p.x) * (1.0 - smoothstep(hs.w - 0.75, hs.w + 0.75, p.x));
        keep *= 1.0 - step(g.y + 0.5, p.y);
        return c * keep;
    }
    float vluma(vec3 c) { return dot(c, vec3(0.299, 0.587, 0.114)); }
    kernel vec4 bombovhs(sampler src, vec4 g, vec4 bl, vec4 jt, vec4 tk, vec4 hs, vec4 tn)
    {
        vec2 dc = destCoord();
        float u = g.w;
        float seed = g.z;
        float row = floor(dc.y);
        // every line jitters, in small groups and alone, with a slow wave down the picture
        float r1 = vh13(vec3(row, seed, 1.7));
        float r2 = vh13(vec3(floor(row / 4.0), seed, 5.3));
        float dx = (r1 - 0.5) * jt.x + (r2 - 0.5) * jt.x * 0.9 + jt.y
                 + sin(row * 0.023 + seed * 0.37) * jt.x * 0.45;
        // the tracking band: lines torn sideways, more noise and dropouts
        float bt = (dc.y - tk.x) / max(tk.y, 0.001);
        float band = (bt > 0.0 && bt < 1.0) ? sin(bt * 3.14159) * tk.z : 0.0;
        dx += band * (vh13(vec3(floor(row / 2.0), seed, 9.1)) - 0.3) * 16.0 * u;
        // head switching: the bottom lines pulled to the right, more the lower
        float hsT = hs.x > 0.0 ? clamp(1.0 - dc.y / hs.x, 0.0, 1.0) : 0.0;
        dx += hsT * hsT * hs.y * (0.75 + 0.5 * vh13(vec3(row, seed, 3.3)));
        vec2 p = vec2(dc.x - dx, dc.y + jt.z);

        // brightness: soft sideways
        float R = max(bl.x, 0.01);
        vec3 c0 = vtap(src, p, g, hs);
        vec3 a1 = vtap(src, p + vec2(-R, 0.0), g, hs);
        vec3 a2 = vtap(src, p + vec2(-0.5 * R, 0.0), g, hs);
        vec3 a3 = vtap(src, p + vec2(0.5 * R, 0.0), g, hs);
        vec3 a4 = vtap(src, p + vec2(R, 0.0), g, hs);
        float Y = vluma(a1 + 4.0 * a2 + 6.0 * c0 + 4.0 * a3 + a4) / 16.0;
        // and a little up and down (the lines of a field bleed into each other)
        Y = 0.7 * Y + 0.15 * (vluma(vtap(src, p + vec2(0.0, 1.0), g, hs)) + vluma(vtap(src, p + vec2(0.0, -1.0), g, hs)));

        // color: much softer, from the left (it lags and runs right), two lines averaged
        vec3 cs = vec3(0.0);
        vec2 iq = vec2(0.0);
        for (float i = -3.0; i <= 3.0; i += 1.0) {
            vec2 q = vec2(p.x - bl.z + i * bl.y / 3.0, p.y);
            vec3 m = 0.5 * (vtap(src, q, g, hs) + vtap(src, q + vec2(0.0, 1.0), g, hs));
            float w = 4.0 - abs(i);
            cs += w * m;
            iq += w * vec2(dot(m, vec3(0.596, -0.274, -0.322)), dot(m, vec3(0.211, -0.523, 0.312)));
        }
        iq /= 16.0;
        if (tn.w > 0.5) {
            float sh = max(Y, vluma(cs / 16.0));
            return vec4(sh, sh, sh, 1.0);
        }

        // the VCR's sharpness: a light halo on edges
        float far = 2.2 * R + u;
        float Yf = 0.5 * (vluma(vtap(src, p + vec2(-far, 0.0), g, hs)) + vluma(vtap(src, p + vec2(far, 0.0), g, hs)));
        Y += bl.w * (Y - Yf);

        // noise: fine streaky gray, blotchy color
        float loud = 1.0 + 4.0 * band + 4.0 * hsT;
        float gx = floor(dc.x / max(1.6 * u, 1.0));
        Y += (vh13(vec3(gx, row, seed + 31.0)) - 0.5) * jt.w * 0.32 * loud;
        float cx = dc.x / (9.0 * u);
        float cf = fract(cx);
        float cc = floor(cx);
        float n1 = mix(vh13(vec3(cc, row, seed + 11.0)), vh13(vec3(cc + 1.0, row, seed + 11.0)), cf) - 0.5;
        float n2 = mix(vh13(vec3(cc, row, seed + 23.0)), vh13(vec3(cc + 1.0, row, seed + 23.0)), cf) - 0.5;
        iq += vec2(n1, n2) * tn.z * (1.0 + 3.0 * hsT + 2.0 * band);
        iq *= tn.y;

        // dropouts: short white streaks with a tail, more in the bands, now and then a long broken line
        float cw = 28.0 * u;
        float cell = floor(dc.x / cw);
        float chance = tk.w * (1.0 + 30.0 * band + 20.0 * hsT) + 0.5 * band + 0.3 * hsT * hsT;
        float drop = 0.0;
        if (vh13(vec3(cell, row, seed + 41.0)) < chance) {
            float st = vh13(vec3(cell, row, seed + 43.0)) * cw;
            float len = (0.12 + 0.9 * vh13(vec3(cell, row, seed + 47.0))) * cw * 1.5;
            float x0 = dc.x - cell * cw - st;
            if (x0 > 0.0 && x0 < len) { drop = pow(1.0 - x0 / len, 0.7); }
        }
        if (vh13(vec3(row, seed, 53.0)) < tk.w * 0.5) {
            float dash = vh13(vec3(floor(dc.x / (3.0 * u)), row, seed + 59.0));
            drop = max(drop, step(0.5, dash) * 0.75);
        }

        Y = Y * (1.0 - tn.x) + tn.x + band * 0.05;
        Y = mix(Y, 0.97, drop);
        iq *= 1.0 - 0.7 * drop;
        // the tape's color: a touch warm, the whites a little dull
        iq += vec2(0.012, 0.01) * tn.x * 20.0;
        Y = min(Y, 1.0 - tn.x * 0.6);
        vec3 rgb = vec3(Y + 0.956 * iq.x + 0.621 * iq.y, Y - 0.272 * iq.x - 0.647 * iq.y, Y - 1.106 * iq.x + 1.703 * iq.y);
        return vec4(clamp(rgb, 0.0, 1.0), 1.0);
    }
    """

    // d: soft, red/blue fringe, shake, frame seed
    static let tvSource = hash + """
    kernel vec4 bombovhstv(sampler src, vec4 d)
    {
        vec2 dc = destCoord();
        float row = floor(dc.y);
        float wob = (vh13(vec3(row, d.w, 71.0)) - 0.5) * d.z;
        vec2 p = vec2(dc.x - wob, dc.y);
        vec3 a = sample(src, samplerTransform(src, p + vec2(-d.x, 0.0))).rgb;
        vec3 b = sample(src, samplerTransform(src, p)).rgb;
        vec3 c = sample(src, samplerTransform(src, p + vec2(d.x, 0.0))).rgb;
        vec3 soft = 0.25 * a + 0.5 * b + 0.25 * c;
        float r = sample(src, samplerTransform(src, p + vec2(-d.y, 0.0))).r;
        float bl = sample(src, samplerTransform(src, p + vec2(d.y * 0.6, 0.0))).b;
        return vec4(0.45 * soft.r + 0.55 * r, soft.g, 0.6 * soft.b + 0.4 * bl, 1.0);
    }
    """

    static let tape: CIKernel? = CIKernel(source: tapeSource)
    static let tv: CIKernel? = CIKernel(source: tvSource)
}

/// The VCR's screen text: a 5 by 7 pixel font drawn in code (like the character generator chip in a VCR), white
/// with a thin dark rim, no soft shadow. Our own drawing, no font file, no license to keep.
enum VHSFont {
    enum Ink { case white, green, red }

    /// Each letter: 7 rows top down, "#" lit. Width = the row's length. "\u{1}" is the cassette.
    static let glyphs: [Character: [String]] = [
        "0": [".###.", "#...#", "#...#", "#...#", "#...#", "#...#", ".###."],
        "1": ["..#..", ".##..", "..#..", "..#..", "..#..", "..#..", ".###."],
        "2": [".###.", "#...#", "....#", "...#.", "..#..", ".#...", "#####"],
        "3": ["#####", "...#.", "..#..", "...#.", "....#", "#...#", ".###."],
        "4": ["...#.", "..##.", ".#.#.", "#..#.", "#####", "...#.", "...#."],
        "5": ["#####", "#....", "####.", "....#", "....#", "#...#", ".###."],
        "6": ["..##.", ".#...", "#....", "####.", "#...#", "#...#", ".###."],
        "7": ["#####", "....#", "...#.", "..#..", ".#...", ".#...", ".#..."],
        "8": [".###.", "#...#", "#...#", ".###.", "#...#", "#...#", ".###."],
        "9": [".###.", "#...#", "#...#", ".####", "....#", "...#.", ".##.."],
        "A": [".###.", "#...#", "#...#", "#####", "#...#", "#...#", "#...#"],
        "B": ["####.", "#...#", "#...#", "####.", "#...#", "#...#", "####."],
        "C": [".###.", "#...#", "#....", "#....", "#....", "#...#", ".###."],
        "D": ["####.", "#...#", "#...#", "#...#", "#...#", "#...#", "####."],
        "E": ["#####", "#....", "#....", "####.", "#....", "#....", "#####"],
        "F": ["#####", "#....", "#....", "####.", "#....", "#....", "#...."],
        "G": [".###.", "#...#", "#....", "#.###", "#...#", "#...#", ".####"],
        "H": ["#...#", "#...#", "#...#", "#####", "#...#", "#...#", "#...#"],
        "I": [".###.", "..#..", "..#..", "..#..", "..#..", "..#..", ".###."],
        "J": ["..###", "...#.", "...#.", "...#.", "...#.", "#..#.", ".##.."],
        "K": ["#...#", "#..#.", "#.#..", "##...", "#.#..", "#..#.", "#...#"],
        "L": ["#....", "#....", "#....", "#....", "#....", "#....", "#####"],
        "M": ["#...#", "##.##", "#.#.#", "#.#.#", "#...#", "#...#", "#...#"],
        "N": ["#...#", "#...#", "##..#", "#.#.#", "#..##", "#...#", "#...#"],
        "O": [".###.", "#...#", "#...#", "#...#", "#...#", "#...#", ".###."],
        "P": ["####.", "#...#", "#...#", "####.", "#....", "#....", "#...."],
        "Q": [".###.", "#...#", "#...#", "#...#", "#.#.#", "#..#.", ".##.#"],
        "R": ["####.", "#...#", "#...#", "####.", "#.#..", "#..#.", "#...#"],
        "S": [".####", "#....", "#....", ".###.", "....#", "....#", "####."],
        "T": ["#####", "..#..", "..#..", "..#..", "..#..", "..#..", "..#.."],
        "U": ["#...#", "#...#", "#...#", "#...#", "#...#", "#...#", ".###."],
        "V": ["#...#", "#...#", "#...#", "#...#", "#...#", ".#.#.", "..#.."],
        "W": ["#...#", "#...#", "#...#", "#.#.#", "#.#.#", "#.#.#", ".#.#."],
        "X": ["#...#", "#...#", ".#.#.", "..#..", ".#.#.", "#...#", "#...#"],
        "Y": ["#...#", "#...#", ".#.#.", "..#..", "..#..", "..#..", "..#.."],
        "Z": ["#####", "....#", "...#.", "..#..", ".#...", "#....", "#####"],
        ":": ["..", "..", "##", "..", "..", "##", ".."],
        ".": ["..", "..", "..", "..", "..", "##", "##"],
        "-": ["....", "....", "....", "####", "....", "....", "...."],
        "/": ["....#", "....#", "...#.", "..#..", ".#...", "#....", "#...."],
        " ": ["...", "...", "...", "...", "...", "...", "..."],
        "\u{25B6}": ["#...", "##..", "###.", "####", "###.", "##..", "#..."],
        "\u{25CF}": [".....", ".###.", "#####", "#####", "#####", ".###.", "....."],
        "\u{1}": ["###########", "###########", "##..###..##", "#.##.#.##.#", "##..###..##", "###########", "###########"],
    ]

    private static func glyph(_ c: Character) -> [String] { glyphs[c] ?? glyphs[" "]! }

    /// The text's width in pixels: each letter, a dot apart, a dot of rim on each side.
    static func width(_ text: String, dot: CGFloat) -> CGFloat {
        let cols = text.reduce(0) { $0 + glyph($1)[0].count } + max(0, text.count - 1)
        return CGFloat(cols) * dot + 2 * dot
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: CIImage] = [:]

    /// The text in `ink`, the dark rim around it, `dot` pixels a font dot; `box`: on a black box (the timecode).
    /// No color management (Core Image takes the values as they are, the tape picture is in gamma too).
    static func image(_ text: String, dot: CGFloat, ink: Ink, box: Bool = false) -> CIImage? {
        let key = "\(text)|\(dot)|\(ink)|\(box)"
        lock.lock()
        if let hit = cache[key] { lock.unlock(); return hit }
        lock.unlock()
        let pad = box ? 2 * dot : dot
        let wPx = Int((width(text, dot: dot) - 2 * dot + 2 * pad).rounded())
        let hPx = Int((7 * dot + 2 * pad).rounded())
        guard wPx > 0, hPx > 0,
              let ctx = CGContext(data: nil, width: wPx, height: hPx, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // top-down drawing
        ctx.translateBy(x: 0, y: CGFloat(hPx))
        ctx.scaleBy(x: 1, y: -1)
        if box {
            ctx.setFillColor(CGColor(red: 0.02, green: 0.02, blue: 0.03, alpha: 0.92))
            ctx.fill(CGRect(x: 0, y: 0, width: wPx, height: hPx))
        }
        var dots: [CGRect] = []
        var x = pad
        for c in text {
            let g = glyph(c)
            for (r, rowText) in g.enumerated() {
                for (i, ch) in rowText.enumerated() where ch == "#" {
                    dots.append(CGRect(x: x + CGFloat(i) * dot, y: pad + CGFloat(r) * dot, width: dot, height: dot))
                }
            }
            x += CGFloat(g[0].count + 1) * dot
        }
        // the rim: a thin dark outline (a third of a dot, at least a pixel)
        let rim = max(1, (dot * 0.34).rounded())
        ctx.setFillColor(CGColor(red: 0.03, green: 0.03, blue: 0.05, alpha: 0.85))
        // the letters are a little bold sideways, like a VCR's character generator
        let bold = max(1, (dot * 0.34).rounded())
        dots = dots.map { CGRect(x: $0.minX, y: $0.minY, width: $0.width + bold, height: $0.height) }
        for d in dots { ctx.fill(d.insetBy(dx: -rim, dy: -rim)) }
        let color: CGColor
        switch ink {
        case .white: color = CGColor(red: 0.96, green: 0.96, blue: 0.94, alpha: 1)
        case .green: color = CGColor(red: 0.22, green: 0.86, blue: 0.32, alpha: 1)
        case .red: color = CGColor(red: 0.95, green: 0.14, blue: 0.1, alpha: 1)
        }
        ctx.setFillColor(color)
        for d in dots { ctx.fill(d) }
        guard let cg = ctx.makeImage() else { return nil }
        let img = CIImage(cgImage: cg, options: [.colorSpace: NSNull()])
        lock.lock()
        if cache.count > 64 { cache.removeAll() }
        cache[key] = img
        lock.unlock()
        return img
    }
}
