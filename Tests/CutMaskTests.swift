import AVFoundation
import CoreImage
import XCTest
@testable import Bombocut

/// The masks of Flash Mask and Subject Slide In follow the clip coming in (Krystof 2026-12-12: trimmed the start
/// of the clip, the old silhouette stayed): a still one before the cut, each frame's own after it.
final class CutMaskTests: XCTestCase {
    private let size = CGSize(width: 64, height: 36)
    private var rect: CGRect { CGRect(origin: .zero, size: size) }
    private var realFinder: ((CIImage, CGRect, SubjectMask.Kind) -> CIImage?)!

    override func setUp() {
        realFinder = CutStyleRenderer.finder
    }

    override func tearDown() {
        CutStyleRenderer.finder = realFinder
        LookStore.shared.clear()
    }

    private func clip() -> Clip {
        var c = Clip(mediaFile: "a.mp4", sourceDuration: 10)
        c.inPoint = 2
        c.outPoint = 6
        return c
    }

    private func key(_ c: Clip, head: Double = 0.25, length: Double = 0.5) -> CutMaskKey {
        let h = c.withHandles(head: head, tail: 0)
        let info = ClipRenderInfo(transform: .identity, clipID: c.id, start: 3, retime: h.retime, state: c.lookState,
                                  duration: h.duration, lead: head, off: c.isOff, steps: c.fx?.steps, media: c.mediaFile)
        return CutMaskKey(info, state: c.lookState, length: length)
    }

    // MARK: What the mask depends on

    func testKeyChangesWithThePicture() {
        let base = clip()
        XCTAssertEqual(key(base), key(base))
        func differs(_ what: String, _ change: (inout Clip) -> Void) {
            var c = base
            change(&c)
            XCTAssertNotEqual(key(c), key(base), what)
        }
        differs("trim") { $0.inPoint = 2.5 }
        differs("slip") { $0.inPoint += 1; $0.outPoint += 1 }
        differs("replaced") { $0.mediaFile = "b.mp4" }
        differs("speed") { $0.speed = 2 }
        differs("curve") { $0.speedCurve = [SpeedPoint(t: 0, v: 1), SpeedPoint(t: 1, v: 3)] }
        differs("zoom") { $0.transform.scale = 1.4 }
        differs("position") { $0.transform.x = 0.2 }
        differs("rotation") { $0.transform.rotation = 0.3 }
        differs("fit or fill") { $0.fill.toggle() }
        differs("crop") { $0.crop = CropRect(); $0.crop?.left = 0.2 }
        differs("mask") { $0.mask = SubjectMask() }
        differs("disabled") { $0.disabled = true }
        XCTAssertNotEqual(key(base, length: 0.8), key(base), "transition length")
    }

    func testColorDoesNotLookForTheMaskAgain() {
        let base = clip()
        var c = base
        c.effects.exposure = 0.5
        c.effects.grain = 0.3
        c.volume = 0.2
        XCTAssertEqual(key(c), key(base))
    }

    // MARK: Keeping the masks

    private var white: CIImage { CIImage(color: .white).cropped(to: rect) }

    func testMaskIsFoundOnceAndAgainAfterAnEdit() {
        var searches = 0
        CutStyleRenderer.finder = { _, r, _ in searches += 1; return CIImage(color: .white).cropped(to: r) }
        let slot = UUID().uuidString
        var c = clip()
        func draw() -> CIImage? {
            CutStyleRenderer.flashMaskShape(FlashMaskCut(), into: white, size: size,
                                            source: CutMaskSource(slot: slot, key: key(c)))
        }
        XCTAssertNotNil(draw())
        XCTAssertNotNil(draw())
        XCTAssertEqual(searches, 1, "nothing changed: the stored one")
        c.effects.exposure = 0.4
        _ = draw()
        XCTAssertEqual(searches, 1, "color only")
        var want = 1
        for change in [{ (c: inout Clip) in c.inPoint += 0.5 }, { c in c.inPoint += 1; c.outPoint += 1 },
                       { c in c.transform.scale = 1.5 }, { c in c.speed = 2 }] {
            change(&c)
            want += 1
            _ = draw()
            _ = draw()
            XCTAssertEqual(searches, want)
        }
    }

    func testNobodyIsTriedAgainAfterTheClipMoves() {
        var anybody = false
        var searches = 0
        CutStyleRenderer.finder = { _, r, _ in
            searches += 1
            return CIImage(color: anybody ? .white : .black).cropped(to: r)
        }
        let slot = UUID().uuidString
        var c = clip()
        func source() -> CutMaskSource { CutMaskSource(slot: slot, key: key(c)) }
        func flash() -> CIImage? { CutStyleRenderer.flashMaskShape(FlashMaskCut(), into: white, size: size, source: source()) }
        func slide() -> CIImage? { CutStyleRenderer.slideInShape(SlideInCut(), into: white, size: size, source: source()) }
        XCTAssertNil(flash())
        XCTAssertNil(slide())
        let first = searches
        XCTAssertNil(flash())
        XCTAssertNil(slide())
        XCTAssertEqual(searches, first, "nobody is an answer too")
        anybody = true
        XCTAssertNil(flash())
        c.inPoint += 1
        XCTAssertNotNil(flash())
        XCTAssertNotNil(slide())
    }

    func testOldMasksDoNotPileUp() {
        let masks = CutMasks()
        for k in 0..<100 { _ = masks.mask("one", AnyHashable(k)) { white } }
        XCTAssertEqual(masks.count, 1, "trimming replaces the transition's mask")
        for k in 0..<100 { _ = masks.mask("cut \(k)", AnyHashable(0)) { white } }
        XCTAssertEqual(masks.count, CutMasks.limit)
    }

    // MARK: Which frame it comes from

    /// 2 s at 30 fps; frame k is gray 30 + 3k, so a picture tells which frame it is.
    private func footage() async throws -> String {
        Paths.ensure()
        try FileManager.default.createDirectory(at: Paths.media, withIntermediateDirectories: true)
        let name = "test-cutmask-\(UUID().uuidString).mp4"
        let w = try AVAssetWriter(outputURL: Paths.mediaURL(name), fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 180])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 180])
        w.add(input)
        XCTAssertTrue(w.startWriting())
        w.startSession(atSourceTime: .zero)
        for k in 0..<60 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            var pb: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, try XCTUnwrap(adaptor.pixelBufferPool), &pb)
            let b = try XCTUnwrap(pb)
            CVPixelBufferLockBaseAddress(b, [])
            memset(CVPixelBufferGetBaseAddress(b), Int32(30 + 3 * k), CVPixelBufferGetDataSize(b))
            CVPixelBufferUnlockBaseAddress(b, [])
            XCTAssertTrue(adaptor.append(b, withPresentationTime: CMTime(value: CMTimeValue(k), timescale: 30)))
        }
        input.markAsFinished()
        await w.finishWriting()
        XCTAssertEqual(w.status, .completed)
        return name
    }

    private final class Seen: @unchecked Sendable {
        private let lock = NSLock()
        private var grays: [Double] = []
        func add(_ g: Double) { lock.lock(); grays.append(g); lock.unlock() }
        func take() -> [Double] { lock.lock(); defer { grays = []; lock.unlock() }; return grays }
    }

    /// Before the cut the still silhouette of the first frame the new clip shows, after it each frame's own, the
    /// same in the preview and the export (Krystof 2026-12-12: the video ran ahead of the still mask).
    func testStillBeforeTheCutThenEachFramesOwn() async throws {
        // (a test before may have left its player running: a playing preview may keep a mask for a frame when finding one
        // is slow, and on GitHub's Mac it is)
        _ = CutStyleRenderer.live.setPlaying(false)
        let file = try await footage()
        defer { try? FileManager.default.removeItem(at: Paths.mediaURL(file)) }
        // an editor another test left playing: a slow Mac then keeps the mask before for a frame or two, on purpose
        _ = CutStyleRenderer.live.setPlaying(false)
        let seen = Seen()
        let ctx = CIContext(options: [.workingColorSpace: NSNull()])
        CutStyleRenderer.finder = { img, r, _ in
            var px = [UInt8](repeating: 0, count: 4)
            ctx.render(img, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: r.midX, y: r.midY, width: 1, height: 1),
                       format: .RGBA8, colorSpace: nil)
            seen.add(Double(px[0]))
            return CIImage(color: .white).cropped(to: r)
        }
        var p = Project(name: "mask")
        var a = Clip(mediaFile: file, sourceDuration: 2), b = Clip(mediaFile: file, sourceDuration: 2)
        a.outPoint = 1
        b.inPoint = 0.5
        a.fill = true
        b.fill = true
        p.clips = [a, b]
        p.clips[1].cut = CutTransition(kind: .fade, duration: 0.6)
        p.clips[1].cut?.style = CutStyle.factory(.flashMask)

        /// The grays the mask was looked for in while drawing frames, counted from the first one after the cut.
        func searched(_ frames: [Int], preview: Bool) async throws -> [Double] {
            LookStore.shared.update(p.clips)
            let built = try await CompositionBuilder.build(project: p, renderSize: CGSize(width: 320, height: 180), fps: 30,
                                                           preview: preview)
            let cut = try XCTUnwrap(built.videoComposition.instructions.compactMap { ($0 as? ClipInstruction)?.cut }.first)
            XCTAssertNotNil(cut.stillTrackID)
            let first = ((cut.start + cut.stillAt) * 30).rounded()
            XCTAssertEqual(first / 30, cut.start + cut.stillAt, accuracy: 1e-6, "on a frame")
            let gen = AVAssetImageGenerator(asset: built.composition)
            gen.videoComposition = built.videoComposition
            gen.requestedTimeToleranceBefore = .zero
            gen.requestedTimeToleranceAfter = .zero
            _ = seen.take()
            for k in frames { _ = try await gen.image(at: CMTime(value: CMTimeValue(first) + CMTimeValue(k), timescale: 30)) }
            return seen.take()
        }
        /// The gray of the first frame the new clip shows.
        func still() -> Double {
            let shape = p.cutShape(1), length = shape.shrink + shape.tail + shape.head
            let start = p.clips[0].duration + shape.tail - length
            let at = p.clips[1].cut!.style!.flashMaskSettings.firstShown(start: start, length: length, frame: 1.0 / 30)
            let source = p.clips[1].inPoint + (at - shape.head) * p.clips[1].speed
            return 30 + 3 * (source * 30 + 0.01).rounded(.down)
        }
        func check(_ got: [Double], _ want: [Double], _ what: String, line: UInt = #line) {
            XCTAssertEqual(got.count, want.count, "\(what): \(got), not \(want)", line: line)
            for (g, w) in zip(got, want) { XCTAssertEqual(g, w, accuracy: 1.5, "\(what): \(got), not \(want)", line: line) }
        }

        // anywhere before the cut: one search, in the first frame the new clip shows. That frame itself uses the
        // same one, so nothing jumps; the next ones follow the footage frame by frame
        let s0 = still()
        check(try await searched([-3, -5, -1, 0], preview: true), [s0], "before the cut")
        check(try await searched([0, 1, 2], preview: true), [s0 + 3, s0 + 6], "after the cut")
        check(try await searched([2, 1], preview: true), [s0 + 3], "back and forth: the frame just drawn is kept")
        check(try await searched([-5, -1, 0, 1, 2], preview: false), [s0, s0 + 3, s0 + 6], "the export the same")
        // the start trimmed: new masks
        p.clips[1].inPoint = 1
        let s1 = still()
        XCTAssertGreaterThan(s1, s0)
        check(try await searched([-4, -2, 1], preview: true), [s1, s1 + 3], "trimmed")
        // color doesn't search again, zoom does
        p.clips[1].effects.exposure = 0.3
        check(try await searched([-4, 0], preview: true), [], "color")
        p.clips[1].transform.scale = 1.5
        check(try await searched([-4], preview: true), [s1], "zoom")
        // the cut moved inside the transition (Mask hold): the still mask comes from its new first frame
        p.clips[1].cut?.style?.flashMask?.hold = 0.3
        let s2 = still()
        XCTAssertLessThan(s2, s1)
        check(try await searched([-2, 0, 1], preview: true), [s2, s2 + 3], "hold")
        // twice as fast: each frame two of the footage on
        p.clips[1].inPoint = 0.8
        p.clips[1].speed = 2
        let s3 = still()
        check(try await searched([-1, 0, 1], preview: false), [s3, s3 + 6], "speed")
    }

    // MARK: Following the clip

    private func mask(_ live: LiveCutMasks, at: Double, key: String = "a", start: (CIImage, Double)? = nil, frame: Double? = nil,
                      cost: Double = 0, make: @escaping () -> CIImage?) -> CIImage? {
        var now = 0.0
        return live.mask("slot", AnyHashable(key), at: at, start: start.map { (mask: $0.0, at: $0.1) }, frame: frame,
                         clock: { now += cost; return now }, make: make)
    }

    /// A mask that tells which one it is by its width.
    private func shape(_ k: Int) -> CIImage { CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: k, height: 1)) }
    private func width(_ m: CIImage?) -> Int? { m.map { Int($0.extent.width) } }

    func testLostSubjectKeepsOnlyANearMask() {
        let live = LiveCutMasks()
        XCTAssertEqual(width(mask(live, at: 0.5) { self.shape(5) }), 5)
        XCTAssertEqual(width(mask(live, at: 0.6) { nil }), 5, "lost for a moment")
        XCTAssertEqual(width(mask(live, at: 0.45) { nil }), 5, "scrubbed back a bit")
        XCTAssertNil(mask(live, at: 1.2) { nil }, "another place: not the old shape")
        XCTAssertNil(mask(live, at: 0.6, key: "b") { nil }, "the clip changed")
        // the still mask counts too, when it is the nearer one
        XCTAssertEqual(width(mask(live, at: 0.35, start: (shape(3), 0.3)) { nil }), 3)
        XCTAssertEqual(width(mask(live, at: 0.3, start: (shape(3), 0.3)) { self.shape(9) }), 3, "goes over from it exactly")
    }

    func testSlowPreviewKeepsThePreviousMaskOnlyWhilePlaying() {
        let frame = 1.0 / 30
        var searches = 0
        func run(_ live: LiveCutMasks, frame f: Double?, cost: Double) -> Int {
            searches = 0
            for k in 0..<12 { _ = mask(live, at: Double(k) * frame, frame: f, cost: cost) { searches += 1; return self.shape(1) } }
            return searches
        }
        let paused = LiveCutMasks()
        XCTAssertEqual(run(paused, frame: frame, cost: 0.05), 12, "paused: every frame its own")
        XCTAssertFalse(paused.setPlaying(false))
        let fast = LiveCutMasks()
        _ = fast.setPlaying(true)
        XCTAssertEqual(run(fast, frame: frame, cost: 0.01), 12, "keeps up: every frame its own")
        let slow = LiveCutMasks()
        _ = slow.setPlaying(true)
        XCTAssertEqual(run(slow, frame: frame, cost: 0.05), 4, "two frames in three keep the one before")
        XCTAssertTrue(slow.setPlaying(false), "stopped on an older mask: drawn again")
        let export = LiveCutMasks()
        _ = export.setPlaying(true)
        XCTAssertEqual(run(export, frame: nil, cost: 0.5), 12, "the export never")
    }

    func testFirstShownFrame() {
        var f = FlashMaskCut()
        f.hold = 0.5
        XCTAssertEqual(f.firstShown(start: 1, length: 0.4, frame: 0.1), 0.2, accuracy: 1e-5)
        XCTAssertEqual(f.firstShown(start: 1.03, length: 0.4, frame: 0.1), 0.27, accuracy: 1e-5)
        for fps in [24.0, 25, 29.97, 30, 60] {
            for start in [0.5, 1.2333, 7.77] {
                for hold in [0.2, 0.6, 0.85] {
                    f.hold = hold
                    let at = f.firstShown(start: start, length: 0.7, frame: 1 / fps)
                    XCTAssertTrue(f.showsInto(at, length: 0.7))
                    XCTAssertFalse(f.showsInto(at - 1 / fps, length: 0.7), "the frame before is still the old clip")
                }
            }
        }
    }

    /// Read from start to end like the export does: two mask transitions and plain clips around them, every frame
    /// comes out (the held first frames are only asked for inside their own transition).
    func testWholeVideoWithMaskTransitionsReadsThrough() async throws {
        let file = try await footage()
        defer { try? FileManager.default.removeItem(at: Paths.mediaURL(file)) }
        let seen = Seen()
        CutStyleRenderer.finder = { _, r, _ in seen.add(0); return CIImage(color: .white).cropped(to: r) }
        var p = Project(name: "mask")
        for k in 0..<4 {
            var c = Clip(mediaFile: file, sourceDuration: 2)
            // the last one starts with its footage (no handle before it)
            c.inPoint = k == 3 ? 0 : 0.4
            c.outPoint = 1.6
            p.clips.append(c)
        }
        p.clips[1].cut = CutTransition(kind: .fade, duration: 0.4)
        p.clips[1].cut?.style = CutStyle.factory(.flashMask)
        p.clips[3].cut = CutTransition(kind: .fade, duration: 0.5)
        p.clips[3].cut?.style = CutStyle.factory(.flashMask)
        p.clips[3].fx = ClipFX.factory(.stopMotion)
        LookStore.shared.update(p.clips)
        let built = try await CompositionBuilder.build(project: p, renderSize: CGSize(width: 320, height: 180), fps: 30)
        let cuts = built.videoComposition.instructions.compactMap { ($0 as? ClipInstruction)?.cut }
        XCTAssertEqual(cuts.compactMap(\.stillTrackID).count, 2)
        let reader = try AVAssetReader(asset: built.composition)
        let tracks = try await built.composition.loadTracks(withMediaType: .video)
        let out = AVAssetReaderVideoCompositionOutput(videoTracks: tracks, videoSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        out.videoComposition = built.videoComposition
        reader.add(out)
        XCTAssertTrue(reader.startReading())
        // (read in the background like the export: the frames are made at a lower priority than a test runs at)
        let frames: Int = await withCheckedContinuation { done in
            DispatchQueue.global(qos: .utility).async {
                var n = 0
                while out.copyNextSampleBuffer() != nil { n += 1 }
                done.resume(returning: n)
            }
        }
        XCTAssertEqual(reader.status, .completed, "\(String(describing: reader.error))")
        XCTAssertEqual(Double(frames), built.duration * 30, accuracy: 2)
        // two still ones, and the frames where the silhouette goes off the new clip
        let live = cuts.reduce(0) { n, c in
            let f = c.cut.style!.flashMaskSettings
            return n + Int((c.length * (1 - f.cutPart) * f.flashLength * 30).rounded(.up))
        }
        let count = seen.take().count
        XCTAssertGreaterThan(count, 2)
        XCTAssertLessThanOrEqual(count, 2 + live, "not a frame more")
    }
}
