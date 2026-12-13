import XCTest
@testable import Bombocut

/// Mac 1.4.1 02 (Krystof 2026-12-13: 62 old .avi files from a camera "got stuck at 100 %"): a whole batch of old
/// camera files converts, every row ends ticked, and the Mac converts several at once.
@MainActor
final class LegacyBatchTests: XCTestCase {
    /// A late progress report never turns a finished row back into "working".
    func testFinishedRowStaysFinished() async throws {
        let w = WorkSteps(title: "Importing media", steps: ["a.avi", "b.avi"])
        w.done(0, "Converted")
        w.update(0, "Converting · 100 %", progress: 1)
        w.failed(1, "nope")
        w.update(1, "Converting · 40 %", progress: 0.4)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(w.steps[0].state, .done)
        XCTAssertEqual(w.steps[1].state, .failed)
        XCTAssertEqual(w.finished, 2)
    }

    func testMacConvertsSeveralAtOnce() {
        if Device.mac {
            XCTAssertGreaterThanOrEqual(Media.conversionsAtOnce, 2)
            XCTAssertLessThanOrEqual(Media.conversionsAtOnce, 4)
        } else {
            XCTAssertEqual(Media.conversionsAtOnce, 1)
        }
    }

    /// A folder of old camera files (`BOMBOCUT_AVI_BATCH`, e.g. made by a script): all of them come in, each row
    /// ticked, and how long it took one by one and all together (printed for docs/decisions.md).
    func testBatchOfOldCameraFiles() async throws {
        guard let dir = ProcessInfo.processInfo.environment["BOMBOCUT_AVI_BATCH"] else {
            throw XCTSkip("No batch folder (BOMBOCUT_AVI_BATCH)")
        }
        let files = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: dir), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension.lowercased() == "avi" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard !files.isEmpty else { throw XCTSkip("No .avi files in \(dir)") }

        // one by one (how it was before)
        var t0 = Date()
        for u in files {
            let r = try await LegacyVideo.convert(u) { _ in }
            try? FileManager.default.removeItem(at: r.url)
        }
        let serial = Date().timeIntervalSince(t0)

        // the import itself: several at once on the Mac, every row ticked
        let w = Media.importSteps(files)
        t0 = Date()
        let r = await Media.importFiles(files, work: w)
        let batch = Date().timeIntervalSince(t0)
        defer { for u in r.urls { try? FileManager.default.removeItem(at: u) } }
        XCTAssertEqual(r.urls.count, files.count, "\(r.problems)")
        XCTAssertEqual(w.finished, files.count)
        XCTAssertTrue(w.steps.allSatisfy { $0.state == .done }, "\(w.steps.map(\.state))")
        print(String(format: "AVI batch: %d files, one by one %.1f s, %d at once %.1f s", files.count, serial,
                     Media.conversionsAtOnce, batch))
    }
}

/// Mac 1.4.1 02 (Krystof: old files could only be imported, not dragged in from the Finder): a dragged old camera
/// file comes through the drop like a modern one, and is then converted.
final class LegacyDropTests: XCTestCase {
    func testDroppedOldCameraFileIsFound() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("drop-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for name in ["MOVI0005.avi", "00001.MTS", "clip.mkv", "clip.mp4"] {
            let u = dir.appendingPathComponent(name)
            try Data("RIFF....AVI LIST".utf8).write(to: u)
            let p = try XCTUnwrap(NSItemProvider(contentsOf: u))
            print("drop types \(name): \(p.registeredTypeIdentifiers)")
            let got = await FileDrop.urls(from: [p])
            XCTAssertEqual(got.count, 1, "\(name): \(p.registeredTypeIdentifiers)")
            XCTAssertEqual(got.first?.lastPathComponent, name)
            if let g = got.first { XCTAssertFalse(FileDrop.isSound(g), name) }
        }
    }
}
