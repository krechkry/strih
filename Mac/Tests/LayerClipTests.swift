import AVFoundation
import XCTest
@testable import Bombocut

/// Footage drawn here (nothing filmed): slanted colors with a square that moves, a tone that comes and goes.
enum Drawn {
    @MainActor private static var made: Set<String> = []

    @MainActor
    static func movie(_ width: Int = 320, _ height: Int = 180, seconds: Int = 6, fps: Int = 25) async throws -> String {
        let name = "drawn-\(width)x\(height)-\(seconds)-\(fps).mov", url = Paths.mediaURL(name)
        if made.contains(name) { return name }
        Paths.ensure()
        try? FileManager.default.removeItem(at: url)
        let w = try AVAssetWriter(outputURL: url, fileType: .mov)
        let v = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height])
        let into = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: v, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height])
        let rate = 48000.0
        let a = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
        for i in [v, a] { i.expectsMediaDataInRealTime = false; w.add(i) }
        guard w.startWriting() else { throw w.error ?? CompositionBuilder.err("writer") }
        w.startSession(atSourceTime: .zero)
        let frames = seconds * fps
        let picture = Task { @MainActor in
            for k in 0..<frames {
                var pb: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, into.pixelBufferPool!, &pb)
                CVPixelBufferLockBaseAddress(pb!, [])
                let base = CVPixelBufferGetBaseAddress(pb!)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRow(pb!)
                let side = height / 4, at = (width - side) * k / frames
                for y in 0..<height {
                    for x in 0..<width {
                        let o = y * row + x * 4, inside = x >= at && x < at + side && y >= side && y < 2 * side
                        base[o] = inside ? 40 : UInt8(40 + 180 * x / width)
                        base[o + 1] = inside ? 230 : UInt8(40 + 160 * y / height)
                        base[o + 2] = inside ? 230 : UInt8(200 - 150 * x / width)
                        base[o + 3] = 255
                    }
                }
                CVPixelBufferUnlockBaseAddress(pb!, [])
                while !v.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(1)) }
                into.append(pb!, withPresentationTime: CMTime(value: CMTimeValue(k), timescale: Int32(fps)))
            }
            v.markAsFinished()
        }
        let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: rate, channels: 1, interleaved: true)!
        for k in 0..<seconds * 25 {
            let n = Int(rate / 25), buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n))!
            buf.frameLength = AVAudioFrameCount(n)
            for i in 0..<n {
                let t = Double(k * n + i) / rate, loud = 0.35 + 0.3 * sin(t * 2 * .pi * 0.7)
                buf.int16ChannelData![0][i] = Int16(sin(t * 2 * .pi * 330) * loud * 14000)
            }
            while !a.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(1)) }
            var sb: CMSampleBuffer?
            var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: Int32(rate)),
                                            presentationTimeStamp: CMTime(value: CMTimeValue(k * n), timescale: Int32(rate)), decodeTimeStamp: .invalid)
            CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil,
                                 formatDescription: format.formatDescription, sampleCount: n, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                                 sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sb)
            CMSampleBufferSetDataBufferFromAudioBufferList(sb!, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, bufferList: buf.audioBufferList)
            a.append(sb!)
        }
        a.markAsFinished()
        try await picture.value
        await w.finishWriting()
        guard w.status == .completed else { throw w.error ?? CompositionBuilder.err("writer") }
        made.insert(name)
        return name
    }

    @MainActor
    static func clip(_ width: Int = 320, _ height: Int = 180, from: Double = 0, to: Double = 6) async throws -> Clip {
        var c = Clip(mediaFile: try await movie(width, height), sourceDuration: 6)
        (c.inPoint, c.outPoint, c.aspect, c.fill) = (from, to, Double(width) / Double(height), true)
        c.pitchCorrect = true
        return c
    }
}

/// A clip on a higher track is the same clip: it keeps everything on the way there and back, and looks and sounds the
/// same as on the first one.
@MainActor
final class LayerClipTests: XCTestCase {
    private func show(_ p: Project) {
        LookStore.shared.update(p.clips)
        CutLive.shared.update(p.clips)
        StackStore.shared.update(p)
        CaptionStore.shared.update(p.captionTracks)
        OverlayStore.shared.update(p)
    }

    static func pixels(_ i: CGImage) -> [UInt8] {
        var d = [UInt8](repeating: 0, count: i.width * i.height * 4)
        let c = CGContext(data: &d, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: i.width * 4,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
        return d
    }

    private func frames(_ p: Project, at times: [Double], preview: Bool = false) async throws -> [[UInt8]] {
        show(p)
        let b = try await CompositionBuilder.build(project: p, renderSize: CGSize(width: 180, height: 320), fps: 25, preview: preview)
        let g = AVAssetImageGenerator(asset: b.composition)
        g.videoComposition = b.videoComposition
        g.requestedTimeToleranceBefore = .zero
        g.requestedTimeToleranceAfter = .zero
        var out: [[UInt8]] = []
        for t in times { out.append(Self.pixels(try await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image)) }
        return out
    }

    /// The clip alone on the first track, and the same on the second over an empty one.
    private func both(_ c: Clip, start: Double = 0) -> (Project, Project) {
        var one = Project(name: "V1"), two = Project(name: "V2")
        one.clips = (start > 0 ? [Clip.gap(start)] : []) + [c]
        two.clips = [Clip.gap(start + c.duration)]
        two.overlays = [Overlay.of(c, at: start, canvas: two.canvas.aspect)]
        two.normalizeOverlays()
        return (one, two)
    }

    private func same(_ c: Clip, start: Double = 0, at times: [Double] = [0.4, 1.3, 2.6], within most: Double = 0.6, _ what: String, line: UInt = #line) async throws {
        let (a, b) = both(c, start: start)
        let x = try await frames(a, at: times.map { $0 + start }), y = try await frames(b, at: times.map { $0 + start })
        for (k, t) in times.enumerated() {
            let d = zip(x[k], y[k]).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }, mean = Double(d) / Double(x[k].count)
            XCTAssertLessThan(mean, most, "\(what) at \(t) s looks different on V2", line: line)
            XCTAssertGreaterThan(Set(x[k]).count, 12, "\(what): there is a picture", line: line)
        }
    }

    func testTheSamePictureOnBothTracks() async throws {
        try await same(Drawn.clip(), "filling the frame")
        var c = try await Drawn.clip()
        c.fill = false
        try await same(c, start: 1, "the whole shot")
        c.transform = ClipTransform(x: 0.12, y: -0.2, scale: 0.6, rotation: 0.4)
        c.opacity = 0.5
        c.effects.exposure = 0.3
        c.effects.saturation = 0.4
        try await same(c, "smaller, turned, half seen")
        c = try await Drawn.clip(from: 1, to: 5)
        c.speed = 2
        try await same(c, at: [0.3, 1.1, 1.9], "sped up")
        c.speedCurve = [SpeedPoint(t: 0, v: 0.5), SpeedPoint(t: 0.5, v: 3), SpeedPoint(t: 1, v: 1)]
        try await same(c, at: [0.3, 1.1, 1.7], "with a speed curve")
        c = try await Drawn.clip()
        c.anim.inAnim = .slideLeft
        c.autoZoom = AutoZoom()
        c.crop = { var r = CropRect(); r.left = 0.1; r.top = 0.2; return r }()
        try await same(c, at: [0.2, 1.4, 5.5], "coming in, zooming, cropped")
        c = try await Drawn.clip()
        var a = Look(), b = Look()
        a.transform.scale = 0.7
        a.effects.temperature = 0.5
        b.transform.x = 0.2
        b.effects.contrast = 0.5
        b.opacity = 0.7
        c.keyframes = [Keyframe(t: 0.5, look: a), Keyframe(t: 4, look: b)]
        try await same(c, at: [0.2, 1.8, 3.1, 5], "with keyframes of color")
    }

    /// A clip on the first track mixes with the background as one on a higher track does over the same color, the same in
    /// the window and in the finished video. Without a mode nothing changed.
    func testMixingWithTheBackground() async throws {
        func far(_ a: [UInt8], _ b: [UInt8]) -> Double { Double(zip(a, b).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }) / Double(a.count) }
        var c = try await Drawn.clip()
        c.fill = false
        c.opacity = 0.8
        c.transform.scale = 0.9
        var seen: [[UInt8]] = []
        for mode in BlendMode.allCases {
            c.blend = mode == .normal ? nil : mode
            var (a, b) = both(c)
            (a.background, b.background) = ([0.5, 0.3, 0.7], [0.5, 0.3, 0.7])
            XCTAssertEqual(b.overlays[0].blend, mode)
            let x = try await frames(a, at: [1.3])[0], y = try await frames(b, at: [1.3])[0], z = try await frames(a, at: [1.3], preview: true)[0]
            XCTAssertLessThan(far(x, y), 0.8, "\(mode) is another one on V2")
            XCTAssertLessThan(far(x, z), 0.8, "\(mode) is another one in the window")
            XCTAssertFalse(seen.contains { far($0, x) < 0.5 }, "\(mode) does something of its own")
            seen.append(x)
        }
    }

    func testTheLooksOfTheWholeFrame() async throws {
        var c = try await Drawn.clip()
        c.effects.vignette = 0.8
        c.effects.bloom = 0.5
        c.effects.grain = 0.4
        try await same(c, "vignette, glow and grain")
        for k in FXKind.allCases where k != .censorBar {   // (the bar needs eyes)
            var c = try await Drawn.clip()
            c.fxs = [ClipFX.factory(k)]
            try await same(c, k.rawValue)
        }
    }

    func testSmearsAndSlowMotion() async throws {
        var c = try await Drawn.clip(from: 0, to: 5)
        c.motionBlurOn = true
        c.motionBlur = 1
        try await same(c, "motion blur")
        c.fxs = [ClipFX.factory(.slowShutter)]
        try await same(c, "slow shutter")
        c.fxs = []
        c.motionBlurOn = false
        c.speed = 0.4
        c.smoothSlowMo = true
        try await same(c, "smooth slow motion")
        c.mask = SubjectMask()
        try await same(c, "with a subject mask")
    }

    /// What is under a clip that doesn't cover the frame shows, untouched by the clip's own looks.
    func testNothingBehindIt() async throws {
        var under = try await Drawn.clip(), over = try await Drawn.clip(180, 320)
        under.effects.exposure = 0
        over.fill = false
        over.transform.scale = 0.4
        over.effects.vignette = 1
        over.effects.grain = 0.8
        for k in FXKind.wholeFrame.sorted(by: { $0.rawValue < $1.rawValue }) {
            over.fxs = [ClipFX.factory(k)]
            var p = Project(name: "x")
            p.clips = [under]
            let plain = try await frames(p, at: [1])[0]
            p.overlays = [Overlay.of(over, at: 0, canvas: p.canvas.aspect)]
            p.normalizeOverlays()
            let with = try await frames(p, at: [1])[0]
            func at(_ d: [UInt8], _ x: Int, _ y: Int) -> [Int] { (0..<3).map { Int(d[(y * 180 + x) * 4 + $0]) } }
            for (x, y) in [(4, 4), (175, 4), (4, 315), (90, 20)] {
                for (a, b) in zip(at(plain, x, y), at(with, x, y)) { XCTAssertEqual(Double(a), Double(b), accuracy: 2, "\(k) \(x) \(y)") }
            }
            XCTAssertNotEqual(at(plain, 90, 160), at(with, 90, 160), "\(k)")
        }
    }

    // MARK: Sound

    private func sound(_ p: Project) async throws -> [Double] {
        show(p)
        let b = try await CompositionBuilder.build(project: p, renderSize: CGSize(width: 90, height: 160), fps: 25)
        let r = try AVAssetReader(asset: b.composition)
        let tracks = try await b.composition.loadTracks(withMediaType: .audio)
        guard !tracks.isEmpty else { return [] }
        let out = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
        out.audioMix = b.audioMix
        r.add(out)
        XCTAssertTrue(r.startReading())
        var all: [Float] = []
        while let sb = out.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sb) else { continue }
            let n = CMBlockBufferGetDataLength(block)
            var d = [Float](repeating: 0, count: n / 4)
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: n, destination: &d)
            all += d
        }
        return stride(from: 0, to: all.count, by: 4800).map { i in
            let part = all[i..<min(i + 4800, all.count)]
            return (part.reduce(0.0) { $0 + Double($1 * $1) } / Double(part.count)).squareRoot()
        }
    }

    func testTheSameSoundOnBothTracks() async throws {
        var c = try await Drawn.clip(from: 1, to: 5)
        c.volume = 1.8
        c.fadeIn = 1
        c.fadeOut = 1.5
        for (what, clip) in [("fades and louder", c), ("twice as fast", { var d = c; d.speed = 2; d.pitchCorrect = false; return d }())] {
            let (a, b) = both(clip, start: 1)
            let x = try await sound(a), y = try await sound(b)
            XCTAssertGreaterThan(x.max() ?? 0, 0.05, what)
            XCTAssertEqual(x.count, y.count, accuracy: 1)
            for (k, q) in zip(x, y).enumerated() { XCTAssertEqual(q.0, q.1, accuracy: 0.02, "\(what), \(Double(k) / 10) s") }
        }
        c.disabled = true
        let quiet = try await sound(both(c).1)
        XCTAssertLessThan(quiet.max() ?? 0, 0.001)
    }

    // MARK: What it keeps

    /// Everything a clip can carry goes up and comes back, also through a file, also when an app that only knows layers
    /// changed something in between.
    func testNothingIsLostOnTheWay() async throws {
        var c = try await Drawn.clip(from: 1, to: 5)
        c.speed = 1.5
        c.fadeIn = 0.4
        c.speech = SpeechFX()
        c.smoothSlowMo = true
        c.motionBlurOn = true
        c.motionBlur = 0.8
        c.mask = SubjectMask()
        c.cut = CutTransition()
        c.effects.grain = 0.3
        c.filter = LookFilter(id: FilterLibrary.builtIn[0].id)
        var l = Look()
        l.effects.exposure = 0.4
        c.keyframes = [Keyframe(t: 0.2, look: l), Keyframe(t: 2, look: Look()), Keyframe(t: 5.5, look: l)]
        var p = Project(name: "x")
        p.clips = [Clip.gap(10)]
        p.overlays = [Overlay.of(c, at: 2, canvas: p.canvas.aspect)]
        XCTAssertEqual(p.overlays[0].asClip(canvas: p.canvas.aspect), c)

        let read = try ProjectCoder.decode(Project.self, from: ProjectCoder.encode(p))
        XCTAssertEqual(read.overlays[0].asClip(canvas: p.canvas.aspect), c, "through a file")
        XCTAssertTrue(read.mediaFiles.contains(c.mediaFile))

        // the canvas changed its shape: the clip fills the new one
        XCTAssertEqual(read.overlays[0].asClip(canvas: 1), c)

        // another app moved the volume and the look, cut the layer shorter
        var o = read.overlays[0]
        o.volume = 0.3
        o.effects.exposure = -0.5
        o = try XCTUnwrap(o.trimmed(head: 0.5, tail: 0.5))
        let back = try XCTUnwrap(o.asClip(canvas: p.canvas.aspect))
        XCTAssertEqual(back.volume, 0.3)
        XCTAssertEqual(back.keyframes.first?.look.effects.exposure, -0.5)
        XCTAssertEqual(back.inPoint, 1.75, accuracy: 1e-6)
        XCTAssertEqual(back.outPoint, 4.25, accuracy: 1e-6)
        XCTAssertEqual(back.duration, o.duration, accuracy: 1e-6)
        XCTAssertEqual(back.speech, c.speech)
        XCTAssertEqual(back.fadeIn, 0.4)
    }

    /// A plain layer from the iPhone is a clip that looks the same, one that can't be stays a layer.
    func testALayerFromThePhone() async throws {
        let file = try await Drawn.movie()
        var o = Overlay(kind: .video(file: file, sourceDuration: 6, inPoint: 1), start: 0.5, duration: 2)
        o.aspect = 320.0 / 180
        o.transform = ClipTransform(x: 0.1, y: 0.1, scale: 1.2, rotation: 0.3)
        o.speed = 1.5
        o.opacity = 0.8
        o.effects.exposure = 0.3
        var p = Project(name: "x")
        p.clips = [try await Drawn.clip()]
        p.overlays = [o]
        p.normalizeOverlays()
        let was = try await frames(p, at: [0.7, 1.5, 2.4])
        let c = try XCTUnwrap(o.asClip(canvas: p.canvas.aspect))
        XCTAssertEqual(c.duration, 2, accuracy: 1e-9)
        p.overlays = [Overlay.of(c, at: 0.5, canvas: p.canvas.aspect, was: p.overlays[0])]
        let now = try await frames(p, at: [0.7, 1.5, 2.4])
        for k in was.indices {
            let d = zip(was[k], now[k]).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
            XCTAssertLessThan(Double(d) / Double(was[k].count), 0.6)
        }
        // mixed with what is under it: still the same picture
        p.background = [0.5, 0.3, 0.7]
        o.blend = .screen
        p.overlays = [o]
        p.normalizeOverlays()
        let mixed = try await frames(p, at: [0.7, 1.5])
        let m = try XCTUnwrap(o.asClip(canvas: p.canvas.aspect))
        XCTAssertEqual(m.blend, .screen)
        p.overlays = [Overlay.of(m, at: 0.5, canvas: p.canvas.aspect, was: p.overlays[0])]
        for (x, y) in zip(mixed, try await frames(p, at: [0.7, 1.5])) {
            let d = zip(x, y).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
            XCTAssertLessThan(Double(d) / Double(x.count), 0.6)
        }
        o.blend = .normal
        for change in [{ $0.behindSubject = true }, { $0.mask = SubjectMask() }, { $0.effects.vignette = 0.5 }] as [(inout Overlay) -> Void] {
            var other = o
            change(&other)
            XCTAssertNil(other.asClip(canvas: p.canvas.aspect))
        }
    }

    /// Two clips that touch on a higher track can go over into each other, nothing moves for it.
    func testATransitionOnAHigherTrack() async throws {
        let a = try await Drawn.clip(from: 1, to: 3)
        var b = try await Drawn.clip(180, 320, from: 2, to: 4)
        var p = Project(name: "x")
        p.clips = [Clip.gap(4)]
        func put(_ cut: CutTransition?) {
            b.cut = cut
            p.overlays = [Overlay.of(a, at: 0, canvas: p.canvas.aspect), Overlay.of(b, at: 2, canvas: p.canvas.aspect)]
            for k in p.overlays.indices { p.overlays[k].track = 0 }
            p.normalizeOverlays()
        }
        put(nil)
        let hard = try await frames(p, at: [1.5, 1.95, 2.05, 2.5])
        for kind in [MotionAnim.fade, .slideLeft] {
            var cut = CutTransition()
            cut.kind = kind
            cut.duration = 0.6
            put(cut)
            let soft = try await frames(p, at: [1.5, 1.95, 2.05, 2.5])
            for (k, moves) in [false, true, true, false].enumerated() {
                let d = Double(zip(hard[k], soft[k]).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }) / Double(hard[k].count)
                if moves { XCTAssertGreaterThan(d, 3, "\(kind) \(k)") } else { XCTAssertLessThan(d, 0.6, "\(kind) \(k)") }
            }
            let heard = try await sound(p)
            XCTAssertEqual(heard.count, 40, accuracy: 1)
            XCTAssertGreaterThan(heard[18...21].min() ?? 0, 0.02, "the sound goes over too")
        }
    }
}

private func XCTAssertEqual(_ a: Int, _ b: Int, accuracy: Int, _ what: String = "", line: UInt = #line) {
    XCTAssertTrue(abs(a - b) <= accuracy, "\(a) is not \(b) \(what)", line: line)

    /// Adjust in the keyframes of a clip on a higher track, saved before clips knew how their Adjust is counted (build 5):
    /// the first keyframe has none, so the layer itself says nothing about it.
    func testKeyframesWithColorsFromBefore() throws {
        var c = Clip(mediaFile: "a.mov", sourceDuration: 6)
        (c.outPoint, c.aspect) = (3, 1)
        var warm = Look()
        warm.effects.temperature = 0.5
        warm.effects.math = 1
        c.keyframes = [Keyframe(t: 0.2, look: Look()), Keyframe(t: 1.6, look: warm)]
        var p = Project(name: "build 5")
        p.clips = [Clip.gap(4)]
        p.overlays = [Overlay.of(c, at: 0.5, canvas: p.canvas.aspect)]
        for _ in 0..<2 {
            p = try ProjectCoder.decode(Project.self, from: try ProjectCoder.encode(p))
            let got = try XCTUnwrap(p.overlays[0].asClip(canvas: p.canvas.aspect))
            XCTAssertEqual(got.keyframes.map(\.look.effects.temperature), [0, 0.5])
            XCTAssertEqual(got.keyframes.map(\.look.effects.math), [1, 1], "it keeps looking as it did")
            try p.edit { $0.overlays[0].start = 1 }
        }
        // changed on the iPhone: what it shows there counts for the whole clip
        p.overlays[0].effects.temperature = -0.3
        XCTAssertEqual(try XCTUnwrap(p.overlays[0].asClip(canvas: p.canvas.aspect)).keyframes.map(\.look.effects.temperature), [-0.3, -0.3])
    }

    /// What the iPhone's 1.6 knows of a video layer comes along both ways: its log, effects on its sound, Autotune.
    func testLogAndSoundEffectsComeAlong() throws {
        var c = Clip(mediaFile: "a.mov", sourceDuration: 6)
        (c.outPoint, c.aspect, c.log) = (3, 1, .sLog3)
        c.audioFX = [AudioFXItem(.echo)]
        c.speech = SpeechFX()
        c.speech?.denoise = 0.5
        c.speech?.autotune = AutotuneFX()
        let A = 9.0 / 16
        var o = Overlay.of(c, at: 0, canvas: A)
        XCTAssertEqual(o.log, .sLog3)
        XCTAssertEqual(o.audioFX, c.audioFX)
        XCTAssertEqual(o.speech?.denoise, 0)
        XCTAssertNotNil(o.speech?.autotune)
        XCTAssertEqual(o.asClip(canvas: A), o.clip?.clip)
        // taken off on the phone
        (o.audioFX, o.speech) = (nil, nil)
        let back = try XCTUnwrap(o.asClip(canvas: A))
        XCTAssertNil(back.audioFX)
        XCTAssertNil(back.speech?.autotune)
        XCTAssertEqual(back.speech?.denoise, 0.5, "the phone doesn't show the cleaned voice of a layer, so it stays")
        // and the sound of a clip up there is made like one on the first track
        var p = Project(name: "fx")
        p.clips = [Clip.gap(3)]
        p.overlays = [Overlay.of(c, at: 0, canvas: p.canvas.aspect)]
        let made = try XCTUnwrap(p.soundSources.compactMap { $0 }.first)
        XCTAssertEqual(made, c.soundSource)
        XCTAssertEqual(made.steps.count, 2, "the cleaned voice, then the effects on it")
    }
}
