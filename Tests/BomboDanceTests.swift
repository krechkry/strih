import AVFoundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import Bombocut

/// Bombo dances (iOS 1.5 06): animated stickers that loop on the beat.
final class BomboDanceTests: XCTestCase {
    func testOneLoopIsFourBeatsAt132() {
        XCTAssertEqual(BomboDance.deadpanWave.loop, 20.0 / 11.0, accuracy: 1e-12)
        XCTAssertEqual(BomboDance.armWave.loop, 40.0 / 11.0, accuracy: 1e-12)    // the arm wave: 8 beats
    }

    func testSpeedFollowsTheProjectTempo() {
        XCTAssertEqual(BomboDance.speed(for: nil), 1)
        XCTAssertEqual(BomboDance.speed(for: ProjectTempo(bpm: 132)), 1, accuracy: 1e-9)
        XCTAssertEqual(BomboDance.speed(for: ProjectTempo(bpm: 120)), 120.0 / 132, accuracy: 1e-9)
        // half or double tempo: the dance stays near the speed it was drawn at
        XCTAssertEqual(BomboDance.speed(for: ProjectTempo(bpm: 66)), 1, accuracy: 1e-9)
        XCTAssertEqual(BomboDance.speed(for: ProjectTempo(bpm: 256)), 128.0 / 132, accuracy: 1e-9)
        // the grid switched off: as drawn
        XCTAssertEqual(BomboDance.speed(for: ProjectTempo(bpm: 90, on: false)), 1)
    }

    func testLoopEndsLandOnTheBeatAtTheProjectTempo() {
        let speed = BomboDance.speed(for: ProjectTempo(bpm: 100))
        let ends = GifLoop.ends(origin: 0, loop: BomboDance.squat.loop, rate: speed, from: 0, to: 10)
        let beat = 60.0 / 100
        for e in ends { XCTAssertEqual((e / beat).rounded(), e / beat, accuracy: 1e-9) }
    }

    /// The loops after the first are copies of its encoded frames (iOS 1.6 10): the same pictures, see-through where they
    /// were, exactly on the beat to the end of the movie.
    func testEveryLoopIsTheFirstOne() async throws {
        let dance = BomboDance.squat
        // a small one of as many frames (the real one takes GitHub's Mac half a minute): a bar that moves, nothing around
        let small = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(small as CFURL, UTType.png.identifier as CFString, 24, nil))
        for k in 0..<24 {
            let ctx = try XCTUnwrap(CGContext(data: nil, width: 80, height: 80, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.setFillColor(red: 0.9, green: 1, blue: 0.35, alpha: 1)
            ctx.fill(CGRect(x: 20 + k, y: 10, width: 20, height: 60))
            CGImageDestinationAddImage(dest, try XCTUnwrap(ctx.makeImage()),
                                       [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: dance.loop / 24]] as CFDictionary)
        }
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        let made = try await GifVideo.make(from: small, exactLoop: dance.loop)
        defer { for u in [small, made.url] { try? FileManager.default.removeItem(at: u) } }
        XCTAssertEqual(made.loop, dance.loop, accuracy: 1e-9)
        let asset = AVURLAsset(url: made.url)
        let length = try await asset.load(.duration).seconds, loops = (length / dance.loop).rounded()
        XCTAssertGreaterThanOrEqual(loops, 33)
        XCTAssertEqual(length, loops * dance.loop, accuracy: 1e-3)
        let reader = try AVAssetReader(asset: asset)
        let out = AVAssetReaderTrackOutput(track: try await asset.loadTracks(withMediaType: .video)[0],
                                           outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(out)
        XCTAssertTrue(reader.startReading())
        var first: [[UInt8]] = [], n = 0
        while let s = out.copyNextSampleBuffer() {
            guard let pb = CMSampleBufferGetImageBuffer(s) else { continue }
            XCTAssertEqual(CMSampleBufferGetPresentationTimeStamp(s).seconds, Double(n) * dance.loop / 24, accuracy: 1e-3)
            CVPixelBufferLockBaseAddress(pb, .readOnly)
            let row = CVPixelBufferGetBytesPerRow(pb), base = CVPixelBufferGetBaseAddress(pb)!.assumingMemoryBound(to: UInt8.self)
            let line = stride(from: 0, to: 80 * 4, by: 1).map { base[40 * row + $0] }
            CVPixelBufferUnlockBaseAddress(pb, .readOnly)
            if n < 24 { first.append(line) } else { XCTAssertEqual(line, first[n % 24], "frame \(n)") }
            n += 1
        }
        XCTAssertEqual(n, Int(loops) * 24)
        XCTAssertEqual(first[0][3], 0, "see-through at the side")
        XCTAssertTrue(first[0].enumerated().contains { $0.offset % 4 == 3 && $0.element > 250 }, "the bar in the middle")
    }
}
