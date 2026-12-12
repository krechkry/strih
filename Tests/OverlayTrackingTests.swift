import CoreImage
import XCTest
@testable import Bombocut

/// A clip lifted from the main track into the layers keeps its subject tracking, baked into the layer's own
/// picture: it reframes what is inside the layer (never where the layer is, so it doesn't fight a pin), and the
/// crop and the mask go on that reframed picture.
final class OverlayTrackingTests: XCTestCase {
    private func tracking(still: Bool = false) -> Tracking {
        Tracking(samples: (0..<30).map {
            TrackSample(t: Double($0) / 10, x: still ? 0.25 : 0.2 + Double($0) / 100, y: 0.5, w: 0.1, h: 0.2)
        })
    }

    private func layer(tracking tr: Tracking?) -> Overlay {
        var o = Overlay(kind: .video(file: "a.mp4", sourceDuration: 3, inPoint: 0), start: 0, duration: 3)
        o.aspect = 16.0 / 9
        o.tracking = tr
        return o
    }

    func testSubjectTrackingIsKeptAndUsedOnALayer() {
        let o = layer(tracking: tracking())
        let store = OverlayStore()
        store.update([o], canvasAspect: 9.0 / 16)
        XCTAssertNotNil(store.motion(o.id)?.track)
        let back = try! JSONDecoder().decode(Overlay.self, from: JSONEncoder().encode(o))
        XCTAssertEqual(back.tracking, o.tracking)
    }

    func testTrackingReframesInsideTheLayerNotItsPlace() {
        let o = layer(tracking: tracking())
        let store = OverlayStore()
        store.update([o], canvasAspect: 9.0 / 16)
        // the subject ends up in the middle of the layer's own picture
        let t = 1.5
        guard let f = store.motion(o.id)?.track?.follow(at: o.sourceTime(at: t)) else { return XCTFail("no tracking") }
        let p = CGPoint(x: f.now.x, y: f.now.y).applying(store.reframeUnit(o, at: t))
        XCTAssertEqual(p.x, 0.5, accuracy: 0.001)
        XCTAssertEqual(p.y, 0.5, accuracy: 0.001)
        // and the layer stays where it is placed: tracking never moves the layer itself (no fight with a pin)
        let plain = layer(tracking: nil)
        XCTAssertEqual(store.shown(o, at: t), store.shown(plain, at: t))
    }

    func testNoTrackingNoReframe() {
        let o = layer(tracking: nil)
        let store = OverlayStore()
        store.update([o], canvasAspect: 9.0 / 16)
        XCTAssertTrue(store.reframeUnit(o, at: 1).isIdentity)
    }

    /// The crop goes on the reframed picture: a crop around the middle keeps the subject the tracking put there,
    /// and the subject's raw spot (outside the crop) is see-through. The layer is drawn once.
    func testCropGoesOnTheTrackedPicture() {
        var o = layer(tracking: tracking(still: true))
        var c = CropRect()
        c.left = 0.4; c.right = 0.4; c.top = 0.35; c.bottom = 0.35
        o.crop = c
        let saved = OverlayStore.shared.current
        OverlayStore.shared.update([o], canvasAspect: 16.0 / 9)
        defer { OverlayStore.shared.update(saved.overlays, canvasAspect: saved.canvasAspect) }

        // 160 x 90 black footage with a white subject at 25 % across, half way down
        let src = CGRect(x: 0, y: 0, width: 160, height: 90)
        let subject = CIImage(color: .white).cropped(to: CGRect(x: 30, y: 35, width: 20, height: 20))
        let frame = subject.composited(over: CIImage(color: .black).cropped(to: src))
        let size = CGSize(width: 160, height: 90)
        guard let img = OverlayRenderer.shared.layer(o, at: 1.0, size: size, canvasAspect: 16.0 / 9,
                                                     video: { _ in (frame, .identity) }) else { return XCTFail("no layer") }
        let out = img.composited(over: CIImage(color: .clear)).cropped(to: CGRect(origin: .zero, size: size))
        let px = pixels(out, size)
        func at(_ x: CGFloat, _ y: CGFloat) -> (r: UInt8, a: UInt8) {
            // the layer's picture sits in the middle of the canvas (layers start smaller than it)
            let b = o.baseFraction(canvasAspect: 16.0 / 9)
            let cx = size.width / 2 + (x - 0.5) * b.width * size.width
            let cy = size.height / 2 + (y - 0.5) * b.height * size.height
            let i = (Int(cy) * Int(size.width) + Int(cx)) * 4
            return (px[i], px[i + 3])
        }
        let mid = at(0.5, 0.5)
        XCTAssertGreaterThan(mid.r, 200, "the tracked subject is inside the crop")
        XCTAssertGreaterThan(mid.a, 200)
        XCTAssertLessThan(at(0.25, 0.5).a, 10, "outside the crop the layer is see-through")
    }

    func testMainClipStillFollowsItsSubject() {
        var c = Clip(mediaFile: "a.mp4", sourceDuration: 3)
        c.tracking = tracking()
        XCTAssertNotNil(c.lookState.track)
    }

    private func pixels(_ img: CIImage, _ size: CGSize) -> [UInt8] {
        let w = Int(size.width), h = Int(size.height)
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CIContext(options: [.workingColorSpace: NSNull()])
        // rows top-down: flip so row 0 is the top of the canvas
        let flipped = img.transformed(by: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: size.height))
        ctx.render(flipped, toBitmap: &buf, rowBytes: w * 4, bounds: CGRect(origin: .zero, size: size), format: .RGBA8,
                   colorSpace: nil)
        return buf
    }
}
