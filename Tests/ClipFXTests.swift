import XCTest
@testable import Bombocut

/// Effects (1.4 EFF): one per clip, saved with the clip, the shake stays inside the frame.
final class ClipFXTests: XCTestCase {
    func testClipKeepsItsEffect() throws {
        var c = Clip(mediaFile: "a.mp4", sourceDuration: 5)
        var fx = ClipFX.factory(.cameraShake)
        fx.shake?.intensity = 0.8
        fx.shake?.style = .impact
        c.fx = fx
        let back = try JSONDecoder().decode(Clip.self, from: JSONEncoder().encode(c))
        XCTAssertEqual(back.fx, fx)
        // a clip without one doesn't write the key (old files and Android stay the same)
        let plain = String(decoding: try JSONEncoder().encode(Clip(mediaFile: "a.mp4", sourceDuration: 5)), as: UTF8.self)
        XCTAssertFalse(plain.contains("\"fx\""))
    }

    func testMissingSettingsFallBack() throws {
        let fx = try JSONDecoder().decode(ClipFX.self, from: Data(#"{"kind":"cameraShake","shake":{"intensity":0.9}}"#.utf8))
        XCTAssertEqual(fx.shakeSettings.intensity, 0.9)
        XCTAssertEqual(fx.shakeSettings.shutter, 180)
        XCTAssertEqual(fx.mosaicSettings, MosaicFX())
    }

    func testShakeIsRepeatableAndMoves() {
        var s = CameraShakeFX()
        s.intensity = 1
        let a = ShakeMotion.offset(s, at: 1.234), b = ShakeMotion.offset(s, at: 1.234)
        XCTAssertEqual(a.x, b.x)
        XCTAssertEqual(a.rotation, b.rotation)
        let moved = stride(from: 0.0, to: 2, by: 0.1).map { ShakeMotion.offset(s, at: $0).x }
        XCTAssertGreaterThan((moved.max() ?? 0) - (moved.min() ?? 0), 0.005)
        var other = s
        other.seed = 2
        XCTAssertNotEqual(ShakeMotion.offset(other, at: 1.234).x, a.x)
        s.intensity = 0
        XCTAssertEqual(ShakeMotion.offset(s, at: 1.234).x, 0)
    }

    /// Hide edges: the zoom covers the farthest the picture moves, for every style.
    func testZoomCoversTheShake() {
        for style in ShakeStyle.allCases {
            var s = CameraShakeFX()
            s.style = style
            s.intensity = 1
            s.rotation = 1
            s.frequency = 1
            let z = ShakeMotion.zoom(s, aspect: 9.0 / 16)
            let far = stride(from: 0.0, to: 6, by: 1.0 / 60).map { t -> Double in
                let o = ShakeMotion.offset(s, at: t)
                return max(abs(o.x), abs(o.y))
            }.max() ?? 0
            // the picture grows by (z - 1) / 2 of the canvas on each side: more than it ever moves
            XCTAssertGreaterThan((z - 1) / 2, far, "\(style)")
        }
    }

    func testShutterTimes() {
        XCTAssertEqual(FXRenderer.shutterTimes(1, shutter: 0, preview: true), [1])
        let t = FXRenderer.shutterTimes(1, shutter: 180, preview: false)
        XCTAssertEqual(t.count, 7)
        XCTAssertEqual(t.first!, 1 - 1.0 / 120, accuracy: 1e-9)
        XCTAssertEqual(t.last!, 1 + 1.0 / 120, accuracy: 1e-9)
    }
}
