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
        try await wait("a new player") { m.player !== old && m.player.currentItem?.status == .readyToPlay }
        // (on a slow machine the restart can come right after the search: then the preview only stops, like after any
        // other restart, and Play carries on)
        try await Task.sleep(for: .seconds(1))
        if !m.isPlaying { m.togglePlay() }
        try await wait("plays on") { m.currentTime > 3 }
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

    /// A video that begins with a title: the empty place under it is no clip, so the numbers go by the clips one sees.
    func testClipsAreCountedWithoutEmptyPlaces() async throws {
        let v = try await video(8), bad = try damaged(v), halfV = try half(v)
        var p = project([v, bad, halfV])
        p.clips.insert(.gap(2), at: 0)
        let found = await DamagedMedia.find(in: p, near: 12)
        XCTAssertEqual(found.map(\.suspect.owner), [.clip(2), .clip(3)])
        XCTAssertEqual(DamagedMedia.unopened(p.clips[3].id, in: p), String(format: loc("The video of clip %lld can't be opened. Add it again."), 3))
        let told = await DamagedMedia.beforeExport(p)
        XCTAssertEqual(told?.contains(String(format: loc("the video of clip %lld"), 3)), true, told ?? "nothing")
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
        // with what we need to know in small print: Apple's number, the kind of iPhone and how much was playing
        let code = try XCTUnwrap(m.errorCode)
        for part in ["AVFoundation -11819", Support.model, "iOS ", "video 1", "sound 0"] { XCTAssertTrue(code.contains(part), code) }
        XCTAssertFalse(code.contains(m.project.name), code)
        m.togglePlay()
        try await wait("plays again") { m.currentTime > 1 }
        XCTAssertNotEqual(m.buildError, help)
        m.showNote("something else")
        XCTAssertNil(m.errorCode)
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

    /// Files that won't open are named before the export starts, each kind by its name.
    func testBeforeAnExportItSaysWhatWillBeMissing() async throws {
        let v = try await video(4), t = try tone(4), halfV = try half(v)
        let badT = try TestMedia.rubbish("m4a"), badGIF = try TestMedia.rubbish("mov"), badPicture = try TestMedia.rubbish("png")
        made += [badT, badGIF, badPicture]
        var p = project([v, halfV, v])
        p.audio = [sound(t, "good", 0)]
        p.overlays = [layer(v, 1, 1)]
        var good = p
        good.clips.remove(at: 1)
        let nothing = await DamagedMedia.beforeExport(good)
        XCTAssertNil(nothing)
        var gif = layer(badGIF, 2, 1)
        gif.loop = 0.5
        p.overlays += [gif, layer(badGIF, 3, 1), Overlay(kind: .image(file: badPicture), start: 5, duration: 1)]
        p.audio.append(sound(badT, "song", 0))
        let told = await DamagedMedia.beforeExport(p)
        let said = try XCTUnwrap(told)
        for part in [String(format: loc("the video of clip %lld"), 2), String(format: loc("the GIF at %@"), "0:02"),
                     String(format: loc("the video layer at %@"), "0:03"), String(format: loc("the picture at %@"), "0:05"), "“song”"] {
            XCTAssertTrue(said.contains(part), "\(part) isn't in: \(said)")
        }
        XCTAssertFalse(said.contains("good"), said)
        // the editor names the same ones
        let b = try await build(p, preview: true)
        XCTAssertEqual(Set(b.unopened), [p.clips[1].id, p.overlays[1].id, p.overlays[2].id, p.overlays[3].id, p.audio[1].id])
        XCTAssertEqual(DamagedMedia.unopened(p.overlays[1].id, in: p), String(format: loc("The GIF at %@ is damaged, so it's left out. Add it again."), "0:02"))
        // what is switched off isn't missed
        for k in p.overlays.indices.dropFirst() { p.overlays[k].disabled = true }
        p.audio[1].disabled = true
        p.clips[1].disabled = true
        let off = await DamagedMedia.beforeExport(p)
        XCTAssertNil(off)
    }

    /// A file cut off in the middle (a full disk, a download that stopped) opens as if it were whole. It is named before
    /// the export, when what is missing plays.
    func testFilesCutOffInTheMiddleAreNamedBeforeTheExport() async throws {
        let v = try await video(8), t = try tone(8), short = try half(t)
        let cut = try await TestMedia.cutOff(v, keep: 0.6)
        made.append(cut)
        for (f, part) in [(v, DamagedMedia.Part.picture), (t, .sound)] {
            let whole = await DamagedMedia.cutOff(Paths.mediaURL(f), part)
            XCTAssertNil(whole, "a whole file")
        }
        let foundAt = await DamagedMedia.cutOff(Paths.mediaURL(cut), .picture)
        let end = try XCTUnwrap(foundAt)
        XCTAssertGreaterThan(end, 0.5)
        XCTAssertLessThan(end, 7.5)
        // a clip: its picture stands still from there, said with the time on the timeline
        var p = project([v, cut])
        p.clips[1].sourceDuration = 8
        p.clips[1].outPoint = 8
        var told = await DamagedMedia.beforeExport(p)
        XCTAssertEqual(told, String(format: loc("Left out because the file is damaged: %@"),
                                    String(format: loc("the picture of clip %lld from %@"), 2, DamagedMedia.clock(8 + end))))
        // the part that plays is all there: nothing to say
        p.clips[1].outPoint = end - 0.3
        told = await DamagedMedia.beforeExport(p)
        XCTAssertNil(told)
        // a layer and a sound are left out
        p = project([v])
        p.overlays = [layer(cut, 0, 8)]
        p.audio = [sound(short, "song", 0)]
        told = await DamagedMedia.beforeExport(p)
        XCTAssertEqual(told, String(format: loc("Left out because the file is damaged: %@"), String(format: loc("the video layer at %@"), "0:00") + ", “song”"))
        let b = try await build(p)
        XCTAssertEqual([b.videoTracks, b.soundTracks], [1, 0])
    }

    /// iOS waits forever for the rest of some cut off files (Opus in a CAF): it doesn't take the search or the export
    /// button with it.
    func testAFileThatNeverAnswersCountsAsDamaged() async throws {
        let name = "test-\(UUID().uuidString).caf"
        made.append(name)
        do {        // (the file is finished once `f` is gone)
            let f = try AVAudioFile(forWriting: Paths.mediaURL(name), settings: [
                AVFormatIDKey: kAudioFormatOpus, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1])
            let b = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: 192_000))
            b.frameLength = 192_000
            for i in 0..<192_000 { b.floatChannelData![0][i] = 0.2 * sin(Float(i) * 0.05) }
            try f.write(from: b)
        }
        // the sound itself last in the file, so only that is cut off
        let d = try Data(contentsOf: Paths.mediaURL(name))
        var head = d.prefix(8), sound = Data(), at = 8
        while at + 12 <= d.count {
            let size = d[(at + 4)..<(at + 12)].reduce(0) { $0 << 8 | Int($1) }
            let end = size < 0 ? d.count : min(d.count, at + 12 + size)
            if d[at..<(at + 4)] == Data("data".utf8) { sound = d[at..<end] } else if d[at..<(at + 4)] != Data("free".utf8) { head += d[at..<end] }
            at = end
        }
        let short = "test-\(UUID().uuidString).caf"
        made.append(short)
        try (head + sound.prefix(sound.count / 2)).write(to: Paths.mediaURL(short))
        DamagedMedia.patience = 1
        defer { DamagedMedia.patience = 6 }
        let whole = await DamagedMedia.breaks(Paths.mediaURL(name), .sound, from: 0, to: 4)
        XCTAssertNil(whole)
        var p = project([try await video(4)])
        p.audio = [self.sound(short, "song", 0)]
        let began = Date()
        let told = await DamagedMedia.beforeExport(p)
        XCTAssertLessThan(Date().timeIntervalSince(began), 8, "it held everything up")
        // (iOS 27.2 waits for the rest for good; the older one on GitHub does not, and then there is nothing to say)
        guard await DamagedMedia.breaks(Paths.mediaURL(short), .sound, from: 0, to: 4) != nil else { return }
        XCTAssertEqual(told, String(format: loc("Left out because the file is damaged: %@"), "“song”"))
    }

    /// A sound cut off or broken in the middle never goes missing from a finished video without a word, not even when
    /// nobody asked before: the export stops, and the file is found.
    func testAnExportNeverSkipsADamagedSoundInSilence() async throws {
        let v = try await video(4), t = try tone(4)
        let settings = ExportSettings(width: 180, height: 320, fps: 30, bitrateMbps: 2, hevc: false)
        for f in [try half(t), try damaged(t)] {
            DamagedMedia.forgetAll()
            var p = project([v])
            p.audio = [sound(f, "song", 0)]
            do {
                let u = try await Exporter().export(project: p, settings: settings) { _ in }
                try? FileManager.default.removeItem(at: u)
                XCTFail("a damaged sound went through in silence")
            } catch {
                XCTAssertTrue(DamagedMedia.isDamage(error), "\(error)")
                let found = await DamagedMedia.find(in: p, near: nil)
                XCTAssertEqual(found.map(\.suspect.owner), [.sound("song")])
            }
        }
    }

    /// A clip the editor found broken in the middle is named before the export too.
    func testAClipFoundBrokenIsNamedBeforeTheExport() async throws {
        let v = try await video(8), bad = try damaged(v)
        var p = project([v, bad])
        let found = await DamagedMedia.find(in: p, near: 8)
        XCTAssertEqual(found.map(\.suspect.owner), [.clip(2)])
        DamagedMedia.handle(found)
        var told = await DamagedMedia.beforeExport(p)
        XCTAssertEqual(told, String(format: loc("Left out because the file is damaged: %@"),
                                    String(format: loc("the picture of clip %lld from %@"), 2, DamagedMedia.clock(found[0].at))))
        // the spot was cut out
        p.clips[1].inPoint = 7
        told = await DamagedMedia.beforeExport(p)
        XCTAssertNil(told)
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
