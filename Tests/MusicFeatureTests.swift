import XCTest
@testable import Bombocut

/// Music (robo songs) is off for 1.4 (Krystof 2026-12-03): one switch, nothing of it reaches the network or the
/// microphone, and an older project with a robo song still opens, without it. The robo logic keeps its own tests.
final class MusicFeatureTests: XCTestCase {
    private func roboMap() -> SongMap {
        SongMapSource.map(id: "deezer:1", title: "Song", artist: "Artist", duration: 60, bpm: 120,
                          tempoGuessed: false, key: (0, false), lyrics: .none)
    }

    func testMusicIsOff() {
        XCTAssertFalse(MusicFeature.robo)
        XCTAssertFalse(RoboShazam.available)
    }

    func testOldProjectWithARoboSongOpensWithoutIt() throws {
        var p = Project(name: "Old")
        var robo = AudioItem(file: "robo2-x.m4a", name: "Robo", sourceDuration: 60, start: 0, duration: 20)
        robo.robo = roboMap()
        let plain = AudioItem(file: "song.m4a", name: "Song", sourceDuration: 30, start: 2, duration: 10)
        p.audio = [robo, plain]
        // saved and read back like an older project file
        let data = try JSONEncoder().encode(p)
        let back = try JSONDecoder().decode(Project.self, from: data)
        XCTAssertEqual(back.audio.count, 2)
        XCTAssertTrue(back.audio[0].isRobo)
        let opened = MusicFeature.opening(back)
        XCTAssertEqual(opened.audio.map(\.id), [plain.id])
    }

    func testNoSongSearchGoesOut() async {
        let t0 = Date()
        do {
            _ = try await SongSearch.search("blinding lights")
            XCTFail("search must not answer with Music off")
        } catch {
            XCTAssertTrue(error is SongSearchError)
        }
        // refused at once, no request waited for
        XCTAssertLessThan(Date().timeIntervalSince(t0), 1)
    }

    func testNoMicrophoneForSongs() {
        XCTAssertThrowsError(try MicRecorder().start())
    }
}
