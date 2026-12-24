import AVFoundation
import Foundation
import VideoToolbox

/// Reading and writing video for the comparison.
public enum Clip {
    /// Frames of a clip from `start`, `count` of them, turned the way it plays. HDR phone clips come as normal
    /// (Rec.709) colours. Nothing is ever written next to the source.
    public static func frames(_ file: URL, start: Double, count: Int, each: (Int, Picture) throws -> Void) throws {
        let asset = AVURLAsset(url: file)
        guard let track = Clip.wait({ try? await asset.loadTracks(withMediaType: .video).first }) else { throw Trouble("bez obrazu: \(file.lastPathComponent)") }
        let turn: CGAffineTransform = Clip.wait { (try? await track.load(.preferredTransform)) ?? .identity }
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 60000), duration: .positiveInfinity)
        var settings: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_64RGBAHalf]
        if Clip.isHDR(track) {
            settings[AVVideoColorPropertiesKey] = [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                                   AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                                   AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]
        }
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        out.alwaysCopiesSampleData = false
        reader.add(out)
        guard reader.startReading() else { throw reader.error ?? Trouble("nejde číst \(file.lastPathComponent)") }
        var i = 0
        while i < count, let s = out.copyNextSampleBuffer() {
            guard let b = CMSampleBufferGetImageBuffer(s) else { continue }
            var p = Picture(b)
            if turn.b == 1, turn.c == -1 { p = p.turned(clockwise: true) }
            else if turn.b == -1, turn.c == 1 { p = p.turned(clockwise: false) }
            else if turn.a == -1, turn.d == -1 { p = p.turned(clockwise: true).turned(clockwise: true) }
            try each(i, p)
            i += 1
        }
        reader.cancelReading()
        if i == 0 { throw Trouble("žádný snímek v \(file.lastPathComponent) od \(start) s") }
    }

    public static func fps(_ file: URL) -> Double {
        let asset = AVURLAsset(url: file)
        return Clip.wait {
            guard let t = try? await asset.loadTracks(withMediaType: .video).first else { return 30 }
            return Double((try? await t.load(.nominalFrameRate)) ?? 30)
        }
    }

    static func isHDR(_ track: AVAssetTrack) -> Bool {
        let list: [CMFormatDescription] = Clip.wait { (try? await track.load(.formatDescriptions)) ?? [] }
        guard let f = list.first, let t = CMFormatDescriptionGetExtension(f, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String else { return false }
        return t == kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String || t == kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String
    }

    private final class Box<T>: @unchecked Sendable { var value: T? }

    static func wait<T>(_ work: @escaping @Sendable () async -> T) -> T {
        let done = DispatchSemaphore(value: 0), box = Box<T>()
        Task.detached { box.value = await work(); done.signal() }
        done.wait()
        return box.value!
    }

    /// Writes pictures as H.264 (small sizes for the "badly compressed" test, or a good one for watching).
    public final class Writer {
        private let writer: AVAssetWriter, input: AVAssetWriterInput, adaptor: AVAssetWriterInputPixelBufferAdaptor
        private let fps: Double
        private var n = 0

        public init(_ file: URL, w: Int, h: Int, fps: Double, kbps: Int) throws {
            try? FileManager.default.removeItem(at: file)
            writer = try AVAssetWriter(outputURL: file, fileType: .mp4)
            writer.shouldOptimizeForNetworkUse = true
            input = AVAssetWriterInput(mediaType: .video, outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
                AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                            AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                            AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
                AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: kbps * 1000, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel],
            ])
            adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]])
            writer.add(input)
            self.fps = fps
            writer.startWriting()
            writer.startSession(atSourceTime: .zero)
        }

        public func add(_ image: CGImage) throws {
            while !input.isReadyForMoreMediaData { usleep(2000) }
            var b: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &b)
            guard let b else { throw Trouble("bez místa na snímek") }
            CVPixelBufferLockBaseAddress(b, [])
            let c = CGContext(data: CVPixelBufferGetBaseAddress(b), width: CVPixelBufferGetWidth(b), height: CVPixelBufferGetHeight(b),
                              bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b), space: Picture.space,
                              bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            c.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            CVPixelBufferUnlockBaseAddress(b, [])
            adaptor.append(b, withPresentationTime: CMTime(value: CMTimeValue(Double(n) * 60000 / fps), timescale: 60000))
            n += 1
        }

        public func finish() throws {
            input.markAsFinished()
            let done = DispatchSemaphore(value: 0)
            writer.finishWriting { done.signal() }
            done.wait()
            if writer.status != .completed { throw writer.error ?? Trouble("video se nezapsalo") }
        }
    }

    /// The frames after a trip through a small H.264 file, like a video downloaded from a social network.
    public static func squeezed(_ list: [Picture], fps: Double, kbps: Int, temp: URL) throws -> [Picture] {
        let file = temp.appendingPathComponent("squeezed-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: file) }
        let out = try Writer(file, w: list[0].w, h: list[0].h, fps: fps, kbps: kbps)
        for p in list { try out.add(p.cgImage) }
        try out.finish()
        var back: [Picture] = []
        try frames(file, start: 0, count: list.count) { _, p in back.append(p) }
        return back
    }
}
