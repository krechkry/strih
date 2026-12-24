import AVFoundation
import CoreImage
#if canImport(UIKit)
import UIKit
#endif
import VideoToolbox
import XCTest
@testable import Bombocut

/// Log footage through the whole app, from the file to the finished frame: 10 bits all the way, the same colors in the
/// preview, the export, a layer, a Stack, a freeze frame and the filter tiles. The movies are made here: Apple Log with
/// its own tag as an iPhone writes it, S-Log3 without color tags like Sony's.
final class LogMovieTests: XCTestCase {
    enum Kind { case apple, sony, plain }

    private static let W = 640, H = 320
    /// Red, green, blue as the log recorded them, side by side in the upper half of the picture.
    static let patches: [SIMD3<Double>] = [
        [0.15, 0.15, 0.15], [0.41, 0.41, 0.41], [0.60, 0.60, 0.60], [0.92, 0.92, 0.92],
        [0.62, 0.40, 0.36], [0.40, 0.60, 0.38], [0.36, 0.42, 0.62], [0.55, 0.47, 0.42],
    ]
    private var made: [String] = []

    override func tearDown() {
        for n in made {
            for u in [Paths.mediaURL(n), Proxies.url(n), Proxies.deepURL(n)] { try? FileManager.default.removeItem(at: u) }
        }
        made = []
    }

    /// One second. Above the patches, below a grey ramp from 0.40 to 0.44: ten steps of 8 bits, forty of 10.
    func movie(_ kind: Kind, codec: AVVideoCodecType = .hevc, bits: Int = 10, scale: Int = 1) async throws -> String {
        Paths.ensure()
        let name = "log-\(UUID().uuidString).mov"
        made.append(name)
        let w = Self.W * scale, h = Self.H * scale
        let wide = kind == .apple
        var colors: [String: Any] = wide
            ? [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020,
               "LogTransferFunction": "com.apple.rec2020.apple-log"]   // AVVideoLogTransferFunctionKey (iOS 27)
            : [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]
        if !wide { colors[AVVideoTransferFunctionKey] = AVVideoTransferFunction_ITU_R_709_2 }
        var settings: [String: Any] = [AVVideoCodecKey: codec, AVVideoWidthKey: w, AVVideoHeightKey: h, AVVideoColorPropertiesKey: colors]
        if codec == .hevc {
            settings[AVVideoCompressionPropertiesKey] = [
                AVVideoProfileLevelKey: (bits > 8 ? kVTProfileLevel_HEVC_Main10_AutoLevel : kVTProfileLevel_HEVC_Main_AutoLevel) as String,
                AVVideoAverageBitRateKey: 30_000_000 * scale]
        }
        let writer = try AVAssetWriter(outputURL: Paths.mediaURL(name), fileType: .mov)
        guard writer.canApply(outputSettings: settings, forMediaType: .video) else { throw XCTSkip("No encoder for this here") }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        let into = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
            kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
        writer.add(input)
        guard writer.startWriting() else { throw XCTSkip("No encoder for this here") }
        writer.startSession(atSourceTime: .zero)
        for k in 0..<30 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, try XCTUnwrap(into.pixelBufferPool), &buffer)
            let pb = try XCTUnwrap(buffer)
            Self.tag(pb, wide)
            Self.paint(pb, wide)
            XCTAssertTrue(into.append(pb, withPresentationTime: CMTime(value: CMTimeValue(k), timescale: 30)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw XCTSkip("No encoder for this here") }
        if wide {
            let tagged = await LogFootage.isAppleLog(Paths.mediaURL(name))
            if !tagged { throw XCTSkip("This system can't write the Apple Log tag") }
        }
        return name
    }

    private static func tag(_ pb: CVPixelBuffer, _ wide: Bool) {
        func set(_ k: CFString, _ v: CFString) { CVBufferSetAttachment(pb, k, v, .shouldPropagate) }
        set(kCVImageBufferColorPrimariesKey, wide ? kCVImageBufferColorPrimaries_ITU_R_2020 : kCVImageBufferColorPrimaries_ITU_R_709_2)
        set(kCVImageBufferYCbCrMatrixKey, wide ? kCVImageBufferYCbCrMatrix_ITU_R_2020 : kCVImageBufferYCbCrMatrix_ITU_R_709_2)
        if wide { set(kCVImageBufferLogTransferFunctionKey, kCVImageBufferLogTransferFunction_AppleLog) }
        else { set(kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2) }
    }

    private static func color(_ x: Int, _ w: Int, top: Bool) -> SIMD3<Double> {
        top ? patches[x * patches.count / w] : SIMD3(repeating: 0.40 + 0.04 * Double(x) / Double(w))
    }

    private static func paint(_ pb: CVPixelBuffer, _ wide: Bool) {
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
        let kr: Double = wide ? 0.2627 : 0.2126, kb: Double = wide ? 0.0593 : 0.0722
        let y = CVPixelBufferGetBaseAddressOfPlane(pb, 0)!, yr = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
        let c = CVPixelBufferGetBaseAddressOfPlane(pb, 1)!, cr = CVPixelBufferGetBytesPerRowOfPlane(pb, 1)
        func line(_ top: Bool) -> (y: [UInt16], c: [UInt16]) {
            var ys = [UInt16](), cs = [UInt16]()
            for x in 0..<w {
                let p = color(x, w, top: top)
                let l: Double = kr * p.x + (1 - kr - kb) * p.y + kb * p.z
                ys.append(UInt16((64 + 876 * l).rounded()) << 6)
                guard x % 2 == 0 else { continue }
                let u: Double = (p.z - l) / (2 * (1 - kb)), v: Double = (p.x - l) / (2 * (1 - kr))
                cs.append(UInt16((512 + 896 * u).rounded()) << 6)
                cs.append(UInt16((512 + 896 * v).rounded()) << 6)
            }
            return (ys, cs)
        }
        let a = line(true), b = line(false)
        for j in 0..<h {
            _ = (j < h / 2 ? a.y : b.y).withUnsafeBytes { memcpy(y + j * yr, $0.baseAddress!, w * 2) }
        }
        for j in 0..<(h / 2) {
            _ = (j < h / 4 ? a.c : b.c).withUnsafeBytes { memcpy(c + j * cr, $0.baseAddress!, w * 2) }
        }
    }

    // MARK: Finished frames

    struct Frame {
        var compositor = ""
        var patches: [[Int]] = []   // red, green, blue of each patch
        var ramp: [Int] = []        // green
    }

    private func frame(_ p: Project, light: Bool = false, preview: Bool = false, at t: Double = 0.4) async throws -> Frame {
        LookStore.shared.update(p.clips)
        StackStore.shared.update(p)
        OverlayStore.shared.update(p)
        let size = CGSize(width: Self.W, height: Self.H)
        let built = try await CompositionBuilder.build(project: p, renderSize: size, fps: 30, preview: preview, light: light)
        let out = AVAssetReaderVideoCompositionOutput(videoTracks: try await built.composition.loadTracks(withMediaType: .video),
                                                      videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        out.videoComposition = built.videoComposition
        let reader = try AVAssetReader(asset: built.composition)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: t, preferredTimescale: 600), duration: CMTime(seconds: 0.2, preferredTimescale: 600))
        reader.add(out)
        XCTAssertTrue(reader.startReading(), "\(String(describing: reader.error))")
        let pb = try XCTUnwrap(out.copyNextSampleBuffer().flatMap(CMSampleBufferGetImageBuffer), "\(String(describing: reader.error))")
        defer { reader.cancelReading() }
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        var f = Frame()
        f.compositor = String(describing: built.videoComposition.customVideoCompositorClass!)
        let base = CVPixelBufferGetBaseAddress(pb)!, row = CVPixelBufferGetBytesPerRow(pb)
        let top = (base + Self.H / 4 * row).assumingMemoryBound(to: UInt8.self)
        let low = (base + Self.H * 3 / 4 * row).assumingMemoryBound(to: UInt8.self)
        for k in 0..<Self.patches.count {
            let x = (2 * k + 1) * Self.W / Self.patches.count / 2
            f.patches.append([Int(top[x * 4 + 2]), Int(top[x * 4 + 1]), Int(top[x * 4])])
        }
        f.ramp = (8..<(Self.W - 8)).map { Int(low[$0 * 4 + 1]) }
        return f
    }

    /// The numbers of the patches in an image, whatever color space it says it has.
    private static func patches(of cg: CGImage) -> [[Int]] {
        let w = cg.width, h = cg.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let c = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cg.colorSpace!,
                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return (0..<patches.count).map { k in
            let i = (h / 4 * w + (2 * k + 1) * w / patches.count / 2) * 4
            return [Int(px[i]), Int(px[i + 1]), Int(px[i + 2])]
        }
    }

    private func project(_ name: String, _ log: LogCurve?, _ e: Effects = Effects(), _ filter: String? = nil) -> Project {
        var p = Project(name: "log")
        var c = Clip(mediaFile: name, sourceDuration: 1)
        c.aspect = 2
        c.log = log
        c.effects = e
        c.filter = filter.map { LookFilter(id: $0) }
        p.clips = [c]
        p.canvas.ratioW = 2; p.canvas.ratioH = 1
        return p
    }

    private func off(_ a: Frame, _ b: Frame) -> Int {
        zip(a.patches.flatMap { $0 }, b.patches.flatMap { $0 }).map { abs($0 - $1) }.max() ?? 0
    }

    /// What the numbers of the patches should be: `LogMath`, then the filter, in floating point.
    private func wanted(_ e: Effects, _ filter: String?, _ log: LogCurve) -> [[Int]] {
        let img = LogGradeTests.image(Self.patches)
        let v = LogGradeTests.numbers(LogGrade.apply(img, e, filter.map { LookFilter(id: $0) }, log: log), Self.patches.count)
        return v.map { p in (0..<3).map { Int((min(max(p[$0], 0), 1) * 255).rounded()) } }
    }

    static var look: Effects {
        var e = Effects()
        e.exposure = -0.5; e.temperature = 0.2; e.contrast = 0.2; e.highlights = -0.3; e.shadows = 0.3; e.saturation = 0.2
        return e
    }

    static let logs: [(Kind, LogCurve, String)] = [(.apple, .appleLog, "logNeutral"), (.sony, .sLog3, "sLog3Neutral")]

    /// From the file to the frame: the numbers `LogMath` and the LUT give, in the export and in the preview.
    func testTheWholeWay() async throws {
        for (kind, log, filter) in Self.logs {
            let name = try await movie(kind)
            for (e, f) in [(Effects(), nil), (Effects(), filter), (Self.look, nil), (Self.look, filter)] as [(Effects, String?)] {
                let p = project(name, log, e, f)
                let want = wanted(e, f, log)
                for preview in [false, true] {
                    let got = try await frame(p, preview: preview)
                    XCTAssertTrue(got.compositor.contains("DeepFrameCompositor"), got.compositor)
                    let off = zip(got.patches.flatMap { $0 }, want.flatMap { $0 }).map { abs($0 - $1) }.max()!
                    XCTAssertLessThanOrEqual(off, 3, "\(kind) \(f ?? "no filter") preview \(preview): \(got.patches) wanted \(want)")
                }
            }
        }
    }

    /// Two stops up, the ramp has more steps than 8 bits hold: read in full precision, from HEVC and from ProRes.
    func testFullPrecision() async throws {
        for (kind, codec) in [(Kind.apple, AVVideoCodecType.hevc), (.apple, .proRes422HQ), (.sony, .hevc)] {
            let name: String
            do { name = try await movie(kind, codec: codec) } catch is XCTSkip { continue }
            let log: LogCurve = kind == .apple ? .appleLog : .sLog3
            var e = Effects(); e.contrast = 1
            let p = project(name, log, e, kind == .apple ? "logNeutral" : "sLog3Neutral")
            let deep = try await frame(p), eight = try await frame(p, light: true)
            XCTAssertTrue(deep.compositor.contains("DeepFrameCompositor"), "\(kind) \(codec.rawValue) \(deep.compositor)")
            XCTAssertFalse(eight.compositor.contains("DeepFrameCompositor"))
            let a = Set(deep.ramp).count, b = Set(eight.ramp).count
            fputs("OUT steps \(kind) \(codec.rawValue): full \(a), 8 bits \(b)\n", stderr)
            XCTAssertGreaterThan(a, b + 5)
            XCTAssertLessThanOrEqual(off(deep, eight), 5, "\(deep.patches) \(eight.patches)")
        }
    }

    /// The preview's copy of a big Apple Log clip: 10 bits, small, and the very numbers of the original.
    func testTheCopyHasTheSameNumbers() async throws {
        for (kind, log, filter) in Self.logs {
            let name = try await movie(kind, scale: 4)
            let result = await Proxies.make(name)
            XCTAssertEqual(result, .made)
            XCTAssertEqual(Proxies.ready(name), Proxies.deepURL(name))
            let track = try await AVURLAsset(url: Proxies.deepURL(name)).loadTracks(withMediaType: .video)[0]
            let (formats, size) = try await track.load(.formatDescriptions, .naturalSize)
            XCTAssertTrue(CameraVideo(formats[0]).deep)
            XCTAssertLessThanOrEqual(size.width, 1920)
            for f in [nil, filter] {
                let p = project(name, log, Self.look, f)
                let export = try await frame(p), preview = try await frame(p, preview: true)
                XCTAssertTrue(preview.compositor.contains("DeepFrameCompositor"), preview.compositor)
                XCTAssertLessThanOrEqual(off(export, preview), 2, "\(kind) \(export.patches) \(preview.patches)")
                let a = Set(export.ramp).count, b = Set(preview.ramp).count
                fputs("OUT copy \(kind) \(f ?? "none"): off \(off(export, preview)), steps \(a) and \(b)\n", stderr)
                XCTAssertGreaterThanOrEqual(b, a - 2)
            }
        }
    }

    /// An 8-bit copy from an older version is made again once and plays until then; an ordinary clip's copy stays.
    func testOldCopiesAreMadeAgain() async throws {
        let name = try await movie(.apple, scale: 4), old = try await movie(.plain, bits: 8, scale: 4)
        try FileManager.default.createDirectory(at: Proxies.folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: Paths.mediaURL(old), to: Proxies.url(name))
        XCTAssertEqual(Proxies.ready(name), Proxies.url(name))
        var result = await Proxies.make(name)
        XCTAssertEqual(result, .made)
        XCTAssertEqual(Proxies.ready(name), Proxies.deepURL(name))
        XCTAssertTrue(FileManager.default.fileExists(atPath: Proxies.url(name).path))   // the player may still read it
        result = await Proxies.make(name)
        XCTAssertEqual(result, .current)
        Proxies.tidy()
        XCTAssertFalse(FileManager.default.fileExists(atPath: Proxies.url(name).path))
        XCTAssertEqual(Proxies.ready(name), Proxies.deepURL(name))
        // ordinary footage
        result = await Proxies.make(old)
        XCTAssertEqual(result, .made)
        XCTAssertEqual(Proxies.ready(old), Proxies.url(old))
        result = await Proxies.make(old)
        XCTAssertEqual(result, .current)
        Proxies.tidy()
        XCTAssertEqual(Proxies.ready(old), Proxies.url(old))
    }

    /// An ordinary clip next to a log clip goes through the full precision way too: not one number changes.
    func testAnOrdinaryClipStaysTheSameToTheBit() async throws {
        let plain = try await movie(.plain, bits: 8), log = try await movie(.apple)
        for e in [Effects(), Self.look] {
            var p = project(plain, nil, e)
            let alone = try await frame(p)
            var second = Clip(mediaFile: log, sourceDuration: 1)
            second.log = .appleLog
            p.clips.append(second)
            let mixed = try await frame(p)
            XCTAssertFalse(alone.compositor.contains("DeepFrameCompositor"))
            XCTAssertTrue(mixed.compositor.contains("DeepFrameCompositor"))
            let far = zip(alone.ramp, mixed.ramp).map { abs($0 - $1) }.max()!
            fputs("OUT mixed \(e.hasColor): patches \(off(alone, mixed)), ramp \(far)\n", stderr)
            #if os(macOS)
            let rounds = 1   // (there it comes in as half floats too)
            #else
            let rounds = e.hasColor ? 1 : 0
            #endif
            XCTAssertLessThanOrEqual(max(off(alone, mixed), far), rounds)
        }
    }

    #if os(iOS)
    /// The same clip with the same look as a layer, through a Stack, as a freeze frame and as a filter tile.
    @MainActor
    func testEverywhereTheSameColors() async throws {
        for (kind, log, filter) in Self.logs {
            let name = try await movie(kind)
            let clip = try await frame(project(name, log, Self.look, filter))
            // a layer over the whole picture
            var p = project(name, log)
            var o = Overlay(kind: .video(file: name, sourceDuration: 1, inPoint: 0), start: 0, duration: 1)
            o.aspect = 2
            o.transform.scale = 1 / Double(o.baseFraction(canvasAspect: 2).width)
            o.effects = Self.look; o.filter = LookFilter(id: filter); o.log = log
            p.overlays = [o]
            let layer = try await frame(p)
            XCTAssertLessThanOrEqual(off(clip, layer), 1, "layer \(kind) \(clip.patches) \(layer.patches)")
            // the look on the Stack instead of the clip
            p = project(name, log)
            p.clips.append(p.clips[0]); p.clips[1].id = UUID()
            var s = ClipStack(clipIDs: p.clips.map(\.id))
            s.effects = Self.look; s.filter = LookFilter(id: filter)
            p.stacks = [s]
            let stack = try await frame(p)
            XCTAssertLessThanOrEqual(off(clip, stack), 1, "Stack \(kind) \(clip.patches) \(stack.patches)")
            // a freeze frame
            let held = try await StillVideo.frame(of: Paths.mediaURL(name), at: 0.4)
            let still = try await StillVideo.make(from: held, deep: true).lastPathComponent
            made.append(still)
            var frozen = project(still, log, Self.look, filter)
            frozen.clips[0].sourceDuration = StillVideo.length; frozen.clips[0].outPoint = 1
            let freeze = try await frame(frozen)
            fputs("OUT freeze \(kind): \(freeze.compositor), off \(off(clip, freeze)), steps \(Set(clip.ramp).count) and \(Set(freeze.ramp).count)\n", stderr)
            XCTAssertLessThanOrEqual(off(clip, freeze), 3, "freeze \(kind) \(clip.patches) \(freeze.patches)")
            XCTAssertGreaterThanOrEqual(Set(freeze.ramp).count, Set(clip.ramp).count - 2)
            // the filter's tile, and the picture under the fingers while the clip is moved
            let gen = AVAssetImageGenerator(asset: AVURLAsset(url: Paths.mediaURL(name)))
            let source = try await gen.image(at: CMTime(value: 1, timescale: 3)).image
            let tiles = FilterThumbs.render(LogGrade.frame(source), [LookFilter(id: filter)], Self.look, log: log, isLog: true)
            let moved = EffectsRenderer.still(UIImage(cgImage: source), Self.look, LookFilter(id: filter), log: log)
            for (what, image) in [("tile", tiles[filter]), ("moved", moved)] {
                let cg = try XCTUnwrap(image?.cgImage)
                XCTAssertEqual(cg.colorSpace?.name, StillVideo.space.name)
                XCTAssertLessThanOrEqual(off(clip, Frame(patches: Self.patches(of: cg))), 3, "\(what) \(kind) \(clip.patches)")
            }
        }
    }
    #endif

    /// Projects from before 1.6: the clip learns its log from the file, its look stays.
    func testOldClipsLearnTheirLog() async throws {
        let name = try await movie(.apple), plain = try await movie(.plain)
        var p = Project(name: "old")
        p.clips = [Clip(mediaFile: name, sourceDuration: 1), Clip(mediaFile: plain, sourceDuration: 1), Clip(mediaFile: name, sourceDuration: 1)]
        p.clips[2].effects.exposure = 0.3; p.clips[2].effects.math = 1
        XCTAssertEqual(p.filesWithoutLog, [name, plain])
        await LogFiles.look(p.filesWithoutLog)
        XCTAssertTrue(p.fillLogs())
        XCTAssertEqual(p.clips.map(\.log), [.appleLog, nil, .appleLog])
        XCTAssertFalse(p.fillLogs())
        p.settleLooks()
        XCTAssertTrue(p.clips[2].effects.countsOldWay)
        var before = p
        for i in before.clips.indices { before.clips[i].log = nil }
        p.clips.removeFirst(2); before.clips.removeFirst(2)
        let a = try await frame(p), b = try await frame(before)
        XCTAssertEqual(a.patches, b.patches)
    }
}
