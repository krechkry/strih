import AVFoundation
import ImageIO
import XCTest
@testable import Bombocut

/// Small videos and sounds the tests make for themselves, in the app's media folder.
enum TestMedia {
    /// Every frame looks different (a bar that moves), or all of one grey (`level`).
    static func video(seconds: Int, hevc: Bool = false, sound: Bool = false, level: Int32? = nil,
                      w: Int = 180, h: Int = 320) async throws -> String {
        let name = "test-\(UUID().uuidString).mov"
        Paths.ensure()
        let writer = try AVAssetWriter(outputURL: Paths.mediaURL(name), fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: hevc ? AVVideoCodecType.hevc : AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for k in 0..<(seconds * 30) {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(3)) }
            var b: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, try XCTUnwrap(adaptor.pixelBufferPool), &b)
            let pb = try XCTUnwrap(b)
            CVPixelBufferLockBaseAddress(pb, [])
            let row = CVPixelBufferGetBytesPerRow(pb), base = CVPixelBufferGetBaseAddress(pb)!
            memset(base, level ?? (hevc ? 90 : 40), row * h)
            if level == nil { memset(base + ((k * 5) % (h - 24)) * row, 220, row * 24) }
            CVPixelBufferUnlockBaseAddress(pb, [])
            XCTAssertTrue(adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(k), timescale: 30)))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(seconds), timescale: 1))
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
        guard sound else { return name }
        // the same picture with a sound of its own
        let both = AVMutableComposition(), t = try tone(Double(seconds), pitch: 0.05)
        defer { remove([name, t]) }
        let length = CMTimeRange(start: .zero, duration: CMTime(value: CMTimeValue(seconds), timescale: 1))
        for (f, type) in [(name, AVMediaType.video), (t, .audio)] {
            let asset = AVURLAsset(url: Paths.mediaURL(f))
            let track = try await asset.loadTracks(withMediaType: type)[0]
            try both.addMutableTrack(withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid)?.insertTimeRange(length, of: track, at: .zero)
            withExtendedLifetime(asset) {}
        }
        let joined = "test-\(UUID().uuidString).mov"
        let session = try XCTUnwrap(AVAssetExportSession(asset: both, presetName: AVAssetExportPresetPassthrough))
        try await session.export(to: Paths.mediaURL(joined), as: .mov)
        return joined
    }

    /// A disc that moves over nothing, a cut-out figure in the format the app makes them (`still`: bright, in the middle; nil: this simulator can't).
    static func cutout(seconds: Int, still: Bool = false, w: Int = 180, h: Int = 180) async throws -> String? {
        let name = "test-\(UUID().uuidString).mov"
        Paths.ensure()
        let writer = try AVAssetWriter(outputURL: Paths.mediaURL(name), fileType: .mov)
        let settings: [String: Any] = [AVVideoCodecKey: AVVideoCodecType.hevcWithAlpha, AVVideoWidthKey: w, AVVideoHeightKey: h]
        guard writer.canApply(outputSettings: settings, forMediaType: .video) else { return nil }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
        writer.add(input)
        guard writer.startWriting() else { return nil }
        writer.startSession(atSourceTime: .zero)
        for k in 0..<(seconds * 30) {
            for _ in 0..<1000 where !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(3)) }
            guard writer.status == .writing, let pool = adaptor.pixelBufferPool else { break }
            var b: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &b)
            let pb = try XCTUnwrap(b)
            CVPixelBufferLockBaseAddress(pb, [])
            let row = CVPixelBufferGetBytesPerRow(pb), base = CVPixelBufferGetBaseAddress(pb)!.assumingMemoryBound(to: UInt8.self)
            memset(base, 0, row * h)
            let cx = still ? w / 2 : w / 4 + (k * 3) % (w / 2), cy = h / 2, r = w / 5
            for y in 0..<h {
                for x in 0..<w where (x - cx) * (x - cx) + (y - cy) * (y - cy) < r * r {
                    base[y * row + x * 4] = 40
                    base[y * row + x * 4 + 1] = still ? 235 : UInt8(90 + k % 100)
                    base[y * row + x * 4 + 2] = 230
                    base[y * row + x * 4 + 3] = 255
                }
            }
            CVPixelBufferUnlockBaseAddress(pb, [])
            guard adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(k), timescale: 30)) else { break }
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(seconds), timescale: 1))
        await writer.finishWriting()
        guard writer.status == .completed else { remove([name]); return nil }
        return name
    }

    /// An animated GIF, through the app's own importer (a video layer that repeats it, see-through around the shape).
    static func gif() async throws -> (file: String, loop: Double, length: Double) {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("test-\(UUID().uuidString).gif")
        defer { try? FileManager.default.removeItem(at: u) }
        let side = 96, n = 7
        let d = try XCTUnwrap(CGImageDestinationCreateWithURL(u as CFURL, "com.compuserve.gif" as CFString, n, nil))
        for k in 0..<n {
            let c = try XCTUnwrap(CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            c.setFillColor(red: 1, green: CGFloat(k) / 8, blue: 0.2, alpha: 1)
            c.fillEllipse(in: CGRect(x: 8 + k * 6, y: 20, width: 40, height: 50))
            CGImageDestinationAddImage(d, try XCTUnwrap(c.makeImage()),
                                       [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.1]] as CFDictionary)
        }
        XCTAssertTrue(CGImageDestinationFinalize(d))
        let made = try await GifVideo.make(from: u)
        let length = try await AVURLAsset(url: made.url).load(.duration).seconds
        return (made.url.lastPathComponent, made.loop, length)
    }

    static func tone(_ seconds: Double, channels: UInt32 = 2, pitch: Float = 0.06) throws -> String {
        let name = "test-\(UUID().uuidString).m4a"
        Paths.ensure()
        let f = try AVAudioFile(forWriting: Paths.mediaURL(name), settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: channels])
        let n = AVAudioFrameCount(seconds * 48_000)
        let b = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: n))
        b.frameLength = n
        for c in 0..<Int(channels) { for i in 0..<Int(n) { b.floatChannelData![c][i] = 0.15 * sin(Float(i) * (pitch + Float(i) * 1e-7)) } }
        try f.write(from: b)
        return name
    }

    /// A copy that opens like the original, with rubbish from a quarter to three quarters of its picture or sound.
    static func damaged(_ file: String) throws -> String {
        let name = "test-\(UUID().uuidString)." + (file as NSString).pathExtension
        var d = try Data(contentsOf: Paths.mediaURL(file))
        let data = try XCTUnwrap(d.range(of: Data("mdat".utf8)))
        let size = d[(data.lowerBound - 4)..<data.lowerBound].reduce(0) { $0 << 8 | Int($1) }
        var x: UInt64 = 0x9E37_79B9_7F4A_7C15       // always the same rubbish
        for i in (data.upperBound + size / 4)..<(data.upperBound + size * 3 / 4) {
            x ^= x << 13; x ^= x >> 7; x ^= x << 17
            d[i] = UInt8(truncatingIfNeeded: x >> 32)
        }
        try d.write(to: Paths.mediaURL(name))
        return name
    }

    /// The first half of the file: a video can't be opened then, a sound still opens and breaks in the middle.
    static func half(_ file: String) throws -> String {
        let name = "test-\(UUID().uuidString)." + (file as NSString).pathExtension
        let d = try Data(contentsOf: Paths.mediaURL(file))
        try d.prefix(d.count / 2).write(to: Paths.mediaURL(name))
        return name
    }

    /// The first part of a video that has its table of contents in front, like downloads do: it opens as if it were whole.
    static func cutOff(_ file: String, keep: Double) async throws -> String {
        let whole = "test-\(UUID().uuidString).mp4", name = "test-\(UUID().uuidString).mp4"
        let s = try XCTUnwrap(AVAssetExportSession(asset: AVURLAsset(url: Paths.mediaURL(file)), presetName: AVAssetExportPresetPassthrough))
        s.shouldOptimizeForNetworkUse = true
        try await s.export(to: Paths.mediaURL(whole), as: .mp4)
        defer { remove([whole]) }
        let d = try Data(contentsOf: Paths.mediaURL(whole))
        try d.prefix(Int(Double(d.count) * keep)).write(to: Paths.mediaURL(name))
        return name
    }

    /// Not a video or sound at all, whatever its name says.
    static func rubbish(_ ext: String) throws -> String {
        let name = "test-\(UUID().uuidString)." + ext
        Paths.ensure()
        try Data((0..<5000).map { UInt8(truncatingIfNeeded: $0 * 7) }).write(to: Paths.mediaURL(name))
        return name
    }

    static func remove(_ files: [String]) {
        for f in files { try? FileManager.default.removeItem(at: Paths.mediaURL(f)) }
    }
}

/// What a project looks and sounds like, frame by frame and sample by sample, straight from the builder.
@MainActor
enum TestRender {
    /// What the frames draw from.
    static func share(_ p: Project) {
        LookStore.shared.update(p.clips)
        CutLive.shared.update(p.clips)
        StackStore.shared.update(p)
        CaptionStore.shared.update([])
        OverlayStore.shared.update(p)
    }

    /// Every frame's time and a number that differs when a single pixel does. `hdr`: the HDR export's 10-bit frames.
    static func frames(_ p: Project, fps: Double = 30, preview: Bool, hdr: Bool = false, sharing: Bool) async throws -> [(t: Double, sum: Int)] {
        share(p)
        let b = try await CompositionBuilder.build(project: p, renderSize: CGSize(width: 180, height: 320), fps: fps, preview: preview, hdr: hdr, sharing: sharing)
        let r = try AVAssetReader(asset: b.composition)
        let o = AVAssetReaderVideoCompositionOutput(videoTracks: b.composition.tracks(withMediaType: .video), videoSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: hdr ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_32BGRA])
        o.videoComposition = b.videoComposition
        r.add(o)
        XCTAssertTrue(r.startReading())
        var out: [(t: Double, sum: Int)] = []
        while let s = o.copyNextSampleBuffer() {
            guard let pb = CMSampleBufferGetImageBuffer(s) else { continue }
            CVPixelBufferLockBaseAddress(pb, .readOnly)
            var h = Hasher()
            for plane in 0..<max(1, CVPixelBufferGetPlaneCount(pb)) {
                let flat = CVPixelBufferGetPlaneCount(pb) == 0
                guard let base = flat ? CVPixelBufferGetBaseAddress(pb) : CVPixelBufferGetBaseAddressOfPlane(pb, plane) else { continue }
                let row = flat ? CVPixelBufferGetBytesPerRow(pb) : CVPixelBufferGetBytesPerRowOfPlane(pb, plane)
                let wide = flat ? CVPixelBufferGetWidth(pb) : CVPixelBufferGetWidthOfPlane(pb, plane)
                let tall = flat ? CVPixelBufferGetHeight(pb) : CVPixelBufferGetHeightOfPlane(pb, plane)
                // 4 bytes a pixel; 10 bits: 2 bytes, and 2 times 2 where the colors are
                let bytes = flat ? 4 : plane == 0 ? 2 : 4
                for y in 0..<tall { h.combine(bytes: UnsafeRawBufferPointer(start: base + y * row, count: wide * bytes)) }
            }
            CVPixelBufferUnlockBaseAddress(pb, .readOnly)
            out.append((t: s.presentationTimeStamp.seconds, sum: h.finalize()))
        }
        XCTAssertEqual(r.status, .completed, r.error?.localizedDescription ?? "")
        return out
    }

    /// The mixed sound, left and right in turn, 48 000 a second each.
    static func samples(_ p: Project, sharing: Bool = true, preview: Bool = false) async throws -> [Float] {
        let b = try await CompositionBuilder.build(project: p, renderSize: CGSize(width: 180, height: 320), fps: 30, preview: preview, sharing: sharing)
        let r = try AVAssetReader(asset: b.composition)
        let o = AVAssetReaderAudioMixOutput(audioTracks: b.composition.tracks(withMediaType: .audio), audioSettings: AutoMixAnalyzer.floatStereo)
        o.audioMix = b.audioMix
        o.audioTimePitchAlgorithm = .spectral
        r.add(o)
        XCTAssertTrue(r.startReading())
        var out: [Float] = []
        while let s = o.copyNextSampleBuffer() {
            guard let d = CMSampleBufferGetDataBuffer(s) else { continue }
            var part = [Float](repeating: 0, count: CMBlockBufferGetDataLength(d) / 4)
            _ = part.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(d, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }
            out += part
        }
        XCTAssertEqual(r.status, .completed, r.error?.localizedDescription ?? "")
        return out
    }
}
