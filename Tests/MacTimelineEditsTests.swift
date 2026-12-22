import AVFoundation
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
        m.macClick(m.project.clips[1].id)
        XCTAssertNotNil(m.selectedGap)
        XCTAssertNil(m.selectedClipID)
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

    func testDragMovesOverAndCancelsClean() async throws {
        let m = try await model()
        let before = m.project
        m.currentTime = 0
        m.clipMoveBegan(m.project.clips[0].id)
        m.clipMoveChanged(by: 1)
        XCTAssertEqual(row(m), ["-1.0", "c2.0", "c1.0", "c2.0"])
        m.clipMoveEnded(keep: false)
        XCTAssertEqual(m.project, before)
        m.clipMoveBegan(m.project.clips[2].id)
        m.clipMoveChanged(by: 3)
        m.clipMoveEnded()
        XCTAssertEqual(row(m), ["c2.0", "c2.0", "-3.0", "c2.0"])
        m.undo()
        XCTAssertEqual(m.project.clips, before.clips)
    }

    func testFreeTrimLeavesTheRest() async throws {
        let m = try await model()
        m.currentTime = 0
        let id = m.project.clips[1].id
        m.trimBegan(id, leading: false, free: true)
        m.trimChanged(id, leading: false, delta: -1)
        m.trimChanged(id, leading: false, delta: -0.5)
        m.trimEnded(id, leading: false)
        XCTAssertEqual(row(m), ["c2.0", "c1.5", "-0.5", "c2.0"])
        XCTAssertEqual(m.currentTime, 0, accuracy: 0.01)
        m.undo()
        XCTAssertEqual(row(m), ["c2.0", "c2.0", "c2.0"])
    }

    func testBlade() async throws {
        let m = try await model()
        m.bladeClip(at: 3)
        XCTAssertEqual(row(m), ["c2.0", "c1.0", "c1.0", "c2.0"])
        XCTAssertEqual(Set(m.project.clips.map(\.id)).count, 4)
    }

    /// The engine: footage, black for as long as the gap is, footage again, and the file says the same after a save.
    func testGapPlaysBlackAndSurvivesSaving() async throws {
        let m = try await model()
        m.selectedClipID = m.project.clips[1].id
        m.liftSelection()
        let p = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(m.project))
        XCTAssertEqual(p.clips, m.project.clips)
        XCTAssertTrue(p.clips[1].isGap)
        XCTAssertEqual(p.mediaItems.count, 1, "a gap is no media")
        let built = try await CompositionBuilder.build(project: p, renderSize: CGSize(width: 320, height: 180), fps: 30)
        XCTAssertEqual(built.duration, 6, accuracy: 0.05)
        let gen = AVAssetImageGenerator(asset: built.composition)
        gen.videoComposition = built.videoComposition
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        func light(_ t: Double) async throws -> Int {
            let (img, _) = try await gen.image(at: CMTime(seconds: t, preferredTimescale: 600))
            var px = [UInt8](repeating: 0, count: 4)
            let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.interpolationQuality = .medium
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return Int(px[0]) + Int(px[1]) + Int(px[2])
        }
        let before = try await light(1), inside = try await light(3), after = try await light(5)
        XCTAssertGreaterThan(before, 60)
        XCTAssertLessThan(inside, 20)
        XCTAssertEqual(after, before, accuracy: 20)
    }

    /// An empty stand-in left behind by an app that quit while writing it is made again, also when asked twice at once.
    func testStandInIsMadeAgainWhenBroken() async throws {
        let first = await MissingClip.url()
        let u = try XCTUnwrap(first)
        try Data().write(to: u)
        async let a = MissingClip.url()
        async let b = MissingClip.url()
        let both = await [a, b]
        XCTAssertEqual(both, [u, u])
        let info = try await Media.probe(u)
        XCTAssertGreaterThan(info.duration, 1)
    }

    /// A clip dragged up into a layer leaves its place empty, a layer dragged down goes over what is there.
    func testUpIntoALayerAndBackDown() async throws {
        let m = try await model()
        let id = m.project.clips[1].id
        XCTAssertTrue(m.liftBegin(id, copy: false, gap: true))
        m.liftEnd(keep: true)
        XCTAssertEqual(row(m), ["c2.0", "-2.0", "c2.0"])
        XCTAssertEqual(m.project.overlays.count, 1)
        XCTAssertEqual(m.project.overlays[0].start, 2, accuracy: 0.05)
        m.selectOverlay(m.project.overlays[0].id)
        m.moveOverlayToMainTrack(over: true)
        XCTAssertEqual(m.project.overlays.count, 0)
        XCTAssertEqual(m.project.clips.filter { !$0.isGap }.count, 3)
        XCTAssertEqual(m.project.duration, 6, accuracy: 0.05)
    }

    func testZones() {
        // a 100 point clip, a 60 point gap, a 100 point clip, a 100 point clip
        let xs: [CGFloat] = [0, 100, 160, 260, 360], gaps = [false, true, false, false]
        func z(_ x: CGFloat) -> MacTimeline.Zone { MacTimeline.zone(x, xs: xs, gaps: gaps) }
        XCTAssertEqual(z(1), .head(0))
        XCTAssertEqual(z(50), .clip(0))
        XCTAssertEqual(z(95), .tail(0))
        XCTAssertEqual(z(103), .tail(0))
        XCTAssertEqual(z(130), .gap(1))
        XCTAssertEqual(z(155), .head(2))
        XCTAssertEqual(z(250), .tail(2))
        XCTAssertEqual(z(258), .cut(3))
        XCTAssertEqual(z(262), .cut(3))
        XCTAssertEqual(z(268), .head(3))
        XCTAssertEqual(z(365), .tail(3))
        XCTAssertEqual(z(400), .none)
        XCTAssertEqual(z(-1), .none)
    }

    func testSnapTakesTheNearestEdge() {
        let hit = MacTimeline.snap([1.0, 3.0], to: [1.3, 3.1, 5], reach: 0.2)
        XCTAssertEqual(hit?.edge, 3.1)
        XCTAssertEqual(hit?.move ?? 0, 0.1, accuracy: 1e-9)
        XCTAssertNil(MacTimeline.snap([1.0], to: [1.3], reach: 0.2))
        XCTAssertNil(MacTimeline.snap([1.0], to: [1.0], reach: 0))
    }
}
