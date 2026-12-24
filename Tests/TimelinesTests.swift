import XCTest
@testable import Bombocut

/// More timelines in one project (Mac 2.0): the file stays one a phone can open, edit and save without losing any.
final class TimelinesTests: XCTestCase {
    private func clip(_ file: String, _ length: Double = 4) -> Clip { Clip(mediaFile: file, sourceDuration: length) }

    /// The long cut lying, a short out of it standing with footage of its own, and an empty one.
    private func project() -> (p: Project, short: UUID, empty: UUID) {
        var p = Project(name: "Rozhovor")
        p.canvas = Canvas(ratioW: 16, ratioH: 9)
        p.clips = [clip("a.mov"), clip("b.mov")]
        var short = Project(name: "")
        short.clips = [clip("a.mov", 2), clip("only-in-short.mov")]
        short.audio = [AudioItem(file: "only-in-short.m4a", name: "Hudba", sourceDuration: 9, start: 0, duration: 3)]
        let (a, b) = (UUID(), UUID())
        p.put(OtherTimeline(tab: TimelineTab(id: a, name: "Short", named: true), video: short), at: 1, mine: "Na šířku")
        p.put(OtherTimeline(tab: TimelineTab(id: b, name: "Na výšku"), video: Project(name: "")), at: 2, mine: "x")
        return (p, a, b)
    }

    func testHoldingAnotherOneAndBackChangesNothing() throws {
        let (p, short, empty) = project()
        XCTAssertEqual(p.timelineIDs, [p.id, short, empty])
        var q = p
        XCTAssertTrue(q.hold(short))
        XCTAssertEqual(q.clips.map(\.mediaFile), ["a.mov", "only-in-short.mov"])
        XCTAssertEqual(q.canvas.aspect, 9.0 / 16, accuracy: 0.001)
        XCTAssertEqual([q.id.uuidString, q.name], [p.id.uuidString, p.name])
        XCTAssertEqual(q.timelineIDs, p.timelineIDs, "the row stays as it is")
        XCTAssertEqual(q.mediaFiles, p.mediaFiles)
        XCTAssertTrue(q.hold(empty))
        XCTAssertFalse(q.hold(UUID()))
        q.holdFirst()
        XCTAssertEqual(q, p)
    }

    func testRowEdits() throws {
        var (p, short, empty) = project()
        p.move(timeline: empty, to: 0)
        XCTAssertEqual(p.timelineIDs, [empty, p.id, short])
        XCTAssertEqual(p.timelineID, p.id)
        p.call(timeline: short, "Reel")
        XCTAssertEqual(p.timelines?.row.map(\.name), ["Na výšku", "Na šířku", "Reel"])
        p.hold(short)
        let out = try XCTUnwrap(p.drop(short))
        XCTAssertEqual(out.at, 2)
        XCTAssertEqual(p.timelineID, p.id, "the one beside it is held")
        XCTAssertFalse(p.mediaFiles.contains("only-in-short.mov"))
        _ = p.drop(empty)
        XCTAssertNil(p.timelines, "a project like any other again")
        XCTAssertNil(p.drop(p.id), "the last one stays")
    }

    func testTheOnlyOneCanHaveAName() throws {
        var p = Project(name: "Rozhovor")
        let was = p
        p.call(timeline: p.id, "Film")
        XCTAssertEqual(p.timelines?.row.map(\.name), ["Film"])
        XCTAssertFalse(p.hasMoreTimelines)
        XCTAssertEqual(try ProjectCoder.decode(Project.self, from: ProjectCoder.encode(p)), p)
        p.call(timeline: p.id, "Na výšku", named: false)
        XCTAssertEqual(p, was, "without a name of its own nothing is written down")
    }

    /// The size and frame rate belong to one timeline, and a project where nobody picked any is saved as it always was.
    func testSizeOfEach() throws {
        var (p, short, _) = project()
        XCTAssertFalse(String(data: try ProjectCoder.encode(p), encoding: .utf8)!.contains("videoSize"))
        p.videoSize = VideoSize(side: 2160, fps: 50)
        p.hold(short)
        XCTAssertNil(p.videoSize)
        p.videoSize = VideoSize(side: nil, fps: 60)
        p.holdFirst()
        XCTAssertEqual(p.videoSize?.side, 2160)
        let back = try ProjectCoder.decode(Project.self, from: ProjectCoder.encode(p))
        XCTAssertEqual(back, p)
        XCTAssertEqual(back.holding(short)?.videoSize?.fps, 60)
        XCTAssertNil(VideoSize(side: nil, fps: nil))
        // nonsense in a file is no size
        let bad = try JSONDecoder().decode(VideoSize.self, from: Data(#"{"side":-3,"fps":"x"}"#.utf8))
        XCTAssertNil(bad.side)
        XCTAssertNil(bad.fps)
    }

    func testFileRoundTrip() throws {
        let (p, _, _) = project()
        let back = try ProjectCoder.decode(Project.self, from: ProjectCoder.encode(p))
        XCTAssertEqual(back, p)
        XCTAssertFalse(back.isSealed)
        XCTAssertEqual(back.missingFiles, 4)
        // a project with one timeline has the same file as before
        XCTAssertFalse(String(decoding: try ProjectCoder.encode(Project(name: "x")), as: UTF8.self).contains("timelines"))
    }

    /// An app that doesn't know the field (every iPhone and Android before this) opens it, edits it and saves it.
    func testAppThatDoesNotKnowThem() throws {
        let (p, _, _) = project()
        let file = String(decoding: try ProjectCoder.encode(p), as: UTF8.self), other = file.replacingOccurrences(of: "\"timelines\":", with: "\"timelinesUnknown\":")
        XCTAssertNotEqual(file, other)
        var old = try ProjectCoder.decode(Project.self, from: Data(other.utf8))
        XCTAssertNil(old.timelines)
        XCTAssertFalse(old.isSealed)
        old.clips.removeLast()
        old.name = "Upraveno v telefonu"
        // (what it finds among the texts keeps the files of the other timelines from being cleaned up)
        let texts = try XCTUnwrap(Mentions.texts(in: ProjectCoder.encode(old)))
        XCTAssertEqual(Mentions.files(["only-in-short.mov", "only-in-short.m4a", "nobody.mov"], in: texts, loosely: false), ["only-in-short.mov", "only-in-short.m4a"])
        let saved = String(decoding: try ProjectCoder.encode(old), as: UTF8.self).replacingOccurrences(of: "\"timelinesUnknown\":", with: "\"timelines\":")
        let back = try ProjectCoder.decode(Project.self, from: Data(saved.utf8))
        XCTAssertEqual(back.timelines, p.timelines)
        XCTAssertEqual(back.clips.map(\.mediaFile), ["a.mov"])
        XCTAssertEqual(back.name, "Upraveno v telefonu")
    }

    /// This version on a phone: a rename, an edit and a copy of the project keep all of them.
    func testThisVersionKeepsThem() throws {
        var (p, _, _) = project()
        let row = p.timelines
        p.clips.swapAt(0, 1)
        p.name = "Jinak"
        XCTAssertEqual(try ProjectCoder.decode(Project.self, from: ProjectCoder.encode(p)).timelines, row)
        XCTAssertEqual(p.editableCopy(name: "Kopie")?.timelines, row)
    }

    /// What this version can't read in another timeline stays in the file.
    func testUnknownInsideAnother() throws {
        let (p, short, _) = project()
        let file = String(decoding: try ProjectCoder.encode(p), as: UTF8.self).replacingOccurrences(of: "\"tab\":{", with: "\"tab\":{\"colorOfTab\":7,")
        var q = try ProjectCoder.decode(Project.self, from: Data(file.utf8))
        q.hold(short)
        q.holdFirst()
        XCTAssertEqual(String(decoding: try ProjectCoder.encode(q), as: UTF8.self).components(separatedBy: "\"colorOfTab\":7").count, 3)
    }
}
