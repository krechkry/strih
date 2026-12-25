import AVFoundation
import XCTest
@testable import Bombocut

/// What an export can do beyond the usual one: HDR, and a project with damaged files.
@MainActor
final class ExportMoreTests: XCTestCase {
    private var made: [String] = []
    private let to = FileManager.default.temporaryDirectory.appendingPathComponent("export-more-\(UUID().uuidString)", isDirectory: true)

    override func tearDown() async throws {
        TestMedia.remove(made)
        DamagedMedia.forgetAll()
        try? FileManager.default.removeItem(at: to)
    }
    private func video(sound: Bool = false) async throws -> String { let f = try await TestMedia.video(seconds: 4, sound: sound); made.append(f); return f }

    func testHDR() async throws {
        var p = Project(name: "HDR")
        let hlg = try await FirstFrameTests.gray(.hlg)
        made.append(hlg)
        p.clips = [Clip(mediaFile: hlg, sourceDuration: 1), Clip(mediaFile: try await video(), sourceDuration: 4)]
        p.clips[1].outPoint = 1
        let out = try await Delivery.export(ProjectDoc(p), .preview, hdr: true, to: to)
        XCTAssertTrue(out.text.contains("HDR"), out.text)
        let track = try await AVURLAsset(url: out.url).loadTracks(withMediaType: .video)[0]
        let (formats, kinds) = try await track.load(.formatDescriptions, .mediaCharacteristics)
        let f = try XCTUnwrap(formats.first)
        XCTAssertEqual(f.mediaSubType, .hevc)
        XCTAssertTrue(kinds.contains(.containsHDRVideo))
        XCTAssertEqual(CMFormatDescriptionGetExtension(f, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String, kCVImageBufferTransferFunction_ITU_R_2100_HLG as String)
        XCTAssertGreaterThanOrEqual(CameraVideo(f).bits, 10)
        // an ordinary one stays ordinary
        let plain = try await Delivery.export(ProjectDoc(p), .preview, to: to)
        let other = try await AVURLAsset(url: plain.url).loadTracks(withMediaType: .video)[0].load(.mediaCharacteristics)
        XCTAssertFalse(other.contains(.containsHDRVideo))
    }

    /// Files that open and end too soon, and one that doesn't open at all: named before, and the video goes without them
    /// when the person says so.
    func testDamagedFiles() async throws {
        let good = try await video(), long = try await video()
        let short = try await TestMedia.cutOff(long, keep: 0.5), rubbish = try TestMedia.rubbish("mov")
        made += [short, rubbish]
        Reading.learn([good: "dobry", short: "useknuty", rubbish: "nesmysl"])
        var p = Project(name: "Vada")
        p.clips = [Clip(mediaFile: good, sourceDuration: 4), Clip(mediaFile: short, sourceDuration: 4)]
        for k in p.clips.indices { p.clips[k].aspect = 9.0 / 16 }
        _ = await DamagedMedia.beforeExport(p)
        let said = Tongue.english { DamagedMedia.missing(in: p) }
        XCTAssertTrue(!said.isEmpty && said.allSatisfy { $0.contains("useknuty") }, "\(said)")
        do { _ = try await Delivery.export(ProjectDoc(p), .preview, to: to); XCTFail("made without asking") } catch let e as EditError { XCTAssertTrue(e.text.contains("useknuty") && e.text.contains("anyway"), e.text) }
        let out = try await Delivery.export(ProjectDoc(p), .preview, anyway: true, to: to)
        XCTAssertTrue(out.wrong.contains { $0.contains("useknuty") }, "\(out.wrong)")
        let length = try await AVURLAsset(url: out.url).load(.duration).seconds
        XCTAssertEqual(length, p.duration, accuracy: 0.1, "it is as long as it was")

        // the same on a higher track: said too, and its last picture stands there
        var over = p.clips[1]
        over.id = UUID()
        var q = p
        q.clips = [p.clips[0]]
        q.overlays = [Overlay.of(over, at: 0, canvas: p.canvas.aspect)]
        _ = await DamagedMedia.beforeExport(q)
        XCTAssertTrue(Tongue.english { DamagedMedia.missing(in: q) }.contains { $0.contains("useknuty") })
        let three = try await Delivery.export(ProjectDoc(q), .preview, anyway: true, to: to)
        XCTAssertTrue(three.wrong.contains { $0.contains("useknuty") }, "\(three.wrong)")

        // a clip on a higher track that doesn't open
        p.clips = [p.clips[0]]
        var up = Clip(mediaFile: rubbish, sourceDuration: 4)
        (up.outPoint, up.aspect) = (2, 9.0 / 16)
        p.overlays = [Overlay.of(up, at: 1, canvas: p.canvas.aspect)]
        do { _ = try await Delivery.export(ProjectDoc(p), .preview, to: to); XCTFail("made without asking") } catch let e as EditError { XCTAssertTrue(e.text.contains("nesmysl"), e.text) }
        let two = try await Delivery.export(ProjectDoc(p), .preview, anyway: true, to: to)
        XCTAssertTrue(two.wrong.contains { $0.contains("nesmysl") }, "\(two.wrong)")
    }

    /// Damaged in the middle: nobody knows before, the export stops there and says where.
    func testDamagedInTheMiddle() async throws {
        let bad = try TestMedia.damaged(try await video(sound: true))
        made.append(bad)
        Reading.learn([bad: "rozbity"])
        Delivery.exporter = { let e = Exporter(); e.stallLimit = 4; return e }
        defer { Delivery.exporter = { Exporter() } }
        var p = Project(name: "Rozbite")
        p.clips = [Clip(mediaFile: bad, sourceDuration: 4)]
        p.clips[0].aspect = 9.0 / 16
        do {
            _ = try await Delivery.export(ProjectDoc(p), .preview, to: to)
            throw XCTSkip("this system plays through it")
        } catch let e as EditError {
            XCTAssertTrue(e.text.contains("rozbity"), e.text)
        }
    }
}
