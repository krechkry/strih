import AVFoundation
import UIKit
import XCTest
@testable import Bombocut

/// Undo and redo outlive closing the project for five minutes (iOS 1.6 08).
@MainActor
final class ClosedHistoryTests: XCTestCase {
    private var folder: URL!
    private var store: ProjectStore!
    private var later = Duration.zero
    private var made: [String] = []
    private var links: [URL] = []

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("ClosedHistory-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        let quiet = UserDefaults(suiteName: "ClosedHistory." + UUID().uuidString)!
        store = ProjectStore(folder: folder, media: media, cloud: CloudBackup(defaults: quiet, device: "test", root: { nil }))
        store.history.now = { [unowned self] in .now + self.later }
    }

    override func tearDown() async throws {
        CaptionStore.shared.update([])
        TestMedia.remove(made)
        for l in links { try? FileManager.default.removeItem(at: l) }
        try? FileManager.default.removeItem(at: folder)
    }

    private var media: URL { folder.appendingPathComponent("Media") }

    private func project(_ name: String = "Closed", files: [String]? = nil) -> Project {
        var p = Project(name: name)
        p.clips = (files ?? (0..<3).map { "nowhere-\($0).mov" }).map { Clip(mediaFile: $0, sourceDuration: 2) }
        p.modified = Date(timeIntervalSinceNow: -60)
        store.save(p)
        return p
    }

    private func saved(_ id: UUID) -> Project { store.projects.first { $0.id == id }! }

    /// Opened the way Home does it: with the project as the store has it.
    private func open(_ id: UUID) -> EditorModel { EditorModel(project: saved(id), store: store) }

    /// The project with three edits (volumes 0.1, 0.2, 0.3) and the last one undone, closed.
    private func closedAfterEdits(_ p: Project) {
        let m = open(p.id)
        for v in [0.1, 0.2, 0.3] { m.mutate { $0.clips[0].volume = v } }
        m.undo()
        m.tearDown()
    }

    private func volume(_ m: EditorModel) -> Double { m.project.clips[0].volume }

    // MARK: Closed and opened

    func testUndoAndRedoGoOnAfterClosing() {
        let p = project(), before = p.clips[0].volume
        closedAfterEdits(p)
        later = .seconds(299)
        let m = open(p.id)
        defer { m.tearDown() }
        XCTAssertTrue(m.canUndo)
        XCTAssertTrue(m.canRedo)
        XCTAssertEqual(volume(m), 0.2)
        m.redo()
        XCTAssertEqual(volume(m), 0.3)
        XCTAssertFalse(m.canRedo)
        m.undo(); m.undo(); m.undo()
        XCTAssertEqual(volume(m), before)
        XCTAssertFalse(m.canUndo)
        XCTAssertEqual(saved(p.id).clips[0].volume, before, "and it is saved")
    }

    /// Closed again and again: every closing starts a new five minutes, a new edit drops the redo.
    func testItGoesOnThroughSeveralClosings() {
        let p = project()
        closedAfterEdits(p)
        for _ in 0..<4 {
            later += .seconds(200)
            open(p.id).tearDown()
        }
        let m = open(p.id)
        m.mutate { $0.clips[0].volume = 0.7 }
        m.tearDown()
        let n = open(p.id)
        defer { n.tearDown() }
        XCTAssertFalse(n.canRedo)
        n.undo()
        XCTAssertEqual(volume(n), 0.2)
        n.undo()
        XCTAssertEqual(volume(n), 0.1)
    }

    func testAfterFiveMinutesItIsGone() {
        let p = project()
        closedAfterEdits(p)
        later = .seconds(301)
        let m = open(p.id)
        defer { m.tearDown() }
        XCTAssertFalse(m.canUndo)
        XCTAssertFalse(m.canRedo)
        XCTAssertEqual(volume(m), 0.2, "the project itself stays as it was left")
    }

    /// The memory goes by itself, not only when the project is opened.
    func testItLeavesMemoryByItself() async throws {
        let p = project()
        store.history.life = .milliseconds(200)
        closedAfterEdits(p)
        XCTAssertFalse(store.history.isEmpty)
        for _ in 0..<100 where !store.history.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(store.history.isEmpty)
    }

    func testTwoProjectsInTurns() {
        let a = project("A"), b = project("B")
        closedAfterEdits(a)
        closedAfterEdits(b)
        for p in [a, b, a, b] {
            let m = open(p.id)
            XCTAssertEqual(m.project.id, p.id)
            XCTAssertTrue(m.canRedo)
            m.undo()
            XCTAssertEqual(volume(m), 0.1)
            m.redo()
            XCTAssertEqual(volume(m), 0.2)
            m.tearDown()
        }
    }

    /// B opens over A before A is taken down (Open after adding a .bbc).
    func testAProjectOpenedOverAnother() {
        let a = project("A"), b = project("B")
        closedAfterEdits(b)
        let first = open(a.id)
        first.mutate { $0.clips[0].volume = 0.5 }
        let second = open(b.id)
        first.tearDown()
        XCTAssertTrue(second.canUndo)
        second.tearDown()
        let again = open(a.id)
        defer { again.tearDown() }
        XCTAssertTrue(again.canUndo)
        XCTAssertFalse(again.canRedo)
    }

    /// Opened again before the editor it was in is taken down.
    func testOpenedAgainBeforeItClosed() {
        let p = project()
        let old = open(p.id)
        old.mutate { $0.clips[0].volume = 0.1 }
        let new = open(p.id)
        old.tearDown()
        XCTAssertEqual(CloudBackup.shared.editing, p.id, "still open")
        XCTAssertTrue(store.history.isEmpty)
        XCTAssertTrue(new.canUndo)
        new.tearDown()
        XCTAssertNil(CloudBackup.shared.editing)
        let m = open(p.id)
        defer { m.tearDown() }
        XCTAssertTrue(m.canUndo)
    }

    /// The buttons above an open panel only go through what was done in it.
    func testPanelsStartFromWhatCameBack() {
        let p = project()
        closedAfterEdits(p)
        let m = open(p.id)
        defer { m.tearDown() }
        m.panelOpened()
        XCTAssertFalse(m.panelCanUndo)
        XCTAssertFalse(m.panelCanRedo)
        m.mutate { $0.clips[0].volume = 0.9 }
        XCTAssertTrue(m.panelCanUndo)
        m.panelUndo()
        XCTAssertFalse(m.panelCanUndo)
        XCTAssertTrue(m.panelCanRedo)
        XCTAssertEqual(volume(m), 0.2)
        m.panelClosed()
        XCTAssertTrue(m.canUndo)
    }

    // MARK: Changed meanwhile

    func testAnotherVersionFromICloudHasNoUndo() {
        let p = project()
        closedAfterEdits(p)
        var q = saved(p.id)
        q.clips[1].volume = 0.4
        q.modified = Date()
        store.save(q)
        let m = open(p.id)
        defer { m.tearDown() }
        XCTAssertFalse(m.canUndo)
        XCTAssertFalse(m.canRedo)
        XCTAssertEqual(m.project.clips[1].volume, 0.4)
    }

    /// Captions that finished after the project was closed are one more step.
    func testLateWorkIsAStep() {
        let p = project()
        let old = open(p.id)
        old.mutate { $0.clips[0].volume = 0.1 }
        old.tearDown()
        later = .seconds(100)
        old.setCaptions(Captions(language: "en", words: [], cues: [CaptionCue(start: 0, end: 1, text: "late", words: [])], style: CaptionStyle()))
        let m = open(p.id)
        defer { m.tearDown() }
        XCTAssertEqual(m.project.captions?.cues.first?.text, "late")
        m.undo()
        XCTAssertNil(m.project.captions)
        XCTAssertEqual(volume(m), 0.1)
        m.redo()
        XCTAssertEqual(m.project.captions?.cues.first?.text, "late")
        m.undo(); m.undo()
        XCTAssertFalse(m.canUndo)
    }

    /// It doesn't start the five minutes again.
    func testLateWorkDoesNotMakeItLonger() {
        let p = project()
        let old = open(p.id)
        old.mutate { $0.clips[0].volume = 0.1 }
        old.tearDown()
        later = .seconds(200)
        old.mutate { $0.clips[0].volume = 0.2 }
        later = .seconds(310)
        let m = open(p.id)
        defer { m.tearDown() }
        XCTAssertEqual(volume(m), 0.2)
        XCTAssertFalse(m.canUndo)
    }

    /// The app went away in the middle of typing (that is saved), and then the project was closed.
    func testAnUnfinishedEditIsAStep() {
        let p = project(), before = p.clips[0].volume
        let old = open(p.id)
        old.selectedClipID = p.clips[0].id
        old.liveEditBegan()
        old.editClip { $0.volume = 0.6 }
        NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: nil)
        old.tearDown()
        let m = open(p.id)
        defer { m.tearDown() }
        XCTAssertEqual(volume(m), 0.6)
        m.undo()
        XCTAssertEqual(volume(m), before)
    }

    func testANewNameOnHomeStays() {
        let p = project()
        closedAfterEdits(p)
        store.rename(saved(p.id), to: "New name")
        let m = open(p.id)
        defer { m.tearDown() }
        m.undo()
        XCTAssertEqual(volume(m), 0.1)
        XCTAssertEqual(m.project.name, "New name")
        m.redo(); m.redo()
        XCTAssertEqual(m.project.name, "New name")
    }

    func testACopyAndADeletedProjectHaveNone() {
        let p = project()
        closedAfterEdits(p)
        let copy = open(store.duplicate(saved(p.id)).id)
        XCTAssertFalse(copy.canUndo)
        copy.tearDown()
        let was = saved(p.id)
        store.delete(was)
        XCTAssertTrue(store.history.isEmpty)
        store.save(was)      // brought back from iCloud
        let m = open(p.id)
        defer { m.tearDown() }
        XCTAssertFalse(m.canUndo)
    }

    /// Bombo's practice project keeps nothing.
    func testThePracticeProjectKeepsNothing() {
        let practice = ProjectStore(persist: false)
        let p = Project(name: "Practice")
        practice.save(p)
        let m = EditorModel(project: p, store: practice)
        m.mutate { $0.background = [1, 0, 0] }
        XCTAssertTrue(m.canUndo)
        m.tearDown()
        XCTAssertTrue(practice.history.isEmpty)
    }

    // MARK: Memory

    func testOnlyAFewProjectsAndNoneWhenMemoryIsShort() async throws {
        let all = (0..<4).map { project("\($0)") }
        all.forEach(closedAfterEdits)
        let first = open(all[0].id)
        XCTAssertFalse(first.canUndo, "the oldest one went")
        first.tearDown()
        let second = open(all[1].id)
        XCTAssertTrue(second.canUndo)
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        for _ in 0..<50 where !store.history.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(store.history.isEmpty)
        XCTAssertTrue(second.canUndo, "the open one keeps its own")
        second.tearDown()
        let third = open(all[2].id)
        XCTAssertFalse(third.canUndo)
        third.tearDown()
    }

    // MARK: Media

    /// A video in the store's own folder, older than what a clean up leaves alone, that the editor finds as usual.
    private func clip() async throws -> String {
        let f = try await TestMedia.video(seconds: 2)
        let link = Paths.mediaURL(f), real = media.appendingPathComponent(f)
        try FileManager.default.moveItem(at: link, to: real)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3600)], ofItemAtPath: real.path)
        links.append(link)
        return f
    }

    private func there(_ f: String) -> Bool { FileManager.default.fileExists(atPath: media.appendingPathComponent(f).path) }

    /// A deleted clip, and a clean up while the project is closed (the user's own, from Storage): undo brings the clip
    /// back and it plays.
    func testADeletedClipPlaysAfterUndo() async throws {
        let keep = try await clip(), gone = try await clip(), unused = try await clip()
        let p = project(files: [keep, gone])
        let old = open(p.id)
        old.mutate { $0.clips.remove(at: 1) }
        old.tearDown()
        store.cleanupMedia(keepRecent: false)
        XCTAssertFalse(there(unused), "what nobody needs goes")
        XCTAssertTrue(there(gone))
        XCTAssertTrue(store.mediaInUse([gone]).contains(gone), "Storage doesn't offer it either")
        let m = open(p.id)
        defer { m.tearDown() }
        m.undo()
        XCTAssertEqual(m.project.clips.map(\.mediaFile), [keep, gone])
        await m.pendingBuild?.value
        for _ in 0..<100 where m.player.currentItem?.status != .readyToPlay { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertNil(m.buildError, "every clip opened")
        m.scrub(to: 2.3)
        try await Task.sleep(for: .milliseconds(400))
        m.togglePlay()
        for _ in 0..<100 where m.currentTime < 3.2 { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertGreaterThan(m.currentTime, 3.2, "it plays inside the clip that came back")
    }

    /// The clean up that spared it comes back when the undo is gone.
    func testItsMediaGoesWhenTheUndoIsGone() async throws {
        let keep = try await clip(), gone = try await clip()
        let p = project(files: [keep, gone])
        let old = open(p.id)
        old.mutate { $0.clips.remove(at: 1) }
        old.tearDown()
        store.cleanupMedia()
        XCTAssertTrue(there(gone))
        later = .seconds(301)
        store.history.expire()
        XCTAssertFalse(there(gone))
        XCTAssertTrue(there(keep))
    }

    func testADeletedProjectTakesItsMediaRightAway() async throws {
        let keep = try await clip(), gone = try await clip()
        let p = project(files: [keep, gone])
        let old = open(p.id)
        old.mutate { $0.clips.remove(at: 1) }
        old.tearDown()
        store.delete(saved(p.id))
        XCTAssertFalse(there(gone))
        XCTAssertFalse(there(keep))
    }
}
