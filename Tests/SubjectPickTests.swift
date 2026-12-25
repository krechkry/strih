import SwiftUI
import XCTest
@testable import Bombocut

/// Stabilize > On subject: the panel makes way for picking the subject on the picture (iOS 1.6 01: it closed, and with
/// it the picking ended before it began, nothing happened).
@MainActor
final class SubjectPickTests: XCTestCase {
    private var file = ""
    private var window: UIWindow?
    private var model: EditorModel?

    override func setUp() async throws {
        Paths.ensure()
        let c = CGContext(data: nil, width: 180, height: 320, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.4, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: 180, height: 320))
        file = try await StillVideo.make(from: c.makeImage()!).lastPathComponent
    }

    override func tearDown() async throws {
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
        model?.tearDown()
        model = nil
        try? FileManager.default.removeItem(at: Paths.mediaURL(file))
    }

    /// The editor on the screen with the clip selected and the Stabilize panel open.
    private func editor(measured: Bool) async throws -> EditorModel {
        var p = Project(name: "Subject")
        var c = Clip(mediaFile: file, sourceDuration: 4)
        c.aspect = 9.0 / 16
        if measured {
            let still = [StabVec](repeating: StabVec(), count: 30)
            c.stabilization = Stabilization(StabMotion(aspect: 9.0 / 16, t: (0..<30).map { Double($0) / 30 }, moves: still,
                                                       sure: [Double](repeating: 1, count: 30), cuts: [], readout: [0, 0]))
        }
        p.clips = [c]
        let m = EditorModel(project: p, store: ProjectStore(persist: false))
        model = m
        let w = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first { w.windowScene = scene }
        w.rootViewController = UIHostingController(rootView: EditorView(model: m, onClose: {}))
        w.makeKeyAndVisible()
        window = w
        // (the view takes requests only once it is on the screen)
        try await Task.sleep(for: .milliseconds(800))
        m.selectedClipID = c.id
        try await Task.sleep(for: .milliseconds(200))
        m.requestedPanel = .stabilize
        try await wait("the panel is open") { m.previewScrubs }
        return m
    }

    private func wait(_ what: String, _ done: () -> Bool) async throws {
        for _ in 0..<100 {
            if done() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTFail(what)
    }

    func testPickingASubjectStartsAndStays() async throws {
        for measured in [true, false] {
            let m = try await editor(measured: measured)
            XCTAssertFalse(m.setStabWay(.subject))
            try await Task.sleep(for: .milliseconds(700))
            XCTAssertTrue(m.trackPick, "measured \(measured): the subject can be picked")
            XCTAssertTrue(m.stabilizeOnSubject)
            XCTAssertEqual(m.pickPhase, .select)
            XCTAssertTrue(m.pickHint.hasPrefix("Tap a person or a thing"), m.pickHint)
            XCTAssertTrue(m.previewScrubs, "its panel is open")
            // the cross of the picking panel: no picking, the Stabilize panel is back
            m.cancelTrackPick()
            try await tearDownWindow()
        }
    }

    // MARK: Holding it

    /// Where the subject is at a moment: it shakes with the hand and slowly goes to the side.
    private func real(_ t: Double) -> (x: Double, y: Double) {
        let x: Double = 0.55 + 0.03 * sin(t * 9) + 0.01 * t
        let y: Double = 0.34 + 0.04 * sin(t * 7)
        return (x, y)
    }

    /// Footage of so many frames a second, tracked on every frame, or on every second one when it is fast.
    private func shaking(_ hold: SubjectHold?, fps: Double = 30) -> Tracking {
        var samples: [TrackSample] = []
        let every = fps > 45 ? 2 : 1
        for i in stride(from: 0, to: Int(6 * fps), by: every) {
            let t = Double(i) / fps, p = real(t)
            samples.append(TrackSample(t: t, x: p.x, y: p.y, w: 0.2, h: 0.2))
        }
        var tr = Tracking(samples: samples, mode: .inPlace, smooth: hold != nil ? 0 : 0.5, anchor: 2, noBorders: true)
        tr.hold = hold
        return tr
    }

    /// Where a place of the footage is on the finished picture (y down), and the frame of the footage around it.
    private func finished(_ tr: Tracking, _ p: (x: Double, y: Double), at t: Double, footage: CGSize = CGSize(width: 1080, height: 1920),
                          placed: ClipTransform = ClipTransform()) throws -> (at: CGPoint, frame: CGRect) {
        let size = CGSize(width: 1080, height: 1920), c = try XCTUnwrap(tr.curve())
        let m = FrameCompositor.placement(source: footage, fill: false, transform: placed, stab: nil, follow: c.follow(at: t), in: size)
        let q = CGPoint(x: p.x * Double(footage.width), y: (1 - p.y) * Double(footage.height)).applying(m.place)
        return (CGPoint(x: q.x, y: 1920 - q.y), CGRect(origin: .zero, size: footage).applying(m.place))
    }

    func testThePickedSubjectStandsStill() throws {
        let tr = shaking(SubjectHold(frame: 1.0 / 30))
        let place = try finished(tr, real(2), at: 2)
        XCTAssertEqual(place.at.x, 0.55 * 1080, accuracy: 60, "near where it was picked")
        XCTAssertEqual(place.at.y, 0.34 * 1920, accuracy: 60)
        XCTAssertLessThan(place.frame.width / 1080, 1.35, "the smallest zoom that hides the edges")
        for i in 1..<179 {
            let t = Double(i) / 30
            let f = try finished(tr, real(t), at: t)
            XCTAssertEqual(f.at.x, place.at.x, accuracy: 3, "frame \(i)")
            XCTAssertEqual(f.at.y, place.at.y, accuracy: 3, "frame \(i)")
            XCTAssertTrue(covers(f.frame), "no edge shows, frame \(i)")
        }
    }

    private func covers(_ r: CGRect) -> Bool { r.minX < 0.5 && r.minY < 0.5 && r.maxX > 1079.5 && r.maxY > 1919.5 }

    /// The picture on screen is the last frame that started: 24 and 60 frames a second in a video of 30, slow motion, a
    /// clip cut in the middle of a frame. The subject stands still on that very frame.
    func testItStandsStillWhateverTheFrameRates() throws {
        for fps in [24.0, 25, 30, 60] {
            let tr = shaking(SubjectHold(frame: 1 / fps), fps: fps)
            let place = try finished(tr, real(2), at: 2)
            for (step, from) in [(1.0 / 30, 0.0), (1.0 / 60, 0), (0.5 / 30, 0), (1.0 / 30, 0.017)] {
                for i in 3..<150 {
                    let t = from + Double(i) * step
                    let shown = ((t * fps) + 1e-4).rounded(.down) / fps
                    let f = try finished(tr, real(shown), at: t)
                    XCTAssertEqual(f.at.x, place.at.x, accuracy: 4.5, "\(fps) fps, \(t) s")
                    XCTAssertEqual(f.at.y, place.at.y, accuracy: 4.5, "\(fps) fps, \(t) s")
                }
            }
        }
    }

    /// A wide clip in a tall video, as it is and made to fill it (Fill keeps that as the clip's own size): the picture that
    /// holds the subject always covers the clip's own frame, and with that the whole video when the clip does.
    func testAWideClipKeepsItsFrame() throws {
        let tr = shaking(SubjectHold(frame: 1.0 / 30)), wide = CGSize(width: 1920, height: 1080)
        var filled = ClipTransform()
        filled.scale = 1920.0 / 607.5
        for t in [ClipTransform(), filled] {
            let own = CGRect(origin: .zero, size: wide).applying(FrameCompositor.placement(source: wide, fill: false, transform: t, stab: nil, follow: nil, in: CGSize(width: 1080, height: 1920)).place)
            let place = try finished(tr, real(2), at: 2, footage: wide, placed: t)
            // a tenth to a third more, not three times
            XCTAssertLessThan(place.frame.width, own.width * 1.35)
            for i in 1..<179 {
                let s = Double(i) / 30, f = try finished(tr, real(s), at: s, footage: wide, placed: t)
                XCTAssertTrue(f.frame.insetBy(dx: -0.5, dy: -0.5).contains(own), "frame \(i): \(f.frame)")
                if t.scale > 1 { XCTAssertTrue(covers(f.frame), "frame \(i)") }
                XCTAssertEqual(f.at.x, place.at.x, accuracy: 4 * t.scale, "frame \(i)")
                XCTAssertEqual(f.at.y, place.at.y, accuracy: 4 * t.scale, "frame \(i)")
            }
        }
    }

    /// In a Stack the subject is somewhere else after a cut: the last frame before it and the first one after it keep
    /// their own places.
    func testACutInAStackIsNotSmoothedOver() throws {
        var tr = shaking(SubjectHold(cuts: [3]))
        for i in tr.samples.indices {
            tr.samples[i].x = tr.samples[i].t < 3 - 1e-6 ? 0.35 : 0.55
            tr.samples[i].y = 0.5
        }
        let c = try XCTUnwrap(tr.curve())
        for (t, x) in [(2.9, 0.35), (2.967, 0.35), (2.99, 0.35), (3.0, 0.55), (3.03, 0.55)] { XCTAssertEqual(c.at(t).x, x, accuracy: 1e-9, "\(t) s") }
    }

    /// Track has its own ways with the same subject: centered is centered.
    func testKeepCenteredStillCenters() throws {
        var tr = shaking(SubjectHold(frame: 1.0 / 30))
        tr.mode = .center
        XCTAssertEqual(try finished(tr, real(2), at: 2).at.x, 540, accuracy: 3)
    }

    /// What was picked before (or by Track) is drawn as it was.
    func testOlderTrackingStaysAsItWas() throws {
        let old = shaking(nil), c = try XCTUnwrap(old.curve())
        XCTAssertNil(c.follow(at: 1).hold)
        // the numbers of the first build of 1.6 (and of 1.5)
        let f = try finished(old, real(3), at: 3)
        let span = c.span, zoom = max(1 / (1 - 2 * min(span.x, 0.33)), 1 / (1 - 2 * min(span.y, 0.33)))
        XCTAssertEqual(f.frame.width / 1080, zoom, accuracy: 1e-6)
        let saved = try ProjectCoder.decode(Tracking.self, from: ProjectCoder.encode(shaking(SubjectHold(frame: 0.04, cuts: [1]))))
        XCTAssertEqual(saved.hold, SubjectHold(frame: 0.04, cuts: [1]))
    }

    /// A subject picked in an older version: tapping the lit mode again changes nothing.
    func testTappingTheModeAgainChangesNothing() throws {
        var p = Project(name: "Old")
        var c = Clip(mediaFile: "none.mov", sourceDuration: 6)
        c.aspect = 9.0 / 16
        c.tracking = shaking(nil)
        p.clips = [c]
        let m = EditorModel(project: p, store: ProjectStore(persist: false))
        model = m
        m.selectedClipID = c.id
        XCTAssertTrue(m.holdsSubject)
        XCTAssertTrue(m.setStabWay(.subject))
        XCTAssertEqual(m.project.clips[0].tracking, c.tracking)
        XCTAssertFalse(m.canUndo)
    }

    private func tearDownWindow() async throws {
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
        model?.tearDown()
        try await Task.sleep(for: .milliseconds(100))
    }
}
