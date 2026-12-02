import AVFoundation
import XCTest
@testable import Bombocut

/// Robo songs: the song map (tempo, bar lines, parts from the lyric timing or estimated), the robo track made
/// from it (the same map always sounds the same), tap to sync, and Deezer's, iTunes's and LRCLIB's answers read
/// from saved copies (no network in tests).
final class RoboSongTests: XCTestCase {
    /// A made up 70 s song at 120 BPM (a bar is 2 s): intro, verse, chorus, verse, chorus, 16 s without singing,
    /// chorus, outro. Words are placeholders; only whether they repeat matters.
    private let lrc = """
    [00:08.00] line a
    [00:10.00] line b
    [00:12.00] line c
    [00:14.00] line d
    [00:16.00] Hook X!
    [00:18.00] hook y
    [00:20.00] hook x
    [00:22.00] hook z
    [00:24.00] line e
    [00:26.00] line f
    [00:28.00] line g
    [00:30.00] line h
    [00:32.00] hook x
    [00:34.00] hook y
    [00:36.00] hook x
    [00:38.00] hook z
    [00:40.00]
    [00:56.00] hook x
    [00:58.00] hook y
    [01:00.00] hook x
    [01:02.00] hook z
    """

    private func map(_ id: String = "deezer:3135556", bpm: Double = 120, duration: Double = 70) -> SongMap {
        SongMapSource.map(id: id, title: "Test Song", artist: "Test Artist", duration: duration, bpm: bpm,
                          tempoGuessed: false, key: (9, true), lyrics: .lines(LyricTiming.lines(lrc)))
    }

    // MARK: The parts from the lyric timing

    func testLyricLinesKeepOnlyTimesAndFingerprints() {
        let l = LyricTiming.lines(lrc)
        XCTAssertEqual(l.count, 21)
        XCTAssertEqual(l[0].time, 8)
        XCTAssertEqual(l[16].time, 40)
        XCTAssertEqual(l[16].fingerprint, 0, "an empty line is a pause")
        XCTAssertEqual(l[4].fingerprint, l[6].fingerprint, "case and punctuation don't matter")
        XCTAssertNotEqual(l[0].fingerprint, l[1].fingerprint)
        XCTAssertEqual(LyricTiming.lines("[01:02.50][02:10.00] twice").map(\.time), [62.5, 130])
    }

    func testStructureFromLyrics() {
        let m = map()
        XCTAssertEqual(m.source, "lyrics")
        XCTAssertFalse(m.guesses.structure)
        XCTAssertEqual(m.firstBeat, 0, accuracy: 0.01)
        let got = m.sections.map { "\($0.kind.rawValue) \($0.startBar)+\($0.bars)" }
        XCTAssertEqual(got, ["intro 0+4", "verse 4+4", "chorus 8+4", "verse 12+4", "chorus 16+4", "drop 20+8",
                             "chorus 28+4", "outro 32+3"])
        // the parts follow each other without holes
        for (a, b) in zip(m.sections, m.sections.dropFirst()) { XCTAssertEqual(a.startBar + a.bars, b.startBar) }
    }

    func testBarLinesFollowTheSinging() {
        // everything sung 0.3 s later: the bar lines move with it
        let late = LyricTiming.lines(lrc).map { LyricTiming.Line(time: $0.time + 0.3, fingerprint: $0.fingerprint) }
        let s = SongStructure.fromLyrics(late, duration: 70, bpm: 120)
        XCTAssertEqual(s?.firstBeat ?? -1, 0.3, accuracy: 0.01)
        XCTAssertEqual(s?.sections.first?.kind, .intro)
    }

    func testAccents() {
        let a = map().accents
        XCTAssertTrue(a.contains { $0.kind == .drop && $0.bar == 20 && $0.strength == 1 })
        XCTAssertTrue(a.contains { $0.kind == .stop && $0.bar == 19.5 })
        XCTAssertTrue(a.contains { $0.kind == .hit && $0.bar == 8 })
    }

    func testEstimatedStructureWithoutLyrics() {
        let m = SongMapSource.map(id: "x", title: "T", artist: "A", duration: 200, bpm: 120, tempoGuessed: false,
                                  key: nil, lyrics: .none)
        XCTAssertTrue(m.guesses.structure)
        XCTAssertTrue(m.guesses.key)
        XCTAssertEqual(m.source, "estimate")
        XCTAssertEqual(m.sections.first?.kind, .intro)
        XCTAssertEqual(m.sections.last?.kind, .outro)
        XCTAssertTrue(m.sections.contains { $0.kind == .chorus })
        XCTAssertEqual(m.bars, 100)
        for (a, b) in zip(m.sections, m.sections.dropFirst()) { XCTAssertEqual(a.startBar + a.bars, b.startBar) }
        let inst = SongStructure.estimate(duration: 200, bpm: 128, instrumental: true)
        XCTAssertTrue(inst.contains { $0.kind == .drop })
    }

    func testLabelledSections() {
        let l = map().labelledSections
        XCTAssertEqual(l[2].kind, .chorus)
        XCTAssertEqual(l[2].number, 1)
        XCTAssertEqual(l[2].start, 16, accuracy: 1e-9)
        XCTAssertEqual(l[6].number, 3)
        XCTAssertEqual(l.last?.end ?? 0, 70, accuracy: 1e-9)
    }

    func testBeatTimesCoverTheWholeSong() {
        var m = map()
        m.firstBeat = 1.2
        let b = m.beatTimes
        XCTAssertEqual(b.first ?? -1, 0.2, accuracy: 1e-9, "the pickup beats before the first bar count too")
        XCTAssertEqual(b.last ?? 0, 69.7, accuracy: 1e-6)
        XCTAssertEqual(b[1] - b[0], 0.5, accuracy: 1e-9)
    }

    // MARK: The robo track

    func testSameMapSameRoboTrack() {
        let a = RoboSynth.render(map())
        XCTAssertEqual(a, RoboSynth.render(map()), "the same song must always sound the same")
    }

    func testOtherSongOtherTrack() {
        XCTAssertNotEqual(RoboSynth.tune(map(), .chorus), RoboSynth.tune(map("deezer:916424"), .chorus))
        XCTAssertNotEqual(RoboSynth.render(map()), RoboSynth.render(map("deezer:916424")))
    }

    func testSeedIsStable() {
        // FNV-1a: fixed for ever (Swift's own hash changes every launch)
        XCTAssertEqual(RoboRandom.seed(""), 0xCBF2_9CE4_8422_2325)
        XCTAssertEqual(RoboRandom.seed("a"), 0xAF63_DC4C_8601_EC8C)
    }

    func testWholeSongLengthAndLevels() {
        let m = map(duration: 70)
        let x = RoboSynth.render(m)
        XCTAssertEqual(Double(x.count) / RoboSynth.sampleRate, 70, accuracy: 0.1)
        XCTAssertEqual(Double(x.map(abs).max() ?? 0), 0.89, accuracy: 0.01)
        XCTAssertFalse(x.contains { !$0.isFinite })
        // the drop is louder than the intro
        func rms(_ from: Double, _ to: Double) -> Double {
            let s = x[Int(from * RoboSynth.sampleRate)..<Int(to * RoboSynth.sampleRate)]
            return sqrt(s.reduce(0) { $0 + Double($1 * $1) } / Double(s.count))
        }
        XCTAssertGreaterThan(rms(42, 54), rms(1, 7) * 1.5)
    }

    /// The robo track's own beat is found at the map's tempo (the drums sit on the grid).
    func testRoboTrackHasItsTempo() {
        let x = RoboSynth.render(map(bpm: 123))
        guard let found = BeatDetector.tempo(x) else { return XCTFail("no tempo found") }
        XCTAssertEqual(RoboTempo.reconcile(deezer: 123, measured: found).bpm, 123, accuracy: 1)
    }

    func testWritesAnM4A() throws {
        let m = SongMapSource.map(id: "t", title: "T", artist: "A", duration: 8, bpm: 160, tempoGuessed: false,
                                  key: (0, false), lyrics: .none)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("robo-test-\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        try RoboSynth.write(m, to: url)
        let file = try AVAudioFile(forReading: url)
        XCTAssertEqual(Double(file.length) / file.fileFormat.sampleRate, 8, accuracy: 0.15)
    }

    func testFileNameFollowsTheMap() {
        let a = map()
        var b = a
        b.firstBeat += 0.05
        XCTAssertEqual(EditorModel.roboFileName(a), EditorModel.roboFileName(map()))
        XCTAssertNotEqual(EditorModel.roboFileName(a), EditorModel.roboFileName(b))
        XCTAssertTrue(EditorModel.roboFileName(a).hasPrefix("robo2-deezer-3135556-"))
    }

    // MARK: Tap to sync

    func testTapSyncFindsTheBeat() {
        var m = map()
        m.firstBeat = 0.1
        // the real beat is at 0.32 + every 0.5 s; human taps wobble a little
        let wobble = [0.012, -0.018, 0.004, 0.02, -0.01, -0.006, 0.015, -0.012]
        let taps = wobble.enumerated().map { 3.32 + Double($0.offset) * 0.5 + $0.element }
        XCTAssertEqual(TapSync.firstBeat(taps: taps, map: m) ?? -1, 0.32, accuracy: 0.02)
    }

    func testTapSyncEveryOtherBeat() {
        var m = map()
        // the bar line was guessed at 2.2 s; the taps (every other beat) say the beat is at .27, nearest: 2.27
        m.firstBeat = 2.2
        let taps = (0..<6).map { 10.27 + Double($0) * 1.0 }
        XCTAssertEqual(TapSync.firstBeat(taps: taps, map: m) ?? -1, 2.27, accuracy: 0.01)
    }

    func testTapSyncNeedsASteadyBeat() {
        XCTAssertNil(TapSync.firstBeat(taps: [1, 2, 3], map: map()))
        XCTAssertNil(TapSync.firstBeat(taps: [1, 1.37, 1.74, 2.11, 2.48], map: map()), "0.37 s is no beat at 120 BPM")
    }

    // MARK: Where to start the real song

    func testSongStartHint() {
        var a = AudioItem(file: "r.m4a", name: "R", sourceDuration: 70, start: 0, duration: 20)
        a.robo = map()
        a.inPoint = 47
        XCTAssertEqual(a.roboSongStartAtVideoStart, 47)
        XCTAssertTrue(RoboText.startHint(a)?.contains("0:47") == true)
        a.inPoint = 0
        a.start = 3
        XCTAssertEqual(a.roboSongStartAtVideoStart, -3)
        XCTAssertTrue(RoboText.startHint(a)?.contains("0:03") == true)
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

    func testDeezerWinsWhenTheyAgree() {
        // Deezer measured the whole song (Blinding Lights: Deezer 170.84, a 30 s preview 171.7)
        XCTAssertEqual(RoboTempo.reconcile(deezer: 170.84, measured: 171.68).bpm, 171)
        // Happy: the preview read at 2/3 of the tempo still counts as agreeing
        XCTAssertEqual(RoboTempo.reconcile(deezer: 160.25, measured: 106.2).bpm, 160)
        XCTAssertFalse(RoboTempo.reconcile(deezer: 160.25, measured: 106.2).estimated)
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

    func testKeyOfChords() {
        let sr = BeatDetector.sampleRate
        // A minor: A C E, D F A, E G# B, A C E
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
        XCTAssertEqual(KeyDetector.key(chroma: KeyDetector.major)?.root, 0)
        XCTAssertEqual(KeyDetector.key(chroma: KeyDetector.major)?.minor, false)
        XCTAssertNil(KeyDetector.key(chroma: [Double](repeating: 0, count: 12)))
    }

    // MARK: Saved answers (no network)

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
        XCTAssertEqual(hits[0].album, "Discovery")
        XCTAssertEqual(hits[0].duration, 224)
        XCTAssertNotNil(hits[0].cover)
        XCTAssertNil(hits[0].bpm, "search answers have no BPM")
        XCTAssertNil(hits[1].cover, "only https links")
    }

    func testDeezerTrack() {
        let t = SongParse.deezerTrackDetail(Data(deezerTrack.utf8))
        XCTAssertEqual(t?.bpm, 123.4)
        XCTAssertEqual(t?.serviceID, "3135556")
    }

    func testLrclibOffMeansNoPartsFromLyrics() async {
        // LRCLIB stays off until its data licence is clear: nothing is asked, the parts are a usual layout
        XCTAssertFalse(SongMapSource.lrclibOn)
        let hit = SongHit(source: .deezer, serviceID: "3135556", title: "Harder, Better, Faster, Stronger", artist: "Daft Punk",
                          album: "Discovery", duration: 224, cover: nil, bpm: 123)
        let lyrics = await SongSearch.lyricTiming(hit)
        XCTAssertEqual(lyrics, .none)
        let m = SongMapSource.map(id: hit.id, title: hit.title, artist: hit.artist, duration: 224, bpm: 123,
                                  tempoGuessed: false, key: nil, lyrics: lyrics)
        XCTAssertEqual(m.source, "estimate")
        XCTAssertFalse(m.sections.isEmpty)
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
        {"resultCount":2,"results":[{"wrapperType":"track","kind":"song","trackId":1440833098,"artistName":"Daft Punk","collectionName":"Homework","trackName":"Around the World","previewUrl":"https://audio-ssl.itunes.apple.com/x.m4a","artworkUrl100":"https://is1-ssl.mzstatic.com/image/thumb/x/100x100bb.jpg","trackTimeMillis":429533},
        {"wrapperType":"track","kind":"music-video","trackId":5,"trackName":"Video"}]}
        """#
        let hits = SongParse.itunesSearch(Data(json.utf8))
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits[0].id, "itunes:1440833098")
        XCTAssertEqual(hits[0].album, "Homework")
        XCTAssertEqual(hits[0].duration, 429.533, accuracy: 0.001)
        XCTAssertEqual(hits[0].cover?.lastPathComponent, "250x250bb.jpg")
    }

    func testLrclibGet() throws {
        let one = try JSONSerialization.data(withJSONObject: [
            "id": 1, "trackName": "T", "artistName": "A", "duration": 70, "instrumental": false,
            "plainLyrics": "line a", "syncedLyrics": lrc,
        ])
        guard case .lines(let l) = LyricTiming.parse(one, duration: 70) else { return XCTFail("no lines") }
        XCTAssertEqual(l.count, 21)
    }

    func testLrclibSearchPicksTheRightLength() throws {
        let list = try JSONSerialization.data(withJSONObject: [
            ["id": 1, "duration": 200, "instrumental": false, "syncedLyrics": "[00:01.00] wrong\n[00:02.00] song\n[00:03.00] a\n[00:04.00] b"],
            ["id": 2, "duration": 71, "instrumental": false, "syncedLyrics": lrc],
        ])
        guard case .lines(let l) = LyricTiming.parse(list, duration: 70) else { return XCTFail("no lines") }
        XCTAssertEqual(l.first?.time, 8)
    }

    func testLrclibInstrumentalAndMissing() throws {
        let inst = try JSONSerialization.data(withJSONObject: ["id": 3, "duration": 70, "instrumental": true])
        XCTAssertEqual(LyricTiming.parse(inst, duration: 70), .instrumental)
        let notFound = Data(#"{"code":404,"name":"TrackNotFound","message":"Failed to find specified track"}"#.utf8)
        XCTAssertEqual(LyricTiming.parse(notFound, duration: 70), .none)
    }

    func testOnlySongInfoGoesOut() {
        let u = SongSearch.deezerSearchURL("daft punk & friends")
        XCTAssertEqual(u?.host, "api.deezer.com")
        XCTAssertEqual(URLComponents(url: u!, resolvingAgainstBaseURL: false)?.queryItems?.first?.value, "daft punk & friends")
        XCTAssertEqual(SongSearch.itunesSearchURL("x")?.host, "itunes.apple.com")
        let l = SongMapSource.lrclibGetURL(title: "T", artist: "A", album: "B", duration: 224.4)
        XCTAssertEqual(l?.host, "lrclib.net")
        XCTAssertEqual(Set(URLComponents(url: l!, resolvingAgainstBaseURL: false)?.queryItems?.map(\.name) ?? []),
                       ["track_name", "artist_name", "album_name", "duration"])
    }

    // MARK: Project

    func testRoboItemSurvivesSaving() throws {
        var a = AudioItem(file: "robo2-x.m4a", name: "Robo", sourceDuration: 70, start: 0, duration: 30)
        a.robo = map()
        let back = try JSONDecoder().decode(AudioItem.self, from: JSONEncoder().encode(a))
        XCTAssertEqual(back.robo, map())
        XCTAssertTrue(back.isRobo)
        let plain = AudioItem(file: "a.m4a", name: "A", sourceDuration: 3, start: 0, duration: 3)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(plain), as: UTF8.self).contains("robo"))
    }
}
