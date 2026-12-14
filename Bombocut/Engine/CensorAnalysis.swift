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
        // calmed before the area rides on it (one-frame jumps out, the shake smoothed)
        return CensorAreaTrack(file: file, t0: t0, t1: t1, anchor: anchor, box: box, samples: CensorPath.steady(samples))
    }

    /// Every pair of eyes between t0 and t1, one path each (Censor stripe): people from Vision's face landmarks
    /// (the middle of each eye's outline), cats and dogs from Vision's animal body pose (its two eye points).
    /// Other animals: Vision on the phone has no eyes for them.
    static func eyes(file: String, from t0: Double, to t1: Double,
                     progress: @escaping @Sendable (Double) -> Void,
                     isCancelled: @escaping @Sendable () -> Bool) async throws -> CensorEyeTrack {
        var frames: [(t: Double, pairs: [EyeSample])] = []
        let total = max(t1 - t0, 0.01)
        try await Analyzer.readFrames(file: file, from: t0, to: t1, maxSide: 960, rate: 10, isCancelled: isCancelled) { t, cg in
            frames.append((t, eyePairs(cg, at: t)))
            progress(min(1, (t - t0) / total))
        }
        progress(1)
        return CensorEyeTrack(file: file, t0: t0, t1: t1, eyes: CensorEyes.link(frames))
    }

    /// The eye pairs in one upright frame (normalized, top-left origin).
    static func eyePairs(_ cg: CGImage, at t: Double) -> [EyeSample] {
        let w = CGFloat(cg.width), h = CGFloat(cg.height)
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        let faces = VNDetectFaceLandmarksRequest()
        let animals = VNDetectAnimalBodyPoseRequest()
        try? handler.perform([faces, animals])
        var out: [EyeSample] = []
        func middle(_ r: VNFaceLandmarkRegion2D?) -> CGPoint? {
            guard let r, r.pointCount > 0 else { return nil }
            let pts = r.pointsInImage(imageSize: CGSize(width: w, height: h))
            let x = pts.map(\.x).reduce(0, +) / CGFloat(pts.count), y = pts.map(\.y).reduce(0, +) / CGFloat(pts.count)
            return CGPoint(x: x / w, y: 1 - y / h)
        }
        for f in faces.results ?? [] where f.confidence > 0.5 {
            guard let a = middle(f.landmarks?.leftEye), let b = middle(f.landmarks?.rightEye) else { continue }
            out.append(EyeSample(t: t, lx: Double(a.x), ly: Double(a.y), rx: Double(b.x), ry: Double(b.y)))
        }
        for o in animals.results ?? [] {
            guard let a = try? o.recognizedPoint(.leftEye), let b = try? o.recognizedPoint(.rightEye),
                  a.confidence > 0.3, b.confidence > 0.3 else { continue }
            out.append(EyeSample(t: t, lx: Double(a.location.x), ly: Double(1 - a.location.y),
                                 rx: Double(b.location.x), ry: Double(1 - b.location.y)))
        }
        return out
    }
}
