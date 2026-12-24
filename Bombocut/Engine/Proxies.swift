@preconcurrency import AVFoundation
import Foundation
import VideoToolbox

/// Playback copies ("proxies") of heavy clips: 4K, 10-bit (HEVC Main 10, S-Log, HLG) and ProRes videos get a
/// light 1080p H.264 copy, made once in the background (one at a time) and kept in Caches. Only the editor's
/// preview plays them, so heavy footage plays smoothly; exports always read the originals. The copy keeps the
/// original's frame rate and timing, and the preview works in output pixels anyway, so nothing else changes.
/// Log footage (Sony S-Log3, Apple Log) gets a 10-bit HEVC copy instead: from 8 bits a log conversion shows steps in
/// skies and skin. Older versions made 8-bit ones of it (of Apple Log all of them, until iOS 1.6): those are made again
/// in the background, under another name, and play until the new one is done.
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
    /// Their copies were looked at this session and are as good as this version makes them.
    private var current: Set<String> = []
    private var queue: [String] = []
    private var working: String?
    private var failed: Set<String> = []

    /// The copy the preview plays for this media file, when there is one (any thread).
    nonisolated static func ready(_ file: String) -> URL? {
        guard enabled else { return nil }
        return made(file)
    }

    /// These files can be read again: a light copy of them can be made now.
    func again(_ files: Set<String>) { failed.subtract(files) }

    nonisolated private static func made(_ file: String) -> URL? {
        [deepURL(file), url(file)].first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// These media files are in the project: heavy ones without a copy get one, in this order. A copy from an older
    /// version is looked at once and made again when it has fewer bits than it should.
    func want(_ files: [String]) {
        guard Self.enabled else { return }
        for f in files where !light.contains(f) && !failed.contains(f) && working != f && !queue.contains(f) {
            if Self.ready(f) == nil || !current.contains(f) { queue.append(f) }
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
                case .made: self.current.insert(file); self.changed?()
                case .current: self.current.insert(file)
                case .notNeeded: self.light.insert(file)
                case .failed: self.failed.insert(file)
                }
                self.next()
            }
        }
    }

    enum Result { case made, current, notNeeded, failed }

    nonisolated static func make(_ file: String) async -> Result {
        let asset = AVURLAsset(url: Paths.mediaURL(file))
        let old = made(file)
        if let old, await !shallow(old, of: asset) { return .current }
        guard await heavy(asset) else { return .notNeeded }
        if let deep = await deepCopy(asset) {
            do {
                try place(deep, deepURL(file))
                return .made
            } catch {
                try? FileManager.default.removeItem(at: deep)
                return .failed
            }
        }
        // no better one can be made here: the old one goes on playing
        if old != nil { return .failed }
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPreset1920x1080) else { return .failed }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("proxy-" + UUID().uuidString + ".mov")
        do {
            try await session.export(to: tmp, as: .mov)
            try place(tmp, url(file))
            return .made
        } catch {
            try? FileManager.default.removeItem(at: tmp)
            return .failed
        }
    }

    /// The copy has 8 bits and the footage more that count.
    nonisolated private static func shallow(_ copy: URL, of asset: AVAsset) async -> Bool {
        func deep(_ a: AVAsset) async -> Bool? {
            guard let track = try? await a.loadTracks(withMediaType: .video).first,
                  let formats = try? await track.load(.formatDescriptions) else { return nil }
            return formats.contains { CameraVideo($0).deep }
        }
        guard await deep(asset) == true else { return false }
        return await deep(AVURLAsset(url: copy)) == false
    }

    nonisolated private static func place(_ made: URL, _ to: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try? fm.removeItem(at: to)
        try fm.moveItem(at: made, to: to)
    }

    /// The color matrix a video says it has.
    nonisolated private static func matrix(_ f: CMFormatDescription) -> String? {
        CMFormatDescriptionGetExtension(f, extensionKey: kCMFormatDescriptionExtension_YCbCrMatrix) as? String
    }

    /// An Apple Log picture with its numbers untouched and plain Rec. 709 written on it, so nothing on the way into the
    /// copy or out of it converts them (the Rec. 709 the editor works in would have no room for its wide colors). Only
    /// the matrix stays its own: that one just turns the numbers into red, green and blue.
    nonisolated private static func plain(_ s: CMSampleBuffer, matrix: String) -> CMSampleBuffer? {
        guard let pb = CMSampleBufferGetImageBuffer(s) else { return nil }
        CVBufferRemoveAttachment(pb, kCVImageBufferLogTransferFunctionKey)
        CVBufferRemoveAttachment(pb, kCVImageBufferCGColorSpaceKey)
        CVBufferSetAttachment(pb, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(pb, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(pb, kCVImageBufferYCbCrMatrixKey, matrix as CFString, .shouldPropagate)
        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pb, formatDescriptionOut: &format)
        guard let format else { return nil }
        var timing = CMSampleTimingInfo(duration: CMSampleBufferGetDuration(s),
                                        presentationTimeStamp: CMSampleBufferGetPresentationTimeStamp(s), decodeTimeStamp: .invalid)
        var out: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pb, formatDescription: format,
                                                 sampleTiming: &timing, sampleBufferOut: &out)
        return out
    }

    /// A 1080p HEVC copy that keeps all 10 bits, for `CameraVideo.deep` footage (nil: other footage, or it couldn't
    /// be made, then the usual copy does). Apple's export presets make 8-bit copies of it. An Apple Log copy has the
    /// same numbers as the original but no log tag (see `plain`), the clip remembers its log itself (`Clip.log`).
    nonisolated static func deepCopy(_ asset: AVAsset) async -> URL? {
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let (size, transform, range, rate, formats) = try? await track.load(
                .naturalSize, .preferredTransform, .timeRange, .nominalFrameRate, .formatDescriptions),
              formats.contains(where: { CameraVideo($0).deep }), size.width > 0, size.height > 0 else { return nil }
        let log = formats.first { CameraVideo($0).appleLog }
        let matrix = log.map { Self.matrix($0) ?? AVVideoYCbCrMatrix_ITU_R_2020 } ?? AVVideoYCbCrMatrix_ITU_R_709_2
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
                AVVideoYCbCrMatrixKey: matrix,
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
                guard writer.status == .writing, let s = log == nil ? s : plain(s, matrix: matrix),
                      into.append(s) else { fine = false; break }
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
        Folders.caches.appendingPathComponent("Proxies", isDirectory: true)
    }

    nonisolated private static let ending = ".proxy.mov", deepEnding = ".deep.proxy.mov"

    nonisolated static func url(_ file: String) -> URL { folder.appendingPathComponent(file + ending) }

    /// The 10-bit copy of log footage. A name of its own (iOS 1.6): the player may still be reading the old 8-bit one
    /// when the new one is done.
    nonisolated static func deepURL(_ file: String) -> URL { folder.appendingPathComponent(file + deepEnding) }

    /// Copies of media files that are gone (their project was deleted), and 8-bit ones that have a better one now.
    nonisolated static func tidy() {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: folder.path) else { return }
        for n in names where n.hasSuffix(ending) {
            let better = n.hasSuffix(deepEnding)
            let media = String(n.dropLast(better ? deepEnding.count : ending.count))
            let gone = !fm.fileExists(atPath: Paths.mediaURL(media).path)
            let replaced = !better && fm.fileExists(atPath: deepURL(media).path)
            if gone || replaced { try? fm.removeItem(at: folder.appendingPathComponent(n)) }
        }
    }
}
