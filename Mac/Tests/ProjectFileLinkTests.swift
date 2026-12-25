import XCTest
@testable import Bombocut

/// A project as a file from a Mac, where footage can be only linked: the file has the footage itself in it.
final class ProjectFileLinkTests: XCTestCase {
    func testLinkedFootageGoesAlong() async throws {
        let to = FileManager.default.temporaryDirectory.appendingPathComponent("link-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: to, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: to) }
        let film = try await TestMedia.video(seconds: 1), away = to.appendingPathComponent("natoceno.mov"), link = "link-\(UUID().uuidString).mov"
        try FileManager.default.moveItem(at: Paths.mediaURL(film), to: away)
        try FileManager.default.createSymbolicLink(at: Paths.mediaURL(link), withDestinationURL: away)
        defer { TestMedia.remove([link]) }
        let bytes = try Data(contentsOf: away)
        var p = Project(name: "Odkaz")
        p.clips = [Clip(mediaFile: link, sourceDuration: 1), .gap(1)]
        p.overlays = [Overlay.of(Clip(mediaFile: link, sourceDuration: 1), at: 1, canvas: p.canvas.aspect)]
        XCTAssertEqual(ProjectFile.contents(of: p).bytes, Int64(bytes.count), "the size of the footage, not of the link")
        let file = try ProjectFile.pack(p, into: to, progress: Progress(totalUnitCount: 1))
        // on another device
        try FileManager.default.removeItem(at: Paths.mediaURL(link))
        let got = try ProjectFile.unpack(file, progress: Progress(totalUnitCount: 1))
        XCTAssertEqual(try Data(contentsOf: Paths.mediaURL(link)), bytes)
        XCTAssertNil(try? FileManager.default.destinationOfSymbolicLink(atPath: Paths.mediaURL(link).path))
        XCTAssertEqual(got.project, p)
    }

    /// The footage is here as a link to a disk that isn't connected: the file brings it, and a file that can't be opened
    /// leaves the link as it was.
    func testALinkToADiskThatIsAway() async throws {
        let to = FileManager.default.temporaryDirectory.appendingPathComponent("away-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: to, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: to) }
        let film = try await TestMedia.video(seconds: 1), u = Paths.mediaURL(film)
        defer { TestMedia.remove([film]) }
        var p = Project(name: "Disk")
        p.clips = [Clip(mediaFile: film, sourceDuration: 1)]
        let file = try ProjectFile.pack(p, into: to, progress: Progress(totalUnitCount: 1)), bytes = try Data(contentsOf: u)
        func away() throws {
            try FileManager.default.removeItem(at: u)
            try FileManager.default.createSymbolicLink(atPath: u.path, withDestinationPath: "/Volumes/Neni/natoceno.mov")
        }
        try away()
        // (the picture in the file is broken, its checksum doesn't fit)
        var bad = try Data(contentsOf: file)
        let at = try XCTUnwrap(bad.range(of: bytes.prefix(64)))
        for k in 200..<260 { bad[at.lowerBound + k] ^= 0xff }
        let broken = to.appendingPathComponent("broken.bbc")
        try bad.write(to: broken)
        XCTAssertThrowsError(try ProjectFile.unpack(broken, progress: Progress(totalUnitCount: 1)))
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: u.path), "/Volumes/Neni/natoceno.mov")
        _ = try ProjectFile.unpack(file, progress: Progress(totalUnitCount: 1))
        XCTAssertEqual(try Data(contentsOf: u), bytes)
        XCTAssertNotNil(ProjectFile.freeSpace(to))
    }
}
