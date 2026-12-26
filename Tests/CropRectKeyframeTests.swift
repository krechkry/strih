import UIKit
import XCTest
@testable import Bombocut

/// The Rectangle crop keyframes the way the editor does it (inbox 2026-12-11: "it doesn't remember the position of
/// its points"): a keyframe, the edges dragged, the playhead moved, dragged again. Each keyframe keeps its own
/// rectangle and the preview / export in between is blended. Clips and picture / video layers.
@MainActor
final class CropRectKeyframeTests: XCTestCase {
    private func stillClip() async throws -> Clip {
        let size = CGSize(width: 320, height: 180)
        let img = UIGraphicsImageRenderer(size: size).image { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }
        let png = FileManager.default.temporaryDirectory.appendingPathComponent("croprect-\(UUID().uuidString).png")
        try img.pngData()!.write(to: png)
        let video = try await StillVideo.make(fromImageAt: png)
        let info = try await Media.probe(video)
        return StillVideo.clip(video, size: info.size, duration: 4)
    }

    /// A drag on the preview: one live edit.
    private func drag(_ model: EditorModel, _ change: (inout CropRect) -> Void) {
        model.liveEditBegan()
        model.editCrop(change)
        model.liveEditEnded()
    }

    func testClipRectangleKeepsEachKeyframe() async throws {
        var p = Project(name: "Crop rect")
        p.clips = [try await stillClip()]
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        model.selectedClipID = p.clips[0].id
        model.transformTab = .crop
        model.transformPanelOpen = true

        model.scrub(to: 0.5)
        model.toggleAnyKeyframe()
        drag(model) { $0.left = 0.1; $0.top = 0.2 }
        model.scrub(to: 3.5)
        drag(model) { $0.left = 0.5; $0.right = 0.1; $0.bottom = 0.3 }

        let c = model.project.clips[0]
        XCTAssertEqual(c.keyframes.map(\.group), [.crop, .crop])
        model.scrub(to: 0.5)
        XCTAssertEqual(model.editedCrop?.left ?? -1, 0.1, accuracy: 1e-6)
        XCTAssertEqual(model.editedCrop?.top ?? -1, 0.2, accuracy: 1e-6)
        model.scrub(to: 3.5)
        XCTAssertEqual(model.editedCrop?.left ?? -1, 0.5, accuracy: 1e-6)
        XCTAssertEqual(model.editedCrop?.right ?? -1, 0.1, accuracy: 1e-6)
        XCTAssertEqual(model.editedCrop?.bottom ?? -1, 0.3, accuracy: 1e-6)
        // what the compositor draws (preview and export) is the same
        let mid = c.lookState.crop(atSource: c.retime.source(atLocal: 2))
        XCTAssertNotNil(mid)
        XCTAssertGreaterThan(mid!.left, 0.1)
        XCTAssertLessThan(mid!.left, 0.5)

        // back on the first keyframe, a drag changes only that one
        model.scrub(to: 0.5)
        drag(model) { $0.left = 0.3 }
        model.scrub(to: 0.5)
        XCTAssertEqual(model.editedCrop?.left ?? -1, 0.3, accuracy: 1e-6)
        model.scrub(to: 3.5)
        XCTAssertEqual(model.editedCrop?.left ?? -1, 0.5, accuracy: 1e-6)
    }

    func testLayerRectangleKeepsEachKeyframe() async throws {
        var p = Project(name: "Crop rect layer")
        p.clips = [try await stillClip()]
        p.overlays = [Overlay(kind: .image(file: "pic.png"), start: 0, duration: 4)]
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        model.selectOverlay(p.overlays[0].id)
        model.transformTab = .crop
        model.transformPanelOpen = true

        model.scrub(to: 0.5)
        model.toggleAnyKeyframe()
        drag(model) { $0.left = 0.1; $0.top = 0.2 }
        model.scrub(to: 3.5)
        drag(model) { $0.left = 0.5; $0.bottom = 0.3 }

        let o = model.project.overlays[0]
        XCTAssertEqual(o.keyframes.map(\.group), [.crop, .crop])
        XCTAssertEqual(o.crop(at: 0.5)?.left ?? -1, 0.1, accuracy: 1e-6)
        XCTAssertEqual(o.crop(at: 0.5)?.top ?? -1, 0.2, accuracy: 1e-6)
        XCTAssertEqual(o.crop(at: 3.5)?.left ?? -1, 0.5, accuracy: 1e-6)
        XCTAssertEqual(o.crop(at: 3.5)?.bottom ?? -1, 0.3, accuracy: 1e-6)
        let mid = o.crop(at: 2)?.left ?? -1
        XCTAssertGreaterThan(mid, 0.1)
        XCTAssertLessThan(mid, 0.5)
        model.scrub(to: 3.5)
        XCTAssertEqual(model.editedCrop?.left ?? -1, 0.5, accuracy: 1e-6)

        // a split keeps the crop on both halves where it was cut
        let cut = o.crop(at: 2)
        XCTAssertEqual(o.trimmed(head: 2, tail: 0)?.crop(at: 2), cut)
        XCTAssertEqual(o.trimmed(head: 0, tail: 2)?.crop(at: 2), cut)
    }

    /// Crop > Apply to: the whole crop goes along, its keyframes too (placed at the same part of each clip).
    func testApplyCropCopiesTheKeyframedRectangle() async throws {
        var p = Project(name: "Crop apply")
        let still = try await stillClip()
        p.clips = (0..<3).map { _ in var n = still; n.id = UUID(); return n }
        var a = CropRect(); a.left = 0.1
        var b = CropRect(); b.left = 0.5; b.radius = 0.4
        var k0 = SharedKeyframe(t: p.clips[0].inPoint + 1, look: p.clips[0].staticLook, ease: .linear); k0.crop = a
        var k1 = SharedKeyframe(t: p.clips[0].inPoint + 3, look: p.clips[0].staticLook, ease: .linear); k1.crop = b
        p.clips[0].sharedKeyframes = [k0, k1]
        // the third clip had a crop of its own on a keyframe: it is replaced
        var old = CropRect(); old.top = 0.4
        var k2 = SharedKeyframe(t: p.clips[2].inPoint + 2, look: p.clips[2].staticLook); k2.crop = old
        p.clips[2].sharedKeyframes = [k2]
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        model.selectedClipID = p.clips[0].id

        model.applyToAll(.crop)
        let src = model.project.clips[0]
        for j in 1..<3 {
            let c = model.project.clips[j]
            for local in [0.0, 1.0, 2.0, 3.0, 4.0] {
                let mine = c.crop(atSource: c.retime.source(atLocal: local))
                let theirs = src.crop(atSource: src.retime.source(atLocal: local))
                XCTAssertEqual(mine?.left ?? 0, theirs?.left ?? 0, accuracy: 1e-6, "clip \(j) at \(local)")
                XCTAssertEqual(mine?.top ?? 0, theirs?.top ?? 0, accuracy: 1e-6, "clip \(j) at \(local)")
                XCTAssertEqual(mine?.radius ?? 0, theirs?.radius ?? 0, accuracy: 1e-6, "clip \(j) at \(local)")
            }
        }
    }

    /// A curve tapped point after point on something with crop keyframes: it stays a curve from the first tap on (it
    /// went back to Rectangle until it had three points, inbox 2026-12-23).
    func testCurveIsTappedTogetherOnAKeyframe() async throws {
        var p = Project(name: "Crop curve")
        let clip = try await stillClip()
        p.clips = [clip]
        var o = Overlay(kind: .video(file: clip.mediaFile, sourceDuration: clip.sourceDuration, inPoint: 0), start: 0, duration: 4)
        o.aspect = 16.0 / 9
        p.overlays = [o]
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        for layer in [false, true] {
            model.selectedClipID = layer ? nil : clip.id
            model.selectedOverlayID = layer ? o.id : nil
            model.transformTab = .crop
            model.transformPanelOpen = true
            model.scrub(to: 0.5)
            model.toggleAnyKeyframe()
            drag(model) { $0.left = 0.1 }
            var c = try XCTUnwrap(model.editedCrop)
            c.kind = .curve
            model.setCropShape(c)
            XCTAssertEqual(model.editedCrop?.kind, .curve, "layer \(layer)")
            for (n, q) in [CropPoint(x: 0.2, y: 0.2), CropPoint(x: 0.8, y: 0.2), CropPoint(x: 0.5, y: 0.8)].enumerated() {
                model.editCrop { $0.points.append(q) }
                XCTAssertEqual(model.editedCrop?.kind, .curve)
                XCTAssertEqual(model.editedCrop?.points.count, n + 1)
            }
            // back to Rectangle: it finds its edges as they were
            c = try XCTUnwrap(model.editedCrop)
            c.kind = .rect
            model.setCropShape(c)
            XCTAssertEqual(model.editedCrop?.left ?? 0, 0.1, accuracy: 1e-6)
            XCTAssertEqual(model.editedCrop?.points.count, 3)
        }
    }
}
