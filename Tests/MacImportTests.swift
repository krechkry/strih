import XCTest
@testable import Bombocut

/// Mac: folders from the Finder and the time to the frame (docs/mac.md "Audit 1.5.2").
@MainActor
final class MacImportTests: XCTestCase {
    func testFolderGivesItsMediaInFinderOrder() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("folder-\(UUID().uuidString)", isDirectory: true)
        let sub = dir.appendingPathComponent("B roll", isDirectory: true)
        try fm.createDirectory(at: sub, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        for n in ["clip 10.mov", "clip 2.mov", "notes.txt", ".hidden.mov", "song.mp3", "photo.jpg", "old.avi"] {
            try Data([1]).write(to: dir.appendingPathComponent(n))
        }
        try Data([1]).write(to: sub.appendingPathComponent("drone.mp4"))
        let single = fm.temporaryDirectory.appendingPathComponent("one.mov")
        let got = FolderFiles.expand([single, dir]).map(\.lastPathComponent)
        XCTAssertEqual(got.first, "one.mov")
        XCTAssertEqual(got.dropFirst().filter { $0.hasPrefix("clip") }, ["clip 2.mov", "clip 10.mov"])
        XCTAssertEqual(Set(got), ["one.mov", "clip 2.mov", "clip 10.mov", "song.mp3", "photo.jpg", "old.avi", "drone.mp4"])
        XCTAssertEqual(FolderFiles.expand([single]), [single], "files alone stay as they were picked")
    }

    func testTimecode() {
        XCTAssertEqual(Fmt.timecode(0, fps: 30), "00:00:00:00")
        XCTAssertEqual(Fmt.timecode(2.2, fps: 30), "00:00:02:06")
        XCTAssertEqual(Fmt.timecode(3661.5, fps: 24), "01:01:01:12")
        // every frame has its own number, also when the time was worked out from it
        for fps in [24.0, 25, 30, 50, 60] {
            for n in 0..<Int(fps * 3) {
                XCTAssertEqual(Fmt.timecode(Double(n) / fps, fps: fps), String(format: "00:00:%02d:%02d", n / Int(fps), n % Int(fps)))
            }
        }
    }
}
