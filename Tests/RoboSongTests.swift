import AVFoundation
import XCTest
@testable import Bombocut

/// Robo songs (phase 1): the same song always makes the same robo track, the tempo from Deezer and the preview
/// put together (double and half fixed), the key, and Deezer's and iTunes's answers read from saved copies
/// (no network in tests).
final class RoboSongTests: XCTestCase {
    private let song = RoboSong(id: "deezer:3135556", title: "Test Song", artist: "Test Artist",
                                bpm: 123, key: 9, minor: true)

    // MARK: Deterministic

    func testSameSongSameRoboTrack() {
        let a = RoboSynth.render(RoboSynth.plan(song))
        let b = RoboSynth.render(RoboSynth.plan(song))
        XCTAssertEqual(a.count, b.count)
        XCTAssertEqual(a, b, "the same song must always sound the same")
    }

    func testOtherSongOtherTrack() {
        var other = song
        other.id = "deezer:916424"
        XCTAssertNotEqual(RoboSynth.plan(song).lead, RoboSynth.plan(other).lead)
        XCTAssertNotEqual(RoboSynth.render(RoboSynth.plan(song)), RoboSynth.render(RoboSynth.plan(other)))
    }

    func testSeedIsStable() {
        // FNV-1a: fixed for ever (Swift's own hash changes every launch)
        XCTAssertEqual(RoboRandom.seed(""), 0xCBF2_9CE4_8422_2325)
        XCTAssertEqual(RoboRandom.seed("a"), 0xAF63_DC4C_8601_EC8C)
    }

    func testLoopIsAboutThirtySecondsInWholePhrases() {
        for bpm in [70.0, 95, 123, 128, 174] {
            var s = song
            s.bpm = bpm
            let p = RoboSynth.plan(s)
            XCTAssertEqual(p.bars % 4, 0)
            XCTAssertEqual(p.parts.count, p.bars)
            XCTAssertEqual(p.length, 30, accuracy: 240 / bpm * 2 + 0.01, "\(bpm) BPM")
            XCTAssertEqual(p.parts.last, .outro)
            XCTAssertTrue(p.parts.contains(.drop))
            let beats = RoboSynth.beats(p)
            XCTAssertEqual(beats.count, p.bars * 4)
            XCTAssertEqual(beats[1] - beats[0], 60 / bpm, accuracy: 1e-9)
        }
    }

    func testRenderLevelsAndLength() {
        let p = RoboSynth.plan(song)
        let x = RoboSynth.render(p)
        XCTAssertEqual(Double(x.count) / RoboSynth.sampleRate, p.length, accuracy: 0.1)
        let peak = x.map(abs).max() ?? 0
        XCTAssertEqual(Double(peak), 0.89, accuracy: 0.01)
        XCTAssertFalse(x.contains { !$0.isFinite })
    }

    /// The robo track's own beat is found where it was made (the drums sit on the grid).
    func testRoboTrackHasItsTempo() {
        let p = RoboSynth.plan(song)
        let x = RoboSynth.render(p)
        // down to the beat detector's rate (every other sample is close enough for the drums)
        let ratio = RoboSynth.sampleRate / BeatDetector.sampleRate
        let down = stride(from: 0.0, to: Double(x.count - 1), by: ratio).map { x[Int($0)] }
        guard let found = BeatDetector.tempo(down) else { return XCTFail("no tempo found") }
        let fixed = RoboTempo.reconcile(deezer: song.bpm, measured: found)
        XCTAssertEqual(fixed.bpm, song.bpm, accuracy: 1)
    }

    func testWritesAnM4A() throws {
        var s = song
        s.bpm = 160
        var p = RoboSynth.plan(s, seconds: 6)
        p.bars = 4
        p.parts = [.intro, .verse, .drop, .outro]
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("robo-test-\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        try RoboSynth.write(p, to: url)
        let file = try AVAudioFile(forReading: url)
        XCTAssertEqual(Double(file.length) / file.fileFormat.sampleRate, p.length, accuracy: 0.15)
    }

    // MARK: Tempo: Deezer plus the preview

    func testHalfTempoFixed() {
        XCTAssertEqual(RoboTempo.reconcile(deezer: 128, measured: 64.1).bpm, 128)
        XCTAssertFalse(RoboTempo.reconcile(deezer: 128, measured: 64.1).estimated)
    }

    func testDoubleTempoFixed() {
        XCTAssertEqual(RoboTempo.reconcile(deezer: 85, measured: 170.2).bpm, 85)
    }

    func testThirdOffFixed() {
        XCTAssertEqual(RoboTempo.reconcile(deezer: 140, measured: 93.4).bpm, 140)
    }

    func testMeasuredIsMoreExact() {
        // Deezer a bit off, the analysis says 124
        XCTAssertEqual(RoboTempo.reconcile(deezer: 123.2, measured: 124.1).bpm, 124)
    }

    func testDeezerZeroUsesAnalysisInAUsualRange() {
        XCTAssertEqual(RoboTempo.reconcile(deezer: 0, measured: 62).bpm, 124)
        XCTAssertEqual(RoboTempo.reconcile(deezer: nil, measured: 196).bpm, 98)
        XCTAssertFalse(RoboTempo.reconcile(deezer: 0, measured: 62).estimated)
    }

    func testDisagreementKeepsDeezerAsAGuess() {
        let r = RoboTempo.reconcile(deezer: 128, measured: 101)
        XCTAssertEqual(r.bpm, 128)
        XCTAssertTrue(r.estimated)
    }

    func testNothingKnown() {
        let r = RoboTempo.reconcile(deezer: 0, measured: nil)
        XCTAssertEqual(r.bpm, 120)
        XCTAssertTrue(r.estimated)
    }

    func testTidy() {
        XCTAssertEqual(RoboTempo.tidy(127.8), 128)
        XCTAssertEqual(RoboTempo.tidy(127.5), 127.5)
    }

    // MARK: Key

    func testKeyOfAChord() {
        let sr = BeatDetector.sampleRate
        // A minor, then its friends: A C E, D F A, E G# B (a minor key's usual chords)
        let chords: [[Double]] = [[57, 60, 64], [62, 65, 69], [64, 68, 71], [57, 60, 64]]
        var x: [Float] = []
        for c in chords {
            for i in 0..<Int(sr * 1.5) {
                let t = Double(i) / sr
                x.append(Float(c.reduce(0) { $0 + sin(2 * .pi * 440 * pow(2, ($1 - 69) / 12) * t) } / 3))
            }
        }
        let k = KeyDetector.key(x)
        XCTAssertEqual(k?.root, 9)
        XCTAssertEqual(k?.minor, true)
    }

    func testKeyFromChroma() {
        // the C major profile itself is C major
        XCTAssertEqual(KeyDetector.key(chroma: KeyDetector.major)?.root, 0)
        XCTAssertEqual(KeyDetector.key(chroma: KeyDetector.major)?.minor, false)
        XCTAssertNil(KeyDetector.key(chroma: [Double](repeating: 0, count: 12)))
    }

    // MARK: Deezer and iTunes answers (saved, no network)

    private let deezerSearch = #"""
    {"data":[{"id":3135556,"readable":true,"title":"Harder, Better, Faster, Stronger","title_short":"Harder, Better, Faster, Stronger","duration":224,"rank":863624,"explicit_lyrics":false,"preview":"https://cdnt-preview.dzcdn.net/api/1/1/a/b/c/0/abc.mp3?hdnea=exp=1","artist":{"id":27,"name":"Daft Punk","type":"artist"},"album":{"id":302127,"title":"Discovery","cover":"https://api.deezer.com/album/302127/image","cover_medium":"https://cdn-images.dzcdn.net/images/cover/x/250x250-000000-80-0-0.jpg","type":"album"},"type":"track"},
    {"id":1,"readable":false,"title":"Not playable","duration":100,"artist":{"name":"X"},"album":{},"type":"track"},
    {"id":27,"name":"Daft Punk","type":"artist"},
    {"id":916424,"readable":true,"title":"One More Time","duration":320,"preview":"","artist":{"name":"Daft Punk"},"album":{"cover_medium":"http://insecure.example/x.jpg"},"type":"track"}],
    "total":3,"next":"https://api.deezer.com/search?q=daft&index=25"}
    """#

    private let deezerTrack = #"""
    {"id":3135556,"readable":true,"title":"Harder, Better, Faster, Stronger","isrc":"GBDUW0000059","duration":224,"track_position":4,"rank":863624,"release_date":"2001-03-07","explicit_lyrics":false,"preview":"https://cdnt-preview.dzcdn.net/api/1/1/a/b/c/0/abc.mp3?hdnea=exp=2","bpm":123.4,"gain":-12.4,"artist":{"id":27,"name":"Daft Punk"},"album":{"id":302127,"title":"Discovery","cover_medium":"https://cdn-images.dzcdn.net/images/cover/x/250x250.jpg"},"type":"track"}
    """#

    func testDeezerSearch() {
        let hits = SongParse.deezerSearch(Data(deezerSearch.utf8))
        XCTAssertEqual(hits.count, 2, "the unplayable song and the artist are left out")
        XCTAssertEqual(hits[0].id, "deezer:3135556")
        XCTAssertEqual(hits[0].title, "Harder, Better, Faster, Stronger")
        XCTAssertEqual(hits[0].artist, "Daft Punk")
        XCTAssertEqual(hits[0].duration, 224)
        XCTAssertEqual(hits[0].preview?.host, "cdnt-preview.dzcdn.net")
        XCTAssertNotNil(hits[0].cover)
        XCTAssertNil(hits[0].bpm, "search answers have no BPM")
        XCTAssertNil(hits[1].preview, "empty preview")
        XCTAssertNil(hits[1].cover, "only https links")
    }

    func testDeezerTrack() {
        let t = SongParse.deezerTrackDetail(Data(deezerTrack.utf8))
        XCTAssertEqual(t?.bpm, 123.4)
        XCTAssertEqual(t?.serviceID, "3135556")
        XCTAssertNotNil(t?.preview)
    }

    func testDeezerZeroBPMIsUnknown() {
        let zero = deezerTrack.replacingOccurrences(of: #""bpm":123.4"#, with: #""bpm":0"#)
        XCTAssertNil(SongParse.deezerTrackDetail(Data(zero.utf8))?.bpm)
    }

    func testDeezerErrors() {
        let error = #"{"error":{"type":"DataException","message":"no data","code":800}}"#
        XCTAssertNil(SongParse.deezerTrackDetail(Data(error.utf8)))
        XCTAssertTrue(SongParse.deezerSearch(Data(error.utf8)).isEmpty)
        XCTAssertTrue(SongParse.deezerSearch(Data("not json".utf8)).isEmpty)
    }

    func testItunesSearch() {
        let json = #"""
        {"resultCount":2,"results":[{"wrapperType":"track","kind":"song","trackId":1440833098,"artistName":"Daft Punk","trackName":"Around the World","previewUrl":"https://audio-ssl.itunes.apple.com/x.m4a","artworkUrl100":"https://is1-ssl.mzstatic.com/image/thumb/x/100x100bb.jpg","trackTimeMillis":429533},
        {"wrapperType":"track","kind":"music-video","trackId":5,"trackName":"Video"}]}
        """#
        let hits = SongParse.itunesSearch(Data(json.utf8))
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits[0].id, "itunes:1440833098")
        XCTAssertEqual(hits[0].duration, 429.533, accuracy: 0.001)
        XCTAssertEqual(hits[0].cover?.lastPathComponent, "250x250bb.jpg")
    }

    func testOnlySearchTextGoesOut() {
        let u = SongSearch.deezerSearchURL("daft punk & friends")
        XCTAssertEqual(u?.host, "api.deezer.com")
        XCTAssertEqual(URLComponents(url: u!, resolvingAgainstBaseURL: false)?.queryItems?.first?.value, "daft punk & friends")
        XCTAssertEqual(SongSearch.itunesSearchURL("x")?.host, "itunes.apple.com")
    }

    // MARK: Project

    func testRoboItemSurvivesSaving() throws {
        var a = AudioItem(file: "robo1-x.m4a", name: "Robo", sourceDuration: 30, start: 0, duration: 30)
        a.robo = song
        let back = try JSONDecoder().decode(AudioItem.self, from: JSONEncoder().encode(a))
        XCTAssertEqual(back.robo, song)
        XCTAssertTrue(back.isRobo)
        let plain = AudioItem(file: "a.m4a", name: "A", sourceDuration: 3, start: 0, duration: 3)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(plain), as: UTF8.self).contains("robo"))
    }
}
