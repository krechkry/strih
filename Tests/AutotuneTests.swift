import AVFoundation
import XCTest
@testable import Bombocut

/// Autotune (AUD-01): pitch found, snapped to the key, shifted without clicks; the key found in music and in a voice.
final class AutotuneTests: XCTestCase {
    private let rate = 48_000.0

    /// A voice-like tone: a pulse train through two formants, at a pitch that follows `hz(t)`.
    private func voice(seconds: Double, rate: Double = 48_000, hz: (Double) -> Double) -> [Float] {
        let n = Int(seconds * rate)
        var out = [Float](repeating: 0, count: n)
        var phase = 0.0
        for i in 0..<n {
            let t = Double(i) / rate
            let f = hz(t)
            phase += f / rate
            var s = 0.0
            // harmonics shaped by two formants (about 700 and 1200 Hz), so it is more than a sine
            for h in 1...24 {
                let fh = Double(h) * f
                guard fh < rate / 2 else { break }
                let g = 1 / (1 + pow((fh - 700) / 250, 2)) + 0.6 / (1 + pow((fh - 1200) / 300, 2)) + 0.15 / Double(h)
                s += g * sin(2 * .pi * Double(h) * phase)
            }
            out[i] = Float(s * 0.12)
        }
        return out
    }

    /// The median off-note distance in cents of a sound's pitch against a key, and how many frames had pitch.
    private func offNote(_ x: [Float], key: MusicKey) -> (cents: Double, frames: Int) {
        let t = Autotune.pitch(x, rate: rate)
        var d: [Double] = []
        for f in t.f0 where f > 0 {
            let m = 69 + 12 * log2(f / 440)
            d.append(abs(m - Autotune.snap(m, notes: key.notes, last: nil)) * 100)
        }
        d.sort()
        return (d.isEmpty ? 0 : d[d.count / 2], d.count)
    }

    private func medianPitch(_ x: [Float]) -> Double {
        let p = Autotune.pitch(x, rate: rate).f0.filter { $0 > 0 }.sorted()
        return p.isEmpty ? 0 : p[p.count / 2]
    }

    private func maxJump(_ x: [Float]) -> Float {
        var m: Float = 0
        for i in 2..<x.count { m = max(m, abs(x[i] - 2 * x[i - 1] + x[i - 2])) }
        return m
    }

    // MARK: Pitch

    func testPitchFindsATone() {
        let x = voice(seconds: 1) { _ in 220 }
        XCTAssertEqual(medianPitch(x), 220, accuracy: 1.5)
        let low = voice(seconds: 1) { _ in 98 }
        XCTAssertEqual(medianPitch(low), 98, accuracy: 1)
    }

    func testNoPitchInSilenceAndNoise() {
        XCTAssertTrue(Autotune.pitch([Float](repeating: 0, count: 48_000), rate: rate).f0.allSatisfy { $0 == 0 })
        var g = SystemRandomNumberGenerator()
        let noise = (0..<48_000).map { _ in Float.random(in: -0.3...0.3, using: &g) }
        let pitched = Autotune.pitch(noise, rate: rate).f0.filter { $0 > 0 }.count
        XCTAssertLessThan(pitched, 20, "noise has (almost) no pitch")
    }

    // MARK: Singing

    /// A sung note 40 cents sharp of A (450 Hz with a little vibrato) lands on A 440 in A minor.
    func testSungNoteSnapsToTheKey() {
        let x = voice(seconds: 2) { t in 450 * pow(2, 0.08 / 12 * sin(2 * .pi * 5 * t)) }
        let key = MusicKey(tonic: 9, minor: true)
        let y = Autotune.process(x, rate: rate, fx: AutotuneFX(key: key))
        XCTAssertEqual(y.count, x.count)
        XCTAssertEqual(medianPitch(y), 440, accuracy: 3, "the voice sits on A")
        XCTAssertLessThan(offNote(y, key: key).cents, 10)
        XCTAssertLessThan(maxJump(y), maxJump(x) * 2 + 0.02, "no clicks")
    }

    /// A short melody sung flat (each note 35 cents low) comes out on the notes; the level stays.
    func testSungMelodySnaps() {
        let notes = [57.0, 60, 64, 62, 60, 57]   // A3 C4 E4 D4 C4 A3
        let x = voice(seconds: 3) { t in
            let m = notes[min(notes.count - 1, Int(t / 0.5))] - 0.35
            return 440 * pow(2, (m - 69) / 12)
        }
        let key = MusicKey(tonic: 9, minor: true)
        let before = offNote(x, key: key)
        let y = Autotune.process(x, rate: rate, fx: AutotuneFX(key: key))
        let after = offNote(y, key: key)
        XCTAssertGreaterThan(before.cents, 25)
        XCTAssertLessThan(after.cents, 8)
        let rx = sqrt(x.reduce(0) { $0 + $1 * $1 }), ry = sqrt(y.reduce(0) { $0 + $1 * $1 })
        XCTAssertEqual(Double(ry / rx), 1, accuracy: 0.15, "same level")
    }

    /// Since 2026-12-06 the sound is always 0 ms and full correction, whatever an older project saved; the slow
    /// speed is still there in the correction itself.
    func testAlwaysFullAndInstant() {
        let x = voice(seconds: 1) { _ in 450 }
        let key = MusicKey(tonic: 9, minor: true)
        let old = Autotune.process(x, rate: rate, fx: AutotuneFX(strength: 0.3, speed: 0, key: key))
        XCTAssertEqual(medianPitch(old), 440, accuracy: 3)
        XCTAssertEqual(old, Autotune.process(x, rate: rate, fx: AutotuneFX(key: key)))
        let ratios = Autotune.corrections(Autotune.pitch(x, rate: rate), key: key, strength: 1, speed: 0)
        let hard = Autotune.corrections(Autotune.pitch(x, rate: rate), key: key, strength: 1, speed: 1)
        let firstSlow = ratios.first { $0 != 1 } ?? 1, firstHard = hard.first { $0 != 1 } ?? 1
        XCTAssertLessThan(abs(1 - firstSlow), abs(1 - firstHard) + 1e-9, "slow speed starts closer to the voice")
    }

    // MARK: Vocoder and Robo

    private func rms(_ x: [Float]) -> Float {
        (x.reduce(0) { $0 + $1 * $1 } / Float(max(1, x.count))).squareRoot()
    }

    /// Vocoder 0 and Robo 0 is exactly the plain autotune.
    func testZeroLayersSoundLikeBefore() {
        let x = voice(seconds: 1) { t in 430 + 40 * t }
        let key = MusicKey(tonic: 9, minor: true)
        XCTAssertEqual(Autotune.process(x, rate: rate, fx: AutotuneFX(key: key, vocoder: 0, robo: 0)),
                       Autotune.process(x, rate: rate, fx: AutotuneFX(key: key)))
    }

    /// A voice shaping itself gives itself back (the band shaping keeps level and sound).
    func testVocoderShapeOfItselfIsItself() {
        let x = voice(seconds: 0.5) { _ in 220 }
        let y = Vocoder.shape(x, by: x, rate: rate)
        XCTAssertEqual(y.count, x.count)
        var dot: Float = 0
        for i in x.indices { dot += x[i] * y[i] }
        let corr = dot / (rms(x) * rms(y) * Float(x.count))
        XCTAssertGreaterThan(corr, 0.95)
        XCTAssertEqual(Double(rms(y) / rms(x)), 1, accuracy: 0.1)
    }

    /// Full Vocoder: the synth sings the tuned note, about as loud as the voice, never clipping.
    func testVocoderPlaysTheTunedNote() {
        let x = voice(seconds: 1.5) { _ in 450 }
        let key = MusicKey(tonic: 9, minor: true)
        let y = Autotune.process(x, rate: rate, fx: AutotuneFX(key: key, vocoder: 1))
        XCTAssertEqual(y.count, x.count)
        XCTAssertTrue(y.allSatisfy { $0.isFinite && abs($0) <= 1 })
        XCTAssertEqual(medianPitch(y), 440, accuracy: 4)
        XCTAssertEqual(Double(rms(y) / rms(x)), 1, accuracy: 0.5)
        let plain = Autotune.process(x, rate: rate, fx: AutotuneFX(key: key))
        var diff: Float = 0
        for i in y.indices { diff += (y[i] - plain[i]) * (y[i] - plain[i]) }
        XCTAssertGreaterThan((diff / Float(y.count)).squareRoot(), rms(plain) * 0.2, "the synth is clearly there")
    }

    /// Robo changes the sound clearly, keeps the level, and 0 leaves it alone.
    func testRobo() {
        let x = voice(seconds: 1) { _ in 220 }
        XCTAssertEqual(Robo.apply(x, rate: rate, amount: 0), x)
        let y = Robo.apply(x, rate: rate, amount: 1)
        XCTAssertEqual(y.count, x.count)
        XCTAssertEqual(Double(rms(y) / rms(x)), 1, accuracy: 0.01)
        var diff: Float = 0
        for i in y.indices { diff += (y[i] - x[i]) * (y[i] - x[i]) }
        XCTAssertGreaterThan((diff / Float(y.count)).squareRoot(), rms(x) * 0.3)
        let both = Autotune.process(x, rate: rate, fx: AutotuneFX(key: MusicKey(tonic: 9, minor: true), vocoder: 0.5, robo: 1))
        XCTAssertTrue(both.allSatisfy { $0.isFinite && abs($0) <= 1 })
    }

    /// Silence, noise and very short sounds with both layers on: no crash, nothing broken out.
    func testLayersOnOddInput() {
        let fx = AutotuneFX(vocoder: 1, robo: 1)
        for x in [[Float](repeating: 0, count: 48_000), (0..<48_000).map { _ in Float.random(in: -0.3...0.3) },
                  [Float](repeating: 0.1, count: 3000), []] {
            let y = Autotune.process(x, rate: rate, fx: fx)
            XCTAssertEqual(y.count, x.count)
            XCTAssertTrue(y.allSatisfy { $0.isFinite })
        }
        XCTAssertTrue(Vocoder.layer([], rate: rate, notes: Autotune.PitchTrack(hop: 240, f0: [])).isEmpty)
    }

    /// The autotune effect (Auto-Tune at 0 ms): a slow glide up comes out as clean steps on the notes of the key,
    /// each jump over in a few milliseconds, no natural slide between the notes.
    func testGlideBecomesSteps() {
        // A3 up to E4 over 2 s, smoothly
        let x = voice(seconds: 2.2) { t in 220 * pow(2, min(t, 2) / 2 * 7 / 12) }
        let key = MusicKey(tonic: 9, minor: true)
        let y = Autotune.process(x, rate: rate, fx: AutotuneFX(key: key))
        let f0 = Autotune.pitch(y, rate: rate).f0
        var on = 0, all = 0, between = 0
        for f in f0 where f > 0 {
            let m = 69 + 12 * log2(f / 440)
            all += 1
            let d = abs(m - m.rounded())
            if d < 0.12 && key.notes.contains(((Int(m.rounded()) % 12) + 12) % 12) { on += 1 }
            if d > 0.3 { between += 1 }
        }
        XCTAssertGreaterThan(all, 300)
        XCTAssertGreaterThan(Double(on) / Double(all), 0.9, "nearly all the time right on a note")
        XCTAssertLessThan(Double(between) / Double(all), 0.03, "almost never sliding between notes")
        // the input slides: most of its time is off the notes
        let inOff = Autotune.pitch(x, rate: rate).f0.filter { $0 > 0 }.filter { f in
            let m = 69 + 12 * log2(f / 440); return abs(m - m.rounded()) > 0.15
        }.count
        XCTAssertGreaterThan(inOff, all / 3)
    }

    /// Retune speed: 0 ms jumps at once, 100 ms gets there gradually (about 63 % in 100 ms).
    func testRetuneSpeedInMilliseconds() {
        XCTAssertEqual(AutotuneFX().retuneMs, 0)
        XCTAssertEqual(AutotuneFX(speed: 0).retuneMs, Autotune.slowestRetuneMs)
        let x = voice(seconds: 1) { _ in 450 }
        let key = MusicKey(tonic: 9, minor: true)
        let track = Autotune.pitch(x, rate: rate)
        let fast = Autotune.corrections(track, key: key, strength: 1, speed: 1)
        let slow = Autotune.corrections(track, key: key, strength: 1, speed: 1 - 100 / Autotune.slowestRetuneMs)
        let first = track.f0.firstIndex { $0 > 0 }!
        // what each frame needs to land on A, from the pitch found there
        func want(_ i: Int) -> Double { 12 * log2(440 / track.f0[i]) }
        XCTAssertEqual(12 * log2(fast[first]), want(first), accuracy: 0.01, "0 ms: on the note from the first frame")
        // 100 ms later (20 frames of 5 ms) the slow one is about 63 % of the way
        let part = 12 * log2(slow[first + 20]) / want(first + 20)
        XCTAssertEqual(part, 0.63, accuracy: 0.1)
    }

    // MARK: Speech

    /// Speech-like: gliding pitch, pauses and hiss. Nothing breaks, the length and level stay, the pitch moves
    /// toward the notes.
    func testSpeechLikeSound() {
        var x = voice(seconds: 3) { t in 120 + 40 * sin(2 * .pi * 0.7 * t) }
        var g = SystemRandomNumberGenerator()
        for i in 0..<x.count {
            let t = Double(i) / rate
            if t.truncatingRemainder(dividingBy: 0.6) > 0.45 { x[i] = Float.random(in: -0.02...0.02, using: &g) }
        }
        let key = MusicKey(tonic: 0, minor: false)
        let y = Autotune.process(x, rate: rate, fx: AutotuneFX(key: key))
        XCTAssertEqual(y.count, x.count)
        XCTAssertTrue(y.allSatisfy { $0.isFinite })
        XCTAssertLessThan(offNote(y, key: key).cents, offNote(x, key: key).cents)
        XCTAssertLessThanOrEqual(y.map(abs).max() ?? 0, (x.map(abs).max() ?? 0) * 1.05)
    }

    /// A real spoken sentence (CI makes it with `say`).
    func testRealSpeech() throws {
        guard let dir = ProcessInfo.processInfo.environment["BOMBOCUT_TEST_MEDIA"] else {
            throw XCTSkip("No test media (BOMBOCUT_TEST_MEDIA)")
        }
        let url = URL(fileURLWithPath: dir).appendingPathComponent("speech.wav")
        let f = try AVAudioFile(forReading: url)
        let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length))!
        try f.read(into: buf)
        let x = Array(UnsafeBufferPointer(start: buf.floatChannelData![0], count: Int(buf.frameLength)))
        let t = Date()
        let y = Autotune.process(x, rate: f.processingFormat.sampleRate, fx: AutotuneFX())
        XCTAssertLessThan(Date().timeIntervalSince(t), 10)
        XCTAssertEqual(y.count, x.count)
        XCTAssertTrue(y.allSatisfy { $0.isFinite })
        let key = KeyDetect.key(fromPitch: Autotune.pitch(x, rate: rate)) ?? MusicKey(tonic: 0, minor: false)
        XCTAssertLessThan(offNote(y, key: key).cents, offNote(x, key: key).cents)
    }

    // MARK: Odd input

    func testOddInputDoesNotCrash() {
        for x: [Float] in [[], [0.5], [Float](repeating: 0, count: 10), [Float](repeating: 0, count: 100_000),
                           [Float](repeating: 1, count: 30_000), (0..<5_000).map { Float(sin(Double($0))) }] {
            let y = Autotune.process(x, rate: rate, fx: AutotuneFX())
            XCTAssertEqual(y.count, x.count)
            XCTAssertTrue(y.allSatisfy { $0.isFinite })
        }
        let (l, r) = Autotune.process([0.1, 0.2], [0.3], rate: rate, fx: AutotuneFX())
        XCTAssertEqual(l.count, 2)
        XCTAssertEqual(r.count, 1)
    }

    // MARK: Key

    func testKeyOfMusic() {
        // A minor: Am, Dm, E (with G#), Am
        let chords: [[Double]] = [[57, 60, 64], [62, 65, 69], [64, 68, 71], [57, 60, 64]]
        let r = 16_000.0
        var x: [Float] = []
        for (n, c) in chords.enumerated() {
            for i in 0..<Int(r) {
                let t = Double(i) / r
                var s = 0.0
                for m in c + [c[0] - 12] { s += sin(2 * .pi * 440 * pow(2, (m - 69) / 12) * t) }
                x.append(Float(s * 0.1))
            }
            _ = n
        }
        XCTAssertEqual(KeyDetect.key(ofMusic: x, rate: r), MusicKey(tonic: 9, minor: true))
    }

    func testKeyOfAVoice() {
        // a C major tune that keeps coming home to C, E and G
        let notes = [60.0, 64, 67, 65, 64, 62, 60, 67, 64, 60, 62, 59, 60]
        let x = voice(seconds: Double(notes.count) * 0.3) { t in
            440 * pow(2, (notes[min(notes.count - 1, Int(t / 0.3))] - 69) / 12)
        }
        XCTAssertEqual(KeyDetect.key(fromPitch: Autotune.pitch(x, rate: rate)), MusicKey(tonic: 0, minor: false))
    }

    func testSnapStaysOnTheLastNote() {
        let c = MusicKey(tonic: 0, minor: false)
        XCTAssertEqual(Autotune.snap(61.4, notes: c.notes, last: nil), 62)      // C# isn't in C major: D
        XCTAssertEqual(Autotune.snap(60.4, notes: c.notes, last: nil), 60)
        XCTAssertEqual(Autotune.snap(60.6, notes: c.notes, last: 60), 60)       // still near C: stays
        XCTAssertEqual(Autotune.snap(61.8, notes: c.notes, last: 60), 62)
    }

    func testKeyNames() {
        XCTAssertEqual(MusicKey(tonic: 9, minor: true).title(czech: false), "A minor")
        XCTAssertEqual(MusicKey(tonic: 9, minor: true).title(czech: true), "a moll")
        XCTAssertEqual(MusicKey(tonic: 11, minor: false).title(czech: true), "H dur")
        XCTAssertEqual(MusicKey(tonic: 10, minor: false).title(czech: true), "B dur")
        XCTAssertEqual(MusicKey.all.count, 24)
    }

    // MARK: Settings

    func testSettingsAreKeptAndMakeTheirOwnSound() throws {
        var fx = SpeechFX()
        XCTAssertFalse(fx.renders)
        fx.autotune = AutotuneFX(strength: 0.8, speed: 0.5, key: MusicKey(tonic: 2, minor: true))
        XCTAssertTrue(fx.isActive)
        XCTAssertTrue(fx.renders)
        let back = try JSONDecoder().decode(SpeechFX.self, from: JSONEncoder().encode(fx))
        XCTAssertEqual(back.autotune, fx.autotune)
        // older projects: no autotune
        XCTAssertNil(try JSONDecoder().decode(SpeechFX.self, from: Data(#"{"denoise":0.5}"#.utf8)).autotune)

        let a = SpeechCleanup.key(SpeechSource(file: "x.mov", fx: fx))
        var other = fx
        other.autotune?.key = MusicKey(tonic: 3, minor: true)
        XCTAssertNotEqual(a, SpeechCleanup.key(SpeechSource(file: "x.mov", fx: other)), "another key: another sound")
        for change in [{ (f: inout AutotuneFX) in f.vocoder = 0.5 }, { (f: inout AutotuneFX) in f.robo = 0.5 }] {
            var o = fx
            change(&o.autotune!)
            XCTAssertNotEqual(a, SpeechCleanup.key(SpeechSource(file: "x.mov", fx: o)), "Vocoder / Robo: another sound")
        }
        // a project saved before Vocoder and Robo: they start at 0, the rest stays
        let older = try JSONDecoder().decode(AutotuneFX.self, from: Data(#"{"strength":1,"speed":0.5,"key":{"tonic":2,"minor":true}}"#.utf8))
        XCTAssertEqual(older.vocoder, 0)
        XCTAssertEqual(older.robo, 0)
        XCTAssertEqual(older.key, MusicKey(tonic: 2, minor: true))
        // without autotune the key is the same as before (sounds already made stay)
        var plain = SpeechFX()
        plain.denoise = 1
        var withAT = plain
        withAT.autotune = AutotuneFX()
        XCTAssertNotEqual(SpeechCleanup.key(SpeechSource(file: "x.mov", fx: plain)),
                          SpeechCleanup.key(SpeechSource(file: "x.mov", fx: withAT)))
    }

    func testSpeechApplyKeepsEachOnesAutotune() {
        var src = SpeechFX()
        src.denoise = 1
        var dst = SpeechFX()
        dst.autotune = AutotuneFX(strength: 0.3)
        let out = SpeechFX.voiceCopy(src, onto: dst)
        XCTAssertEqual(out?.denoise, 1)
        XCTAssertEqual(out?.autotune?.strength, 0.3)
        XCTAssertNil(SpeechFX.voiceCopy(nil, onto: nil))
        XCTAssertNotNil(SpeechFX.voiceCopy(nil, onto: dst), "the target's own autotune stays")
    }

    /// The whole way through: a clip's sound made into the cleaned WAV with Autotune.
    func testCleanedSoundWithAutotune() async throws {
        guard let dir = ProcessInfo.processInfo.environment["BOMBOCUT_TEST_MEDIA"] else {
            throw XCTSkip("No test media (BOMBOCUT_TEST_MEDIA)")
        }
        var fx = SpeechFX()
        fx.autotune = AutotuneFX(key: MusicKey(tonic: 0, minor: false))
        let out = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: out) }
        try await SpeechCleanup.render(file: URL(fileURLWithPath: dir).appendingPathComponent("test-blue.mp4"),
                                       fx: fx, to: out) { _ in }
        let f = try AVAudioFile(forReading: out)
        XCTAssertGreaterThan(Double(f.length) / f.processingFormat.sampleRate, 1.5)
    }
}
