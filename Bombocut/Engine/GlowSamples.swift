@preconcurrency import AVFoundation
import CoreImage
import Foundation

/// The colors of the footage over time, for the glow around it (`Backdrop.Kind.glow`): fifteen tiny pictures a second,
/// each of them always from the same moment of the file. A frame's glow is mixed from the ones around it
/// (`Backdrop.moments`), so it comes out the same while playing, after a jump to another place and in the export, and
/// nothing has to be remembered from the frame before.
///
/// They are read from the file in stretches of about four seconds, only where a frame asked for them (and the stretch after
/// it), the way the video itself is read: a composition of its own with the same colors, so the numbers are the ones the
/// compositor gets. The export waits for its stretch. The preview doesn't, it shows the frame's own colors until then and
/// is drawn again when they are there.
final class GlowSamples: @unchecked Sendable {
    static let shared = GlowSamples()

    /// Pictures a second, how many are read at once, and the longer side of one.
    static let rate = 15.0
    static let chunk = 64
    static let side = 20
    /// Stretches kept (one is about 110 kB).
    private static let most = 240

    /// A stretch arrived for the preview (called on the main thread).
    @MainActor static var arrived: (() -> Void)?

    struct Source: Hashable, Sendable {
        var url: URL
        /// Read for an HDR export (HLG), else in Rec. 709 like the preview and an ordinary export.
        var hdr: Bool
    }

    /// A tiny picture as it lies in the file (not turned upright), its numbers in `space`.
    struct Picture {
        var width: Int
        var height: Int
        var pixels: [Float]
        var space: CGColorSpace

        var image: CIImage {
            CIImage(bitmapData: pixels.withUnsafeBufferPointer { Data(buffer: $0) }, bytesPerRow: width * 16,
                    size: CGSize(width: width, height: height), format: .RGBAf, colorSpace: space)
        }
    }

    private struct Key: Hashable { var source: Source; var index: Int }
    private enum State { case reading(DispatchGroup), here([Int: Picture]) }
    private let lock = NSLock()
    private var states: [Key: State] = [:]
    private var used: [Key: Int] = [:]
    private var clock = 0

    /// Which pictures of the file make the colors at `local` seconds of a clip, and how much each counts (together 1).
    /// Only the part of the footage the clip shows, so a shot cut off never shines in.
    static func parts(_ retime: Retime, at local: Double, length: Double) -> [Int: Double] {
        let end: Double = max(length, 0)
        let ends = [retime.source(atLocal: 0), retime.source(atLocal: end)]
        let first = Int((min(ends[0], ends[1]) * rate - 1e-6).rounded(.up)), last = Int((max(ends[0], ends[1]) * rate + 1e-6).rounded(.down))
        guard first <= last else { return [:] }
        var out: [Int: Double] = [:]
        for m in Backdrop.moments {
            let s: Double = retime.source(atLocal: min(max(local + m.at, 0), end)) * rate
            guard s.isFinite else { continue }
            let j = Int(s.rounded(.down)), f: Double = s - s.rounded(.down)
            out[min(max(j, first), last), default: 0] += m.weight * (1 - f)
            out[min(max(j + 1, first), last), default: 0] += m.weight * f
        }
        return out
    }

    /// The colors mixed from `parts`. nil: not there (yet).
    func mixed(_ source: Source, _ parts: [Int: Double], wait: Bool) -> Picture? {
        guard let last = parts.keys.max() else { return nil }
        let wanted = Set(parts.keys.map { $0 / Self.chunk })
        var have: [Int: [Int: Picture]] = [:]
        for c in wanted.sorted() { have[c] = stretch(Key(source: source, index: c), wait: wait) }
        // the one after it, so it is there in time
        _ = stretch(Key(source: source, index: last / Self.chunk + 1), wait: false)
        guard have.count == wanted.count else { return nil }
        var out: Picture?
        var sum: Double = 0
        for (j, weight) in parts.sorted(by: { $0.key < $1.key }) where weight > 0 {
            guard let p = have[j / Self.chunk]?[j] else { continue }
            if out == nil { out = Picture(width: p.width, height: p.height, pixels: [Float](repeating: 0, count: p.pixels.count), space: p.space) }
            guard out?.pixels.count == p.pixels.count else { continue }
            let w = Float(weight)
            for i in p.pixels.indices { out!.pixels[i] += p.pixels[i] * w }
            sum += weight
        }
        guard var done = out, sum > 1e-6 else { return nil }
        if abs(sum - 1) > 1e-6 { let k = Float(1 / sum); for i in done.pixels.indices { done.pixels[i] *= k } }
        return done
    }

    func clear() {
        lock.lock()
        states = states.filter { if case .reading = $0.value { return true } else { return false } }
        lock.unlock()
    }

    private func stretch(_ k: Key, wait: Bool) -> [Int: Picture]? {
        lock.lock()
        clock += 1
        used[k] = clock
        let state = states[k]
        if case .here(let p)? = state { lock.unlock(); return p }
        let group: DispatchGroup
        if case .reading(let g)? = state { group = g } else {
            group = DispatchGroup()
            group.enter()
            states[k] = .reading(group)
            // (an export's frame stands and waits for it)
            Task.detached(priority: wait ? .userInitiated : .utility) { [self] in
                let p = await GlowReader.read(k.source, from: k.index * Self.chunk, count: Self.chunk)
                put(p, k)
                group.leave()
                if !k.source.hdr, !p.isEmpty { await MainActor.run { Self.arrived?() } }
            }
        }
        lock.unlock()
        // (a file that can't be read is an empty stretch, not a wait: this is only for a decoder that hangs)
        guard wait, group.wait(timeout: .now() + 20) == .success else { return nil }
        lock.lock()
        defer { lock.unlock() }
        if case .here(let p)? = states[k] { return p }
        return nil
    }

    private func put(_ p: [Int: Picture], _ k: Key) {
        lock.lock()
        states[k] = .here(p)
        if states.count > Self.most {
            let old = states.filter { if case .here = $0.value { return $0.key != k } else { return false } }.keys
                .sorted { (used[$0] ?? 0) < (used[$1] ?? 0) }.prefix(Self.most / 4)
            for o in old { states[o] = nil; used[o] = nil }
        }
        lock.unlock()
    }
}

/// Reads the tiny pictures: a compositor that gets the footage's frames like the real one and only makes them small.
class GlowReader: NSObject, AVVideoCompositing, @unchecked Sendable {
    class var formats: [OSType] { [kCVPixelFormatType_32BGRA] }

    private static func attributes(_ formats: [OSType]) -> [String: any Sendable] {
        [kCVPixelBufferPixelFormatTypeKey as String: formats,
         kCVPixelBufferMetalCompatibilityKey as String: true,
         kCVPixelBufferIOSurfacePropertiesKey as String: [String: Int]()]
    }
    var sourcePixelBufferAttributes: [String: any Sendable]? { Self.attributes(Self.formats) }
    var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] { Self.attributes([kCVPixelFormatType_32BGRA]) }
    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    final class Box: @unchecked Sendable {
        let hdr: Bool
        private let lock = NSLock()
        private var all: [Int: GlowSamples.Picture] = [:]
        init(hdr: Bool) { self.hdr = hdr }
        func put(_ i: Int, _ p: GlowSamples.Picture) { lock.lock(); all[i] = p; lock.unlock() }
        var pictures: [Int: GlowSamples.Picture] { lock.lock(); defer { lock.unlock() }; return all }
    }

    final class Instruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
        let timeRange: CMTimeRange
        let enablePostProcessing = false
        let containsTweening = true
        let requiredSourceTrackIDs: [NSValue]?
        let passthroughTrackID = kCMPersistentTrackID_Invalid
        let track: CMPersistentTrackID
        let first: Int
        let box: Box
        init(_ range: CMTimeRange, _ track: CMPersistentTrackID, first: Int, box: Box) {
            (timeRange, self.track, self.first, self.box) = (range, track, first, box)
            requiredSourceTrackIDs = [NSNumber(value: track)]
        }
    }

    /// Works with the numbers as they are in the frame.
    private static let context: CIContext = {
        let options: [CIContextOption: Any] = [.workingColorSpace: NSNull(), .workingFormat: CIFormat.RGBAh, .cacheIntermediates: false]
        return MTLCreateSystemDefaultDevice().map { CIContext(mtlDevice: $0, options: options) } ?? CIContext(options: options)
    }()

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        autoreleasepool {
            if let i = request.videoCompositionInstruction as? Instruction, let pb = request.sourceFrame(byTrackID: i.track) {
                let at = i.first + Int((request.compositionTime.seconds * GlowSamples.rate).rounded())
                if let p = Self.small(pb, hdr: i.box.hdr) { i.box.put(at, p) }
            }
            if let out = request.renderContext.newPixelBuffer() {
                request.finish(withComposedVideoFrame: out)
            } else {
                request.finish(with: CompositionBuilder.err("Missing frame."))
            }
        }
    }

    static func small(_ pb: CVPixelBuffer, hdr: Bool) -> GlowSamples.Picture? {
        let W = CVPixelBufferGetWidth(pb), H = CVPixelBufferGetHeight(pb)
        guard W > 1, H > 1 else { return nil }
        let k = Double(GlowSamples.side) / Double(max(W, H))
        let w = max(4, Int((Double(W) * k).rounded())), h = max(4, Int((Double(H) * k).rounded()))
        let img = Shrink.down(CIImage(cvPixelBuffer: pb, options: [.colorSpace: NSNull()]), to: (w, h))
        var px = [Float](repeating: 0, count: w * h * 4)
        px.withUnsafeMutableBytes { b in
            context.render(img, toBitmap: b.baseAddress!, rowBytes: w * 16, bounds: CGRect(x: 0, y: 0, width: w, height: h),
                           format: .RGBAf, colorSpace: nil)
        }
        return .init(width: w, height: h, pixels: px, space: hdr ? FrameCompositor.space(of: pb) : FrameCompositor.videoSpace)
    }

    /// Pictures `first` ..< `first` + `count` of a file (fewer at its end, none when it can't be read).
    static func read(_ s: GlowSamples.Source, from first: Int, count: Int) async -> [Int: GlowSamples.Picture] {
        let asset = AVURLAsset(url: s.url)
        defer { withExtendedLifetime(asset) {} }
        guard let src = try? await asset.loadTracks(withMediaType: .video).first,
              let (range, formats) = try? await src.load(.timeRange, .formatDescriptions) else { return [:] }
        let ts = CompositionBuilder.timescale, step = CMTime(value: CMTimeValue(Double(ts) / GlowSamples.rate), timescale: ts)
        var from = first
        // (footage may begin a little late in its file)
        while from < first + count, CMTimeMultiply(step, multiplier: Int32(from)) < range.start { from += 1 }
        let a = CMTimeMultiply(step, multiplier: Int32(from)), b = min(CMTimeMultiply(step, multiplier: Int32(first + count)), range.end)
        guard from < first + count, b > a else { return [:] }
        let comp = AVMutableComposition()
        guard let track = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              (try? track.insertTimeRange(CMTimeRange(start: a, end: b), of: src, at: .zero)) != nil else { return [:] }
        let box = Box(hdr: s.hdr)
        let vc = AVMutableVideoComposition()
        let deep = formats.contains { CameraVideo($0).deep }
        vc.customVideoCompositorClass = s.hdr ? WideGlowReader.self : deep ? DeepGlowReader.self : GlowReader.self
        vc.instructions = [Instruction(CMTimeRange(start: .zero, end: b - a), track.trackID, first: from, box: box)]
        vc.renderSize = CGSize(width: 32, height: 32)
        vc.frameDuration = step
        CompositionBuilder.colors(vc, hdr: s.hdr)
        guard let reader = try? AVAssetReader(asset: comp) else { return [:] }
        let out = AVAssetReaderVideoCompositionOutput(videoTracks: [track], videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        out.videoComposition = vc
        out.alwaysCopiesSampleData = false
        guard reader.canAdd(out) else { return [:] }
        reader.add(out)
        guard reader.startReading() else { return [:] }
        while out.copyNextSampleBuffer() != nil {}
        return box.pictures
    }
}

/// For an HDR export: half floats in HLG.
final class WideGlowReader: GlowReader, @unchecked Sendable {
    override class var formats: [OSType] { [kCVPixelFormatType_64RGBAHalf] }
}

/// 10-bit log footage, like `DeepFrameCompositor`.
final class DeepGlowReader: GlowReader, @unchecked Sendable {
    override class var formats: [OSType] { [kCVPixelFormatType_32BGRA, kCVPixelFormatType_64RGBAHalf] }
}
