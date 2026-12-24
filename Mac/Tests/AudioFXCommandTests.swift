import XCTest
@testable import Bombocut

@MainActor
final class AudioFXCommandTests: XCTestCase {
    private func project() -> Project {
        var p = Project(name: "x")
        p.clips = [Clip(mediaFile: "a.mov", sourceDuration: 10)]
        var a = AudioItem(file: "b.m4a", name: "Voice", sourceDuration: 10, start: 0, duration: 10)
        a.speech = SpeechFX()
        a.speech?.denoise = 0.7
        p.audio = [a]
        return p
    }
    private func run(_ list: [[String: Any]], _ p: inout Project) async throws {
        for x in try await EditInput.read(list, ProjectDoc(p), why: false).steps { try p.apply(x.command) }
    }

    func testEffectsGoOnInOrderAndOff() async throws {
        var p = project()
        let c = p.clips[0].id.uuidString, a = p.audio[0].id.uuidString
        try await run([["do": "audio_fx", "clip": c, "effect": "phone"], ["do": "audio_fx", "clip": c, "effect": "echo", "amount": 0.9, "second": 0.1], ["do": "audio_fx", "sound": a, "effect": "mosquito"]], &p)
        XCTAssertEqual(p.clips[0].audioFX?.map(\.name), ["phone", "echo"])
        XCTAssertEqual(p.clips[0].audioFX?[1].amount, 0.9)
        XCTAssertEqual(p.clips[0].audioFX?[0].amount, AudioFXKind.phone.defaults.amount)
        XCTAssertEqual(p.audio[0].audioFX?.map(\.name), ["mosquito"])
        XCTAssertEqual(p.audio[0].speech?.denoise, 0.7, "the clean voice stays")
        // again the same one only changes it
        try await run([["do": "audio_fx", "clip": c, "effect": "phone", "amount": 0.2]], &p)
        XCTAssertEqual(p.clips[0].audioFX?.map(\.name), ["phone", "echo"])
        XCTAssertEqual(p.clips[0].audioFX?[0].amount, 0.2)
        XCTAssertTrue(DocText.fx(p.clips[0].audioFX, nil).contains("echo 0.90"))
        try await run([["do": "audio_fx", "clip": c, "effect": "phone", "on": false], ["do": "audio_fx", "sound": a, "effect": "none"]], &p)
        XCTAssertEqual(p.clips[0].audioFX?.map(\.name), ["echo"])
        XCTAssertNil(p.audio[0].audioFX)
        do { try await run([["do": "audio_fx", "clip": c, "effect": "loudness"]], &p); XCTFail() } catch {}
        do { try await run([["do": "audio_fx", "clip": c, "effect": "echo", "amount": 7]], &p); XCTFail() } catch {}
    }

    /// An effect of a newer app stays in its place whatever is done with the others.
    func testUnknownEffectStays() async throws {
        var p = project()
        var new = AudioFXItem(.echo)
        new.name = "fromTheFuture"
        p.clips[0].audioFX = [new, AudioFXItem(.fan)]
        try await run([["do": "audio_fx", "clip": p.clips[0].id.uuidString, "effect": "none"]], &p)
        XCTAssertEqual(p.clips[0].audioFX?.map(\.name), ["fromTheFuture"])
    }

    /// A few seconds to be heard first: with the effect they sound otherwise, without silence at the start.
    func testPieceToHear() async throws {
        let file = try await AssistantTests.movie(), p = await SoundPeek.piece(Paths.mediaURL(file), from: 0, to: 8)
        XCTAssertEqual(Double(p.l.count) / 48_000, SoundPeek.long, accuracy: 0.05)
        XCTAssertTrue(p.l.prefix(9600).contains { abs($0) > 0.01 })
        let u = try SoundPeek.made(p, [AudioFXItem(.robot)])
        defer { try? FileManager.default.removeItem(at: u) }
        let q = await SoundPeek.piece(u, from: 0, to: 8)
        let n = min(p.l.count, q.l.count), other = (0..<n).reduce(Float(0)) { max($0, abs(p.l[$1] - q.l[$1])) }
        XCTAssertGreaterThan(other, 0.02)
    }
}
