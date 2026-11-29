import XCTest
@testable import Bombocut

final class AutoMixTests: XCTestCase {
    private func sine(_ amp: Float, seconds: Double, hz: Double = 997) -> [Float] {
        let n = Int(seconds * 48_000)
        var out = [Float](repeating: 0, count: n * 2)
        for i in 0..<n {
            let v = amp * Float(sin(2 * Double.pi * hz * Double(i) / 48_000))
            out[2 * i] = v
            out[2 * i + 1] = v
        }
        return out
    }

    /// EBU Tech 3341: a 1 kHz stereo sine at -20 dBFS reads -20 LUFS; silence is gated away.
    func testMeterReadsSine() throws {
        var m = LoudnessMeter(channels: 2)
        m.add(sine(0.1, seconds: 5))
        let l = try XCTUnwrap(m.integrated())
        XCTAssertEqual(l, -20, accuracy: 0.3)
        var quiet = LoudnessMeter(channels: 2)
        quiet.add([Float](repeating: 0, count: 48_000 * 2 * 2))
        XCTAssertNil(quiet.integrated())
    }

    /// Only the chosen moments count (dialogue measured over its speech).
    func testMeterWindow() throws {
        var m = LoudnessMeter(channels: 2)
        m.add(sine(0.1, seconds: 3) + sine(0.01, seconds: 3))
        let loud = try XCTUnwrap(m.integrated(where: { $0 < 2.8 }))
        XCTAssertEqual(loud, -20, accuracy: 0.5)
    }

    private func source(_ c: MixCategory, lufs: Double, clip: Bool = true, span: TimeSpan = TimeSpan(start: 0, end: 20),
                        speech: [TimeSpan] = []) -> AutoMixSource {
        AutoMixSource(id: UUID(), isClip: clip, name: "x", guessed: c, category: c, lufs: lufs, speechLUFS: nil,
                      span: span, speech: speech, before: 1)
    }

    /// The loudest wish becomes 100 %, the rest relative: quiet dialogue on top, loud music far under it.
    func testVolumes() throws {
        let d = source(.dialogue, lufs: -30), m = source(.music, lufs: -10, clip: false)
        let v = AutoMixPlan.volumes([d, m], AutoMixSettings())
        XCTAssertEqual(try XCTUnwrap(v[d.id]), 1, accuracy: 1e-9)
        // dialogue +14 dB, music -10 dB: 24 dB apart
        XCTAssertEqual(try XCTUnwrap(v[m.id]), pow(10, -24.0 / 20), accuracy: 1e-6)
    }

    /// Inbox 2026-11-29: a short whoosh measured quiet on average was pushed far up. Effects go by their loudest
    /// moment, just under the voice, and are never pushed up more than a little; a shout is capped.
    func testEffectsByTheirLoudestMoment() throws {
        var d = source(.dialogue, lufs: -20)
        d.peakLUFS = -14
        var e = source(.effects, lufs: -35)
        e.peakLUFS = -20
        var shout = source(.dialogue, lufs: -20)
        shout.peakLUFS = -6
        let v = AutoMixPlan.volumes([d, e, shout], AutoMixSettings())
        // dialogue +4 dB, the whoosh +2 dB (its loudest moment to -18), the shout only -4 dB (its peak to -10)
        XCTAssertEqual(try XCTUnwrap(v[d.id]), 1, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(v[e.id]), pow(10, -2.0 / 20), accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(v[shout.id]), pow(10, -8.0 / 20), accuracy: 1e-6)
    }

    func testMomentaryMax() throws {
        var m = LoudnessMeter(channels: 2)
        m.add(sine(0.01, seconds: 3) + sine(0.1, seconds: 1) + sine(0.01, seconds: 3))
        let peak = try XCTUnwrap(m.momentaryMax())
        XCTAssertEqual(peak, -20, accuracy: 0.6)          // the loud second (-20 dBFS sine), not the quiet rest
    }

    /// Music ducks under the other sounds' speech, close words joined into one dip.
    func testDucks() throws {
        let d = source(.dialogue, lufs: -20, speech: [TimeSpan(start: 2, end: 5), TimeSpan(start: 5.5, end: 8)])
        let m = source(.music, lufs: -14, clip: false)
        let ducks = AutoMixPlan.ducks([d, m], AutoMixSettings())
        XCTAssertEqual(ducks.count, 1)
        XCTAssertEqual(ducks[0].audioID, m.id)
        XCTAssertEqual(ducks[0].spans, [TimeSpan(start: 2, end: 8)])
        var off = AutoMixSettings(); off.duckMusic = false
        XCTAssertTrue(AutoMixPlan.ducks([d, m], off).isEmpty)
    }

    func testEnvelope() {
        let pts = VolumeEnvelope.points(start: 0, end: 20, volume: 1, fadeIn: 0, fadeOut: 0,
                                        ducks: [TimeSpan(start: 2, end: 8)], depthDB: 10)
        func at(_ t: Double) -> Double? { pts.first { abs($0.t - t) < 1e-9 }?.v }
        XCTAssertEqual(at(0) ?? -1, 1, accuracy: 1e-9)
        XCTAssertEqual(at(1.75) ?? -1, 1, accuracy: 1e-9)
        XCTAssertEqual(at(2) ?? -1, pow(10, -0.5), accuracy: 1e-9)
        XCTAssertEqual(at(8) ?? -1, pow(10, -0.5), accuracy: 1e-9)
        XCTAssertEqual(at(8.6) ?? -1, 1, accuracy: 1e-9)
        XCTAssertEqual(pts.map(\.t), pts.map(\.t).sorted())
    }

    /// +20 dB on a loud sine: nothing passes the ceiling.
    func testLimiterCeiling() {
        let lim = MasterLimiter(gainDB: 20, ceilingDB: -1.5)
        var x = sine(0.5, seconds: 1)
        lim.process(&x)
        let ceiling = Float(pow(10, -1.5 / 20))
        XCTAssertLessThanOrEqual(x.map(abs).max() ?? 0, ceiling + 1e-6)
        XCTAssertGreaterThan(x.map(abs).max() ?? 0, ceiling * 0.9)
    }

    func testGuess() {
        XCTAssertEqual(AutoMixPlan.guess(speech: 0.7, music: 0.1, length: 30, voiceover: false), .dialogue)
        XCTAssertEqual(AutoMixPlan.guess(speech: 0.1, music: 0.8, length: 60, voiceover: false), .music)
        XCTAssertEqual(AutoMixPlan.guess(speech: 0, music: 0, length: 2, voiceover: false), .effects)
        XCTAssertEqual(AutoMixPlan.guess(speech: 0, music: 0.1, length: 40, voiceover: false), .ambience)
        XCTAssertEqual(AutoMixPlan.guess(speech: 0, music: 0.9, length: 40, voiceover: true), .dialogue)
    }
}
