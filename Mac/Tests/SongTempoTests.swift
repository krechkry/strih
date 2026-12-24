import XCTest
@testable import Bombocut

@MainActor
final class SongTempoTests: XCTestCase {
    private func song(_ file: String, start: Double, from: Double = 0, long: Double = 30, bpm: Double = 120, first: Double = 0.25, speed: Double = 1) -> AudioItem {
        BeatCache.shared.seed((0..<200).map { first + Double($0) * 60 / bpm }, file: file)
        var a = AudioItem(file: file, name: "Song", sourceDuration: 100, start: start, duration: long)
        (a.inPoint, a.speed, a.said) = (from, speed, .music)
        return a
    }

    /// The grid that is made from music lies on its beats, wherever the music starts and however fast it plays.
    func testGridLiesOnTheMusic() throws {
        for (start, from, speed) in [(0.0, 0.0, 1.0), (3.3, 0, 1), (3.3, 7.1, 1), (2, 5, 1.5)] {
            var p = Project(name: "x")
            let a = song("grid-\(start)-\(from)-\(speed).m4a", start: start, from: from, speed: speed)
            p.audio = [a]
            let s = try XCTUnwrap(p.songTempo())
            XCTAssertEqual(s.bpm, 120 * speed, accuracy: 0.01)
            let t = ProjectTempo.on(s)
            XCTAssertEqual(t.bpm, 120 * speed, accuracy: 0.01)
            p.audio[0].beatsOn = true
            for b in p.audio[0].timelineBeats { XCTAssertEqual(t.nearest(b), b, accuracy: 0.002) }
            // a bar of the grid is a bar of the music
            let bar = start + (0.25 + 4 * 0.5 * 5 - from) / speed
            XCTAssertEqual(t.nearest(bar, note: 1), bar, accuracy: 0.002)
        }
    }

    /// Beats alone don't say where a bar begins. When it is known, the grid begins there.
    func testBarsWhereTheyWereHeard() {
        var a = AudioItem(file: "x.m4a", name: "Song", sourceDuration: 100, start: 3, duration: 30)
        a.inPoint = 1
        let b = (0..<100).map { 0.25 + Double($0) * 0.5 }
        XCTAssertEqual(Project.tempo(of: a, b).first, 4.25, accuracy: 0.001)
        XCTAssertEqual(Project.tempo(of: a, b, bar: 8.77).first, 2.75 + 2, accuracy: 0.001, "the beat at 8.75 begins a bar")
    }

    func testWhichSoundGivesTheTempo() {
        var p = Project(name: "x")
        var a = song("which-a.m4a", start: 0, long: 40), b = song("which-b.m4a", start: 0, long: 10, bpm: 90), voice = song("voiceover-x.m4a", start: 0, long: 60, bpm: 70)
        (a.name, b.name, voice.said) = ("A", "B", .voice)
        p.audio = [voice, b, a]
        XCTAssertEqual(p.songTempo()?.name, "A", "the longest music, never a voice")
        XCTAssertEqual(p.songTempo([b.id])?.name, "B", "the one that is selected")
        p.audio[1].beatsOn = true
        XCTAssertEqual(p.songTempo()?.name, "B", "the one with its marks on")
        p.audio = [voice]
        XCTAssertNil(p.songTempo())
    }

    /// The grid of the project goes before the beats of music, and a song that is moved doesn't catch at itself.
    func testWhatThingsCatchAt() {
        var p = Project(name: "x")
        var a = song("catch.m4a", start: 1, long: 5)
        a.beatsOn = true
        p.audio = [a]
        XCTAssertEqual(p.beatLines(), a.timelineBeats)
        XCTAssertTrue(p.beatLines(but: [a.id]).isEmpty)
        p.tempo = ProjectTempo(bpm: 60)
        XCTAssertEqual(Array(p.beatLines(but: [a.id]).prefix(4)), [0, 1, 2, 3])
        p.tempo?.on = false
        XCTAssertEqual(p.beatLines(), a.timelineBeats)
    }

    func testNumbers() {
        XCTAssertEqual(ProjectTempo.written(120), "120")
        XCTAssertEqual(ProjectTempo.written(92.5), "92.5")
        XCTAssertEqual(ProjectTempo.written(128.254), "128.25")
        let t = ProjectTempo(bpm: 120, note: 16)
        XCTAssertEqual([200.0, 20, 8, 1].map { t.least(px: $0) }, [0, 1, 2, 3])
    }

    func testCommands() async throws {
        var p = Project(name: "x")
        p.clips = [Clip(mediaFile: "a.mov", sourceDuration: 10)]
        p.audio = [song("command.m4a", start: 0)]
        let set = try await EditInput.read([["do": "tempo"]], ProjectDoc(p), why: false)
        try p.apply(XCTUnwrap(set.steps.first).command)
        XCTAssertEqual(p.tempo?.bpm, 120)
        XCTAssertEqual(p.tempo?.offset ?? 0, 0.25, accuracy: 0.001)
        let more = try await EditInput.read([["do": "tempo", "bpm": 90, "first": 1.0, "bar": 3, "marks": 8], ["do": "beats", "sound": p.audio[0].id.uuidString, "marks": 1]], ProjectDoc(p), why: false)
        for x in more.steps { try p.apply(x.command) }
        XCTAssertEqual(p.tempo, ProjectTempo(bpm: 90, offset: 1, beatsPerBar: 3, note: 8))
        XCTAssertEqual(p.audio[0].beatNote, 1)
        XCTAssertEqual(p.audio[0].beatsOn, true)
        let off = try await EditInput.read([["do": "tempo", "on": false], ["do": "beats", "sound": p.audio[0].id.uuidString, "on": false]], ProjectDoc(p), why: false)
        for x in off.steps { try p.apply(x.command) }
        XCTAssertEqual(p.tempo?.on, false)
        XCTAssertNil(p.audio[0].beatsOn)
        do { _ = try await EditInput.read([["do": "tempo", "bpm": 900]], ProjectDoc(p), why: false); XCTFail() } catch {}
    }
}
