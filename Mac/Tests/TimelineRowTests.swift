import AVFoundation
import XCTest
@testable import Bombocut

/// More timelines in one project: every one has its own way back, what belongs to all of them goes back from anywhere, and
/// a copy in another shape is a timeline of its own.
@MainActor
final class TimelineRowTests: XCTestCase {
    private var store: DocStore!, spoke = false

    override func tearDown() async throws { Tongue.czech = spoke }
    override func setUp() async throws {
        (spoke, Tongue.czech) = (Tongue.czech, true)
        store = DocStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("edits-" + UUID().uuidString))
        for u in Folders.children(of: Paths.projects) { try? FileManager.default.removeItem(at: u) }
    }

    private func same(_ a: Project, _ b: Project, _ line: UInt = #line) {
        var a = a
        a.modified = b.modified
        XCTAssertEqual(a, b, line: line)
    }
    private func copy(_ d: ProjectDoc, _ name: String = "Short") -> OtherTimeline { OtherTimeline(tab: TimelineTab(id: UUID(), name: name, named: true), video: d.project.alone.renewed()) }

    // MARK: The way back

    func testEveryTimelineGoesBackByItself() throws {
        var d = EditTests.doc()
        let main = d.timeline, was = d.project, ids = d.project.clips.map(\.id)
        try d.perform([.volume(clip: ids[0], to: 0.5)], what: "hlasitost")
        let t = copy(d)
        try d.turn(.put(t, at: 1, hold: true), what: "Nová timeline")
        XCTAssertEqual(d.timeline, t.id)
        XCTAssertEqual(d.project.tabs.map(\.name), ["Na výšku", "Short"])
        let first = d.project.clips[0].id
        XCTAssertFalse(ids.contains(first), "a copy has clips of its own")
        try d.perform([.delete(clip: first)], what: "kratší")
        try d.perform([.volume(clip: d.project.clips[0].id, to: 0.1)], what: "tišší")
        XCTAssertTrue(d.look(at: main))
        XCTAssertEqual(d.project.clips.map(\.id), ids, "the other one is as it was")
        XCTAssertEqual(d.undoWhat, "hlasitost")
        // back on the first one: nothing of the other one changes, and it isn't taken away
        XCTAssertEqual(try d.undo(), "hlasitost")
        same(d.project.alone, was)
        XCTAssertNil(d.undoWhat)
        XCTAssertFalse(d.canUndo)
        XCTAssertEqual(d.project.timelineIDs, [main, t.id])
        XCTAssertTrue(d.look(at: t.id))
        XCTAssertEqual(d.project.clips.count, 2)
        XCTAssertNil(d.redoWhat, "what was taken back elsewhere isn't done again here")
        XCTAssertEqual(try d.undo(), "tišší")
        XCTAssertEqual(try d.undo(), "kratší")
        XCTAssertEqual(d.project.clips.map(\.id), t.video.clips.map(\.id))
        // the last step of a new one is that it was made
        XCTAssertEqual(try d.undo(), "Nová timeline")
        XCTAssertNil(d.project.timelines)
        XCTAssertEqual(d.timeline, main)
        XCTAssertEqual(try d.redo(), "Nová timeline")
        XCTAssertEqual(d.timeline, t.id)
        XCTAssertEqual(try d.redo(), "kratší")
        XCTAssertEqual(try d.redo(), "tišší")
        XCTAssertEqual(d.project.clips[0].volume, 0.1)
        d.look(at: main)
        XCTAssertEqual(try d.redo(), "hlasitost")
        XCTAssertEqual(d.project.clips[0].volume, 0.5)
    }

    func testDeletedOneComesBackWithItsSteps() throws {
        var d = EditTests.doc()
        let main = d.timeline, t = copy(d)
        try d.turn(.put(t, at: 1, hold: true), what: "nová")
        try d.perform([.delete(clip: d.project.clips[0].id)], what: "kratší")
        let had = d.project
        try d.turn(.drop(t.id), what: "smazat timeline")
        XCTAssertEqual(d.timeline, main)
        XCTAssertNil(d.project.timelines)
        XCTAssertEqual(d.undoWhat, "smazat timeline")
        // an edit in between goes first, as anywhere
        try d.perform([.volume(clip: d.project.clips[0].id, to: 0.3)], what: "hlasitost")
        XCTAssertEqual(try d.undo(), "hlasitost")
        XCTAssertEqual(try d.undo(), "smazat timeline")
        same(d.project, had)
        XCTAssertEqual(try d.undo(), "kratší")
        XCTAssertEqual(d.project.clips.count, 3)
        // deleted from another one it comes back there without taking the person away
        d.look(at: main)
        try d.turn(.drop(t.id), what: "smazat timeline")
        try d.undo()
        XCTAssertEqual(d.timeline, main)
        XCTAssertEqual(d.project.timelineIDs, [main, t.id])
        XCTAssertEqual(try d.redo(), "smazat timeline")
        XCTAssertThrowsError(try d.turn(.drop(main), what: "x")) { XCTAssertTrue(($0 as? EditError)?.text.isEmpty == false) }
    }

    func testNamesAndOrder() throws {
        var d = EditTests.doc()
        let main = d.timeline
        let a = NewTimeline.empty(in: d)
        try d.turn(.put(a, at: 1, hold: false), what: "a")
        let b = NewTimeline.empty(in: d, shape: Canvas(ratioW: 16, ratioH: 9), name: "Dlouhá")
        try d.turn(.put(b, at: 2, hold: false), what: "b")
        XCTAssertEqual(d.project.tabs.map(\.name), ["Na výšku", "Na výšku 2", "Dlouhá"])
        try d.turn(.move(b.id, 0), what: "pořadí")
        try d.turn(.name(b.id, "Film", named: true), what: "jméno")
        XCTAssertEqual(d.project.timelineIDs, [b.id, main, a.id])
        XCTAssertEqual(try d.project.timeline(called: "film").id, b.id)
        XCTAssertEqual(try d.project.timeline(called: "3").id, a.id)
        XCTAssertThrowsError(try d.project.timeline(called: "nic"))
        XCTAssertEqual(try d.undo(), "jméno")
        XCTAssertEqual(try d.undo(), "pořadí")
        XCTAssertEqual(d.project.tabs.map(\.name), ["Na výšku", "Na výšku 2", "Dlouhá"])
        // a name from the shape goes with the shape, one from a person stays
        d.look(at: a.id)
        try d.perform([.canvas(Canvas(ratioW: 1, ratioH: 1))], what: "tvar")
        XCTAssertEqual(d.project.timelineName, "Čtverec")
        try d.undo()
        XCTAssertEqual(d.project.timelineName, "Na výšku 2")
        d.look(at: b.id)
        try d.perform([.canvas(Canvas(ratioW: 1, ratioH: 1))], what: "tvar")
        XCTAssertEqual(d.project.timelineName, "Dlouhá")
    }

    /// Folders and the name of the project belong to all timelines.
    func testTheOnlyOneIsRenamed() throws {
        var d = EditTests.doc()
        let was = d.project
        try d.turn(.name(d.timeline, "Film", named: true), what: "jméno")
        XCTAssertEqual(d.project.tabs.map(\.name), ["Film"])
        try d.perform([.canvas(Canvas(ratioW: 1, ratioH: 1))], what: "tvar")
        XCTAssertEqual(d.project.timelineName, "Film")
        try d.undo()
        XCTAssertEqual(try d.undo(), "jméno")
        same(d.project, was)
        XCTAssertEqual(try d.redo(), "jméno")
        // the next one lies beside it, and it keeps its name
        try d.turn(.put(NewTimeline.empty(in: d), at: 1, hold: false), what: "nová")
        XCTAssertEqual(d.project.tabs.map(\.name), ["Film", "Na výšku"])
    }

    /// Resolution and frame rate: each timeline has its own, a copy takes them along, a step back takes them back.
    func testSizeOfEveryTimeline() async throws {
        var d = EditTests.doc()
        let main = d.timeline
        try d.perform([.size(side: 2160, fps: 50)], what: "rozlišení")
        XCTAssertEqual(d.log.last?.touches, [.project])
        let t = try await NewTimeline.copy(of: d)
        try d.turn(.put(t, at: 1, hold: true), what: "nová")
        XCTAssertEqual(d.project.videoSize?.said, "2160p, 50 fps")
        try d.perform([.size(side: nil, fps: 25)], what: "snímky")
        XCTAssertEqual(d.project.videoSize?.said, "25 fps")
        d.look(at: main)
        XCTAssertEqual(d.project.videoSize?.said, "2160p, 50 fps")
        XCTAssertTrue(DocText(doc: d).timelines().contains("made in 2160p, 50 fps"))
        XCTAssertEqual(try d.undo(), "rozlišení")
        XCTAssertNil(d.project.videoSize)
        try d.perform([.size(side: 1080, fps: nil)], what: "a"); try d.perform([.size(side: nil, fps: nil)], what: "b")
        XCTAssertNil(d.project.videoSize, "nothing picked, nothing saved")
        XCTAssertThrowsError(try d.perform([.size(side: 333, fps: nil)], what: "x"))
        XCTAssertThrowsError(try d.perform([.size(side: nil, fps: 0)], what: "x"))
    }

    func testSizeByTheFootage() {
        var p = Project(name: "x")
        p.clips = [Clip(mediaFile: "a", sourceDuration: 3), Clip(mediaFile: "b", sourceDuration: 9)]
        let f = VideoSize.facts(p, ["a": (2160, 50), "b": (720, 23.98)])
        XCTAssertEqual([Double(f.short), f.fps], [2160, 23.976])
        XCTAssertEqual([VideoSize.most(720), VideoSize.most(1600), VideoSize.most(3000)], [1080, 1600, 2160])
        XCTAssertEqual([VideoSize.rate(23.976), VideoSize.rate(23.976, czech: true), VideoSize.rate(25)], ["23.98", "23,98", "25"])
        XCTAssertEqual(VideoSize.facts(Project(name: ""), [:]).short, 1080)
    }

    /// A phone that doesn't know the size or the name of the only timeline sends the project back without them.
    func testAPhoneThatDropsTheSize() throws {
        var d = EditTests.doc()
        try d.perform([.size(side: 2160, fps: 50)], what: "rozlišení")
        try d.turn(.name(d.timeline, "Film", named: true), what: "jméno")
        var back = d.project
        (back.videoSize, back.timelines) = (nil, nil)
        back.clips[0].volume = 0.2
        d.takeChanges(from: back)
        XCTAssertEqual(d.project.clips[0].volume, 0.2)
        XCTAssertEqual(d.project.videoSize?.said, "2160p, 50 fps")
        XCTAssertEqual(d.project.timelineName, "Film")
    }

    /// Another file under the same name is measured again, and one that can't be read isn't guessed.
    func testFootageThatChanges() async throws {
        let a = try await AssistantTests.movie(), f = "\(UUID().uuidString).mov", at = Paths.mediaURL(f)
        defer { try? FileManager.default.removeItem(at: at) }
        var p = Project(name: "x")
        p.clips = [Clip(mediaFile: f, sourceDuration: 8)]
        var now = await Delivery.known(p)
        XCTAssertNil(now)
        try FileManager.default.createSymbolicLink(at: at, withDestinationURL: Paths.mediaURL(a))
        now = await Delivery.known(p)
        XCTAssertNotNil(now)
        try FileManager.default.removeItem(at: at)
        now = await Delivery.known(p)
        XCTAssertNil(now)
    }

    func testWhatBelongsToAll() throws {
        var d = EditTests.doc()
        let main = d.timeline, t = copy(d)
        try d.turn(.put(t, at: 1, hold: false), what: "nová")
        try d.change("přejmenovat") { $0.name = "Jinak" }
        d.arrange("pojmenovat") { $0.names["m.m4a"] = "Klavír" }
        XCTAssertEqual(d.project.videos.map { $0.audio[0].name }, ["hudba", "hudba"], "it is called something else on the timeline")
        d.look(at: t.id)
        XCTAssertEqual(d.project.name, "Jinak")
        try d.perform([.volume(clip: d.project.clips[0].id, to: 0.2)], what: "tady")
        XCTAssertEqual(try d.undo(), "tady")
        XCTAssertEqual(d.project.name, "Jinak", "a step of one timeline leaves the name of the project")
        XCTAssertEqual(try d.undo(), "pojmenovat")
        XCTAssertNil(d.shelf.names["m.m4a"])
        XCTAssertEqual(try d.undo(), "přejmenovat")
        XCTAssertEqual(d.project.name, "Zkouška")
        XCTAssertEqual(d.timeline, t.id)
        XCTAssertEqual(try d.redo(), "přejmenovat")
        d.look(at: main)
        XCTAssertEqual(try d.redo(), "pojmenovat")
        XCTAssertEqual([d.project.name, d.shelf.names["m.m4a"]], ["Jinak", "Klavír"])
    }

    func testAModelWorksOnItsOwnTimeline() throws {
        var d = EditTests.doc()
        let m = Who.model("claude"), main = d.timeline, ids = d.project.clips.map(\.id), base = d.rev
        let j = d.begin("short", by: m), t = copy(d)
        try d.turn(.put(t, at: 1, hold: false), what: "Short", who: m, job: j)
        d.look(at: t.id)
        try d.perform([.delete(clip: d.project.clips[2].id)], what: "kratší", who: m, job: j)
        try d.perform([.delete(clip: d.project.clips[1].id)], what: "ještě kratší", who: m, job: j)
        d.look(at: main)
        XCTAssertFalse(d.canUndo, "the person's timeline has nothing of it")
        // the person works on the first one meanwhile: that isn't in the model's way on the other one
        try d.perform([.volume(clip: ids[0], to: 0.2)], what: "ruka")
        d.look(at: t.id)
        XCTAssertNoThrow(try d.perform([.cut(media: "a.mov", from: 3, to: 5)], what: "střih", who: m, job: j, base: base))
        XCTAssertEqual(d.lastJob(on: t.id), j)
        d.look(at: main)
        XCTAssertThrowsError(try d.perform([.volume(clip: ids[0], to: 0.9)], what: "x", who: m, job: j, base: base), "here it is")
        // the whole job goes back, the timeline it made with it, and the person's edit stays
        try d.undo(job: j)
        XCTAssertNil(d.project.timelines)
        XCTAssertEqual(d.project.clips[0].volume, 0.2)
        XCTAssertEqual(d.timeline, main)
        // and forward again, all of it
        XCTAssertNotNil(d.redoWhat)
        try d.redo()
        XCTAssertEqual(d.project.timelineIDs, [main, t.id])
        d.look(at: t.id)
        XCTAssertEqual(d.project.clips.count, 2)
        // for the model a step is one edit
        try d.undo()
        XCTAssertNil(d.project.timelines)
    }

    func testProposalAndLockStayOnTheirTimeline() throws {
        var d = EditTests.doc()
        let main = d.timeline, t = copy(d)
        try d.turn(.put(t, at: 1, hold: true), what: "nová")
        let c = d.project.clips[0].id
        let p = try d.propose("tišší", base: d.rev, [("ticho", .volume(clip: c, to: 0.1))], by: .model("m"))
        d.look(at: main)
        try d.lock("a.mov", 0, 5, why: "nech to")
        XCTAssertEqual(try d.result(of: p.id).project.clips[0].volume, 0.1)
        XCTAssertEqual(try d.accept(p.id).done, ["e1"], "it is locked on the other one only")
        XCTAssertEqual(d.timeline, main)
        XCTAssertEqual(d.project.clips[0].volume, 1)
        XCTAssertThrowsError(try d.perform([.cut(media: "a.mov", from: 1, to: 2)], what: "x"))
        d.look(at: t.id)
        XCTAssertEqual(d.project.clips[0].volume, 0.1)
        XCTAssertNoThrow(try d.perform([.cut(media: "a.mov", from: 1, to: 2)], what: "x"))
    }

    func testBackToAVersionOfAll() throws {
        var d = EditTests.doc()
        let main = d.timeline, t = copy(d), u = copy(d, "Druhý")
        try d.turn(.put(t, at: 1, hold: false), what: "nová")
        let v = d.keep("verze"), kept = d.project
        try d.perform([.volume(clip: d.project.clips[0].id, to: 0.4)], what: "tady")
        d.look(at: t.id)
        try d.perform([.delete(clip: d.project.clips[0].id)], what: "tam")
        try d.turn(.put(u, at: 2, hold: false), what: "další")
        let late = d.project
        try d.goBack(to: v, kept)
        d.look(at: main)
        same(d.project, kept)
        // one step takes all of it back
        d.look(at: t.id)
        try d.undo()
        same(d.project, late)
        try d.redo()
        d.look(at: main)
        same(d.project, kept)
    }

    func testManySteps() throws {
        var d = EditTests.doc()
        let main = d.timeline, t = copy(d)
        try d.turn(.put(t, at: 1, hold: false), what: "nová")
        for on in [main, t.id] {
            d.look(at: on)
            for k in 0..<(ProjectDoc.undoLimit + 5) { try d.perform([.volume(clip: d.project.clips[0].id, to: Double(k % 50) / 100 + 0.1)], what: "\(k)") }
        }
        var n = 0
        while d.canUndo { try d.undo(); n += 1 }
        XCTAssertEqual(n, ProjectDoc.undoLimit)
        d.look(at: main)
        XCTAssertTrue(d.canUndo)
        // what is gone for good leaves no steps behind
        d.look(at: main)
        try d.turn(.drop(t.id), what: "pryč")
        for k in 0..<(ProjectDoc.undoLimit + 1) { try d.perform([.volume(clip: d.project.clips[0].id, to: Double(k % 50) / 100 + 0.1)], what: "\(k)") }
        XCTAssertEqual(d.undoStack.count, ProjectDoc.undoLimit)
        XCTAssertTrue(d.undoStack.allSatisfy { $0.mark.on == main })
    }

    // MARK: On the disk

    func testSavedAndOpened() async throws {
        let d = EditTests.doc(), id = d.project.id, main = d.timeline, t = copy(d)
        try store.add(d)
        try await store.session(id) { d in
            try d.turn(.put(t, at: 1, hold: true), what: "nová")
            try d.perform([.delete(clip: d.project.clips[0].id)], what: "kratší")
        }
        // the file has the first one on top: that is what a phone opens
        let file = try ProjectCoder.decode(Project.self, from: Data(contentsOf: Paths.projects.appendingPathComponent(id.uuidString + ".json")))
        XCTAssertEqual(file.timelineID, main)
        XCTAssertEqual(file.clips.map(\.id), d.project.clips.map(\.id))
        // another program opens it and goes back on each of them
        let other = DocStore(root: store.root)
        try await other.session(id) { d in
            XCTAssertEqual(d.timeline, main)
            XCTAssertFalse(d.canUndo)
            d.look(at: t.id)
            XCTAssertEqual(d.project.clips.count, 2)
            XCTAssertEqual(try d.undo(), "kratší")
            XCTAssertEqual(try d.undo(), "nová")
        }
        try await store.session(id) { d in
            XCTAssertNil(d.project.timelines)
            XCTAssertEqual(try d.redo(), "nová")
            XCTAssertEqual(try d.redo(), "kratší")
            d.look(at: main)
            try d.turn(.drop(t.id), what: "smazat")
        }
        try await other.session(id) { d in
            try d.undo()
            d.look(at: t.id)
            XCTAssertEqual(d.project.clips.count, 2)
            XCTAssertEqual(try d.undo(), "kratší")
        }
    }

    /// The phone edits the first timeline, and an app that lost the others can't take them from here.
    func testThePhoneEditsTheFirstOne() async throws {
        let d = EditTests.doc(), id = d.project.id, t = copy(d)
        try store.add(d)
        try await store.session(id) { try $0.turn(.put(t, at: 1, hold: false), what: "nová") }
        let url = Paths.projects.appendingPathComponent(id.uuidString + ".json")
        for lost in [false, true] {
            var p = try ProjectCoder.decode(Project.self, from: Data(contentsOf: url))
            p.clips[0].volume = lost ? 0.2 : 0.3
            if lost { p.timelines = nil }
            p.modified = Date()
            try ProjectCoder.encode(p).write(to: url)
            try await store.session(id) { d in
                XCTAssertEqual(d.project.timelineIDs, [id, t.id])
                XCTAssertEqual(d.project.clips[0].volume, lost ? 0.2 : 0.3)
                XCTAssertEqual(d.log.last?.who, .elsewhere)
            }
        }
        try await store.session(id) { d in
            try d.undo()
            XCTAssertEqual(d.project.clips[0].volume, 0.3)
            XCTAssertEqual(d.project.timelineIDs, [id, t.id])
        }
    }

    // MARK: Copies

    func testACopyIsItsOwn() throws {
        // (a project with everything in it, the one the phones are compared by)
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("shared/projects/v152.json")
        let p = try XCTUnwrap(try ProjectCoder.decode([Project].self, from: Data(contentsOf: file)).first), q = p.renewed()
        func ids(_ x: Project) -> [UUID] {
            var out = x.clips.map(\.id)
            out += x.overlays.map(\.id)
            out += x.audio.map(\.id)
            out += x.captionTracks.flatMap(\.cues).map(\.id)
            out += x.stacks.map(\.id)
            return out
        }
        XCTAssertEqual(ids(p).count, ids(q).count)
        XCTAssertTrue(Set(ids(p)).isDisjoint(with: ids(q)))
        // what points at a thing points at its copy
        func places(_ some: [UUID], _ x: Project) -> [Int?] { some.map { id in x.clips.firstIndex { $0.id == id } } }
        XCTAssertEqual(places(q.stacks.flatMap(\.clipIDs), q), places(p.stacks.flatMap(\.clipIDs), p))
        XCTAssertEqual(places(q.autoMix?.sources.map(\.id) ?? [], q), places(p.autoMix?.sources.map(\.id) ?? [], p))
        XCTAssertEqual(q.mediaFiles, p.mediaFiles)
        XCTAssertEqual(q.duration, p.duration)
        XCTAssertEqual(q.captionTracks.first?.templateID, p.captionTracks.first?.templateID)
    }

    func testAPart() throws {
        var p = EditTests.doc().project
        p.tracks = TrackSwitches()
        p.tracks?.locked = ["A1"]
        let q = try p.part(12...22)
        XCTAssertEqual(q.duration, 10, accuracy: 0.02)
        let plays: [String] = q.clips.map { c in "\(c.mediaFile) \(c.inPoint.short) \(c.outPoint.short)" }
        XCTAssertEqual(plays, ["b.mov 7.00 15.00", "a.mov 20.00 22.00"])
        XCTAssertEqual(q.overlays.map(\.start), [0])
        XCTAssertEqual(q.audio.count, 1)
        XCTAssertEqual(q.audio[0].start, 0, accuracy: 0.01)
        XCTAssertEqual(q.audio[0].inPoint, 12, accuracy: 0.02)
        XCTAssertEqual(q.audio[0].duration, 10, accuracy: 0.05)
        XCTAssertEqual(q.tracks?.locked, ["A1"])
        XCTAssertEqual(q.captionTracks[0].cues.first?.start ?? 9, 0.2, accuracy: 0.25)
        XCTAssertLessThanOrEqual(q.captionTracks[0].cues.last?.end ?? 99, 10.05)
        XCTAssertEqual(try p.part(0...30).duration, 30, accuracy: 0.01)
    }

    func testAnotherShape() async throws {
        var p = EditTests.doc().project
        p.canvas = Canvas(ratioW: 16, ratioH: 9)
        for k in p.clips.indices { p.clips[k].aspect = 16.0 / 9; p.clips[k].fill = false }
        p.clips[1].transform = ClipTransform(x: 0.3, scale: 2)
        p.overlays[0].transform = ClipTransform(x: 0.42, y: 0.4)
        p.captionTracks[0].style.maxChars = 42
        p.captionTracks[0].style.y = 0.88
        p.captionTracks[0].recut()
        var small = Clip(mediaFile: "b.mov", sourceDuration: 40)
        (small.outPoint, small.aspect) = (5, 16.0 / 9)
        small.transform = ClipTransform(x: 0.3, y: -0.3, scale: 0.3)
        p.overlays.append(Overlay.of(small, at: 0, canvas: p.canvas.aspect))
        // the face is on the left in one file, nobody is known in the other
        let q = try await p.reshaped(Canvas(ratioW: 9, ratioH: 16), spoken: [])
        XCTAssertEqual(q.canvas.label, "9:16")
        XCTAssertTrue(q.clips.allSatisfy(\.fill), "the picture fills it")
        XCTAssertEqual(q.duration, p.duration, accuracy: 0.001)
        // what was in the middle of the zoomed clip still is: 0.3 of a picture 2 wide, now of one 6.3 wide
        XCTAssertEqual(q.clips[1].transform.scale, 2)
        let big: Double = 256.0 / 81 * 2, aside: Double = q.clips[1].transform.x / big
        XCTAssertEqual(aside, 0.15, accuracy: 0.001)
        // the title is inside, and so are the lines
        XCTAssertEqual(Review.texts(q, ProjectDoc(q)), [])
        XCTAssertFalse(Review.captions(q, ProjectDoc(q)).contains { $0.contains("out of the picture") })
        XCTAssertLessThanOrEqual(q.captionTracks[0].style.y, 0.76)
        XCTAssertTrue(q.captionTracks[0].cues.allSatisfy { $0.text.count <= CaptionPrefs.shortChars + 6 })
        XCTAssertEqual(q.captionTracks[0].cues.flatMap(\.words).count, 30)
        // the small picture stays small and in its corner
        let c = try XCTUnwrap(q.overlays.last?.asClip(canvas: q.canvas.aspect))
        XCTAssertEqual(c.transform.scale, 0.3, accuracy: 0.01)
        XCTAssertGreaterThan(c.transform.x, 0.2)
        // a wide one again: the tall picture fills it
        for k in p.clips.indices { p.clips[k].aspect = 9.0 / 16; p.clips[k].transform = ClipTransform() }
        p.canvas = Canvas(ratioW: 9, ratioH: 16)
        let wide = try await p.reshaped(Canvas(ratioW: 16, ratioH: 9), spoken: [])
        XCTAssertTrue(wide.clips.allSatisfy(\.fill))
        XCTAssertEqual(wide.captionTracks[0].style.maxChars, 42)
    }

    func testTheFaceStaysInThePicture() {
        var c = Clip(mediaFile: "a.mov", sourceDuration: 10)
        c.aspect = 16.0 / 9
        let r = Refit(from: 16.0 / 9, to: 9.0 / 16), wide: Double = 256.0 / 81, edge: Double = (wide - 1) / 2
        XCTAssertEqual(r.clip(c, face: CGPoint(x: 0.7, y: 0.4)).transform.x, -0.2 * wide, accuracy: 0.001)
        XCTAssertEqual(r.clip(c, face: CGPoint(x: 0.99, y: 0.4)).transform.x, -edge, accuracy: 0.001, "never past the edge")
        XCTAssertEqual(r.clip(c, face: CGPoint(x: 0.7, y: 0.9)).transform.y, 0, accuracy: 0.001)
        XCTAssertEqual(r.clip(c, face: nil).transform.x, 0)
        // a tall picture in a wide video: the face goes a little above the middle
        c.aspect = 9.0 / 16
        let t = Refit(from: 9.0 / 16, to: 16.0 / 9).clip(c, face: CGPoint(x: 0.5, y: 0.3)).transform
        let face: Double = 0.5 + t.y - 0.2 * wide
        XCTAssertEqual(face, 0.42, accuracy: 0.001)
        // moves between keyframes stay moves
        c.aspect = 16.0 / 9
        c.keyframes = [Keyframe(t: 0, look: Look()), Keyframe(t: 5, look: { var l = Look(); l.transform.scale = 1.5; l.transform.x = 0.1; return l }())]
        let k = r.clip(c, face: CGPoint(x: 0.7, y: 0.4)).keyframes.map(\.look.transform)
        XCTAssertEqual(k.map(\.scale), [1, 1.5])
        XCTAssertEqual(k[1].x, 0.1 * wide, accuracy: 0.001)
    }

    /// A podcast in another shape is still one, its cameras and microphones hold together. A part of it is a row of clips.
    func testAPodcast() async throws {
        var p = RigTests.project()
        p.show(camera: 2, 100...110)
        for k in p.clips.indices { p.clips[k].aspect = 16.0 / 9 }
        let d = ProjectDoc(p), tall = Canvas(ratioW: 9, ratioH: 16)
        let whole = try await NewTimeline.copy(of: d, shape: tall).video
        XCTAssertTrue(whole.isPodcast && whole.isRigged && whole.isInStep)
        XCTAssertEqual(whole.rigShots.map(\.camera), p.rigShots.map(\.camera))
        XCTAssertEqual(whole.overlays.map(\.isOff), p.overlays.map(\.isOff))
        XCTAssertEqual(whole.duration, p.duration, accuracy: 0.001)
        XCTAssertTrue(whole.clips.allSatisfy(\.fill))
        let short = try await NewTimeline.copy(of: d, part: 95...125, shape: tall)
        XCTAssertEqual(short.tab.name, "Short")
        XCTAssertNil(short.video.rig)
        XCTAssertEqual(short.video.clips.map(\.mediaFile), ["c1", "c2", "c1"])
        XCTAssertEqual(short.video.duration, 30, accuracy: 0.01)
    }

    func testNewOnes() async throws {
        let d = EditTests.doc()
        let a = try await NewTimeline.copy(of: d, part: 5...12), b = try await NewTimeline.copy(of: d, part: 5...12, shape: Canvas(ratioW: 16, ratioH: 9)), c = try await NewTimeline.copy(of: d, shape: Canvas(ratioW: 1, ratioH: 1))
        XCTAssertEqual([a.tab.name, b.tab.name, c.tab.name, NewTimeline.empty(in: d).tab.name], ["Short", "Úsek", "Čtverec", "Na výšku 2"])
        XCTAssertEqual(a.video.duration, 7, accuracy: 0.02)
        do { _ = try await NewTimeline.copy(of: d, part: 50...60); XCTFail("nothing is there") } catch {}
    }

    // MARK: A model

    private func model() -> Assistant { Assistant(store: store, client: "tester") }

    func testAModelMakesAShort() async throws {
        let m = model(), d = EditTests.doc(), id = d.project.id, name = id.uuidString
        try store.add(d)
        let alone = try await m.timelines(["project": name])
        XCTAssertEqual(alone, "1. \"Na výšku\" 9:16, 30.00 s, 3 clips, you work on this one, the one a phone shows")
        var said = try await m.timelines(["project": name, "new": "part", "from": 5, "to": 12, "name": "Nejlepší moment", "job": "Shorty"])
        XCTAssertTrue(said.contains("\"Nejlepší moment\" 9:16, 7.00 s, 2 clips, you work on this one"), said)
        // it goes on with the new one
        said = try await m.edit(["project": name, "job": "Shorty", "title": "tišší", "edits": [["do": "volume", "clip": "all", "to": 0.5]]])
        XCTAssertTrue(said.contains("on the timeline \"Nejlepší moment\", 7.00 s"), said)
        var now = try await store.copy(id)
        XCTAssertEqual(now.project.clips.map(\.volume), [1, 1, 1], "the long cut is as it was")
        XCTAssertEqual(now.project.timelines?.others[0].video.clips.map(\.volume), [0.5, 0.5])
        // a clip of the other one by its name: it hears where it is
        do { _ = try await m.edit(["project": name, "job": "Shorty", "title": "x", "edits": [["do": "volume", "clip": "c1", "to": 0]]]); XCTFail("on another one") } catch {
            XCTAssertTrue((error as? EditError)?.text.contains("c1 is on another timeline, \"Na výšku\"") == true, "\(error)")
        }
        said = try await m.edit(["project": name, "timeline": "Na výšku", "job": "Shorty", "title": "x", "edits": [["do": "volume", "clip": "c1", "to": 0]]])
        XCTAssertTrue(said.contains("on the timeline \"Na výšku\""), said)
        let logged = try await store.copy(id)
        XCTAssertTrue(DocText(doc: logged).log(since: 0).contains("tester on \"Nejlepší moment\": tišší"))
        // another program begins where the person is
        try InHand(project: id, playhead: 0, range: [0, 2], timeline: now.project.timelines?.others[0].id).write(store)
        let other = Assistant(store: store, client: "other"), look = try await other.copy(["project": name])
        XCTAssertEqual(look.project.timelineName, "Nejlepší moment")
        XCTAssertTrue(DocText(doc: look).row.hasPrefix("timeline \"Nejlepší moment\" (the others: \"Na výšku\")"))
        XCTAssertNotNil(InHand.now(id, store)?.marked(on: look))
        now.look(at: id)
        XCTAssertNil(InHand.now(id, store)?.marked(on: now), "marked on another one")
        try? FileManager.default.removeItem(at: InHand.url(store))
        // the person takes the whole task back
        try await store.session(id) { d in
            let j = try XCTUnwrap(d.jobs.last?.id)
            XCTAssertTrue(d.canUndo(job: j))
            try d.undo(job: j)
            XCTAssertNil(d.project.timelines)
            XCTAssertEqual(d.project.clips[0].volume, 1)
        }
        // where everything waits for the person it can't make any
        try store.allow(id, "tester", Access(see: .frames, trust: .ask))
        do { _ = try await m.timelines(["project": name, "new": "empty"]); XCTFail("it waits") } catch { XCTAssertTrue((error as? EditError)?.text.contains("waits for the person") == true) }
        XCTAssertTrue(m.tools.contains { $0.name == "timelines" })
    }

    func testCommands() async throws {
        let d = EditTests.doc(), id = d.project.id.uuidString
        try store.add(d)
        func run(_ a: String...) async throws -> String { try await BombocutTool.run(a, store: store, person: true) }
        var said = try await run("timelines", id, "new", "part", "--from", "0", "--to", "10", "--canvas", "1:1", "--name", "Kostka")
        XCTAssertTrue(said.contains("2. \"Kostka\" 1:1, 10.00 s"), said)
        said = try await run("timelines", id, "rename", "Kostka", "--name", "Krátká")
        XCTAssertTrue(said.contains("\"Krátká\""), said)
        said = try await run("look", id, "--timeline", "Krátká")
        XCTAssertTrue(said.contains("timeline \"Krátká\"") && said.contains("1:1, 10.00 s"), said)
        said = try await run("edit", id, "[{\"do\":\"volume\",\"clip\":\"all\",\"to\":0.1}]", "--timeline", "2")
        let now = try await store.copy(d.project.id)
        XCTAssertEqual(now.project.clips[0].volume, 1)
        XCTAssertEqual(now.project.timelines?.others[0].video.clips[0].volume, 0.1)
        // what it is made in: only what is named changes
        _ = try await run("edit", id, "[{\"do\":\"size\",\"to\":\"1440p\",\"fps\":50}]", "--timeline", "2")
        _ = try await run("edit", id, "[{\"do\":\"size\",\"to\":\"auto\"}]", "--timeline", "2")
        said = try await run("timelines", id)
        XCTAssertTrue(said.contains("clips, made in 50 fps"), said)
        do { _ = try await run("edit", id, "[{\"do\":\"size\",\"to\":\"obrovské\"}]"); XCTFail("no such size") } catch {}
        said = try await run("timelines", id, "delete", "Krátká")
        XCTAssertFalse(said.contains("Krátká"), said)
    }

    /// Every timeline into a file of its own, in its shape and length, one after another.
    func testAllOfThemAreMade() async throws {
        let to = FileManager.default.temporaryDirectory.appendingPathComponent("all-" + UUID().uuidString, isDirectory: true), was = Drawing.lock
        Drawing.lock = to.appendingPathExtension("lock")
        defer { try? FileManager.default.removeItem(at: to); try? FileManager.default.removeItem(at: Drawing.lock); Drawing.lock = was }
        var p = Project(name: "Reka")
        var c = Clip(mediaFile: try await AssistantTests.movie(), sourceDuration: 8)
        (c.outPoint, c.aspect) = (2, 9.0 / 16)
        p.clips = [c]
        var d = ProjectDoc(p)
        let t = try await NewTimeline.copy(of: d, part: 0...1, shape: Canvas(ratioW: 16, ratioH: 9))
        try d.turn(.put(t, at: 1, hold: false), what: "nová")
        try d.turn(.put(NewTimeline.empty(in: d), at: 2, hold: false), what: "prázdná")
        d.look(at: t.id)
        try d.perform([.size(side: nil, fps: 50)], what: "snímky")
        d.look(at: d.project.timelineIDs[0])
        let whole = d.whole
        XCTAssertEqual(whole.map { Delivery.name(of: $0) }, ["Reka Na výšku", "Reka Úsek"], "an empty one isn't made")
        var out: [URL] = []
        for x in whole { out.append(try await Delivery.export(x, .preview, to: to).url) }
        XCTAssertEqual(out.map(\.lastPathComponent), ["Reka Na výšku náhled.mp4", "Reka Úsek náhled.mp4"])
        var seen: [String] = []
        for u in out {
            let a = AVURLAsset(url: u), track = try await a.loadTracks(withMediaType: .video)[0], z = try await track.load(.naturalSize), long = try await a.load(.duration).seconds
            let fps = try await track.load(.nominalFrameRate)
            let fast: String = fps > 45 ? " 50" : ""
            seen.append("\(Int(z.width))x\(Int(z.height)) \(Int(long.rounded())) s\(fast)")
        }
        XCTAssertEqual(seen, ["720x1280 2 s", "1280x720 1 s 50"])
    }
}
