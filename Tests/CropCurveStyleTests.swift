import CoreImage
import XCTest
@testable import Bombocut

/// Crop > Curve: Choppy joins the points with straight lines and sharp corners, Smooth with a rounded line
/// (inbox 2026-12-05: "Custom maska má kreslit ostré tvary, u ní volba Smooth / Choppy").
final class CropCurveStyleTests: XCTestCase {
    private let size = CGSize(width: 200, height: 200)

    /// A square from 0.2 to 0.8 (top-left origin).
    private func square(choppy: Bool) -> CropRect {
        var c = CropRect()
        c.kind = .curve
        c.points = [CropPoint(x: 0.2, y: 0.2), CropPoint(x: 0.8, y: 0.2), CropPoint(x: 0.8, y: 0.8), CropPoint(x: 0.2, y: 0.8)]
        c.choppy = choppy
        return c
    }

    /// The mask's brightness (0...1) at a normalized point (top-left origin).
    private func value(_ c: CropRect, _ x: Double, _ y: Double) throws -> Double {
        let mask = try XCTUnwrap(CropShapeMask.mask(c, size))
        let px = CGRect(x: x * size.width, y: (1 - y) * size.height, width: 1, height: 1)
        var out = [UInt8](repeating: 0, count: 4)
        CIContext(options: [.workingColorSpace: NSNull()])
            .render(mask, toBitmap: &out, rowBytes: 4, bounds: px, format: .RGBA8, colorSpace: nil)
        return Double(out[0]) / 255
    }

    func testChoppyKeepsTheStraightEdge() throws {
        // just outside the top edge: Smooth bulges out over it, Choppy stops at the straight line
        XCTAssertLessThan(try value(square(choppy: true), 0.5, 0.15), 0.05)
        XCTAssertGreaterThan(try value(square(choppy: false), 0.5, 0.15), 0.95)
        // inside, right by a corner: Choppy keeps the sharp corner
        XCTAssertGreaterThan(try value(square(choppy: true), 0.22, 0.22), 0.95)
        // well outside: both drop it
        XCTAssertLessThan(try value(square(choppy: false), 0.05, 0.05), 0.05)
    }

    func testChoppyEdgeIsHard() throws {
        // no feather: the mask is only black or white a few pixels from the edge
        let c = square(choppy: true)
        XCTAssertGreaterThan(try value(c, 0.5, 0.21), 0.95)
        XCTAssertLessThan(try value(c, 0.5, 0.19), 0.05)
    }

    func testChoppyPathHasNoCurves() {
        let pts = [CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 0), CGPoint(x: 10, y: 10)]
        var curves = 0
        CropCurve.path(pts, choppy: true).applyWithBlock { e in
            if e.pointee.type == .addCurveToPoint || e.pointee.type == .addQuadCurveToPoint { curves += 1 }
        }
        XCTAssertEqual(curves, 0)
        var smooth = 0
        CropCurve.path(pts).applyWithBlock { e in if e.pointee.type == .addCurveToPoint { smooth += 1 } }
        XCTAssertEqual(smooth, 3)
    }

    func testNewCropsAreChoppy() {
        XCTAssertTrue(CropRect().choppy)
    }

    func testTheChoiceIsSaved() throws {
        for choppy in [true, false] {
            let data = try JSONEncoder().encode(square(choppy: choppy))
            XCTAssertEqual(try JSONDecoder().decode(CropRect.self, from: data).choppy, choppy)
        }
    }

    func testAnOldDrawnCurveStaysSmooth() throws {
        // saved before Smooth / Choppy existed: the curve looked smooth, so it keeps looking that way
        let old = #"{"kind":"curve","points":[{"x":0.2,"y":0.2},{"x":0.8,"y":0.2},{"x":0.5,"y":0.8}],"feather":0.1}"#
        XCTAssertFalse(try JSONDecoder().decode(CropRect.self, from: Data(old.utf8)).choppy)
        // an old crop without a drawn curve: a curve drawn on it now is new, so Choppy
        let rect = #"{"kind":"rect","left":0.1}"#
        XCTAssertTrue(try JSONDecoder().decode(CropRect.self, from: Data(rect.utf8)).choppy)
    }
}
