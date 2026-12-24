import AVFoundation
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
