import AVFoundation
import CoreImage
import UIKit
import XCTest
@testable import Bombocut

/// An HDR export works on frames in HLG, where plain white sits at 75 %. What is made in the app (masks, stripes,
/// the VHS text) must not come out weaker, darker or brighter there than in the preview (inbox 2026-12-23).
final class HDRLookTests: XCTestCase {
    private static let size = CGSize(width: 180, height: 320)

    /// A held picture: gray steps left to right on top, a skin tone and white in the middle, green all around.
    private func still() async throws -> String {
        let w = 360, h = 640
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: StillVideo.space,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        func fill(_ r: Double, _ g: Double, _ b: Double, _ x: Int, _ y: Int, _ ww: Int, _ hh: Int) {
            ctx.setFillColor(CGColor(colorSpace: StillVideo.space, components: [r, g, b, 1])!)
            ctx.fill(CGRect(x: x, y: y, width: ww, height: hh))
        }
        fill(0.15, 0.75, 0.3, 0, 0, w, h)
        for k in 0..<6 { let v = Double(k) / 5; fill(v, v, v, 60 + k * 40, 340, 40, 160) }
        fill(0.8, 0.6, 0.5, 60, 140, 120, 160)
        fill(1, 1, 1, 180, 140, 120, 160)
        return try await StillVideo.make(from: ctx.makeImage()!).lastPathComponent
    }

    /// One finished frame of the project as it is written (0...255 a channel, HLG's numbers in HDR), top row first.
    private func frame(_ p: Project, hdr: Bool, at t: Double = 0.5) async throws -> [Float] {
        LookStore.shared.update(p.clips)
        StackStore.shared.update(p)
        OverlayStore.shared.update(p)
        let built = try await CompositionBuilder.build(project: p, renderSize: Self.size, fps: 30, light: hdr, hdr: hdr)
        let out = AVAssetReaderVideoCompositionOutput(videoTracks: try await built.composition.loadTracks(withMediaType: .video),
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: hdr ? kCVPixelFormatType_64RGBAHalf : kCVPixelFormatType_32BGRA])
        out.videoComposition = built.videoComposition
        let reader = try AVAssetReader(asset: built.composition)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: t, preferredTimescale: 600), duration: CMTime(seconds: 0.2, preferredTimescale: 600))
        reader.add(out)
        XCTAssertTrue(reader.startReading(), "\(String(describing: reader.error))")
        let pb = try XCTUnwrap(out.copyNextSampleBuffer().flatMap(CMSampleBufferGetImageBuffer), "\(String(describing: reader.error))")
        let s = CGColorSpace(name: CGColorSpace.itur_709)!
        let img = CIImage(cvPixelBuffer: pb, options: [.colorSpace: s])   // (HDR: the HLG numbers as they are)
        let w = Int(Self.size.width), h = Int(Self.size.height)
        var px = [Float](repeating: 0, count: w * h * 4)
        CIContext(options: [.workingFormat: CIFormat.RGBAh]).render(img, toBitmap: &px, rowBytes: w * 16, bounds: CGRect(x: 0, y: 0, width: w, height: h), format: .RGBAf, colorSpace: s)
        reader.cancelReading()
        return px.map { $0 * 255 }
    }

    private func mean(_ px: [Float], _ r: CGRect) -> [Double] {
        let w = Int(Self.size.width)
        var sum = [0.0, 0, 0], n = 0.0
        for y in Int(r.minY)..<Int(r.maxY) { for x in Int(r.minX)..<Int(r.maxX) {
            for c in 0..<3 { sum[c] += Double(px[(y * w + x) * 4 + c]) }
            n += 1
        } }
        return sum.map { ($0 / n).rounded() }
    }

    private var base: Project {
        get async throws {
            var p = Project(name: "hdr")
            var clip = Clip(mediaFile: try await still(), sourceDuration: 60)
            clip.outPoint = 2
            clip.aspect = 9.0 / 16
            p.clips = [clip]
            return p
        }
    }

    // skin, white, mid gray, green
    private static let spots = [CGRect(x: 40, y: 180, width: 40, height: 60), CGRect(x: 100, y: 180, width: 40, height: 60),
                                CGRect(x: 92, y: 80, width: 16, height: 60), CGRect(x: 4, y: 100, width: 20, height: 100)]

    /// The HDR export of `p` next to its SDR one put into an HDR export as a plain clip (the same picture, in HLG's
    /// numbers): the same within `off` of 255 in every spot.
    private func same(_ p: Project, _ name: String, off: Double, spots: [CGRect] = HDRLookTests.spots) async throws {
        let shown = try await frame(p, hdr: false)
        let w = Int(Self.size.width), h = Int(Self.size.height)
        var bytes = shown.map { UInt8(min(max($0.rounded(), 0), 255)) }
        let cg = try bytes.withUnsafeMutableBytes {
            try XCTUnwrap(CGContext(data: $0.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                    space: StillVideo.space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage())
        }
        let shot = try await StillVideo.make(from: cg).lastPathComponent
        defer { try? FileManager.default.removeItem(at: Paths.mediaURL(shot)) }
        var plain = Project(name: "shown")
        var clip = Clip(mediaFile: shot, sourceDuration: 60)
        clip.outPoint = 2
        clip.aspect = 9.0 / 16
        plain.clips = [clip]
        let want = try await frame(plain, hdr: true), got = try await frame(p, hdr: true)
        for (i, r) in spots.enumerated() {
            for (a, b) in zip(mean(want, r), mean(got, r)) { XCTAssertEqual(a, b, accuracy: off, "\(name), spot \(i)") }
        }
    }

    /// Chroma Key kept only 75 % of the clip, a crop's shape and a soft edge too.
    func testKeyAndCropsKeepTheWholeClip() async throws {
        let b = try await base
        defer { try? FileManager.default.removeItem(at: Paths.mediaURL(b.clips[0].mediaFile)) }
        var p = b
        p.clips[0].key = ChromaKey()
        try await same(p, "Chroma Key", off: 3)
        func crop(_ n: String, _ f: (inout CropRect) -> Void) async throws {
            var c = CropRect()
            f(&c)
            var p = b
            p.clips[0].crop = c
            try await same(p, n, off: 3)
        }
        try await crop("soft crop") { $0.left = 0.05; $0.right = 0.05; $0.softness = 0.1 }
        try await crop("round crop") { $0.left = 0.05; $0.right = 0.05; $0.radius = 0.1 }
        try await crop("ellipse crop") { $0.kind = .ellipse }
        try await crop("curve crop") {
            $0.kind = .curve
            $0.points = [CropPoint(x: 0, y: 0), CropPoint(x: 1, y: 0), CropPoint(x: 1, y: 1), CropPoint(x: 0, y: 1)]
        }
    }

    /// Log footage with a LOG filter and Adjust in the light of the scene (iOS 1.6): greys and skin the same, strong
    /// colors close (Rec. 709's and HLG's conversions differ there, with the filter alone too).
    func testLogFootage() async throws {
        let movies = LogMovieTests()
        for (kind, log, filter) in LogMovieTests.logs {
            let file = try await movies.movie(kind)
            defer { try? FileManager.default.removeItem(at: Paths.mediaURL(file)) }
            var p = Project(name: "log")
            var clip = Clip(mediaFile: file, sourceDuration: 1)
            clip.aspect = 2
            clip.log = log
            clip.filter = LookFilter(id: filter)
            // the picture is 180 x 90 in the middle, the patches in its upper half
            func spots(_ which: [Int]) -> [CGRect] {
                which.map { CGRect(x: Double($0) * 22.5 + 7, y: 124, width: 8, height: 26) }
            }
            p.clips = [clip]
            func check(_ what: String) async throws {
                try await same(p, "\(kind) with \(what)", off: 4, spots: spots([0, 1, 2, 3, 7]))
                try await same(p, "\(kind) with \(what), colors", off: 13, spots: spots([4, 5, 6]))
            }
            try await check(filter)
            p.clips[0].effects = LogMovieTests.look
            try await check("\(filter) and Adjust")
            p.clips[0].filter = nil
            try await check("Adjust")
        }
    }

    /// VHS was a quarter darker (its scanlines), on a clip and on a layer.
    func testVHSIsAsBrightAsInThePreview() async throws {
        let b = try await base
        let file = b.clips[0].mediaFile
        defer { try? FileManager.default.removeItem(at: Paths.mediaURL(file)) }
        var p = b
        p.clips[0].fxs = [ClipFX.factory(.vhs)]
        try await same(p, "VHS", off: 11)
        var o = Overlay(kind: .video(file: file, sourceDuration: 60, inPoint: 0), start: 0, duration: 2)
        o.aspect = 9.0 / 16
        o.transform.scale = 1 / 0.7
        o.fxs = [ClipFX.factory(.vhs)]
        p = b
        p.overlays = [o]
        try await same(p, "VHS on a layer", off: 11)
    }

    /// Paper Texture (iOS 1.5.2 45): multiplied in HLG's numbers its flaws would come out much darker.
    func testPaperIsAsStrongAsInThePreview() async throws {
        let b = try await base
        let file = b.clips[0].mediaFile
        defer { try? FileManager.default.removeItem(at: Paths.mediaURL(file)) }
        let fx = [ClipFX(kind: .paper, paper: PaperFX(kind: .dirty, amount: 1))]
        var p = b
        p.clips[0].fxs = fx
        try await same(p, "Paper Texture", off: 3)
        var o = Overlay(kind: .video(file: file, sourceDuration: 60, inPoint: 0), start: 0, duration: 2)
        o.aspect = 9.0 / 16
        o.fxs = fx
        p = b
        p.overlays = [o]
        try await same(p, "Paper Texture on a layer", off: 3)
        o = Overlay(kind: .adjustment, start: 0, duration: 2)
        o.fxs = fx
        p.overlays = [o]
        try await same(p, "Paper Texture on an adjustment layer", off: 3)
    }

    /// Fisheye (iOS 1.6 12): the dark edge of its circle is as dark as in the preview.
    func testFisheyeIsAsDarkAsInThePreview() async throws {
        let b = try await base
        let file = b.clips[0].mediaFile
        defer { try? FileManager.default.removeItem(at: Paths.mediaURL(file)) }
        let fx = [ClipFX(kind: .fisheye, fisheye: FisheyeFX(amount: 0.5, size: 1, softness: 0, shade: 1, fringe: 0))]
        var p = b
        p.clips[0].fxs = fx
        try await same(p, "Fisheye", off: 5)
        var o = Overlay(kind: .adjustment, start: 0, duration: 2)
        o.fxs = fx
        p = b
        p.overlays = [o]
        try await same(p, "Fisheye on an adjustment layer", off: 5)
    }

    /// An adjustment layer with an area leaked a quarter of its change outside it (inverted) or missed it inside.
    /// Invert Color made white gray instead of black.
    func testAreasAndInvert() async throws {
        let b = try await base
        defer { try? FileManager.default.removeItem(at: Paths.mediaURL(b.clips[0].mediaFile)) }
        for (n, a) in [("area", AdjustArea()), ("inverted area", AdjustArea(invert: true))] {
            var p = b
            var o = Overlay(kind: .adjustment, start: 0, duration: 2)
            o.effects.saturation = -1
            o.area = a
            p.overlays = [o]
            try await same(p, n, off: 7)
        }
        var p = b
        p.clips[0].fxs = [ClipFX.factory(.invertColor)]
        try await same(p, "Invert Color", off: 5, spots: Array(Self.spots[0...2]))
    }

    /// Stop Motion and Slow Shutter on an adjustment layer hold the frame in HLG: the whole export under the layer
    /// was a third darker (audit 1.5.2).
    func testHeldFramesAreAsBrightAsInThePreview() async throws {
        let b = try await base
        defer { try? FileManager.default.removeItem(at: Paths.mediaURL(b.clips[0].mediaFile)) }
        for kind in [FXKind.stopMotion, .slowShutter] {
            var p = b
            p.clips[0].effects.contrast = 0.4
            var o = Overlay(kind: .adjustment, start: 0, duration: 2)
            o.fxs = [ClipFX.factory(kind)]
            var plain = p
            plain.overlays = []
            p.overlays = [o]
            let want = try await frame(plain, hdr: true), got = try await frame(p, hdr: true)
            for (i, r) in Self.spots.enumerated() {
                for (a, b) in zip(mean(want, r), mean(got, r)) { XCTAssertEqual(a, b, accuracy: 3, "\(kind), spot \(i)") }
            }
        }
    }

    /// Every mask made in the app is the same amount in an SDR and an HDR export, the soft edges too.
    func testMasksAreTheSameAmounts() throws {
        let side = 200.0, size = CGSize(width: side, height: side), full = CGRect(origin: .zero, size: size)
        func amounts(_ m: CIImage, _ space: CGColorSpace?) -> [Float] {
            var px = [Float](repeating: 0, count: Int(side) * 4)
            CIContext(options: [.workingColorSpace: space.map { $0 as Any } ?? NSNull(), .workingFormat: CIFormat.RGBAh])
                .render(m.composited(over: CIImage(color: .black).cropped(to: full)), toBitmap: &px, rowBytes: Int(side) * 16,
                        bounds: CGRect(x: 0, y: 100, width: side, height: 1), format: .RGBAf, colorSpace: space)
            return stride(from: 0, to: px.count, by: 4).map { px[$0] }
        }
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_OneComponent8, [kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]] as CFDictionary, &pb)
        let buf = try XCTUnwrap(pb)
        CVPixelBufferLockBaseAddress(buf, [])
        let row = CVPixelBufferGetBytesPerRow(buf)
        let bytes = try XCTUnwrap(CVPixelBufferGetBaseAddress(buf)).assumingMemoryBound(to: UInt8.self)
        for y in 0..<64 { for x in 0..<64 { bytes[y * row + x] = UInt8(x * 255 / 63) } }
        CVPixelBufferUnlockBaseAddress(buf, [])
        var soft = CropRect()
        soft.kind = .ellipse
        soft.feather = 0.5
        var curve = CropRect()
        curve.kind = .curve
        curve.points = [CropPoint(x: 0.2, y: 0.2), CropPoint(x: 0.8, y: 0.2), CropPoint(x: 0.8, y: 0.8), CropPoint(x: 0.2, y: 0.8)]
        curve.feather = 0.5
        curve.invert = true
        var ellipse = AdjustArea()
        ellipse.shape = .ellipse
        ellipse.feather = 0.5
        ellipse.invert = true
        var small = ClipTransform()
        small.scale = 0.4
        let masks: [(String, CIImage)] = [
            ("cut-out", SubjectMasker.fitted(buf, frame: full)),
            ("ellipse crop", try XCTUnwrap(CropShapeMask.mask(soft, size))),
            ("curve crop", try XCTUnwrap(CropShapeMask.mask(curve, size))),
            ("Censor area", FXRenderer.shape(CGRect(x: 50, y: 50, width: 100, height: 100), ellipse: false, soft: 20)),
            ("adjustment area", OverlayRenderer.drawnMask(ellipse, small, size: size)),
        ]
        for (n, m) in masks {
            let sdr = amounts(m, FrameCompositor.videoSpace), hdr = amounts(m, FrameCompositor.hlgSpace)
            XCTAssertGreaterThan(sdr.max() ?? 0, 0.95, n)
            for x in 0..<Int(side) { XCTAssertEqual(sdr[x], hdr[x], accuracy: 0.05, "\(n) at \(x)") }
        }
    }

    /// The VCR's screen text is as white against the picture as in the preview (it glared, far over white).
    func testVHSTextIsWhite() {
        let size = CGSize(width: 416, height: 739), full = CGRect(origin: .zero, size: size)
        // (the tape picture is in the sRGB curve, taken off again at the end: `VHSRenderer.render`)
        let img = VHSRenderer.osd(VHSFX(), at: 0.5, work: full, u: 1).tapeInk.applyingFilter("CISRGBToneCurveToLinear")
        func brightest(_ space: CGColorSpace) -> Float {
            var px = [Float](repeating: 0, count: 416 * 739 * 4)
            CIContext(options: [.workingColorSpace: space, .workingFormat: CIFormat.RGBAh])
                .render(img, toBitmap: &px, rowBytes: 416 * 16, bounds: full, format: .RGBAf, colorSpace: space)
            return stride(from: 1, to: px.count, by: 4).map { px[$0] }.max() ?? 0
        }
        XCTAssertEqual(brightest(FrameCompositor.videoSpace), 0.93, accuracy: 0.03)
        // (white in HLG is 0.75, this a touch under it)
        XCTAssertEqual(brightest(FrameCompositor.hlgSpace), 0.72, accuracy: 0.03)
    }
}
