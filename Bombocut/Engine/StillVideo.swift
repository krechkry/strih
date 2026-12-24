import AVFoundation
import CoreImage
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif
import UniformTypeIdentifiers
import VideoToolbox

/// Photos and freeze frames become short "still videos": the picture held for a minute, one frame a second.
/// Everything that works on clips (trim, speed, look, masks, transitions, export) then works on them too.
/// The clip starts 2 seconds long; drag its end to hold it longer (up to `length`).
enum StillVideo {
    static let length = 60.0
    static let defaultDuration = 2.0
    private static let maxSide: CGFloat = 3840

    /// The colors of every movie made from a picture (photos, freeze frames, GIFs in `GifVideo`): drawn in `space`,
    /// tagged with `colorTags`. `space` is the one the system itself reads a movie with these tags in, so the picture
    /// is shown just as it was. It was `FrameCompositor.videoSpace` (`itur_709`, gamma 2.4) before iOS 1.5.2 43, and
    /// players read Rec. 709 video with about 1.96: photos and freeze frames came out lighter (dark gray 34 as 52).
    /// Measured in decisions 2026-12-23. The compositor keeps `videoSpace`: it reads and writes with the same curve,
    /// so the numbers of a frame, these pictures' too, go through it unchanged.
    static let space = CGColorSpace(name: CGColorSpace.coreMedia709)!
    static let colorTags: [String: Any] = [
        AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
    ]

    static func isImage(_ url: URL) -> Bool {
        guard let t = UTType(filenameExtension: url.pathExtension.lowercased()) else { return false }
        return t.conforms(to: .image)
    }

    /// A still video from an image file (any orientation; turned upright).
    static func make(fromImageAt url: URL) async throws -> URL {
        guard let ui = UIImage(contentsOfFile: url.path), let cg = upright(ui) else {
            throw NSError(domain: "Bombocut", code: 3, userInfo: [NSLocalizedDescriptionKey: loc("This picture can't be opened.")])
        }
        return try await make(from: cg, shot: await RecordedDate.found(in: url))
    }

    /// A still video holding `image` (already upright). `dest`: where it goes (a new file in Media otherwise).
    /// `alpha`: its see-through parts stay see-through (HEVC with alpha, as GIFs in `GifVideo`).
    /// `deep`: in 10 bits, for a freeze frame of log footage: a LUT stretches it so far that 8 bits show steps.
    /// `shot`: when the picture was taken, written in the file (the VHS date reads it, `RecordedDate`; the photo itself
    /// is not kept, and a movie without it says it was made today).
    static func make(from image: CGImage, to dest: URL? = nil, alpha: Bool = false, deep: Bool = false, shot: Date? = nil) async throws -> URL {
        let w0 = CGFloat(image.width), h0 = CGFloat(image.height)
        let k = min(1, maxSide / max(w0, h0))
        let w = max(2, Int((w0 * k / 2).rounded()) * 2), h = max(2, Int((h0 * k / 2).rounded()) * 2)
        Paths.ensure()
        let out = dest ?? Paths.mediaURL("still-" + UUID().uuidString + ".mov")
        let writer = try AVAssetWriter(outputURL: out, fileType: .mov)
        if let shot { writer.metadata = [RecordedDate.stamp(shot)] }
        // HEVC above H.264's 4096 limit; both are hardware encoded
        let codec: AVVideoCodecType = alpha ? .hevcWithAlpha : max(w, h) > 4096 ? .hevc : .h264
        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: max(4_000_000, w * h * 6),
            AVVideoMaxKeyFrameIntervalKey: 5,
            AVVideoAllowFrameReorderingKey: false,
        ]
        if alpha { compression[kVTCompressionPropertyKey_TargetQualityForAlpha as String] = 1.0 }
        var settings: [String: Any] = [
            AVVideoCodecKey: codec,
            AVVideoWidthKey: w,
            AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: compression,
            AVVideoColorPropertiesKey: colorTags,
        ]
        var format = kCVPixelFormatType_32BGRA
        if deep, !alpha {
            compression[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel as String
            var fine = settings
            fine[AVVideoCodecKey] = AVVideoCodecType.hevc
            fine[AVVideoCompressionPropertiesKey] = compression
            if writer.canApply(outputSettings: fine, forMediaType: .video) {
                settings = fine
                format = kCVPixelFormatType_64RGBAHalf
            }
        }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: format,
            kCVPixelBufferWidthKey as String: w,
            kCVPixelBufferHeightKey as String: h,
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)

        guard let pool = adaptor.pixelBufferPool else { throw CocoaError(.fileWriteUnknown) }
        var buf: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buf)
        guard let pb = buf else { throw CocoaError(.fileWriteUnknown) }
        let ci = CIImage(cgImage: image).transformed(by: CGAffineTransform(scaleX: CGFloat(w) / w0, y: CGFloat(h) / h0))
        CIContext().render(ci, to: pb, bounds: CGRect(x: 0, y: 0, width: w, height: h), colorSpace: space)

        let frames = Int(length)
        for i in 0...frames {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 1))
        }
        input.finish(in: writer)
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(frames), timescale: 1))
        await writer.finishSafely()
        guard writer.status == .completed else {
            try? FileManager.default.removeItem(at: out)
            throw writer.error ?? CocoaError(.fileWriteUnknown)
        }
        return out
    }

    /// The frame of a video at `seconds` of its footage, the right way up, in the colors the edit shows it in (a
    /// freeze frame sits right next to its video).
    static func frame(of url: URL, at seconds: Double) async throws -> CGImage {
        let asset = AVURLAsset(url: url)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        // iPhone HDR: brought to Rec. 709 the way the edit does it (`CompositionBuilder`). A single frame comes out of
        // the generator in HDR's own colors, and turning those into Rec. 709 is up to 12 of 255 darker (1.5.2 43).
        var hdr = false, log = false
        if let track = try await asset.loadTracks(withMediaType: .video).first {
            let (kinds, formats) = try await track.load(.mediaCharacteristics, .formatDescriptions)
            log = formats.contains { CameraVideo($0).appleLog }
            hdr = !log && kinds.contains(.containsHDRVideo)
        }
        #if os(macOS)
        if hdr, let image = try? await asEdited(url, seconds) { return image }
        #endif
        if hdr {
            let vc = try await AVMutableVideoComposition.videoComposition(withPropertiesOf: asset)
            vc.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
            vc.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
            vc.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
            // the very moment asked for, not the nearest frame of a 30 fps clock
            vc.sourceTrackIDForFrameTiming = kCMPersistentTrackID_Invalid
            vc.frameDuration = CMTime(value: 1, timescale: 600)
            gen.videoComposition = vc
        }
        let image = try await gen.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
        // Apple Log comes out with its numbers as they were recorded, like the edit has them, but without a name for
        // their colors: read as sRGB they would change on the way into the movie
        return log ? image.copy(colorSpace: space) ?? image : image
    }

    #if os(macOS)
    /// The same through the edit's own drawing: the system's leaves a single HDR frame unturned on a Mac (`FirstFrames`).
    private static func asEdited(_ url: URL, _ seconds: Double) async throws -> CGImage {
        let info = try await Media.probe(url)
        var p = Project(name: ""), c = Clip(mediaFile: url.lastPathComponent, sourceDuration: info.duration)
        (c.outPoint, c.aspect, c.fill) = (info.duration, Double(info.size.width / max(info.size.height, 1)), true)
        c.motionBlurOn = false
        p.canvas = Canvas(ratioW: Double(info.size.width), ratioH: Double(info.size.height))
        p.clips = [c]
        let b = try await CompositionBuilder.build(project: p, renderSize: info.size, fps: 60, bare: true)
        let gen = AVAssetImageGenerator(asset: b.composition)
        gen.videoComposition = b.stills
        (gen.requestedTimeToleranceBefore, gen.requestedTimeToleranceAfter) = (.zero, .zero)
        return try await gen.image(at: CMTime(seconds: min(seconds, max(0, b.duration - 0.02)), preferredTimescale: 600)).image
    }
    #endif

    /// The image as pixels the right way up (photos carry their rotation as a flag).
    static func upright(_ ui: UIImage) -> CGImage? {
        if ui.imageOrientation == .up, let cg = ui.cgImage { return cg }
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        return UIGraphicsImageRenderer(size: ui.size, format: f).image { _ in ui.draw(at: .zero) }.cgImage
    }

    /// A clip for a still video: 2 s long, the rest of the minute there to stretch into.
    static func clip(_ video: URL, size: CGSize, duration: Double? = nil) -> Clip {
        var c = Clip(mediaFile: video.lastPathComponent, sourceDuration: length)
        c.outPoint = min(length, max(0.2, duration ?? Defaults.stillLength))
        c.still = true
        if size.height > 0 { c.aspect = size.width / size.height }
        return c
    }
}
