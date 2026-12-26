import AVFoundation
import CoreImage
import XCTest
@testable import Bombocut

/// Evening out the sharpness of a stabilized shot (iOS 1.6 01): the blurred frames get closer to the sharp ones, every
/// export makes the same pictures wherever it starts, nothing crosses a cut, and switched off nothing changes at all.
@MainActor
final class EvenSharpTests: XCTestCase {
    nonisolated(unsafe) private static var shot = "", other = "", twice = ""
    nonisolated(unsafe) private static var motion: StabMotion!, doubled: StabMotion!
    private static let count = 90, size = CGSize(width: 960, height: 540)

    override func setUp() async throws {
        Paths.ensure()
        guard Self.shot.isEmpty else { return }
        Self.shot = try await Self.film(seed: 1)
        Self.other = try await Self.film(seed: 2)
        Self.twice = try await Self.film(seed: 3, cut: 45)
        Self.motion = try await Analyzer.cameraMotion(.file(Self.shot), from: 0, to: 3, progress: { _ in }, isCancelled: { false })
        Self.doubled = try await Analyzer.cameraMotion(.file(Self.twice), from: 0, to: 3, progress: { _ in }, isCancelled: { false })
    }

    override func tearDown() async throws { TestRender.share(Project(name: "none")) }

    override class func tearDown() {
        for f in [shot, other, twice] { try? FileManager.default.removeItem(at: Paths.mediaURL(f)) }
        (shot, other, twice) = ("", "", "")
    }

    // MARK: Made-up footage

    /// Where the camera of the made-up shot is at frame i (pixels), and how the hand moved while the shutter was open.
    private nonisolated static func hand(_ i: Int) -> (x: Double, y: Double, blur: Double) {
        let s = Double(i) / 30
        // (every now and then a frame or two are blurred, like from a hand)
        let blur: [Double] = [0, 0, 9, 0, 14, 5, 0, 0, 12, 3]
        return (18 * sin(s * 7) + 6 * sin(s * 31), 12 * cos(s * 5) + 4 * sin(s * 27), blur[(i * 7 + i / 10) % 10])
    }

    private nonisolated static func dots(_ seed: Int, _ w: Int, _ h: Int) -> CIImage {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(red: 0.45, green: 0.5, blue: 0.4, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        var r = UInt64(seed) &* 0x9E37_79B9_7F4A_7C15
        func next(_ n: Int) -> Int { r = r &* 6364136223846793005 &+ 1442695040888963407; return Int((r >> 33) % UInt64(n)) }
        for _ in 0..<9000 {
            let v = Double(next(100)) / 100
            c.setFillColor(CGColor(red: v, green: Double(next(100)) / 100, blue: 1 - v, alpha: 0.8))
            c.fill(CGRect(x: next(w), y: next(h), width: 2 + next(9), height: 2 + next(9)))
        }
        return CIImage(cgImage: c.makeImage()!, options: [.colorSpace: NSNull()])
    }

    /// Frame i of it.
    private nonisolated static func picture(_ all: CIImage, _ i: Int, blurred: Bool = true) -> CIImage {
        let p = hand(i)
        var img = all
        if blurred, p.blur > 0 { img = img.clampedToExtent().applyingFilter("CIMotionBlur", parameters: [kCIInputRadiusKey: p.blur / 2, kCIInputAngleKey: Double(i)]) }
        return img.transformed(by: CGAffineTransform(translationX: -80 + p.x, y: -60 + p.y)).cropped(to: CGRect(origin: .zero, size: size))
    }

    private static func film(seed: Int, cut: Int? = nil) async throws -> String {
        let name = "test-\(UUID().uuidString).mp4", w = Int(size.width), h = Int(size.height)
        let writer = try AVAssetWriter(outputURL: Paths.mediaURL(name), fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 60_000_000]])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        let ctx = CIContext(options: [.workingColorSpace: NSNull(), .cacheIntermediates: false])
        let first = dots(seed, w + 160, h + 120), second = dots(seed + 50, w + 160, h + 120)
        for i in 0..<count {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            var b: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, try XCTUnwrap(adaptor.pixelBufferPool), &b)
            let buffer = try XCTUnwrap(b)
            ctx.render(picture(i >= cut ?? .max ? second : first, i), to: buffer, bounds: CGRect(origin: .zero, size: size), colorSpace: nil)
            adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(i), timescale: 30))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
        return name
    }

    // MARK: Projects

    private func clip(_ file: String? = nil, _ m: StabMotion? = nil, even: Bool = true) -> Clip {
        var c = Clip(mediaFile: file ?? Self.shot, sourceDuration: 3)
        c.aspect = 16.0 / 9
        var st = Stabilization(m ?? Self.motion)
        st.evenSharp = even ? true : nil
        c.stabilization = st
        return c
    }

    private func project(_ clips: [Clip], layers: [Overlay] = []) -> Project {
        var p = Project(name: "Even")
        p.canvas = Canvas(ratioW: 16, ratioH: 9)
        p.clips = clips
        p.overlays = layers
        return p
    }

    private let out = CGSize(width: 480, height: 270)

    /// Every frame of the video from `start` on, the way an export reads a part of it. 4 bytes a pixel (8 in HDR).
    private func frames(_ p: Project, from start: Int = 0, to end: Int? = nil, fps: Double = 30, preview: Bool = false, hdr: Bool = false, deep: Bool = false, even: Bool = true, size: CGSize? = nil) async throws -> [[UInt8]] {
        TestRender.share(p)
        let built = try await CompositionBuilder.build(project: p, renderSize: size ?? out, fps: fps, preview: preview, light: hdr, hdr: hdr, even: even)
        var vc = built.videoComposition
        let fd = vc.frameDuration
        if deep {
            let m = try XCTUnwrap(vc.mutableCopy() as? AVMutableVideoComposition)
            m.customVideoCompositorClass = DeepFrameCompositor.self
            vc = m
        }
        func at(_ n: Int) -> CMTime { CMTimeMultiply(fd, multiplier: Int32(n)) }
        var from = at(start)
        if start > 0, let lead = EvenFrames.lead(vc, from.seconds) {
            vc = EvenFrames.quiet(vc, until: from.seconds)
            from = at(Int((lead / fd.seconds).rounded()))
        }
        let r = try AVAssetReader(asset: built.composition)
        r.timeRange = CMTimeRange(start: from, end: min(end.map(at) ?? .positiveInfinity, CMTime(seconds: built.duration, preferredTimescale: 60000)))
        let o = AVAssetReaderVideoCompositionOutput(videoTracks: built.composition.tracks(withMediaType: .video), videoSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: hdr ? kCVPixelFormatType_64RGBAHalf : kCVPixelFormatType_32BGRA])
        o.videoComposition = vc
        r.add(o)
        XCTAssertTrue(r.startReading())
        var all: [[UInt8]] = []
        while let s = o.copyNextSampleBuffer() {
            guard s.presentationTimeStamp >= at(start), let pb = CMSampleBufferGetImageBuffer(s) else { continue }
            CVPixelBufferLockBaseAddress(pb, .readOnly)
            let row = CVPixelBufferGetBytesPerRow(pb), bytes = CVPixelBufferGetWidth(pb) * (hdr ? 8 : 4), base = CVPixelBufferGetBaseAddress(pb)!
            var px: [UInt8] = []
            px.reserveCapacity(bytes * CVPixelBufferGetHeight(pb))
            for y in 0..<CVPixelBufferGetHeight(pb) { px.append(contentsOf: UnsafeRawBufferPointer(start: base + y * row, count: bytes)) }
            CVPixelBufferUnlockBaseAddress(pb, .readOnly)
            all.append(px)
        }
        XCTAssertEqual(r.status, .completed, r.error?.localizedDescription ?? "")
        return all
    }

    /// How sharp the middle of a finished 8-bit frame is.
    private func sharp(_ f: [UInt8]) -> Double {
        let w = Int(out.width), h = Int(out.height)
        var s = 0.0, n = 0.0
        for y in h / 5..<h * 4 / 5 {
            for x in w / 5..<w * 4 / 5 {
                let i = (y * w + x) * 4 + 1
                let side = Int(f[i - 4]) + Int(f[i + 4])
                let l = 4 * Int(f[i]) - side - Int(f[i - w * 4]) - Int(f[i + w * 4])
                s += Double(l * l)
                n += 1
            }
        }
        return (s / n).squareRoot()
    }

    /// How much the sharpness jumps from one frame to the next, against how sharp they are.
    private func jump(_ v: [Double]) -> Double { zip(v, v.dropFirst()).map { abs($1 - $0) }.reduce(0, +) / Double(v.count - 1) / (v.reduce(0, +) / Double(v.count)) }

    private func same(_ a: [[UInt8]], _ b: [[UInt8]], _ what: String, line: UInt = #line) {
        XCTAssertEqual(a.count, b.count, what, line: line)
        XCTAssertGreaterThan(a.count, 3, what, line: line)
        let off = zip(a, b).enumerated().filter { $0.element.0 != $0.element.1 }.map(\.offset)
        XCTAssertEqual(off, [], what + ": these frames differ", line: line)
    }

    // MARK: What it is for

    func testTheFlickerGoesAway() async throws {
        let off = try await frames(project([clip(even: false)])), on = try await frames(project([clip()]))
        let a = off.map(sharp), b = on.map(sharp)
        XCTAssertGreaterThan(jump(a), 0.15, "it flickers without it")
        XCTAssertLessThan(jump(b), jump(a) * 0.55, "and much less with it")
        // no sharper than what was shot
        XCTAssertLessThan(b.max()!, a.max()! * 1.05)
        XCTAssertGreaterThan(b.reduce(0, +), a.reduce(0, +) * 0.9)
        // the blurred frames are closer to what a still hand would have shot: the picture under the shake is known
        let ev = SteadyEvener(), plan = EvenPlan(EvenSource(motion: Self.motion, ends: []), from: 0, to: 3, frame: 1.0 / 30) { ($0 + 1e-4, false) }
        let all = Self.dots(1, Int(Self.size.width) + 160, Int(Self.size.height) + 120), id = UUID(), space = CGColorSpace(name: CGColorSpace.itur_709)!
        let ctx = CIContext(options: [.workingColorSpace: NSNull(), .cacheIntermediates: false]), w = Int(Self.size.width), h = Int(Self.size.height)
        func bytes(_ i: CIImage) -> [UInt8] {
            var px = [UInt8](repeating: 0, count: w * h * 4)
            ctx.render(i, toBitmap: &px, rowBytes: w * 4, bounds: CGRect(origin: .zero, size: Self.size), format: .BGRA8, colorSpace: nil)
            return px
        }
        func far(_ a: [UInt8], _ b: [UInt8]) -> Double {
            var s = 0.0
            for y in 60..<(h - 60) { for x in 80..<(w - 80) { let i = (y * w + x) * 4 + 1, d = Double(a[i]) - Double(b[i]); s += d * d } }
            return (s / Double((h - 120) * (w - 160))).squareRoot()
        }
        var better = 0, blurred = 0
        for i in 0..<40 {
            let seen = Self.picture(all, i), real = bytes(Self.picture(all, i, blurred: false))
            let done = try XCTUnwrap(ev.even(.init(image: seen, space: space), id, plan, step: i))
            guard Self.hand(i).blur >= 5, !plan.steps[i].fresh else { continue }
            blurred += 1
            if far(bytes(done), real) < far(bytes(seen), real) * 0.8 { better += 1 }
        }
        XCTAssertGreaterThan(blurred, 8)
        XCTAssertGreaterThanOrEqual(better, blurred * 9 / 10, "of \(blurred)")
    }

    func testOffChangesNothing() async throws {
        // the very same bytes as before there was such a thing: a record that was never measured for it
        var old = clip(even: false)
        old.stabilization?.motion?.sharp = nil
        let before = try await frames(project([old]), to: 30)
        same(before, try await frames(project([clip(even: false)]), to: 30), "switched off")
        // on, but not measured, or left out for memory
        var bare = old
        bare.stabilization?.evenSharp = true
        same(before, try await frames(project([bare]), to: 30), "never measured")
        same(before, try await frames(project([clip()]), to: 30, even: false), "left out")
        let on = try await frames(project([clip()]), to: 30)
        XCTAssertGreaterThan(zip(before, on).count { $0 != $1 }, 15, "and on it does something")
    }

    // MARK: The same wherever it starts

    /// Everything that can be done to a clip: a part of the video is the same as the whole of it.
    func testAPartIsTheSameAsTheWhole() async throws {
        var ways: [(String, Project, (fps: Double, hdr: Bool, deep: Bool))] = []
        func add(_ name: String, fps: Double = 30, hdr: Bool = false, deep: Bool = false, _ change: (inout Clip) -> Void = { _ in }) {
            var c = clip()
            change(&c)
            ways.append((name, project([c]), (fps, hdr, deep)))
        }
        add("plain")
        add("24 a second", fps: 24)
        add("60 a second", fps: 60)
        add("faster") { $0.speed = 2 }
        add("slower") { $0.speed = 0.4 }
        add("smooth slow motion") { $0.speed = 0.4; $0.smoothSlowMo = true }
        add("a curve") { $0.speedCurve = [SpeedPoint(t: 0, v: 0.5), SpeedPoint(t: 0.5, v: 2), SpeedPoint(t: 1, v: 0.7)] }
        add("trimmed") { $0.inPoint = 0.71; $0.outPoint = 2.6 }
        add("cropped, turned and moving") { c in
            var r = CropRect()
            (r.left, r.top, r.right) = (0.1, 0.05, 0.2)
            c.crop = r
            var a = c.staticLook, b = c.staticLook
            a.transform.scale = 0.8; b.transform.scale = 1.7; b.transform.rotation = 0.3
            c.sharedKeyframes = [SharedKeyframe(t: 0, look: a), SharedKeyframe(t: 3, look: b)]
        }
        add("in 3D") { $0.transform.tiltY = 0.6; $0.transform.scale = 0.7 }
        add("stop motion") { $0.fxs = [.factory(.stopMotion)] }
        add("motion blur") { $0.motionBlur = 0.6; $0.motionBlurOn = true }
        add("HDR", hdr: true)
        add("half floats", deep: true)
        add("LOG", deep: true) { $0.log = .sLog3 }
        add("on a subject") { c in
            c.stabilization?.use(.subject)
            c.tracking = Tracking(samples: (0..<90).map { TrackSample(t: Double($0) / 30, x: 0.5 + 0.02 * sin(Double($0)), y: 0.5, w: 0.2, h: 0.2) }, mode: .inPlace, smooth: 0)
            c.tracking?.noBorders = true
            c.tracking?.hold = SubjectHold(frame: 1.0 / 30)
        }
        add("a mask and darker behind it") { $0.mask = SubjectMask(kind: .person, dim: 0.3) }
        let turned = try await Reverser.reverse(Paths.mediaURL(Self.shot), from: 0, to: 3) { _ in }
        defer { try? FileManager.default.removeItem(at: turned) }
        let backwards = try await Analyzer.cameraMotion(.file(turned.lastPathComponent), from: 0, to: 3, progress: { _ in }, isCancelled: { false })
        add("backwards") { $0.mediaFile = turned.lastPathComponent; $0.stabilization?.motion = backwards }
        add("another cut in it") { $0.mediaFile = Self.twice; $0.stabilization?.motion = Self.doubled }
        for (name, p, how) in ways {
            let whole = try await frames(p, fps: how.fps, hdr: how.hdr, deep: how.deep)
            let some = min(24, whole.count), plain = try await frames(p, to: some, fps: how.fps, hdr: how.hdr, deep: how.deep, even: false)
            XCTAssertGreaterThan(zip(whole, plain).count { $0 != $1 }, some / 3, name + ": it is evened out")
            for start in [whole.count / 2 - 3, whole.count - 9] {
                same(Array(whole[start..<min(start + 8, whole.count)]), try await frames(p, from: start, to: min(start + 8, whole.count), fps: how.fps, hdr: how.hdr, deep: how.deep), "\(name), from \(start)")
            }
        }
    }

    /// The same with more of them at once: a layer, a Stack, clips going over into each other.
    func testLayersStacksAndTransitionsToo() async throws {
        var ways: [(String, Project)] = []
        var layer = Overlay(kind: .video(file: Self.other, sourceDuration: 3, inPoint: 0.3), start: 0.5, duration: 2)
        layer.aspect = 16.0 / 9
        layer.transform.scale = 0.6
        layer.stabilization = clip().stabilization
        ways.append(("a layer", project([clip()], layers: [layer])))
        var fast = layer
        fast.speed = 1.5
        fast.fxs = [.factory(.stopMotion)]
        ways.append(("a fast layer that holds its frames, over a plain clip", project([clip(even: false)], layers: [fast])))
        var second = clip(Self.other)
        second.inPoint = 0.4
        second.cut = CutTransition(kind: .fade, duration: 0.5)
        var both = project([clip(), second])
        ways.append(("a transition", both))
        both.clips[1].cut = nil
        var st = ClipStack(clipIDs: both.clips.map(\.id))
        st.transform.scale = 0.7
        both.stacks = [st]
        ways.append(("clips of a Stack made smaller", both))
        var whole = both
        for i in whole.clips.indices { whole.clips[i].stabilization = nil }
        let m = try await Analyzer.cameraMotion(.stack(whole, whole.stacks[0].id), from: 0, to: 5.6, cuts: Analyzer.stackCuts(whole, whole.stacks[0].id), progress: { _ in }, isCancelled: { false })
        XCTAssertTrue(m.hasSharpness)
        whole.stacks[0].stabilization = Stabilization(m)
        whole.stacks[0].stabilization?.evenSharp = true
        ways.append(("a whole Stack", whole))
        for (name, p) in ways {
            let all = try await frames(p), plain = try await frames(p, even: false)
            XCTAssertGreaterThan(zip(all, plain).count { $0 != $1 }, all.count / 4, name + ": it is evened out")
            for start in [20, all.count / 2, all.count - 14] {
                same(Array(all[start..<min(start + 10, all.count)]), try await frames(p, from: start, to: min(start + 10, all.count)), "\(name), from \(start)")
            }
        }
    }

    // MARK: Cuts

    func testNothingCrossesACut() async throws {
        // the second clip is the same behind another one as alone, from its first frame on
        let alone = try await frames(project([clip(Self.other)])), after = try await frames(project([clip(), clip(Self.other)]))
        XCTAssertEqual(after.count, alone.count + 90)
        same(alone, Array(after[90...]), "after a cut")
        // two halves of one shot: each starts anew, and the first frame of the other is as it was shot
        var a = clip(), b = clip()
        a.outPoint = 1.5
        b.inPoint = 1.5
        let split = try await frames(project([a, b])), shot = try await frames(project([a, b]), even: false)
        let plan = EvenPlan(try XCTUnwrap(b.stabilization?.even), from: 0, to: 1.5, frame: 1.0 / 30) { (1.5 + $0, false) }
        XCTAssertTrue(plan.steps[0].fresh)
        if plan.steps[0].soft <= 0.02 { XCTAssertLessThanOrEqual(zip(split[45], shot[45]).map { abs(Int($0) - Int($1)) }.max()!, 1) }
        // a cut inside the footage (this one the tracker only knows as a frame it couldn't measure)
        let inside = EvenPlan(EvenSource(motion: Self.doubled, ends: []), from: 0, to: 3, frame: 1.0 / 30) { ($0 + 1e-4, false) }
        XCTAssertTrue(inside.steps[45].apart)
        XCTAssertLessThan(inside.steps.count(where: \.apart), 20)
        // faster than the footage: the frame the cut is on may not be shown at all
        let quick = EvenPlan(EvenSource(motion: Self.doubled, ends: []), from: 0, to: 1, frame: 1.0 / 30) { ($0 * 2.6 + 1e-4, false) }
        XCTAssertFalse(quick.steps.contains { $0.at == 45 })
        XCTAssertTrue(try XCTUnwrap(quick.steps.first { $0.at >= 45 }).apart)
        var known = Self.motion!
        known.cuts = [30]
        let told = EvenPlan(EvenSource(motion: known, ends: []), from: 0, to: 3, frame: 1.0 / 30) { ($0 + 1e-4, false) }
        XCTAssertTrue(told.steps[30].apart)
    }

    /// A reversed clip plays a reversed copy that was measured by itself, so it is a clip like any other; what counts is that
    /// the frames always follow on the way they are shown.
    func testThePlan() throws {
        let s = EvenSource(motion: Self.motion, ends: [])
        let speeds: [(String, Double)] = [("as shot", 1), ("twice as fast", 2), ("half as fast", 0.5), ("ten times as fast", 10)]
        for (name, speed) in speeds {
            let p = EvenPlan(s, from: 2, to: 2 + 3 / speed, frame: 1.0 / 30) { (($0 - 2) * speed + 1e-4, false) }
            XCTAssertEqual(p.steps.first?.at, 0, name)
            XCTAssertTrue(zip(p.steps, p.steps.dropFirst()).allSatisfy { $0.at < $1.at && $0.first < $1.first }, name)
            // never further back than that, whoever asks
            for n in 0..<Int(90 / speed) {
                let t = 2 + Double(n) / 30, lead = p.lead(t), k = try XCTUnwrap(p.step(at: t)), first = try XCTUnwrap(p.step(at: lead))
                XCTAssertLessThanOrEqual(k - first, EvenPlan.reach, name)
                XCTAssertTrue(p.steps[first].fresh, name)
                XCTAssertLessThanOrEqual(lead, t + 1e-9, name)
            }
        }
        // a playhead paused between two frames of the video, on one of the footage that the video skips
        let half = EvenPlan(s, from: 0, to: 3, frame: 1.0 / 15) { ($0 + 1e-4, false) }
        XCTAssertEqual(half.step(at: 4.0 / 30), 2)
        XCTAssertNil(half.step(at: 5.0 / 30))
        XCTAssertNil(half.step(at: 9))
        // long clips are planned quickly
        var long = Self.motion!, f = Self.motion.frames!, sharp = Self.motion.sharpness!
        while f.t.count < 18000 { f.t += (0..<90).map { f.t.last! + Double($0 + 1) / 30 }; f.moves += Self.motion.frames!.moves; f.sure += Self.motion.frames!.sure; sharp += Self.motion.sharpness! }
        long = StabMotion(aspect: long.aspect, t: f.t, moves: f.moves, sure: f.sure, cuts: [], readout: [0, 0])
        long.sharp = StabMotion.pack(sharp: sharp)
        let began = Date(), ten = EvenPlan(EvenSource(motion: long, ends: []), from: 0, to: 600, frame: 1.0 / 30) { ($0 + 1e-4, false) }
        XCTAssertEqual(ten.steps.count, 18000)
        print("ten minutes planned in", Date().timeIntervalSince(began))
        XCTAssertLessThan(Date().timeIntervalSince(began), 1.5)
        // time turned around: nothing to follow on
        let back = EvenPlan(s, from: 0, to: 1, frame: 1.0 / 30) { (2 - $0, false) }
        XCTAssertTrue(back.steps.allSatisfy(\.apart))
        // a point that stands still in the footage is found where it was
        let p = EvenPlan(s, from: 0, to: 3, frame: 1.0 / 30) { ($0 + 1e-4, false) }
        let a = Self.hand(20), b = Self.hand(19), h = Double(Self.size.height)
        let q = p.steps[20].back.apply(0.1 + a.x / h, 0.05 + a.y / h)
        XCTAssertEqual(q.x, 0.1 + b.x / h, accuracy: 0.0015)
        XCTAssertEqual(q.y, 0.05 + b.y / h, accuracy: 0.0015)
    }

    // MARK: Turned footage

    /// The move is given for the upright picture, the frame lies in memory as the camera wrote it.
    func testEveryWayAFrameCanLie() {
        let m = Mat3(a: 1, b: 0, c: 0.05, d: 0, e: 1, f: 0.02)      // to the right by 0.05 and up by 0.02 of its height
        let ways: [(CGImagePropertyOrientation, Double, Double)] = [(.up, 45, -18), (.down, -45, 18), (.right, -32, -80), (.left, 32, 80)]
        for (turn, x, y) in ways {
            let w = 1600, h = 900
            let tall = turn == .left || turn == .right, aspect = tall ? 900.0 / 1600 : 1600.0 / 900
            let q = SteadyEvener.pixels(m, aspect: aspect, turn, w, h) * SIMD3<Float>(800, 450, 1)
            XCTAssertEqual(Double(q.x / q.z) - 800, x, accuracy: 0.01, "\(turn.rawValue)")
            XCTAssertEqual(Double(q.y / q.z) - 450, y, accuracy: 0.01, "\(turn.rawValue)")
            // the same as Core Image turns it: a pixel of the frame and where it is upright
            let raw = CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: w, height: h)), up = raw.orientationTransform(for: turn), box = raw.oriented(turn).extent
            func upright(_ px: Double, _ py: Double) -> CGPoint { CGPoint(x: px, y: Double(h) - py).applying(up).applying(CGAffineTransform(translationX: -box.minX, y: -box.minY)) }
            let from = upright(800, 450), to = upright(Double(q.x / q.z), Double(q.y / q.z)), H = box.height
            XCTAssertEqual((to.x - from.x) / H, 0.05, accuracy: 1e-4, "\(turn.rawValue)")
            XCTAssertEqual((to.y - from.y) / H, 0.02, accuracy: 1e-4, "\(turn.rawValue)")
        }
    }

    // MARK: Memory

    func testItsMemoryHasALimit() throws {
        let plan = EvenPlan(EvenSource(motion: Self.motion, ends: []), from: 0, to: 3, frame: 1.0 / 30) { ($0 + 1e-4, false) }
        let img = Self.dots(9, 480, 270).transformed(by: CGAffineTransform(scaleX: 8, y: 8)), space = CGColorSpace(name: CGColorSpace.itur_709)!
        let ev = SteadyEvener(), ids = [UUID(), UUID()]
        for i in 0..<4 { XCTAssertNotNil(ev.even(.init(image: img, space: space), ids[0], plan, step: i)) }
        XCTAssertLessThan(ev.memory, 60_000_000, "one 4K clip")
        XCTAssertGreaterThan(ev.memory, 30_000_000)
        for i in 4..<8 { for id in ids { XCTAssertNotNil(ev.even(.init(image: img, space: space), id, plan, step: i)) } }
        XCTAssertLessThan(ev.memory, 110_000_000, "two of them")
        ev.only([ids[1]])
        XCTAssertLessThan(ev.memory, 60_000_000, "what isn't on the screen any more goes")
        // bigger than 4K: worked on smaller, as big as before when it comes back
        let huge = try XCTUnwrap(ev.even(.init(image: img.transformed(by: CGAffineTransform(scaleX: 2, y: 2)), space: space), ids[1], plan, step: 9))
        XCTAssertEqual(huge.extent, CGRect(x: 0, y: 0, width: 7680, height: 4320))
        XCTAssertLessThan(ev.memory, 60_000_000)
        ev.letGo()
        XCTAssertEqual(ev.memory, 0)
        // how many at once: the first ones, always the same whichever way round they come
        let k4 = CGSize(width: 3840, height: 2160), hd = CGSize(width: 1920, height: 1080), eight = CGSize(width: 7680, height: 4320)
        let all = [2.0, 0, 1, 3].map { from in
            EvenFrames.Wanted(id: UUID(), plan: EvenPlan(EvenSource(motion: Self.motion, ends: []), from: from, to: from + 1, frame: 1.0 / 30) { ($0 - from, false) }, size: k4)
        }
        func fits(_ all: [EvenFrames.Wanted], preview: Bool = false) -> [Double] { EvenFrames.fitting(all, canvas: hd, preview: preview).map(\.plan.begins) }
        XCTAssertEqual(fits(all), [0, 1])
        XCTAssertEqual(fits(all.reversed()), [0, 1])
        XCTAssertEqual(fits(all, preview: true), [0, 1, 2], "the preview works at its own size")
        XCTAssertEqual(fits(all.map { var w = $0; w.size = hd; return w }), [0, 1, 2, 3])
        XCTAssertEqual(fits(all.map { var w = $0; w.size = eight; return w }), [0], "8K at the size of 4K and a bit")
    }

    func testAnExportWithoutMemoryLeavesItOutAndSaysSo() async throws {
        let p = project([clip()]), settings = ExportSettings(width: 480, height: 270, fps: 30, bitrateMbps: 20, hevc: false)
        func made(_ e: Exporter, range: ExportRange? = nil) async throws -> Int {
            let url = try await e.export(project: p, settings: settings, range: range) { _ in }
            defer { try? FileManager.default.removeItem(at: url) }
            let a = AVURLAsset(url: url), r = try AVAssetReader(asset: a), o = AVAssetReaderTrackOutput(track: try await a.loadTracks(withMediaType: .video)[0], outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
            r.add(o)
            r.startReading()
            var n = 0, first = CMTime.positiveInfinity
            while let s = o.copyNextSampleBuffer() { n += CMSampleBufferGetNumSamples(s); if s.presentationTimeStamp.isValid { first = min(first, s.presentationTimeStamp) } }
            XCTAssertEqual(first.seconds, 0, accuracy: 0.001)
            return n
        }
        let small = Exporter()
        small.memory = { 300 * 1024 * 1024 }
        let whole = try await made(small)
        XCTAssertEqual(whole, 90)
        XCTAssertTrue(small.evenLeftOut)
        let roomy = Exporter()
        roomy.memory = { 2000 * 1024 * 1024 }
        let part = try await made(roomy, range: ExportRange(start: 1.5, end: 2.5))
        XCTAssertEqual(part, 30, "the frames read before the part are not in the file")
        XCTAssertFalse(roomy.evenLeftOut)
        XCTAssertTrue(Exporter.roomToEven(0), "a Mac doesn't tell")
    }

    // MARK: The preview

    /// Paused in the middle after a jump there: the frames before it are read beside, and the picture is the one that plays.
    func testAPausedFrameIsLikeThePlayingOne() async throws {
        let p = project([clip()]), played = try await frames(p, preview: true)
        TestRender.share(p)
        SteadyEvener.preview.only([])
        let built = try await CompositionBuilder.build(project: p, renderSize: out, fps: 30, preview: true), vc = built.videoComposition
        for n in [52, 17, 70] {
            let t = Double(n) / 30
            XCTAssertFalse(EvenFrames.isThere(vc, t))
            let filled = await EvenFrames.fill(built.composition, vc, t)
            XCTAssertTrue(filled)
            XCTAssertTrue(EvenFrames.isThere(vc, t))
            let again = await EvenFrames.fill(built.composition, vc, t)
            XCTAssertFalse(again, "nothing more to do")
            // a frame drawn now, by a compositor that never saw the ones before
            let r = try AVAssetReader(asset: built.composition)
            r.timeRange = CMTimeRange(start: CMTime(value: Int64(n), timescale: 30), duration: CMTime(value: 1, timescale: 30))
            let o = AVAssetReaderVideoCompositionOutput(videoTracks: built.composition.tracks(withMediaType: .video), videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
            o.videoComposition = vc
            r.add(o)
            r.startReading()
            let pb = try XCTUnwrap(o.copyNextSampleBuffer().flatMap(CMSampleBufferGetImageBuffer))
            CVPixelBufferLockBaseAddress(pb, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
            var px: [UInt8] = []
            for y in 0..<Int(out.height) { px.append(contentsOf: UnsafeRawBufferPointer(start: CVPixelBufferGetBaseAddress(pb)! + y * CVPixelBufferGetBytesPerRow(pb), count: Int(out.width) * 4)) }
            XCTAssertEqual(px, played[n], "frame \(n)")
            r.cancelReading()
        }
        // stopped while playing: the player had drawn a few frames ahead, the one on the screen is still there
        SteadyEvener.preview.only([])
        SteadyEvener.preview.setPlaying(true)
        _ = try await frames(p, from: 40, to: 60, preview: true)
        SteadyEvener.preview.setPlaying(false)
        XCTAssertTrue(EvenFrames.isThere(vc, 56.0 / 30))
        XCTAssertFalse(EvenFrames.isThere(vc, 45.0 / 30), "not all of them are kept")
        SteadyEvener.preview.only([])
        XCTAssertFalse(EvenFrames.used(in: project([clip(even: false)])))
    }

    /// A clip that goes by the gyro borrows by the picture all the same: it is the picture's points that have to meet.
    func testWithAGyro() throws {
        var st = try XCTUnwrap(clip().stabilization), gyro = Self.motion!
        gyro.within = "AAAA"
        gyro.sharp = nil
        st.gyro = SteadyGyro(by: .gyro)
        st.gyro?.other = Self.motion
        st.gyro?.made = gyro.mark
        st.motion = gyro
        XCTAssertEqual(st.even?.motion, Self.motion)
        XCTAssertTrue(st.take(.picture))
        XCTAssertEqual(st.motion, Self.motion)
        XCTAssertEqual(st.even?.motion, Self.motion)
    }

    // MARK: The switch

    /// A clip stabilized by an earlier build of 1.6 is measured for it when it is switched on; nothing else of it changes.
    func testTheSwitch() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("even-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let quiet = UserDefaults(suiteName: "even-tests")!
        let store = ProjectStore(folder: folder, media: Paths.media, cloud: CloudBackup(defaults: quiet, device: "test", root: { nil }))
        var c = clip(even: false)
        c.outPoint = 2
        c.stabilization?.motion?.sharp = nil
        c.stabilization?.steady.maxZoom = 0.2
        let p = project([c])
        store.save(p)
        let m = EditorModel(project: p, store: store)
        defer { m.tearDown() }
        m.selectedClipID = c.id
        let before = try XCTUnwrap(c.stabilization)
        m.setEvenSharp(true)
        XCTAssertNotNil(m.analysis)
        for _ in 0..<1500 where m.analysis != nil { try await Task.sleep(for: .milliseconds(20)) }
        var now = try XCTUnwrap(m.project.clips[0].stabilization)
        XCTAssertNotNil(now.even)
        // (the whole analysis, not only the part the clip shows now; a hair of difference: it began somewhere else)
        let a = try XCTUnwrap(now.motion?.sharpness), b = try XCTUnwrap(Self.motion.sharpness)
        XCTAssertEqual(a.count, b.count)
        for i in b.indices { XCTAssertEqual(a[i], b[i], accuracy: 0.05) }
        now.motion?.sharp = nil
        now.evenSharp = nil
        XCTAssertEqual(now, before, "nothing else")
        // off is one step, and on again measures nothing
        m.setEvenSharp(false)
        XCTAssertNil(m.project.clips[0].stabilization?.even)
        m.setEvenSharp(true)
        XCTAssertNil(m.analysis)
        m.undo()
        XCTAssertNil(m.project.clips[0].stabilization?.even)
        m.redo()
        XCTAssertNotNil(m.project.clips[0].stabilization?.even)
        // cancelled: it is off again
        var again = c
        again.id = UUID()
        let q = project([again]), n = EditorModel(project: q, store: store)
        defer { n.tearDown() }
        n.selectedClipID = again.id
        n.setEvenSharp(true)
        let task = n.analysisTask
        n.cancelAnalysis()
        await task?.value
        XCTAssertNotEqual(n.project.clips[0].stabilization?.evenSharp, true)
    }

    // MARK: Saved

    func testProjectsKeepIt() throws {
        let c = clip()
        let back = try ProjectCoder.decode(Clip.self, from: ProjectCoder.encode(c))
        XCTAssertEqual(back, c)
        XCTAssertNotNil(back.stabilization?.even)
        XCTAssertEqual(back.stabilization?.motion?.sharpness?.count, 90)
        // off is nothing at all in the file, and an older project has it off
        let off = String(decoding: try ProjectCoder.encode(clip(even: false)), as: UTF8.self)
        XCTAssertFalse(off.contains("evenSharp"))
        XCTAssertNil(Stabilization(strength: 0.5, path: []).even)
        // measured again: it stays on
        XCTAssertEqual(Stabilization(Self.motion, like: c.stabilization).evenSharp, true)
        // measured later than the rest
        var st = try XCTUnwrap(c.stabilization)
        let sharp = try XCTUnwrap(st.motion?.sharp)
        st.motion?.sharp = nil
        XCTAssertNil(st.even)
        st.take(sharp: sharp)
        XCTAssertEqual(st, c.stabilization)
    }
}
