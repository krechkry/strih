import XCTest
import CoreImage
@testable import Bombocut

/// iOS 1.5 07 Contact Shadow: the floor is found from the alpha, the shadow is flipped at it, leaned, squashed,
/// laid behind, faded.
final class ContactShadowTests: XCTestCase {
    private let ctx = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
    private let canvas = CGSize(width: 100, height: 100)
    private let white = CIImage(color: .white)

    /// RGBA at x, y (y up, like Core Image) of `img` on the 100 x 100 canvas.
    private func rgba(_ img: CIImage, _ x: Int, _ y: Int) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: 100 * 100 * 4)
        ctx.render(img, toBitmap: &out, rowBytes: 400, bounds: CGRect(origin: .zero, size: canvas), format: .RGBA8, colorSpace: nil)
        let i = ((99 - y) * 100 + x) * 4
        return Array(out[i..<i + 4])
    }

    /// Sharp, full, no fade: the plain flipped shape.
    private func plain(stretch: Double, angle: Double = 0, behind: Bool = false) -> ContactShadowFX {
        var s = ContactShadowFX()
        s.blur = 0
        s.fade = 0
        s.opacity = 1
        s.length = (stretch - 0.05) / 1.45
        s.angle = angle
        s.behind = behind
        return s
    }

    // MARK: Geometry

    func testFlipLeanAndBehind() {
        // a plain mirror at the floor
        let mirror = plain(stretch: 1).transform(floor: 20)
        XCTAssertEqual(CGPoint(x: 10, y: 20).applying(mirror).y, 20, accuracy: 1e-9)   // the contact stays put
        let up = CGPoint(x: 10, y: 50).applying(mirror)
        XCTAssertEqual(up.x, 10, accuracy: 1e-9)
        XCTAssertEqual(up.y, -10, accuracy: 1e-9)                                       // 30 above -> 30 below
        // squashed to half and leaned 45 degrees to the right: the far end goes right as far as it goes down
        let lean = plain(stretch: 0.5, angle: 45).transform(floor: 20)
        let p = CGPoint(x: 10, y: 60).applying(lean)
        XCTAssertEqual(p.y, 0, accuracy: 1e-9)
        XCTAssertEqual(p.x, 30, accuracy: 1e-9)
        // a negative angle leans left
        XCTAssertEqual(CGPoint(x: 10, y: 60).applying(plain(stretch: 0.5, angle: -45).transform(floor: 20)).x, -10, accuracy: 1e-9)
        // behind: laid back up, not flipped
        let back = CGPoint(x: 10, y: 60).applying(plain(stretch: 0.5, behind: true).transform(floor: 20))
        XCTAssertEqual(back.y, 40, accuracy: 1e-9)
        XCTAssertEqual(plain(stretch: 0.5, behind: true).tip(floor: 20, height: 40), 40, accuracy: 1e-9)
        XCTAssertEqual(plain(stretch: 0.5).tip(floor: 20, height: 40), 0, accuracy: 1e-9)
        // the lean stops at 75 degrees (no endless smear)
        var far = ContactShadowFX()
        far.angle = 89
        XCTAssertEqual(far.lean, tan(75 * .pi / 180), accuracy: 1e-9)
        // length 0...1 covers 5 % to 150 % of the object
        var s = ContactShadowFX()
        s.length = 0
        XCTAssertEqual(s.stretch, 0.05, accuracy: 1e-9)
        s.length = 1
        XCTAssertEqual(s.stretch, 1.5, accuracy: 1e-9)
    }

    // MARK: Floor from the alpha

    func testFloorFollowsTheAlphaNotTheBox() {
        // a picture 0...100 high whose lower 40 rows are see-through (a sticker with empty space under it)
        let sticker = white.cropped(to: CGRect(x: 20, y: 40, width: 60, height: 40))
            .composited(over: CIImage(color: .clear).cropped(to: CGRect(x: 0, y: 0, width: 100, height: 100)))
        let span = ContactFloor.span(sticker, in: CGRect(origin: .zero, size: canvas))
        XCTAssertEqual(span?.floor ?? -1, 40, accuracy: 1)
        XCTAssertEqual(span?.top ?? -1, 80, accuracy: 1)
        // nothing there: no floor
        XCTAssertNil(ContactFloor.span(CIImage(color: .clear).cropped(to: CGRect(x: 0, y: 0, width: 100, height: 100)),
                                       in: CGRect(origin: .zero, size: canvas)))
    }

    func testFloorIsExactOnABigPicture() {
        // 4K tall: the coarse read is 160 rows (a row is ~24 px), the fine one finds the edge within a pixel
        let frame = CGRect(x: 0, y: 0, width: 2160, height: 3840)
        let empty = CIImage(color: .clear).cropped(to: frame)   // a cut-out: the whole frame, see-through around
        let person = white.cropped(to: CGRect(x: 900, y: 437, width: 300, height: 2000)).composited(over: empty)   // feet at 437
        let span = ContactFloor.span(person, in: frame)
        XCTAssertEqual(span?.floor ?? -1, 437, accuracy: 1.5)
        XCTAssertEqual(span?.top ?? -1, 2437, accuracy: 30)
        // a thin bit lower down counts (a foot stepping forward)
        let foot = person.composited(over: white.cropped(to: CGRect(x: 1000, y: 300, width: 40, height: 140)))
        XCTAssertEqual(ContactFloor.span(foot, in: frame)?.floor ?? -1, 300, accuracy: 1.5)
    }

    // MARK: The drawn shadow

    func testShadowIsTheFlippedShapeUnderThePicture() {
        let box = white.cropped(to: CGRect(x: 30, y: 50, width: 40, height: 40))   // floor at 50
        let out = FXRenderer.contactShadow(box, plain(stretch: 1), size: canvas)
        XCTAssertEqual(rgba(out, 50, 30), [0, 0, 0, 255])          // under the box: black
        XCTAssertEqual(rgba(out, 50, 14), [0, 0, 0, 255])
        XCTAssertEqual(rgba(out, 50, 5)[3], 0)                     // past its length: nothing
        XCTAssertEqual(rgba(out, 20, 30)[3], 0)                    // beside it: nothing
        XCTAssertEqual(rgba(out, 50, 70), [255, 255, 255, 255])    // the picture stays on top
    }

    func testShadowFollowsTheCutOutShape() {
        // an upside down T: a wide foot, a thin body; the flipped shadow is a T too, wide at the contact only
        let shape = white.cropped(to: CGRect(x: 20, y: 50, width: 60, height: 10))
            .composited(over: white.cropped(to: CGRect(x: 45, y: 50, width: 10, height: 40)))
        let out = FXRenderer.contactShadow(shape, plain(stretch: 1), size: canvas)
        XCTAssertEqual(rgba(out, 25, 45)[3], 255)                  // the foot's shadow, wide
        XCTAssertEqual(rgba(out, 25, 25)[3], 0)                    // farther down: only the thin body's
        XCTAssertEqual(rgba(out, 50, 25)[3], 255)
    }

    func testShadowLeansAndLiesBehind() {
        let box = white.cropped(to: CGRect(x: 30, y: 50, width: 40, height: 40))
        // leaned 45 degrees right: 38 below the floor it has moved 38 to the right
        let leaned = FXRenderer.contactShadow(box, plain(stretch: 1, angle: 45), size: canvas)
        XCTAssertEqual(rgba(leaned, 85, 12)[3], 255)
        XCTAssertEqual(rgba(leaned, 35, 12)[3], 0)
        // behind, half as long, leaned right: it shows past the picture's right side
        let back = FXRenderer.contactShadow(box, plain(stretch: 0.5, angle: 45, behind: true), size: canvas)
        XCTAssertEqual(rgba(back, 80, 65), [0, 0, 0, 255])
        XCTAssertEqual(rgba(back, 50, 40)[3], 0)                   // nothing in front
    }

    /// iOS 1.5.2 27: a layer pushed up out of the picture still casts from all of its shape (the shadow was cut
    /// to the part inside the frame and went away when only the feet were left).
    func testShapeOutsideTheFrameStillCasts() {
        // 60 tall standing at 70: its top 30 above the frame
        let halfOut = white.cropped(to: CGRect(x: 30, y: 70, width: 40, height: 60))
        let span = ContactFloor.span(halfOut, in: CGRect(origin: .zero, size: canvas))
        XCTAssertEqual(span?.floor ?? -1, 70, accuracy: 1)
        XCTAssertEqual(span?.top ?? -1, 130, accuracy: 2)
        // half as long: down to 40 (from the 30 inside alone it would stop at 55)
        let out = FXRenderer.contactShadow(halfOut, plain(stretch: 0.5), size: canvas)
        XCTAssertEqual(rgba(out, 50, 45), [0, 0, 0, 255])
        XCTAssertEqual(rgba(out, 50, 35)[3], 0)
        // the same shadow as the same shape standing fully inside (60 tall at 30: down to 0)
        let inside = FXRenderer.contactShadow(white.cropped(to: CGRect(x: 30, y: 30, width: 40, height: 60)),
                                              plain(stretch: 0.5), size: canvas)
        XCTAssertEqual(rgba(inside, 50, 5), [0, 0, 0, 255])
        // only the feet left in the frame (standing at 95, 60 tall): the shadow is still the whole shape's
        let feet = FXRenderer.contactShadow(white.cropped(to: CGRect(x: 30, y: 95, width: 40, height: 60)),
                                            plain(stretch: 0.5), size: canvas)
        XCTAssertEqual(rgba(feet, 50, 70), [0, 0, 0, 255])
        XCTAssertEqual(rgba(feet, 50, 60)[3], 0)
        // all of it above the frame: its shadow still falls into it
        let above = FXRenderer.contactShadowOnly(of: white.cropped(to: CGRect(x: 30, y: 110, width: 40, height: 40)),
                                                 plain(stretch: 1), size: canvas)
        XCTAssertNotNil(above)
        if let above { XCTAssertEqual(rgba(above, 50, 80)[3], 255) }
        // a picture with no edges is read only inside the frame (it fills it: floor at its bottom)
        let endless = ContactFloor.span(white, in: CGRect(origin: .zero, size: canvas))
        XCTAssertEqual(endless?.floor ?? -1, 0, accuracy: 1)
        XCTAssertEqual(endless?.top ?? -1, 100, accuracy: 1)
    }

    func testFadeOpacityAndNothingToCast() {
        let box = white.cropped(to: CGRect(x: 30, y: 50, width: 40, height: 40))
        var s = plain(stretch: 1)
        s.fade = 1
        let faded = FXRenderer.contactShadow(box, s, size: canvas)
        let near = Int(rgba(faded, 50, 47)[3]), far = Int(rgba(faded, 50, 13)[3])
        XCTAssertGreaterThan(near, 200)
        XCTAssertLessThan(far, 40)
        s.fade = 0
        s.opacity = 0.5
        XCTAssertEqual(Int(rgba(FXRenderer.contactShadow(box, s, size: canvas), 50, 30)[3]), 128, accuracy: 2)
        s.opacity = 0
        XCTAssertEqual(FXRenderer.contactShadow(box, s, size: canvas).extent, box.extent)
        // soft: still there and darkest at the contact
        var soft = ContactShadowFX()
        soft.opacity = 1
        soft.length = plain(stretch: 1).length
        let blurred = FXRenderer.contactShadow(box, soft, size: canvas)
        XCTAssertGreaterThan(Int(rgba(blurred, 50, 47)[3]), Int(rgba(blurred, 50, 20)[3]))
    }

    // MARK: Saving, library

    func testSavedAndOffered() throws {
        let fx = try JSONDecoder().decode(ClipFX.self, from: Data(#"{"kind":"contactShadow","contact":{"angle":-30}}"#.utf8))
        XCTAssertEqual(fx.kind, .contactShadow)
        XCTAssertEqual(fx.contactSettings.angle, -30)
        XCTAssertEqual(fx.contactSettings.opacity, ContactShadowFX().opacity)
        XCTAssertNil(fx.steps)
        XCTAssertEqual(try JSONDecoder().decode(ClipFX.self, from: Data(#"{"kind":"contactShadow"}"#.utf8)).contactSettings,
                       ContactShadowFX())
        XCTAssertNotNil(ClipFX.factory(.contactShadow).contact)
        XCTAssertTrue(FXKind.library.contains(.contactShadow))
        XCTAssertTrue(FXKind.contactShadow.fits(Overlay(kind: .text("Hi"), start: 0, duration: 1)))
        XCTAssertTrue(FXKind.contactShadow.fits(Overlay(kind: .image(file: "x.png"), start: 0, duration: 1)))
    }
}
