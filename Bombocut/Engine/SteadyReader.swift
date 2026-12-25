import Accelerate
import AVFoundation
import CoreImage

/// Every frame of a clip as a small gray picture for the tracker, straight from the decoder's brightness plane (no
/// color, no Core Image: that would be most of the work).
enum SteadyReader {
    /// The longer side of the measured picture.
    static let side = 960

    /// Reads `out` (already added to `reader`, which is not started) to its end and measures it.
    /// `lines`: the frames come straight from a camera. `cuts`: moments where another shot starts.
    static func measure(_ reader: AVAssetReader, _ out: AVAssetReaderOutput, orientation: CGImagePropertyOrientation = .up,
                        lines: Bool = true, cuts: [Double] = [], from t0: Double, to t1: Double,
                        progress: (Double) -> Void = { _ in }, isCancelled: () -> Bool = { false }) throws -> StabMotion? {
        out.alwaysCopiesSampleData = false
        guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadUnknown) }
        var measure: SteadyMeasure?
        var small = Plane(), last = -Double.infinity
        var size = (w: 0, h: 0)
        while let sb = out.copyNextSampleBuffer() {
            if isCancelled() { reader.cancelReading(); throw CancellationError() }
            let t = sb.presentationTimeStamp.seconds
            guard t.isFinite, t > last + 1e-5, let pb = CMSampleBufferGetImageBuffer(sb) else { continue }
            try autoreleasepool {
                let W = CVPixelBufferGetWidth(pb), H = CVPixelBufferGetHeight(pb)
                guard W > 32, H > 32 else { return }
                let k = min(1, Double(side) / Double(max(W, H)))
                let w = max(32, Int((Double(W) * k).rounded())), h = max(32, Int((Double(H) * k).rounded()))
                let turned = orientation == .left || orientation == .right
                if measure == nil {
                    size = (w, h)
                    measure = SteadyMeasure(w: turned ? h : w, h: turned ? w : h)
                }
                guard size == (w, h), let m = measure else { return }
                guard small.load(pb, w: w, h: h) else { throw CocoaError(.fileReadUnknown) }
                let cut = cuts.contains { $0 > last + 1e-4 && $0 <= t + 1e-4 }
                m.add(t, cut: cut) { small.write(to: $0, orientation) }
                last = t
            }
            progress(min(1, max(0, (t - t0) / max(t1 - t0, 0.01))))
        }
        if reader.status == .failed { throw reader.error ?? CocoaError(.fileReadUnknown) }
        return measure?.finish(lines: lines, flipped: orientation == .down || orientation == .left)
    }

    /// What to ask the decoder for: ten bits when the footage has them (LOG keeps its shades in the last bits).
    static func settings(deep: Bool) -> [String: Any] {
        [kCVPixelBufferPixelFormatTypeKey as String: deep ? kCVPixelFormatType_420YpCbCr10BiPlanarFullRange
                                                          : kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
    }

    static func isDeep(_ f: CMFormatDescription) -> Bool {
        let e = CMFormatDescriptionGetExtension(f, extensionKey: kCMFormatDescriptionExtension_BitsPerComponent)
        return ((e as? NSNumber)?.intValue ?? 8) > 8
    }

    /// The brightness of a frame, made smaller.
    struct Plane {
        private var eight: [UInt8] = [], sixteen: [UInt16] = []
        private var w = 0, h = 0
        private var deep = false

        mutating func load(_ pb: CVPixelBuffer, w: Int, h: Int) -> Bool {
            CVPixelBufferLockBaseAddress(pb, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
            self.w = w
            self.h = h
            let f = CVPixelBufferGetPixelFormatType(pb)
            if f == kCVPixelFormatType_32BGRA { return loadBGRA(pb) }
            guard CVPixelBufferIsPlanar(pb), let base = CVPixelBufferGetBaseAddressOfPlane(pb, 0) else { return false }
            var src = vImage_Buffer(data: base, height: vImagePixelCount(CVPixelBufferGetHeightOfPlane(pb, 0)),
                                    width: vImagePixelCount(CVPixelBufferGetWidthOfPlane(pb, 0)),
                                    rowBytes: CVPixelBufferGetBytesPerRowOfPlane(pb, 0))
            deep = f == kCVPixelFormatType_420YpCbCr10BiPlanarFullRange || f == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
            if deep {
                if sixteen.count != w * h { sixteen = [UInt16](repeating: 0, count: w * h) }
                return sixteen.withUnsafeMutableBytes { p in
                    var dst = vImage_Buffer(data: p.baseAddress!, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w * 2)
                    return vImageScale_Planar16U(&src, &dst, nil, vImage_Flags(kvImageNoFlags)) == kvImageNoError
                }
            }
            if eight.count != w * h { eight = [UInt8](repeating: 0, count: w * h) }
            return eight.withUnsafeMutableBytes { p in
                var dst = vImage_Buffer(data: p.baseAddress!, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w)
                return vImageScale_Planar8(&src, &dst, nil, vImage_Flags(kvImageNoFlags)) == kvImageNoError
            }
        }

        /// A composed picture (a Stack): its green, which is most of the brightness.
        private mutating func loadBGRA(_ pb: CVPixelBuffer) -> Bool {
            guard let base = CVPixelBufferGetBaseAddress(pb)?.assumingMemoryBound(to: UInt8.self) else { return false }
            deep = false
            if eight.count != w * h { eight = [UInt8](repeating: 0, count: w * h) }
            let W = CVPixelBufferGetWidth(pb), H = CVPixelBufferGetHeight(pb), row = CVPixelBufferGetBytesPerRow(pb)
            for y in 0..<h {
                let sy = min(H - 1, y * H / h)
                for x in 0..<w { eight[y * w + x] = base[sy * row + min(W - 1, x * W / w) * 4 + 1] }
            }
            return true
        }

        /// 0...255, turned upright, row 0 on top.
        func write(to o: UnsafeMutablePointer<Float>, _ orientation: CGImagePropertyOrientation) {
            func put<T: BinaryInteger>(_ p: UnsafePointer<T>, _ k: Float) {
                switch orientation {
                case .right:    // turned a quarter clockwise to be upright
                    for y in 0..<w { for x in 0..<h { o[y * h + x] = Float(p[(h - 1 - x) * w + y]) * k } }
                case .left:
                    for y in 0..<w { for x in 0..<h { o[y * h + x] = Float(p[x * w + (w - 1 - y)]) * k } }
                case .down:
                    for i in 0..<(w * h) { o[i] = Float(p[w * h - 1 - i]) * k }
                default:
                    for i in 0..<(w * h) { o[i] = Float(p[i]) * k }
                }
            }
            if deep {
                sixteen.withUnsafeBufferPointer { put($0.baseAddress!, 255.0 / 65472.0) }
            } else {
                eight.withUnsafeBufferPointer { put($0.baseAddress!, 1) }
            }
        }
    }
}
