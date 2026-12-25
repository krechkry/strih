import SwiftUI
import XCTest
@testable import Bombocut

/// The tracker that decides by itself (iOS 1.6 06), and what is drawn of it.
final class SmartTrackerTests: XCTestCase {
    private let w = 320, h = 240

    private func image(_ value: (Float, Float) -> Float) -> CGImage {
        var bytes = [UInt8](repeating: 0, count: w * h)
        for y in 0..<h { for x in 0..<w { bytes[y * w + x] = UInt8(min(max(value(Float(x), Float(y)), 0), 255)) } }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                       provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }

    /// A textured 80 x 80 patch at `c`, turned and sized, over a textured background; `cover`: a board from x0 to x1.
    private func scene(_ c: SIMD2<Float>, turn: Float = 0, size: Float = 1, cover: ClosedRange<Float>? = nil) -> CGImage {
        let ca = cos(-turn) / size, sa = sin(-turn) / size
        return image { x, y in
            if let cover, cover.contains(x) { return 90 + 40 * sin(y * 0.8) }
            let dx = x - c.x, dy = y - c.y
            let u = ca * dx - sa * dy, v = sa * dx + ca * dy
            if abs(u) < 40, abs(v) < 40 {
                let a: Float = 45 * sin(u * 0.45) * cos(v * 0.38)
                let b: Float = 35 * sin((u + v) * 0.27) + 25 * cos(v * 0.6 - u * 0.2)
                return 128 + a + b
            }
            let a: Float = 30 * sin(x * 0.21 + y * 0.05) + 25 * cos(y * 0.17 - x * 0.09)
            return 110 + a + 20 * sin((x - y) * 0.33)
        }
    }

    private func follower(_ c: SIMD2<Float>, side: CGFloat = 64) -> SmartFollower {
        let box = CGRect(x: (CGFloat(c.x) - side / 2) / CGFloat(w), y: (CGFloat(c.y) - side / 2) / CGFloat(h),
                         width: side / CGFloat(w), height: side / CGFloat(h))
        return SmartFollower(box: box, size: CGSize(width: w, height: h))
    }

    func testFollowsWithTurnAndSize() {
        let f = follower(SIMD2(110, 110))
        for k in 0...30 {
            let t = Float(k)
            f.step(scene(SIMD2(110 + 2.5 * t, 110 + 0.6 * t), turn: 0.01 * t, size: 1 + 0.008 * t))
        }
        let p = f.pin(0)
        XCTAssertEqual(p.x * Double(w), 185, accuracy: 2)
        XCTAssertEqual(p.y * Double(h), 128, accuracy: 2)
        XCTAssertEqual(p.a, 0.3, accuracy: 0.03)
        XCTAssertEqual(p.z, log(1.24), accuracy: 0.03)
        XCTAssertTrue(f.sure)
    }

    /// The points last: most of the ones it started with are still there at the end, so they have a path.
    func testPointsLast() {
        let f = follower(SIMD2(110, 110))
        f.step(scene(SIMD2(110, 110)))
        let start = Set(f.look.spots.map(\.id))
        XCTAssertGreaterThan(start.count, 15)
        for k in 1...20 { f.step(scene(SIMD2(110 + 2 * Float(k), 110))) }
        let still = f.look.spots.filter { start.contains($0.id) }.count
        XCTAssertGreaterThan(Double(still), 0.6 * Double(start.count))
        XCTAssertLessThanOrEqual(f.look.used, f.look.all)
    }

    /// Something passes in front: it isn't dragged away, says it doesn't know, and finds the subject again.
    func testCoveredAndFoundAgain() {
        let f = follower(SIMD2(160, 120))
        var held = 0
        for k in 0...60 {
            let x = -130 + Float(k) * 9
            f.step(scene(SIMD2(160, 120), cover: x...(x + 120)))
            if f.holding { held += 1 }
        }
        XCTAssertGreaterThan(held, 0)
        XCTAssertFalse(f.holding)
        XCTAssertEqual(f.pin(0).x * Double(w), 160, accuracy: 3)
        XCTAssertEqual(f.pin(0).y * Double(h), 120, accuracy: 3)
    }

    /// A smooth wall is said to be one before the tracking starts, a textured patch isn't.
    func testSmoothSpotIsKnownBeforehand() {
        let box = CGRect(x: 0.35, y: 0.35, width: 0.25, height: 0.3)
        let wall = Analyzer.probe(image { x, y in 120 + x * 0.05 + y * 0.03 }, box: box)
        XCTAssertTrue(wall.smooth)
        XCTAssertLessThan(wall.firm, SmartFollower.enough)
        XCTAssertFalse(Analyzer.probe(scene(SIMD2(150, 118)), box: box).smooth)
    }

    /// Frames it was covered on go straight from the last sure place to the next.
    func testCoveredFramesAreBridged() {
        var all = (0...6).map { TrackSample(t: Double($0), x: $0 < 5 ? 0.2 : 0.8, y: 0.5, w: 0.1, h: 0.1) }
        TrackSample.bridge(&all, [false, false, true, true, true, false, false])
        XCTAssertEqual(all[2].x, 0.35, accuracy: 1e-9)
        XCTAssertEqual(all[4].x, 0.65, accuracy: 1e-9)
        // covered at the end: nothing to go to, it stays
        var pins = (0...3).map { PinSample(t: Double($0), x: 0.4, y: 0.4, a: 0, z: 0) }
        let before = pins
        PinSample.bridge(&pins, [false, false, true, true])
        XCTAssertEqual(pins, before)
    }

    // MARK: What is drawn

    private func look(_ x: Double, sure: Bool = true, ids: [Int] = [1, 2]) -> TrackLook {
        TrackLook(kind: .surface, boxOnly: false, quad: [CGPoint(x: x, y: 0), CGPoint(x: x + 0.1, y: 0), CGPoint(x: x + 0.1, y: 0.1), CGPoint(x: x, y: 0.1)],
                  spots: ids.map { TrackLook.Spot(id: $0, x: x + Double($0) * 0.01, y: 0.05, used: true) }, dropped: [], sure: sure)
    }

    @MainActor
    func testTraceKeepsOrderAndUncertainPlaces() {
        let t = TrackTrace()
        for k in 10...20 { t.add(Double(k) / 10, look(Double(k) / 100, sure: !(13...14).contains(k))) }
        // then the other way from the picked frame
        for k in (5...9).reversed() { t.add(Double(k) / 10, look(Double(k) / 100)) }
        XCTAssertEqual(t.looks.map(\.t), t.looks.map(\.t).sorted())
        XCTAssertEqual(t.looks.count, 16)
        XCTAssertFalse(t.forward)
        XCTAssertEqual(t.unsure.count, 1)
        XCTAssertTrue(t.unsure[0].contains(1.35))
        XCTAssertNil(t.index(at: 5))
        t.forget(1.2...1.5)
        XCTAssertTrue(t.unsure.isEmpty)
    }

    /// A point's path is its own: a new point on the same place starts a new one.
    @MainActor
    func testTrailsFollowTheSamePoint() {
        let t = TrackTrace()
        t.add(0, look(0.1, ids: [1, 2]))
        t.add(0.1, look(0.2, ids: [1, 2]))
        t.add(0.2, look(0.3, ids: [1, 3]))
        let trails = t.trails(at: 2, seconds: 1, backward: false)
        XCTAssertEqual(trails.count, 1)
        XCTAssertEqual(trails[0].count, 3)
        XCTAssertEqual(trails[0].first?.x ?? 0, 0.11, accuracy: 1e-9)
    }

    /// The saved tracking is what it was: nothing of the drawing gets into the project.
    func testSavedFormatIsTheSame() throws {
        let s = TrackSample(t: 1, x: 0.2, y: 0.3, w: 0.4, h: 0.5)
        let keys = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(s)) as? [String: Any]).keys.sorted()
        XCTAssertEqual(keys, ["h", "t", "w", "x", "y"])
        let p = PinSample(t: 1, x: 0.2, y: 0.3, a: 0.1, z: 0.2)
        let pin = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(p)) as? [String: Any]).keys.sorted()
        XCTAssertEqual(pin, ["a", "t", "x", "y", "z"])
    }
}
