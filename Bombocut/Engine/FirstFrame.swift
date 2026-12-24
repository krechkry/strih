import AVFoundation
import VideoToolbox

/// The colors a video file is in, when the video that is made has others.
///
/// AVFoundation turns every source frame into the colors of the composition: an iPhone's HDR into Rec. 709, and into
/// HLG everything ordinary in an HDR export. On a Mac (macOS 27) it leaves out the first frame of each track, and the
/// first one after footage of another size or colors on that track: the frame says the new colors and still has the old
/// numbers. A clip from an iPhone began with a bright flash one frame long, the picture of a paused HDR clip was too
/// bright as a whole. `FirstFrames` turns those frames the same way AVFoundation turns the rest. An iPhone does all of
/// them (iOS 27), there is nothing to do.
struct SourceColor: Hashable {
    /// nil: the file doesn't say.
    let primaries: String?, transfer: String?
    let width: Int32, height: Int32

    /// nil: the frames need no change (`hdr`: they are for an HDR export, in HLG).
    init?(_ formats: [CMFormatDescription], hdr: Bool) {
        #if os(macOS)
        guard let f = formats.first, !CameraVideo(f).appleLog else { return nil }   // (Apple Log stays as it was recorded)
        func says(_ k: CFString) -> String? { CMFormatDescriptionGetExtension(f, extensionKey: k) as? String }
        let hlg = kCVImageBufferTransferFunction_ITU_R_2100_HLG as String
        let transfer = says(kCMFormatDescriptionExtension_TransferFunction)
        let primaries = says(kCMFormatDescriptionExtension_ColorPrimaries)
        let wide = [kCVImageBufferColorPrimaries_ITU_R_2020 as String, kCVImageBufferColorPrimaries_P3_D65 as String].contains(primaries ?? "")
        let bright = [hlg, kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ as String].contains(transfer ?? "")
        guard hdr ? transfer != hlg : bright || wide else { return nil }
        let d = CMVideoFormatDescriptionGetDimensions(f)
        (self.primaries, self.transfer, width, height) = (primaries, transfer, d.width, d.height)
        #else
        return nil
        #endif
    }
}

#if os(macOS)
/// Finds the source frames AVFoundation left as they were and turns them, one of these for each compositor.
final class FirstFrames: @unchecked Sendable {
    private struct Last { var color: SourceColor; var raw: CVPixelBuffer?; var turned: CVPixelBuffer? }
    private let lock = NSLock()
    private var last: [CMPersistentTrackID: Last] = [:]
    private var session: VTPixelTransferSession?
    private let hdr: Bool

    init(hdr: Bool) { self.hdr = hdr }

    /// `alone`: the frame is asked for on its own (an image generator), so it always is a first one.
    func frame(_ pb: CVPixelBuffer, _ track: CMPersistentTrackID, _ color: SourceColor?, alone: Bool) -> CVPixelBuffer {
        guard let color, Self.happens else { return pb }
        lock.lock()
        defer { lock.unlock() }
        if let l = last[track], l.color == color {
            // (the same frame again: a video with more frames a second than the footage, a held picture)
            if let raw = l.raw, raw === pb { return l.turned ?? pb }
            if !alone { return pb }
        }
        let new = turn(pb, color)
        last[track] = Last(color: color, raw: pb, turned: new)
        return new ?? pb
    }

    private func turn(_ pb: CVPixelBuffer, _ color: SourceColor) -> CVPixelBuffer? {
        if session == nil {
            VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &session)
            guard let session else { return nil }
            func set(_ k: CFString, _ v: CFString) { VTSessionSetProperty(session, key: k, value: v) }
            set(kVTPixelTransferPropertyKey_DestinationColorPrimaries, hdr ? kCVImageBufferColorPrimaries_ITU_R_2020 : kCVImageBufferColorPrimaries_ITU_R_709_2)
            set(kVTPixelTransferPropertyKey_DestinationTransferFunction, hdr ? kCVImageBufferTransferFunction_ITU_R_2100_HLG : kCVImageBufferTransferFunction_ITU_R_709_2)
            set(kVTPixelTransferPropertyKey_DestinationYCbCrMatrix, hdr ? kCVImageBufferYCbCrMatrix_ITU_R_2020 : kCVImageBufferYCbCrMatrix_ITU_R_709_2)
        }
        guard let session else { return nil }
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, CVPixelBufferGetWidth(pb), CVPixelBufferGetHeight(pb), CVPixelBufferGetPixelFormatType(pb),
                            [kCVPixelBufferMetalCompatibilityKey: true, kCVPixelBufferIOSurfacePropertiesKey: [String: Int]()] as CFDictionary, &made)
        guard let new = made else { return nil }
        // it says what it should be, not what it is
        // (about a file that doesn't say the system guesses: a small picture is in the colors of old television)
        let old = CVBufferCopyAttachment(pb, kCVImageBufferYCbCrMatrixKey, nil) as? String == kCVImageBufferYCbCrMatrix_ITU_R_601_4 as String
        let guess = (old ? kCVImageBufferColorPrimaries_SMPTE_C : kCVImageBufferColorPrimaries_ITU_R_709_2) as String
        let keys = [(kCVImageBufferColorPrimariesKey, color.primaries ?? guess), (kCVImageBufferTransferFunctionKey, color.transfer ?? kCVImageBufferTransferFunction_ITU_R_709_2 as String)]
        let says = keys.map { CVBufferCopyAttachment(pb, $0.0, nil) }
        CVBufferPropagateAttachments(pb, new)
        for (k, v) in keys { CVBufferSetAttachment(pb, k, v as CFString, .shouldPropagate) }
        let went = VTPixelTransferSessionTransferImage(session, from: pb, to: new) == noErr
        for ((k, _), v) in zip(keys, says) { if let v { CVBufferSetAttachment(pb, k, v, .shouldPropagate) } }
        return went ? new : nil
    }

    // MARK: Whether this system does it

    /// (asked by `look` before anything is drawn)
    private(set) nonisolated(unsafe) static var happens = false

    /// Tried once on a white picture: another macOS may do what the iPhone does.
    static func look() async { await Trial.shared.look() }

    private actor Trial {
        static let shared = Trial()
        private var task: Task<Void, Never>?
        func look() async {
            if task == nil {
                task = Task {
                    let v = (try? await Self.whites()) ?? []
                    FirstFrames.happens = v.count > 1 && v[0] > 0.9 && v[1] < 0.9
                }
            }
            await task?.value
        }

        /// What plain white of an ordinary video comes in as in an HDR composition, for its first two frames (it is 0.75).
        private static func whites() async throws -> [Float] {
            guard let c = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0, space: StillVideo.space,
                                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return [] }
            c.setFillColor(gray: 1, alpha: 1)
            c.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
            guard let image = c.makeImage() else { return [] }
            let u = FileManager.default.temporaryDirectory.appendingPathComponent("white-\(UUID().uuidString).mov")
            defer { try? FileManager.default.removeItem(at: u) }
            _ = try await StillVideo.make(from: image, to: u)
            let asset = AVURLAsset(url: u), comp = AVMutableComposition()
            defer { withExtendedLifetime(asset) {} }
            guard let src = try await asset.loadTracks(withMediaType: .video).first,
                  let t = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { return [] }
            let long = CMTimeRange(start: .zero, duration: CMTime(value: 3, timescale: 1))
            try t.insertTimeRange(long, of: src, at: .zero)
            let one = AVMutableVideoCompositionInstruction()
            one.timeRange = long
            one.layerInstructions = [AVMutableVideoCompositionLayerInstruction(assetTrack: t)]
            let vc = AVMutableVideoComposition()
            vc.customVideoCompositorClass = Through.self
            (vc.instructions, vc.renderSize, vc.frameDuration) = ([one], CGSize(width: 64, height: 64), CMTime(value: 1, timescale: 1))
            vc.colorPrimaries = AVVideoColorPrimaries_ITU_R_2020
            vc.colorTransferFunction = AVVideoTransferFunction_ITU_R_2100_HLG
            vc.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_2020
            let out = AVAssetReaderVideoCompositionOutput(videoTracks: [t], videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_64RGBAHalf])
            out.videoComposition = vc
            let r = try AVAssetReader(asset: comp)
            r.add(out)
            guard r.startReading() else { return [] }
            defer { r.cancelReading() }
            var v: [Float] = []
            while v.count < 2, let pb = out.copyNextSampleBuffer().flatMap(CMSampleBufferGetImageBuffer) {
                CVPixelBufferLockBaseAddress(pb, .readOnly)
                if let base = CVPixelBufferGetBaseAddress(pb) { v.append(Float((base + 32 * CVPixelBufferGetBytesPerRow(pb)).assumingMemoryBound(to: Float16.self)[32 * 4])) }
                CVPixelBufferUnlockBaseAddress(pb, .readOnly)
            }
            return v
        }
    }

    /// Hands the source frame on as it came.
    private final class Through: NSObject, AVVideoCompositing, @unchecked Sendable {
        private let asks: [String: any Sendable] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_64RGBAHalf,
                                                    kCVPixelBufferIOSurfacePropertiesKey as String: [String: Int]()]
        var sourcePixelBufferAttributes: [String: any Sendable]? { asks }
        var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] { asks }
        var supportsHDRSourceFrames: Bool { true }
        var supportsWideColorSourceFrames: Bool { true }
        func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}
        func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
            if let id = request.sourceTrackIDs.first?.int32Value, let pb = request.sourceFrame(byTrackID: id) { request.finish(withComposedVideoFrame: pb) }
            else { request.finish(with: CocoaError(.fileReadUnknown)) }
        }
    }
}
#endif
