import XCTest
@testable import Bombocut

/// Duplicate on the home screen: a separate project with its own id, sharing the media files, and deleting
/// one of the two never takes the other's clips.
@MainActor
final class ProjectDuplicateTests: XCTestCase {
    func testDuplicateIsIndependent() throws {
        let store = ProjectStore()
        let file = "dup-test-" + UUID().uuidString + ".mov"
        let url = Paths.mediaURL(file)
        try Data("x".utf8).write(to: url)
        // old enough that cleanupMedia would take it once no project uses it
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-3600)], ofItemAtPath: url.path)
        defer { try? FileManager.default.removeItem(at: url) }

        var p = Project(name: "Dup test")
        p.clips = [Clip(mediaFile: file, sourceDuration: 2)]
        store.save(p)

        let c = store.duplicate(p)
        XCTAssertNotEqual(c.id, p.id)
        XCTAssertEqual(c.name, String.localizedStringWithFormat(loc("%@ copy"), "Dup test"))
        XCTAssertEqual(c.clips.map(\.mediaFile), [file])
        XCTAssertFalse(CloudBackup.shared.isSynced(c.id) && !CloudBackup.enabled)
        XCTAssertTrue(FileManager.default.fileExists(atPath: Paths.projects.appendingPathComponent(c.id.uuidString + ".json").path))

        // deleting the original keeps the copy and its media
        store.delete(p)
        XCTAssertNil(store.projects.first { $0.id == p.id })
        XCTAssertNotNil(store.projects.first { $0.id == c.id })
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        store.load()
        XCTAssertNotNil(store.projects.first { $0.id == c.id })

        // the last one gone, the media goes too
        store.delete(c)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }
}
