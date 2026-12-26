import AVFoundation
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
        let made = try await GifVideo.make(from: try XCTUnwrap(dance.url), exactLoop: dance.loop)
        defer { try? FileManager.default.removeItem(at: made.url) }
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
            let line = stride(from: 0, to: 720 * 4, by: 1).map { base[360 * row + $0] }
            CVPixelBufferUnlockBaseAddress(pb, .readOnly)
            if n < 24 { first.append(line) } else { XCTAssertEqual(line, first[n % 24], "frame \(n)") }
            n += 1
        }
        XCTAssertEqual(n, Int(loops) * 24)
        XCTAssertEqual(first[0][3], 0, "see-through at the side")
        XCTAssertTrue(first[0].enumerated().contains { $0.offset % 4 == 3 && $0.element > 250 }, "the green guy in the middle")
    }
}
