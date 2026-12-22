import UIKit
import XCTest
@testable import Bombocut

/// The Mac's editing keys (docs/mac.md "Audit 1.5.2"): what each one does to the timeline, and that it is one undo step.
@MainActor
final class MacTimelineEditsTests: XCTestCase {
    private static var still: Clip?

    private func clip(_ length: Double) async throws -> Clip {
        if Self.still == nil {
            let size = CGSize(width: 320, height: 180)
            let img = UIGraphicsImageRenderer(size: size).image { ctx in
                UIColor.systemTeal.setFill()
                ctx.fill(CGRect(origin: .zero, size: size))
            }
            let png = FileManager.default.temporaryDirectory.appendingPathComponent("macedits-\(UUID().uuidString).png")
            try img.pngData()!.write(to: png)
            let video = try await StillVideo.make(fromImageAt: png)
            let info = try await Media.probe(video)
            Self.still = StillVideo.clip(video, size: info.size, duration: 4)
        }
        var c = Self.still!
        c.id = UUID()
        c.inPoint = 0
        c.outPoint = length
        return c
    }

    private func model(_ lengths: [Double] = [2, 2, 2]) async throws -> EditorModel {
        var p = Project(name: "Mac edits")
        for l in lengths { p.clips.append(try await clip(l)) }
        let m = EditorModel(project: p, store: ProjectStore())
        MacClipboard.current = nil
        return m
    }

    private func row(_ m: EditorModel) -> [String] {
        m.project.clips.map { ($0.isGap ? "-" : "c") + String(format: "%.1f", $0.duration) }
    }

    func testBackspaceLeavesAGapForwardDeleteClosesIt() async throws {
        let m = try await model()
        let before = m.project
        m.selectedClipID = m.project.clips[1].id
        m.liftSelection()
        XCTAssertEqual(row(m), ["c2.0", "-2.0", "c2.0"])
        XCTAssertNil(m.selectedClipID)
        m.undo()
        XCTAssertEqual(m.project.clips, before.clips)
        m.selectedClipID = m.project.clips[1].id
        m.rippleDeleteSelection()
        XCTAssertEqual(row(m), ["c2.0", "c2.0"])
        m.undo()
        XCTAssertEqual(m.project.clips, before.clips)
    }

    func testDeleteOnAGapClosesIt() async throws {
        let m = try await model()
        m.selectedClipID = m.project.clips[1].id
        m.liftSelection()
        m.selectedClipID = m.project.clips[1].id
        XCTAssertNotNil(m.selectedGap)
        m.liftSelection()
        XCTAssertEqual(row(m), ["c2.0", "c2.0"])
    }

    func testDeleteTakesTheWholeSelection() async throws {
        let m = try await model([1, 1, 1, 1])
        m.select(clips: [m.project.clips[0].id, m.project.clips[2].id])
        m.rippleDeleteSelection()
        XCTAssertEqual(row(m), ["c1.0", "c1.0"])
    }

    func testTrimToPlayheadWithAndWithoutRipple() async throws {
        let m = try await model()
        m.currentTime = 3
        m.trimToPlayhead(leading: true, ripple: false)
        XCTAssertEqual(row(m), ["c2.0", "-1.0", "c1.0", "c2.0"])
        m.undo()
        m.currentTime = 3
        m.trimToPlayhead(leading: false, ripple: true)
        XCTAssertEqual(row(m), ["c2.0", "c1.0", "c2.0"])
        m.undo()
        m.currentTime = 3
        m.trimToPlayhead(leading: true, ripple: true)
        XCTAssertEqual(row(m), ["c2.0", "c1.0", "c2.0"])
        XCTAssertEqual(m.project.clips[1].inPoint, 1, accuracy: 0.01)
    }

    func testNudgeMovesByFramesOverTheNeighbour() async throws {
        let m = try await model()
        let f = EditorModel.fps
        m.selectedClipID = m.project.clips[1].id
        m.nudgeSelection(5)
        XCTAssertEqual(m.project.clips.count, 4)
        XCTAssertTrue(m.project.clips[1].isGap)
        XCTAssertEqual(m.project.clips[1].duration, 5 / f, accuracy: 0.002)
        XCTAssertEqual(m.project.clips[3].duration, 2 - 5 / f, accuracy: 0.002)
        m.undo()
        XCTAssertEqual(row(m), ["c2.0", "c2.0", "c2.0"])
    }

    func testCopyPasteOverwritesAndInserts() async throws {
        let m = try await model()
        m.selectedClipID = m.project.clips[0].id
        XCTAssertTrue(m.macCopy())
        m.currentTime = 3
        m.macPaste(insert: false)
        XCTAssertEqual(row(m), ["c2.0", "c1.0", "c2.0", "c1.0"])
        XCTAssertEqual(m.selectedClipID, m.project.clips[2].id)
        m.undo()
        m.currentTime = 2
        m.macPaste(insert: true)
        XCTAssertEqual(row(m), ["c2.0", "c2.0", "c2.0", "c2.0"])
        XCTAssertEqual(Set(m.project.clips.map(\.id)).count, 4)
    }

    func testPasteLookOnTheSelection() async throws {
        let m = try await model()
        m.mutateInPlace { $0.clips[0].opacity = 0.5 }
        m.selectedClipID = m.project.clips[0].id
        XCTAssertTrue(m.macCopy())
        m.select(clips: [m.project.clips[1].id, m.project.clips[2].id])
        m.macPasteAttributes()
        XCTAssertEqual(m.project.clips.map(\.opacity), [0.5, 0.5, 0.5])
        m.undo()
        XCTAssertEqual(m.project.clips.map(\.opacity), [0.5, 1, 1])
    }

    func testEnableTogglesAllSelectedTogether() async throws {
        let m = try await model()
        m.select(clips: [m.project.clips[0].id, m.project.clips[1].id])
        m.macToggleEnabled()
        XCTAssertEqual(m.project.clips.map(\.isOff), [true, true, false])
        m.macToggleEnabled()
        XCTAssertEqual(m.project.clips.map(\.isOff), [false, false, false])
    }

    func testMarkClipAndClear() async throws {
        let m = try await model()
        m.currentTime = 3
        m.markClip(selection: false)
        XCTAssertEqual(m.exportPart?.start ?? -1, 2, accuracy: 0.01)
        XCTAssertEqual(m.exportPart?.end ?? -1, 4, accuracy: 0.01)
        m.clearMark(leading: true)
        XCTAssertEqual(m.exportPart?.start ?? -1, 0, accuracy: 0.01)
        m.clearMark(leading: false)
        XCTAssertNil(m.exportPart)
    }

    func testSelecting() async throws {
        let m = try await model()
        m.currentTime = 3
        m.selectClipAtPlayhead()
        XCTAssertEqual(m.selectedClipID, m.project.clips[1].id)
        XCTAssertEqual(m.currentTime, 3, accuracy: 0.01)
        m.deselectAll()
        m.selectFromHere(forward: true)
        XCTAssertEqual(m.macClipIDs, [m.project.clips[1].id, m.project.clips[2].id])
        m.selectAllClips()
        XCTAssertEqual(m.macClipIDs.count, 3)
        m.macClick(m.project.clips[2].id)
        XCTAssertEqual(m.macClipIDs, [m.project.clips[2].id])
        XCTAssertEqual(m.currentTime, 3, accuracy: 0.01)
    }

    func testTransitionOnTheNearestCut() async throws {
        let m = try await model()
        m.currentTime = 1.8
        m.macAddTransition()
        XCTAssertNotNil(m.project.clips[1].cut)
        m.macAddTransition()
        XCTAssertNil(m.project.clips[1].cut)
    }

    func testSnapTakesTheNearestEdge() {
        let hit = MacTimeline.snap([1.0, 3.0], to: [1.3, 3.1, 5], reach: 0.2)
        XCTAssertEqual(hit?.edge, 3.1)
        XCTAssertEqual(hit?.move ?? 0, 0.1, accuracy: 1e-9)
        XCTAssertNil(MacTimeline.snap([1.0], to: [1.3], reach: 0.2))
        XCTAssertNil(MacTimeline.snap([1.0], to: [1.0], reach: 0))
    }
}
