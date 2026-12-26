import AVFoundation
import CoreImage
import XCTest
@testable import Bombocut

/// A layer of one color over the whole frame (Background, iOS 1.6 10).
@MainActor
final class SolidLayerTests: XCTestCase {
    private let ctx = CIContext()
    private let size = CGSize(width: 90, height: 160)
    private let orange = RGBA(r: 0.9, g: 0.4, b: 0.1)

    override func tearDown() async throws {
        OverlayStore.shared.update([], canvasAspect: 1)
        StackStore.shared.update(Project(name: "none"))
    }

    private func solid(_ c: RGBA, start: Double = 0, duration: Double = 2) -> Overlay {
        Overlay(kind: .sticker(Sticker.solid.id, color: c), start: start, duration: duration)
    }

    private func pixel(_ img: CIImage, _ x: Int, _ y: Int) -> [Int] {
        var px = [UInt8](repeating: 0, count: 4)
        ctx.render(img, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBA8,
                   colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return px.map(Int.init)
    }

    private func draw(_ o: Overlay, size: CGSize, at t: Double = 1) -> CIImage {
        OverlayStore.shared.update([o], canvasAspect: size.width / size.height)
        let blue = CIImage(color: CIColor(red: 0, green: 0, blue: 1)).cropped(to: CGRect(origin: .zero, size: size))
        return OverlayRenderer.shared.draw(on: blue, at: t, size: size) { _ in nil }
    }

    private func check(_ px: [Int], _ c: RGBA, off: Int = 2, _ what: String, line: UInt = #line) {
        for (a, b) in zip(px, [c.r, c.g, c.b]) { XCTAssertEqual(a, Int((b * 255).rounded()), accuracy: off, "\(what): \(px)", line: line) }
    }

    /// Every pixel to the very corners, on every shape of canvas, 4K too.
    func testFillsTheWholeCanvasOfAnyShape() {
        for s in [CGSize(width: 90, height: 160), CGSize(width: 160, height: 90), CGSize(width: 100, height: 100),
                  CGSize(width: 2160, height: 3840), CGSize(width: 1921, height: 817)] {
            let img = draw(solid(orange), size: s)
            let w = Int(s.width), h = Int(s.height)
            for (x, y) in [(0, 0), (w - 1, 0), (0, h - 1), (w - 1, h - 1), (w / 2, h / 2)] { check(pixel(img, x, y), orange, "\(w)x\(h) at \(x), \(y)") }
        }
    }

    func testMadeSmallerOpacityBlendAndCrop() {
        var o = solid(orange)
        o.transform.scale = 0.5
        var img = draw(o, size: size)
        check(pixel(img, 45, 80), orange, "middle")
        XCTAssertEqual(pixel(img, 5, 5)[2], 255, "the video around it")
        o = solid(.white)
        o.opacity = 0.5
        img = draw(o, size: size)
        XCTAssertGreaterThan(pixel(img, 45, 80)[0], 90)
        XCTAssertLessThan(pixel(img, 45, 80)[0], 240)
        o = solid(.red)
        o.blend = .multiply
        img = draw(o, size: size)
        XCTAssertLessThan(pixel(img, 45, 80)[0], 5, "red times blue")
        o = solid(orange)
        o.crop = CropRect()
        o.crop?.kind = .ellipse
        o.crop?.ellipse = CropEllipse()
        img = draw(o, size: size)
        check(pixel(img, 45, 80), orange, "inside the ellipse")
        XCTAssertGreaterThan(pixel(img, 0, 0)[2], 250, "outside the ellipse")
    }

    /// Every effect that a layer takes draws something and leaves no hole in the middle.
    func testEveryEffectWorks() {
        let big = CGSize(width: 180, height: 320)
        for kind in FXKind.allCases {
            var o = solid(orange)
            o.fxs = [ClipFX.remembered(kind)]
            let px = pixel(draw(o, size: big), 90, 160)
            XCTAssertEqual(px[3], 255, "\(kind)")
            XCTAssertNotEqual(px, [0, 0, 255, 255], "\(kind): only the video is left")
        }
    }

    /// Saved and opened again it is the same. A version that doesn't know it still reads the project: nothing asked for.
    func testSavedAndReadByOlderVersions() throws {
        var p = Project(name: "solid")
        p.clips = [Clip(mediaFile: "a.mov", sourceDuration: 5)]
        p.overlays = [solid(orange)]
        let data = try ProjectCoder.encode(p)
        let back = try ProjectCoder.decode(Project.self, from: data)
        XCTAssertEqual(back.overlays, p.overlays)
        XCTAssertTrue(back.overlays[0].kind.isSolid)
        XCTAssertFalse(back.isSealed)
        XCTAssertEqual(back.overlays[0].title, "Color")
        XCTAssertEqual(ProjectFormat.needed(by: p).needs, [])
        // 1.5 reads the kind (a sticker with an id it doesn't know)
        XCTAssertEqual(try JSONDecoder().decode(OverlayKind.self, from: Data(#"{"sticker":{"_0":"solid","color":{"r":0.9,"g":0.4,"b":0.1,"a":1}}}"#.utf8)),
                       .sticker("solid", color: orange))
        XCTAssertFalse(Sticker.all.contains(.solid), "not in the GIFs library")
    }

    /// From the Background panel: over everything, the background untouched, Color open, one undo step.
    func testAddedFromBackground() {
        var p = Project(name: "add")
        p.clips = [Clip(mediaFile: "a.mov", sourceDuration: 10)]
        p.background = [1, 1, 1]
        var text = Overlay(kind: .text("Hi"), start: 0, duration: 10)
        text.track = 0
        p.overlays = [text]
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        model.addSolid()
        let i = model.selectedOverlayIndex
        XCTAssertNotNil(i)
        guard let i else { return }
        let o = model.project.overlays[i]
        XCTAssertTrue(o.kind.isSolid)
        XCTAssertEqual(o.track, 0)
        XCTAssertEqual(o.start, 0)
        XCTAssertTrue(o.transform.isIdentity)
        XCTAssertEqual(model.project.background, [1, 1, 1])
        XCTAssertTrue(model.openOverlayPanel)
        XCTAssertNil(model.editedDesqueeze)
        // another canvas: it still fills it
        model.setCanvas(Canvas(ratioW: 16, ratioH: 9))
        XCTAssertEqual(model.project.overlays[i].baseFraction(canvasAspect: 16.0 / 9), CGSize(width: 1, height: 1))
        model.undo()
        model.undo()
        XCTAssertEqual(model.project.overlays.count, 1)
    }

    /// One finished frame as it is written (BGRA in SDR, half floats with HLG's numbers in HDR), 0...255 a channel.
    private func frame(_ p: Project, hdr: Bool) async throws -> [Double] {
        LookStore.shared.update(p.clips)
        StackStore.shared.update(p)
        OverlayStore.shared.update(p)
        let built = try await CompositionBuilder.build(project: p, renderSize: CGSize(width: 180, height: 320), fps: 30, light: hdr, hdr: hdr)
        let out = AVAssetReaderVideoCompositionOutput(videoTracks: try await built.composition.loadTracks(withMediaType: .video),
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: hdr ? kCVPixelFormatType_64RGBAHalf : kCVPixelFormatType_32BGRA])
        out.videoComposition = built.videoComposition
        let reader = try AVAssetReader(asset: built.composition)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: 0.5, preferredTimescale: 600), duration: CMTime(seconds: 0.2, preferredTimescale: 600))
        reader.add(out)
        XCTAssertTrue(reader.startReading(), "\(String(describing: reader.error))")
        let pb = try XCTUnwrap(out.copyNextSampleBuffer().flatMap(CMSampleBufferGetImageBuffer), "\(String(describing: reader.error))")
        reader.cancelReading()
        return raw(pb, 90, 160)
    }

    /// A pixel's own numbers, 0...255.
    private func raw(_ pb: CVPixelBuffer, _ x: Int, _ y: Int) -> [Double] {
        let s = CGColorSpace(name: CGColorSpace.itur_709)!
        var px = [Float](repeating: 0, count: 4)
        CIContext(options: [.workingFormat: CIFormat.RGBAh]).render(CIImage(cvPixelBuffer: pb, options: [.colorSpace: s]), toBitmap: &px,
            rowBytes: 16, bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBAf, colorSpace: s)
        return px.prefix(3).map { Double($0) * 255 }
    }

    /// The same color as the project's background and as a picture layer of that color, in SDR and in HDR.
    func testSameColorAsTheRestOfTheAppInSDRAndHDR() async throws {
        let file = try await TestMedia.video(seconds: 2)
        let png = "solid-test.png"
        try XCTUnwrap(StickerRenderer.cgImage(.solid, color: orange, t: 0, side: 64).flatMap { UIImage(cgImage: $0).pngData() })
            .write(to: Paths.mediaURL(png))
        defer { TestMedia.remove([file, png]) }
        var p = Project(name: "colors")
        p.clips = [Clip(mediaFile: file, sourceDuration: 2)]
        p.clips[0].aspect = 9.0 / 16
        for hdr in [false, true] {
            var over = p
            over.overlays = [solid(orange)]
            let a = try await frame(over, hdr: hdr)
            var behind = p
            behind.background = [orange.r, orange.g, orange.b]
            behind.clips[0].transform.scale = 0.1
            behind.clips[0].transform.x = 0.45
            let b = try await frame(behind, hdr: hdr)
            for k in 0..<3 { XCTAssertEqual(a[k], b[k], accuracy: 2, "hdr \(hdr): \(a) \(b)") }
            var pic = p
            pic.overlays = [Overlay(kind: .image(file: png), start: 0, duration: 2)]
            pic.overlays[0].aspect = 9.0 / 16
            pic.overlays[0].transform.scale = 1.6
            let c = try await frame(pic, hdr: hdr)
            for k in 0..<3 { XCTAssertEqual(a[k], c[k], accuracy: 2, "hdr \(hdr): \(a) \(c)") }
        }
    }

    /// A project with nothing but the layer can be exported, and the file has its color.
    func testExportOfOnlyAColor() async throws {
        let model = EditorModel(project: Project(name: "only"), store: ProjectStore())
        model.addSolid()
        model.setOverlay { $0.kind = .sticker(Sticker.solid.id, color: self.orange) }
        let p = model.project
        model.tearDown()
        XCTAssertEqual(p.duration, Defaults.layerLength, accuracy: 0.05)
        LookStore.shared.update(p.clips); StackStore.shared.update(p); OverlayStore.shared.update(p)
        let url = try await Exporter().export(project: p, settings: ExportSettings(width: 180, height: 320, fps: 30, bitrateMbps: 4, hevc: false),
                                              endCard: false) { _ in }
        defer { try? FileManager.default.removeItem(at: url) }
        // the file's own numbers next to what the preview draws
        let asset = AVURLAsset(url: url), reader = try AVAssetReader(asset: asset)
        let out = AVAssetReaderTrackOutput(track: try await asset.loadTracks(withMediaType: .video)[0],
                                           outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(out)
        XCTAssertTrue(reader.startReading())
        let pb = try XCTUnwrap(out.copyNextSampleBuffer().flatMap(CMSampleBufferGetImageBuffer))
        let shown = try await frame(p, hdr: false)
        for (x, y) in [(3, 3), (90, 160), (176, 316)] {
            let c = raw(pb, x, y)
            for k in 0..<3 { XCTAssertEqual(c[k], shown[k], accuracy: 3, "\(x), \(y): \(c) \(shown)") }
        }
        reader.cancelReading()
    }
}
