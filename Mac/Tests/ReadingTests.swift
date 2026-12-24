import AVFoundation
import XCTest
@testable import Bombocut

/// Footage that can't be read: each reason is told apart, and the rest of the video plays on.
@MainActor
final class ReadingTests: XCTestCase {
    private var outside: URL!

    override func setUp() async throws {
        Paths.ensure()
        outside = FileManager.default.temporaryDirectory.appendingPathComponent("venku-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
    }

    /// A clip whose file in Media is only a link to `to`.
    private func linked(_ to: String) async throws -> Clip {
        let name = "odkaz-\(UUID().uuidString).mov"
        try FileManager.default.createSymbolicLink(atPath: Paths.mediaURL(name).path, withDestinationPath: to)
        var c = try await Drawn.clip(to: 2)
        c.id = UUID()
        c.mediaFile = name
        return c
    }

    /// One of each: allowed, not allowed, on a disk that isn't here, gone, and one that is no video.
    private func each() async throws -> (good: Clip, locked: Clip, away: Clip, gone: Clip, broken: Clip) {
        let fm = FileManager.default, film = Paths.mediaURL(try await Drawn.movie())
        let ok = outside.appendingPathComponent("Dobrý.mov"), no = outside.appendingPathComponent("Zamčený.mov"), bad = outside.appendingPathComponent("Rozbitý.mov")
        for u in [ok, no] { try fm.copyItem(at: film, to: u) }
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: no.path)
        try Data("this is no video".utf8).write(to: bad)
        return (try await linked(ok.path), try await linked(no.path), try await linked("/Volumes/Disk co tu není/A/Pryč.mov"), try await linked(outside.path + "/Smazaný.mov"), try await linked(bad.path))
    }

    func testThreeReasonsAreThreeReasons() async throws {
        let c = try await each()
        XCTAssertEqual(Reading.of(c.good.mediaFile), .fine)
        XCTAssertEqual(Reading.of(c.locked.mediaFile), .locked)
        XCTAssertEqual(Reading.of(c.away.mediaFile), .away(disk: "Disk co tu není"))
        XCTAssertEqual(Reading.of(c.gone.mediaFile), .gone)
        XCTAssertEqual(Reading.of("nikdy tu nebyl.mov"), .gone)
        XCTAssertEqual(Reading.of(Clip.gapFile), .fine)
        // the system says of a file nobody may open that it is there
        XCTAssertTrue(FileManager.default.fileExists(atPath: Paths.mediaURL(c.locked.mediaFile).path))
        XCTAssertEqual(Set([Reading.locked, .away(disk: "X"), .gone, .broken].map(\.why)).count, 4)
        XCTAssertEqual(Reading.name(c.locked.mediaFile), "Zamčený")

        var p = Project(name: "Důvody")
        p.clips = [c.good, c.locked, c.away, c.gone, c.broken]
        XCTAssertEqual(Set(p.lost), Set([c.locked, c.away, c.gone].map(\.mediaFile)))
        let all = await Reading.check(p)
        XCTAssertEqual(all, [c.locked.mediaFile: .locked, c.away.mediaFile: .away(disk: "Disk co tu není"), c.gone.mediaFile: .gone, c.broken.mediaFile: .broken])
        // a clip that is off isn't in the video
        p.clips[1].disabled = true
        let less = await Reading.check(p)
        XCTAssertNil(less[c.locked.mediaFile])
    }

    /// Before: one file that can't be opened and there was no video at all.
    func testTheRestOfTheVideoPlays() async throws {
        let c = try await each()
        var p = Project(name: "Zbytek")
        p.canvas = Canvas(ratioW: 16, ratioH: 9)
        p.clips = [c.good, c.locked, c.away, c.gone, c.broken, try await Drawn.clip(320, 180, from: 2, to: 4)]
        // and one that can't be read on a higher track, small in the middle
        var small = c.gone
        small.id = UUID()
        small.transform.scale = 0.4
        p.overlays = [Overlay.of(small, at: 10.4, canvas: p.canvas.aspect)]
        p.normalizeOverlays()
        // and a sound and a picture in the picture nobody can read
        p.audio = [AudioItem(file: c.locked.mediaFile, name: "Zvuk", sourceDuration: 6, start: 0, duration: 4)]
        p.overlays.append(Overlay(kind: .video(file: c.gone.mediaFile, sourceDuration: 2, inPoint: 0), start: 0.5, duration: 1))
        for preview in [true, false] {
            LookStore.shared.update(p.clips)
            CutLive.shared.update(p.clips)
            StackStore.shared.update(p)
            CaptionStore.shared.update(p.captionTracks)
            OverlayStore.shared.update(p)
            let b = try await CompositionBuilder.build(project: p, renderSize: CGSize(width: 480, height: 270), fps: 25, preview: preview, files: preview ? OpenFiles() : nil)
            XCTAssertEqual(b.duration, 12, accuracy: 0.1)
            let g = AVAssetImageGenerator(asset: b.composition)
            g.videoComposition = b.videoComposition
            (g.requestedTimeToleranceBefore, g.requestedTimeToleranceAfter) = (.zero, .zero)
            /// How much of the picture is black, how much nearly white (the words).
            func look(_ t: Double) async throws -> (black: Double, white: Double) {
                let i = try await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image, d = LayerClipTests.pixels(i), n = Double(d.count / 4)
                var black = 0.0, white = 0.0
                for k in stride(from: 0, to: d.count, by: 4) {
                    if d[k] < 12, d[k + 1] < 12, d[k + 2] < 12 { black += 1 }
                    if d[k] > 120, abs(Int(d[k]) - Int(d[k + 1])) < 12, abs(Int(d[k]) - Int(d[k + 2])) < 12 { white += 1 }
                }
                return (black / n, white / n)
            }
            let first = try await look(1), last = try await look(10.2)
            XCTAssertLessThan(first.black, 0.05, "the good clip shows its picture")
            XCTAssertLessThan(last.black, 0.05)
            for (n, t) in [3.0, 5, 7, 9].enumerated() {
                let x = try await look(t)
                XCTAssertGreaterThan(x.black, 0.85, "clip \(n + 2) is black")
                XCTAssertGreaterThan(x.white, 0.004, "with its name")
            }
            // the picture under the small one is still seen around it
            let over = try await look(10.8)
            XCTAssertGreaterThan(over.black, 0.08)
            XCTAssertLessThan(over.black, 0.3)
        }
        XCTAssertEqual(Reading.missed[c.broken.mediaFile], .broken)
        // the same for the pictures a model looks at
        let sheet = try await FrameMaker.sheet(p, at: [1, 3, 9])
        XCTAssertGreaterThan(sheet.count, 3000)
    }

    /// A finished video never has a hole nobody knows of.
    func testNothingIsExportedWithAHole() async throws {
        let c = try await each()
        for (bad, says) in [(c.locked, "isn't allowed to read A2 \"Zamčený\""), (c.away, "\"Disk co tu není\""), (c.gone, "A2 \"Smazaný\": the file isn't where it was"), (c.broken, "A2 \"Rozbitý\": the file is there and can't be played")] {
            var p = Project(name: "Díra")
            p.clips = [c.good, bad]
            do {
                _ = try await Delivery.export(ProjectDoc(p), .preview, to: outside)
                XCTFail("made a video without \(says)")
            } catch { XCTAssertTrue((error as? EditError)?.text.contains(says) == true, "\(error)") }
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: outside.path).allSatisfy { !$0.hasSuffix(".mp4") })
    }

    /// As few folders to pick as make sense.
    func testWhichFolderToPick() {
        XCTAssertEqual(Reading.roots(["/Users/nekdo/Desktop/Foceni/A", "/Users/nekdo/Desktop/Foceni/B/C"]), ["/Users/nekdo/Desktop/Foceni"])
        XCTAssertEqual(Reading.roots(["/Users/nekdo/Desktop/Jedna", "/Users/nekdo/Desktop/Dva"]), ["/Users/nekdo/Desktop/Dva", "/Users/nekdo/Desktop/Jedna"])
        XCTAssertEqual(Reading.roots(["/Volumes/Disk/Akce/K1", "/Volumes/Disk/Akce/K2", "/Volumes/Jiný/Akce"]), ["/Volumes/Disk/Akce", "/Volumes/Jiný/Akce"])
        XCTAssertEqual(Reading.roots(["/Volumes/Disk"]), ["/Volumes/Disk"])
        XCTAssertEqual(Reading.roots([]), [])
        XCTAssertTrue(Reading.isIn("/a/b/c.mov", "/a/b") && !Reading.isIn("/a/bc/c.mov", "/a/b") && Reading.isIn("/private/tmp/a/b.mov", "/tmp/a") && Reading.isIn("/tmp/a/b.mov", "/private/tmp/a"))
    }
}
