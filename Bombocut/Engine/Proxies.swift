@preconcurrency import AVFoundation
import Foundation
import VideoToolbox

/// Playback copies ("proxies") of heavy clips: 4K, 10-bit (HEVC Main 10, S-Log, HLG) and ProRes videos get a
/// light 1080p H.264 copy, made once in the background (one at a time) and kept in Caches. Only the editor's
/// preview plays them, so heavy footage plays smoothly; exports always read the originals. The copy keeps the
/// original's frame rate and timing, and the preview works in output pixels anyway, so nothing else changes.
/// 10-bit footage in plain colors (Sony S-Log3) gets a 10-bit HEVC copy instead: from 8 bits a log conversion shows
/// steps in skies and skin.
/// Settings > Playback > Smooth playback (on by default) turns them off.
@MainActor
final class Proxies {
    static let shared = Proxies()

    nonisolated static let settingKey = "smoothPlayback"
    nonisolated static var enabled: Bool { UserDefaults.standard.object(forKey: settingKey) as? Bool ?? true }

    /// Called when a new copy is ready (the editor builds its preview again to play it, once it isn't playing).
    var changed: (() -> Void)?
    /// While the preview plays no new copy is started (making one needs the video decoders too).
    var playing = false {
        didSet { if !playing { next() } }
    }

    /// Checked this session and light enough to play as they are.
    private var light: Set<String> = []
    private var queue: [String] = []
    private var working: String?
    private var failed: Set<String> = []

    /// The copy the preview plays for this media file, when there is one (any thread).
    nonisolated static func ready(_ file: String) -> URL? {
        guard enabled else { return nil }
        let u = url(file)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    /// These media files are in the project: heavy ones without a copy get one, in this order.
    func want(_ files: [String]) {
        guard Self.enabled else { return }
        for f in files where !light.contains(f) && !failed.contains(f) && working != f && !queue.contains(f) {
            if Self.ready(f) == nil { queue.append(f) }
        }
        next()
    }

    private func next() {
        guard working == nil, !playing, !queue.isEmpty else { return }
        let file = queue.removeFirst()
        working = file
        Task.detached(priority: .utility) {
            let result = await Proxies.make(file)
            await MainActor.run {
                self.working = nil
                switch result {
                case .made: self.changed?()
                case .notNeeded: self.light.insert(file)
                case .failed: self.failed.insert(file)
                }
                self.next()
            }
        }
    }

    enum Result { case made, notNeeded, failed }

    nonisolated static func make(_ file: String) async -> Result {
        let asset = AVURLAsset(url: Paths.mediaURL(file))
        guard await heavy(asset) else { return .notNeeded }
        if let deep = await deepCopy(asset) {
            do {
                try place(deep, file)
                return .made
            } catch {
                try? FileManager.default.removeItem(at: deep)
                return .failed
            }
        }
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPreset1920x1080) else { return .failed }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("proxy-" + UUID().uuidString + ".mov")
        do {
            try await session.export(to: tmp, as: .mov)
            try place(tmp, file)
            return .made
        } catch {
            try? FileManager.default.removeItem(at: tmp)
            return .failed
        }
    }

    nonisolated private static func place(_ made: URL, _ file: String) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try? fm.removeItem(at: url(file))
        try fm.moveItem(at: made, to: url(file))
    }

    /// A 1080p HEVC copy that keeps all 10 bits, for `CameraVideo.deep` footage (nil: other footage, or it couldn't
    /// be made, then the usual copy does). Apple's export presets make 8-bit copies of it.
    nonisolated static func deepCopy(_ asset: AVAsset) async -> URL? {
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let (size, transform, range, rate, formats) = try? await track.load(
                .naturalSize, .preferredTransform, .timeRange, .nominalFrameRate, .formatDescriptions),
              formats.contains(where: { CameraVideo($0).deep }), size.width > 0, size.height > 0 else { return nil }
        // through a composition, so the copy starts and ends where the clip does (edit lists are worked in)
        let whole = AVMutableComposition()
        guard let line = whole.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              (try? line.insertTimeRange(range, of: track, at: range.start)) != nil,
              let reader = try? AVAssetReader(asset: whole) else { return nil }
        let out = AVAssetReaderTrackOutput(track: line, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Int](),
        ])
        out.alwaysCopiesSampleData = false
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("proxy-" + UUID().uuidString + ".mov")
        guard reader.canAdd(out), let writer = try? AVAssetWriter(outputURL: tmp, fileType: .mov) else { return nil }
        reader.add(out)
        let k = min(1, 1920 / max(size.width, size.height))
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: Canvas.even(size.width * k),
            AVVideoHeightKey: Canvas.even(size.height * k),
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main10_AutoLevel as String,
                AVVideoAverageBitRateKey: Int(16_000_000 * max(1, Double(rate) / 30)),
                AVVideoMaxKeyFrameIntervalDurationKey: 0.5,
            ],
        ]
        guard writer.canApply(outputSettings: settings, forMediaType: .video) else { return nil }
        let into = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        // the turn stays, its shift goes by the smaller picture
        into.transform = CGAffineTransform(a: transform.a, b: transform.b, c: transform.c, d: transform.d,
                                           tx: transform.tx * k, ty: transform.ty * k)
        into.expectsMediaDataInRealTime = false
        guard writer.canAdd(into) else { return nil }
        writer.add(into)
        var fine = reader.startReading() && writer.startWriting()
        if fine {
            writer.startSession(atSourceTime: .zero)
            while let s = out.copyNextSampleBuffer() {
                guard CMSampleBufferGetImageBuffer(s) != nil else { continue }
                while !into.isReadyForMoreMediaData, writer.status == .writing { try? await Task.sleep(for: .milliseconds(4)) }
                guard writer.status == .writing, into.append(s) else { fine = false; break }
            }
            fine = fine && reader.status == .completed
        }
        guard fine else {
            reader.cancelReading()
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: tmp)
            return nil
        }
        into.markAsFinished()
        writer.endSession(atSourceTime: range.end)
        await writer.finishWriting()
        guard writer.status == .completed else {
            try? FileManager.default.removeItem(at: tmp)
            return nil
        }
        return tmp
    }

    /// Bigger than 1080p (long side over 2000 px), ProRes, or camera footage with more than 8 bits per channel
    /// (S-Log and other 10-bit files; the iPhone's own 1080p HDR plays fine and gets no copy).
    nonisolated static func heavy(_ asset: AVAsset) async -> Bool {
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let (size, formats) = try? await track.load(.naturalSize, .formatDescriptions) else { return false }
        // Mac: the media engine decodes up to 4K by itself (six 4K layers without a dropped frame, docs/mac.md
        // "Audit 1.5.2"), so a copy would only cost time, room on the disk and sharpness
        if Device.mac, max(abs(size.width), abs(size.height)) <= 4200, !formats.isEmpty,
           formats.allSatisfy({ VTIsHardwareDecodeSupported(CMFormatDescriptionGetMediaSubType($0)) }) { return false }
        if max(abs(size.width), abs(size.height)) > 2000 { return true }
        let proRes: Set<FourCharCode> = [
            kCMVideoCodecType_AppleProRes422, kCMVideoCodecType_AppleProRes422HQ, kCMVideoCodecType_AppleProRes422LT,
            kCMVideoCodecType_AppleProRes422Proxy, kCMVideoCodecType_AppleProRes4444, kCMVideoCodecType_AppleProRes4444XQ,
            kCMVideoCodecType_AppleProResRAW, kCMVideoCodecType_AppleProResRAWHQ,
        ]
        let hdr: Set<String> = [kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String,
                                kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String]
        for f in formats {
            if proRes.contains(CMFormatDescriptionGetMediaSubType(f)) { return true }
            let bits = CameraVideo(f).bits
            let transfer = CMFormatDescriptionGetExtension(f, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String
            if bits > 8 && !hdr.contains(transfer ?? "") { return true }
        }
        return false
    }

    // MARK: Files

    nonisolated static var folder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Proxies", isDirectory: true)
    }

    nonisolated static func url(_ file: String) -> URL { folder.appendingPathComponent(file + ".proxy.mov") }

    /// Copies of media files that are gone (their project was deleted).
    nonisolated static func tidy() {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: folder.path) else { return }
        for n in names where n.hasSuffix(".proxy.mov") {
            let media = String(n.dropLast(".proxy.mov".count))
            if !fm.fileExists(atPath: Paths.mediaURL(media).path) { try? fm.removeItem(at: folder.appendingPathComponent(n)) }
        }
    }
}
