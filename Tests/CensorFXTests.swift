import XCTest
import CoreImage
@testable import Bombocut

/// iOS 1.5 09 Censor Blur (was Mosaic Blur): old projects, the followed area and its cache, faces, and where the
/// areas land on the picture the export draws.
final class CensorFXTests: XCTestCase {
    // MARK: Old projects

    func testOldMosaicOpensAsCensorBlur() throws {
        let fx = try JSONDecoder().decode(ClipFX.self, from: Data(#"{"kind":"mosaic","mosaic":{"blockSize":0.7}}"#.utf8))
        XCTAssertEqual(fx.kind, .censor)
        XCTAssertEqual(fx.censorSettings.blockSize, 0.7)
        XCTAssertEqual(fx.censorSettings.area, .whole)
        XCTAssertEqual(fx.censorSettings.style, .pixels)
        XCTAssertTrue(fx.censorSettings.coversWhole)
        // saved the old way too (Android and Mac read "mosaic")
        let json = String(decoding: try JSONEncoder().encode(fx), as: UTF8.self)
        XCTAssertTrue(json.contains(#""kind":"mosaic""#))
        XCTAssertTrue(json.contains(#""mosaic":{"#))
        XCTAssertEqual(FXKind.censor.title, "Censor Blur")
    }

    func testRememberedLeavesTheAnalysesBehind() {
        var c = CensorFX()
        c.area = .ellipse
        c.track = true
        c.faces = true
        c.areaTrack = CensorAreaTrack(file: "a.mov", t0: 0, t1: 2, anchor: 0, box: c.box, samples: [])
        c.faceTrack = CensorFaceTrack(file: "a.mov", t0: 0, t1: 2, faces: [])
        let r = c.remembered
        XCTAssertNil(r.areaTrack)
        XCTAssertNil(r.faceTrack)
        XCTAssertFalse(r.track)
        XCTAssertFalse(r.faces)
        XCTAssertEqual(r.area, .ellipse)
    }

    // MARK: The followed area and its cache

    private func followed() -> CensorFX {
        var c = CensorFX()
        c.area = .rect
        c.track = true
        c.box = CensorBox(x: 0.2, y: 0.2, w: 0.2, h: 0.2)
        c.anchor = 1
        // the subject goes right by 0.3 and gets twice as big between 1 s and 3 s
        let samples = [TrackSample(t: 0, x: 0.3, y: 0.3, w: 0.1, h: 0.1),
                       TrackSample(t: 1, x: 0.3, y: 0.3, w: 0.1, h: 0.1),
                       TrackSample(t: 3, x: 0.6, y: 0.3, w: 0.2, h: 0.2)]
        c.areaTrack = CensorAreaTrack(file: "a.mov", t0: 0, t1: 3, anchor: 1, box: c.box, samples: samples)
        return c
    }

    func testAreaFollowsTheSubjectNotThePicture() {
        let c = followed()
        let at1 = c.areaBox(at: 1, file: "a.mov")
        XCTAssertEqual(at1.midX, 0.3, accuracy: 1e-9)
        XCTAssertEqual(at1.width, 0.2, accuracy: 1e-9)
        let at3 = c.areaBox(at: 3, file: "a.mov")
        XCTAssertEqual(at3.midX, 0.6, accuracy: 1e-9)
        XCTAssertEqual(at3.midY, 0.3, accuracy: 1e-9)
        XCTAssertEqual(at3.width, 0.4, accuracy: 1e-9)
        let at2 = c.areaBox(at: 2, file: "a.mov")
        XCTAssertEqual(at2.midX, 0.45, accuracy: 1e-9)
        // off: where it was drawn
        var off = c
        off.track = false
        XCTAssertEqual(off.areaBox(at: 3, file: "a.mov"), c.box.rect)
    }

    func testAreaCacheGoesStale() {
        let c = followed()
        XCTAssertEqual(c.areaState(file: "a.mov", t0: 0, t1: 3), .ready)
        XCTAssertEqual(c.areaState(file: "a.mov", t0: 0.5, t1: 2.5), .ready)      // trimmed shorter: still covers it
        XCTAssertEqual(c.areaState(file: "a.mov", t0: 0, t1: 4), .stale)          // trimmed longer
        XCTAssertEqual(c.areaState(file: "b.mov", t0: 0, t1: 3), .stale)          // other footage
        var moved = c
        moved.box.x = 0.5                                                         // drawn again
        XCTAssertEqual(moved.areaState(file: "a.mov", t0: 0, t1: 3), .stale)
        XCTAssertEqual(moved.areaBox(at: 3, file: "a.mov"), moved.box.rect)       // a stale path is not used
        var redrawnLater = c
        redrawnLater.anchor = 2
        XCTAssertEqual(redrawnLater.areaState(file: "a.mov", t0: 0, t1: 3), .stale)
        var none = c
        none.areaTrack = nil
        XCTAssertEqual(none.areaState(file: "a.mov", t0: 0, t1: 3), .none)
        // copied to a clip of another file (Apply to): the path isn't used there
        XCTAssertEqual(c.areaBox(at: 3, file: "b.mov"), c.box.rect)
    }

    // MARK: Faces

    func testFacesJoinIntoOnePathEach() {
        // two faces, left one walking right, right one still; the right one is missed for one look
        var frames: [(t: Double, boxes: [TrackSample])] = []
        for k in 0..<10 {
            let t = Double(k) * 0.1
            var boxes = [TrackSample(t: t, x: 0.2 + 0.01 * Double(k), y: 0.4, w: 0.1, h: 0.12)]
            if k != 5 { boxes.append(TrackSample(t: t, x: 0.75, y: 0.35, w: 0.08, h: 0.1)) }
            frames.append((t, boxes))
        }
        let paths = CensorFaces.link(frames)
        XCTAssertEqual(paths.count, 2)
        XCTAssertEqual(paths.map(\.count).sorted(), [9, 10])
        // a face far away is another face
        frames.append((1.0, [TrackSample(t: 1, x: 0.5, y: 0.8, w: 0.05, h: 0.05)]))
        XCTAssertEqual(CensorFaces.link(frames).count, 3)
    }

    func testFaceAreasCoverTheFaceAndStopAfterIt() {
        var c = CensorFX()
        c.faces = true
        c.area = .none
        c.faceTrack = CensorFaceTrack(file: "a.mov", t0: 0, t1: 5, faces: [
            [TrackSample(t: 1, x: 0.5, y: 0.5, w: 0.1, h: 0.1), TrackSample(t: 2, x: 0.6, y: 0.5, w: 0.1, h: 0.1)],
        ])
        XCTAssertEqual(c.faceBoxes(at: 1.5, file: "a.mov").count, 1)
        let b = c.faceBoxes(at: 1.5, file: "a.mov")[0]
        XCTAssertEqual(b.midX, 0.55, accuracy: 1e-9)
        XCTAssertGreaterThan(b.width, 0.1)                         // bigger than the face itself
        XCTAssertGreaterThan(b.height, 0.1)
        XCTAssertEqual(c.faceBoxes(at: 2.2, file: "a.mov").count, 1)   // held a moment after it is gone
        XCTAssertTrue(c.faceBoxes(at: 3, file: "a.mov").isEmpty)
        XCTAssertTrue(c.faceBoxes(at: 0.2, file: "a.mov").isEmpty)
        XCTAssertTrue(c.faceBoxes(at: 1.5, file: "b.mov").isEmpty)
        let regions = c.regions(at: 1.5, file: "a.mov")
        XCTAssertEqual(regions.count, 1)
        XCTAssertTrue(regions[0].ellipse)
        c.faces = false
        XCTAssertTrue(c.regions(at: 1.5, file: "a.mov").isEmpty)
        XCTAssertTrue(c.coversNothing)
    }

    // MARK: Export coordinates

    func testAreaInExportPixels() {
        // a face in the top left quarter of a 1920 x 1080 picture, in Core Image pixels (y up)
        let r = CensorGeometry.pixels(CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.3), in: CGSize(width: 1920, height: 1080))
        XCTAssertEqual(r.minX, 192, accuracy: 1e-6)
        XCTAssertEqual(r.width, 384, accuracy: 1e-6)
        XCTAssertEqual(r.height, 324, accuracy: 1e-6)
        XCTAssertEqual(r.maxY, 972, accuracy: 1e-6)      // near the top: high y
    }

    /// A phone video is stored turned (portrait shot, landscape pixels): the area drawn on the upright picture must
    /// land on the same spot of the upright export, not on the raw pixels' corner.
    func testAreaLandsUprightOnATurnedVideo() throws {
        let raw = CIFilter(name: "CICheckerboardGenerator", parameters: [
            "inputCenter": CIVector(x: 0, y: 0), "inputColor0": CIColor.white, "inputColor1": CIColor.black,
            "inputWidth": 2, "inputSharpness": 1,
        ])!.outputImage!.cropped(to: CGRect(x: 0, y: 0, width: 200, height: 100))
        var c = CensorFX()
        c.style = .blur
        c.blockSize = 1
        c.feather = 0
        c.area = .rect
        c.box = CensorBox(x: 0, y: 0, w: 0.5, h: 0.4)      // upright top left
        for pref in [CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 100, ty: 0),
                     CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: 200),
                     CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: 200, ty: 100),
                     .identity] {
            let out = FrameCompositor.censorSource(raw, c, prefTransform: pref, at: 0, file: "a.mov", preview: false)
            XCTAssertEqual(out.extent, raw.extent)
            var up = out.oriented(FrameCompositor.orientation(for: pref))
            up = up.transformed(by: CGAffineTransform(translationX: -up.extent.minX, y: -up.extent.minY))
            let size = up.extent.size
            // the middle of the upright top left area is smooth grey, the bottom right still a sharp checkerboard
            let inside = try pixel(up, x: size.width * 0.25, y: size.height * 0.8)
            let outside = try pixel(up, x: size.width * 0.75 + 0.5, y: size.height * 0.2 + 0.5)
            XCTAssertTrue(inside > 0.2 && inside < 0.8, "covered spot \(inside) for \(pref)")
            XCTAssertTrue(outside < 0.05 || outside > 0.95, "uncovered spot \(outside) for \(pref)")
        }
    }

    private func pixel(_ img: CIImage, x: CGFloat, y: CGFloat) throws -> Double {
        let ctx = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
        var px = [UInt8](repeating: 0, count: 4)
        ctx.render(img, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: floor(x), y: floor(y), width: 1, height: 1),
                   format: .RGBA8, colorSpace: nil)
        return Double(px[0]) / 255
    }
}
