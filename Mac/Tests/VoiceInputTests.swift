import AVFoundation
import XCTest
@testable import Bombocut

/// Sound made up in the test: no microphone is ever opened here.
private final class Made: VoiceSource {
    var heard: ((AVAudioPCMBuffer, Double) -> Void)?
    var lost: (() -> Void)?
    func start() throws {}
    func stop() {}

    /// `channels`: how loud each of them is. A click of 50 ms begins at `click` (seconds from the first sample).
    func send(_ seconds: Double, from host: Double, rate: Double = 48_000, channels: [Float] = [1], click: Double? = nil) {
        // (more than two channels have to be told where they are)
        let f = channels.count <= 2 ? AVAudioFormat(standardFormatWithSampleRate: rate, channels: AVAudioChannelCount(channels.count))!
            : AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, interleaved: false, channelLayout: AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | UInt32(channels.count))!)
        let piece = 512, all = Int(seconds * rate)
        for from in stride(from: 0, to: all, by: piece) {
            let n = min(piece, all - from), b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: AVAudioFrameCount(n))!
            b.frameLength = AVAudioFrameCount(n)
            for i in 0..<n {
                let t = Double(from + i) / rate, on = click.map { t >= $0 && t < $0 + 0.05 } ?? true
                let v = on ? Float(sin(t * 2 * .pi * 500)) * 0.5 : 0
                for (c, loud) in channels.enumerated() { b.floatChannelData![c][i] = v * loud }
            }
            heard?(b, host + Double(from) / rate)
        }
    }
}

final class VoiceInputTests: XCTestCase {
    private func samples(_ u: URL) throws -> (all: [Float], rate: Double) {
        let f = try AVAudioFile(forReading: u), b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length))!
        try f.read(into: b)
        return (Array(UnsafeBufferPointer(start: b.floatChannelData![0], count: Int(b.frameLength))), f.processingFormat.sampleRate)
    }

    /// What was heard before the recording isn't in it, and a sound lies in the file where it was heard.
    func testTakeKnowsWhenItWasHeard() throws {
        let m = Made(), v = VoiceInput(m)
        m.send(0.5, from: 100)
        v.arm()
        m.send(2, from: 100.5, click: 1.25)
        let t = try XCTUnwrap(try v.finish())
        defer { try? FileManager.default.removeItem(at: t.url) }
        XCTAssertEqual(t.firstHeard, 100.5, accuracy: 1e-9)
        XCTAssertEqual(t.duration, 2, accuracy: 0.001)
        XCTAssertTrue(t.url.lastPathComponent.hasPrefix("voiceover-"), "the mix knows a voice by it")
        let s = try samples(t.url), at = Double(try XCTUnwrap(s.all.firstIndex { abs($0) > 0.1 })) / s.rate
        XCTAssertEqual(at, 1.25, accuracy: 0.004)
        XCTAssertNil(try v.finish(), "there is nothing more")
    }

    /// The whole way: heard while the video was at 4 s, it lies at 4 s.
    func testTakeLandsWhereItWasSaid() throws {
        // the video ran from 3 s when the Mac's clock was at 100.6, the microphone was on a little before
        let first = VoiceoverTiming.timeline(atHost: 100.5, anchorItem: 3.4, anchorClock: 101, rate: 1)
        let p = try XCTUnwrap(VoiceoverTiming.place(firstTimeline: first, from: 3, takeLength: 2, projectDuration: 20))
        XCTAssertEqual(p.start - p.inPoint + 1.1, 4, accuracy: 1e-9, "a word 1.1 s after the first sample")
        XCTAssertEqual(p.start, 3, accuracy: 1e-9)
    }

    /// Microphones of all kinds, from a headset to a studio card.
    func testEveryRateCanBeWritten() throws {
        for rate in [8_000.0, 16_000, 24_000, 32_000, 44_100, 48_000, 96_000] {
            let m = Made(), v = VoiceInput(m)
            v.arm()
            m.send(1, from: 5, rate: rate)
            let t = try XCTUnwrap(try v.finish(), "\(rate)")
            defer { try? FileManager.default.removeItem(at: t.url) }
            XCTAssertEqual(t.duration, 1, accuracy: 0.002, "\(rate)")
            let s = try samples(t.url)
            XCTAssertEqual(Double(s.all.count) / s.rate, 1, accuracy: 0.05, "\(rate)")
            XCTAssertGreaterThan(s.all.map(abs).max() ?? 0, 0.3, "\(rate)")
        }
    }

    /// A sound card with the microphone in its second socket: the voice is as loud as it was, not lost.
    func testVoiceFromTheSocketItIsIn() throws {
        XCTAssertEqual(VoiceInput.weights([0, 0.4]), [0, 1])
        XCTAssertEqual(VoiceInput.weights([0.4, 0.38]), [0.5, 0.5])
        XCTAssertEqual(VoiceInput.weights([0.001, 0.0005, 0, 0]), [0.25, 0.25, 0.25, 0.25], "nobody has spoken yet")
        XCTAssertEqual(VoiceInput.weights([0.3]), [1])
        let m = Made(), v = VoiceInput(m)
        m.send(0.3, from: 1, channels: [0, 1, 0, 0])
        v.arm()
        m.send(1, from: 1.3, channels: [0, 1, 0, 0])
        let t = try XCTUnwrap(try v.finish())
        defer { try? FileManager.default.removeItem(at: t.url) }
        XCTAssertEqual(t.peak, 0.5, accuracy: 0.01)
    }

    func testThrownAwayLeavesNoFile() throws {
        let m = Made(), v = VoiceInput(m)
        func count() -> Int { ((try? FileManager.default.contentsOfDirectory(atPath: Paths.media.path)) ?? []).filter { $0.hasPrefix("voiceover-") }.count }
        let was = count()
        v.arm()
        m.send(1, from: 1)
        XCTAssertEqual(count(), was + 1)
        v.cancel()
        XCTAssertEqual(count(), was)
        v.arm()
        XCTAssertNil(try v.finish(), "nothing was heard")
        XCTAssertEqual(count(), was)
    }
}
