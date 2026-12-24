import AVFoundation
import XCTest
@testable import Bombocut

/// An export with the end card and a video in an upper track that lasts to the end of the last clip or past it
/// ("Copy as overlay" on the last clip). The end card used to ask for that layer's frames, which are never there
/// (1.4, 1.4.1).
@MainActor
final class EndCardOverlayTests: XCTestCase {
    private var file = ""

    override func setUp() async throws { Paths.ensure(); file = try await video(seconds: 3) }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: Paths.mediaURL(file)) }

    private func project(_ overlays: [(start: Double, duration: Double)]) -> Project {
        var p = Project(name: "End card")
        p.clips = [Clip(mediaFile: file, sourceDuration: 3)]
        p.overlays = overlays.map { Overlay(kind: .video(file: file, sourceDuration: 3, inPoint: 0), start: $0.start, duration: $0.duration) }
        return p
    }

    /// Every part of the timeline only waits for tracks that have a picture somewhere in it.
    private func checkTracks(_ p: Project, _ name: String, endCard: Bool = true) async throws {
        let b = try await CompositionBuilder.build(project: p, renderSize: CGSize(width: 180, height: 320), fps: 30, endCard: endCard)
        for i in b.videoComposition.instructions.compactMap({ $0 as? ClipInstruction }) {
            for t in i.overlayTracks.values {
                let track = try XCTUnwrap(b.composition.track(withTrackID: t.trackID))
                let there = track.segments.filter { !$0.isEmpty }
                    .map { $0.timeMapping.target.intersection(i.timeRange).duration.seconds }.max() ?? 0
                XCTAssertGreaterThan(there, 0.001, "\(name): \(i.timeRange.start.seconds) to \(i.timeRange.end.seconds) waits for a layer with no picture there")
            }
        }
    }

    func testTheEndCardDoesNotWaitForLayers() async throws {
        try await checkTracks(project([(0, 3)]), "as long as the clip")
        try await checkTracks(project([(1.1, 2.5)]), "past the end")
        try await checkTracks(project([(0.1 + 0.2, 2.7)]), "ends with the clip, rounded")
        try await checkTracks(project([(0, 3.00001)]), "a hair longer")
    }

    func testExportWithTheEndCardFinishes() async throws {
        let s = ExportSettings(width: 180, height: 320, fps: 30, bitrateMbps: 1, hevc: false)
        for (name, o) in [("no layer", []), ("inside", [(0.5, 1.0)]), ("as long as the clip", [(0, 3)]),
                          ("past the end", [(1.1, 2.5)])] as [(String, [(start: Double, duration: Double)])] {
            let t0 = Date()
            do {
                let url = try await Exporter().export(project: project(o), settings: s, endCard: true) { _ in }
                let d = try await AVURLAsset(url: url).load(.duration).seconds
                XCTAssertEqual(d, 3 + EndCard.length, accuracy: 0.15, name)
            } catch { XCTFail("\(name): \(error.localizedDescription)") }
            print("ENDCARD \(name): \(Date().timeIntervalSince(t0)) s")
        }
    }

    private func video(seconds: Int) async throws -> String {
        let name = "endcard-test-\(UUID().uuidString).mov"
        let w = try AVAssetWriter(outputURL: Paths.mediaURL(name), fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 180, AVVideoHeightKey: 320,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 180, kCVPixelBufferHeightKey as String: 320,
        ])
        w.add(input)
        XCTAssertTrue(w.startWriting())
        w.startSession(atSourceTime: .zero)
        for k in 0..<(seconds * 30) {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            var b: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, try XCTUnwrap(adaptor.pixelBufferPool), &b)
            XCTAssertTrue(adaptor.append(try XCTUnwrap(b), withPresentationTime: CMTime(value: CMTimeValue(k), timescale: 30)))
        }
        input.markAsFinished()
        w.endSession(atSourceTime: CMTime(value: CMTimeValue(seconds), timescale: 1))
        await w.finishWriting()
        XCTAssertEqual(w.status, .completed)
        return name
    }
}
