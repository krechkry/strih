import XCTest
@testable import Bombocut

/// A project from Mac 2.0 has whole clips on higher tracks: the phone shows each as a video layer. A text stuck to the
/// footage of one moves with it here too, and the clip the Mac keeps in the layer goes back as it came.
final class MacLayerPinTests: XCTestCase {
    private let wide = 16.0 / 9

    /// 10 s of `a.mov` and over them, from 1 s on, seconds 2 to 6 of `b.mov` the size of the whole picture. A text over
    /// both sticks to a point of `b.mov` that goes from the middle to the right.
    private func saved(speed: Double = 1, change: (inout Overlay) -> Void = { _ in }) throws -> Project {
        var p = Project(name: "From the Mac")
        p.canvas = Canvas(ratioW: 16, ratioH: 9)
        var base = Clip(mediaFile: "a.mov", sourceDuration: 10)
        base.aspect = wide
        p.clips = [base]
        var up = Clip(mediaFile: "b.mov", sourceDuration: 10)
        up.aspect = wide
        up.speed = speed
        (up.inPoint, up.outPoint) = (2, 6)
        var layer = Overlay(kind: .video(file: "b.mov", sourceDuration: 10, inPoint: 2), start: 1, duration: 4 / speed)
        layer.id = up.id
        layer.aspect = wide
        layer.speed = speed
        layer.transform.scale = 1 / 0.7
        change(&layer)
        var text = Overlay(kind: .text("Hi"), start: 1.5, duration: 2)
        let points = [PinSample(t: 2, x: 0.5, y: 0.5, a: 0, z: 0), PinSample(t: 6, x: 0.9, y: 0.5, a: 0, z: 0)]
        text.pin = OverlayPin(media: "b.mov", ref: 2.5, samples: points, box: CGSize(width: 0.1, height: 0.1))
        p.overlays = [layer, text]
        // what only the Mac writes
        var file = try XCTUnwrap(JSONSerialization.jsonObject(with: ProjectCoder.encode(p)) as? [String: Any])
        var layers = try XCTUnwrap(file["overlays"] as? [[String: Any]])
        let own = try JSONSerialization.jsonObject(with: ProjectCoder.encode(up))
        layers[0]["clip"] = ["clip": own, "canvas": wide]
        file["overlays"] = layers
        return try ProjectCoder.decode(Project.self, from: JSONSerialization.data(withJSONObject: file))
    }

    private func path(_ p: Project) -> PinPath? {
        PinPath.make(p.overlays[1], in: p, canvasAspect: p.canvas.aspect) { $0.lookState }.path
    }

    private func x(_ p: Project, at t: Double) throws -> Double {
        try XCTUnwrap(path(p)).apply(ClipTransform(), at: t, aspect: wide).x
    }

    func testATextMovesWithFootageOnAHigherTrack() throws {
        let p = try saved()
        XCTAssertNotNil(p.overlays[0].clip)
        XCTAssertEqual(try x(p, at: 1.5), 0, accuracy: 1e-3)      // the frame the point was picked on
        XCTAssertEqual(try x(p, at: 3.5), 0.2, accuracy: 1e-3)    // two seconds further
    }

    func testTheLayerMadeSmallerAndMovedOnThePhone() throws {
        let p = try saved { $0.transform = ClipTransform(x: 0.2, y: -0.1, scale: 0.5 / 0.7) }
        // half the size: half the way, from where the point was picked
        XCTAssertEqual(try x(p, at: 3.5) - x(p, at: 1.5), 0.1, accuracy: 1e-3)
    }

    func testTheLayerTwiceAsFast() throws {
        let p = try saved(speed: 2)
        // 1.5 s on the timeline is second 3 of the footage, half a second later it is second 4
        XCTAssertEqual(try x(p, at: 2) - x(p, at: 1.5), 0.1, accuracy: 1e-3)
    }

    /// An ordinary video layer isn't footage things stick to, like before.
    func testAnOrdinaryLayerChangesNothing() throws {
        var p = try saved()
        p.overlays[0].extra = Extra()
        XCTAssertNil(p.overlays[0].clip)
        XCTAssertNil(path(p))
    }

    func testTheMacsClipGoesBackAsItCame() throws {
        let p = try saved()
        let back = try ProjectCoder.decode(Project.self, from: ProjectCoder.encode(p))
        XCTAssertEqual(back.overlays[0].clip, p.overlays[0].clip)
        XCTAssertEqual(back, p)
    }
}
