import XCTest
import CoreImage
@testable import Bombocut

/// Transition looks (1.4 TRANS-01 to 04): saved with the cut, old projects unchanged, the timing curves, and
/// every look draws a whole frame.
final class CutStyleTests: XCTestCase {
    func testCutKeepsItsStyle() throws {
        var c = CutTransition(kind: .fade, duration: 0.6)
        var st = CutStyle.factory(.lightLeak)
        st.leak?.count = 5
        st.leak?.palette = .gold
        c.style = st
        let back = try JSONDecoder().decode(CutTransition.self, from: JSONEncoder().encode(c))
        XCTAssertEqual(back, c)
        // a plain transition doesn't write the key (old files and Android stay the same)
        let plain = String(decoding: try JSONEncoder().encode(CutTransition(kind: .fade, duration: 0.5)), as: UTF8.self)
        XCTAssertFalse(plain.contains("style"))
        let old = try JSONDecoder().decode(CutTransition.self, from: Data(#"{"kind":"slideLeft","duration":0.4}"#.utf8))
        XCTAssertNil(old.style)
    }

    func testMissingSettingsFallBack() throws {
        let st = try JSONDecoder().decode(CutStyle.self, from: Data(#"{"kind":"flash","flash":{"glow":0.9}}"#.utf8))
        XCTAssertEqual(st.flashSettings.glow, 0.9)
        XCTAssertEqual(st.flashSettings.color, .white)
        XCTAssertEqual(st.glitchSettings, GlitchCut())
    }

    func testSnappyCurve() {
        XCTAssertEqual(CutStyleCurve.snappy(0), 0, accuracy: 1e-6)
        XCTAssertEqual(CutStyleCurve.snappy(1), 1, accuracy: 1e-6)
        var last = -1.0
        for k in 0...50 {
            let y = CutStyleCurve.snappy(Double(k) / 50)
            XCTAssertGreaterThanOrEqual(y, last - 1e-9)
            last = y
        }
        // slow start, fast middle
        XCTAssertLessThan(CutStyleCurve.snappy(0.2), 0.1)
        XCTAssertGreaterThan(CutStyleCurve.snappy(0.6) - CutStyleCurve.snappy(0.4), 0.3)
    }

    func testFlashPeaksWhereAsked() {
        for pk in [0.3, 0.5, 0.7] {
            XCTAssertEqual(CutStyleCurve.flash(pk, peak: pk), 1, accuracy: 1e-6)
            XCTAssertEqual(CutStyleCurve.flash(0, peak: pk), 0, accuracy: 1e-6)
            XCTAssertEqual(CutStyleCurve.flash(1, peak: pk), 0, accuracy: 1e-6)
        }
    }

    /// The shake is gone at both ends, strongest at the cut, and the zoom always hides the edges.
    func testShakeStaysInsideTheFrame() {
        XCTAssertEqual(CutStyleCurve.shake(0), 0, accuracy: 1e-9)
        XCTAssertEqual(CutStyleCurve.shake(1), 0, accuracy: 1e-9)
        XCTAssertEqual(CutStyleCurve.shake(0.5), 1, accuracy: 1e-9)
        var s = ShakeCut()
        s.intensity = 1
        s.rotation = 1
        s.frequency = 1
        for k in 0...120 {
            let o = CutStyleRenderer.shakePose(s, at: Double(k) / 120 * 0.8, length: 0.8, aspect: 9.0 / 16)
            XCTAssertGreaterThanOrEqual((o.zoom - 1) / 2 + 1e-9, max(abs(o.dx), abs(o.dy)))
        }
        XCTAssertEqual(CutStyleRenderer.shakePose(s, at: 0, length: 0.8, aspect: 1).zoom, 1, accuracy: 1e-9)
    }

    func testEveryStyleDrawsAWholeFrame() {
        let size = CGSize(width: 160, height: 90)
        let rect = CGRect(origin: .zero, size: size)
        let a = CIImage(color: CIColor(red: 0.8, green: 0.2, blue: 0.2)).cropped(to: rect)
        let b = CIImage(color: CIColor(red: 0.2, green: 0.2, blue: 0.8)).cropped(to: rect)
        let bg = CIImage(color: .black).cropped(to: rect)
        for kind in CutStyleKind.allCases {
            for local in [0.0, 0.25, 0.5] {
                let img = CutStyleRenderer.draw(CutStyle.factory(kind), out: a, into: b, local: local, length: 0.5,
                                                size: size, preview: true, background: bg)
                XCTAssertEqual(img.extent, rect, "\(kind) at \(local)")
            }
        }
    }

    // MARK: TRANS-00 zoom, slide, pop

    func testMovesAreSnappyAndSymmetric() {
        for a in [0.0, 0.65, 1.0] {
            XCTAssertEqual(CutTransition.snappy(0.5, a), 0.5, accuracy: 1e-6)
            XCTAssertEqual(CutTransition.snappy(0.25, a) + CutTransition.snappy(0.75, a), 1, accuracy: 1e-6)
        }
        // snappier = slower start
        XCTAssertLessThan(CutTransition.snappy(0.2, 1), CutTransition.snappy(0.2, 0))
        var c = CutTransition(kind: .zoomIn, duration: 0.5)
        XCTAssertTrue(c.moves)
        XCTAssertEqual(c.shutterAngle, 180)
        c.style = CutStyle.factory(.flash)
        XCTAssertFalse(c.moves, "a look draws itself")
        XCTAssertFalse(CutTransition(kind: .fade, duration: 0.5).moves)
    }

    func testSnapAndShutterAreSaved() throws {
        var c = CutTransition(kind: .pop, duration: 0.5)
        c.snap = 0.9
        c.shutter = 90
        let back = try JSONDecoder().decode(CutTransition.self, from: JSONEncoder().encode(c))
        XCTAssertEqual(back.snap, 0.9)
        XCTAssertEqual(back.shutterAngle, 90)
        let pop = back.poses(0.5, length: 0.5)
        XCTAssertEqual(pop.into.scale, 1, accuracy: 1e-6, "lands at full size")
    }

    /// Flash Mask with nobody in the clip: an all black person mask counts as nobody (only the flash, no shape).
    func testFlashMaskNobodyIsEmpty() {
        let rect = CGRect(x: 0, y: 0, width: 64, height: 36)
        XCTAssertFalse(CutStyleRenderer.covers(CIImage(color: .black).cropped(to: rect), rect))
        XCTAssertTrue(CutStyleRenderer.covers(CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 16, height: 36))
            .composited(over: CIImage(color: .black).cropped(to: rect)), rect))
    }

    /// Flash Mask fades the silhouette in (Krystof: it popped in too hard); projects from before keep working.
    func testFlashMaskFadeInDefault() throws {
        let old = try JSONDecoder().decode(FlashMaskCut.self, from: Data(#"{"hold":0.5,"pop":false}"#.utf8))
        XCTAssertEqual(old.fadeIn, 0.6)
        XCTAssertEqual(old.hold, 0.5)
        XCTAssertFalse(old.pop)
        var f = FlashMaskCut()
        f.fadeIn = 0.3
        let back = try JSONDecoder().decode(FlashMaskCut.self, from: JSONEncoder().encode(f))
        XCTAssertEqual(back.fadeIn, 0.3)
    }
}
