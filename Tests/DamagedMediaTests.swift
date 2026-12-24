import AVFoundation
import XCTest
@testable import Bombocut

/// A damaged file never takes the preview with it for good (1.5.2 47): it is found, left out and named, the app's own
/// copies are made again, and what is too much for the phone gets a lighter preview.
@MainActor
final class DamagedMediaTests: XCTestCase {
    private var made: [String] = []
    private var lengths: [String: Double] = [:]

    override func setUp() async throws {
        DamagedMedia.forgetAll()
        UserDefaults.standard.removeObject(forKey: PlaybackLog.troubleKey)
    }

    override func tearDown() async throws {
        TestMedia.remove(made)
        for f in made { try? FileManager.default.removeItem(at: Proxies.url(f)) }
        made = []
        DamagedMedia.forgetAll()
        UserDefaults.standard.removeObject(forKey: PlaybackLog.troubleKey)
        OverlayStore.shared.update(Project(name: ""))
    }

    // MARK: Finding it

    func testTheDamagedSpotIsFound() async throws {
        let v = try await video(8), t = try tone(8)
        let badV = try damaged(v), badT = try damaged(t)
        let spots = await [
            DamagedMedia.breaks(Paths.mediaURL(v), .picture, from: 0, to: 8),
            DamagedMedia.breaks(Paths.mediaURL(t), .sound, from: 0, to: 8),
            DamagedMedia.breaks(Paths.mediaURL(badV), .picture, from: 0, to: 8),
            DamagedMedia.breaks(Paths.mediaURL(badT), .sound, from: 0, to: 8),
            // only the good start of it is in the project
            DamagedMedia.breaks(Paths.mediaURL(badT), .sound, from: 0, to: 1),
            // no such file, no sound in it: not damaged
            DamagedMedia.breaks(Paths.mediaURL("nothing.mov"), .picture, from: 0, to: 8),
            DamagedMedia.breaks(Paths.mediaURL(v), .sound, from: 0, to: 8),
        ]
        XCTAssertNil(spots[0])
        XCTAssertNil(spots[1])
        XCTAssertEqual(try XCTUnwrap(spots[2]), 2, accuracy: 1.5)
        XCTAssertEqual(try XCTUnwrap(spots[3]), 2, accuracy: 1.5)
        XCTAssertNil(spots[4])
        XCTAssertNil(spots[5])
        XCTAssertNil(spots[6])
        // cut off in the middle
        let short = await DamagedMedia.breaks(Paths.mediaURL(try half(t)), .sound, from: 0, to: 8)
        XCTAssertNotNil(short)
    }

    func testOnlyTheDamagedOneIsNamed() async throws {
        let v = try await video(8), t = try tone(8), bad = try damaged(t)
        var p = project([v, v])
        p.audio = [sound(t, "good", 0), sound(bad, "bad", 6), sound(bad, "bad again", 1)]
        p.overlays = [layer(v, 2, 3)]
        let found = await DamagedMedia.find(in: p, near: 7)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.suspect.owner, .sound("bad"))
        XCTAssertEqual(DamagedMedia.text(found), String(format: loc("The sound “%@” is damaged, so it's left out. Add it again."), "bad"))
        // far from the playhead it is found too
        p.audio = [sound(bad, "bad", 0)]
        for _ in 0..<3 { p.clips.append(Clip(mediaFile: v, sourceDuration: 8)) }
        let far = await DamagedMedia.find(in: p, near: 39)
        XCTAssertEqual(far.count, 1)
        // and left out only once
        DamagedMedia.handle(far)
        let again = await DamagedMedia.find(in: p, near: 39)
        XCTAssertEqual(again.count, 0)
    }

    func testBusyDecodersAreNotDamage() {
        func e(_ code: Int, _ under: Int? = nil, _ domain: String = AVFoundationErrorDomain) -> NSError {
            NSError(domain: domain, code: code, userInfo: under.map { [NSUnderlyingErrorKey: NSError(domain: NSOSStatusErrorDomain, code: $0)] } ?? [:])
        }
        XCTAssertTrue(DamagedMedia.isDamage(e(-11821, 1_650_549_857)))      // decode failed
        XCTAssertTrue(DamagedMedia.isDamage(e(-11829)))                     // can't be opened
        XCTAssertTrue(DamagedMedia.isDamage(e(-11880, -12551)))             // cut off in the middle
        XCTAssertFalse(DamagedMedia.isDamage(e(-11819)))                    // media services were reset
        XCTAssertFalse(DamagedMedia.isDamage(e(-11839)))                    // no decoder free
        XCTAssertFalse(DamagedMedia.isDamage(e(-11847)))                    // interrupted
        XCTAssertFalse(DamagedMedia.isDamage(e(-11821, -12903)))            // the decoder was taken away
        XCTAssertFalse(DamagedMedia.isDamage(e(-11821, nil, NSCocoaErrorDomain)))
        XCTAssertFalse(DamagedMedia.isDamage(nil))
    }

    // MARK: Building without it

    func testFilesThatWontOpenLeaveTheRestPlaying() async throws {
        let v = try await video(4), t = try tone(4)
        let halfV = try half(v), halfT = try TestMedia.rubbish("m4a")
        made.append(halfT)
        var p = project([v, halfV, v])
        p.audio = [sound(halfT, "song", 0), sound(t, "good", 0)]
        p.overlays = [layer(halfV, 65, 1), layer(v, 1, 1)]
        p.clips += (0..<16).map { _ in Clip(mediaFile: v, sourceDuration: 4) }
        for preview in [true, false] {
            let b = try await build(p, preview: preview)
            XCTAssertEqual(b.duration, 76, accuracy: 0.01)
            XCTAssertEqual(Set(b.unopened), [p.clips[1].id, p.overlays[0].id, p.audio[0].id])
            XCTAssertEqual(b.soundTracks, 1)
        }
        let left = try XCTUnwrap(DamagedMedia.leftOut(in: p))
        XCTAssertTrue(left.contains(String(format: loc("the video of clip %lld"), 2)), left)
        XCTAssertTrue(left.contains(String(format: loc("the video layer at %@"), "1:05")), left)
        XCTAssertTrue(left.contains("“song”"), left)
        XCTAssertFalse(left.contains("good"), left)
        // the same file sent again, whole this time, plays
        try FileManager.default.removeItem(at: Paths.mediaURL(halfV))
        try FileManager.default.copyItem(at: Paths.mediaURL(v), to: Paths.mediaURL(halfV))
        let whole = try await build(p, preview: true)
        XCTAssertEqual(whole.unopened, [p.audio[0].id])
    }

    func testABadLightCopyIsThrownAwayAndTheOriginalPlays() async throws {
        let v = try await video(4)
        for copy in [try half(v), try tone(1)] {
            made.append(copy)
            try lightCopy(of: v, from: copy)
            let b = try await build(project([v]), preview: true)
            XCTAssertFalse(FileManager.default.fileExists(atPath: Proxies.url(v).path))
            XCTAssertEqual(b.videoTracks, 1)
            XCTAssertEqual(b.unopened, [])
            DamagedMedia.forgetAll()
        }
        // one that opens and breaks in the middle: found, thrown away, nothing for the user to do
        try lightCopy(of: v, from: try damaged(v))
        let found = await DamagedMedia.find(in: project([v]), near: 0)
        XCTAssertEqual(found.map(\.suspect.own), [true])
        XCTAssertNil(DamagedMedia.text(found))
        DamagedMedia.handle(found)
        XCTAssertFalse(FileManager.default.fileExists(atPath: Proxies.url(v).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: Paths.mediaURL(v).path))
        // the second copy came out bad too: it isn't used any more
        try lightCopy(of: v, from: try damaged(v))
        DamagedMedia.handle(await DamagedMedia.find(in: project([v]), near: 0))
        XCTAssertTrue(FileManager.default.fileExists(atPath: Proxies.url(v).path))
        let left = await DamagedMedia.find(in: project([v]), near: 0)
        XCTAssertEqual(left.count, 0)
    }

    func testALighterPreviewPlaysAFewLayersAtOnce() async throws {
        let v = try await video(4)
        var p = project([v])
        p.clips[0].speed = 0.5
        p.clips[0].smoothSlowMo = true
        p.overlays = (0..<10).map { layer(v, Double($0) * 0.1, 3) }
        let full = try await build(p, preview: true), light = try await build(p, preview: true, light: true)
        XCTAssertGreaterThanOrEqual(full.videoTracks, 11)
        XCTAssertEqual(light.videoTracks, 1 + CompositionBuilder.lightLayers)
        XCTAssertEqual(light.layersLeftOut, 10 - CompositionBuilder.lightLayers)
        XCTAssertEqual(full.layersLeftOut, 0)
        XCTAssertEqual(light.duration, full.duration, accuracy: 0.001)
        // an export has them all, also the one made simpler to save memory
        let export = try await build(p, light: true)
        XCTAssertEqual(export.layersLeftOut, 0)
        XCTAssertGreaterThanOrEqual(export.videoTracks, 11)
    }

    // MARK: The editor

    func testTheEditorPlaysOnWithoutADamagedSound() async throws {
        let v = try await video(8), bad = try damaged(try tone(8))
        var p = project([v])
        p.audio = [sound(bad, "song", 0)]
        let m = try await editor(p)
        defer { m.tearDown() }
        let before = m.project
        m.togglePlay()
        let said = String(format: loc("The sound “%@” is damaged, so it's left out. Add it again."), "song")
        try await wait("says which") { m.buildError == said }
        try await wait("plays on") { m.currentTime > 2.5 }
        XCTAssertTrue(m.project == before, "the project itself doesn't change")
        XCTAssertNotNil(PlaybackLog.lastTrouble)
    }

    /// The file is so bad that reading it brings iOS's media services down: a new player, without that file.
    func testMediaServicesRestartingDuringTheSearch() async throws {
        let v = try await video(8), bad = try damaged(try tone(8))
        var p = project([v])
        p.audio = [sound(bad, "song", 0)]
        let m = try await editor(p)
        defer { m.tearDown() }
        let old = m.player
        m.togglePlay()
        try await wait("looks for it") { m.buildError == loc("Looking for what stopped it…") }
        NotificationCenter.default.post(name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
        try await wait("plays on") { m.player !== old && m.currentTime > 3 && m.isPlaying }
        XCTAssertEqual(m.buildError, String(format: loc("The sound “%@” is damaged, so it's left out. Add it again."), "song"))
        XCTAssertFalse(m.lighter)
    }

    /// A sound cut off by a full disk or a download that stopped: it opens, and there's no more of it. It is named, and
    /// playback doesn't stop for it.
    func testASoundCutOffInTheMiddleIsNamed() async throws {
        let v = try await video(8), short = try half(try tone(8))
        var p = project([v])
        p.audio = [sound(short, "song", 0)]
        let m = try await editor(p)
        defer { m.tearDown() }
        m.togglePlay()
        let said = String(format: loc("The sound “%@” is damaged, so it's left out. Add it again."), "song")
        try await wait("says which") { m.buildError == said }
        try await wait("plays on") { m.currentTime > 4 }
        XCTAssertTrue(DamagedMedia.isLeftOut(Paths.mediaURL(short), .sound))
    }

    func testTheEditorPlaysTheOriginalInsteadOfADamagedLightCopy() async throws {
        let v = try await video(8, tall: 1920)
        try lightCopy(of: v, from: try damaged(v))
        let m = try await editor(project([v]))
        defer { m.tearDown() }
        m.togglePlay()
        try await wait("plays past it") { m.currentTime > 6.5 }
        XCTAssertNil(m.buildError)
    }

    func testTheEditorNamesTheDamagedClipAndPlaysTheRest() async throws {
        let v = try await video(8, tall: 1920), bad = try damaged(v)
        let m = try await editor(project([v, bad, v]))
        defer { m.tearDown() }
        m.scrub(to: 12)
        try await Task.sleep(for: .milliseconds(500))
        // (the simulator's player holds the picture still over the broken spot and plays on; another one may stop)
        NotificationCenter.default.post(name: AVPlayerItem.failedToPlayToEndTimeNotification, object: m.player.currentItem)
        let at = [9, 10, 11].map { String(format: loc("Clip %lld is damaged at %@. Cut that spot out, or add the clip again."), 2, DamagedMedia.clock($0)) }
        try await wait("says which") { m.buildError.map(at.contains) == true }
        XCTAssertFalse(m.isPlaying)
        // what comes after it plays
        try await Task.sleep(for: .seconds(1))
        m.scrub(to: 17)
        try await Task.sleep(for: .milliseconds(500))
        m.togglePlay()
        try await wait("plays the next clip") { m.currentTime > 18.5 }
    }

    func testAClipThatWontOpenIsNamedAndTheRestPlays() async throws {
        let v = try await video(4), bad = try half(v)
        let m = try await editor(project([v, bad, v]))
        defer { m.tearDown() }
        XCTAssertEqual(m.buildError, String(format: loc("The video of clip %lld can't be opened. Add it again."), 2))
        m.scrub(to: 3.5)
        try await Task.sleep(for: .milliseconds(500))
        m.togglePlay()
        try await wait("plays through the stand-in") { m.currentTime > 8.5 }
    }

    /// iOS restarts its media services again and again: three tries, the last ones lighter, then it says what helps,
    /// and Play starts over.
    func testAPreviewThatKeepsDyingComesBackOnPlay() async throws {
        let v = try await video(8)
        let m = try await editor(project([v]))
        defer { m.tearDown() }
        for k in 0..<4 {
            XCTAssertEqual(m.lighter, k > 1, "death \(k)")
            NotificationCenter.default.post(name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
            // the reset and the player's own death are one and the same
            NotificationCenter.default.post(name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
            try await Task.sleep(for: .seconds(3.4))
        }
        let help = loc("The preview couldn't play. Tap Play to try again. If it doesn't help, turn off or delete a few video layers, or restart the device.")
        try await wait("says what helps") { m.buildError == help }
        m.togglePlay()
        try await wait("plays again") { m.currentTime > 1 }
        XCTAssertNotEqual(m.buildError, help)
    }

    // MARK: The export

    func testAnExportGoesThroughOnTheSecondTry() async throws {
        let v = try await video(4), bad = try damaged(try tone(4))
        var p = project([v])
        p.audio = [sound(bad, "song", 0)]
        let settings = ExportSettings(width: 180, height: 320, fps: 30, bitrateMbps: 2, hevc: false)
        do {
            let u = try await Exporter().export(project: p, settings: settings) { _ in }
            try? FileManager.default.removeItem(at: u)
            XCTFail("the damaged sound went through")
        } catch {
            XCTAssertTrue(DamagedMedia.isDamage(error), "\(error)")
        }
        let found = await DamagedMedia.find(in: p, near: nil)
        XCTAssertEqual(found.map(\.suspect.owner), [.sound("song")])
        DamagedMedia.handle(found)
        let u = try await Exporter().export(project: p, settings: settings) { _ in }
        let length = try await AVURLAsset(url: u).load(.duration).seconds
        XCTAssertEqual(length, 4, accuracy: 0.1)
        try? FileManager.default.removeItem(at: u)
        XCTAssertEqual(DamagedMedia.leftOut(in: p), String(format: loc("Left out because the file is damaged: %@"), "“song”"))
    }

    /// An export reads the originals: a good light copy doesn't hide a damaged one.
    func testAnExportLooksAtTheOriginals() async throws {
        let v = try await video(4), bad = try damaged(v)
        try lightCopy(of: bad, from: v)
        let preview = await DamagedMedia.find(in: project([bad]), near: 0)
        XCTAssertEqual(preview.count, 0)
        let export = await DamagedMedia.find(in: project([bad]), near: nil)
        XCTAssertEqual(export.map(\.suspect.owner), [.clip(1)])
    }

    // MARK: The log and the feedback mail

    func testTheMailCarriesNumbersOnly() throws {
        let e = NSError(domain: AVFoundationErrorDomain, code: -11821, userInfo: [
            NSUnderlyingErrorKey: NSError(domain: NSOSStatusErrorDomain, code: 1_650_549_857),
            NSLocalizedDescriptionKey: "Private name.mov", NSURLErrorKey: URL(fileURLWithPath: "/private/name.mov")])
        PlaybackLog.trouble(e, video: 3, sound: 2, more: "5 clips")
        XCTAssertEqual(PlaybackLog.lastTrouble, "AVFoundation -11821 / 1650549857, video 3, sound 2, 5 clips")
        let url = try XCTUnwrap(Support.mailURL())
        let body = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "body" }?.value)
        XCTAssertTrue(body.contains("Preview: AVFoundation -11821"), body)
        XCTAssertFalse(body.lowercased().contains("name"), body)
        // a week later it isn't in the mail any more
        UserDefaults.standard.set(["old", String(Int(Date().timeIntervalSince1970) - 8 * 86_400)], forKey: PlaybackLog.troubleKey)
        XCTAssertNil(PlaybackLog.lastTrouble)
    }

    // MARK: Helpers

    private func video(_ seconds: Int, tall: Int = 640) async throws -> String {
        let f = try await TestMedia.video(seconds: seconds, w: tall * 9 / 16, h: tall)
        made.append(f)
        lengths[f] = Double(seconds)
        return f
    }

    private func tone(_ seconds: Double) throws -> String {
        let f = try TestMedia.tone(seconds)
        made.append(f)
        return f
    }

    private func damaged(_ f: String) throws -> String {
        let d = try TestMedia.damaged(f)
        made.append(d)
        lengths[d] = lengths[f]
        return d
    }

    private func half(_ f: String) throws -> String {
        let d = try TestMedia.half(f)
        made.append(d)
        lengths[d] = lengths[f]
        return d
    }

    private func lightCopy(of f: String, from copy: String) throws {
        try FileManager.default.createDirectory(at: Proxies.folder, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: Proxies.url(f))
        try FileManager.default.copyItem(at: Paths.mediaURL(copy), to: Proxies.url(f))
    }

    private func project(_ files: [String]) -> Project {
        var p = Project(name: "damaged")
        p.clips = files.map { Clip(mediaFile: $0, sourceDuration: lengths[$0] ?? 8) }
        return p
    }

    private func layer(_ f: String, _ start: Double, _ duration: Double) -> Overlay {
        Overlay(kind: .video(file: f, sourceDuration: 8, inPoint: 0), start: start, duration: duration)
    }

    private func sound(_ f: String, _ name: String, _ start: Double) -> AudioItem {
        AudioItem(file: f, name: name, sourceDuration: 8, start: start, duration: 8)
    }

    private func build(_ p: Project, preview: Bool = false, light: Bool = false) async throws -> BuiltComposition {
        try await CompositionBuilder.build(project: p, renderSize: CGSize(width: 180, height: 320), fps: 30, preview: preview, light: light)
    }

    private func editor(_ p: Project) async throws -> EditorModel {
        let m = EditorModel(project: p, store: ProjectStore())
        try await wait("ready") { m.player.currentItem?.status == .readyToPlay }
        try await Task.sleep(for: .milliseconds(500))
        return m
    }

    private func wait(_ what: String, _ done: () -> Bool) async throws {
        let until = Date().addingTimeInterval(20)
        while !done() {
            if Date() > until { XCTFail("not in 20 s: \(what)"); throw CancellationError() }
            try await Task.sleep(for: .milliseconds(50))
        }
    }
}
