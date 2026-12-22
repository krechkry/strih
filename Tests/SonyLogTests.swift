import AVFoundation
import CoreImage
import XCTest
import simd
@testable import Bombocut

/// Sony S-Log3 (iOS 1.5.2 39): found by the camera's metadata in the file, converted with Sony's own curve and
/// gamut. The files here are made up byte by byte in the test, no camera file is in the repo.
final class SonyLogTests: XCTestCase {
    private var made: [URL] = []

    override func tearDown() {
        for u in made { try? FileManager.default.removeItem(at: u) }
        made = []
    }

    // MARK: Made-up files

    private func box(_ type: String, _ body: Data, long: Bool = false) -> Data {
        var d = Data()
        func put(_ v: UInt64, _ n: Int) { for k in stride(from: (n - 1) * 8, through: 0, by: -8) { d.append(UInt8(v >> UInt64(k) & 255)) } }
        put(long ? 1 : UInt64(body.count + 8), 4)
        d += Data(type.utf8)
        if long { put(UInt64(body.count + 16), 8) }
        return d + body
    }

    private func xml(_ gamma: String?, _ colors: String?, extra: String = "") -> Data {
        var s = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<NonRealTimeMeta xmlns=\"urn:schemas-professionalDisc:nonRealTimeMeta:ver.2.20\">\n<AcquisitionRecord><Group name=\"CameraUnitMetadataSet\">\n"
        if let gamma { s += "<Item name=\"CaptureGammaEquation\" value=\"\(gamma)\"/>\n" }
        if let colors { s += "<Item name=\"CaptureColorPrimaries\" value=\"\(colors)\"/>\n" }
        return Data((s + extra + "<Item name=\"CodingEquations\" value=\"rec709\"/></Group></AcquisitionRecord></NonRealTimeMeta>\n\0").utf8)
    }

    /// `meta` the way Sony writes it: version, a handler, big picture data, then the XML.
    private func meta(_ x: Data, version: Bool = true) -> Data {
        box("meta", Data(count: version ? 4 : 0) + box("hdlr", Data(count: 47)) + box("idat", Data(count: 4000))
            + box("xml ", Data(count: 4) + x))
    }

    private func file(_ d: Data) throws -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("sony-\(UUID().uuidString).mp4")
        try d.write(to: u)
        made.append(u)
        return u
    }

    private var head: Data { box("ftyp", Data("XAVC0000".utf8)) + box("free", Data(count: 300)) }

    // MARK: Detection

    func testReadsTheCamerasMetadata() throws {
        let video = box("mdat", Data(count: 700_000))
        let cine = xml("s-log3-cine", "s-gamut3-cine")
        XCTAssertEqual(SonyLog.gamut(try file(head + video + box("moov", Data(count: 64)) + meta(cine))), .cine)
        XCTAssertEqual(SonyLog.gamut(try file(head + video + meta(xml("s-log3", "s-gamut3")))), .full)
        // a clip over 4 GB has long box sizes, a QuickTime `meta` no version, and it may sit in moov / udta
        XCTAssertEqual(SonyLog.gamut(try file(head + box("mdat", Data(count: 9000), long: true) + meta(cine))), .cine)
        XCTAssertEqual(SonyLog.gamut(try file(head + box("moov", box("udta", meta(cine, version: false))) + video)), .cine)
        // the XML somewhere else near the end or the start of the file
        XCTAssertEqual(SonyLog.gamut(try file(head + video + box("uuid", Data(count: 16) + cine))), .cine)
        XCTAssertEqual(SonyLog.gamut(try file(head + box("uuid", Data(count: 16) + cine) + video + video)), .cine)
    }

    func testAnythingElseIsNotSLog3() throws {
        for (g, c) in [("s-log2", "s-gamut"), ("rec709", "rec709"), ("s-cinetone", "rec709"), ("rec2100-hlg", "rec2020"),
                       ("s-log3-cine", "rec709"), ("s-log4", "s-gamut3-cine")] {
            XCTAssertNil(SonyLog.gamut(try file(head + meta(xml(g, c)))), "\(g) \(c)")
        }
        XCTAssertNil(SonyLog.gamut(try file(head + meta(xml("s-log3-cine", nil)))))
        XCTAssertNil(SonyLog.gamut(try file(head + meta(xml(nil, "s-gamut3-cine")))))
        // two different answers in one file: not guessed
        XCTAssertNil(SonyLog.gamut(xml: xml("s-log3-cine", "s-gamut3-cine", extra: "<Item name=\"CaptureGammaEquation\" value=\"rec709\"/>")))
        // no XML at all (a copy Photos made)
        XCTAssertNil(SonyLog.gamut(try file(head + box("mdat", Data(count: 3000)) + box("moov", Data(count: 64)))))
    }

    /// Broken and cut-off files: no answer, no crash, no endless walk.
    func testBrokenFiles() throws {
        XCTAssertNil(SonyLog.gamut(URL(fileURLWithPath: "/nothing/here.mp4")))
        XCTAssertNil(SonyLog.gamut(try file(Data())))
        XCTAssertNil(SonyLog.gamut(try file(Data([0, 0, 0]))))
        XCTAssertNil(SonyLog.gamut(try file(Data(repeating: 0, count: 5000))))
        XCTAssertNil(SonyLog.gamut(try file(Data(repeating: 0xFF, count: 5000))))
        XCTAssertNil(SonyLog.gamut(try file(head + Data([0, 0, 0, 1]) + Data("mdat".utf8) + Data(repeating: 0xFF, count: 8))))
        XCTAssertNil(SonyLog.gamut(try file(head + Data([0, 0, 0, 3]) + Data("meta".utf8) + Data(count: 40))))
        let whole = head + meta(xml("s-log3-cine", "s-gamut3-cine"))
        XCTAssertNil(SonyLog.gamut(try file(whole.prefix(whole.count - 200))))
        // thousands of tiny boxes
        XCTAssertNil(SonyLog.gamut(try file((0..<20_000).reduce(into: Data()) { d, _ in d += [0, 0, 0, 8, 102, 114, 101, 101] })))
    }

    // MARK: Curve and gamut

    /// Sony's table: 0 %, 18 % and 90 % reflection are the 10-bit codes 95, 420 and 598.
    func testCurveAgainstSonysTable() {
        for (light, code) in [(0.0, 95.0), (0.18, 420.0), (0.9, 598.0)] {
            XCTAssertEqual((SLog3.signal(light) * 1023).rounded(), code)
        }
        XCTAssertEqual(SLog3.light(420.0 / 1023), 0.18, accuracy: 1e-9)
        XCTAssertEqual(SLog3.light(95.0 / 1023), 0, accuracy: 1e-9)
        // both parts of the curve meet
        XCTAssertEqual(SLog3.light(171.2102946929 / 1023), 0.01125, accuracy: 1e-6)
        for k in 0...100 { let y = Double(k) / 100; XCTAssertEqual(SLog3.signal(SLog3.light(y)), y, accuracy: 1e-6) }
    }

    /// Sony's printed matrices from camera colours to CIE XYZ, and white staying white in Rec.709 and Rec.2020.
    func testGamutsAgainstSonysMatrices() {
        let printed: [SLog3.Gamut: [[Double]]] = [
            .cine: [[0.5990839208, 0.2489255161, 0.1024464902], [0.2150758201, 0.8850685017, -0.1001443219],
                    [-0.0320658495, -0.0276583907, 1.1487819910]],
            .full: [[0.7064827132, 0.1288010498, 0.1151721641], [0.2709796708, 0.7866064112, -0.0575860820],
                    [-0.0096778454, 0.0046000375, 1.0941355587]],
        ]
        for g in SLog3.Gamut.allCases {
            let m = SLog3.toXYZ(g.primaries)
            for r in 0..<3 { for c in 0..<3 { XCTAssertEqual(m[c][r], printed[g]![r][c], accuracy: 1e-8, "\(g) \(r) \(c)") } }
            for w in [g.toRec709 * SIMD3(1, 1, 1), g.toRec2020 * SIMD3(1, 1, 1)] {
                XCTAssertLessThan(simd_length(w - SIMD3(1, 1, 1)), 1e-9)
            }
        }
        // Rec.709's own matrix, as everyone prints it
        XCTAssertEqual(SLog3.toXYZ(SLog3.rec709)[1][1], 0.7152, accuracy: 1e-4)
    }

    // MARK: The filters

    private func lut(_ id: String) throws -> CubeLUT {
        let d = try XCTUnwrap(FilterLibrary.def(id), id)
        guard case .sLog3(let gamut, let name) = d.colors else { throw XCTSkip("\(id) isn't an S-Log3 filter") }
        return SLog3.lut(gamut, look: try XCTUnwrap(FilterRenderer.bundled(name)), neutral: name == "LogNeutral")
    }

    /// The same scene shot in S-Log3 and in Apple Log looks alike: greys the same up to diffuse white, no colour in
    /// them, and S-Log3's brightest highlights still have steps where Apple Log's are over.
    func testNeutralMatchesLogNeutral() throws {
        let sony = try lut("sLog3Neutral"), full = try lut("sGamut3Neutral")
        let apple = try XCTUnwrap(FilterRenderer.bundled("LogNeutral"))
        for light in [0.02, 0.05, 0.09, 0.18, 0.36, 0.6, 0.9] {
            let y = SLog3.signal(light), p = SLog3.appleLog(light)
            let a = apple.sample(p, p, p).1
            for s in [sony.sample(y, y, y), full.sample(y, y, y)] {
                XCTAssertEqual(s.1, a, accuracy: 0.006, "\(light)")
                XCTAssertEqual(s.0, s.1, accuracy: 0.002)
                XCTAssertEqual(s.2, s.1, accuracy: 0.002)
            }
        }
        var last = -1.0
        for light in [1.0, 2, 4, 8, 12, 20, 30, 38] {
            let y = SLog3.signal(light), v = sony.sample(y, y, y).1
            XCTAssertGreaterThan(v, last + 0.002, "\(light)")
            last = v
        }
        XCTAssertLessThanOrEqual(last, 1)
        // a saturated colour keeps its hue: red stays the strongest, and S-Gamut3 comes out as strong or stronger
        let red = SIMD3(SLog3.signal(0.4), SLog3.signal(0.1), SLog3.signal(0.08))
        let c = sony.sample(red.x, red.y, red.z), f = full.sample(red.x, red.y, red.z)
        XCTAssertGreaterThan(c.0, c.1 + 0.2)
        XCTAssertGreaterThan(f.0 - f.1, 0.2)
    }

    func testTheSonyFiltersMakeAFinishedPicture() throws {
        XCTAssertEqual(FilterLibrary.sonyLog.map(\.id), ["sLog3Neutral", "sLog3Cinematic", "sLog3Film", "sGamut3Neutral"])
        XCTAssertEqual(FilterLibrary.log.count, 7)
        let grey = SLog3.signal(0.18), black = SLog3.signal(0), white = SLog3.signal(0.9)
        for d in FilterLibrary.sonyLog {
            let l = try lut(d.id)
            XCTAssertGreaterThan(l.sample(grey, grey, grey).1, 0.4, d.id)
            XCTAssertLessThan(l.sample(grey, grey, grey).1, 0.55, d.id)
            XCTAssertLessThan(l.sample(black, black, black).1, 0.06, d.id)
            XCTAssertGreaterThan(l.sample(white, white, white).1, 0.75, d.id)
        }
        // drawn for real, through the renderer
        let ctx = CIContext(options: [.workingColorSpace: FrameCompositor.videoSpace])
        let g = CGFloat(grey)
        let img = CIImage(color: CIColor(red: g, green: g, blue: g, colorSpace: FrameCompositor.videoSpace)!)
            .cropped(to: CGRect(x: 0, y: 0, width: 4, height: 4))
        var px = [UInt8](repeating: 0, count: 4)
        ctx.render(FilterRenderer.apply(img, LookFilter(id: "sLog3Neutral")), toBitmap: &px, rowBytes: 4,
                   bounds: CGRect(x: 1, y: 1, width: 1, height: 1), format: .RGBA8, colorSpace: FrameCompositor.videoSpace)
        for k in 0..<3 { XCTAssertEqual(Double(px[k]) / 255, 0.446, accuracy: 0.01) }
    }

    // MARK: Camera formats

    /// The codec settings of the camera's H.264 4:2:2 10-bit, of an iPhone's H.264 and of HEVC Main 10.
    func testReadsBitDepthAndChroma() {
        func avc(_ profile: UInt8, tail: [UInt8]) -> [UInt8] {
            [1, profile, 0, 51, 0xFF, 0xE1, 0, 3, 0x27, profile, 0, 1, 0, 2, 0x28, 0xEE] + tail
        }
        var sony = CameraVideo()
        sony.readAVC(avc(122, tail: [0xFE, 0xFA, 0xFA, 0]))
        XCTAssertEqual(sony, CameraVideo(codec: "H.264", bits: 10, chroma: 2))
        XCTAssertEqual(sony.title, "H.264 4:2:2 10-bit")
        XCTAssertTrue(sony.unusual)
        XCTAssertTrue(sony.deep)
        var phone = CameraVideo()
        phone.readAVC(avc(100, tail: [0xFD, 0xF8, 0xF8, 0]))
        XCTAssertEqual(phone, CameraVideo(codec: "H.264", bits: 8, chroma: 1))
        XCTAssertFalse(phone.unusual)
        XCTAssertFalse(phone.deep)
        var cut = CameraVideo()
        cut.readAVC([1, 122, 0, 51, 0xFF, 0xE1, 0xFF, 0xFF])
        XCTAssertEqual(cut.bits, 10)
        var hevc = CameraVideo()
        hevc.readHEVC([UInt8](repeating: 0, count: 16) + [0xFD, 0xFA, 0xFA, 0, 0])
        XCTAssertEqual(hevc, CameraVideo(codec: "HEVC", bits: 10, chroma: 1))
        XCTAssertFalse(hevc.unusual)
        hevc.plainColor = false   // iPhone HDR keeps its own way in
        XCTAssertFalse(hevc.deep)
    }
}

/// The compositor's full precision way in for 10-bit log footage: more steps than 8 bits hold, the same colours.
final class DeepFramesTests: XCTestCase {
    /// A 10-bit HEVC clip in Rec. 709: a very soft grey ramp, 8 steps of 8 bits wide across the frame.
    private func ramp(_ w: Int = 640, _ h: Int = 320, turned: Bool = false, hlg: Bool = false) async throws -> String {
        Paths.ensure()
        let name = "deep-\(UUID().uuidString).mov"
        let writer = try AVAssetWriter(outputURL: Paths.mediaURL(name), fileType: .mov)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: w, AVVideoHeightKey: h,
            AVVideoColorPropertiesKey: hlg
                ? [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG,
                   AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020]
                : [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                   AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
            AVVideoCompressionPropertiesKey: [AVVideoProfileLevelKey: "HEVC_Main10_AutoLevel", AVVideoAverageBitRateKey: 20_000_000],
        ]
        guard writer.canApply(outputSettings: settings, forMediaType: .video) else { throw XCTSkip("No 10-bit HEVC encoder here") }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        let into = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
            kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
        ])
        if turned { input.transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: CGFloat(h), ty: 0) }
        writer.add(input)
        guard writer.startWriting() else { throw XCTSkip("No 10-bit HEVC encoder here") }
        writer.startSession(atSourceTime: .zero)
        for k in 0..<30 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            var made: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, try XCTUnwrap(into.pixelBufferPool), &made)
            let pb = try XCTUnwrap(made)
            CVPixelBufferLockBaseAddress(pb, [])
            let y = CVPixelBufferGetBaseAddressOfPlane(pb, 0)!, yr = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
            let c = CVPixelBufferGetBaseAddressOfPlane(pb, 1)!, cr = CVPixelBufferGetBytesPerRowOfPlane(pb, 1)
            // HLG: the whole range from black to the brightest, in a warm tone
            let from = hlg ? 64 : 420, span = hlg ? 876 : 32
            for j in 0..<h { for i in 0..<w { (y + j * yr).assumingMemoryBound(to: UInt16.self)[i] = UInt16(from + i * span / w) << 6 } }
            for j in 0..<(h / 2) { for i in 0..<w {
                (c + j * cr).assumingMemoryBound(to: UInt16.self)[i] = UInt16(!hlg ? 512 : i % 2 == 0 ? 480 : 560) << 6
            } }
            CVPixelBufferUnlockBaseAddress(pb, [])
            XCTAssertTrue(into.append(pb, withPresentationTime: CMTime(value: CMTimeValue(k), timescale: 30)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw XCTSkip("No 10-bit HEVC encoder here") }
        return name
    }

    /// The middle row (one channel) of the first finished frame, with S-Log3 Neutral on the clip; `then`: another
    /// clip after it.
    private func row(_ name: String, light: Bool = false, filter: String? = "sLog3Neutral", then: String? = nil,
                     channel: Int = 1) async throws -> (compositor: String, values: [Int]) {
        var p = Project(name: "deep")
        var c = Clip(mediaFile: name, sourceDuration: 1)
        c.filter = filter.map { LookFilter(id: $0) }
        p.clips = [c] + (then.map { [Clip(mediaFile: $0, sourceDuration: 1)] } ?? [])
        LookStore.shared.update(p.clips)
        let built = try await CompositionBuilder.build(project: p, renderSize: CGSize(width: 640, height: 320), fps: 30, light: light)
        let out = AVAssetReaderVideoCompositionOutput(videoTracks: try await built.composition.loadTracks(withMediaType: .video),
                                                      videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        out.videoComposition = built.videoComposition
        let reader = try AVAssetReader(asset: built.composition)
        reader.add(out)
        XCTAssertTrue(reader.startReading(), "\(String(describing: reader.error))")
        let pb = try XCTUnwrap(out.copyNextSampleBuffer().flatMap(CMSampleBufferGetImageBuffer), "\(String(describing: reader.error))")
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly); reader.cancelReading() }
        let line = (CVPixelBufferGetBaseAddress(pb)! + 160 * CVPixelBufferGetBytesPerRow(pb)).assumingMemoryBound(to: UInt8.self)
        return (String(describing: built.videoComposition.customVideoCompositorClass!), (8..<632).map { Int(line[$0 * 4 + channel]) })
    }

    func testTenBitsReachTheConversion() async throws {
        let name = try await ramp()
        defer { try? FileManager.default.removeItem(at: Paths.mediaURL(name)) }
        let deep = try await row(name, light: false), eight = try await row(name, light: true)
        XCTAssertTrue(deep.compositor.contains("DeepFrameCompositor"), deep.compositor)
        XCTAssertFalse(eight.compositor.contains("DeepFrameCompositor"), eight.compositor)
        let steps = Set(deep.values).count, few = Set(eight.values).count
        #if os(macOS)
        // the Mac's decoder dithers 10 bits down to 8, so the 8-bit row has more values but zigzags; the deep one only rises
        XCTAssertGreaterThan(steps, few, "deep \(steps) steps, 8 bits \(few)")
        XCTAssertTrue(zip(deep.values, deep.values.dropFirst()).allSatisfy { $0 <= $1 }, "deep row goes back")
        #else
        XCTAssertGreaterThan(steps, few + 3, "deep \(steps) steps, 8 bits \(few)")
        #endif
        // the same picture otherwise
        let a = Double(deep.values.reduce(0, +)) / Double(deep.values.count), b = Double(eight.values.reduce(0, +)) / Double(eight.values.count)
        XCTAssertEqual(a, b, accuracy: 1.5)
        // the preview's copy keeps the 10 bits too
        let copy = await Proxies.deepCopy(AVURLAsset(url: Paths.mediaURL(name)))
        let made = try XCTUnwrap(copy)
        defer { try? FileManager.default.removeItem(at: made) }
        let track = try await AVURLAsset(url: made).loadTracks(withMediaType: .video)[0]
        let (formats, range) = try await track.load(.formatDescriptions, .timeRange)
        XCTAssertTrue(CameraVideo(formats[0]).deep)
        XCTAssertEqual(range.duration.seconds, 1, accuracy: 0.05)
    }

    /// An iPhone HDR clip in a project with a Sony clip looks the same as in a project without one.
    func testHDRClipNextToALogClipKeepsItsColors() async throws {
        let hdr = try await ramp(hlg: true), sony = try await ramp()
        defer { for n in [hdr, sony] { try? FileManager.default.removeItem(at: Paths.mediaURL(n)) } }
        for channel in 0..<3 {
            let alone = try await row(hdr, filter: nil, channel: channel)
            let mixed = try await row(hdr, filter: nil, then: sony, channel: channel)
            XCTAssertFalse(alone.compositor.contains("DeepFrameCompositor"))
            XCTAssertTrue(mixed.compositor.contains("DeepFrameCompositor"))
            let off = zip(alone.values, mixed.values).map { abs($0 - $1) }.max() ?? 0
            XCTAssertLessThanOrEqual(off, 3, "channel \(channel)")
            XCTAssertGreaterThan((alone.values.max() ?? 0) - (alone.values.min() ?? 0), 100)
        }
    }

    /// The small copy of a big clip shot upright: 1080p, turned the same way and lying where a player expects it.
    func testTheCopyOfAnUprightClipStaysUpright() async throws {
        let name = try await ramp(2560, 1440, turned: true)
        defer { try? FileManager.default.removeItem(at: Paths.mediaURL(name)) }
        let copy = await Proxies.deepCopy(AVURLAsset(url: Paths.mediaURL(name)))
        let made = try XCTUnwrap(copy)
        defer { try? FileManager.default.removeItem(at: made) }
        let track = try await AVURLAsset(url: made).loadTracks(withMediaType: .video)[0]
        let (size, turn) = try await track.load(.naturalSize, .preferredTransform)
        XCTAssertEqual(size, CGSize(width: 1920, height: 1080))
        XCTAssertEqual(CGRect(origin: .zero, size: size).applying(turn), CGRect(x: 0, y: 0, width: 1080, height: 1920))
    }

    /// An ordinary clip can't trip the check for formats the phone has no decoder for.
    func testOrdinaryTenBitIsNoProblem() async throws {
        let name = try await ramp()
        defer { try? FileManager.default.removeItem(at: Paths.mediaURL(name)) }
        let why = await CameraVideo.problem(Paths.mediaURL(name))
        XCTAssertNil(why)
    }
}
