import AVFoundation
import XCTest
@testable import Bombocut

/// A user (2026-12-15, iPhone 15 Pro Max) saw a 3 s Full HD clip with only Adjust > HSL on (saturation down on every
/// band but yellow) play at 3 fps and take 18 minutes to export. These render a Full HD clip through the real
/// composition and `FrameCompositor`, with and without that HSL, and time the frames. CI makes `test-hd.mp4`
/// (1080 x 1920, SDR) and `test-hlg.mov` (1080 x 1920, HEVC 10 bit HLG like iPhone HDR video).
final class HSLSpeedTests: XCTestCase {
    private func media(_ name: String) throws -> String {
        guard let dir = ProcessInfo.processInfo.environment["BOMBOCUT_TEST_MEDIA"] else {
            throw XCTSkip("No test media (BOMBOCUT_TEST_MEDIA)")
        }
        let from = URL(fileURLWithPath: dir).appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: from.path) else { throw XCTSkip("No \(name)") }
        Paths.ensure()
        try FileManager.default.createDirectory(at: Paths.media, withIntermediateDirectories: true)
        let to = Paths.mediaURL(name)
        try? FileManager.default.removeItem(at: to)
        try FileManager.default.copyItem(at: from, to: to)
        return name
    }

    /// The color isolation look from the report: every band but yellow without color.
    static var isolation: Effects {
        var e = Effects()
        e.hslSat = HSLBand.allCases.map { $0 == .yellow ? 0 : -1 }
        return e
    }

    /// Milliseconds per frame for the whole clip, rendered like the export does.
    private func msPerFrame(_ name: String, _ effects: Effects, hdr: Bool, preview: Bool = false) async throws -> (ms: Double, frames: Int) {
        var p = Project(name: "hsl speed")
        var clip = Clip(mediaFile: name, sourceDuration: 2)
        clip.effects = effects
        p.clips = [clip]
        let built = try await CompositionBuilder.build(project: p, renderSize: CGSize(width: 1080, height: 1920), fps: 30,
                                                       preview: preview, hdr: hdr)
        let tracks = try await built.composition.loadTracks(withMediaType: .video)
        let settings: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: hdr
            ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        let out = AVAssetReaderVideoCompositionOutput(videoTracks: tracks, videoSettings: settings)
        out.videoComposition = built.videoComposition
        out.alwaysCopiesSampleData = false
        let reader = try AVAssetReader(asset: built.composition)
        reader.add(out)
        XCTAssertTrue(reader.startReading(), "\(String(describing: reader.error))")
        // the first frame warms up (kernels are compiled once)
        _ = out.copyNextSampleBuffer()
        let t0 = Date()
        var n = 0
        while out.copyNextSampleBuffer() != nil { n += 1 }
        let ms = Date().timeIntervalSince(t0) * 1000 / Double(max(n, 1))
        XCTAssertNil(reader.error)
        return (ms, n)
    }

    /// The same, measured again (twice at most) when it is over the limit: another job on the test machine can make one
    /// run several times slower, something really slow is slow every time.
    private func msPerFrame(_ name: String, _ effects: Effects, under limit: Double, hdr: Bool, preview: Bool) async throws -> (ms: Double, frames: Int) {
        var best = try await msPerFrame(name, effects, hdr: hdr, preview: preview)
        for _ in 0..<2 where best.ms >= limit {
            let again = try await msPerFrame(name, effects, hdr: hdr, preview: preview)
            if again.ms < best.ms { best = again }
        }
        return best
    }

    private func compare(_ name: String, hdr: Bool, preview: Bool = false) async throws {
        let file = try media(name)
        let plain = try await msPerFrame(file, Effects(), hdr: hdr, preview: preview)
        var exposure = Effects()
        exposure.exposure = 0.2
        let exp = try await msPerFrame(file, exposure, hdr: hdr, preview: preview)
        let limit: Double = max(exp.ms * 3, exp.ms + 20)
        let hsl = try await msPerFrame(file, Self.isolation, under: limit, hdr: hdr, preview: preview)
        // the color wheels alone, and as the third step after curves and HSL
        var wheels = Effects()
        wheels[.shadows] = WheelPoint(x: -0.5, y: -0.3, light: 0.2)
        wheels[.highlights] = WheelPoint(x: 0.4, y: 0.3, light: -0.2)
        let turned = try await msPerFrame(file, wheels, under: limit, hdr: hdr, preview: preview)
        wheels.hslSat = Self.isolation.hslSat
        wheels.curve = [0, 0.05, 0.5, 0.55, 1, 0.95]
        let all = try await msPerFrame(file, wheels, under: limit, hdr: hdr, preview: preview)
        let line = String(format: "%@ hdr=%d preview=%d: plain %.1f ms, exposure %.1f ms, HSL %.1f ms, wheels %.1f ms, all three %.1f ms per frame (%d frames)",
                          name, hdr ? 1 : 0, preview ? 1 : 0, plain.ms, exp.ms, hsl.ms, turned.ms, all.ms, hsl.frames)
        print("::notice title=HSL speed::\(line)")
        // the test log is not shown by CI: the numbers go next to the test media, the workflow prints them
        if let dir = ProcessInfo.processInfo.environment["BOMBOCUT_TEST_MEDIA"],
           let h = FileHandle(forWritingAtPath: dir + "/hsl-speed.txt") ?? {
               FileManager.default.createFile(atPath: dir + "/hsl-speed.txt", contents: nil)
               return FileHandle(forWritingAtPath: dir + "/hsl-speed.txt")
           }() {
            h.seekToEndOfFile()
            h.write(Data((line + "\n").utf8))
            try? h.close()
        }
        XCTAssertGreaterThan(hsl.frames, 20)
        // HSL is one lookup table on the GPU: it must not cost much more than a plain exposure change
        XCTAssertLessThan(hsl.ms, limit, line)
        XCTAssertLessThan(turned.ms, limit, line)
        XCTAssertLessThan(all.ms, limit, line)
    }

    func testHSLIsCheapOnSDRFullHD() async throws {
        try await compare("test-hd.mp4", hdr: false)
    }

    func testHSLIsCheapOnHLGFullHD() async throws {
        try await compare("test-hlg.mov", hdr: false)
    }

    func testHSLIsCheapOnHLGFullHDKeptHDR() async throws {
        try await compare("test-hlg.mov", hdr: true)
    }

    func testHSLIsCheapInPreview() async throws {
        try await compare("test-hlg.mov", hdr: false, preview: true)
    }
}
