import AVFoundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import Bombocut

/// Photos and GIFs must look the same in the preview and in the finished video as the original does (iOS 1.5.2 43).
/// They used to come out lighter: dark gray 34 of a PNG was shown as 52, skin was paler. The picture was written with
/// one tone curve (gamma 2.4) and every player from Apple reads a Rec. 709 video with another (about 1.96).
/// A chart of 16 patches goes in the way a user's picture does (`Media.makeClips`, `EditorModel`) and is read back the
/// way a player shows it, from the preview's composition and from a real export.
final class PictureColorTests: XCTestCase {
    private static let side = 320, patch = 80
    private static let grays = [0, 16, 34, 64, 128, 200, 255]
    /// Grays, then red, green, blue, yellow, cyan, magenta, then light, tan and dark skin.
    private static let chart: [[Int]] = grays.map { [$0, $0, $0] } + [
        [230, 30, 30], [30, 200, 60], [30, 60, 220], [240, 210, 40], [40, 200, 210], [210, 40, 180],
        [224, 172, 146], [141, 85, 54], [80, 50, 38],
    ]
    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!, p3 = CGColorSpace(name: CGColorSpace.displayP3)!
    private static let tags709 = [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                  AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                  AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]
    private static let settings = ExportSettings(width: side, height: side, fps: 30, bitrateMbps: 12, hevc: false)

    private var made: [URL] = []

    override func setUp() { Paths.ensure() }
    override func tearDown() { made.forEach { try? FileManager.default.removeItem(at: $0) }; made = [] }

    private func media(_ ext: String) -> URL {
        let u = Paths.mediaURL("picture-color-\(UUID().uuidString).\(ext)")
        made.append(u)
        return u
    }

    // MARK: The chart

    /// `alpha`: how solid each patch is.
    private func picture(_ space: CGColorSpace = sRGB, alpha: (Int) -> Double = { _ in 1 }) throws -> CGImage {
        let c = try XCTUnwrap(CGContext(data: nil, width: Self.side, height: Self.side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        for (i, rgb) in Self.chart.enumerated() {
            c.setFillColor(try XCTUnwrap(CGColor(colorSpace: space, components: rgb.map { CGFloat($0) / 255 } + [alpha(i)])))
            c.fill(CGRect(x: i % 4 * Self.patch, y: Self.side - Self.patch - i / 4 * Self.patch, width: Self.patch, height: Self.patch))
        }
        return try XCTUnwrap(c.makeImage())
    }

    /// `frames` times the same picture (more than one: an animated GIF or PNG).
    private func file(_ ext: String, _ type: UTType, _ img: CGImage, frames: Int = 1) throws -> URL {
        let u = media(ext)
        let d = try XCTUnwrap(CGImageDestinationCreateWithURL(u as CFURL, type.identifier as CFString, frames, nil), "no \(ext) encoder")
        var props: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 1.0]
        if frames > 1 {
            props[type == .gif ? kCGImagePropertyGIFDictionary : kCGImagePropertyPNGDictionary] =
                [(type == .gif ? kCGImagePropertyGIFDelayTime : kCGImagePropertyAPNGDelayTime): 0.1]
        }
        for _ in 0..<frames { CGImageDestinationAddImage(d, img, props as CFDictionary) }
        XCTAssertTrue(CGImageDestinationFinalize(d))
        return u
    }

    /// The middle of every patch.
    private func patches(_ at: (Int, Int) -> [Int]) -> [[Int]] {
        Self.chart.indices.map { at($0 % 4 * Self.patch + Self.patch / 2, $0 / 4 * Self.patch + Self.patch / 2) }
    }

    /// A picture as the screen shows it: matched to sRGB from the colors it is tagged with.
    private func shown(_ cg: CGImage) throws -> [[Int]] {
        let n = Self.side
        var px = [UInt8](repeating: 0, count: n * n * 4)
        try px.withUnsafeMutableBytes {
            let c = try XCTUnwrap(CGContext(data: $0.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: Self.sRGB,
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            c.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
        }
        return patches { x, y in (0..<3).map { Int(px[(y * n + x) * 4 + $0]) } }
    }

    private func shown(_ file: URL) throws -> [[Int]] {
        try shown(try XCTUnwrap(CGImageSourceCreateWithURL(file as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }))
    }

    /// A frame of a movie as a player shows it (the frame comes tagged with the space the system reads the movie in).
    private func played(_ asset: AVAsset, _ vc: AVVideoComposition? = nil, at t: Double = 0.5) async throws -> [[Int]] {
        let gen = AVAssetImageGenerator(asset: asset)
        gen.videoComposition = vc
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        return try shown(try await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)).image)
    }

    /// The numbers written in a movie (only YCbCr turned to RGB).
    private func numbers(_ url: URL) async throws -> [[Int]] {
        let asset = AVURLAsset(url: url)
        let out = AVAssetReaderTrackOutput(track: try await asset.loadTracks(withMediaType: .video)[0], outputSettings: Self.bgra)
        return try numbers(asset, out, at: 0.5)
    }

    private static let bgra = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]

    private func numbers(_ asset: AVAsset, _ out: AVAssetReaderOutput, at t: Double) throws -> [[Int]] {
        let r = try AVAssetReader(asset: asset)
        r.timeRange = CMTimeRange(start: CMTime(seconds: t, preferredTimescale: 600), duration: CMTime(seconds: 0.6, preferredTimescale: 600))
        r.add(out)
        XCTAssertTrue(r.startReading(), "\(String(describing: r.error))")
        defer { r.cancelReading() }
        let pb = try XCTUnwrap(out.copyNextSampleBuffer().flatMap(CMSampleBufferGetImageBuffer), "\(String(describing: r.error))")
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        let p = CVPixelBufferGetBaseAddress(pb)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRow(pb)
        XCTAssertEqual(CVPixelBufferGetWidth(pb), Self.side)
        return patches { x, y in (0..<3).map { Int(p[y * row + x * 4 + 2 - $0]) } }
    }

    // MARK: The project

    private func build(_ p: Project, preview: Bool) async throws -> BuiltComposition {
        LookStore.shared.update(p.clips)
        StackStore.shared.update(p)
        OverlayStore.shared.update(p)
        return try await CompositionBuilder.build(project: p, renderSize: CGSize(width: Self.side, height: Self.side), fps: 30, preview: preview)
    }

    /// The numbers of the finished frame at `t`, before it is compressed.
    private func composed(_ p: Project, at t: Double) async throws -> [[Int]] {
        let b = try await build(p, preview: false)
        let out = AVAssetReaderVideoCompositionOutput(videoTracks: try await b.composition.loadTracks(withMediaType: .video), videoSettings: Self.bgra)
        out.videoComposition = b.videoComposition
        return try numbers(b.composition, out, at: t)
    }

    private func project(_ clips: [Clip], _ overlays: [Overlay] = []) -> Project {
        var p = Project(name: "colors")
        p.canvas = Canvas(ratioW: 1, ratioH: 1)
        p.clips = clips
        p.overlays = overlays
        for f in p.mediaFiles { made.append(Paths.mediaURL(f)) }
        return p
    }

    private func show(_ name: String, _ v: [[Int]]) {
        print("COLORS", name.padding(toLength: 34, withPad: " ", startingAt: 0),
              v.map { Set($0).count == 1 ? "\($0[0])" : $0.map(String.init).joined(separator: ",") }.joined(separator: " | "))
    }

    private func same(_ got: [[Int]], _ want: [[Int]], off: Int, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let worst = zip(got, want).flatMap { zip($0, $1).map { abs($0 - $1) } }.max() ?? 0
        XCTAssertLessThanOrEqual(worst, off, "\(name) off by \(worst): \(want) became \(got)", file: file, line: line)
    }

    /// The project in the preview and in the finished video looks like `want`.
    private func check(_ p: Project, _ want: [[Int]], off: Int, _ name: String) async throws {
        let b = try await build(p, preview: true)
        let preview = try await played(b.composition, b.videoComposition)
        let done = try await Exporter().export(project: p, settings: Self.settings) { _ in }
        made.append(done)
        let export = try await played(AVURLAsset(url: done))
        show("\(name), original", want)
        show("\(name), preview", preview)
        show("\(name), export", export)
        show("\(name), numbers in the file", try await numbers(done))
        same(preview, want, off: off, "\(name), preview")
        same(export, want, off: off, "\(name), export")
    }

    // MARK: Photos and GIFs

    func testPhotosKeepTheirColors() async throws {
        for (name, ext, type, space) in [("PNG", "png", UTType.png, Self.sRGB), ("JPEG", "jpg", .jpeg, Self.sRGB),
                                         ("PNG in Display P3", "png", .png, Self.p3), ("HEIC in Display P3", "heic", .heic, Self.p3)] {
            let url = try file(ext, type, try picture(space))
            let want = try shown(url)
            let clips = await Media.makeClips(from: [url]).clips
            XCTAssertEqual(clips.count, 1, name)
            try await check(project(clips), want, off: 4, name)
        }
    }

    func testGIFsKeepTheirColors() async throws {
        for (name, ext, type) in [("GIF", "gif", UTType.gif), ("APNG", "png", .png)] {
            let url = try file(ext, type, try picture(), frames: 3)
            let want = try shown(url)
            let clips = await Media.makeClips(from: [url]).clips
            XCTAssertNotNil(clips.first?.loop, name)
            try await check(project(clips), want, off: 5, name)
        }
    }

    /// The pictures are drawn in the very space the system gives to frames with their tags.
    func testPicturesAreDrawnInTheSpacePlayersReadThemIn() throws {
        let read = CVImageBufferCreateColorSpaceFromAttachments([
            kCVImageBufferColorPrimariesKey: StillVideo.colorTags[AVVideoColorPrimariesKey],
            kCVImageBufferTransferFunctionKey: StillVideo.colorTags[AVVideoTransferFunctionKey],
            kCVImageBufferYCbCrMatrixKey: StillVideo.colorTags[AVVideoYCbCrMatrixKey],
        ] as CFDictionary)?.takeRetainedValue()
        XCTAssertEqual(read, StillVideo.space)
    }

    /// The numbers in the file for the grays, so a change of the curve doesn't go by unnoticed.
    func testGrayNumbersInTheFile() async throws {
        let still = try await StillVideo.make(from: try picture())
        made.append(still)
        let got = try await numbers(still).prefix(Self.grays.count).map { $0[1] }
        for (a, b) in zip(got, [0, 17, 31, 56, 116, 193, 255]) { XCTAssertEqual(a, b, accuracy: 2, "\(got)") }
    }

    // MARK: See-through GIFs

    /// A moving picture as a layer over camera footage, its patches solid, half see-through and see-through in turn:
    /// solid ones keep their colors, half ones sit half way to the footage, the rest is the footage.
    func testSeeThroughGIFOverFootage() async throws {
        let footage = try await camera(Self.chart.map { _ in [110, 110, 110] })
        let alpha: (Int) -> Double = { [1, 0.5, 0][$0 % 3] }
        let gif = try await GifVideo.make(from: try file("apng", .png, try picture(alpha: alpha), frames: 3))
        made.append(gif.url)
        var o = Overlay(kind: .video(file: gif.url.lastPathComponent, sourceDuration: try await Media.probe(gif.url).duration, inPoint: 0),
                        start: 0, duration: 2)
        o.aspect = 1
        o.loop = gif.loop
        o.transform.scale = 1 / 0.7   // as big as the clip
        let under = Double(try await played(AVURLAsset(url: Paths.mediaURL(footage)))[0][0])
        let want = Self.chart.enumerated().map { i, c in c.map { Int((Double($0) * alpha(i) + under * (1 - alpha(i))).rounded()) } }
        try await check(project([Clip(mediaFile: footage, sourceDuration: 2)], [o]), want, off: 6, "layer")
    }

    // MARK: Freeze frame

    /// Two seconds of footage as a camera writes it: these very numbers, tagged Rec. 709 (or with `tags`).
    private func camera(_ colors: [[Int]], tags: [String: String] = tags709) async throws -> String {
        let u = media("mov")
        let w = try AVAssetWriter(outputURL: u, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Self.side, AVVideoHeightKey: Self.side, AVVideoColorPropertiesKey: tags,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 8_000_000],
        ])
        let into = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Self.side, kCVPixelBufferHeightKey as String: Self.side,
        ])
        w.add(input)
        XCTAssertTrue(w.startWriting())
        w.startSession(atSourceTime: .zero)
        for k in 0..<60 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(3)) }
            var b: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, try XCTUnwrap(into.pixelBufferPool), &b)
            let pb = try XCTUnwrap(b)
            CVPixelBufferLockBaseAddress(pb, [])
            let p = CVPixelBufferGetBaseAddress(pb)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRow(pb)
            for y in 0..<Self.side { for x in 0..<Self.side {
                let c = colors[y / Self.patch * 4 + x / Self.patch]
                for k in 0..<3 { p[y * row + x * 4 + 2 - k] = UInt8(c[k]) }
                p[y * row + x * 4 + 3] = 255
            } }
            CVPixelBufferUnlockBaseAddress(pb, [])
            XCTAssertTrue(into.append(pb, withPresentationTime: CMTime(value: CMTimeValue(k), timescale: 30)))
        }
        input.markAsFinished()
        await w.finishWriting()
        XCTAssertEqual(w.status, .completed)
        return u.lastPathComponent
    }

    /// Footage with 10 bits, iPhone HDR (HLG) or like a Sony's S-Log3 (tagged Rec. 709): grays from black to above
    /// white, then a few colors.
    private func tenBitCamera(hdr: Bool, turned: Bool = false) async throws -> String {
        let u = media("mov")
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: Self.side, AVVideoHeightKey: Self.side,
            AVVideoColorPropertiesKey: !hdr ? Self.tags709
                : [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
                   AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG,
                   AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020],
            AVVideoCompressionPropertiesKey: [AVVideoProfileLevelKey: "HEVC_Main10_AutoLevel", AVVideoAverageBitRateKey: 20_000_000],
        ]
        let w = try AVAssetWriter(outputURL: u, fileType: .mov)
        guard w.canApply(outputSettings: settings, forMediaType: .video) else { throw XCTSkip("No 10-bit HEVC encoder here") }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        let into = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
            kCVPixelBufferWidthKey as String: Self.side, kCVPixelBufferHeightKey as String: Self.side,
        ])
        if turned { input.transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: CGFloat(Self.side), ty: 0) }
        w.add(input)
        guard w.startWriting() else { throw XCTSkip("No 10-bit HEVC encoder here") }
        w.startSession(atSourceTime: .zero)
        // Y, Cb, Cr: 11 grays, then warm, green, blue, red, skin
        let yuv = (0..<11).map { [64 + $0 * 70, 512, 512] } + [[500, 470, 560], [450, 440, 450], [350, 620, 490], [380, 470, 640], [560, 460, 570]]
        for k in 0..<60 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(3)) }
            var b: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, try XCTUnwrap(into.pixelBufferPool), &b)
            let pb = try XCTUnwrap(b)
            CVPixelBufferLockBaseAddress(pb, [])
            for plane in 0..<2 {
                let base = CVPixelBufferGetBaseAddressOfPlane(pb, plane)!, row = CVPixelBufferGetBytesPerRowOfPlane(pb, plane)
                let step = plane + 1
                for y in 0..<(Self.side / step) { for x in 0..<(Self.side / step) {
                    let c = yuv[y * step / Self.patch * 4 + x * step / Self.patch], to = (base + y * row).assumingMemoryBound(to: UInt16.self)
                    if plane == 0 { to[x] = UInt16(c[0]) << 6 } else { to[x * 2] = UInt16(c[1]) << 6; to[x * 2 + 1] = UInt16(c[2]) << 6 }
                } }
            }
            CVPixelBufferUnlockBaseAddress(pb, [])
            XCTAssertTrue(into.append(pb, withPresentationTime: CMTime(value: CMTimeValue(k), timescale: 30)))
        }
        input.markAsFinished()
        await w.finishWriting()
        guard w.status == .completed else { throw XCTSkip("No 10-bit HEVC encoder here") }
        return u.lastPathComponent
    }

    /// Freeze frame through the editor: the held picture next to the video it came from, and the video untouched.
    @MainActor
    private func freeze(_ name: String, _ file: String, filter: String? = nil, off: Int) async throws {
        var clip = Clip(mediaFile: file, sourceDuration: 2)
        clip.filter = filter.map { LookFilter(id: $0) }
        let model = EditorModel(project: project([clip]), store: ProjectStore())
        defer { model.tearDown() }
        model.currentTime = 1
        model.freezeFrame()
        for _ in 0..<400 where model.project.clips.count < 3 { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertEqual(model.project.clips.map(\.still), [false, true, false], name)
        let p = project(model.project.clips)
        let video = try await composed(p, at: 0.5), held = try await composed(p, at: 1.5)
        show("\(name), video numbers", video)
        show("\(name), freeze frame numbers", held)
        same(held, video, off: off, "\(name), freeze frame next to its video")
    }

    func testFreezeFrameMatchesTheVideoNextToIt() async throws {
        let name = try await camera(Self.chart)
        try await freeze("camera", name, off: 3)
        // and the footage itself comes out with the numbers it went in with
        same(try await composed(project([Clip(mediaFile: name, sourceDuration: 2)]), at: 0.5), try await numbers(Paths.mediaURL(name)),
             off: 2, "camera footage")
    }

    func testFreezeFrameOfHDRMatchesTheVideoNextToIt() async throws {
        try await freeze("iPhone HDR", try await tenBitCamera(hdr: true), off: 4)
        try await freeze("iPhone HDR shot upright", try await tenBitCamera(hdr: true, turned: true), off: 4)
    }

    /// Footage in other colors than Rec. 709 (Display P3; BT.2020 as Apple Log is tagged; an old SD camera's).
    func testFreezeFrameOfOtherColorsMatchesTheVideoNextToIt() async throws {
        for (name, primaries, matrix) in [("P3", AVVideoColorPrimaries_P3_D65, AVVideoYCbCrMatrix_ITU_R_709_2),
                                          ("BT.2020", AVVideoColorPrimaries_ITU_R_2020, AVVideoYCbCrMatrix_ITU_R_2020),
                                          ("SD", AVVideoColorPrimaries_SMPTE_C, AVVideoYCbCrMatrix_ITU_R_601_4)] {
            // (muted colors: the most vivid ones don't fit Rec. 709 and each way cuts them off a little differently)
            let muted = Self.chart.map { c in c.map { ($0 + c.reduce(0, +) / 3) / 2 } }
            let tags = [AVVideoColorPrimariesKey: primaries, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                        AVVideoYCbCrMatrixKey: matrix]
            try await freeze(name, try await camera(muted, tags: tags), off: 4)
        }
    }

    func testFreezeFrameOfLogMatchesTheVideoNextToIt() async throws {
        try await freeze("log as it is", try await tenBitCamera(hdr: false), off: 3)
        // (the conversion stretches the picture's 8 bits, the footage has 10)
        try await freeze("log, S-Log3 Neutral", try await tenBitCamera(hdr: false), filter: "sLog3Neutral", off: 5)
    }
}
