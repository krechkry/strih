import AVFoundation
import XCTest
@testable import Bombocut

final class VoiceoverTimingTests: XCTestCase {
    /// The mic starts a moment before the picture: the pre-roll is skipped with the in point.
    func testPreRollBecomesInPoint() throws {
        let p = try XCTUnwrap(VoiceoverTiming.place(firstTimeline: 4.9, from: 5, takeLength: 3, projectDuration: 20))
        XCTAssertEqual(p.start, 5, accuracy: 1e-9)
        XCTAssertEqual(p.inPoint, 0.1, accuracy: 1e-9)
        XCTAssertEqual(p.duration, 2.9, accuracy: 1e-9)
    }

    /// The first sample came after the picture started (a slow mic): the take starts where it was heard.
    func testLateStart() throws {
        let p = try XCTUnwrap(VoiceoverTiming.place(firstTimeline: 5.2, from: 5, takeLength: 3, projectDuration: 20))
        XCTAssertEqual(p.start, 5.2, accuracy: 1e-9)
        XCTAssertEqual(p.inPoint, 0, accuracy: 1e-9)
        XCTAssertEqual(p.duration, 3, accuracy: 1e-9)
    }

    /// Nothing reaches past the video's end, nothing before 0, a blip is no take.
    func testLimits() throws {
        let end = try XCTUnwrap(VoiceoverTiming.place(firstTimeline: 18.95, from: 19, takeLength: 3, projectDuration: 20))
        XCTAssertEqual(end.duration, 1, accuracy: 1e-9)
        let zero = try XCTUnwrap(VoiceoverTiming.place(firstTimeline: -0.1, from: 0, takeLength: 2, projectDuration: 20))
        XCTAssertEqual(zero.start, 0, accuracy: 1e-9)
        XCTAssertEqual(zero.inPoint, 0.1, accuracy: 1e-9)
        XCTAssertNil(VoiceoverTiming.place(firstTimeline: 5, from: 5, takeLength: 0.2, projectDuration: 20))
    }

    /// Host time to timeline time from one reading of the player's clock.
    func testClockMapping() {
        XCTAssertEqual(VoiceoverTiming.timeline(atHost: 100.5, anchorItem: 3, anchorClock: 100, rate: 1), 3.5, accuracy: 1e-9)
        XCTAssertEqual(VoiceoverTiming.timeline(atHost: 99.5, anchorItem: 3, anchorClock: 100, rate: 1), 2.5, accuracy: 1e-9)
    }

    /// The live meter: silence is 0, a loud sine is near the top.
    func testLevel() throws {
        let f = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false))
        let b = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: f, frameCapacity: 1024))
        b.frameLength = 1024
        for i in 0..<1024 { b.floatChannelData![0][i] = 0 }
        XCTAssertEqual(VoiceoverRecorder.level(b), 0, accuracy: 1e-6)
        for i in 0..<1024 { b.floatChannelData![0][i] = sin(Float(i) * 2 * .pi * 440 / 48_000) }
        XCTAssertGreaterThan(VoiceoverRecorder.level(b), 0.9)
    }
}
