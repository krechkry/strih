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

    // MARK: TRANS-08 Inverted Frame, TRANS-09 Subject Slide In

    private func pixel(_ img: CIImage, _ x: CGFloat, _ y: CGFloat) -> (Double, Double, Double) {
        var px = [UInt8](repeating: 0, count: 4)
        CIContext(options: [.workingColorSpace: NSNull()]).render(img, toBitmap: &px, rowBytes: 4,
            bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
        return (Double(px[0]) / 255, Double(px[1]) / 255, Double(px[2]) / 255)
    }

    func testNewLooksAreSaved() throws {
        var c = CutTransition(kind: .fade, duration: 0.8)
        var st = CutStyle.factory(.invertFrame)
        st.invert?.hold = 0.3
        st.invert?.tintAmount = 0.4
        c.style = st
        XCTAssertEqual(try JSONDecoder().decode(CutTransition.self, from: JSONEncoder().encode(c)), c)
        var sl = CutStyle.factory(.subjectSlideDown)
        sl.slideIn?.shutter = 90
        sl.slideIn?.subject = .subject
        c.style = sl
        let back = try JSONDecoder().decode(CutTransition.self, from: JSONEncoder().encode(c))
        XCTAssertEqual(back, c)
        XCTAssertEqual(back.style?.slideInSettings.from, .top)
        // missing settings fall back, and an unknown kind name doesn't break a project
        let part = try JSONDecoder().decode(CutStyle.self, from: Data(#"{"kind":"subjectSlide","slideIn":{"from":"left"}}"#.utf8))
        XCTAssertEqual(part.kind, .subjectSlideRight)
        XCTAssertEqual(part.slideInSettings.from, .left)
        XCTAssertEqual(part.slideInSettings.slide, SlideInCut().slide)
        XCTAssertEqual(part.invertSettings, InvertCut())
    }

    /// Flash Mask: at full light the clip going out under the silhouette is only dimmed, never near black
    /// (Krystof 2026-12-05 saw a black frame with only the white cutout).
    func testFlashMaskKeepsTheClipGoingOutVisible() {
        let rect = CGRect(x: 0, y: 0, width: 8, height: 8)
        let ctx = CIContext(options: [.workingColorSpace: NSNull()])
        func level(_ i: CIImage) -> Double {
            var px = [UInt8](repeating: 0, count: 4)
            ctx.render(i, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                       format: .RGBA8, colorSpace: nil)
            return Double(px[1]) / 255
        }
        let gray = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: rect)
        XCTAssertEqual(level(CutStyleRenderer.dimmed(gray, 0, rect: rect)), 0.5, accuracy: 0.01)
        let full = level(CutStyleRenderer.dimmed(gray, 1, rect: rect))
        XCTAssertGreaterThanOrEqual(full, 0.3)
        XCTAssertLessThan(full, 0.5)
        XCTAssertGreaterThan(level(CutStyleRenderer.dimmed(gray, 0.5, rect: rect)), full)
    }

    /// New mask transitions start on the main subject; an older save without the setting keeps people.
    func testMaskTransitionsDefaultToMainSubject() throws {
        XCTAssertEqual(FlashMaskCut().subject, .subject)
        XCTAssertEqual(SlideInCut().subject, .subject)
        XCTAssertEqual(CutStyle.factory(.flashMask).flashMaskSettings.subject, .subject)
        XCTAssertEqual(CutStyle.factory(.subjectSlideLeft).slideInSettings.subject, .subject)
        let old = try JSONDecoder().decode(SlideInCut.self, from: Data(#"{"from":"left"}"#.utf8))
        XCTAssertEqual(old.subject, .person)
        let oldFlash = try JSONDecoder().decode(FlashMaskCut.self, from: Data(#"{"glow":0.3}"#.utf8))
        XCTAssertEqual(oldFlash.subject, .person)
        var people = SlideInCut()
        people.subject = .person
        XCTAssertEqual(try JSONDecoder().decode(SlideInCut.self, from: JSONEncoder().encode(people)).subject, .person)
    }

    /// The negative sits in the middle, shows once, and never shorter than the minimum (no strobe).
    func testInvertWindow() {
        var t = InvertCut()
        t.soft = 0
        let w = t.window(length: 1)
        XCTAssertEqual(w.start, 0.25, accuracy: 1e-9)
        XCTAssertEqual(w.end, 0.75, accuracy: 1e-9)
        t.hold = 0.15
        let short = t.window(length: 0.3)
        XCTAssertEqual(short.end - short.start, InvertCut.minSeconds, accuracy: 1e-9)
        XCTAssertEqual((short.start + short.end) / 2, 0.15, accuracy: 1e-9)
        XCTAssertEqual(t.window(length: 0.05).end, 0.05, accuracy: 1e-9, "never longer than the transition")
        // out, then the negative of the clip coming in, then that clip: one change each way
        var last = (into: false, negative: 0.0)
        var changes = 0
        for k in 0...300 {
            let ph = t.phase(Double(k) / 300 * 0.3, length: 0.3)
            if (ph.negative > 0.5) != (last.negative > 0.5) { changes += 1 }
            XCTAssertFalse(last.into && !ph.into, "never goes back to the clip going out")
            last = ph
        }
        XCTAssertEqual(changes, 2)
    }

    func testInvertShowsTheNextClipsNegative() {
        let size = CGSize(width: 32, height: 18)
        let rect = CGRect(origin: .zero, size: size)
        let a = CIImage(color: CIColor(red: 0.8, green: 0.2, blue: 0.2)).cropped(to: rect)
        let b = CIImage(color: CIColor(red: 0.2, green: 0.4, blue: 1)).cropped(to: rect)
        let bg = CIImage(color: .black).cropped(to: rect)
        let st = CutStyle.factory(.invertFrame)
        func at(_ local: Double) -> (Double, Double, Double) {
            pixel(CutStyleRenderer.draw(st, out: a, into: b, local: local, length: 1, size: size, preview: false,
                                        background: bg), 16, 9)
        }
        let mid = at(0.5)
        XCTAssertEqual(mid.0, 0.8, accuracy: 0.02)
        XCTAssertEqual(mid.1, 0.6, accuracy: 0.02)
        XCTAssertEqual(mid.2, 0, accuracy: 0.02)
        XCTAssertEqual(at(0.02).0, 0.8, accuracy: 0.02, "the clip going out first")
        XCTAssertEqual(at(0.98).2, 1, accuracy: 0.02, "the clip coming in at the end")
    }

    // MARK: The red frame before the negative (1.4.1)

    /// The frames of a transition starting `offset` seconds before its first frame: "o" out, "r" red, "n" negative,
    /// "s" softening into the clip, "i" the clip coming in.
    private func frames(_ t: InvertCut, length: Double, fps: Double, offset: Double = 0) -> String {
        let step = CompositionBuilder.frameDuration(fps: fps).seconds
        var out = ""
        var k = 0
        while Double(k) * step + offset < length - 1e-9 {
            switch t.shown(Double(k) * step + offset, length: length, frame: step) {
            case .out: out += "o"
            case .red: out += "r"
            case .into(let n): out += n >= 0.999 ? "n" : (n > 0.001 ? "s" : "i")
            }
            k += 1
        }
        return out
    }

    func testRedIsTheLastFrameBeforeTheNegative() {
        var t = InvertCut()
        t.soft = 0
        // half a second, the negative from 0.125 to 0.375 s
        XCTAssertEqual(frames(t, length: 0.5, fps: 24), "oo" + "r" + "nnnnnn" + "iii")
        XCTAssertEqual(frames(t, length: 0.5, fps: 60), String(repeating: "o", count: 7) + "r"
                       + String(repeating: "n", count: 15) + String(repeating: "i", count: 7))
        XCTAssertEqual(frames(t, length: 0.4, fps: 30), "oo" + "r" + "nnnnnn" + "iii")
    }

    /// Exactly one red frame, at any frame rate, length, setting and place of the cut between frames.
    func testExactlyOneRedFrameAlways() {
        for fps in [23.976, 24, 25, 29.97, 30, 50, 60] {
            for length in [0.1, 0.15, 0.2, 0.3, 0.5, 0.8, 1.37, 2] {
                for hold in [0.15, 0.5, 0.9, 1.0] {
                    for soft in [0.0, 0.2, 1.0] {
                        for part in [0.0, 0.2, 0.5, 0.99] {
                            var t = InvertCut()
                            t.hold = hold
                            t.soft = soft
                            let f = frames(t, length: length, fps: fps, offset: part / fps)
                            let what = "\(fps) fps, \(length) s, hold \(hold), soft \(soft), offset \(part): \(f)"
                            XCTAssertEqual(f.filter { $0 == "r" }.count, 1, what)
                            XCTAssertNotNil(f.range(of: "^o*rn+s*i*$", options: .regularExpression), what)
                            // the negative keeps its tenth of a second when there is room for it
                            if length >= 0.1 + 2 / fps {
                                XCTAssertGreaterThanOrEqual(Double(f.filter { $0 == "n" }.count) / fps, 0.1 - 1 / fps, what)
                            }
                        }
                    }
                }
            }
        }
    }

    func testRedFrameIsTheOldClipInMultiply() throws {
        let size = CGSize(width: 32, height: 18)
        let rect = CGRect(origin: .zero, size: size)
        let a = CIImage(color: CIColor(red: 0.6, green: 0.7, blue: 0.9)).cropped(to: rect)
        let b = CIImage(color: CIColor(red: 0.2, green: 0.4, blue: 1)).cropped(to: rect)
        let bg = CIImage(color: .black).cropped(to: rect)
        var st = CutStyle.factory(.invertFrame)
        st.invert?.soft = 1
        let px = pixel(CutStyleRenderer.draw(st, out: a, into: b, local: 0.24, length: 1, size: size, preview: false,
                                             background: bg, frame: 1.0 / 30), 16, 9)
        XCTAssertEqual(px.0, 0.6, accuracy: 0.02)
        XCTAssertEqual(px.1, 0)
        XCTAssertEqual(px.2, 0)
        // the same as a red layer on Multiply
        let layer = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: rect)
            .applyingFilter(try XCTUnwrap(BlendMode.multiply.filter), parameters: [kCIInputBackgroundImageKey: a])
        XCTAssertEqual(pixel(layer, 16, 9).0, px.0, accuracy: 0.01)
        XCTAssertEqual(pixel(layer, 16, 9).1, px.1, accuracy: 0.01)
    }

    /// Subject Slide In is four transitions, one per direction it moves (1.4.1, Krystof 2026-12-10). 1.4's single
    /// one opens as the direction it had; all four are saved the 1.4 way, so 1.4 and Android still read them.
    func testSubjectSlideIsFourDirections() throws {
        let four: [(CutStyleKind, SlideEdge)] = [(.subjectSlideUp, .bottom), (.subjectSlideDown, .top),
                                                 (.subjectSlideLeft, .right), (.subjectSlideRight, .left)]
        XCTAssertEqual(Set(TransitionItem.library.compactMap { item -> CutStyleKind? in
            guard case .style(let k) = item, k.slideEdge != nil else { return nil }
            return k
        }),
                       Set(four.map(\.0)), "four tiles in the Transitions panel")
        for (kind, edge) in four {
            XCTAssertEqual(kind.slideEdge, edge)
            XCTAssertEqual(CutStyleKind.subjectSlide(from: edge), kind)
            XCTAssertEqual(TransitionItem.style(kind).categories, ["mask", "motion"])
            // even with an edge left over in its settings, it goes its own way
            var st = CutStyle.factory(kind)
            XCTAssertEqual(st.slideInSettings.from, edge)
            st.slideIn?.from = edge == .top ? .bottom : .top
            XCTAssertEqual(st.slideInSettings.from, edge)
            // saved the 1.4 way, read back as the same direction
            let data = try JSONEncoder().encode(st)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(json["kind"] as? String, "subjectSlide")
            XCTAssertEqual((json["slideIn"] as? [String: Any])?["from"] as? String, edge.rawValue)
            let back = try JSONDecoder().decode(CutStyle.self, from: data)
            XCTAssertEqual(back.kind, kind)
            XCTAssertEqual(back.slideInSettings, CutStyle.factory(kind).slideInSettings)
            // a 1.4 project with the old one
            let old = try JSONDecoder().decode(CutStyle.self, from: Data(#"{"kind":"subjectSlide","slideIn":{"from":"\#(edge.rawValue)"}}"#.utf8))
            XCTAssertEqual(old.kind, kind)
        }
        // 1.4's default came in from the right
        XCTAssertEqual(try JSONDecoder().decode(CutStyle.self, from: Data(#"{"kind":"subjectSlide"}"#.utf8)).kind, .subjectSlideLeft)
        // a heart on the old tile stays on all four new ones
        XCTAssertEqual(LibraryShelf.decode("anim.fade,style.subjectSlide,style.flash"),
                       ["anim.fade", "style.subjectSlideUp", "style.subjectSlideDown", "style.subjectSlideLeft",
                        "style.subjectSlideRight", "style.flash"])
    }

    /// The subject starts a whole canvas off its edge and lands in place at `slide`; the rest fills in after.
    func testSlideInPose() {
        for e in SlideEdge.allCases {
            var s = SlideInCut()
            s.from = e
            let p0 = s.pose(0)
            XCTAssertEqual(p0.dx, e.start.dx, accuracy: 1e-6)
            XCTAssertEqual(p0.dy, e.start.dy, accuracy: 1e-6)
            XCTAssertEqual(p0.fill, 0)
            let landed = s.pose(s.slide)
            XCTAssertEqual(landed.dx, 0, accuracy: 1e-6)
            XCTAssertEqual(landed.dy, 0, accuracy: 1e-6)
            XCTAssertEqual(landed.fill, 0, accuracy: 1e-6)
            XCTAssertEqual(s.pose(1).fill, 1, accuracy: 1e-6)
            // halfway in time it is still on the way, on the side it came from
            let half = s.pose(s.slide / 2)
            XCTAssertGreaterThanOrEqual(half.dx * e.start.dx + half.dy * e.start.dy, 0)
        }
    }

    /// Nobody in the clip coming in (a flat color): the whole picture slides in from the right over the clip
    /// going out.
    func testSlideInWithoutAPersonSlidesTheWholePicture() {
        let size = CGSize(width: 64, height: 36)
        let rect = CGRect(origin: .zero, size: size)
        let a = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: rect)
        let b = CIImage(color: CIColor(red: 0, green: 0, blue: 1)).cropped(to: rect)
        let bg = CIImage(color: .black).cropped(to: rect)
        var st = CutStyle.factory(.subjectSlideLeft)
        st.slideIn?.shutter = 0
        st.slideIn?.snap = 0
        let s = st.slideInSettings
        let local = s.slide / 2
        let o = s.pose(local)
        XCTAssertGreaterThan(o.dx, 0.1)
        XCTAssertLessThan(o.dx, 0.9)
        let img = CutStyleRenderer.draw(st, out: a, into: b, local: local, length: 1, size: size, preview: false,
                                        background: bg)
        XCTAssertEqual(pixel(img, 2, 18).0, 1, accuracy: 0.02, "left: still the clip going out")
        XCTAssertEqual(pixel(img, 62, 18).2, 1, accuracy: 0.02, "right: the clip coming in, sliding in")
        let end = CutStyleRenderer.draw(st, out: a, into: b, local: 1, length: 1, size: size, preview: false,
                                        background: bg)
        XCTAssertEqual(pixel(end, 2, 18).2, 1, accuracy: 0.02)
    }
}
