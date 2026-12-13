import XCTest
import AVFoundation
import CoreMedia
import CoreImage
@testable import Bombocut

/// Anamorphic footage whose file says its pixels are wider than tall (pixel aspect ratio): the export reads the
/// squeezed original and has to stretch it the way the preview's light copy already is (1.4.1).
final class AnamorphicTests: XCTestCase {
    private func format(width: Int32, height: Int32, par: (Int, Int)?) throws -> CMFormatDescription {
        var ext: [CFString: Any] = [:]
        if let par {
            ext[kCMFormatDescriptionExtension_PixelAspectRatio] = [
                kCMFormatDescriptionKey_PixelAspectRatioHorizontalSpacing: par.0,
                kCMFormatDescriptionKey_PixelAspectRatioVerticalSpacing: par.1,
            ] as CFDictionary
        }
        var f: CMFormatDescription?
        let status = CMVideoFormatDescriptionCreate(allocator: nil, codecType: kCMVideoCodecType_H264,
                                                    width: width, height: height,
                                                    extensions: ext.isEmpty ? nil : ext as CFDictionary,
                                                    formatDescriptionOut: &f)
        XCTAssertEqual(status, noErr)
        return try XCTUnwrap(f)
    }

    func testFileWithPixelAspectIsStretched() throws {
        XCTAssertEqual(CompositionBuilder.pixelAspect([try format(width: 1440, height: 1080, par: (4, 3))]), 4.0 / 3, accuracy: 1e-6)
        XCTAssertEqual(CompositionBuilder.pixelAspect([try format(width: 1920, height: 1080, par: (2, 1))]), 2, accuracy: 1e-6)
    }

    func testSquarePixelsAndNoInfoStayAsTheyAre() throws {
        XCTAssertEqual(CompositionBuilder.pixelAspect([try format(width: 1920, height: 1080, par: nil)]), 1)
        XCTAssertEqual(CompositionBuilder.pixelAspect([try format(width: 1920, height: 1080, par: (1, 1))]), 1)
        XCTAssertEqual(CompositionBuilder.pixelAspect([]), 1)
    }

    func testNonsenseValuesAreIgnored() throws {
        XCTAssertEqual(CompositionBuilder.pixelAspect([try format(width: 1920, height: 1080, par: (100, 1))]), 1)
    }

    func testTurnedVideoHasItsPixelShapeUpright() {
        let quarter = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 1080, ty: 0)
        XCTAssertEqual(CompositionBuilder.upright(2, quarter), 0.5, accuracy: 1e-6)
        XCTAssertEqual(CompositionBuilder.upright(2, .identity), 2, accuracy: 1e-6)
    }

    /// The squeezed 1440 x 1080 picture with 4:3 pixels lands on a 1920 x 1080 canvas edge to edge, as the
    /// preview's light copy (1920 x 1080, square pixels) does.
    func testSqueezedPictureFillsItsRealShape() {
        let size = CGSize(width: 1920, height: 1080)
        let squeezed = FrameCompositor.placement(source: CGSize(width: 1440, height: 1080), fill: false,
                                                 transform: ClipTransform(), stab: nil, follow: nil,
                                                 desqueeze: 4.0 / 3, in: size).place
        let r = CGRect(x: 0, y: 0, width: 1440, height: 1080).applying(squeezed)
        XCTAssertEqual(r.width, 1920, accuracy: 0.5)
        XCTAssertEqual(r.height, 1080, accuracy: 0.5)
        let copy = FrameCompositor.placement(source: CGSize(width: 1920, height: 1080), fill: false,
                                             transform: ClipTransform(), stab: nil, follow: nil, in: size).place
        let rc = CGRect(x: 0, y: 0, width: 1920, height: 1080).applying(copy)
        XCTAssertEqual(r.minX, rc.minX, accuracy: 0.5)
        XCTAssertEqual(r.maxX, rc.maxX, accuracy: 0.5)
    }

    /// A layer whose picture is held (Stop Motion, Slow Shutter) keeps the file's pixel shape too: without it the
    /// export of an anamorphic video in an upper track came out squeezed as soon as it had one of these effects.
    @MainActor
    func testHeldFramesOfALayerKeepThePixelShape() async throws {
        let file = try await anamorphicFile()
        defer { try? FileManager.default.removeItem(at: Paths.mediaURL(file)) }
        var p = Project(name: "Anamorphic layer")
        p.clips = [Clip(mediaFile: file, sourceDuration: 1)]
        for kind in [nil, FXKind.stopMotion, .slowShutter] {
            var o = Overlay(kind: .video(file: file, sourceDuration: 1, inPoint: 0), start: 0, duration: 0.9)
            o.fx = kind.map { ClipFX.factory($0) }
            p.overlays = [o]
            let built = try await CompositionBuilder.build(project: p, renderSize: CGSize(width: 320, height: 180), fps: 30)
            let tracks = built.videoComposition.instructions.compactMap { $0 as? ClipInstruction }
                .flatMap { $0.overlayTracks.values }
            XCTAssertFalse(tracks.isEmpty)
            for t in tracks { XCTAssertEqual(t.pixelAspect, 4.0 / 3, accuracy: 0.001, "\(String(describing: kind))") }
        }
    }

    /// A one second 240 x 180 video whose file says 4:3 pixels, in the app's Media folder.
    private func anamorphicFile() async throws -> String {
        let name = "anamorphic-\(UUID().uuidString).mov"
        let w = try AVAssetWriter(outputURL: Paths.mediaURL(name), fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 240, AVVideoHeightKey: 180,
            AVVideoPixelAspectRatioKey: [AVVideoPixelAspectRatioHorizontalSpacingKey: 4, AVVideoPixelAspectRatioVerticalSpacingKey: 3],
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 240, kCVPixelBufferHeightKey as String: 180,
        ])
        w.add(input)
        XCTAssertTrue(w.startWriting())
        w.startSession(atSourceTime: .zero)
        for k in 0...30 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            var b: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, try XCTUnwrap(adaptor.pixelBufferPool), &b)
            XCTAssertTrue(adaptor.append(try XCTUnwrap(b), withPresentationTime: CMTime(value: CMTimeValue(k), timescale: 30)))
        }
        input.markAsFinished()
        await w.finishWriting()
        XCTAssertEqual(w.status, .completed)
        return name
    }
}
