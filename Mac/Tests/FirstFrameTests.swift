import AVFoundation
import VideoToolbox
import XCTest
@testable import Bombocut

/// Footage in other colors than the video (an iPhone's HDR in an ordinary export, ordinary footage in an HDR one) looks
/// the same in its first frame as in all others (`FirstFrames`).
@MainActor
final class FirstFrameTests: XCTestCase {
    enum Kind { case hlg, pq, sdr }

    /// A second of one even gray.
    static func gray(_ kind: Kind, codec: AVVideoCodecType = .hevc, w: Int = 180, h: Int = 320) async throws -> String {
        let name = "gray-\(UUID().uuidString).mov"
        Paths.ensure()
        let p: CFString = kind == .sdr ? kCVImageBufferColorPrimaries_ITU_R_709_2 : kCVImageBufferColorPrimaries_ITU_R_2020
        let m: CFString = kind == .sdr ? kCVImageBufferYCbCrMatrix_ITU_R_709_2 : kCVImageBufferYCbCrMatrix_ITU_R_2020
        let t: CFString = switch kind {
        case .hlg: kCVImageBufferTransferFunction_ITU_R_2100_HLG
        case .pq: kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ
        case .sdr: kCVImageBufferTransferFunction_ITU_R_709_2
        }
        let fmt = kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
        var set: [String: Any] = [AVVideoCodecKey: codec, AVVideoWidthKey: w, AVVideoHeightKey: h,
                                  AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: p as String, AVVideoTransferFunctionKey: t as String, AVVideoYCbCrMatrixKey: m as String]]
        if codec == .hevc { set[AVVideoCompressionPropertiesKey] = [AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main10_AutoLevel as String] }
        let writer = try AVAssetWriter(outputURL: Paths.mediaURL(name), fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: set)
        let into = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: fmt, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
        writer.add(input)
        guard writer.startWriting() else { throw XCTSkip("no encoder for this here") }
        writer.startSession(atSourceTime: .zero)
        for k in 0..<30 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            var made: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, try XCTUnwrap(into.pixelBufferPool), &made)
            let pb = try XCTUnwrap(made)
            for (key, v) in [(kCVImageBufferColorPrimariesKey, p), (kCVImageBufferTransferFunctionKey, t), (kCVImageBufferYCbCrMatrixKey, m)] { CVBufferSetAttachment(pb, key, v, .shouldPropagate) }
            CVPixelBufferLockBaseAddress(pb, [])
            for plane in 0..<2 {
                let base = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(pb, plane)), row = CVPixelBufferGetBytesPerRowOfPlane(pb, plane)
                for y in 0..<CVPixelBufferGetHeightOfPlane(pb, plane) {
                    let line = (base + y * row).assumingMemoryBound(to: UInt16.self)
                    for x in 0..<w { line[x] = UInt16(plane == 0 ? 600 : 512) << 6 }
                }
            }
            CVPixelBufferUnlockBaseAddress(pb, [])
            XCTAssertTrue(into.append(pb, withPresentationTime: CMTime(value: CMTimeValue(k), timescale: 30)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw XCTSkip("no encoder for this here") }
        return name
    }

    private static func clip(_ file: String, _ a: Double = 0, _ b: Double = 0.2) -> Clip {
        var c = Clip(mediaFile: file, sourceDuration: 1)
        (c.inPoint, c.outPoint, c.aspect, c.fill) = (a, b, 9.0 / 16, true)
        return c
    }

    /// The middle of every frame, 0 to 1.
    private func middles(_ p: Project, hdr: Bool, fps: Double = 30) async throws -> [Double] {
        TestRender.share(p)
        let b = try await CompositionBuilder.build(project: p, renderSize: CGSize(width: 180, height: 320), fps: fps, light: hdr, hdr: hdr)
        let half = kCVPixelFormatType_64RGBAHalf
        let out = AVAssetReaderVideoCompositionOutput(videoTracks: try await b.composition.loadTracks(withMediaType: .video),
                                                      videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: hdr ? half : kCVPixelFormatType_32BGRA])
        out.videoComposition = b.videoComposition
        let r = try AVAssetReader(asset: b.composition)
        r.add(out)
        XCTAssertTrue(r.startReading())
        var all: [Double] = []
        while let pb = out.copyNextSampleBuffer().flatMap(CMSampleBufferGetImageBuffer) {
            CVPixelBufferLockBaseAddress(pb, .readOnly)
            let at = try XCTUnwrap(CVPixelBufferGetBaseAddress(pb)) + 160 * CVPixelBufferGetBytesPerRow(pb)
            all.append(hdr ? Double(at.assumingMemoryBound(to: Float16.self)[90 * 4 + 1]) : Double(at.assumingMemoryBound(to: UInt8.self)[90 * 4 + 1]) / 255)
            CVPixelBufferUnlockBaseAddress(pb, .readOnly)
        }
        return all
    }
    private func even(_ v: [Double], _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertGreaterThan(v.count, 5, what, file: file, line: line)
        XCTAssertLessThan((v.max() ?? 1) - (v.min() ?? 0), 0.006, "\(what): \(v.map { ($0 * 1000).rounded() / 1000 })", file: file, line: line)
    }

    func testEveryFrameOfAClipIsTheSame() async throws {
        for (kind, hdr) in [(Kind.hlg, false), (.pq, false), (.sdr, false), (.hlg, true), (.pq, true), (.sdr, true)] {
            var p = Project(name: "first")
            p.clips = [Self.clip(try await Self.gray(kind))]
            even(try await middles(p, hdr: hdr), "\(kind), hdr \(hdr)")
            even(try await middles(p, hdr: hdr, fps: 60), "\(kind), hdr \(hdr), each frame twice")
        }
    }

    /// Different files on one track, transitions with two of them, a clip and a layer over it, held frames.
    func testMixedFootage() async throws {
        let a = try await Self.gray(.hlg), b = try await Self.gray(.hlg, w: 360, h: 640), c = try await Self.gray(.hlg, codec: .proRes422), d = try await Self.gray(.sdr)
        var p = Project(name: "mixed")
        p.clips = [Self.clip(a), Self.clip(b), Self.clip(a, 0.4, 0.6), Self.clip(c), Self.clip(b, 0.2, 0.4)]
        even(try await middles(p, hdr: false), "HDR files of two sizes")
        for k in 1..<5 { p.clips[k].inPoint = 0.4; p.clips[k].outPoint = 0.8; p.clips[k].cut = CutTransition(kind: .fade, duration: 0.1) }
        even(try await middles(p, hdr: false), "fades")
        p.clips = [Self.clip(d, 0, 1)]
        p.clips[0].fxs = [.factory(.stopMotion)]
        even(try await middles(p, hdr: true), "held frames in HDR")
        // ordinary footage between HDR: each has its own gray, all through
        p.clips = [Self.clip(a), Self.clip(d), Self.clip(a, 0.4, 0.6), Self.clip(d, 0.4, 0.6)]
        for hdr in [false, true] {
            let v = try await middles(p, hdr: hdr), n = v.count / 4
            XCTAssertEqual(n, 6)
            for k in 0..<4 { XCTAssertLessThan((v[(k * n)..<((k + 1) * n)].max() ?? 1) - (v[(k * n)..<((k + 1) * n)].min() ?? 0), 0.006, "part \(k), hdr \(hdr): \(v)") }
            XCTAssertEqual(v[1], v[2 * n + 1], accuracy: 0.004)
        }
        // ordinary footage of another size and an empty place between them change nothing on what comes after
        let wide = try await Self.gray(.sdr, w: 360, h: 640)
        p.clips = [Self.clip(a), Self.clip(wide), Self.clip(a, 0.4, 0.6), .gap(0.2), Self.clip(a, 0.6, 0.8)]
        let w = try await middles(p, hdr: false)
        for k in [0, 2, 4] { even(Array(w[(k * 6)..<((k + 1) * 6)]), "HDR part \(k) between others") }
        p.clips = [Self.clip(wide), Self.clip(a), Self.clip(wide, 0.4, 0.6), .gap(0.2), Self.clip(wide, 0.6, 0.8)]
        let x = try await middles(p, hdr: true)
        for k in [0, 2, 4] { even(Array(x[(k * 6)..<((k + 1) * 6)]), "ordinary part \(k) in an HDR export") }
        // on a higher track, a whole clip and a layer
        var up = Self.clip(a, 0, 0.3)
        up.transform.scale = 1
        p.clips = [Self.clip(d, 0, 1)]
        p.overlays = [Overlay.of(up, at: 0, canvas: p.canvas.aspect), Overlay.of(up, at: 0.3, canvas: p.canvas.aspect), Overlay.of(up, at: 0.6, canvas: p.canvas.aspect)]
        let v = try await middles(p, hdr: false)
        even(Array(v.prefix(26)), "clips on a higher track")
    }

    /// Single pictures (a poster, the paused picture, what Claude looks at).
    func testPicturesOneByOne() async throws {
        var p = Project(name: "pictures")
        p.clips = [Self.clip(try await Self.gray(.hlg), 0, 1)]
        let want = try await middles(p, hdr: false)[3]
        let b = try await CompositionBuilder.build(project: p, renderSize: CGSize(width: 180, height: 320), fps: 30)
        let g = AVAssetImageGenerator(asset: b.composition)
        g.videoComposition = b.stills
        (g.requestedTimeToleranceBefore, g.requestedTimeToleranceAfter) = (.zero, .zero)
        for t in [0, 0.3, 0.7, 0.7, 0.2] {
            let i = try await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image
            var px = [UInt8](repeating: 0, count: 180 * 320 * 4)
            let c = try XCTUnwrap(CGContext(data: &px, width: 180, height: 320, bitsPerComponent: 8, bytesPerRow: 720, space: XCTUnwrap(i.colorSpace), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            c.draw(i, in: CGRect(x: 0, y: 0, width: 180, height: 320))
            XCTAssertEqual(Double(px[(160 * 180 + 90) * 4 + 1]) / 255, want, accuracy: 0.008, "at \(t)")
        }
    }

    /// A freeze frame has the colors of its video.
    func testFreezeFrame() async throws {
        var p = Project(name: "freeze")
        let f = try await Self.gray(.hlg)
        p.clips = [Self.clip(f, 0, 1)]
        let want = try await middles(p, hdr: false)[3]
        let still = try await StillVideo.make(from: try await StillVideo.frame(of: Paths.mediaURL(f), at: 0.5)).lastPathComponent
        p.clips = [Self.clip(still, 0, 1)]
        let got = try await middles(p, hdr: false)[2]
        XCTAssertEqual(got, want, accuracy: 0.012)
    }
}
