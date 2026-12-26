import AppKit
import AVFoundation
import CoreImage

// Real clips: read, measured by both engines, drawn next to each other. The clips stay where they are and nothing
// made from them goes to git.

struct Clip {
    let url: URL
    let from: Double, to: Double
    var t: [Double] = []
    var size = CGSize.zero          // upright
    var fps = 25.0
    var old: [PathSample] = []
    var motion: StabMotion!
    var msNew = 0.0, msOld = 0.0
}

func wait<T>(_ f: @escaping () async throws -> T) -> T {
    let s = DispatchSemaphore(value: 0)
    var r: Result2<T>!
    Task.detached { do { r = .ok(try await f()) } catch { r = .no(error) }; s.signal() }
    s.wait()
    switch r! { case .ok(let v): return v; case .no(let e): print("chyba: \(e)"); exit(1) }
}
enum Result2<T> { case ok(T), no(Error) }

func open(_ c: Clip, deep: Bool? = nil) -> (AVAssetReader, AVAssetReaderTrackOutput, CMFormatDescription, AVAssetTrack, CGImagePropertyOrientation, Double) {
    wait {
        let a = AVURLAsset(url: c.url)
        let tr = try await a.loadTracks(withMediaType: .video)[0]
        let (f, fps, pref) = try await tr.load(.formatDescriptions, .nominalFrameRate, .preferredTransform)
        let r = try AVAssetReader(asset: a)
        let o = AVAssetReaderTrackOutput(track: tr, outputSettings: SteadyReader.settings(deep: deep ?? SteadyReader.isDeep(f[0])))
        r.timeRange = CMTimeRange(start: CMTime(seconds: c.from, preferredTimescale: 60000), end: CMTime(seconds: c.to, preferredTimescale: 60000))
        r.add(o)
        let deg = atan2(pref.b, pref.a) * 180 / .pi
        let q: CGImagePropertyOrientation = deg > 45 && deg < 135 ? .right : deg < -45 && deg > -135 ? .left : abs(deg) > 135 ? .down : .up
        return (r, o, f[0], tr, q, Double(fps))
    }
}

/// Both engines on one clip.
func analyze(_ url: URL, from: Double, to: Double, oldToo: Bool = true) -> Clip {
    var c = Clip(url: url, from: from, to: to)
    var x = open(c)
    c.fps = x.5
    let d = CMVideoFormatDescriptionGetDimensions(x.2)
    let turned = x.4 == .left || x.4 == .right
    c.size = turned ? CGSize(width: Int(d.height), height: Int(d.width)) : CGSize(width: Int(d.width), height: Int(d.height))
    var t0 = CFAbsoluteTimeGetCurrent()
    c.motion = try! SteadyReader.measure(x.0, x.1, orientation: x.4, from: from, to: to)
    c.t = c.motion.frames!.t
    c.msNew = (CFAbsoluteTimeGetCurrent() - t0) * 1000 / Double(c.t.count)
    guard oldToo else { return c }
    // the old engine exactly as the app runs it: 480 pixels, at most 30 a second, 8 bits
    x = open(c, deep: false)
    let ctx = CIContext(options: [.cacheIntermediates: false])
    t0 = CFAbsoluteTimeGetCurrent()
    guard x.0.startReading() else { print("nejde cist"); exit(1) }
    var next = from, acc = PathSample(t: 0, x: 0, y: 0), prev: CGImage?
    while let sb = x.1.copyNextSampleBuffer() {
        let t = sb.presentationTimeStamp.seconds
        guard t + 1e-4 >= next, let pb = CMSampleBufferGetImageBuffer(sb) else { continue }
        next = t + 1.0 / 30
        autoreleasepool {
            var img = CIImage(cvPixelBuffer: pb).oriented(x.4)
            let e = img.extent, s = min(1, 480 / max(e.width, e.height))
            img = img.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY)).transformed(by: CGAffineTransform(scaleX: s, y: s))
            guard let cg = ctx.createCGImage(img, from: img.extent) else { return }
            if let p = prev, let m = CameraMotion.estimate(from: p, to: cg) {
                acc.x -= m.dx / Double(cg.width); acc.y -= m.dy / Double(cg.height); acc.a -= m.angle; acc.z -= m.logScale
            }
            acc.t = t
            c.old.append(acc)
            prev = cg
        }
    }
    c.msOld = (CFAbsoluteTimeGetCurrent() - t0) * 1000 / Double(max(c.old.count, 1))
    return c
}

/// How the footage moves by the new measurement, lines included: the ruler for clips without a gyro.
func measured(_ m: StabMotion) -> (Int, (x: Double, y: Double)) -> (x: Double, y: Double) {
    let (t, raw, sure) = m.frames!
    let plain = StabBasis(aspect: m.aspect)
    let shots = m.shots(t.count)
    let cam = StabBasis(aspect: m.aspect, lens: StabMotion.lens(raw, sure: sure, shots: shots, basis: plain))
    let s = StabMotion.straightened(raw.map { cam.strengths(plain.matrix($0)) }, t: t, shots: shots, basis: cam, readout: (m.readout[0], m.readout[1]))
    let step = s.moves.map { cam.move($0) }
    let rx = m.readout[0], ry = m.readout[1]
    let cuts = Set(m.cuts)
    return { i, p in
        if cuts.contains(i) { return p }
        // off the lines of the frame before, across, onto the lines of this one
        let a = rx * p.x + ry * p.y
        let q = cam.move(s.speed[i - 1].times(-a).plus(s.bend[i - 1].times(-a * a / 2))).apply(p.x, p.y)
        let r = step[i].apply(q.x, q.y)
        let b = rx * r.x + ry * r.y
        return cam.move(s.speed[i].times(b).plus(s.bend[i].times(b * b / 2))).apply(r.x, r.y)
    }
}

/// How far the measured moves are from the gyro's, px of 1080 a frame: slow error and quick error apart.
func against(_ c: Clip, _ g: Truth) -> String {
    let n = c.t.count, A = c.motion.aspect
    let (t, raw, sure) = c.motion.frames!
    let plain = StabBasis(aspect: A), shots = c.motion.shots(n)
    let cam = StabBasis(aspect: A, lens: StabMotion.lens(raw, sure: sure, shots: shots, basis: plain))
    let s = StabMotion.straightened(raw.map { cam.strengths(plain.matrix($0)) }, t: t, shots: shots, basis: cam, readout: (c.motion.readout[0], c.motion.readout[1]))
    var e = [StabVec](repeating: StabVec(), count: n)
    for i in 1..<n { if let T = g.step(i) { e[i] = plain.strengths(ofMove: cam.move(s.moves[i]).times(T.inverse)) } }
    func rms(_ k: Range<Int>) -> Double {
        let v = e.dropFirst().map { x in k.reduce(0.0) { $0 + x[$1] * x[$1] } }.sorted()
        return (v.reduce(0, +) / Double(v.count)).squareRoot() * 1080
    }
    // what trembles: the error's path less its calm part
    var shake = 0.0
    for j in 0..<8 {
        var p = [Double](repeating: 0, count: n)
        for i in 1..<n { p[i] = p[i - 1] + e[i][j] }
        let q = Scorer.smooth(p, (t[n - 1] - t[0]) / Double(n - 1))
        shake += zip(p, q).reduce(0) { $0 + pow($1.0 - $1.1, 2) } / Double(n)
    }
    return String(format: "   chyba proti gyru na snimek: posun %.2f, otoceni a zoom %.2f, perspektiva %.2f; otres v chybe %.2f px; cteni opravdu %.1f ms, ohnisko opravdu %.2f",
                  rms(0..<2), rms(2..<4), rms(4..<8), shake.squareRoot() * 1080, g.f.readoutSeconds * 1000, g.f.frames[g.start].focalPx / g.f.height)
}

func report(_ c: Clip, _ list: [(String, SteadySettings)], truth: Truth? = nil) {
    let n = c.t.count, A = c.motion.aspect, dt = (c.t[n - 1] - c.t[0]) / Double(n - 1)
    let (_, raw, sure) = c.motion.frames!
    let plain = StabBasis(aspect: A)
    let lens = StabMotion.lens(raw, sure: sure, shots: c.motion.shots(n), basis: plain)
    print(String(format: "\n== %@ %.1f-%.1f s: %d snimku %.2f fps, %.0fx%.0f, nova %.1f ms na snimek, dnesni %.1f", c.url.lastPathComponent, c.from, c.to, n, 1 / dt,
                 c.size.width, c.size.height, c.msNew, c.msOld))
    let bad = sure.filter { $0 <= 0 }.count
    print(String(format: "   cteni %@ ms, ohnisko %.2f vysek, jistota %.2f, nezmereno %d, strihy %@", c.motion.readout.map { String(format: "%.1f", $0 * 1000) }.description,
                 1 / max(lens, 1e-9).squareRoot(), sure.reduce(0, +) / Double(n), bad, c.motion.cuts.description))
    if let g = truth { print(against(c, g)) }
    let see = measured(c.motion)
    func both(_ name: String, _ r: Result) {
        let a = Scorer.score(r, frames: n, dt: dt, aspect: A, follow: see)
        var s = "   " + row(name, a)
        if let g = truth, g.f.usableAsPictureTruth {
            let b = Scorer.score(r, frames: n, dt: dt, aspect: A, follow: g.follow)
            s += String(format: "  | gyro: otres %6.2f trhnuti %6.2f", b.shake, b.jerk)
        }
        print(s)
    }
    both("original", untouched(n))
    if let b = before(c.old, aspect: A, n: n, times: c.t) { both("dnesni", b) }
    for (name, set) in list {
        let t0 = CFAbsoluteTimeGetCurrent()
        guard let k = c.motion.curve(set) else { continue }
        let ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000
        both("nova \(name)" + (set.way == .auto ? " (\(k.way.rawValue))" : ""), after(k))
        if set.way == .auto { print(String(format: "      (vypocet drahy %.0f ms)", ms)) }
    }
}

/// One line a clip: for tuning over a whole set.
func brief(_ c: Clip, _ list: [(String, SteadySettings)], truth: Truth?) {
    let n = c.t.count, A = c.motion.aspect, dt = (c.t[n - 1] - c.t[0]) / Double(n - 1)
    let (_, raw, sure) = c.motion.frames!
    let lens = StabMotion.lens(raw, sure: sure, shots: c.motion.shots(n), basis: StabBasis(aspect: A))
    let see = measured(c.motion)
    func s(_ r: Result) -> String {
        let q = Scorer.score(r, frames: n, dt: dt, aspect: A, follow: see)
        return String(format: "%5.1f/%4.1f z%4.1f b%3.0f", q.shake, q.jerk, q.zoomMost, q.bend)
    }
    var out = c.url.deletingPathExtension().lastPathComponent + String(format: " %4.0ffps %4.1fs ms%4.1f n%d s%d |", c.fps, c.to - c.from, c.msNew, sure.filter { $0 <= 0 }.count, c.motion.cuts.count)
    if let g = truth {
        out += String(format: " cteni %4.1f/%4.1f ohn %5.2f/%5.2f ", -c.motion.readout[1] * 1000, g.f.readoutSeconds * 1000, min(99, 1 / max(lens, 1e-9).squareRoot()), g.f.frames[g.start].focalPx / g.f.height)
            + (g.f.usableAsPictureTruth ? against(c, g).components(separatedBy: ";").prefix(2).joined().replacingOccurrences(of: "   chyba proti gyru na snimek: ", with: "") : "(bez pravdy)") + " |"
    }
    out += " orig " + s(untouched(n)) + " | dnes " + (before(c.old, aspect: A, n: n, times: c.t).map(s) ?? "")
    for (name, set) in list { if let k = c.motion.curve(set) { out += " | \(name) \(k.way.rawValue.prefix(4)) " + s(after(k)) + String(format: " okraj %.1f na kraji %.0f %%", edge(after(k), n, A), k.pressed * 100) } }
    print(out)
}

/// The usual settings with other ends of the zoom: shake, jerks, the zoom really used, how much of the time it leans on
/// the end, and the worst half a second (jerks there, and the most jerks the original has anywhere).
func rooms(_ c: Clip, _ list: [Double], blindly: Bool) {
    let n = c.t.count, A = c.motion.aspect, dt = (c.t[n - 1] - c.t[0]) / Double(n - 1)
    let see = measured(c.motion), name = c.url.deletingPathExtension().lastPathComponent
    var all = [untouched(n)], pressed = [0.0]
    if let b = before(c.old, aspect: A, n: n, times: c.t) { all.append(b); pressed.append(0) }
    for z in list {
        var s = SteadySettings()
        s.maxZoom = z
        guard let k = c.motion.curve(s) else { continue }
        all.append(after(k, name: String(format: "%.2f", z)))
        pressed.append(k.pressed)
    }
    if blindly { blind(c, all); return }
    for (r, p) in zip(all, pressed) {
        let q = Scorer.score(r, frames: n, dt: dt, aspect: A, follow: see)
        print(String(format: "%@;%@;%.3f;%.3f;%.2f;%.3f;%.3f", name, r.name, q.shake, q.jerk, q.zoomMost, p, worst(r, n, dt, A, see)))
    }
}

/// The most jerks in any half a second, px of 1080 a frame.
func worst(_ r: Result, _ n: Int, _ dt: Double, _ A: Double, _ follow: (Int, (x: Double, y: Double)) -> (x: Double, y: Double)) -> Double {
    var each = [Double](repeating: 0, count: n)
    for g in Scorer.grid {
        let q = (x: g.x * A / (16.0 / 9), y: g.y)
        var last = SIMD2<Double>.zero
        for i in 1..<n {
            let c = r.target(i, follow(i, r.source(i - 1, q))), v = SIMD2(c.x - q.x, c.y - q.y)
            if i > 1 { let d = v - last; each[i] += (d * d).sum() / Double(Scorer.grid.count) }
            last = v
        }
    }
    let w = max(2, Int(0.5 / dt))
    guard n > w else { return 0 }
    var sum = each[0..<w].reduce(0, +), most = sum
    for i in w..<n { sum += each[i] - each[i - w]; most = max(most, sum) }
    return (most / Double(w)).squareRoot() * 1080
}

/// How far outside the footage the worst point of the frame's edge looks, px of 1080 (it would show as a smear).
func edge(_ r: Result, _ n: Int, _ A: Double) -> Double {
    var worst = 0.0
    for i in 0..<n { for k in -8...8 { let f = Double(k) / 8
        for p in [(x: f * A / 2, y: 0.5), (x: f * A / 2, y: -0.5), (x: A / 2, y: f / 2), (x: -A / 2, y: f / 2)] {
            let q = r.source(i, p)
            worst = max(worst, abs(q.x) - A / 2, abs(q.y) - 0.5)
        }
    } }
    return worst * 1080
}

/// Measurements kept between runs (while tuning the path the footage needn't be read again).
struct Kept: Codable { var t: [Double]; var old: [PathSample]; var motion: StabMotion; var w: Double; var h: Double; var fps: Double; var msNew: Double; var msOld: Double }
func kept(_ url: URL, from: Double, to: Double, in dir: String?, fresh: Bool, oldToo: Bool = true) -> Clip {
    guard let dir else { return analyze(url, from: from, to: to, oldToo: oldToo) }
    let f = URL(fileURLWithPath: dir).appendingPathComponent(url.deletingPathExtension().lastPathComponent + String(format: "-%.1f-%.1f.json", from, to))
    if !fresh, let d = try? Data(contentsOf: f), let k = try? JSONDecoder().decode(Kept.self, from: d) {
        return Clip(url: url, from: from, to: to, t: k.t, size: CGSize(width: k.w, height: k.h), fps: k.fps, old: k.old, motion: k.motion, msNew: k.msNew, msOld: k.msOld)
    }
    let c = analyze(url, from: from, to: to, oldToo: oldToo)
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    try? JSONEncoder().encode(Kept(t: c.t, old: c.old, motion: c.motion, w: c.size.width, h: c.size.height, fps: c.fps, msNew: c.msNew, msOld: c.msOld)).write(to: f)
    return c
}

/// Original, before and new (and the tripod) in one 720p video.
/// `by`: which analysis each of the sets goes by, when it isn't the clip's own.
func film(_ c: Clip, to out: URL, log: Bool, label: String, sets: [(String, SteadySettings)], by: [StabMotion] = [], span: ClosedRange<Double>? = nil) {
    try? FileManager.default.removeItem(at: out)
    let W = 1280, H = 720
    let wr = try! AVAssetWriter(outputURL: out, fileType: .mp4)
    let inp = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: W, AVVideoHeightKey: H,
        AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 9_000_000, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel]])
    let ad = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: inp, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: W, kCVPixelBufferHeightKey as String: H,
        kCVPixelBufferMetalCompatibilityKey as String: true])
    wr.add(inp)
    wr.startWriting()
    wr.startSession(atSourceTime: .zero)
    let ctx = CIContext(options: [.cacheIntermediates: false])
    let old = Stabilization(strength: 0.6, path: c.old).curve(aspect: Double(c.size.width / c.size.height))
    let new = sets.enumerated().map { i, x in (x.0, (i < by.count ? by[i] : c.motion).curve(x.1)!) }
    let x = open(c)
    x.0.startReading()
    func text(_ s: String) -> CIImage {
        let a = NSAttributedString(string: s, attributes: [.font: NSFont.boldSystemFont(ofSize: 20), .foregroundColor: NSColor.white])
        let f = CIFilter(name: "CIAttributedTextImageGenerator", parameters: ["inputText": a, "inputScaleFactor": 1.0])!
        let t = f.outputImage!
        return t.composited(over: CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0.55)).cropped(to: t.extent.insetBy(dx: -8, dy: -4)))
    }
    var names = [text("Originál")] + (c.old.isEmpty ? [] : [text("Dnešní")])
    names += new.map { text($0.0) }
    let cw = CGFloat(W / 2), ch = CGFloat(H / 2)
    let k = min(cw / c.size.width, ch / c.size.height)
    var n = 0
    while let sb = x.1.copyNextSampleBuffer() {
        guard let pb = CMSampleBufferGetImageBuffer(sb) else { continue }
        autoreleasepool {
            let t = sb.presentationTimeStamp.seconds
            if let span, !span.contains(t) { return }
            var img = CIImage(cvPixelBuffer: pb).oriented(x.4)
            img = img.transformed(by: CGAffineTransform(translationX: -img.extent.minX, y: -img.extent.minY))
            // half size first: the cells are small and every version gets the same start
            let s = min(1, 1920 / max(img.extent.width, img.extent.height))
            img = img.transformed(by: CGAffineTransform(scaleX: s, y: s))
            let z = CGSize(width: img.extent.width.rounded(), height: img.extent.height.rounded()), full = CGRect(origin: .zero, size: z)
            if log {
                img = img.applyingFilter("CIToneCurve", parameters: ["inputPoint0": CIVector(x: 0.1, y: 0), "inputPoint1": CIVector(x: 0.27, y: 0.11),
                    "inputPoint2": CIVector(x: 0.41, y: 0.42), "inputPoint3": CIVector(x: 0.6, y: 0.82), "inputPoint4": CIVector(x: 0.85, y: 1)])
                    .applyingFilter("CIColorControls", parameters: ["inputSaturation": 1.5])
            }
            var cells = [img]
            if let o = old {
                let p = o.pose(at: t)
                let m = CGAffineTransform(translationX: -z.width / 2, y: -z.height / 2).concatenating(CGAffineTransform(scaleX: exp(p.z), y: exp(p.z)))
                    .concatenating(CGAffineTransform(rotationAngle: p.a)).concatenating(CGAffineTransform(translationX: p.x * z.width, y: p.y * z.height))
                    .concatenating(CGAffineTransform(scaleX: p.crop, y: p.crop)).concatenating(CGAffineTransform(translationX: z.width / 2, y: z.height / 2))
                cells.append(img.transformed(by: m).cropped(to: full))
            }
            for (_, q) in new { cells.append(SteadyRenderer.render(img, q.warp(at: t), size: z)) }
            var all = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: W, height: H))
            for (i, cell) in cells.prefix(4).enumerated() {
                let ox = CGFloat(i % 2) * cw + (cw - c.size.width * k) / 2, oy = CGFloat(1 - i / 2) * ch + (ch - c.size.height * k) / 2
                let q = k / s
                all = cell.transformed(by: CGAffineTransform(scaleX: q, y: q).concatenating(CGAffineTransform(translationX: ox, y: oy))).composited(over: all)
                all = names[i].transformed(by: CGAffineTransform(translationX: CGFloat(i % 2) * cw + 16, y: CGFloat(1 - i / 2) * ch + 14)).composited(over: all)
            }
            var o: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, ad.pixelBufferPool!, &o)
            ctx.render(all.cropped(to: CGRect(x: 0, y: 0, width: W, height: H)), to: o!, bounds: CGRect(x: 0, y: 0, width: W, height: H), colorSpace: CGColorSpace(name: CGColorSpace.itur_709))
            while !inp.isReadyForMoreMediaData { usleep(1000) }
            ad.append(o!, withPresentationTime: CMTime(seconds: t - max(c.from, span?.lowerBound ?? 0), preferredTimescale: 60000))
            n += 1
        }
    }
    inp.markAsFinished()
    let s = DispatchSemaphore(value: 0)
    wr.finishWriting { s.signal() }
    s.wait()
    let size = (try? FileManager.default.attributesOfItem(atPath: out.path)[.size] as? Int) ?? 0
    print("   video \(out.lastPathComponent): \(n) snimku, \(size / 1_000_000) MB")
}

/// Frame by frame against the gyro, to find where a clip goes wrong.
func frames(_ c: Clip, _ g: Truth) {
    let (t, raw, sure) = c.motion.frames!
    let plain = StabBasis(aspect: c.motion.aspect)
    for i in 1..<t.count {
        guard let T = g.step(i) else { continue }
        let q = plain.strengths(ofMove: T), e = plain.strengths(ofMove: plain.move(raw[i]).times(T.inverse))
        print(String(format: "%4d %6.2f jistota %.2f  opravdu %6.1f %6.1f  mereno %6.1f %6.1f  chyba %5.1f %5.1f %5.1f %5.1f | %5.1f %5.1f %5.1f %5.1f%@", i, t[i], sure[i], q[0] * 1080, q[1] * 1080, raw[i][0] * 1080, raw[i][1] * 1080,
                     e[0] * 1080, e[1] * 1080, e[2] * 1080, e[3] * 1080, e[4] * 1080, e[5] * 1080, e[6] * 1080, e[7] * 1080, g.same(i) ? " stejny" : ""))
    }
}

/// What the gyro says the picture did, lines included, in the terms the tracker measures.
func seenByTruth(_ c: Clip, _ g: Truth) -> [StabVec] { seen(c.t.count, c.motion.aspect, g.follow) }
func seen(_ n: Int, _ A: Double, _ follow: (Int, (x: Double, y: Double)) -> (x: Double, y: Double)) -> [StabVec] {
    let b = StabBasis(aspect: A)
    return (0..<n).map { i in
        guard i > 0 else { return StabVec() }
        // least squares in the eight strengths, a few rounds
        var m = Mat3.identity
        for _ in 0..<4 {
            var M = [Double](repeating: 0, count: 64), r = [Double](repeating: 0, count: 8)
            for iy in 0..<8 { for ix in 0..<12 {
                let p = (x: ((Double(ix) + 0.5) / 12 - 0.5) * A * 0.95, y: ((Double(iy) + 0.5) / 8 - 0.5) * 0.95)
                let to = follow(i, p), at = m.apply(p.x, p.y)
                for j in 0..<8 {
                    let f = b.field(j, at.x, at.y)
                    r[j] += f.x * (to.x - at.x) + f.y * (to.y - at.y)
                    for k in j..<8 { let q = b.field(k, at.x, at.y); M[j * 8 + k] += f.x * q.x + f.y * q.y }
                }
            } }
            guard let x = SteadyTracker.solve8(&M, &r) else { break }
            m = b.move(StabVec(x)).times(m)
        }
        return b.strengths(ofMove: m)
    }
}

func readoutCheck(_ c: Clip, _ g: Truth) {
    let (t, raw, sure) = c.motion.frames!
    let real = seenByTruth(c, g), b = StabBasis(aspect: c.motion.aspect)
    func slope(_ x: [Double], _ y: [Double]) -> String {
        let xx = zip(x, x).reduce(0) { $0 + $1.0 * $1.1 }, xy = zip(x, y).reduce(0) { $0 + $1.0 * $1.1 }, yy = zip(y, y).reduce(0) { $0 + $1.0 * $1.1 }
        return String(format: "%.2f (r %.2f)", xy / xx, xy / (xx * yy).squareRoot())
    }
    var out = c.url.lastPathComponent
    for j in 0..<8 { out += " \(j): " + slope(real.map { $0[j] }, raw.map { $0[j] }) }
    print(out)
    let shots = c.motion.shots(t.count)
    let r1 = SteadyMeasure.readout(raw, sure: sure, t: t, cuts: c.motion.cuts, basis: b), r2 = SteadyMeasure.readout(real, sure: sure, t: t, cuts: c.motion.cuts, basis: b)
    var mixed = real
    for i in mixed.indices { mixed[i][4] = raw[i][4]; mixed[i][5] = raw[i][5] }
    let r3 = SteadyMeasure.readout(mixed, sure: sure, t: t, cuts: c.motion.cuts, basis: b)
    let s1 = StabMotion.speeds(raw, t: t, shots: shots).speed, s2 = StabMotion.speeds(real, t: t, shots: shots).speed
    let d1 = (1..<t.count).map { s1[$0][1] - s1[$0 - 1][1] }, d2 = (1..<t.count).map { s2[$0][1] - s2[$0 - 1][1] }
    print(String(format: "   cteni: z obrazu %.1f, z gyra %.1f, zkoseni z obrazu a rychlost z gyra %.1f, opravdu %.1f; zmena rychlosti mereno/opravdu ", -r1.y * 1000, -r2.y * 1000, -r3.y * 1000, g.f.readoutSeconds * 1000) + slope(d2, d1))
}

/// How far the measured moves are from the truth (rms a frame, px of 1080) when the lines are straightened with `r`.
func missed(_ c: Clip, _ g: Truth, _ r: (x: Double, y: Double)) -> Double {
    let (t, raw, sure) = c.motion.frames!, A = c.motion.aspect
    let plain = StabBasis(aspect: A), shots = c.motion.shots(t.count)
    let cam = StabBasis(aspect: A, lens: StabMotion.lens(raw, sure: sure, shots: shots, basis: plain))
    let s = StabMotion.straightened(raw.map { cam.strengths(plain.matrix($0)) }, t: t, shots: shots, basis: cam, readout: r)
    let e = (1..<t.count).compactMap { i in g.step(i).map { pow(plain.strengths(ofMove: cam.move(s.moves[i]).times($0.inverse)).size, 2) } }
    return (e.reduce(0, +) / Double(max(e.count, 1))).squareRoot() * 1080
}

/// The same by the eight ways.
func missedWays(_ c: Clip, _ g: Truth, _ r: (x: Double, y: Double)) -> String {
    let (t, raw, sure) = c.motion.frames!, A = c.motion.aspect
    let plain = StabBasis(aspect: A), shots = c.motion.shots(t.count)
    let cam = StabBasis(aspect: A, lens: StabMotion.lens(raw, sure: sure, shots: shots, basis: plain))
    let s = StabMotion.straightened(raw.map { cam.strengths(plain.matrix($0)) }, t: t, shots: shots, basis: cam, readout: r)
    let e = (1..<t.count).compactMap { i in g.step(i).map { plain.strengths(ofMove: cam.move(s.moves[i]).times($0.inverse)) } }
    return (0..<8).map { j in
        let v = e.map { $0[j] * $0[j] }.sorted()
        return String(format: "%6.3f/%5.3f", (v.reduce(0, +) / Double(v.count)).squareRoot() * 1080, v[v.count / 2].squareRoot() * 1080)
    }.joined(separator: " ")
}

func scan(_ c: Clip, _ list: [(String, SteadySettings)]) {
    let n = c.t.count, A = c.motion.aspect, dt = (c.t[n - 1] - c.t[0]) / Double(n - 1), see = measured(c.motion)
    func s(_ r: Result) -> String { let q = Scorer.score(r, frames: n, dt: dt, aspect: A, follow: see); return String(format: "%5.1f/%4.2f z%4.1f", q.shake, q.jerk, q.zoomMost) }
    var out = c.url.deletingPathExtension().lastPathComponent + " orig " + s(untouched(n)) + " dnes " + (before(c.old, aspect: A, n: n, times: c.t).map(s) ?? "")
    for (k, (name, set)) in list.enumerated() { if let q = c.motion.curve(set) { out += (k % 4 == 0 ? "\n      " : " | ") + name + " " + s(after(q)) } }
    print(out)
}
