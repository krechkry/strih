import AVFoundation
import CoreImage
import XCTest
@testable import Bombocut

/// What is around the clips (iOS 1.6 19): the clip's own picture blurred, or its glow.
final class BackdropTests: XCTestCase {
    private var made: [String] = []

    override func tearDown() {
        TestMedia.remove(made)
        made = []
        super.tearDown()
    }

    // MARK: Footage

    typealias RGB = (r: Double, g: Double, b: Double)

    /// Two seconds lying video (320 x 180), every pixel from `color` (0...1 across, 0...1 down, frame).
    private func video(w: Int = 320, h: Int = 180, seconds: Double = 2, _ color: (Double, Double, Int) -> RGB) async throws -> String {
        let name = "test-\(UUID().uuidString).mov"
        Paths.ensure()
        let writer = try AVAssetWriter(outputURL: Paths.mediaURL(name), fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 6_000_000],
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        let n = Int(seconds * 30)
        for k in 0..<n {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(3)) }
            var b: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, try XCTUnwrap(adaptor.pixelBufferPool), &b)
            let pb = try XCTUnwrap(b)
            CVPixelBufferLockBaseAddress(pb, [])
            let row = CVPixelBufferGetBytesPerRow(pb), base = CVPixelBufferGetBaseAddress(pb)!.assumingMemoryBound(to: UInt8.self)
            for y in 0..<h {
                for x in 0..<w {
                    let c = color((Double(x) + 0.5) / Double(w), (Double(y) + 0.5) / Double(h), k), i = y * row + x * 4
                    base[i] = UInt8(min(max(c.b, 0), 1) * 255)
                    base[i + 1] = UInt8(min(max(c.g, 0), 1) * 255)
                    base[i + 2] = UInt8(min(max(c.r, 0), 1) * 255)
                    base[i + 3] = 255
                }
            }
            CVPixelBufferUnlockBaseAddress(pb, [])
            XCTAssertTrue(adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(k), timescale: 30)))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(n), timescale: 30))
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
        made.append(name)
        return name
    }

    /// Four corners of their own color: red and green on top, blue and yellow below.
    private static func corners(_ x: Double, _ y: Double, _ k: Int) -> RGB {
        y < 0.5 ? (x < 0.5 ? (0.8, 0.1, 0.1) : (0.1, 0.7, 0.1)) : (x < 0.5 ? (0.1, 0.1, 0.8) : (0.8, 0.8, 0.1))
    }

    private func project(_ file: String, _ kind: Backdrop.Kind, _ change: (inout Clip) -> Void = { _ in }) -> Project {
        var p = Project(name: "around")
        var c = Clip(mediaFile: file, sourceDuration: 2)
        c.aspect = 16.0 / 9
        change(&c)
        p.clips = [c]
        p.backdrop.kind = kind
        return p
    }

    // MARK: Pictures

    private struct Picture {
        var w: Int, h: Int
        var px: [Float]
        /// 0...1 across and down, 0...255.
        func at(_ x: Double, _ y: Double) -> [Double] {
            let i = (min(Int(y * Double(h)), h - 1) * w + min(Int(x * Double(w)), w - 1)) * 4
            return (0..<3).map { Double(px[i + $0]) * 255 }
        }
    }

    /// The finished frames at `times`, as they are written, their own numbers.
    private func frames(_ p: Project, _ times: [Double], size: CGSize = CGSize(width: 180, height: 320), preview: Bool = false,
                        hdr: Bool = false) async throws -> [Picture] {
        LookStore.shared.update(p.clips)
        StackStore.shared.update(p)
        CaptionStore.shared.update(p.captionTracks)
        OverlayStore.shared.update(p)
        let built = try await CompositionBuilder.build(project: p, renderSize: size, fps: 30, preview: preview, light: hdr, hdr: hdr)
        let tracks = try await built.composition.loadTracks(withMediaType: .video)
        var out: [Picture] = []
        for t in times {
            let o = AVAssetReaderVideoCompositionOutput(videoTracks: tracks, videoSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: hdr ? kCVPixelFormatType_64RGBAHalf : kCVPixelFormatType_32BGRA])
            o.videoComposition = built.videoComposition
            let reader = try AVAssetReader(asset: built.composition)
            reader.timeRange = CMTimeRange(start: CMTime(seconds: t, preferredTimescale: 600), duration: CMTime(seconds: 0.1, preferredTimescale: 600))
            reader.add(o)
            XCTAssertTrue(reader.startReading(), "\(String(describing: reader.error))")
            let pb = try XCTUnwrap(o.copyNextSampleBuffer().flatMap(CMSampleBufferGetImageBuffer), "\(String(describing: reader.error))")
            reader.cancelReading()
            out.append(Self.numbers(pb))
        }
        return out
    }

    private static let raw = CIContext(options: [.workingColorSpace: NSNull(), .workingFormat: CIFormat.RGBAh])
    private static func numbers(_ pb: CVPixelBuffer) -> Picture {
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
        var px = [Float](repeating: 0, count: w * h * 4)
        raw.render(CIImage(cvPixelBuffer: pb, options: [.colorSpace: NSNull()]), toBitmap: &px, rowBytes: w * 16,
                   bounds: CGRect(x: 0, y: 0, width: w, height: h), format: .RGBAf, colorSpace: nil)
        return Picture(w: w, h: h, px: px)
    }

    private func far(_ a: [Double], _ b: [Double]) -> Double {
        var most: Double = 0
        for i in a.indices { most = max(most, abs(a[i] - b[i])) }
        return most
    }
    private func worst(_ a: Picture, _ b: Picture) -> Double {
        var most: Float = 0
        for i in a.px.indices { most = max(most, abs(a.px[i] - b.px[i])) }
        return Double(most) * 255
    }

    // MARK: The file

    func testAnOrdinaryProjectSaysNothingNew() throws {
        var p = Project(name: "old")
        p.background = [1, 0, 0]
        guard case .object(let file) = try JSONDecoder().decode(JSONValue.self, from: ProjectCoder.encode(p)) else { return XCTFail() }
        XCTAssertNil(file["backdrop"])
        XCTAssertEqual(ProjectFormat.needed(by: p).needs, [])
        // a file from before opens as a color
        let old = try ProjectCoder.decode(Project.self, from: ProjectCoder.encode(p))
        XCTAssertEqual(old.backdrop, Backdrop())
        XCTAssertEqual(old.background, [1, 0, 0])
        XCTAssertFalse(old.isSealed)
    }

    func testTheNewOnesAskForAVersionThatKnowsThem() throws {
        for (kind, need) in [(Backdrop.Kind.blur, "background.blur"), (.glow, "background.glow")] {
            var p = Project(name: "new")
            p.backdrop = Backdrop(kind: kind, blur: 0.3, zoom: 1.4, reach: 0.7)
            XCTAssertEqual(ProjectFormat.needed(by: p).needs, [need])
            let back = try ProjectCoder.decode(Project.self, from: ProjectCoder.encode(p))
            XCTAssertEqual(back.backdrop, p.backdrop)
            XCTAssertFalse(back.isSealed)
        }
        // back on Color: older versions open it again, the sliders stay as they were
        var p = Project(name: "back")
        p.backdrop = Backdrop(kind: .color, blur: 0.3)
        XCTAssertEqual(ProjectFormat.needed(by: p).needs, [])
        XCTAssertEqual(try ProjectCoder.decode(Project.self, from: ProjectCoder.encode(p)).backdrop.blur, 0.3)
    }

    func testStrangeNumbersStayInRange() throws {
        let b = try JSONDecoder().decode(Backdrop.self, from: Data(#"{"kind":"blur","blur":7,"zoom":0.1,"reach":-3}"#.utf8))
        XCTAssertEqual(b, Backdrop(kind: .blur, blur: 1, zoom: 1, reach: 0))
        XCTAssertEqual(try JSONDecoder().decode(Backdrop.self, from: Data("{}".utf8)), Backdrop())
    }

    // MARK: Numbers

    func testCovers() {
        let s = CGSize(width: 1080, height: 1920)
        func quad(_ r: CGRect) -> [CGPoint] { [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)] }
        XCTAssertTrue(BackdropShape.covers(quad(CGRect(origin: .zero, size: s)), s))
        XCTAssertTrue(BackdropShape.covers(quad(CGRect(origin: .zero, size: s)).reversed(), s))
        XCTAssertTrue(BackdropShape.covers(quad(CGRect(x: 0.3, y: 0.3, width: 1080, height: 1920)), s))
        XCTAssertFalse(BackdropShape.covers(quad(CGRect(x: 0, y: 656, width: 1080, height: 608)), s))
        XCTAssertFalse(BackdropShape.covers(quad(CGRect(x: 2, y: 0, width: 1080, height: 1920)), s))
        let turned = quad(CGRect(origin: .zero, size: s)).map { $0.applying(CGAffineTransform(translationX: -540, y: -960).concatenating(.init(rotationAngle: 0.1)).concatenating(.init(translationX: 540, y: 960))) }
        XCTAssertFalse(BackdropShape.covers(turned, s))
    }

    func testGoesOutSmoothly() {
        XCTAssertEqual(Backdrop.strength(0), 1)
        XCTAssertEqual(Backdrop.strength(1), 0)
        for i in 0..<100 { XCTAssertGreaterThan(Backdrop.strength(Double(i) / 100), Backdrop.strength(Double(i + 1) / 100)) }
        XCTAssertLessThan(Backdrop.strength(0.99), 0.001)
        XCTAssertEqual(Backdrop.moments.reduce(0) { $0 + $1.weight }, 1, accuracy: 1e-9)
    }

    /// Only pictures from the part of the footage the clip shows, whatever its speed and direction in time.
    func testCalmColorsStayInTheClip() {
        var c = Clip(mediaFile: "a.mov", sourceDuration: 20)
        (c.inPoint, c.outPoint) = (4.05, 9.02)
        for speed in [0.1, 1.0, 7.0] {
            c.speed = speed
            for u in [0.0, 0.3, 0.5, 1.0] {
                let parts = GlowSamples.parts(c.retime, at: u * c.duration, length: c.duration)
                XCTAssertEqual(parts.values.reduce(0, +), 1, accuracy: 1e-9)
                XCTAssertGreaterThanOrEqual(Double(parts.keys.min()!) / GlowSamples.rate, 4.05)
                XCTAssertLessThanOrEqual(Double(parts.keys.max()!) / GlowSamples.rate, 9.02)
            }
        }
    }

    // MARK: Blurred video

    func testBlurredVideoFillsTheCanvasWithoutADarkEdge() async throws {
        // the same gray everywhere: any see-through or dark edge would show
        let file = try await video { _, _, _ in (0.6, 0.6, 0.6) }
        for (blur, zoom) in [(0.0, 1.0), (0.2, 1.0), (0.5, 1.0), (1.0, 1.0), (1.0, 3.0)] {
            var p = project(file, .blur)
            (p.backdrop.blur, p.backdrop.zoom) = (blur, zoom)
            let f = try await frames(p, [1])[0]
            let mid = f.at(0.5, 0.5)
            for y in stride(from: 0.0, through: 1, by: 0.05) {
                for x in [0.0, 0.02, 0.5, 0.98, 1.0] { XCTAssertLessThan(far(f.at(x, y), mid), 4, "blur \(blur) zoom \(zoom) at \(x), \(y): \(f.at(x, y)) \(mid)") }
            }
        }
    }

    /// Only the middle of a lying picture fits a standing canvas, its left stays left and its top on top.
    func testBlurredVideoLiesLikeTheClip() async throws {
        let file = try await video(Self.corners)
        var p = project(file, .blur)
        p.backdrop.blur = 0.2
        let f = try await frames(p, [1])[0]
        XCTAssertGreaterThan(f.at(0.1, 0.1)[0], 150)            // red, top left
        XCTAssertGreaterThan(f.at(0.9, 0.1)[1], 130)            // green, top right
        XCTAssertGreaterThan(f.at(0.1, 0.9)[2], 150)            // blue, bottom left
        XCTAssertLessThan(f.at(0.9, 0.9)[2], 90)                // yellow, bottom right
        // mirrored with the clip, and turned with it when it lies on its side
        p.clips[0].crop = { var c = CropRect(); c.flipX = true; return c }()
        let m = try await frames(p, [1])[0]
        XCTAssertGreaterThan(m.at(0.9, 0.1)[0], 150)
        p.clips[0].crop = nil
        p.clips[0].transform = ClipTransform(scale: 0.3, rotation: .pi / 2)
        let t = try await frames(p, [1])[0]
        XCTAssertGreaterThan(t.at(0.95, 0.05)[0], 150)          // its left is on top now, its top on the right
        XCTAssertGreaterThan(t.at(0.05, 0.05)[2], 150)
    }

    /// Moving the clip leaves the blurred picture where it is.
    func testBlurredVideoStands() async throws {
        let file = try await video(Self.corners)
        var p = project(file, .blur)
        p.clips[0].transform.scale = 0.3
        let a = try await frames(p, [1])[0]
        p.clips[0].transform.x = 0.2
        p.clips[0].transform.y = 0.1
        let b = try await frames(p, [1])[0]
        for (x, y) in [(0.05, 0.05), (0.5, 0.1), (0.9, 0.95), (0.1, 0.8)] { XCTAssertLessThan(far(a.at(x, y), b.at(x, y)), 2) }
    }

    // MARK: Glow

    /// At the edge the color of that very place, further out less of it, at the end the project's color.
    func testGlowTakesTheColorsOfTheEdge() async throws {
        let file = try await video(Self.corners)
        for ground in [[0.0, 0, 0], [0.9, 0.9, 0.9]] {
            var p = project(file, .glow)
            p.background = ground
            let f = try await frames(p, [1])[0]
            // the picture is from 0.342 to 0.658 of the height
            for (x, y, inside) in [(0.15, 0.335, 0.36), (0.85, 0.335, 0.36), (0.15, 0.665, 0.64), (0.85, 0.665, 0.64)] {
                XCTAssertLessThan(far(f.at(x, y), f.at(x, inside)), 30, "\(ground) at \(x), \(y): \(f.at(x, y)) \(f.at(x, inside))")
            }
            let away = [0.33, 0.25, 0.15, 0.02].map { far(f.at(0.15, $0), ground.map { $0 * 255 }) }
            XCTAssertEqual(away, away.sorted(by: >), "\(away)")
            XCTAssertLessThan(away[3], 20)
        }
    }

    /// It goes with the picture: moved, made smaller, turned.
    func testGlowFollowsThePicture() async throws {
        let file = try await video { _, _, _ in (0.8, 0.3, 0.1) }
        var p = project(file, .glow)
        p.clips[0].transform.scale = 0.4
        p.backdrop.reach = 0.2
        let a = try await frames(p, [1])[0]
        XCTAssertGreaterThan(a.at(0.5, 0.42)[0], 120)
        XCTAssertLessThan(a.at(0.5, 0.05)[0], 5)
        p.clips[0].transform.y = -0.35
        let b = try await frames(p, [1])[0]
        XCTAssertGreaterThan(b.at(0.5, 0.05)[0], 120)
        XCTAssertLessThan(b.at(0.5, 0.6)[0], 5)
    }

    /// Footage that flashes every third of a second: the glow stays calm, and is the same after a jump, in the preview
    /// and in the export.
    func testGlowIsCalmAndTheSameEverywhere() async throws {
        let file = try await video { _, _, k in (k / 5) % 2 == 0 ? (0.9, 0.9, 0.9) : (0.05, 0.05, 0.05) }
        let p = project(file, .glow)
        let times = (15..<45).map { (Double($0) + 0.5) / 30 }
        let one = try await frames(p, times)
        let glow = one.map { $0.at(0.5, 0.33)[0] }, picture = one.map { $0.at(0.5, 0.5)[0] }
        func jump(_ v: [Double]) -> Double {
            var most: Double = 0
            for i in 1..<v.count { most = max(most, abs(v[i] - v[i - 1])) }
            return most
        }
        XCTAssertGreaterThan(jump(picture), 180)
        XCTAssertLessThan(jump(glow), 12, "\(glow)")
        // in another order
        let back = try await frames(p, times.reversed())
        for (a, b) in zip(one, back.reversed()) { XCTAssertLessThan(worst(a, b), 0.5) }
        // the preview has read its colors by now
        let seen = try await frames(p, times, preview: true)
        for (a, b) in zip(one, seen) { XCTAssertLessThan(worst(a, b), 1.5) }
    }

    /// No steps in a slow gradient: neighbors differ by a little noise, a line's mean goes on in small steps.
    func testGlowHasNoBands() async throws {
        let file = try await video { _, _, _ in (0.25, 0.25, 0.3) }
        var p = project(file, .glow)
        p.backdrop.reach = 1
        let f = try await frames(p, [1], size: CGSize(width: 720, height: 1280))[0]
        var lines: [Double] = []
        for y in 20..<420 {
            var sum: Double = 0
            for x in 0..<720 { sum += Double(f.px[(y * 720 + x) * 4]) }
            lines.append(sum / 720 * 255)
        }
        var most: Double = 0, least: Double = 0
        for i in 1..<lines.count {
            let step: Double = lines[i] - lines[i - 1]
            most = max(most, step)
            least = min(least, step)
        }
        XCTAssertLessThan(most, 0.6)
        XCTAssertGreaterThan(least, -0.35)
        var levels = Set<Float>()
        for x in 0..<720 { levels.insert(f.px[(200 * 720 + x) * 4]) }
        XCTAssertGreaterThan(levels.count, 1, "no noise")
    }

    // MARK: Both

    /// The clip itself, and a clip that covers the canvas, are drawn to the bit like with a color.
    func testThePictureStaysAsItIs() async throws {
        let file = try await video(Self.corners)
        let plain = try await frames(project(file, .color), [1])[0]
        for kind in [Backdrop.Kind.blur, .glow] {
            let f = try await frames(project(file, kind), [1])[0]
            for y in stride(from: 0.36, through: 0.64, by: 0.02) { for x in [0.0, 0.3, 0.7, 0.999] { XCTAssertEqual(f.at(x, y), plain.at(x, y)) } }
            let filled = try await frames(project(file, kind) { $0.fill = true }, [1])[0]
            let was = try await frames(project(file, .color) { $0.fill = true }, [1])[0]
            XCTAssertEqual(worst(filled, was), 0)
        }
    }

    /// Fading the clip takes what is around it along, down to the project's color.
    func testFadesWithTheClip() async throws {
        let file = try await video { _, _, _ in (0.8, 0.8, 0.8) }
        for kind in [Backdrop.Kind.blur, .glow] {
            var p = project(file, kind)
            func near(_ p: Project) async throws -> Double { try await frames(p, [1])[0].at(0.5, 0.32)[0] }
            let full = try await near(p)
            p.clips[0].opacity = 0.5
            let half = try await near(p)
            XCTAssertEqual(half, full / 2, accuracy: 3)
            p.clips[0].opacity = 0
            let gone = try await near(p)
            XCTAssertLessThan(gone, 2)
            // switched off: only the color
            p.clips[0].opacity = 1
            p.clips[0].disabled = true
            let off = try await near(p)
            XCTAssertLessThan(off, 2)
        }
    }

    /// Adjust and the filter are in what is around the clip, also in HDR, where the numbers are other ones.
    func testColorsFitThePictureInSDRAndHDR() async throws {
        let file = try await video { _, _, _ in (0.7, 0.4, 0.2) }
        for hdr in [false, true] {
            for kind in [Backdrop.Kind.blur, .glow] {
                var p = project(file, kind)
                p.clips[0].effects.exposure = -0.3
                p.clips[0].effects.saturation = 0.5
                let f = try await frames(p, [1], hdr: hdr)[0]
                XCTAssertLessThan(far(f.at(0.5, 0.338), f.at(0.5, 0.5)), kind == .blur ? 3 : 8, "hdr \(hdr) \(kind): \(f.at(0.5, 0.338)) \(f.at(0.5, 0.5))")
            }
        }
    }

    /// Log footage is adjusted in the light of the scene, and what is around it goes along. A photo has one picture only.
    func testLogAndPhotos() async throws {
        let file = try await video { _, _, _ in (0.5, 0.45, 0.4) }
        for kind in [Backdrop.Kind.blur, .glow] {
            for change: (inout Clip) -> Void in [{ $0.log = .sLog3; $0.effects.exposure = 0.4 }, { $0.log = .appleLog; $0.effects.exposure = -0.4 }, { $0.still = true }] {
                for preview in [false, true] {
                    let p = project(file, kind, change)
                    if preview { _ = try await frames(p, [1]) }
                    let f = try await frames(p, [1], preview: preview)[0]
                    XCTAssertLessThan(far(f.at(0.5, 0.338), f.at(0.5, 0.5)), kind == .blur ? 3 : 8, "\(kind): \(f.at(0.5, 0.338)) \(f.at(0.5, 0.5))")
                }
            }
        }
    }

    /// Crops, a turned card, a Stack, a held picture, a cut between two clips: something sensible comes out of all of them.
    func testAllKindsOfClips() async throws {
        let file = try await video(Self.corners)
        for kind in [Backdrop.Kind.blur, .glow] {
            var ellipse = CropRect()
            ellipse.kind = .ellipse
            var curve = CropRect()
            curve.kind = .curve
            curve.points = [CropPoint(x: 0.3, y: 0.2), CropPoint(x: 0.8, y: 0.3), CropPoint(x: 0.5, y: 0.9)]
            curve.closed = true
            var side = CropRect()
            side.left = 0.5
            let clips: [(String, (inout Clip) -> Void)] = [
                ("ellipse", { $0.crop = ellipse }), ("curve", { $0.crop = curve }), ("half", { $0.crop = side }),
                ("card", { $0.transform.tiltY = 0.6 }), ("fisheye", { $0.fxs = [.factory(.fisheye)]; $0.transform.scale = 0.6 }),
                ("shadow", { $0.fxs = [.factory(.dropShadow)]; $0.transform.scale = 0.6 }), ("shake", { $0.fxs = [.factory(.cameraShake)] }),
                ("in", { $0.anim.inAnim = .zoomIn }), ("fast", { $0.speed = 2 })]
            for (name, change) in clips {
                let f = try await frames(project(file, kind, change), [0.6])[0]
                XCTAssertTrue(f.px.allSatisfy(\.isFinite), name)
                let near = f.at(0.5, 0.3)
                // (the fisheye's black corners are its edge: no light comes from them)
                XCTAssertGreaterThan(near.max()!, name == "fisheye" ? 3 : 12, "\(kind) \(name): \(near)")
            }
            // only the right half is kept: nothing of the red and blue in it
            let half = try await frames(project(file, kind) { $0.crop = side }, [1])[0]
            XCTAssertLessThan(half.at(0.5, 0.95)[2], 60, "\(kind)")
            // a Stack made smaller
            var p = project(file, kind)
            p.clips.append({ var c = p.clips[0]; c.id = UUID(); return c }())
            p.clips[1].cut = CutTransition(kind: .fade, duration: 0.6)
            var st = ClipStack(clipIDs: p.clips.map(\.id))
            st.transform.scale = 0.6
            p.stacks = [st]
            for t in [0.8, 1.6, 2.4] {
                let f = try await frames(p, [t])[0]
                XCTAssertGreaterThan(f.at(0.5, 0.19).max()!, 3, "\(kind) at \(t)")
                XCTAssertTrue(f.px.allSatisfy(\.isFinite))
            }
        }
    }

    // MARK: The panel

    @MainActor func testOneUndoStepForADrag() {
        var p = Project(name: "panel")
        p.clips = [Clip(mediaFile: "a.mov", sourceDuration: 10)]
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        model.setBackdrop(.blur)
        model.setBackdrop(.blur)
        model.liveEditBegan()
        for v in [0.6, 0.7, 0.9] { model.editBackdrop { $0.blur = v } }
        XCTAssertEqual(StackStore.shared.backdrop.blur, 0.9, "the preview shows it while the finger moves")
        model.liveEditEnded()
        model.setBackground([1, 0, 0])
        model.setBackdrop(.glow)
        XCTAssertEqual(model.project.backdrop.blur, 0.9)
        XCTAssertEqual(model.project.background, [1, 0, 0])
        model.undo()
        XCTAssertEqual(model.project.backdrop.kind, .blur)
        model.undo()
        model.undo()
        XCTAssertEqual(model.project.backdrop, Backdrop(kind: .blur))
        model.undo()
        XCTAssertEqual(model.project.backdrop, Backdrop())
        XCTAssertFalse(model.canUndo)
    }
}
