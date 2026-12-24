import XCTest
@testable import Bombocut

final class SoundSettingsTests: XCTestCase {
    private func sound() -> AudioItem {
        var a = AudioItem(file: "a.m4a", name: "A", sourceDuration: 60, start: 5, duration: 20)
        a.inPoint = 10
        return a
    }

    /// Faster is shorter: the same stretch plays. Slower than there is footage for: only what there is.
    func testSpeedKeepsTheStretch() {
        var p = Project(name: "x")
        p.audio = [sound()]
        p.soundSpeed([p.audio[0].id], 2)
        XCTAssertEqual(p.audio[0].duration, 10, accuracy: 1e-9)
        XCTAssertEqual(p.audio[0].start, 5)
        p.soundSpeed([p.audio[0].id], 0.5)
        XCTAssertEqual(p.audio[0].duration, 40, accuracy: 1e-9)
        p.soundSpeed([p.audio[0].id], 1)
        XCTAssertEqual(p.audio[0], sound().with(id: p.audio[0].id))
    }

    /// Backwards it plays the same stretch from its end, and forwards again it is what it was.
    func testBackwardsAndForwardsAgain() {
        var a = sound()
        a.speed = 1.5
        let b = a.turned(to: "b.wav", length: 60)
        XCTAssertEqual(b.file, "b.wav")
        XCTAssertEqual(b.inPoint, 60 - (10 + 30), accuracy: 1e-9)
        XCTAssertEqual(b.reverse?.file, "a.m4a")
        XCTAssertEqual((b.start, b.duration, b.speed).0, 5)
        XCTAssertEqual(b.forwards, a)
        XCTAssertEqual(a.forwards, a)
    }

    func testFadesFitTheSound() {
        XCTAssertEqual(Fade.room([3]), 1.5)
        XCTAssertEqual(Fade.room([60, 4]), Fade.most)
        XCTAssertEqual(Fade.room([]), 0.1)
    }

    /// Mixed twice and switched off: the mix still knows the volume from before the first one, and what the person said a
    /// sound is stays.
    func testMixRemembersWhatWasThere() async throws {
        let file = try await AssistantTests.movie()
        var p = Project(name: "x")
        p.clips = [Clip(mediaFile: file, sourceDuration: 8)]
        p.clips[0].volume = 0.6
        let one = try await Mixing.measure(p, AutoMixSettings(), background: [], spoken: [])
        XCTAssertEqual(one.sources[0].before, 0.6, accuracy: 0.001)
        try p.apply(.mix(one))
        let other: MixCategory = one.sources[0].guessed == .music ? .effects : .music
        p.autoMix?.sources[0].category = other
        p.clips[0].volume = 0.33
        let two = try await Mixing.again(p, try XCTUnwrap(p.autoMix), spoken: [])
        XCTAssertEqual(two.sources[0].before, 0.6, accuracy: 0.001)
        XCTAssertEqual(two.sources[0].category, other)
    }
}

private extension AudioItem { func with(id: UUID) -> AudioItem { var a = self; a.id = id; return a } }
