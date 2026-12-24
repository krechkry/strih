import XCTest
@testable import Bombocut

/// A project with more timelines from the Mac, on the phone (iOS 1.6 05): it shows and edits the first one. The others
/// stay as they were, and so do their files.
@MainActor
final class TimelinesOnPhoneTests: XCTestCase {
    /// A long cut with a title, and a short that begins with an empty place and has footage of its own.
    private func project() -> Project {
        var p = Project(name: "Rozhovor")
        p.clips = [Clip(mediaFile: "a.mov", sourceDuration: 5), Clip(mediaFile: "b.mov", sourceDuration: 5)]
        p.overlays = [Overlay(kind: .text("Title"), start: 1, duration: 2)]
        var short = Project(name: "")
        var phone = Clip(mediaFile: "short.mov", sourceDuration: 3)
        phone.asset = "old phone"
        short.clips = [.gap(2), phone]
        short.overlays = [Overlay(kind: .text("Short"), start: 0, duration: 2)]
        p.put(OtherTimeline(tab: TimelineTab(id: UUID(), name: "Short", named: true), video: short), at: 1, mine: "Na šířku")
        return p
    }

    func testEditingTheFirstOneLeavesTheOthers() throws {
        let p = project(), row = p.timelines
        let m = EditorModel(project: p, store: ProjectStore(persist: false))
        addTeardownBlock { @MainActor in m.tearDown() }
        XCTAssertEqual(m.duration, 10, accuracy: 0.001)
        m.scrub(to: 2)
        m.split()
        XCTAssertEqual(m.project.clips.count, 3)
        // the title in front of the first clip: this timeline gets its empty place, the short keeps its own
        let id = m.project.overlays[0].id
        m.overlayTiming(id, start: -1, duration: 2, done: false)
        m.overlayTiming(id, start: -1, duration: 2, done: true)
        XCTAssertEqual(m.project.clips.first?.isGap, true)
        XCTAssertEqual(m.project.timelines, row)
        m.undo()
        m.undo()
        XCTAssertEqual(m.project.clips.count, 2)
        XCTAssertEqual(m.project.timelines, row)
        XCTAssertEqual(try ProjectCoder.decode(Project.self, from: ProjectCoder.encode(m.project)).timelines, row)
    }

    func testAnEmptyPlaceInAnotherOneIsNoFile() {
        XCTAssertEqual(project().mediaFiles, ["a.mov", "b.mov", "short.mov"])
        XCTAssertEqual(project().ownFiles, ["a.mov", "b.mov"])
        XCTAssertEqual(project().missingFiles, 3)
    }

    /// Cleaning up, a copy of the project and the first one gone: what only the short uses stays until nobody needs it.
    func testCleaningUpKeepsTheirFiles() throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent("TimelinesOnPhone-" + UUID().uuidString)
        let folder = home.appendingPathComponent("Projects"), media = home.appendingPathComponent("Media")
        for u in [folder, media] { try fm.createDirectory(at: u, withIntermediateDirectories: true) }
        addTeardownBlock { try? fm.removeItem(at: home) }
        for n in ["a.mov", "b.mov", "short.mov", "nobody.mov"] {
            let u = media.appendingPathComponent(n)
            try Data([1]).write(to: u)
            try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -86400)], ofItemAtPath: u.path)
        }
        func left() -> [String] { ((try? fm.contentsOfDirectory(atPath: media.path)) ?? []).sorted() }
        // its own sync, off: the shared one waits with the clean up while any project is open (another test's editor)
        let off = "TimelinesOnPhone." + UUID().uuidString, defaults = try XCTUnwrap(UserDefaults(suiteName: off))
        addTeardownBlock { defaults.removePersistentDomain(forName: off) }
        let store = ProjectStore(folder: folder, media: media, cloud: CloudBackup(defaults: defaults, root: { nil }))
        var p = project()
        store.save(p)
        store.cleanupMedia()
        XCTAssertEqual(left(), ["a.mov", "b.mov", "short.mov"])
        // the phone takes a clip out of its own timeline
        p.clips.removeLast()
        store.save(p)
        store.load()
        store.cleanupMedia()
        XCTAssertEqual(left(), ["a.mov", "short.mov"])
        let copy = store.duplicate(p)
        XCTAssertEqual(copy.timelines, p.timelines)
        store.delete(p)
        XCTAssertEqual(left(), ["a.mov", "short.mov"])
        store.delete(copy)
        XCTAssertEqual(left(), [])
    }

    /// Videos back from iCloud Photos: the others point at this device's items too, so the backup stays light.
    func testPhotosItemsInTheOthers() {
        var p = project(), back = ProjectFile.PhotosBack()
        back.found = ["short.mov": "this phone", "a.mov": "also here"]
        ProjectFile.settle(&p, refs: [ProjectFile.PhotosRef(file: "b.mov", cloud: "c", size: 1)], back: back)
        XCTAssertEqual(p.clips.map(\.asset), ["also here", nil])
        XCTAssertEqual(p.timelines?.others[0].video.clips.last?.asset, "this phone")
        XCTAssertEqual(p.cloudPhotos?.map(\.file), ["b.mov"])
    }

    /// Timelines in a shape from the future: not shown, and back in the file as they were.
    func testTimelinesThisVersionCannotRead() throws {
        guard case .object(var o) = try JSONDecoder().decode(JSONValue.self, from: ProjectCoder.encode(project())) else { return XCTFail("project") }
        let strange = JSONValue.object(["here": .int(3), "rows": .array([.string("short.mov")])])
        o["timelines"] = strange
        var p = try ProjectCoder.decode(Project.self, from: JSONEncoder().encode(JSONValue.object(o)))
        XCTAssertNil(p.timelines)
        p.clips.removeLast()
        XCTAssertEqual(try JSONDecoder().decode(JSONValue.self, from: ProjectCoder.encode(p))["timelines"], strange)
    }
}
