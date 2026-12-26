import AVFoundation
import CoreImage
import XCTest
@testable import Bombocut

/// iOS 1.6 12: Lens distortion and Fisheye (Krystof 2026-12-26). The math, and the finished picture through the whole app.
@MainActor
final class LensFXTests: XCTestCase {
    private var files: [String] = []

    override func setUp() async throws { Paths.ensure() }

    override func tearDown() async throws {
        for f in files { try? FileManager.default.removeItem(at: Paths.mediaURL(f)) }
        files = []
        StackStore.shared.update(Project(name: "none"))
        OverlayStore.shared.update(Project(name: "none"))
    }

    private let sizes = [CGSize(width: 1080, height: 1920), CGSize(width: 1920, height: 1080), CGSize(width: 1000, height: 1000), CGSize(width: 900, height: 90)]

    // MARK: Settings

    func testKindsAndSaving() throws {
        XCTAssertEqual(FXKind.lensDistortion.title, "Lens distortion")
        XCTAssertEqual(FXKind.fisheye.title, "Fisheye")
        for k in [FXKind.lensDistortion, .fisheye] {
            XCTAssertTrue(k.isLens && k.onWholeFrame && k.fitsStack)
            XCTAssertTrue(FXKind.library.contains(k))
            XCTAssertTrue(k.categories.contains("camera"))
            for o in [Overlay(kind: .adjustment, start: 0, duration: 1), Overlay(kind: .text("Hi"), start: 0, duration: 1),
                      Overlay(kind: .image(file: "x.png"), start: 0, duration: 1)] { XCTAssertTrue(k.fits(o)) }
        }
        XCTAssertEqual(FXKind.allCases.count, FXKind.library.count)
        var a = ClipFX.factory(.lensDistortion), b = ClipFX.factory(.fisheye)
        a.distortion = LensDistortionFX(amount: -0.4, fringe: 0.3, hideEdges: false)
        b.fisheye = FisheyeFX(amount: 0.9, size: 0.4, softness: 0.1, shade: 0.2, fringe: 0)
        for f in [a, b] { XCTAssertEqual(try JSONDecoder().decode(ClipFX.self, from: JSONEncoder().encode(f)), f) }
        let bare = try JSONDecoder().decode(ClipFX.self, from: Data(#"{"kind":"fisheye","fisheye":{"amount":"x"}}"#.utf8))
        XCTAssertEqual(bare.fisheyeSettings, FisheyeFX())
        XCTAssertEqual(try JSONDecoder().decode(ClipFX.self, from: Data(#"{"kind":"lensDistortion"}"#.utf8)).distortionSettings, LensDistortionFX())
    }

    /// Older versions don't know them: a project with one opens there to look at only.
    func testAProjectSaysItNeedsThem() throws {
        for (k, name) in [(FXKind.lensDistortion, "fx.lensDistortion"), (.fisheye, "fx.fisheye")] {
            var c = Clip(mediaFile: "a.mov", sourceDuration: 5)
            c.fxs = [.factory(.wiggle), .factory(k)]
            var p = Project(name: "lens")
            p.clips = [c]
            XCTAssertEqual(ProjectFormat.needed(by: p).needs, [name])
            let back = try ProjectCoder.decode(Project.self, from: ProjectCoder.encode(p))
            XCTAssertFalse(back.isSealed)
            XCTAssertEqual(back, p)
        }
    }

    // MARK: The math

    func testTheTwoWaysUndoEachOther() {
        let size = CGSize(width: 1080, height: 1920)
        for amount in [0.2, 0.5, 1] {
            var out = LensBend.of(LensDistortionFX(amount: amount), size: size), into = LensBend.of(LensDistortionFX(amount: -amount), size: size)
            out.gain = 1; into.gain = 1
            for r in stride(from: 0.0, through: out.reach, by: 100) { XCTAssertEqual(into.source(out.source(r)), r, accuracy: 0.01) }
        }
        XCTAssertTrue(LensBend.of(LensDistortionFX(amount: 0), size: size).isNothing)
        XCTAssertTrue(LensBend.of(LensDistortionFX(amount: .nan), size: size).isNothing)
        XCTAssertFalse(LensBend.of(FisheyeFX(amount: 0), size: size).isNothing, "the circle is still there")
    }

    /// Hide edges: nothing is ever taken from outside the picture, and no more is cut off than needed. Without it: all of the
    /// picture is there.
    func testNoEmptyCorners() {
        for size in sizes {
            let short = Double(min(size.width, size.height)) / 2, corner = Double(hypot(size.width, size.height)) / 2
            for amount in stride(from: -1.0, through: 1, by: 0.25) {
                for fringe in [0.0, 1] {
                    let d = LensDistortionFX(amount: amount, fringe: fringe)
                    let b = LensBend.of(d, size: size)
                    var most = 0.0
                    for r in stride(from: short, through: corner, by: (corner - short) / 50) { most = max(most, b.source(r) * (1 + b.fringe) / r) }
                    XCTAssertLessThanOrEqual(most, 1.0001, "\(size) \(amount)")
                    XCTAssertGreaterThan(most, 0.995, "\(size) \(amount): zoomed in more than needed")
                    var open = d
                    open.hideEdges = false
                    let e = LensBend.of(open, size: size)
                    XCTAssertFalse(e.keepsOutline)
                    for r in stride(from: short, through: corner, by: (corner - short) / 50) { XCTAssertGreaterThanOrEqual(e.source(r), r * 0.9999) }
                }
            }
        }
    }

    func testTheCircle() {
        for size in sizes {
            let short = Double(min(size.width, size.height)) / 2, corner = Double(hypot(size.width, size.height)) / 2
            let whole = LensBend.of(FisheyeFX(size: 0), size: size), full = LensBend.of(FisheyeFX(size: 1, softness: 1), size: size)
            XCTAssertLessThan(whole.circle, short)
            XCTAssertGreaterThan(whole.circle, short * 0.95)
            XCTAssertGreaterThanOrEqual(full.circle - full.soft, corner - 0.001, "no black corners")
            for f in [FisheyeFX(size: 0), FisheyeFX(size: 0.4, fringe: 1), FisheyeFX(amount: 1, size: 1)] {
                let b = LensBend.of(f, size: size)
                XCTAssertGreaterThan(b.magnifies, 1.2)
                var last = -1.0
                for r in stride(from: 0.0, through: b.circle, by: b.circle / 60) {
                    let s = b.source(r)
                    XCTAssertGreaterThan(s, last)
                    XCTAssertLessThanOrEqual(s * (1 + b.fringe), max(r, short) + 0.001, "never from outside the picture")
                    last = s
                }
            }
        }
    }

    /// The lens looks at what of the picture is on the canvas, and goes along with a picture that is smaller or leaving.
    func testWhereTheLensIs() {
        let canvas = CGSize(width: 1080, height: 1920), pic = CGRect(x: 0, y: 0, width: 3840, height: 2160)
        func frame(_ k: CGFloat, _ dx: CGFloat = 0, turn: CGFloat = 0) -> (LensFrame, CGPoint) {
            let m = CGAffineTransform(translationX: -1920, y: -1080).concatenating(CGAffineTransform(scaleX: k, y: k))
                .concatenating(CGAffineTransform(rotationAngle: turn)).concatenating(CGAffineTransform(translationX: 540 + dx, y: 960))
            let f = LensFrame(picture: pic, place: m, canvas: canvas)
            return (f, f.center.applying(m))
        }
        let fit = frame(1080 / 3840)
        XCTAssertEqual(fit.0.size.width, 1080, accuracy: 0.1); XCTAssertEqual(fit.0.size.height, 607.5, accuracy: 0.1)
        for (k, dx) in [(1920.0 / 2160, 0.0), (1920 / 2160, 300), (2, -400)] {
            let f = frame(k, dx)
            XCTAssertEqual(f.0.size.width, 1080, accuracy: 0.1); XCTAssertEqual(f.0.size.height, 1920, accuracy: 0.1)
            XCTAssertEqual(f.1.x, 540, accuracy: 0.1); XCTAssertEqual(f.1.y, 960, accuracy: 0.1)
        }
        XCTAssertEqual(frame(1080 / 3840, 700).1.x, 1240, accuracy: 0.1)
        let turned = frame(2, turn: .pi / 2).0
        XCTAssertEqual(turned.size.width, 1920, accuracy: 0.1); XCTAssertEqual(turned.size.height, 1080, accuracy: 0.1)
    }

    /// Core Image asks for the picture piece by piece: every spot a piece is made from has to be in what it is told.
    func testItAsksForEnoughOfThePicture() {
        var d = SystemRandomNumberGenerator()
        for size in sizes {
            let box = CGRect(origin: .zero, size: size), c = CGPoint(x: size.width / 2, y: size.height / 2)
            for b in [LensBend.of(LensDistortionFX(amount: 1, fringe: 1), size: size), LensBend.of(LensDistortionFX(amount: -1, fringe: 1, hideEdges: false), size: size),
                      LensBend.of(LensDistortionFX(amount: -0.7), size: size), LensBend.of(FisheyeFX(amount: 1, size: 0.5), size: size)] {
                for _ in 0..<200 {
                    let r = CGRect(x: .random(in: 0..<size.width, using: &d), y: .random(in: 0..<size.height, using: &d),
                                   width: .random(in: 1...300, using: &d), height: .random(in: 1...300, using: &d))
                    let asked = LensRenderer.reads(r, b, center: c, scale: CGSize(width: 1, height: 1), box: box, px: 1)
                    for _ in 0..<20 {
                        let p = CGPoint(x: .random(in: r.minX...r.maxX, using: &d), y: .random(in: r.minY...r.maxY, using: &d))
                        let q = Double(hypot(p.x - c.x, p.y - c.y))
                        guard q > 0.5, b.circle == 0 || q < b.circle else { continue }
                        for hue in [-1.0, 0, 1] {
                            let k = CGFloat(b.source(q) / q * (1 + b.fringe * hue * min(q / b.reach, 1)))
                            var s = CGPoint(x: c.x + (p.x - c.x) * k, y: c.y + (p.y - c.y) * k)
                            if b.keepsOutline { s = CGPoint(x: min(max(s.x, 0.5), size.width - 0.5), y: min(max(s.y, 0.5), size.height - 0.5)) }
                            XCTAssertTrue(asked.insetBy(dx: -0.01, dy: -0.01).contains(s), "\(r) \(s) \(asked)")
                        }
                    }
                }
            }
        }
    }

    // MARK: The kernel

    private let ctx = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(), .workingFormat: CIFormat.RGBAf])

    private func pixels(_ img: CIImage, _ w: Int, _ h: Int) -> [Float] {
        var px = [Float](repeating: 0, count: w * h * 4)
        ctx.render(img, toBitmap: &px, rowBytes: w * 16, bounds: CGRect(x: 0, y: 0, width: w, height: h), format: .RGBAf, colorSpace: nil)
        return px
    }

    /// A picture whose colors say where each pixel is (red across, green up).
    private func map(_ w: Int, _ h: Int) -> CIImage {
        var px = [Float](repeating: 1, count: w * h * 4)
        for y in 0..<h { for x in 0..<w { px[(y * w + x) * 4] = (Float(x) + 0.5) / Float(w); px[(y * w + x) * 4 + 1] = (Float(h - y) - 0.5) / Float(h) } }
        return CIImage(bitmapData: px.withUnsafeBufferPointer { Data(buffer: $0) }, bytesPerRow: w * 16, size: CGSize(width: w, height: h), format: .RGBAf, colorSpace: nil)
    }

    func testTheKernelDoesTheMath() throws {
        XCTAssertNotNil(LensRenderer.kernel)
        for (w, h) in [(360, 640), (640, 360)] {
            let size = CGSize(width: w, height: h)
            for fx in [ClipFX(kind: .lensDistortion, distortion: LensDistortionFX(amount: 0.8)), ClipFX(kind: .lensDistortion, distortion: LensDistortionFX(amount: -0.8)),
                       ClipFX(kind: .fisheye, fisheye: FisheyeFX(amount: 0.8, size: 0.3, softness: 0, shade: 0, fringe: 0))] {
                let b = try XCTUnwrap(fx.bend(size: size, seeThrough: false))
                let px = pixels(LensRenderer.frame(map(w, h), [fx], size: size, ground: .black), w, h)
                var off = 0.0, n = 0
                for y in stride(from: 3, to: h - 3, by: 7) {
                    for x in stride(from: 3, to: w - 3, by: 7) {
                        let dx = Double(x) + 0.5 - Double(w) / 2, dy = Double(y) + 0.5 - Double(h) / 2, r = hypot(dx, dy)
                        let i = ((h - 1 - y) * w + x) * 4
                        XCTAssertEqual(px[i + 3], 1, accuracy: 0.001)
                        if b.circle > 0, r > b.circle - 3 {
                            if r > b.circle + 1 { XCTAssertEqual(px[i], 0, accuracy: 0.001) }
                            continue
                        }
                        let k = r > 0 ? b.source(r) / r : 1
                        off = max(off, abs(Double(px[i]) * Double(w) - Double(w) / 2 - dx * k), abs(Double(px[i + 1]) * Double(h) - Double(h) / 2 - dy * k))
                        n += 1
                    }
                }
                XCTAssertGreaterThan(n, 1000)
                XCTAssertLessThan(off, 0.8, "\(fx.kind) \(w)x\(h)")
            }
        }
    }

    /// What an adjustment layer or a Stack enlarges takes its detail from the footage, not from the finished frame.
    func testTheMiddleStaysSharp() {
        let w = 1080, h = 1080
        // stripes 3 pixels wide in footage twice as big as the canvas
        var px = [Float](repeating: 1, count: w * 2 * 200 * 4)
        for y in 0..<200 { for x in 0..<(w * 2) { let v: Float = (x / 3) % 2 == 0 ? 0 : 1; for k in 0..<3 { px[(y * w * 2 + x) * 4 + k] = v } } }
        let strip = CIImage(bitmapData: px.withUnsafeBufferPointer { Data(buffer: $0) }, bytesPerRow: w * 2 * 16, size: CGSize(width: w * 2, height: 200), format: .RGBAf, colorSpace: nil)
        let half = strip.transformed(by: CGAffineTransform(translationX: 0, y: CGFloat(h) - 100)).composited(over: CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: 2 * w, height: 2 * h)))
            .transformed(by: CGAffineTransform(scaleX: 0.5, y: 0.5))
        let fx = [ClipFX(kind: .fisheye, fisheye: FisheyeFX(amount: 0.8, size: 1, softness: 0, shade: 0, fringe: 0))], size = CGSize(width: w, height: h)
        func contrast(_ img: CIImage) -> Float {
            let p = pixels(img, w, h), row = h / 2 * w
            var sum: Float = 0
            for x in (w / 2 - 100)..<(w / 2 + 100) { sum += abs(p[(row + x) * 4] - 0.5) }
            return sum / 100
        }
        let fine = contrast(LensRenderer.frame(half, fx, size: size, ground: .black))
        let plain = contrast(LensRenderer.place(half, onto: .identity, .init(fxs: fx, canvas: size, box: CGRect(origin: .zero, size: size))))
        XCTAssertGreaterThan(fine, plain * 1.15, "\(fine) against \(plain)")
        XCTAssertGreaterThan(fine, 0.6)
    }

    // MARK: Through the whole app

    private func still(_ w: Int, _ h: Int, _ draw: (CGContext) -> Void) async throws -> String {
        let c = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        draw(c)
        let f = try await StillVideo.make(from: try XCTUnwrap(c.makeImage())).lastPathComponent
        files.append(f)
        return f
    }

    private func plain(_ w: Int, _ h: Int, _ v: CGFloat = 0.9) async throws -> String {
        try await still(w, h) { $0.setFillColor(CGColor(gray: v, alpha: 1)); $0.fill(CGRect(x: 0, y: 0, width: w, height: h)) }
    }

    private func clip(_ file: String, _ w: Double, _ h: Double, _ fxs: [ClipFX] = []) -> Clip {
        var c = Clip(mediaFile: file, sourceDuration: 3)
        c.aspect = w / h
        c.fxs = fxs
        return c
    }

    private func project(_ clips: [Clip], tall: Bool = true) -> Project {
        var p = Project(name: "Lens")
        p.canvas = tall ? Canvas(ratioW: 9, ratioH: 16) : Canvas(ratioW: 16, ratioH: 9)
        p.background = [0.5, 0, 0.5]
        p.clips = clips
        return p
    }

    private struct Picture {
        let w: Int, h: Int, px: [UInt8]
        func at(_ x: Int, _ y: Int) -> [Int] { (0..<3).map { Int(px[(y * w + x) * 4 + $0]) } }
        /// Green: only in the pale footage, not in the violet background nor in black.
        func isPicture(_ x: Int, _ y: Int) -> Bool { px[(y * w + x) * 4 + 1] > 110 }
        func isBlack(_ x: Int, _ y: Int) -> Bool { at(x, y).allSatisfy { $0 < 6 } }
    }

    private func picture(_ p: Project, _ w: Int = 270, _ h: Int = 480, preview: Bool = false) async throws -> Picture {
        LookStore.shared.clear()
        StackStore.shared.update(p)
        CaptionStore.shared.update(p.captionTracks)
        OverlayStore.shared.update(p)
        let size = CGSize(width: w, height: h)
        let built = try await CompositionBuilder.build(project: p, renderSize: size, fps: 30, preview: preview)
        let g = AVAssetImageGenerator(asset: built.composition)
        g.videoComposition = built.videoComposition
        g.requestedTimeToleranceBefore = .zero
        g.requestedTimeToleranceAfter = .zero
        let img = try await g.image(at: CMTime(seconds: 1, preferredTimescale: 600)).image
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let c = try XCTUnwrap(CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.draw(img, in: CGRect(origin: .zero, size: size))
        return Picture(w: w, h: h, px: px)
    }

    private func circle(_ size: Double = 0) -> ClipFX { ClipFX(kind: .fisheye, fisheye: FisheyeFX(size: size, softness: 0, shade: 0, fringe: 0)) }

    /// How far the picture goes from the middle of what it covers, sideways and up: the same for a circle.
    private func spans(_ p: Picture, _ here: (Int, Int) -> Bool) -> (across: Int, up: Int, x: Int, y: Int) {
        var x0 = p.w, x1 = -1, y0 = p.h, y1 = -1
        for y in 0..<p.h { for x in 0..<p.w where here(x, y) { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y) } }
        return (x1 - x0 + 1, y1 - y0 + 1, (x0 + x1) / 2, (y0 + y1) / 2)
    }

    func testTheCircleIsACircleOnAnyClip() async throws {
        let tall = try await plain(360, 640), wide = try await plain(640, 360)
        // the clip, how wide the circle is to be
        var fill = clip(wide, 16, 9, [circle()]), zoomed = clip(wide, 16, 9, [circle()]), small = clip(tall, 9, 16, [circle()]), squeezed = clip(tall, 9, 16, [circle()])
        fill.fill = true
        zoomed.transform.scale = 4; zoomed.transform.x = 0.3
        small.transform.scale = 0.5; small.transform.rotation = 0.4
        squeezed.transform.stretchX = 0.7
        let all: [(String, Clip, Bool, Double)] = [("tall", clip(tall, 9, 16, [circle()]), true, 270), ("lying, fitted", clip(wide, 16, 9, [circle()]), true, 270 * 9 / 16.0),
                                                   ("lying, filling", fill, true, 270), ("lying, zoomed", zoomed, true, 270), ("small and turned", small, true, 135),
                                                   ("squeezed", squeezed, true, 189), ("on a wide canvas", clip(wide, 16, 9, [circle()]), false, 270)]
        for (name, c, up, d) in all {
            let p = try await picture(project([c], tall: up), up ? 270 : 480, up ? 480 : 270)
            let s = spans(p, p.isPicture)
            XCTAssertEqual(Double(s.across), d * 0.98, accuracy: 3, name)
            XCTAssertEqual(s.across, s.up, accuracy: 2, name)
            XCTAssertTrue(p.isPicture(s.x, s.y), name)
        }
        // filled: no black anywhere
        let full = try await picture(project([clip(tall, 9, 16, [circle(1)])]))
        for (x, y) in [(0, 0), (269, 0), (0, 479), (269, 479), (135, 240)] { XCTAssertTrue(full.isPicture(x, y)) }
        let round = try await picture(project([clip(tall, 9, 16, [circle()])]))
        for (x, y) in [(0, 0), (269, 0), (0, 479), (269, 479)] { XCTAssertTrue(round.isBlack(x, y)) }
    }

    func testNoEmptyCornersInThePicture() async throws {
        let tall = try await plain(360, 640), wide = try await plain(640, 360)
        for (file, w, h, across) in [(tall, 9.0, 16.0, true), (wide, 16, 9, false)] {
            for amount in [-1, -0.3, LensDistortionFX().amount, 1] {
                func bent(_ hide: Bool) async throws -> Picture {
                    let fx = ClipFX(kind: .lensDistortion, distortion: LensDistortionFX(amount: amount, fringe: 1, hideEdges: hide))
                    return try await picture(project([clip(file, w, h, [fx])], tall: across), across ? 270 : 480, across ? 480 : 270)
                }
                let p = try await bent(true)
                XCTAssertEqual(p.px.indices.filter { $0 % 4 == 1 && p.px[$0] < 200 }.count, 0, "\(w):\(h) \(amount)")
                let open = try await bent(false)
                let empty = (0..<(open.w * open.h)).filter { open.px[$0 * 4 + 1] < 20 && open.px[$0 * 4] > 60 }.count
                XCTAssertGreaterThan(empty, 50, "\(w):\(h) \(amount): the background shows")
            }
        }
    }

    /// The same picture at any size, in the preview and in the export.
    func testTheSameAtAnySize() async throws {
        let f = try await still(720, 1280) { c in
            c.setFillColor(CGColor(gray: 0.8, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 720, height: 1280))
            c.setFillColor(CGColor(red: 0.8, green: 0.2, blue: 0.1, alpha: 1))
            for k in 0..<5 { c.fill(CGRect(x: k * 160, y: 0, width: 50, height: 1280)); c.fill(CGRect(x: 0, y: k * 260, width: 720, height: 60)) }
        }
        for fx in [ClipFX.factory(.dropShadow), .factory(.fisheye), .factory(.lensDistortion)] {
            let p = project([clip(f, 9, 16, [fx])])
            let small = try await picture(p, 270, 480), big = try await picture(p, 1080, 1920), shown = try await picture(p, 270, 480, preview: true)
            // (as big as the footage: the preview makes nothing smaller first)
            let full = try await picture(p, 720, 1280), fullShown = try await picture(p, 720, 1280, preview: true)
            XCTAssertLessThan(zip(full.px, fullShown.px).map { abs(Int($0) - Int($1)) }.max() ?? 0, 3, "\(fx.kind): preview against export")
            var off = 0, seen = 0
            for y in 0..<480 {
                for x in 0..<270 {
                    for k in 0..<3 {
                        var sum = 0
                        for j in 0..<4 { for i in 0..<4 { sum += Int(big.px[((y * 4 + j) * 1080 + x * 4 + i) * 4 + k]) } }
                        off += abs(sum / 16 - Int(small.px[(y * 270 + x) * 4 + k]))
                        seen += abs(Int(shown.px[(y * 270 + x) * 4 + k]) - Int(small.px[(y * 270 + x) * 4 + k]))
                    }
                }
            }
            XCTAssertLessThan(Double(off) / Double(270 * 480 * 3), 1.6, "\(fx.kind)")
            XCTAssertLessThan(Double(seen) / Double(270 * 480 * 3), 1.6, "\(fx.kind): small preview against export")
        }
    }

    /// The lens comes before the looks of the finished picture, wherever it is in the order.
    func testBeforeTheLooks() async throws {
        let f = try await plain(360, 640)
        let a = try await picture(project([clip(f, 9, 16, [circle(), .factory(.invertColor)])])), b = try await picture(project([clip(f, 9, 16, [.factory(.invertColor), circle()])]))
        XCTAssertEqual(a.px, b.px)
        XCTAssertGreaterThan(a.at(2, 2)[0], 245, "the black around the circle was turned over too")
    }

    /// On a photo or a video in a layer the picture ends with the circle; a GIF, a text or a cut-out is not cut off.
    func testOnLayers() async throws {
        let ground = try await plain(360, 640, 0), pale = try await plain(640, 360)
        func layered(_ o: Overlay) async throws -> Picture {
            var p = project([clip(ground, 9, 16)])
            p.overlays = [o]
            return try await picture(p)
        }
        var o = Overlay(kind: .video(file: pale, sourceDuration: 3, inPoint: 0), start: 0, duration: 3)
        o.aspect = 16.0 / 9
        let was = try await layered(o), flat = spans(was, was.isPicture)
        o.fxs = [circle()]
        XCTAssertFalse(o.bendsAsShape)
        let round = try await layered(o), s = spans(round, round.isPicture)
        XCTAssertEqual(s.across, s.up, accuracy: 2)
        XCTAssertEqual(Double(s.up), Double(flat.up) * 0.98, accuracy: 3)
        o.fxs = [.factory(.lensDistortion)]
        let bent = try await layered(o), b = spans(bent, bent.isPicture)
        XCTAssertEqual(b.across, flat.across, accuracy: 1)
        XCTAssertEqual(b.up, flat.up, accuracy: 1)

        // see-through ones
        var text = Overlay(kind: .text("BOMBOCUT"), start: 0, duration: 3)
        XCTAssertTrue(text.bendsAsShape)
        let t = try await layered(text), letters = spans(t, t.isPicture)
        for fx in [circle(), ClipFX(kind: .lensDistortion, distortion: LensDistortionFX(amount: 1)), ClipFX(kind: .lensDistortion, distortion: LensDistortionFX(amount: -1))] {
            text.fxs = [fx]
            let q = try await layered(text), n = spans(q, q.isPicture)
            XCTAssertLessThanOrEqual(n.across, letters.across + 1)
            XCTAssertGreaterThan(Double(n.across), Double(letters.across) * 0.6, "all of it is there")
            XCTAssertNotEqual(q.px, t.px)
        }
        var sticker = Overlay(kind: .sticker(Sticker.solid.id, color: RGBA.black), start: 0, duration: 1)
        XCTAssertFalse(sticker.bendsAsShape, "a color layer is a plain picture")
        sticker.crop = { var c = CropRect(); c.kind = .curve; c.points = [CropPoint(x: 0, y: 0), CropPoint(x: 1, y: 0), CropPoint(x: 1, y: 1)]; return c }()
        XCTAssertTrue(sticker.bendsAsShape)
    }

    func testSeeThroughFiles() async throws {
        for (alpha, name) in [(CGFloat(1), "lens-full.png"), (0, "lens-clear.png")] {
            let c = try XCTUnwrap(CGContext(data: nil, width: 200, height: 120, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            c.setFillColor(CGColor(gray: 0.5, alpha: alpha)); c.fill(CGRect(x: 0, y: 0, width: 200, height: 120))
            c.setFillColor(CGColor(gray: 0.5, alpha: 1)); c.fill(CGRect(x: 40, y: 30, width: 90, height: 60))
            let file = UUID().uuidString + name, url = Paths.mediaURL(file)
            files.append(file)
            let d = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
            CGImageDestinationAddImage(d, try XCTUnwrap(c.makeImage()), nil)
            XCTAssertTrue(CGImageDestinationFinalize(d))
            XCTAssertEqual(SeeThroughMedia.file(file), alpha == 0, name)
        }
        // GIFs as the app makes them, all with an alpha channel (where the phone can write one)
        for (alpha, name) in [(CGFloat(1), "full"), (0, "clear")] {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
            defer { try? FileManager.default.removeItem(at: url) }
            let d = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 3, nil))
            for k in 0..<3 {
                let c = try XCTUnwrap(CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                c.setFillColor(CGColor(gray: 0.5, alpha: alpha)); c.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
                c.setFillColor(CGColor(red: 1, green: 0.5, blue: 0, alpha: 1)); c.fill(CGRect(x: 8 * k, y: 16, width: 24, height: 24))
                CGImageDestinationAddImage(d, try XCTUnwrap(c.makeImage()), [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: 0.1]] as CFDictionary)
            }
            XCTAssertTrue(CGImageDestinationFinalize(d))
            let movie = try await GifVideo.make(from: url).url
            files.append(movie.lastPathComponent)
            let formats = try await AVURLAsset(url: movie).loadTracks(withMediaType: .video)[0].load(.formatDescriptions)
            let has = CMFormatDescriptionGetExtension(formats[0], extensionKey: kCMFormatDescriptionExtension_ContainsAlphaChannel) as? Bool ?? false
            XCTAssertEqual(SeeThroughMedia.file(movie.lastPathComponent), has && alpha == 0, "\(name) GIF")
        }
        XCTAssertFalse(SeeThroughMedia.file(nil))
        XCTAssertFalse(SeeThroughMedia.file("not-there.mov"))
    }

    /// An adjustment layer: everything under it, or its area and nothing else.
    func testOnAnAdjustmentLayer() async throws {
        let f = try await plain(360, 640)
        var o = Overlay(kind: .adjustment, start: 0, duration: 3)
        o.fxs = [circle()]
        var p = project([clip(f, 9, 16)])
        p.overlays = [o]
        let all = try await picture(p)
        XCTAssertTrue(all.isBlack(3, 3))
        XCTAssertTrue(all.isPicture(135, 240))
        var area = AdjustArea()
        area.shape = .rect
        area.feather = 0
        o.area = area
        o.transform.scale = 0.3
        p.overlays = [o]
        let part = try await picture(p)
        XCTAssertTrue(part.isPicture(3, 3), "outside the area it stays as it was")
    }
}
