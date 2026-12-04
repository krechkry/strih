import AVFoundation
import XCTest
@testable import Bombocut

/// What the speech model hears when captions are made. Krystof's case (3. 12.): one clip picked ("Listens to
/// this clip only"), its sound taken out onto the sound lane (Sound from video, the clip muted). The sound lane
/// used to be dropped whole, so nothing was left to hear and Apple's export stopped with "Operation Stopped".
@MainActor
final class CaptionSoundTests: XCTestCase {
    private func clip(_ file: String = "a.mp4", _ len: Double = 151, volume: Double = 1) -> Clip {
        var c = Clip(mediaFile: file, sourceDuration: len)
        c.volume = volume
        return c
    }

    private func sound(_ start: Double, _ len: Double, robo: Bool = false) -> AudioItem {
        var a = AudioItem(file: "s.m4a", name: "Clip sound", sourceDuration: len, start: start, duration: len)
        if robo { a.robo = SongMap(id: "deezer:1", title: "T", artist: "A", duration: 64, bpm: 120, firstBeat: 0,
                                     key: 0, minor: false, sections: [], accents: [], source: "lyrics") }
        return a
    }

    func testMutedPickedClipKeepsItsSoundFromVideo() {
        var p = Project(name: "muted")
        let c = clip(volume: 0)
        p.clips = [c]
        p.audio = [sound(0, 151)]
        let heard = Transcriber.heard(p, only: [c.id])
        XCTAssertEqual(heard.audio.count, 1, "the clip's own voice on the sound lane is heard")
    }

    func testPickedClipWithItsOwnSoundDropsTheMusic() {
        var p = Project(name: "music")
        let c = clip()
        p.clips = [c]
        p.audio = [sound(0, 60)]
        XCTAssertTrue(Transcriber.heard(p, only: [c.id]).audio.isEmpty, "music under a clip with sound stays out")
    }

    func testOnlySoundsUnderTheMutedPickedClip() {
        var p = Project(name: "two")
        let a = clip("a.mp4", 10)
        let b = clip("b.mp4", 10, volume: 0)
        p.clips = [a, b]
        // sound under a (0...10), sound under b (10...20)
        p.audio = [sound(0, 10), sound(10, 10)]
        let heard = Transcriber.heard(p, only: [b.id])
        XCTAssertEqual(heard.audio.map(\.start), [10])
        XCTAssertEqual(heard.clips[0].volume, 0, "a clip not picked is silent")
    }

    func testRoboSongIsNeverHeard() {
        var p = Project(name: "robo")
        let c = clip(volume: 0)
        p.clips = [c]
        p.audio = [sound(0, 151, robo: true), sound(0, 151)]
        XCTAssertEqual(Transcriber.heard(p).audio.count, 1)
        XCTAssertEqual(Transcriber.heard(p, only: [c.id]).audio.count, 1)
        XCTAssertFalse(Transcriber.heard(p, only: [c.id]).audio[0].isRobo)
    }

    /// The real thing with sound: the muted clip plus its sound item must give the export an audio track, and
    /// the m4a export (what captions use) must finish. Uses the CI's beep clip; skipped without it.
    func testMutedClipWithSoundFromVideoExports() async throws {
        guard let dir = ProcessInfo.processInfo.environment["BOMBOCUT_TEST_MEDIA"] else {
            throw XCTSkip("No test media (BOMBOCUT_TEST_MEDIA)")
        }
        let name = "test-beeps.mp4"
        let from = URL(fileURLWithPath: dir).appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: from.path) else { throw XCTSkip("No \(name)") }
        Paths.ensure()
        try FileManager.default.createDirectory(at: Paths.media, withIntermediateDirectories: true)
        let to = Paths.mediaURL(name)
        try? FileManager.default.removeItem(at: to)
        try FileManager.default.copyItem(at: from, to: to)

        var p = Project(name: "export")
        var c = Clip(mediaFile: name, sourceDuration: 4)
        c.volume = 0
        p.clips = [c]
        p.audio = [AudioItem(file: name, name: "Clip sound", sourceDuration: 4, start: 0, duration: 4)]
        let heard = Transcriber.heard(p, only: [c.id])
        let built = try await CompositionBuilder.build(project: heard, renderSize: CGSize(width: 16, height: 16), fps: 30)
        let tracks = try await built.composition.loadTracks(withMediaType: .audio)
        XCTAssertFalse(tracks.isEmpty, "there is sound to listen to")

        let session = try XCTUnwrap(AVAssetExportSession(asset: built.composition, presetName: AVAssetExportPresetAppleM4A))
        session.audioMix = built.audioMix
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("caption-sound-\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        try await session.export(to: url, as: .m4a)
        let d = try await AVURLAsset(url: url).load(.duration).seconds
        XCTAssertEqual(d, 4, accuracy: 0.2)
    }
}
