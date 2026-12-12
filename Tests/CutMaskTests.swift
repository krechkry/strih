import AVFoundation
import CoreImage
import XCTest
@testable import Bombocut

/// The masks of Flash Mask and Subject Slide In follow the clip coming in (Krystof 2026-12-12: trimmed the start
/// of the clip, the old silhouette stayed), and come from the transition's first frame in the preview and export.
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
                                            source: CutMaskSource(slot: slot, key: key(c), first: nil))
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
        func source() -> CutMaskSource { CutMaskSource(slot: slot, key: key(c), first: nil) }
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

    func testMaskComesFromTheFirstFrameInPreviewAndExport() async throws {
        let file = try await footage()
        defer { try? FileManager.default.removeItem(at: Paths.mediaURL(file)) }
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
        p.clips[1].cut = CutTransition(kind: .fade, duration: 0.4)
        p.clips[1].cut?.style = CutStyle.factory(.flashMask)

        /// The frames the mask was looked for in while drawing the transition's `parts`, one after another.
        func searched(_ parts: [Double], preview: Bool) async throws -> [Double] {
            LookStore.shared.update(p.clips)
            let built = try await CompositionBuilder.build(project: p, renderSize: CGSize(width: 320, height: 180), fps: 30,
                                                           preview: preview)
            let cut = try XCTUnwrap(built.videoComposition.instructions.compactMap { ($0 as? ClipInstruction)?.cut }.first)
            XCTAssertNotNil(cut.firstTrackID)
            let gen = AVAssetImageGenerator(asset: built.composition)
            gen.videoComposition = built.videoComposition
            gen.requestedTimeToleranceBefore = .zero
            gen.requestedTimeToleranceAfter = .zero
            _ = seen.take()
            for part in parts {
                _ = try await gen.image(at: CMTime(seconds: cut.start + cut.length * part, preferredTimescale: 600))
            }
            return seen.take()
        }
        func gray(at source: Double) -> Double { 30 + 3 * (source * 30).rounded(.down) }
        let start = gray(at: p.clips[1].inPoint - p.cutShape(1).head)

        // the playhead dropped into the middle first, then elsewhere: one search, in the first frame
        let middle = try await searched([0.6, 0.1, 0.9], preview: true)
        XCTAssertEqual(middle.count, 1)
        XCTAssertEqual(middle.first ?? 0, start, accuracy: 2.9)
        // the export finds the same one
        let export = try await searched([0.02, 0.5, 0.95], preview: false)
        XCTAssertEqual(export.count, 1)
        XCTAssertEqual(export.first ?? 0, middle.first ?? -1, accuracy: 0.5)
        // the same again: kept
        let again = try await searched([0.3], preview: true)
        XCTAssertEqual(again, [])
        // the start trimmed: the new first frame
        p.clips[1].inPoint = 1
        let trimmed = try await searched([0.6, 0.2], preview: true)
        XCTAssertEqual(trimmed.count, 1)
        XCTAssertEqual(trimmed.first ?? 0, gray(at: 1 - p.cutShape(1).head), accuracy: 2.9)
        // color doesn't search again, zoom does
        p.clips[1].effects.exposure = 0.3
        let colored = try await searched([0.6], preview: true)
        XCTAssertEqual(colored, [])
        p.clips[1].transform.scale = 1.5
        let zoomed = try await searched([0.6], preview: true)
        XCTAssertEqual(zoomed.count, 1)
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
        XCTAssertEqual(cuts.compactMap(\.firstTrackID).count, 2)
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
        XCTAssertEqual(seen.take().count, 2, "one search per transition")
    }
}
