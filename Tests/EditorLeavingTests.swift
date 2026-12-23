import XCTest
import UIKit
@testable import Bombocut

/// Work that ends late (audit 1.5.2): while a video is being exported, after the editor was closed, or when the app is
/// put away in the middle of typing.
@MainActor
final class EditorLeavingTests: XCTestCase {
    private var folder: URL!
    private var store: ProjectStore!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("EditorLeaving-" + UUID().uuidString)
        let media = folder.appendingPathComponent("Media")
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        let quiet = UserDefaults(suiteName: "EditorLeaving." + UUID().uuidString)!
        store = ProjectStore(folder: folder, media: media, cloud: CloudBackup(defaults: quiet, device: "test", root: { nil }))
    }

    override func tearDown() async throws {
        CaptionStore.shared.update([])
        try? FileManager.default.removeItem(at: folder)
    }

    private func captions(_ text: String) -> Captions {
        Captions(language: "en", words: [CaptionWord(text: text, start: 0, end: 1)],
                 cues: [CaptionCue(start: 0, end: 1, text: text, words: [])], style: CaptionStyle())
    }

    private func project(_ name: String = "Leaving") -> Project {
        var p = Project(name: name)
        p.clips = [Clip(mediaFile: "nowhere-\(UUID().uuidString).mov", sourceDuration: 5)]
        p.captions = captions("before")
        p.modified = Date(timeIntervalSinceNow: -60)
        return p
    }

    private func saved(_ id: UUID) -> Project? { store.projects.first { $0.id == id } }
    private var drawn: String? { CaptionStore.shared.all.first?.cues.first?.text }

    // MARK: Export

    /// Captions finished while a video is being exported don't get into it: they show when the export ends.
    func testWorkFinishedDuringAnExportWaits() async throws {
        let p = project()
        store.save(p)
        let model = EditorModel(project: p, store: store)
        defer { model.tearDown() }
        XCTAssertEqual(drawn, "before")
        ExportHold.begin()
        model.setCaptions(captions("after"))
        XCTAssertEqual(drawn, "before", "the video being made keeps what it started with")
        XCTAssertEqual(saved(p.id)?.captions?.cues.first?.text, "after", "the project has the new ones")
        ExportHold.end()
        for _ in 0..<50 where drawn != "after" { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(drawn, "after")
    }

    // MARK: Closed editor

    /// Captions made for a project that was closed meanwhile are saved to it.
    func testLateWorkOfAClosedEditorIsSaved() {
        let p = project()
        store.save(p)
        let model = EditorModel(project: p, store: store)
        model.tearDown()
        model.setCaptions(captions("late"))
        XCTAssertEqual(saved(p.id)?.captions?.cues.first?.text, "late")
    }

    /// The project was opened again and changed: the older editor's late work never goes over it.
    func testLateWorkNeverOverwritesNewerWork() {
        let p = project()
        store.save(p)
        let old = EditorModel(project: p, store: store)
        old.tearDown()
        var q = p
        q.name = "Changed since"
        q.modified = Date()
        store.save(q)
        old.setCaptions(captions("late"))
        XCTAssertEqual(saved(p.id)?.name, "Changed since")
        XCTAssertEqual(saved(p.id)?.captions?.cues.first?.text, "before")
    }

    func testLateWorkNeverBringsADeletedProjectBack() {
        let p = project()
        store.save(p)
        let old = EditorModel(project: p, store: store)
        old.tearDown()
        store.delete(p)
        old.setCaptions(captions("late"))
        XCTAssertNil(saved(p.id))
    }

    /// Late work of a closed editor isn't drawn into the project opened after it, and closing it doesn't take the new
    /// one's captions off the preview.
    func testTheNextProjectKeepsItsOwnCaptions() {
        let a = project("A")
        var b = project("B")
        b.captions = captions("of B")
        store.save(a)
        store.save(b)
        let first = EditorModel(project: a, store: store)
        let second = EditorModel(project: b, store: store)
        defer { second.tearDown() }
        first.tearDown()
        XCTAssertEqual(drawn, "of B")
        first.setCaptions(captions("late of A"))
        XCTAssertEqual(drawn, "of B")
    }

    // MARK: The app goes away

    /// Typing in a caption with the keyboard still up when the app goes to the background: iOS may close it there.
    func testTypingIsSavedWhenTheAppGoesAway() {
        let p = project()
        store.save(p)
        let model = EditorModel(project: p, store: store)
        defer { model.tearDown() }
        model.liveEditBegan()
        model.editCaptions { $0.cues[0].text = "corrected" }
        NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: nil)
        XCTAssertEqual(saved(p.id)?.captions?.cues.first?.text, "corrected")
        model.liveEditEnded()
        XCTAssertTrue(model.canUndo, "still one undo step")
    }
}
