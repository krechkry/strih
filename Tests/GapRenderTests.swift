import AVFoundation
import CoreImage
import XCTest
@testable import Bombocut

/// Empty places on the main track as they play and export (iOS 1.6 05): the project's background and the layers over it,
/// everything else on the same frames as without them.
@MainActor
final class GapRenderTests: XCTestCase {
    private var made: [String] = []

    override func tearDown() async throws {
        for f in made { try? FileManager.default.removeItem(at: Paths.mediaURL(f)) }
        made = []
    }

    /// Two seconds of a bar moving down over grey.
    private func film(_ grey: Int32) async throws -> Clip {
        let name = "gap-test-\(UUID().uuidString).mov", w = 180, h = 320
        Paths.ensure()
        made.append(name)
        let writer = try AVAssetWriter(outputURL: Paths.mediaURL(name), fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for k in 0..<60 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(3)) }
            var b: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, try XCTUnwrap(adaptor.pixelBufferPool), &b)
            let pb = try XCTUnwrap(b)
            CVPixelBufferLockBaseAddress(pb, [])
            let row = CVPixelBufferGetBytesPerRow(pb), base = CVPixelBufferGetBaseAddress(pb)!
            memset(base, grey, row * h)
            memset(base + (k * 4) * row, 230, row * 24)
            CVPixelBufferUnlockBaseAddress(pb, [])
            XCTAssertTrue(adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(k), timescale: 30)))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: 2, timescale: 1))
        await writer.finishWriting()
        var c = Clip(mediaFile: name, sourceDuration: 2)
        c.aspect = Double(w) / Double(h)
        return c
    }

    private struct Shown { var duration: Double, frame: (Double) async throws -> [UInt8] }

    private func shown(_ p: Project) async throws -> Shown {
        LookStore.shared.update(p.clips)
        CutLive.shared.update(p.clips)
        StackStore.shared.update(p)
        CaptionStore.shared.update(p.captionTracks)
        OverlayStore.shared.update(p)
        let b = try await CompositionBuilder.build(project: p, renderSize: CGSize(width: 180, height: 320), fps: 30)
        let gen = AVAssetImageGenerator(asset: b.composition)
        gen.videoComposition = b.videoComposition
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        return Shown(duration: b.duration) { t in
            let cg = try await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)).image
            var px = [UInt8](repeating: 0, count: 180 * 320 * 4)
            let c = CGContext(data: &px, width: 180, height: 320, bitsPerComponent: 8, bytesPerRow: 720,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.draw(cg, in: CGRect(x: 0, y: 0, width: 180, height: 320))
            return px
        }
    }

    private func far(_ a: [UInt8], _ b: [UInt8]) -> Int { zip(a, b).map { abs(Int($0) - Int($1)) }.max() ?? 0 }

    private func text(_ s: String, _ start: Double, _ length: Double) -> Overlay {
        var o = Overlay(kind: .text(s), start: start, duration: length)
        o.style.size = 0.2
        return o
    }

    func testTheClipsPlayTheSameFramesBehindATitle() async throws {
        var p = Project(name: "plain")
        p.clips = [try await film(60), try await film(110)]
        p.background = [0.2, 0.1, 0.5]
        p.overlays = [text("ON", 1, 1)]
        let plain = try await shown(p)
        XCTAssertEqual(plain.duration, 4, accuracy: 0.001)
        let times = [0.0, 0.5, 1.0 + 1 / 60.0, 1.5, 2.0 + 1 / 60.0, 3.9]
        var before: [[UInt8]] = []
        for t in times { before.append(try await plain.frame(t)) }

        // a title of 1.5 s in front and another of 1 s after
        var q = p
        q.openHead(1.5)
        q.overlays.append(text("IN", 0, 1.5))
        q.overlays.append(text("OUT", 5.5, 1))
        q.settleGaps(from: p)
        XCTAssertEqual(q.clips.map(\.isGap), [true, false, false, true])
        let titled = try await shown(q)
        XCTAssertEqual(titled.duration, 6.5, accuracy: 0.001)
        for (t, was) in zip(times, before) {
            let now = try await titled.frame(t + 1.5)
            XCTAssertLessThanOrEqual(far(now, was), 1, "the frame at \(t) s")
        }
        // nothing but the background and the title there
        var bare = q
        bare.overlays = []
        let empty = try await shown(bare)
        let blank = try await empty.frame(0.7), end = try await empty.frame(6)
        XCTAssertEqual(far(blank, end), 0)
        XCTAssertLessThanOrEqual(far(blank, Array(repeating: Array(blank[0..<4]), count: 180 * 320).flatMap { $0 }), 1, "one color, no words")
        XCTAssertGreaterThan(blank[2], blank[1] &+ 40, "the project's background")
        let again = try await shown(q)
        let inTitle = try await again.frame(0.7), outTitle = try await again.frame(6)
        XCTAssertGreaterThan(far(inTitle, blank), 100)
        XCTAssertGreaterThan(far(outTitle, blank), 100)
        XCTAssertGreaterThan(far(outTitle, inTitle), 100)
    }

    /// A project of nothing but a text, and one from before with a text and no room for it.
    func testLayersOnlyAndALayerHangingOver() async throws {
        var p = Project(name: "only")
        p.overlays = [text("HI", 0, 1)]
        p.settleGaps(from: Project(name: "before"))
        let only = try await shown(p)
        XCTAssertEqual(only.duration, 1, accuracy: 0.001)
        let hi = try await only.frame(0.5)
        XCTAssertGreaterThan(Int(hi.max() ?? 0), 200)

        var old = Project(name: "old")
        old.clips = [try await film(60)]
        old.overlays = [text("LONG", 1, 9)]
        let was = old
        old.settleGaps(from: was)
        XCTAssertEqual(old, was)
        let same = try await shown(old)
        XCTAssertEqual(same.duration, 2, accuracy: 0.001)
    }

    /// The whole way out: the file is as long as the timeline with its titles.
    func testTheExportedFileHasTheTitles() async throws {
        var p = Project(name: "file")
        p.clips = [try await film(60)]
        let bare = p
        p.overlays = [text("END", 2, 1)]
        p.settleGaps(from: bare)
        XCTAssertEqual(p.duration, 3, accuracy: 1e-6)
        let b = try await CompositionBuilder.build(project: p, renderSize: CGSize(width: 180, height: 320), fps: 30)
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("gap-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: out) }
        let s = try XCTUnwrap(AVAssetExportSession(asset: b.composition, presetName: AVAssetExportPresetMediumQuality))
        s.videoComposition = b.videoComposition
        try await s.export(to: out, as: .mp4)
        let length = try await AVURLAsset(url: out).load(.duration).seconds
        XCTAssertEqual(length, 3, accuracy: 0.05)
    }
}
