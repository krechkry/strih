import XCTest
@testable import Bombocut

/// Mac workspace: folders and colors of the project's media (docs/mac.md block 12, 2026-11-30).
final class MediaBinTests: XCTestCase {
    func testMoveBetweenFolders() {
        var b = MediaBin()
        let a = MediaFolder(name: "A"), c = MediaFolder(name: "C")
        b.folders = [a, c]
        b.move("x.mov", to: a.id)
        XCTAssertEqual(b.folder(of: "x.mov"), a.id)
        b.move("x.mov", to: c.id)
        XCTAssertEqual(b.folders[0].files, [])
        XCTAssertEqual(b.folders[1].files, ["x.mov"])
        b.move("x.mov", to: nil)
        XCTAssertNil(b.folder(of: "x.mov"))
    }

    func testSavedWithTheProjectAndLeftOutWhenEmpty() throws {
        var p = Project(name: "bin")
        p.clips = [Clip(mediaFile: "x.mov", sourceDuration: 3)]
        var b = MediaBin()
        b.folders = [MediaFolder(name: "Rozhovory", files: ["x.mov"])]
        b.colors = ["x.mov": MediaColor.green.rawValue]
        p.mediaBin = b
        let back = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(back.mediaBin, b)
        XCTAssertEqual(back.mediaBin?.color(of: "x.mov"), .green)

        p.mediaBin = MediaBin()
        let json = String(data: try JSONEncoder().encode(p), encoding: .utf8) ?? ""
        XCTAssertFalse(json.contains("mediaBin"))
    }

    func testMediaItemsInTimelineOrderWithUses() {
        var p = Project(name: "items")
        p.clips = [Clip(mediaFile: "a.mov", sourceDuration: 4), Clip(mediaFile: "b.mov", sourceDuration: 2),
                   Clip(mediaFile: "a.mov", sourceDuration: 4)]
        let items = p.mediaItems
        XCTAssertEqual(items.map(\.file), ["a.mov", "b.mov"])
        XCTAssertEqual(items[0].uses, 2)
        XCTAssertEqual(items[1].firstUse, 4, accuracy: 0.001)
    }
}
