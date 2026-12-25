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
        XCTAssertEqual(try ProjectCoder.encode(got.project), try ProjectCoder.encode(p))
    }
}
