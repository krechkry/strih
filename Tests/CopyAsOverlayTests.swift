import UIKit
import XCTest
@testable import Bombocut

/// Copy as overlay (iOS 1.4.1, Krystof 2026-12-12): the toolbar button and the swipe up on a selected clip do the
/// same. The clip stays where it is (in its Stack, nothing closes up or moves), a muted copy of it lands in the
/// layers, and it is one undo step.
@MainActor
final class CopyAsOverlayTests: XCTestCase {
    private static var still: Clip?

    private func clip() async throws -> Clip {
        if Self.still == nil {
            let size = CGSize(width: 320, height: 180)
            let img = UIGraphicsImageRenderer(size: size).image { ctx in
                UIColor.systemTeal.setFill()
                ctx.fill(CGRect(origin: .zero, size: size))
            }
            let png = FileManager.default.temporaryDirectory.appendingPathComponent("copyoverlay-\(UUID().uuidString).png")
            try img.pngData()!.write(to: png)
            let video = try await StillVideo.make(fromImageAt: png)
            let info = try await Media.probe(video)
            Self.still = StillVideo.clip(video, size: info.size, duration: 4)
        }
        var c = Self.still!
        c.id = UUID()
        return c
    }

    /// `n` clips, the second one trimmed, at 2x and in a Stack with the third; a text over the last one.
    private func model(_ n: Int = 4) async throws -> EditorModel {
        var p = Project(name: "Copy as overlay")
        for _ in 0..<n { p.clips.append(try await clip()) }
        if n > 2 {
            p.clips[1].inPoint = 1
            p.clips[1].outPoint = 3
            p.clips[1].speed = 2
            p.stacks = [ClipStack(clipIDs: [p.clips[1].id, p.clips[2].id])]
            p.stacks[0].open = true   // open: its clips are edited one by one
            p.overlays = [Overlay(kind: .text("Hi"), start: p.clipStarts[n - 1] + 0.5, duration: 1)]
        }
        p.normalizeOverlays()
        p.cleanStacks()
        let m = EditorModel(project: p, store: ProjectStore())
        m.selectedClipID = p.clips[n > 2 ? 1 : 0].id
        return m
    }

    /// The clip track, Stacks, sounds and captions as they were, the overlays that were there too.
    private func assertOnlyAdded(_ m: EditorModel, _ before: Project, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(m.project.clips, before.clips, file: file, line: line)
        XCTAssertEqual(m.project.stacks, before.stacks, file: file, line: line)
        XCTAssertEqual(m.project.audio, before.audio, file: file, line: line)
        XCTAssertEqual(m.project.captionTracks, before.captionTracks, file: file, line: line)
        XCTAssertEqual(m.project.overlays.count, before.overlays.count + 1, file: file, line: line)
        for o in before.overlays {
            let now = m.project.overlays.first { $0.id == o.id }
            XCTAssertEqual(now?.start, o.start, file: file, line: line)
            XCTAssertEqual(now?.duration, o.duration, file: file, line: line)
        }
    }

    private func assertCopy(_ o: Overlay, of c: Clip, at start: Double, file: StaticString = #filePath, line: UInt = #line) {
        guard case .video(let f, _, let inPoint) = o.kind else { return XCTFail("not a video", file: file, line: line) }
        XCTAssertEqual(f, c.mediaFile, file: file, line: line)
        XCTAssertEqual(inPoint, c.inPoint, accuracy: 1e-6, file: file, line: line)
        XCTAssertEqual(o.duration, c.duration, accuracy: 1e-6, file: file, line: line)
        XCTAssertEqual(o.speed, c.speed, accuracy: 1e-6, file: file, line: line)
        XCTAssertEqual(o.start, start, accuracy: 0.02, file: file, line: line)
        XCTAssertEqual(o.volume, 0, "the clip still plays this sound", file: file, line: line)
    }

    private func assertUndone(_ m: EditorModel, _ before: Project, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(m.project.clips, before.clips, file: file, line: line)
        XCTAssertEqual(m.project.stacks, before.stacks, file: file, line: line)
        XCTAssertEqual(m.project.overlays, before.overlays, file: file, line: line)
        XCTAssertFalse(m.canUndo, file: file, line: line)
    }

    func testButtonCopiesTheClipRightAboveIt() async throws {
        let m = try await model()
        defer { m.tearDown() }
        let before = m.project
        m.copyClipAsOverlay()
        assertOnlyAdded(m, before)
        let o = try XCTUnwrap(m.project.overlays.first { $0.id == m.selectedOverlayID })
        assertCopy(o, of: before.clips[1], at: before.clipStarts[1])
        XCTAssertEqual(m.project.clips[1].volume, before.clips[1].volume)
        m.undo()
        assertUndone(m, before)
    }

    func testSwipeUpCopiesAndFollowsTheFinger() async throws {
        let m = try await model()
        defer { m.tearDown() }
        let before = m.project
        XCTAssertTrue(m.liftBegin(before.clips[1].id, copy: true))
        assertOnlyAdded(m, before)          // while the finger is up already
        m.liftMove(by: 3)
        m.liftMove(by: 1.5)
        assertOnlyAdded(m, before)
        let id = try XCTUnwrap(m.clipLift?.overlayID)
        let held = try XCTUnwrap(m.project.overlays.first { $0.id == id }).start
        XCTAssertEqual(held, before.clipStarts[1] + 1.5, accuracy: 0.5)   // it may snap to an edge nearby
        m.liftEnd(keep: true)
        XCTAssertNil(m.clipLift)
        assertOnlyAdded(m, before)
        XCTAssertEqual(m.selectedOverlayID, id)
        XCTAssertNil(m.selectedClipID)
        assertCopy(try XCTUnwrap(m.project.overlays.first { $0.id == id }), of: before.clips[1], at: held)
        m.undo()
        assertUndone(m, before)
    }

    func testBackDownLeavesNothing() async throws {
        let m = try await model()
        defer { m.tearDown() }
        let before = m.project
        m.liftBegin(before.clips[1].id, copy: true)
        m.liftMove(by: 2)
        m.liftEnd(keep: false)
        XCTAssertEqual(m.project, before)
        XCTAssertFalse(m.canUndo)
        XCTAssertEqual(m.selectedClipID, before.clips[1].id)
        XCTAssertNil(m.clipLift)
    }

    func testWorksWithTheOnlyClip() async throws {
        let m = try await model(1)
        defer { m.tearDown() }
        let before = m.project
        XCTAssertTrue(m.liftBegin(before.clips[0].id, copy: true))
        m.liftEnd(keep: true)
        assertOnlyAdded(m, before)
        assertCopy(m.project.overlays[0], of: before.clips[0], at: 0)
        m.undo()
        assertUndone(m, before)
        m.selectedClipID = before.clips[0].id
        m.copyClipAsOverlay()
        assertOnlyAdded(m, before)
    }

    /// Moving a clip into the layers: copy it, then delete the clip. The copy stays.
    func testCopyThenDeleteMovesTheClip() async throws {
        let m = try await model()
        defer { m.tearDown() }
        let c = m.project.clips[1]
        m.copyClipAsOverlay()
        let id = try XCTUnwrap(m.selectedOverlayID)
        m.selectedClipID = c.id
        m.deleteSelected()
        XCTAssertFalse(m.project.clips.contains { $0.id == c.id })
        XCTAssertTrue(m.project.overlays.contains { $0.id == id })
    }

    /// Mac (a free canvas): dragging a clip up, and To layer, still move it, with its sound; only Copy as overlay copies.
    func testMovingUpIsNotACopy() async throws {
        let m = try await model()
        defer { m.tearDown() }
        let before = m.project
        let c = before.clips[1]
        XCTAssertTrue(m.liftBegin(c.id, copy: false))
        m.liftEnd(keep: true)
        XCTAssertFalse(m.project.clips.contains { $0.id == c.id })
        let o = try XCTUnwrap(m.project.overlays.first { $0.id == m.selectedOverlayID })
        XCTAssertEqual(o.volume, c.volume, "the sound moves with it")
        m.undo()
        assertUndone(m, before)
        XCTAssertTrue(m.liftBegin(c.id, copy: false))
        m.liftEnd(keep: false)
        XCTAssertEqual(m.project.clips, before.clips)
        XCTAssertEqual(m.selectedClipID, c.id)
        // the only clip can't leave V1, but it can be copied
        let one = try await model(1)
        defer { one.tearDown() }
        let only = one.project.clips[0].id
        XCTAssertFalse(one.liftBegin(only, copy: false))
        one.selectedClipID = only
        one.copyClipAsOverlay()
        XCTAssertEqual(one.project.overlays.count, 1)
        // what a drag does by itself: a move on the Mac, a copy on iPhone and iPad
        one.undo()
        XCTAssertEqual(one.liftBegin(only), !Device.mac)
    }

    func testQuickMenuAction() {
        XCTAssertTrue(QuickAction.copyAsOverlay.pro)
        XCTAssertTrue(QuickAction.copyAsOverlay.forStills)
        XCTAssertFalse(QuickAction.standard.contains(.copyAsOverlay))
        // at the end of the bar since 1.5 24, the Mac keeps it in its Cut category
        XCTAssertEqual(ToolGroup.of(QuickAction.copyAsOverlay.title), Device.mac ? .cut : .rare)
        // a choice saved before the button went away comes back as it was
        let d = UserDefaults.standard
        let old = d.string(forKey: "quickActions")
        defer { if let old { d.set(old, forKey: "quickActions") } else { d.removeObject(forKey: "quickActions") } }
        d.set("volume,copyAsOverlay,delete", forKey: "quickActions")
        XCTAssertEqual(Defaults.quickActions, [.volume, .copyAsOverlay, .delete])
    }
}
