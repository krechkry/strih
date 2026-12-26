import CoreGraphics
import XCTest
@testable import Bombocut

/// Crop > Curve and the preview's zoom (iOS 1.5.2 30). Krystof: tapped points carry the line on from the last one
/// and a tap on the first point closes the mask; one finger stroke around something makes the mask; two fingers
/// zoom around themselves and move the zoomed picture, only as far as its edges.
final class CurveMaskTests: XCTestCase {
    private let square = [CGPoint(x: 100, y: 100), CGPoint(x: 200, y: 100), CGPoint(x: 200, y: 200), CGPoint(x: 100, y: 200)]

    // MARK: Tapping points

    private func tap(_ x: CGFloat, _ y: CGFloat, _ pts: [CGPoint], closed: Bool) -> CurveMask.Tap {
        CurveMask.tap(CGPoint(x: x, y: y), pts.isEmpty ? [] : [CurveMask.Shape(points: pts, closed: closed)], choppy: true, picked: nil)
    }

    func testAnOpenOutlineCarriesOnFromTheLastPoint() {
        // a tap between the first two points used to go in between them; now it goes after the last one
        XCTAssertEqual(tap(150, 102, square, closed: false), .append(shape: 0))
        XCTAssertEqual(tap(10, 10, [], closed: false), .start)
        XCTAssertEqual(tap(10, 10, Array(square.prefix(2)), closed: false), .append(shape: 0))
    }

    func testTheFirstPointClosesTheOutline() {
        XCTAssertEqual(tap(104, 97, square, closed: false), .close(shape: 0))
        // under three points there is nothing to close yet: the tap means the point itself
        XCTAssertEqual(tap(101, 101, Array(square.prefix(2)), closed: false), .pick(.init(shape: 0, index: 0)))
    }

    func testAClosedOutlineTakesAPointOnItsLine() {
        // on the right side (between point 1 and 2): the new point goes in at index 2
        XCTAssertEqual(tap(205, 150, square, closed: true), .insert(shape: 0, at: 2, along: 0.5))
        // on the closing side (between the last and the first point): at the end
        XCTAssertEqual(tap(95, 150, square, closed: true), .insert(shape: 0, at: 4, along: 0.5))
        // inside, away from the line: nothing; outside: one more shape begins
        XCTAssertEqual(tap(150, 150, square, closed: true), .none)
        XCTAssertEqual(tap(400, 400, square, closed: true), .start)
    }

    func testOldCurvesOpenClosedAndNewOnesOpen() throws {
        // a curve saved before this change had a shape: it is closed; an empty one and a new one are open
        let old = #"{"kind":"curve","points":[{"x":0.1,"y":0.1},{"x":0.9,"y":0.1},{"x":0.5,"y":0.9}]}"#
        XCTAssertTrue(try JSONDecoder().decode(CropRect.self, from: Data(old.utf8)).closed)
        let empty = #"{"kind":"curve","points":[]}"#
        XCTAssertFalse(try JSONDecoder().decode(CropRect.self, from: Data(empty.utf8)).closed)
        XCTAssertFalse(CropRect().closed)
        // and it is kept
        var c = CropRect()
        c.kind = .curve
        c.points = [CropPoint(x: 0.1, y: 0.1), CropPoint(x: 0.9, y: 0.1), CropPoint(x: 0.5, y: 0.9)]
        c.closed = false
        let back = try JSONDecoder().decode(CropRect.self, from: JSONEncoder().encode(c))
        XCTAssertFalse(back.closed)
        XCTAssertEqual(back, c)
    }

    func testAnOpenLineStopsAtTheLastPoint() {
        for choppy in [true, false] {
            let open = CropCurve.path(square, choppy: choppy, open: true)
            let closed = CropCurve.path(square, choppy: choppy)
            XCTAssertEqual(open.currentPoint.x, 100, accuracy: 0.01)
            XCTAssertEqual(open.currentPoint.y, 200, accuracy: 0.01)
            // the closed one goes back around to the first point
            XCTAssertEqual(closed.currentPoint.x, 100, accuracy: 0.01)
            XCTAssertEqual(closed.currentPoint.y, 100, accuracy: 0.01)
        }
    }

    // MARK: Drawing with one finger

    /// A stroke around a circle, `n` finger samples, with a little wobble.
    private func circle(r: CGFloat, n: Int, wobble: CGFloat = 1.5, around: CGFloat = 1) -> [CGPoint] {
        (0..<n).map { i in
            let a = CGFloat(i) / CGFloat(n) * 2 * .pi * around
            let w = (i % 2 == 0 ? wobble : -wobble)
            return CGPoint(x: 200 + (r + w) * cos(a), y: 300 + (r + w) * sin(a))
        }
    }

    func testAStrokeBecomesAFewPoints() throws {
        let small = try XCTUnwrap(CurveMask.outline(circle(r: 50, n: 300)))
        XCTAssertGreaterThanOrEqual(small.count, CurveMask.fewest)
        XCTAssertLessThanOrEqual(small.count, CurveMask.most)
        let big = try XCTUnwrap(CurveMask.outline(circle(r: 160, n: 600)))
        XCTAssertGreaterThanOrEqual(big.count, CurveMask.fewest)
        XCTAssertLessThanOrEqual(big.count, CurveMask.most)
        // the points stay on the circle the finger drew
        for p in big {
            XCTAssertEqual(hypot(p.x - 200, p.y - 300), 160, accuracy: 8)
        }
    }

    func testAJaggedStrokeKeepsMorePointsButNotTooMany() throws {
        // a star with 14 spikes: its corners are the shape
        let spikes = 14
        var star: [CGPoint] = []
        for i in 0..<(spikes * 2) {
            let r: CGFloat = i % 2 == 0 ? 180 : 90
            let a = CGFloat(i) / CGFloat(spikes * 2) * 2 * .pi
            let b = CGFloat(i + 1) / CGFloat(spikes * 2) * 2 * .pi
            let r2: CGFloat = i % 2 == 0 ? 90 : 180
            for k in 0..<12 {
                let t = CGFloat(k) / 12
                let p0 = CGPoint(x: 200 + r * cos(a), y: 300 + r * sin(a))
                let p1 = CGPoint(x: 200 + r2 * cos(b), y: 300 + r2 * sin(b))
                star.append(CGPoint(x: p0.x + (p1.x - p0.x) * t, y: p0.y + (p1.y - p0.y) * t))
            }
        }
        let out = try XCTUnwrap(CurveMask.outline(star))
        let round = try XCTUnwrap(CurveMask.outline(circle(r: 135, n: star.count)))
        XCTAssertGreaterThan(out.count, round.count)
        XCTAssertLessThanOrEqual(out.count, CurveMask.most)
        // the tips of the spikes are still there (a point near each)
        let tips = (0..<spikes).map { i -> CGPoint in
            let a = CGFloat(i * 2) / CGFloat(spikes * 2) * 2 * .pi
            return CGPoint(x: 200 + 180 * cos(a), y: 300 + 180 * sin(a))
        }
        let near = tips.filter { t in out.contains { hypot($0.x - t.x, $0.y - t.y) < 25 } }
        XCTAssertGreaterThanOrEqual(near.count, spikes - 2)
    }

    func testAShapeWithStraightSidesNeedsFewPoints() throws {
        // a rectangle drawn slowly: RDP keeps the corners, the smoothing rounds them a little
        var rect: [CGPoint] = []
        let corners = [CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 100), CGPoint(x: 300, y: 250), CGPoint(x: 100, y: 250)]
        for i in 0..<4 {
            let a = corners[i], b = corners[(i + 1) % 4]
            for k in 0..<60 { let t = CGFloat(k) / 60; rect.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)) }
        }
        let out = try XCTUnwrap(CurveMask.outline(rect))
        XCTAssertGreaterThanOrEqual(out.count, CurveMask.fewest)
        XCTAssertLessThanOrEqual(out.count, 18)
        // still the rectangle: everything inside its box (give or take the rounding)
        for p in out {
            XCTAssertTrue(CGRect(x: 95, y: 95, width: 210, height: 160).contains(p), "\(p)")
        }
    }

    func testATapOrAScribbleIsNoOutline() {
        XCTAssertNil(CurveMask.outline([CGPoint(x: 10, y: 10), CGPoint(x: 12, y: 11)]))
        XCTAssertNil(CurveMask.outline((0..<20).map { CGPoint(x: 10 + CGFloat($0) * 0.5, y: 10) }))
        // a straight swipe: no area to keep
        XCTAssertNil(CurveMask.outline((0..<50).map { CGPoint(x: 10 + CGFloat($0) * 4, y: 10) }))
    }

    func testTheStrokeEndIsNotDoubled() throws {
        // the finger ended where it began (and went a little past): no two points on top of each other
        let out = try XCTUnwrap(CurveMask.outline(circle(r: 100, n: 400, around: 1.05)))
        for i in 0..<out.count {
            let a = out[i], b = out[(i + 1) % out.count]
            XCTAssertGreaterThan(hypot(b.x - a.x, b.y - a.y), 3)
        }
    }

    // MARK: Zoom and move with two fingers

    private let canvas = CGSize(width: 300, height: 400)
    private let area = CGSize(width: 300, height: 400)

    func testPinchZoomsAroundTheFingers() {
        // fingers at the top-left quarter spread to twice as far: the picture's point under them stays there
        let at = CGPoint(x: 75, y: 100)
        let v = ViewZoom.pinch(zoom0: 1, offset0: .zero, from: at, to: at, spread: 2, canvas: canvas, area: area)
        XCTAssertEqual(v.zoom, 2, accuracy: 0.001)
        let q = ViewZoom.content(at, zoom: v.zoom, offset: v.offset, canvas: canvas)
        XCTAssertEqual(q.x, 75, accuracy: 0.001)
        XCTAssertEqual(q.y, 100, accuracy: 0.001)
    }

    func testTwoFingersMoveTheZoomedPicture() {
        // zoomed twice into the middle, both fingers move 40 points right: so does the picture
        let v = ViewZoom.pinch(zoom0: 2, offset0: .zero, from: CGPoint(x: 150, y: 200), to: CGPoint(x: 190, y: 200),
                               spread: 1, canvas: canvas, area: area)
        XCTAssertEqual(v.zoom, 2, accuracy: 0.001)
        XCTAssertEqual(v.offset.width, 40, accuracy: 0.001)
        XCTAssertEqual(v.offset.height, 0, accuracy: 0.001)
    }

    func testZoomAndMoveTogether() {
        let from = CGPoint(x: 100, y: 120), to = CGPoint(x: 140, y: 150)
        let v = ViewZoom.pinch(zoom0: 1.5, offset0: CGSize(width: 10, height: -20), from: from, to: to, spread: 1.6,
                               canvas: canvas, area: area)
        XCTAssertEqual(v.zoom, 2.4, accuracy: 0.001)
        // the picture's point that was under the fingers is under them where they are now
        let q0 = ViewZoom.content(from, zoom: 1.5, offset: CGSize(width: 10, height: -20), canvas: canvas)
        let s = ViewZoom.screen(q0, zoom: v.zoom, offset: v.offset, canvas: canvas)
        XCTAssertEqual(s.x, to.x, accuracy: 0.001)
        XCTAssertEqual(s.y, to.y, accuracy: 0.001)
    }

    func testTheMoveStopsAtThePicturesEdges() {
        // twice the size: the picture can move half a picture width each way, no further
        let far = ViewZoom.pinch(zoom0: 2, offset0: .zero, from: CGPoint(x: 150, y: 200), to: CGPoint(x: 900, y: -900),
                                 spread: 1, canvas: canvas, area: area)
        XCTAssertEqual(far.offset.width, 150, accuracy: 0.001)
        XCTAssertEqual(far.offset.height, -200, accuracy: 0.001)
        // the picture's left edge is at the preview's left edge, the bottom edge at the bottom
        let left = ViewZoom.screen(CGPoint(x: 0, y: 0), zoom: 2, offset: far.offset, canvas: canvas)
        XCTAssertEqual(left.x, 0, accuracy: 0.001)
        let bottom = ViewZoom.screen(CGPoint(x: 0, y: 400), zoom: 2, offset: far.offset, canvas: canvas)
        XCTAssertEqual(bottom.y, 400, accuracy: 0.001)
        // not zoomed: it stays in the middle
        XCTAssertEqual(ViewZoom.clamp(CGSize(width: 50, height: 50), zoom: 1, canvas: canvas, area: area), .zero)
        // a narrow picture in a wide preview: no sideways move until it is wider than the preview
        let wide = CGSize(width: 600, height: 400)
        XCTAssertEqual(ViewZoom.clamp(CGSize(width: 80, height: 0), zoom: 1.5, canvas: canvas, area: wide).width, 0)
        XCTAssertEqual(ViewZoom.clamp(CGSize(width: 80, height: 0), zoom: 3, canvas: canvas, area: wide).width, 80)
    }

    func testZoomStaysBetweenFitAndEight() {
        let a = ViewZoom.pinch(zoom0: 1, offset0: .zero, from: CGPoint(x: 150, y: 200), to: CGPoint(x: 150, y: 200),
                               spread: 0.3, canvas: canvas, area: area)
        XCTAssertEqual(a.zoom, 1)
        XCTAssertEqual(a.offset, .zero)
        let b = ViewZoom.pinch(zoom0: 6, offset0: .zero, from: CGPoint(x: 150, y: 200), to: CGPoint(x: 150, y: 200),
                               spread: 3, canvas: canvas, area: area)
        XCTAssertEqual(b.zoom, ViewZoom.most)
    }

    func testASelectedClipFollowsTheFingersWhileZoomed() {
        // zoomed three times: fingers moving 30 points on screen move the picture 10 points
        let g = CGAffineTransform(translationX: 30, y: 0)
        let p = ViewZoom.onPicture(g, zoom: 3, offset: CGSize(width: 20, height: 10), canvas: canvas)
        XCTAssertEqual(p.tx, 10, accuracy: 0.001)
        XCTAssertEqual(p.ty, 0, accuracy: 0.001)
        // a pinch keeps its scale, around the picture's point under the fingers
        let f = CGPoint(x: 120, y: 160)
        let pinch = CGAffineTransform(translationX: -f.x, y: -f.y).concatenating(CGAffineTransform(scaleX: 1.5, y: 1.5))
            .concatenating(CGAffineTransform(translationX: f.x, y: f.y))
        let q = ViewZoom.onPicture(pinch, zoom: 3, offset: CGSize(width: 20, height: 10), canvas: canvas)
        XCTAssertEqual(hypot(q.a, q.b), 1.5, accuracy: 0.001)
        let under = ViewZoom.content(f, zoom: 3, offset: CGSize(width: 20, height: 10), canvas: canvas)
        let moved = under.applying(q)
        XCTAssertEqual(moved.x, under.x, accuracy: 0.001)
        XCTAssertEqual(moved.y, under.y, accuracy: 0.001)
    }
}
