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
}
