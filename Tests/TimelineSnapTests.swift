import UIKit
import XCTest
@testable import Bombocut

/// Layers snap exactly onto clip edges (iOS 1.5.2 36, Krystof: "mám tam pak vždycky jeden frame bez overlay",
/// inbox `1.5.2-snap-overlay-*.png`). A cut falls wherever the clips' lengths put it (24 / 25 / 60 fps footage, a
/// speed change); a layer starting on it must show on every frame of the clip after it, at any frame rate.
@MainActor
final class TimelineSnapTests: XCTestCase {
    /// `n` frames at `fps`, added up one frame at a time (the way clip lengths add up into a cut's time).
    private func cut(frames n: Int, fps: Double) -> Double {
        var t = 0.0
        for _ in 0..<n { t += 1 / fps }
        return t
    }

    /// Frames of a composition at `fps` from `from` to `to`, as the compositor asks for them.
    private func frames(_ fps: Double, from: Double, to: Double) -> [Double] {
        let a = Int((from * fps).rounded(.down)), b = Int((to * fps).rounded(.up))
        return (a...b).map { Double($0) / fps }
    }

    func testSnappedStartIsTheCutAt24_25_30_60() {
        for fps in [24.0, 25.0, 30.0, 60.0] {
            let c = cut(frames: 93, fps: fps)
            let edges = [0, c, c + 4]
            // a drag that snapped onto the cut (a hair off from adding seconds) lands exactly on it
            XCTAssertEqual(TimelineSnap.place(start: c + 1e-12, length: 2, clipEdges: edges, fps: EditorModel.fps), c, "\(fps)")
            XCTAssertEqual(TimelineSnap.place(start: c - 0.0015, length: 2, clipEdges: edges, fps: EditorModel.fps), c, "\(fps)")
            // moved by its end onto the cut: the end stays exactly on it
            let s = TimelineSnap.place(start: c - 1, length: 1, clipEdges: edges, fps: EditorModel.fps)
            XCTAssertEqual(s + 1, c, accuracy: 1e-12, "\(fps)")
            // a head trim (the end stays on the cut): the start goes to a whole frame as before
            let h = TimelineSnap.place(start: c - 1.234, length: nil, clipEdges: edges, fps: EditorModel.fps)
            XCTAssertEqual(h, ((c - 1.234) * 30 + 1e-6).rounded(.down) / 30, "\(fps)")
        }
    }

    /// Every frame of the clip after the cut has the layer, none before it, at every frame rate.
    func testNoFrameWithoutTheLayerAfterTheCut() {
        for footage in [24.0, 25.0, 30.0, 60.0] {
            let c = cut(frames: 93, fps: footage)
            let start = TimelineSnap.place(start: c, length: 2, clipEdges: [0, c], fps: EditorModel.fps)
            for render in [24.0, 25.0, 30.0, 60.0] {
                for f in frames(render, from: c - 0.2, to: c + 0.2) {
                    // the clip after the cut is on this frame when it is at or past the cut, in the composition's ticks
                    let clipAfter = TimelineSnap.ticks(f) >= TimelineSnap.ticks(c)
                    XCTAssertEqual(TimelineSnap.covers(f, start: start, end: start + 2), clipAfter,
                                   "footage \(footage), render \(render), frame \(f)")
                }
            }
        }
    }

    /// The old way: the snapped start went to the next whole 30 fps frame, and 25 fps footage lost a frame there.
    func testOldRoundingLostAFrame() {
        let c = 93.0 / 25.0   // 3.72 s, a 25 fps cut
        let old = (c * 30 - 1e-6).rounded(.up) / 30
        XCTAssertGreaterThan(old, c)
        XCTAssertFalse(TimelineSnap.covers(c, start: old, end: old + 2))
        XCTAssertTrue(TimelineSnap.covers(c, start: TimelineSnap.place(start: c, length: 2, clipEdges: [c], fps: 30), end: c + 2))
    }

    /// Seconds added up drift a hair past the frame's own time: still the same frame.
    func testCoversDespiteAddedUpSeconds() {
        let start = cut(frames: 93, fps: 25)
        let frame = 93.0 / 25.0
        XCTAssertTrue(TimelineSnap.covers(frame, start: start, end: start + 1))
        XCTAssertFalse(TimelineSnap.covers(frame, start: 0, end: start))
    }

    func testEdgesAfterASpeedChange() {
        var a = Clip(mediaFile: "a.mov", sourceDuration: 10)
        a.outPoint = 4.03
        a.speed = 1.5            // 2.6867 s: between frames at every rate
        var b = Clip(mediaFile: "b.mov", sourceDuration: 10)
        b.inPoint = 0.37
        b.outPoint = 5
        b.speed = 0.7
        var p = Project(name: "speed")
        p.clips = [a, b, Clip(mediaFile: "c.mov", sourceDuration: 3)]
        let edges = TimelineSnap.clipEdges(starts: p.clipStarts, durations: p.clips.map(\.duration))
        for k in 1..<p.clips.count {
            let c = p.clipStarts[k]
            XCTAssertNotEqual((c * 30).rounded() / 30, c, accuracy: 1e-6)
            let s = TimelineSnap.place(start: c + 1e-9, length: 1, clipEdges: edges, fps: EditorModel.fps)
            XCTAssertEqual(s, c)
            for render in [24.0, 25.0, 30.0, 60.0] {
                for f in frames(render, from: c - 0.1, to: c + 0.1) {
                    XCTAssertEqual(TimelineSnap.covers(f, start: s, end: s + 1), TimelineSnap.ticks(f) >= TimelineSnap.ticks(c))
                }
            }
        }
    }

    /// The playhead dropped on a cut rests on the next whole frame: as a target it is the cut.
    func testPlayheadOnACutIsTheCut() {
        let c = 93.0 / 25.0
        let head = (c * 30 - 1e-6).rounded(.up) / 30
        XCTAssertEqual(TimelineSnap.playhead(head, clipEdges: [0, c, 8], fps: 30), c)
        XCTAssertEqual(TimelineSnap.playhead(head + 1 / 30, clipEdges: [0, c, 8], fps: 30), head + 1 / 30)
        XCTAssertEqual(TimelineSnap.playhead(2, clipEdges: [0, c, 8], fps: 30), 2)
    }

    /// A trim toward a clip edge stops on it from further away than other edges, and goes past with more movement.
    func testClipEdgesHoldHarder() {
        let px = 2000.0   // zoomed in, like the screenshots
        let reach = TimelineSnap.reachPoints / px, clipReach = TimelineSnap.clipReachPoints / px
        let targets = [TimelineSnap.Target(t: 3.72, clip: true), TimelineSnap.Target(t: 3.80, clip: false)]
        XCTAssertEqual(TimelineSnap.nearest(3.72 + 14 / px, targets, reach: reach, clipReach: clipReach)?.t, 3.72)
        XCTAssertNil(TimelineSnap.nearest(3.72 + 20 / px, targets, reach: reach, clipReach: clipReach))
        XCTAssertNil(TimelineSnap.nearest(3.80 + 14 / px, targets, reach: reach, clipReach: clipReach))
        // equally far (in points): the clip edge wins
        let both = [TimelineSnap.Target(t: 3.72, clip: true), TimelineSnap.Target(t: 3.72 + 10 / px, clip: false)]
        XCTAssertEqual(TimelineSnap.nearest(3.72 + 5 / px, both, reach: reach, clipReach: clipReach)?.t, 3.72)
    }

    func testMoveSnapsEitherEndExactly() {
        let targets = [TimelineSnap.Target(t: 3.72, clip: true), TimelineSnap.Target(t: 11.92, clip: true)]
        let m = TimelineSnap.move(start: 3.7205, length: 2, targets, reach: 0.005, clipReach: 0.01)
        XCTAssertEqual(m?.start, 3.72)
        let e = TimelineSnap.move(start: 9.9195, length: 2, targets, reach: 0.005, clipReach: 0.01)
        XCTAssertEqual(e?.start ?? 0, 9.92, accuracy: 1e-12)
        XCTAssertEqual(e?.at.t, 11.92)
        XCTAssertNil(TimelineSnap.move(start: 5, length: 2, targets, reach: 0.005, clipReach: 0.01))
    }

    // MARK: In the editor

    private static var still: Clip?

    private func clip() async throws -> Clip {
        if Self.still == nil {
            let size = CGSize(width: 320, height: 180)
            let img = UIGraphicsImageRenderer(size: size).image { ctx in
                UIColor.systemPink.setFill()
                ctx.fill(CGRect(origin: .zero, size: size))
            }
            let png = FileManager.default.temporaryDirectory.appendingPathComponent("snap-\(UUID().uuidString).png")
            try img.pngData()!.write(to: png)
            let video = try await StillVideo.make(fromImageAt: png)
            let info = try await Media.probe(video)
            Self.still = StillVideo.clip(video, size: info.size, duration: 4)
        }
        var c = Self.still!
        c.id = UUID()
        return c
    }

    /// Three clips whose cuts are off the 30 fps grid (a trim at 25 fps and a speed change), a picture over the
    /// second one.
    private func model() async throws -> (EditorModel, UUID) {
        var p = Project(name: "Snap")
        for _ in 0..<3 { p.clips.append(try await clip()) }
        p.clips[0].outPoint = 93.0 / 25.0
        p.clips[1].speed = 1.5
        let pic = Overlay(kind: .text("Hi"), start: p.clipStarts[1] + 0.5, duration: 1)
        p.overlays = [pic]
        p.normalizeOverlays()
        let m = EditorModel(project: p, store: ProjectStore())
        // closed after the test: an open project holds up cleaning up for the tests after it
        addTeardownBlock { @MainActor in m.tearDown() }
        return (m, pic.id)
    }

    func testLayerMovedOntoACutStaysOnIt() async throws {
        let (m, id) = try await model()
        for k in 1...2 {
            let c = m.project.clipStarts[k]
            // its start onto the cut
            m.overlayTiming(id, start: c, duration: 1, done: true)
            XCTAssertEqual(m.project.overlays[0].start, c)
            // its end onto the cut
            m.overlayTiming(id, start: c - 1, duration: 1, done: true)
            XCTAssertEqual(m.project.overlays[0].end, c, accuracy: 1e-9)
        }
    }

    func testHeadAndTailTrimOntoACut() async throws {
        let (m, id) = try await model()
        let c1 = m.project.clipStarts[1], c2 = m.project.clipStarts[2]
        m.overlayTiming(id, start: c1 + 0.5, duration: c2 - c1 - 0.5 + 0.2, done: true)
        // the head trimmed back onto the cut, the end stays
        let end = m.project.overlays[0].end
        m.overlayTiming(id, start: c1, duration: end - c1, done: true)
        XCTAssertEqual(m.project.overlays[0].start, c1)
        XCTAssertEqual(m.project.overlays[0].end, end, accuracy: 1e-9)
        // the tail trimmed onto the next cut, the start stays
        m.overlayTiming(id, start: c1, duration: c2 - c1, done: true)
        XCTAssertEqual(m.project.overlays[0].start, c1)
        XCTAssertEqual(m.project.overlays[0].end, c2, accuracy: 1e-9)
        XCTAssertFalse(TimelineSnap.covers(c2, start: c1, end: m.project.overlays[0].end))
    }

    func testSnapEdgeHoldsOnTheCutWhenZoomedIn() async throws {
        let (m, id) = try await model()
        m.pxPerSec = 2000
        let c = m.project.clipStarts[1]
        m.currentTime = 0
        XCTAssertEqual(m.snapEdge(c - 14 / 2000, .overlay, id: id), c)
        XCTAssertEqual(m.snapEdge(c + 14 / 2000, .overlay, id: id), c)
        XCTAssertEqual(m.snapEdge(c - 30 / 2000, .overlay, id: id), c - 30 / 2000)
        // the playhead resting on the first frame after the cut: snapping to it puts the layer on the cut
        m.currentTime = (c * 30 - 1e-6).rounded(.up) / 30
        XCTAssertEqual(m.snapEdge(m.currentTime + 3 / 2000, .overlay, id: id), c)
        m.laneDragEnded()
    }

    func testCopyAsOverlayStartsOnTheClip() async throws {
        let (m, _) = try await model()
        m.selectedClipID = m.project.clips[1].id
        m.copyClipAsOverlay()
        let copy = try XCTUnwrap(m.project.overlays.first { $0.kind.isVideo })
        XCTAssertEqual(copy.start, m.project.clipStarts[1])
        XCTAssertEqual(copy.end, m.project.clipStarts[2], accuracy: 1e-9)
    }
}
