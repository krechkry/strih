import XCTest
@testable import Bombocut

/// Beat This! on the device: the spectrogram made like torchaudio's (shared/beatthis/mel_fixture.json, written by
/// bench/beatthis/convert.py), the model's 30 s pieces, the grid fitted to what it heard, and a robo song's map
/// moved onto a heard grid.
final class BeatThisTests: XCTestCase {
    private struct MelFixture: Decodable { var samples: [Float]; var frames: Int; var mel: [[Float]] }

    func testMelSpectrogramMatchesTorchaudio() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("shared/beatthis/mel_fixture.json")
        let fx = try JSONDecoder().decode(MelFixture.self, from: Data(contentsOf: url))
        let m = BeatThis.melSpectrogram(fx.samples)
        XCTAssertEqual(m.count, fx.frames * BeatThis.mels)
        var worst: Float = 0
        for (f, row) in fx.mel.enumerated() {
            for (b, v) in row.enumerated() { worst = max(worst, abs(m[f * BeatThis.mels + b] - v)) }
        }
        XCTAssertLessThan(worst, 0.01, "the model hears the same spectrogram it was trained on")
    }

    func testPiecesCoverTheSongWithOverlap() {
        XCTAssertEqual(BeatThis.pieceStarts(frames: 1000), [-6])
        // 4 minutes: pieces 1 488 frames apart, the last one ending at the end
        let s = BeatThis.pieceStarts(frames: 12_000)
        XCTAssertEqual(s.first, -6)
        XCTAssertEqual(s.last, 12_000 - (BeatThis.chunk - BeatThis.border))
        for (a, b) in zip(s, s.dropFirst()) { XCTAssertLessThanOrEqual(b - a, BeatThis.chunk - 2 * BeatThis.border) }
    }

    func testPeaksAreLocalMaximaAboveHalf() {
        var l = [Float](repeating: -5, count: 40)
        l[10] = 2; l[11] = 1.5; l[20] = -0.5; l[30] = 3; l[31] = 3
        XCTAssertEqual(BeatThis.peaks(l), [10, 30])
    }

    /// Logits with a beat every `bpm` from `phase`, a downbeat on every 4th from `bar`, a few extra and missing.
    private func activations(bpm: Double, phase: Double, barBeat: Int, seconds: Double = 30) -> BeatThis.Activations {
        let n = Int(seconds * BeatThis.fps)
        var beat = [Float](repeating: -6, count: n), down = beat
        var t = phase, k = 0
        while t < seconds {
            let f = Int((t * BeatThis.fps).rounded())
            if f < n, k % 7 != 3 {
                beat[f] = 4
                if f > 0 { beat[f - 1] = 1 }
                if f + 1 < n { beat[f + 1] = 1 }
                if k % 4 == barBeat { down[f] = 3 }
            }
            t += 60 / bpm
            k += 1
        }
        beat[Int(4.13 * BeatThis.fps)] = 2 // a stray hit between beats
        return BeatThis.Activations(beat: beat, downbeat: down)
    }

    func testGridFindsPhaseAndBarLine() throws {
        let a = activations(bpm: 120, phase: 0.31, barBeat: 2)
        let g = try XCTUnwrap(BeatFit.grid(a, bpm: 120, refineTempo: false))
        XCTAssertEqual(g.bpm, 120, accuracy: 0.001)
        // bar line on the 3rd beat: 0.31 + 2 * 0.5
        XCTAssertEqual(g.barLine, 1.31, accuracy: 0.015)
        XCTAssertGreaterThan(g.hits, 0.8)
        XCTAssertGreaterThan(g.barSure, 0.5)
    }

    func testGridMeasuresTempoWhenUnknown() throws {
        let a = activations(bpm: 103, phase: 0.12, barBeat: 0, seconds: 60)
        let g = try XCTUnwrap(BeatFit.grid(a, bpm: nil))
        XCTAssertEqual(g.bpm, 103, accuracy: 0.3)
    }

    func testGridRefinesASlightlyWrongTempo() throws {
        // a whole song at 128.4 BPM, the known tempo 128: after 3 minutes that's 0.6 s apart
        let a = activations(bpm: 128.4, phase: 0.05, barBeat: 0, seconds: 180)
        let g = try XCTUnwrap(BeatFit.grid(a, bpm: 128))
        XCTAssertEqual(g.bpm, 128.4, accuracy: 0.05)
    }

    func testNoBeatsNoGrid() {
        let n = 1500
        XCTAssertNil(BeatFit.grid(.init(beat: .init(repeating: -6, count: n), downbeat: .init(repeating: -6, count: n)), bpm: 120))
    }

    // MARK: A robo song's map on a heard grid

    private func map() -> SongMap {
        SongMap(id: "deezer:1", title: "T", artist: "A", duration: 64, bpm: 120, firstBeat: 0.2, key: 0, minor: false,
                sections: [.init(kind: .intro, startBar: 0, bars: 4), .init(kind: .verse, startBar: 4, bars: 8),
                           .init(kind: .chorus, startBar: 12, bars: 8), .init(kind: .outro, startBar: 20, bars: 11)],
                accents: [], source: "lyrics")
    }

    func testWithGridMovesTheBarLinesAndKeepsTheParts() {
        let m = SongMapSource.withGrid(map(), bpm: 120, barLine: 4.05, sure: true, from: "listen")
        XCTAssertEqual(m.firstBeat, 0.05, accuracy: 1e-9, "the heard bar line nearest the old first one")
        XCTAssertEqual(m.sections.map(\.startBar), [0, 4, 12, 20])
        XCTAssertEqual(m.sections.map(\.kind), [.intro, .verse, .chorus, .outro])
        XCTAssertFalse(m.guesses.grid)
        XCTAssertEqual(m.gridFrom, "listen")
        XCTAssertTrue(m.accents.contains { $0.kind == .hit && $0.bar == 12 })
    }

    func testWithGridNewTempoKeepsPartTimes() {
        // the chorus started at 24.2 s; at 121 BPM that is bar 12 again (24.0 s from 0.2)
        let m = SongMapSource.withGrid(map(), bpm: 121, barLine: 0.2, sure: false, from: "listen")
        let chorus = m.labelledSections.first { $0.kind == .chorus }!
        XCTAssertEqual(chorus.start, 24.2, accuracy: 60 / 121 * 4 / 2)
        XCTAssertTrue(m.guesses.grid, "not sure: still check the beat")
        XCTAssertEqual(m.bars, Int(ceil((64 - 0.2) / (240 / 121.0) - 0.25)))
    }

    func testPreviewPlacedOnlyWithItsPlaceInTheSong() {
        let a = activations(bpm: 120, phase: 0.1, barBeat: 0)
        var heard = RoboAnalysis.Heard(bpm: 120, activations: a)
        XCTAssertEqual(RoboAnalysis.placed(map(), heard: heard), map(), "no ShazamKit place: the lyric grid stays")
        heard.songTime = 30
        let m = RoboAnalysis.placed(map(), heard: heard)
        XCTAssertEqual(m.gridFrom, "preview")
        // bar lines at 30.1 + 2k: the one nearest 0.2 is 0.1
        XCTAssertEqual(m.firstBeat, 0.1, accuracy: 0.015)
    }

    // MARK: The model itself (in the app)

    func testModelHearsAClickTrack() throws {
        guard Bundle.main.url(forResource: "BeatThis", withExtension: nil) != nil else {
            throw XCTSkip("the model is only in the app")
        }
        // 20 s of drums at 120 BPM from 0.25 s: a low kick on 1 and 3, a snare noise on 2 and 4
        let sr = BeatThis.sampleRate
        var x = [Float](repeating: 0, count: Int(20 * sr))
        var rng = SystemRandomNumberGenerator()
        var t = 0.25, k = 0
        while t < 19.5 {
            let s = Int(t * sr)
            for i in 0..<Int(0.12 * sr) where s + i < x.count {
                let e = Float(exp(-Double(i) / (0.03 * sr)))
                if k % 2 == 0 {
                    x[s + i] += 0.8 * e * Float(sin(2 * .pi * 60 * Double(i) / sr))
                } else {
                    x[s + i] += 0.4 * e * Float.random(in: -1...1, using: &rng)
                }
            }
            t += 0.5
            k += 1
        }
        let a = try BeatThis.activations(x)
        XCTAssertEqual(a.frames, 1 + x.count / BeatThis.hop)
        let g = try XCTUnwrap(BeatFit.grid(a, bpm: 120, refineTempo: false))
        let phase = g.barLine.truncatingRemainder(dividingBy: 0.5)
        XCTAssertLessThan(min(abs(phase - 0.25), abs(phase - 0.25 + 0.5), abs(phase - 0.25 - 0.5)), 0.04)
        XCTAssertGreaterThan(g.hits, 0.7)
    }
}
