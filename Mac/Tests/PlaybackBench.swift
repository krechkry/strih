import AVFoundation
import CoreImage
import XCTest
@testable import Bombocut

/// How smoothly the window's player plays: the real player, the real drawing, footage in 4K drawn here.
/// Only with `TEST_RUNNER_BOMBOCUT_PLAY=1` (or a list of cases, "blur,shutter"), the numbers depend on the Mac.
@MainActor
final class PlaybackBench: XCTestCase {
    /// Footage with a lot of detail that moves, as big as a camera makes it (HEVC, a whole picture once a second).
    static func footage(_ w: Int, _ h: Int, fps: Int, seconds: Int = 10, moves: Double = 480) async throws -> String {
        let name = "bench-\(w)x\(h)-\(fps)-\(seconds)-\(Int(moves)).mov", url = Paths.mediaURL(name)
        if FileManager.default.fileExists(atPath: url.path) { return name }
        Paths.ensure()
        let tmp = url.appendingPathExtension("part.mov")
        try? FileManager.default.removeItem(at: tmp)
        let out = try AVAssetWriter(outputURL: tmp, fileType: .mov)
        let v = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: w, AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 80_000_000 * w / 3840, AVVideoMaxKeyFrameIntervalKey: fps, AVVideoExpectedSourceFrameRateKey: fps]])
        let into = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: v, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Int]()])
        v.expectsMediaDataInRealTime = false
        out.add(v)
        guard out.startWriting() else { throw out.error ?? CompositionBuilder.err("writer") }
        out.startSession(atSourceTime: .zero)
        let ctx = CIContext(), frame = CGRect(x: 0, y: 0, width: w, height: h)
        let noise = CIFilter(name: "CIRandomGenerator")!.outputImage!.transformed(by: CGAffineTransform(scaleX: 9, y: 9))
            .applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 0.5, kCIInputSaturationKey: 0.4])
            .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1)])
        for k in 0..<seconds * fps {
            let t = Double(k) / Double(fps)
            var pb: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, into.pixelBufferPool!, &pb)
            let ball = CIFilter(name: "CIRadialGradient", parameters: [
                "inputCenter": CIVector(x: CGFloat(w) * (0.5 + 0.35 * sin(t * 2.2)), y: CGFloat(h) * (0.5 + 0.3 * cos(t * 1.7))),
                "inputRadius0": CGFloat(h) * 0.12, "inputRadius1": CGFloat(h) * 0.125,
                "inputColor0": CIColor(red: 0.95, green: 0.8, blue: 0.1), "inputColor1": CIColor(red: 0, green: 0, blue: 0, alpha: 0)])!.outputImage!
            let i = ball.composited(over: noise.transformed(by: CGAffineTransform(translationX: -moves * t * Double(w) / 3840, y: 60 * t))).cropped(to: frame)
            ctx.render(i, to: pb!, bounds: frame, colorSpace: CGColorSpace(name: CGColorSpace.itur_709)!)
            while !v.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(1)) }
            into.append(pb!, withPresentationTime: CMTime(value: CMTimeValue(k), timescale: Int32(fps)))
        }
        v.markAsFinished()
        await out.finishWriting()
        guard out.status == .completed else { throw out.error ?? CompositionBuilder.err("writer") }
        try FileManager.default.moveItem(at: tmp, to: url)
        return name
    }

    static func show(_ p: Project) {
        LookStore.shared.update(p.clips)
        CutLive.shared.update(p.clips)
        StackStore.shared.update(p)
        CaptionStore.shared.update(p.captionTracks)
        OverlayStore.shared.update(p)
    }

    struct Played {
        /// Pictures the video has, that were drawn, and that were there in time to be seen.
        var all = 0, drawn = 0, seen = 0
        var longest = 0.0
        /// Milliseconds from the moment the footage was there to the finished picture.
        var middle = 0.0, slow = 0.0
        /// Milliseconds a jump to another place takes.
        var seek = 0.0, seekSlow = 0.0
    }

    static func play(_ p: Project, seconds: Double = 6, seeks: Bool = true) async throws -> Played {
        show(p)
        let b = try await CompositionBuilder.build(project: p, renderSize: p.canvas.size(shortSide: 1080), fps: 30, preview: true)
        let vc = b.videoComposition.mutableCopy() as! AVMutableVideoComposition
        vc.customVideoCompositorClass = b.videoComposition.customVideoCompositorClass == DeepFrameCompositor.self ? TimedDeep.self : TimedCompositor.self
        let item = AVPlayerItem(asset: b.composition)
        item.videoComposition = vc
        item.audioMix = b.audioMix
        let look = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        item.add(look)
        let player = AVPlayer(playerItem: item)
        player.automaticallyWaitsToMinimizeStalling = false
        player.isMuted = true
        while item.status == .unknown { try await Task.sleep(for: .milliseconds(5)) }
        if let e = item.error { throw e }
        func cm(_ t: Double) -> CMTime { CMTime(seconds: t, preferredTimescale: 60000) }
        await player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
        var r = Played()
        // (`BOMBOCUT_PLAY_STILL`: as it was when the Mac's window didn't say that it plays)
        if ProcessInfo.processInfo.environment["BOMBOCUT_PLAY_STILL"] == nil { HeavyFX.shared.setPlaying(true) }
        Timings.shared.start()
        let begun = CACurrentMediaTime()
        player.rate = 1
        var at: [Double] = [], last = -1.0
        let long = min(seconds, b.duration - 0.2)
        // (seen as the screen sees it: asked 120 times a second)
        while CACurrentMediaTime() - begun < long + 0.3 {
            let t = look.itemTime(forHostTime: CACurrentMediaTime())
            if look.hasNewPixelBuffer(forItemTime: t) {
                var shown = CMTime.zero
                if look.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: &shown) != nil, shown.seconds > last + 0.0005 { last = shown.seconds; at.append(CACurrentMediaTime()) }
            }
            if player.currentTime().seconds >= long { break }
            try await Task.sleep(for: .microseconds(8300))
        }
        player.rate = 0
        HeavyFX.shared.setPlaying(false)
        let made = Timings.shared.stop().sorted()
        r.all = Int((long / vc.frameDuration.seconds).rounded())
        r.drawn = made.count
        r.seen = at.count
        r.longest = zip(at.dropFirst(), at).map { $0 - $1 }.max() ?? long
        if !made.isEmpty { (r.middle, r.slow) = (made[made.count / 2] * 1000, made[made.count * 95 / 100] * 1000) }
        guard seeks else { return r }
        var took: [Double] = []
        for k in 0..<24 {
            let t = CACurrentMediaTime()
            await player.seek(to: cm(Double((k * 37) % 91) / 91 * (b.duration - 0.2)), toleranceBefore: .zero, toleranceAfter: .zero)
            took.append((CACurrentMediaTime() - t) * 1000)
        }
        took.sort()
        (r.seek, r.seekSlow) = (took[12], took[22])
        player.replaceCurrentItem(with: nil)
        return r
    }

    func testPlaying() async throws {
        guard let want = ProcessInfo.processInfo.environment["BOMBOCUT_PLAY"] else { throw XCTSkip("only when asked") }
        let only = want == "1" ? [] : want.split(separator: ",").map(String.init)
        let copies = ProcessInfo.processInfo.environment["BOMBOCUT_PLAY_COPIES"] != "0"
        let sources = (ProcessInfo.processInfo.environment["BOMBOCUT_PLAY_FROM"] ?? "4k25,4k50").split(separator: ",")
        for s in sources {
            let fps = s.hasSuffix("50") ? 50 : 25, hd = s.hasPrefix("hd")
            // (a file of one's own instead: people, whom masks look for)
            let file: String
            if s.hasPrefix("/") {
                file = URL(fileURLWithPath: String(s)).lastPathComponent
                Paths.ensure()
                try? FileManager.default.createSymbolicLink(at: Paths.mediaURL(file), withDestinationURL: URL(fileURLWithPath: String(s)))
            } else { file = try await Self.footage(hd ? 1920 : 3840, hd ? 1080 : 2160, fps: fps) }
            for copy in hd ? [false] : copies ? [false, true] : [false] {
                if copy { _ = await Proxies.make(file) } else { try? FileManager.default.removeItem(at: Proxies.url(file)) }
                for (name, p) in try await Self.cases(file) where only.isEmpty || only.contains(where: { name == $0 || $0.hasSuffix("*") && name.hasPrefix($0.dropLast()) }) {
                    let r = try await Self.play(p)
                    print(String(format: "PLAY %@%@ %@: seen %d of %d, drawn %d, longest gap %.0f ms, picture %.1f / %.1f ms, jump %.0f / %.0f ms",
                                 (String(s) as NSString).lastPathComponent, copy ? "+copy" : "", name.padding(toLength: 14, withPad: " ", startingAt: 0),
                                 r.seen, r.all, r.drawn, r.longest * 1000, r.middle, r.slow, r.seek, r.seekSlow))
                }
            }
            try? FileManager.default.removeItem(at: Proxies.url(file))
        }
    }

    static func cases(_ file: String) async throws -> [(String, Project)] {
        func project(_ name: String, _ change: (inout Clip) -> Void = { _ in }, _ more: (inout Project) -> Void = { _ in }) -> (String, Project) {
            var c = Clip(mediaFile: file, sourceDuration: 10)
            (c.outPoint, c.aspect, c.fill) = (10, 16.0 / 9, true)
            change(&c)
            var p = Project(name: name)
            p.canvas = Canvas(ratioW: 16, ratioH: 9)
            p.clips = [c]
            more(&p)
            return (name, p)
        }
        func over(_ change: @escaping (inout Clip) -> Void) -> (inout Project) -> Void {
            { p in
                var c = p.clips[0]
                change(&c)
                c.transform.scale = 0.5
                p.overlays = [Overlay.of(c, at: 0, canvas: p.canvas.aspect)]
                p.normalizeOverlays()
            }
        }
        func adjusted(_ k: FXKind) -> (inout Project) -> Void {
            { p in
                var o = Overlay(kind: .adjustment, start: 0, duration: 10)
                o.fxs = [ClipFX.factory(k)]
                p.overlays = [o]
                p.normalizeOverlays()
            }
        }
        let blur: (inout Clip) -> Void = { $0.motionBlurOn = true; $0.motionBlur = 0.5 }
        let bend: (inout Clip) -> Void = { $0.speedCurve = [SpeedPoint(t: 0, v: 1), SpeedPoint(t: 0.35, v: 3), SpeedPoint(t: 0.6, v: 0.4), SpeedPoint(t: 1, v: 1)] }
        func fx(_ k: FXKind) -> (inout Clip) -> Void { { $0.fxs = [ClipFX.factory(k)] } }
        var all = [
            project("plain"), project("blur", blur), project("shutter", fx(.slowShutter)), project("both") { blur(&$0); fx(.slowShutter)(&$0) },
            project("bend", bend), project("bend-blur") { bend(&$0); blur(&$0) }, project("bend-shutter") { bend(&$0); fx(.slowShutter)(&$0) },
            project("over", { _ in }, over { _ in }), project("over-blur", { _ in }, over(blur)), project("over-shutter", { _ in }, over(fx(.slowShutter))),
            project("adjust-shutter", { _ in }, adjusted(.slowShutter)), project("slow") { $0.speed = 0.5; $0.smoothSlowMo = true },
        ]
        for k in FXKind.allCases where k != .slowShutter { all.append(project("fx-\(k)", fx(k))) }
        all.append(project("mask-subject") { $0.mask = SubjectMask(kind: .subject, blur: 0.6) })
        for k in CutStyleKind.allCases {
            var (name, p) = project("cut-\(k)")
            var a = p.clips[0], b = p.clips[0]
            (a.outPoint, b.id, b.inPoint) = (4, UUID(), 4)
            b.cut = CutTransition(kind: .fade, duration: 1.5, handles: true, style: CutStyle.factory(k))
            p.clips = [a, b]
            all.append((name, p))
        }
        var smooth = project("cut-smooth").1
        var a = smooth.clips[0], b = smooth.clips[0]
        (a.outPoint, b.id, b.inPoint) = (4, UUID(), 4)
        b.cut = CutTransition(kind: .smooth, duration: 1.5, handles: true)
        smooth.clips = [a, b]
        all.append(("cut-smooth", smooth))
        all.append(project("adjust-censor", { _ in }, adjusted(.censor)))
        all.append(project("adjust-lens", { _ in }, adjusted(.lensBlur)))
        all.append(project("mask-person") { $0.mask = SubjectMask(kind: .person, blur: 0.6) })
        return all
    }
}

/// When the footage of each picture was there and when it was finished.
final class Timings: @unchecked Sendable {
    static let shared = Timings()
    private let lock = NSLock()
    private var on = false, all: [Double] = []
    func start() { lock.lock(); on = true; all = []; lock.unlock() }
    func add(_ s: Double) { lock.lock(); if on { all.append(s) }; lock.unlock() }
    func stop() -> [Double] { lock.lock(); defer { lock.unlock() }; on = false; return all }
}

private struct TimedRequest: FrameRequest {
    let of: AVAsynchronousVideoCompositionRequest
    let began = CACurrentMediaTime()
    var instruction: ClipInstruction? { of.instruction }
    var time: CMTime { of.time }
    var size: CGSize { of.size }
    func source(_ track: CMPersistentTrackID) -> CVPixelBuffer? { of.source(track) }
    func newFrame() -> CVPixelBuffer? { of.newFrame() }
    func done(_ frame: CVPixelBuffer) { Timings.shared.add(CACurrentMediaTime() - began); of.done(frame) }
    func failed(_ error: Error) { of.failed(error) }
}
final class TimedCompositor: FrameCompositor, @unchecked Sendable {
    override func startRequest(_ r: AVAsynchronousVideoCompositionRequest) { draw(TimedRequest(of: r)) }
}
final class TimedDeep: FrameCompositor, @unchecked Sendable {
    override class var deep: Bool { true }
    override func startRequest(_ r: AVAsynchronousVideoCompositionRequest) { draw(TimedRequest(of: r)) }
}

@MainActor
extension PlaybackBench {
    /// What one blurred picture costs by itself, nothing else asked of the engine.
    func testEngineAlone() async throws {
        guard ProcessInfo.processInfo.environment["BOMBOCUT_PLAY"] != nil else { throw XCTSkip("only when asked") }
        let file = try await Self.footage(3840, 2160, fps: 25)
        let f = try await Self.pictures(file, 14, width: 3840)
        for (w, h) in [(634, 356), (864, 486), (1152, 648), (1920, 1080)] {
            var ms: [Double] = []
            for k in 1..<13 {
                let t = CACurrentMediaTime()
                await withCheckedContinuation { c in
                    SmoothFrames.shared.motionBlur(cur: f[k], prev: f[k - 1], next: f[k + 1], strength: 0.5, time: CMTime(value: CMTimeValue(k), timescale: 25),
                                                   work: CGSize(width: w, height: h)) { _ in c.resume() }
                }
                ms.append((CACurrentMediaTime() - t) * 1000)
            }
            let s = ms.dropFirst().sorted()
            print(String(format: "BENCH engine blur %dx%d: first %.0f ms, middle %.1f, best %.1f, worst %.1f", w, h, ms[0], s[s.count / 2], s.first!, s.last!))
            var sm: [Double] = []
            for k in 1..<13 {
                let t = CACurrentMediaTime()
                await withCheckedContinuation { c in
                    SmoothFrames.shared.interpolate(cur: f[k], next: f[k + 1], phase: 0.5, time: CMTime(value: CMTimeValue(k), timescale: 25),
                                                    work: CGSize(width: w, height: h)) { _ in c.resume() }
                }
                sm.append((CACurrentMediaTime() - t) * 1000)
            }
            let q = sm.dropFirst().sorted()
            print(String(format: "BENCH engine between %dx%d: first %.0f ms, middle %.1f, best %.1f, worst %.1f", w, h, sm[0], q[q.count / 2], q.first!, q.last!))
        }
    }

    /// The first pictures of a file as the compositor gets them.
    static func pictures(_ file: String, _ n: Int, width: Int, from: Double = 0) async throws -> [CVPixelBuffer] {
        let a = AVURLAsset(url: Paths.mediaURL(file)), t = try await a.loadTracks(withMediaType: .video)[0]
        let r = try AVAssetReader(asset: a)
        r.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 600), duration: .positiveInfinity)
        let o = AVAssetReaderTrackOutput(track: t, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferMetalCompatibilityKey as String: true,
                                                                   kCVPixelBufferIOSurfacePropertiesKey as String: [String: Int]()])
        r.add(o)
        r.startReading()
        var all: [CVPixelBuffer] = []
        while all.count < n, let s = o.copyNextSampleBuffer() { if let b = CMSampleBufferGetImageBuffer(s) { all.append(b) } }
        return all
    }
}

@MainActor
extension PlaybackBench {
    static func gray(_ i: CIImage, _ size: CGSize) -> [Float] {
        let s = i.transformed(by: CGAffineTransform(scaleX: size.width / i.extent.width, y: size.height / i.extent.height))
        var d = [UInt8](repeating: 0, count: Int(size.width * size.height) * 4)
        CIContext().render(s, toBitmap: &d, rowBytes: Int(size.width) * 4, bounds: CGRect(origin: .zero, size: size), format: .BGRA8, colorSpace: FrameCompositor.videoSpace)
        return stride(from: 0, to: d.count, by: 4).map { (Float(d[$0]) + 2 * Float(d[$0 + 1]) + Float(d[$0 + 2])) / 4 }
    }
    static func off(_ a: [Float], _ b: [Float]) -> Double { Double(zip(a, b).reduce(0) { $0 + abs($1.0 - $1.1) }) / Double(a.count) }

    /// The quick pictures against Apple's engine: how long they take and how far they are from it.
    func testQuickAgainstEngine() async throws {
        guard let mode = ProcessInfo.processInfo.environment["BOMBOCUT_PLAY"] else { throw XCTSkip("only when asked") }
        let q = try XCTUnwrap(QuickMotion.shared)
        let file = ProcessInfo.processInfo.environment["BOMBOCUT_PLAY_FILE"]
        let name: String
        if let file { name = URL(fileURLWithPath: file).lastPathComponent; Paths.ensure(); try? FileManager.default.createSymbolicLink(at: Paths.mediaURL(name), withDestinationURL: URL(fileURLWithPath: file)) }
        else { name = try await Self.footage(3840, 2160, fps: 25) }
        let from = Double(ProcessInfo.processInfo.environment["BOMBOCUT_PLAY_AT"] ?? "0")!
        let f = try await Self.pictures(name, 14, width: 3840, from: from)
        let W = CVPixelBufferGetWidth(f[0]), H = CVPixelBufferGetHeight(f[0])
        let work = SmoothFrames.workSize(source: CGSize(width: W, height: H), render: CGSize(width: 1920, height: 1920), preview: false)
        let small = CGSize(width: work.width / 2, height: work.height / 2)
        let out = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("quick")
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        func keep(_ i: CIImage, _ n: String) {
            let s = i.transformed(by: CGAffineTransform(scaleX: work.width / i.extent.width, y: work.height / i.extent.height))
            try? CIContext().writeJPEGRepresentation(of: s, to: out.appendingPathComponent(n + ".jpg"), colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        }
        for (what, step, strength) in [("blur 50", 1, 0.5), ("blur 100", 1, 1.0), ("shutter", 2, 1.0)] {
            let k = 6
            let t = CMTime(value: CMTimeValue(k), timescale: 25)
            func engine(_ a: CVPixelBuffer?, _ b: CVPixelBuffer?) async -> CIImage {
                await withCheckedContinuation { c in
                    SmoothFrames.shared.motionBlur(cur: f[k], prev: a, next: b, strength: strength, time: t, work: work) { i in nonisolated(unsafe) let i = i; c.resume(returning: i) }
                }
            }
            for (side, a, b) in [("both", f[k - step], f[k + step]), ("forward", nil, f[k + step]), ("back", f[k - step], nil)] as [(String, CVPixelBuffer?, CVPixelBuffer?)] {
                let e = await engine(a, b)
                _ = q.blur(cur: f[k], prev: a, next: b, strength: strength, work: work)
                var ms: [Double] = []
                var i = CIImage()
                for _ in 0..<20 {
                    let t0 = CACurrentMediaTime()
                    i = try XCTUnwrap(q.blur(cur: f[k], prev: a, next: b, strength: strength, work: work))
                    ms.append((CACurrentMediaTime() - t0) * 1000)
                }
                ms.sort()
                let want = Self.gray(e, small)
                let sweep = [0.6, 0.8, 1.0, 1.2, 1.4, 1.6, 1.8, 2.0, 2.4].map { s in String(format: "%.1f: %.2f", s, Self.off(Self.gray(q.blur(cur: f[k], prev: a, next: b, strength: strength * s, work: work)!, small), want)) }
                print(String(format: "BENCH quick %@ %@: %.1f ms (worst %.1f, GPU %.2f), off by %.2f, sharp frame %.2f, average %.2f, sweep %@", what, side, ms[10], ms[19], q.takes,
                             Self.off(Self.gray(i, small), want), Self.off(Self.gray(CIImage(video: f[k]), small), want),
                             Self.off(Self.gray(SmoothFrames.average(f[k], a, b, strength), small), want), sweep.joined(separator: " ")))
                if side == "both" { keep(e, "\(what)-engine"); keep(i, "\(what)-quick"); keep(CIImage(video: f[k]), "sharp") }
            }
        }
        // a frame between two of them, against the real one that was there
        let real = Self.gray(CIImage(video: f[6]), small), t = CMTime(value: 5, timescale: 25)
        let e: CIImage = await withCheckedContinuation { c in SmoothFrames.shared.interpolate(cur: f[5], next: f[7], phase: 0.5, time: t, work: work) { i in nonisolated(unsafe) let i = i; c.resume(returning: i) } }
        _ = q.between(cur: f[5], next: f[7], phase: 0.5, work: work)
        let t0 = CACurrentMediaTime()
        let i = try XCTUnwrap(q.between(cur: f[5], next: f[7], phase: 0.5, work: work))
        print(String(format: "BENCH quick between: %.1f ms, off by %.2f, engine %.2f, blend %.2f", (CACurrentMediaTime() - t0) * 1000, Self.off(Self.gray(i, small), real),
                     Self.off(Self.gray(e, small), real), Self.off(Self.gray(SmoothFrames.blend(f[5], f[7], 0.5), small), real)))
        keep(e, "between-engine"); keep(i, "between-quick")
        print("BENCH pictures in", out.path, mode)
    }
}

@MainActor
extension PlaybackBench {
    /// How the GPU's time grows with the picture: what a chip with fewer cores will need can be told from it.
    func testQuickBySize() async throws {
        guard ProcessInfo.processInfo.environment["BOMBOCUT_PLAY"] != nil else { throw XCTSkip("only when asked") }
        let q = try XCTUnwrap(QuickMotion.shared), f = try await Self.pictures(try await Self.footage(3840, 2160, fps: 25), 8, width: 3840)
        for (w, h) in [(960, 540), (1920, 1080), (3840, 2160)] {
            for _ in 0..<60 { _ = q.blur(cur: f[4], prev: f[2], next: f[6], strength: 1, work: CGSize(width: w, height: h)) }
            print(String(format: "BENCH quick at %dx%d: GPU %.2f ms", w, h, q.takes))
        }
    }
}
