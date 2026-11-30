import XCTest
@testable import Bombocut

/// Masks (the Crop shapes) change over time with keyframes: each keyframe keeps its own crop, and the crop in
/// between is blended (inbox 2026-12-01: "it looks like they key, but nothing happens").
final class CropKeyframeTests: XCTestCase {
    private func ellipse(_ cx: Double, _ r: Double, feather: Double = 0) -> CropRect {
        var c = CropRect()
        c.kind = .ellipse
        c.ellipse = CropEllipse(cx: cx, cy: 0.5, rx: r, ry: r)
        c.feather = feather
        return c
    }

    func testWithoutKeyframesTheCropStaysFixed() {
        var clip = Clip(mediaFile: "a.mp4", sourceDuration: 10)
        clip.crop = ellipse(0.3, 0.2)
        XCTAssertEqual(clip.crop(atSource: 0), clip.crop)
        XCTAssertEqual(clip.crop(atSource: 9), clip.crop)
    }

    func testTheCropMovesBetweenKeyframes() {
        var clip = Clip(mediaFile: "a.mp4", sourceDuration: 10)
        clip.crop = ellipse(0.2, 0.1, feather: 0)
        // a keyframe at 2 s and one at 6 s, the second with the ellipse moved, bigger and softer
        var a = Keyframe(t: 2, look: clip.staticLook, ease: .linear)
        a.crop = ellipse(0.2, 0.1, feather: 0)
        var b = Keyframe(t: 6, look: clip.staticLook, ease: .linear)
        b.crop = ellipse(0.8, 0.3, feather: 0.4)
        clip.keyframes = [a, b]

        let mid = clip.crop(atSource: 4)?.ellipse
        XCTAssertEqual(mid?.cx ?? 0, 0.5, accuracy: 1e-9)
        XCTAssertEqual(mid?.rx ?? 0, 0.2, accuracy: 1e-9)
        XCTAssertEqual(clip.crop(atSource: 4)?.feather ?? 0, 0.2, accuracy: 1e-9)
        // before the first and after the last keyframe it holds
        XCTAssertEqual(clip.crop(atSource: 0)?.ellipse?.cx ?? 0, 0.2, accuracy: 1e-9)
        XCTAssertEqual(clip.crop(atSource: 9)?.ellipse?.cx ?? 0, 0.8, accuracy: 1e-9)
        // the compositor's state gives the same crop
        XCTAssertEqual(clip.lookState.crop(atSource: 4), clip.crop(atSource: 4))
    }

    func testEditingWithKeyframesChangesOnlyTheKeyframeThere() {
        var clip = Clip(mediaFile: "a.mp4", sourceDuration: 10)
        clip.crop = ellipse(0.5, 0.2)
        clip.keyframes = [Keyframe(t: 1, look: clip.staticLook), Keyframe(t: 5, look: clip.staticLook)]
        // moving the ellipse with the playhead on the second keyframe
        clip.editCrop(atSource: 5) { $0.ellipse?.cx = 0.9 }
        XCTAssertEqual(clip.crop(atSource: 5)?.ellipse?.cx ?? 0, 0.9, accuracy: 1e-9)
        XCTAssertEqual(clip.crop(atSource: 1)?.ellipse?.cx ?? 0, 0.5, accuracy: 1e-9)
        XCTAssertEqual(clip.keyframes.count, 2)
        // the fixed crop is untouched (it is what keyframes without their own crop use)
        XCTAssertEqual(clip.crop?.ellipse?.cx ?? 0, 0.5, accuracy: 1e-9)
    }

    func testEditingBetweenKeyframesAddsOne() {
        var clip = Clip(mediaFile: "a.mp4", sourceDuration: 10)
        clip.keyframes = [Keyframe(t: 1, look: clip.staticLook), Keyframe(t: 5, look: clip.staticLook)]
        clip.editCrop(atSource: 3) { $0.left = 0.25 }
        XCTAssertEqual(clip.keyframes.count, 3)
        XCTAssertEqual(clip.keyframes.map(\.t), [1, 3, 5])
        XCTAssertEqual(clip.crop(atSource: 3)?.left ?? 0, 0.25, accuracy: 1e-9)
    }

    func testStackCropFollowsItsKeyframes() {
        var s = ClipStack(clipIDs: [])
        s.keyframes = [Keyframe(t: 0, look: s.look, ease: .linear), Keyframe(t: 2, look: s.look, ease: .linear)]
        s.editCrop(at: 2) { $0.right = 0.4 }
        XCTAssertEqual(s.crop(at: 1)?.right ?? 0, 0.2, accuracy: 1e-9)
        XCTAssertNil(s.crop(at: 0))
    }

    func testOldKeyframesDecodeWithoutACrop() throws {
        let k = Keyframe(t: 1, look: Look())
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(k)) as! [String: Any]
        json.removeValue(forKey: "crop")
        let back = try JSONDecoder().decode(Keyframe.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(back.crop)
    }
}
