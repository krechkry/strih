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

    /// A subject that shakes with the hand and slowly goes to the side.
    private func shaking(_ hold: Bool?) -> Tracking {
        var samples: [TrackSample] = []
        for i in 0..<180 {
            let t = Double(i) / 30
            let x: Double = 0.55 + 0.03 * sin(t * 9) + 0.01 * t, y: Double = 0.34 + 0.04 * sin(t * 7)
            samples.append(TrackSample(t: t, x: x, y: y, w: 0.2, h: 0.2))
        }
        var tr = Tracking(samples: samples, mode: .inPlace, smooth: hold == true ? 0 : 0.5, anchor: 2, noBorders: true)
        tr.hold = hold
        return tr
    }

    /// Where the subject is on the finished picture (1080 x 1920, y down), and the frame of the footage around it.
    private func finished(_ tr: Tracking, at t: Double) throws -> (at: CGPoint, frame: CGRect) {
        let size = CGSize(width: 1080, height: 1920), b = try XCTUnwrap(tr.box(at: t)), c = try XCTUnwrap(tr.curve())
        let p = FrameCompositor.placement(source: size, fill: false, transform: ClipTransform(), stab: nil, follow: c.follow(at: t), in: size)
        let q = CGPoint(x: b.x * 1080, y: (1 - b.y) * 1920).applying(p.place)
        return (CGPoint(x: q.x, y: 1920 - q.y), CGRect(origin: .zero, size: size).applying(p.place))
    }

    func testThePickedSubjectStandsStill() throws {
        let tr = shaking(true)
        let place = try finished(tr, at: 2)
        XCTAssertEqual(place.at.x, 0.55 * 1080, accuracy: 60, "near where it was picked")
        XCTAssertEqual(place.at.y, 0.34 * 1920, accuracy: 60)
        XCTAssertLessThan(place.frame.width / 1080, 1.35, "the smallest zoom that hides the edges")
        for i in 1..<179 {
            let f = try finished(tr, at: Double(i) / 30)
            XCTAssertEqual(f.at.x, place.at.x, accuracy: 3, "frame \(i)")
            XCTAssertEqual(f.at.y, place.at.y, accuracy: 3, "frame \(i)")
            XCTAssertTrue(f.frame.minX < 0.5 && f.frame.minY < 0.5 && f.frame.maxX > 1079.5 && f.frame.maxY > 1919.5, "no edge shows, frame \(i)")
        }
    }

    /// What was picked before (or by Track) is drawn as it was.
    func testOlderTrackingStaysAsItWas() throws {
        let old = shaking(nil), c = try XCTUnwrap(old.curve())
        XCTAssertNil(c.follow(at: 1).hold)
        // the numbers of the first build of 1.6 (and of 1.5)
        let f = try finished(old, at: 3)
        let span = c.span, zoom = max(1 / (1 - 2 * min(span.x, 0.33)), 1 / (1 - 2 * min(span.y, 0.33)))
        XCTAssertEqual(f.frame.width / 1080, zoom, accuracy: 1e-6)
        let saved = try ProjectCoder.decode(Tracking.self, from: ProjectCoder.encode(shaking(true)))
        XCTAssertEqual(saved.hold, true)
    }

    private func tearDownWindow() async throws {
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
        model?.tearDown()
        try await Task.sleep(for: .milliseconds(100))
    }
}
