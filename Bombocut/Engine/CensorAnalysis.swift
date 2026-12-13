import CoreGraphics
import Vision

/// Censor Blur's analyses (iOS 1.5 09): every face in a clip, and the drawn area followed through it. Both read the
/// clip's own file on the phone (Vision), nothing leaves it.
enum CensorAnalysis {
    /// Every face between source times t0 and t1, one path each (10 looks a second, joined by `CensorFaces.link`).
    static func faces(file: String, from t0: Double, to t1: Double,
                      progress: @escaping @Sendable (Double) -> Void,
                      isCancelled: @escaping @Sendable () -> Bool) async throws -> CensorFaceTrack {
        var frames: [(t: Double, boxes: [TrackSample])] = []
        let total = max(t1 - t0, 0.01)
        try await Analyzer.readFrames(file: file, from: t0, to: t1, maxSide: 960, rate: 10, isCancelled: isCancelled) { t, cg in
            let req = VNDetectFaceRectanglesRequest()
            let handler = VNImageRequestHandler(cgImage: cg, options: [:])
            try? handler.perform([req])
            let boxes = (req.results ?? []).filter { $0.confidence > 0.5 }.map { f -> TrackSample in
                let b = f.boundingBox   // Vision: y up
                return TrackSample(t: t, x: Double(b.midX), y: Double(1 - b.midY), w: Double(b.width), h: Double(b.height))
            }
            frames.append((t, boxes))
            progress(min(1, (t - t0) / total))
        }
        progress(1)
        return CensorFaceTrack(file: file, t0: t0, t1: t1, faces: CensorFaces.link(frames))
    }

    /// The drawn box (normalized upright source, top-left origin, drawn at source time `anchor`) followed both ways
    /// from the anchor to t0 and t1 (Vision object tracking, like the clip's subject tracking).
    static func area(file: String, from t0: Double, to t1: Double, anchor: Double, box: CensorBox,
                     progress: @escaping @Sendable (Double) -> Void,
                     isCancelled: @escaping @Sendable () -> Bool) async throws -> CensorAreaTrack {
        let a = min(max(anchor, t0), t1)
        let samples = try await Analyzer.track(file: file, from: t0, to: t1, anchor: a, box: box.tidy.rect,
                                               progress: progress, isCancelled: isCancelled)
        return CensorAreaTrack(file: file, t0: t0, t1: t1, anchor: anchor, box: box, samples: samples)
    }
}
