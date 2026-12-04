import XCTest
@testable import Bombocut

/// Listen: where the music starts in a recording, the loudness of the bars, the big moments, and the robo song's
/// map moved onto the heard song (no microphone in tests: made up sound and beats).
final class ListenTests: XCTestCase {
    private let sr = BeatThis.sampleRate

    /// Quiet room noise for `quiet` seconds, then "music" (louder noise), 10 dB louder again from `loudFrom`.
    private func recording(quiet: Double, seconds: Double, loudFrom: Double? = nil) -> [Float] {
        var g = SystemRandomNumberGenerator()
        return (0..<Int(seconds * sr)).map { i in
            let t = Double(i) / sr
            let amp: Float = t < quiet ? 0.002 : (loudFrom.map { t >= $0 } ?? false ? 0.3 : 0.1)
            return amp * Float.random(in: -1...1, using: &g)
        }
    }

    func testMusicStartAfterTheQuiet() throws {
        let x = recording(quiet: 1.5, seconds: 6)
        XCTAssertEqual(try XCTUnwrap(ListenAnalysis.musicStart(x, sampleRate: sr)), 1.5, accuracy: 0.05)
    }

    func testAlreadyPlayingHasNoStart() {
        XCTAssertNil(ListenAnalysis.musicStart(recording(quiet: 0, seconds: 6), sampleRate: sr))
    }

    func testBigMomentsAreSuddenAndLasting() {
        var bars: [(start: Double, db: Double)] = []
        for i in 0..<16 { bars.append((start: Double(i) * 2, db: i < 8 ? -30.0 : -20.0)) }
        let m = ListenAnalysis.bigMoments(bars)
        XCTAssertEqual(m.map(\.start), [16])
        XCTAssertEqual(m.first?.jump ?? 0, 10, accuracy: 0.01)
        // one loud bar alone is not a moment
        var blip: [(start: Double, db: Double)] = []
        for i in 0..<16 { blip.append((start: Double(i) * 2, db: -30.0)) }
        blip[5].db = -15
        XCTAssertTrue(ListenAnalysis.bigMoments(blip).isEmpty)
    }

    func testBarLoudnessFollowsTheGrid() {
        let x = recording(quiet: 0, seconds: 20, loudFrom: 10.1)
        let bars = ListenAnalysis.barLoudness(x, sampleRate: sr, barLine: 2.1, bpm: 120)
        XCTAssertEqual(bars.first?.start ?? -1, 0.1, accuracy: 1e-9)
        XCTAssertEqual(bars.count, 9)
        XCTAssertEqual(bars[5].db - bars[4].db, 9.5, accuracy: 1)
    }

    /// Beat logits for a recording: beats every 0.5 s from `first`, a bar line on every 4th.
    private func activations(seconds: Double, first: Double, period: Double = 0.5) -> BeatThis.Activations {
        let n = Int(seconds * BeatThis.fps) + 1
        var beat = [Float](repeating: -6, count: n), down = beat
        var t = first, k = 0
        while t < seconds {
            let f = Int((t * BeatThis.fps).rounded())
            if f < n { beat[f] = 4; if k % 4 == 0 { down[f] = 3 } }
            t += period
            k += 1
        }
        return .init(beat: beat, downbeat: down)
    }

    private func map() -> SongMap {
        SongMap(id: "deezer:1", title: "T", artist: "A", duration: 64, bpm: 120, firstBeat: 0.2, key: 0, minor: false,
                sections: [.init(kind: .intro, startBar: 0, bars: 4), .init(kind: .verse, startBar: 4, bars: 8),
                           .init(kind: .chorus, startBar: 12, bars: 8), .init(kind: .outro, startBar: 20, bars: 11)],
                accents: [], source: "lyrics")
    }

    func testListeningFromTheStartPlacesTheGrid() throws {
        // the song starts 1 s into the recording, its bar lines at 0.1 + 2k song time; 10 dB louder from song 30.1 s
        let x = recording(quiet: 1, seconds: 61, loudFrom: 31.1)
        let a = activations(seconds: 61, first: 1.1)
        let (m, r) = try ListenAnalysis.apply(x, sampleRate: sr, to: map(), songTimeAtStart: nil, activations: a)
        XCTAssertEqual(m.firstBeat, 0.1, accuracy: 0.03)
        XCTAssertEqual(m.bpm, 120)
        XCTAssertFalse(m.guesses.grid)
        XCTAssertEqual(m.gridFrom, "listen")
        XCTAssertEqual(m.source, "lyrics+listen")
        XCTAssertEqual(r.heard, 60, accuracy: 0.1)
        XCTAssertFalse(r.placedByShazam)
        XCTAssertEqual(r.bigMoments, 1)
        XCTAssertTrue(m.accents.contains { $0.kind == .hit && $0.bar == 15 }, "the loud bar 15 is a moment to cut on")
        XCTAssertEqual(m.sections.map(\.startBar), [0, 4, 12, 20])
    }

    func testShazamPlaceLetsTheSongStartAnywhere() throws {
        // listening started 40 s into the song (no quiet start needed)
        let x = recording(quiet: 0, seconds: 24)
        let a = activations(seconds: 24, first: 0.1)
        let (m, r) = try ListenAnalysis.apply(x, sampleRate: sr, to: map(), songTimeAtStart: 40, activations: a)
        XCTAssertEqual(m.firstBeat, 0.1, accuracy: 0.03)
        XCTAssertTrue(r.placedByShazam)
    }

    /// A map whose grid was heard in the preview (at song 50 s) at a tempo a bit off (120 instead of 120.15).
    private func previewMap(sure: Bool) -> SongMap {
        var m = SongMapSource.withGrid(map(), bpm: 120, barLine: 50.1, sure: sure, from: "preview", at: 50)
        m.duration = 240
        return m
    }

    func testQuickListenPinsTheTempoAgainstThePreview() throws {
        // the real song runs at 120.15 BPM with a bar line at song 50.1 s; listening 9 s from song 140 s
        let p = 60 / 120.15
        var first = 50.1
        while first < 140 { first += p }
        let x = recording(quiet: 0, seconds: 9)
        let a = activations(seconds: 9, first: first - 140, period: p)
        let (m, r) = try ListenAnalysis.applyQuick(x, sampleRate: sr, to: previewMap(sure: true), songTimeAtStart: 140, activations: a)
        XCTAssertTrue(r.tempoPinned)
        XCTAssertEqual(m.bpm, 120.15, accuracy: 0.02)
        XCTAssertFalse(m.guesses.grid)
        XCTAssertEqual(m.gridFrom, "listen")
        // the grid now lands on the beats both where the preview was and where it was heard
        for t in [50.1, first] {
            let k = ((t - m.firstBeat) / m.beat).rounded()
            XCTAssertEqual(m.firstBeat + k * m.beat, t, accuracy: 0.02)
        }
        // and the bar line stays the preview's (it was sure)
        let bars = (50.1 - m.firstBeat) / m.bar
        XCTAssertEqual(bars, bars.rounded(), accuracy: 0.02)
    }

    func testQuickListenFromTheStartWithoutShazam() throws {
        // no preview grid: the song starts 1 s into the recording, bar lines at 0.1 + 2k song time
        let x = recording(quiet: 1, seconds: 10)
        let a = activations(seconds: 10, first: 1.1)
        let (m, r) = try ListenAnalysis.applyQuick(x, sampleRate: sr, to: map(), songTimeAtStart: nil, activations: a)
        XCTAssertEqual(m.firstBeat, 0.1, accuracy: 0.03)
        XCTAssertEqual(m.bpm, 120)
        XCTAssertFalse(r.tempoPinned)
        XCTAssertFalse(r.placedByShazam)
        XCTAssertEqual(r.heard, 9, accuracy: 0.1)
        XCTAssertEqual(m.gridAt ?? 0, 4.5, accuracy: 0.1)
        XCTAssertEqual(m.source, "lyrics", "a few seconds don't check the parts")
    }

    func testQuickListenTooCloseToThePreviewKeepsTheTempo() throws {
        // heard 5 s after the preview's place: too close to pin anything, the tempo stays
        let x = recording(quiet: 0, seconds: 9)
        let a = activations(seconds: 9, first: 0.1)
        let (m, r) = try ListenAnalysis.applyQuick(x, sampleRate: sr, to: previewMap(sure: true), songTimeAtStart: 54, activations: a)
        XCTAssertFalse(r.tempoPinned)
        XCTAssertEqual(m.bpm, 120)
        XCTAssertThrowsError(try ListenAnalysis.applyQuick(recording(quiet: 1, seconds: 5), sampleRate: sr, to: map(),
                                                           songTimeAtStart: nil, activations: activations(seconds: 5, first: 1.1))) {
            XCTAssertEqual($0 as? ListenAnalysis.Failure, .tooShort)
        }
    }

    func testQuickListenMeasuresAnUnknownTempo() throws {
        // no BPM from Deezer (iTunes never has one): the tempo comes from the 9 s heard, the song from the start
        var m0 = map()
        m0.guesses.tempo = true
        m0.bpm = 120
        let x = recording(quiet: 1, seconds: 10)
        let a = activations(seconds: 10, first: 1.1, period: 60 / 123.0)
        let (m, _) = try ListenAnalysis.applyQuick(x, sampleRate: sr, to: m0, songTimeAtStart: nil, activations: a)
        XCTAssertEqual(m.bpm, 123)
        XCTAssertFalse(m.guesses.tempo)
    }

    func testNotEnoughToHear() {
        let x = recording(quiet: 1, seconds: 10)
        XCTAssertThrowsError(try ListenAnalysis.apply(x, sampleRate: sr, to: map(), songTimeAtStart: nil,
                                                      activations: activations(seconds: 10, first: 1.1))) {
            XCTAssertEqual($0 as? ListenAnalysis.Failure, .tooShort)
        }
        let playing = recording(quiet: 0, seconds: 30)
        XCTAssertThrowsError(try ListenAnalysis.apply(playing, sampleRate: sr, to: map(), songTimeAtStart: nil,
                                                      activations: activations(seconds: 30, first: 0.1))) {
            XCTAssertEqual($0 as? ListenAnalysis.Failure, .noStart)
        }
        let silent = BeatThis.Activations(beat: .init(repeating: -6, count: 1500), downbeat: .init(repeating: -6, count: 1500))
        XCTAssertThrowsError(try ListenAnalysis.apply(recording(quiet: 1, seconds: 30), sampleRate: sr, to: map(),
                                                      songTimeAtStart: nil, activations: silent)) {
            XCTAssertEqual($0 as? ListenAnalysis.Failure, .noBeat)
        }
    }
}

/// ShazamKit's part that runs without the internet: is it the same song, and the 16 kHz buffer it needs.
final class RoboShazamTests: XCTestCase {
    func testSameSongIgnoresCaseAccentsAndFeat() {
        XCTAssertTrue(RoboShazam.same(("Blinding Lights", "The Weeknd"), ("blinding lights", "The Weeknd")))
        XCTAssertTrue(RoboShazam.same(("Levitating (feat. DaBaby)", "Dua Lipa"), ("Levitating", "Dua Lipa")))
        XCTAssertTrue(RoboShazam.same(("Déjà Vu", "Olivia Rodrigo"), ("Deja Vu", "Olivia Rodrigo")))
        XCTAssertTrue(RoboShazam.same(("Get Lucky", "Daft Punk feat. Pharrell Williams"), ("Get Lucky", "Daft Punk")))
        XCTAssertFalse(RoboShazam.same(("Happy", "Pharrell Williams"), ("Levels", "Avicii")))
        XCTAssertFalse(RoboShazam.same(("", ""), ("Levels", "Avicii")))
    }

    func testBufferIs16kMono() throws {
        let x = [Float](repeating: 0.1, count: 22_050)
        let b = try XCTUnwrap(RoboShazam.buffer(x[...], sampleRate: 22_050))
        XCTAssertEqual(b.format.sampleRate, 16_000)
        XCTAssertEqual(b.format.channelCount, 1)
        XCTAssertEqual(Double(b.frameLength), 16_000, accuracy: 200)
    }
}
