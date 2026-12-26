import AVFoundation
import CoreImage
import Vision

/// Reads a clip's frames and measures camera shake (stabilization) or follows an object (tracking) with Vision.
enum Analyzer {
    private static let ctx = CIContext(options: [.cacheIntermediates: false])

    /// Where frames come from: a clip's file (source time), or a Stack's picture (its clips as they play, without
    /// the Stack's own layer, on Stack time).
    enum Source {
        case file(String)
        case stack(Project, UUID)
    }

    /// Calls `frame` with upright, downscaled frames between t0 and t1, about `rate` per second.
    static func readFrames(file: String, from t0: Double, to t1: Double, maxSide: CGFloat, rate: Double,
                                   isCancelled: () -> Bool, frame: (Double, CGImage) throws -> Void) async throws {
        try await readFrames(.file(file), from: t0, to: t1, maxSide: maxSide, rate: rate, isCancelled: isCancelled, frame: frame)
    }

    private static func readFrames(_ source: Source, from t0: Double, to t1: Double, maxSide: CGFloat, rate: Double,
                                   isCancelled: () -> Bool, frame: (Double, CGImage) throws -> Void) async throws {
        let reader: AVAssetReader
        let out: AVAssetReaderOutput
        var orientation = CGImagePropertyOrientation.up
        switch source {
        case .file(let file):
            let asset = AVURLAsset(url: Paths.mediaURL(file))
            guard let track = try await asset.loadTracks(withMediaType: .video).first else {
                throw CompositionBuilder.err("No video in this clip.")
            }
            let pref = try await track.load(.preferredTransform)
            reader = try AVAssetReader(asset: asset)
            out = AVAssetReaderTrackOutput(track: track, outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
            ])
            orientation = FrameCompositor.orientation(for: pref)
        case .stack(let project, let id):
            guard let sub = stackProject(project, id) else { throw CompositionBuilder.err("Could not read the stack.") }
            (reader, out) = try await stackReader(sub, maxSide: maxSide, fps: 30)
        }
        reader.timeRange = try await range(of: source, in: reader, from: t0, to: t1, scale: 600)
        reader.add(out)
        guard reader.startReading() else { throw reader.error ?? CompositionBuilder.err("Could not read the clip.") }
        var next = t0
        while let sb = out.copyNextSampleBuffer() {
            if isCancelled() {
                reader.cancelReading()
                throw CancellationError()
            }
            let t = sb.presentationTimeStamp.seconds
            guard t + 1e-4 >= next, let pb = CMSampleBufferGetImageBuffer(sb) else { continue }
            next = t + 1 / rate
            try autoreleasepool {
                var img = CIImage(cvPixelBuffer: pb).oriented(orientation)
                let e = img.extent
                let s = min(1, maxSide / max(e.width, e.height))
                img = img.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
                    .transformed(by: CGAffineTransform(scaleX: s, y: s))
                guard let cg = ctx.createCGImage(img, from: img.extent) else { return }
                try frame(t, cg)
            }
        }
        if reader.status == .failed { throw reader.error ?? CompositionBuilder.err("Reading failed.") }
    }

    /// Just a Stack's clips, from 0 (no way in from the clip before it, nothing on top).
    static func stackProject(_ p: Project, _ id: UUID) -> Project? {
        guard let st = p.stacks.first(where: { $0.id == id }), let r = p.stackRange(st) else { return nil }
        var sub = p
        sub.clips = Array(p.clips[r])
        sub.clips[0].cut = nil
        sub.overlays = []
        sub.audio = []
        sub.captionTracks = []
        sub.stacks = [st]
        return sub
    }

    /// Stack times where one of its shots cuts to the next (tracking and shake measuring start over there).
    static func stackCuts(_ p: Project, _ id: UUID) -> [Double] {
        guard let sub = stackProject(p, id) else { return [] }
        return Array(sub.clipStarts.dropFirst())
    }

    /// One upright frame of a source at time t.
    static func frame(_ source: Source, at t: Double, maxSide: CGFloat = 1024) async throws -> CGImage {
        if case .file(let f) = source { return try await still(file: f, at: t, maxSide: maxSide) }
        var got: CGImage?
        try await readFrames(source, from: max(0, t - 0.02), to: t + 0.1, maxSide: maxSide, rate: 60,
                             isCancelled: { false }) { _, cg in if got == nil { got = cg } }
        guard let got else { throw CompositionBuilder.err("Could not read the frame.") }
        return got
    }

    /// What the camera did on every frame, for the stabilizer (iOS 1.6 01). `cuts`: times where the picture cuts to
    /// another shot (nothing is measured across them).
    static func cameraMotion(_ source: Source, from t0: Double, to t1: Double, cuts: [Double] = [],
                             progress: @escaping @Sendable (Double) -> Void,
                             isCancelled: @escaping @Sendable () -> Bool) async throws -> StabMotion {
        let reader: AVAssetReader, out: AVAssetReaderOutput
        var orientation = CGImagePropertyOrientation.up, camera = true
        // a bit more on both sides: the clip may start in the middle of a frame
        var from = max(0, t0 - 0.1), to = t1 + 0.1
        switch source {
        case .file(let file):
            let asset = AVURLAsset(url: Paths.mediaURL(file))
            guard let track = try await asset.loadTracks(withMediaType: .video).first else {
                throw CompositionBuilder.err("No video in this clip.")
            }
            let (pref, formats) = try await track.load(.preferredTransform, .formatDescriptions)
            reader = try AVAssetReader(asset: asset)
            out = AVAssetReaderTrackOutput(track: track, outputSettings: SteadyReader.settings(deep: formats.contains(where: SteadyReader.isDeep)))
            orientation = FrameCompositor.orientation(for: pref)
        case .stack(let project, let id):
            guard let sub = stackProject(project, id) else { throw CompositionBuilder.err("Could not read the stack.") }
            // as the preview and a usual export show it; twice as often when there is quicker footage in it
            var quick = false
            for file in Set(sub.footage.map(\.mediaFile)) where !quick {
                let track = try? await AVURLAsset(url: Paths.mediaURL(file)).loadTracks(withMediaType: .video).first
                quick = ((try? await track?.load(.nominalFrameRate)) ?? 0) > 35
            }
            let (r, v) = try await stackReader(sub, maxSide: CGFloat(SteadyReader.side), fps: quick ? 60 : 30)
            reader = r
            out = v
            (from, to) = (t0, t1)
            // several shots, zoomed and turned: no single camera reading its lines out
            camera = false
        }
        reader.timeRange = try await range(of: source, in: reader, from: from, to: to, scale: 60000)
        reader.add(out)
        guard let m = try SteadyReader.measure(reader, out, orientation: orientation, lines: camera, cuts: cuts, from: from, to: to,
                                               progress: progress, isCancelled: isCancelled), m.readable else {
            throw CompositionBuilder.err("Could not read the clip.")
        }
        return m
    }

    /// A composed picture ends with its last clip. Every trimmed clip in it is laid on whole ticks, so a few of them together
    /// end a hair before the Stack's own time does, and a reader asked for that hair reads nothing at all (-11841).
    private static func range(of source: Source, in reader: AVAssetReader, from: Double, to: Double, scale: CMTimeScale) async throws -> CMTimeRange {
        var end = CMTime(seconds: to, preferredTimescale: scale)
        if case .stack = source { end = min(end, try await reader.asset.load(.duration)) }
        return CMTimeRange(start: CMTime(seconds: from, preferredTimescale: scale), end: end)
    }

    /// A reader of a Stack's own picture (its clips as they play), composed small.
    private static func stackReader(_ sub: Project, maxSide: CGFloat, fps: Double) async throws -> (AVAssetReader, AVAssetReaderOutput) {
        let a = max(sub.canvas.aspect, 0.01)
        let size = CGSize(width: Canvas.even(a >= 1 ? Double(maxSide) : Double(maxSide) * a),
                          height: Canvas.even(a >= 1 ? Double(maxSide) / a : Double(maxSide)))
        let built = try await CompositionBuilder.build(project: sub, renderSize: size, fps: fps, light: true, bare: true)
        let reader = try AVAssetReader(asset: built.composition)
        let v = AVAssetReaderVideoCompositionOutput(videoTracks: try await built.composition.loadTracks(withMediaType: .video), videoSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ])
        v.videoComposition = built.videoComposition
        return (reader, v)
    }

    // MARK: Subject detection

    /// One upright frame of the clip at source time t (for picking the subject).
    static func still(file: String, at t: Double, maxSide: CGFloat = 1024) async throws -> CGImage {
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: Paths.mediaURL(file)))
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: maxSide, height: maxSide)
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 30)
        return try await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)).image
    }

    struct Candidate {
        var box: CGRect      // Vision coordinates (normalized, bottom-left origin)
        var living: Bool     // person or animal
    }

    /// People, animals and visually distinct objects in the frame. `focus` adds a closer look at that area.
    static func candidates(in cg: CGImage, focus: CGRect? = nil) -> [Candidate] {
        let humans = VNDetectHumanRectanglesRequest()
        humans.upperBodyOnly = false
        let animals = VNRecognizeAnimalsRequest()
        let objects = VNGenerateObjectnessBasedSaliencyImageRequest()
        var requests: [VNRequest] = [humans, animals, objects]
        var roi: CGRect?
        var near: VNGenerateObjectnessBasedSaliencyImageRequest?
        if let f = focus {
            let r = f.insetBy(dx: -f.width * 0.35, dy: -f.height * 0.35).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            if r.width > 0.05, r.height > 0.05, r.width < 0.9 || r.height < 0.9 {
                let n = VNGenerateObjectnessBasedSaliencyImageRequest()
                n.regionOfInterest = r
                requests.append(n)
                near = n
                roi = r
            }
        }
        try? VNImageRequestHandler(cgImage: cg, options: [:]).perform(requests)
        var out: [Candidate] = []
        out += (humans.results ?? []).map { Candidate(box: $0.boundingBox, living: true) }
        out += (animals.results ?? []).map { Candidate(box: $0.boundingBox, living: true) }
        out += (objects.results?.first?.salientObjects ?? []).map { Candidate(box: $0.boundingBox, living: false) }
        if let near, let roi {
            // results of a request with a region of interest are relative to that region
            out += (near.results?.first?.salientObjects ?? []).map { o in
                let b = o.boundingBox
                return Candidate(box: CGRect(x: roi.minX + b.minX * roi.width, y: roi.minY + b.minY * roi.height,
                                             width: b.width * roi.width, height: b.height * roi.height), living: false)
            }
        }
        return out.filter { $0.box.width > 0.01 && $0.box.height > 0.01 }
    }

    static func iou(_ a: CGRect, _ b: CGRect) -> Double {
        let i = a.intersection(b)
        guard !i.isNull, i.width > 0, i.height > 0 else { return 0 }
        let ia = Double(i.width * i.height)
        return ia / (Double(a.width * a.height) + Double(b.width * b.height) - ia)
    }

    /// The candidate that best matches a rough selection (a quick box, or a tap = tiny box).
    static func best(_ cands: [Candidate], for rough: CGRect) -> CGRect? {
        let tap = rough.width * rough.height < 0.006
        let center = CGPoint(x: rough.midX, y: rough.midY)
        var bestBox: CGRect?
        var bestScore = -Double.infinity
        for c in cands {
            var score: Double
            if tap {
                guard c.box.contains(center) else { continue }
                // people first, then the tightest object around the finger
                score = (c.living ? 1 : 0) - Double(c.box.width * c.box.height)
            } else {
                let o = iou(c.box, rough)
                guard o > 0.12 else { continue }
                score = o + (c.living ? 0.08 : 0)
            }
            if score > bestScore {
                bestScore = score
                bestBox = c.box
            }
        }
        return bestBox
    }

    /// Box sizes the Vision tracker accepts.
    static func trackable(_ r: CGRect) -> CGRect {
        let w = min(max(r.width, 0.03), 0.9), h = min(max(r.height, 0.03), 0.9)
        let x = min(max(r.midX - w / 2, 0), 1 - w), y = min(max(r.midY - h / 2, 0), 1 - h)
        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// Finds the subject the user roughly marked (normalized, top-left origin, like the UI).
    /// Returns a tidy box around it, or nil when nothing fits.
    static func detectSubject(file: String, at t: Double, rough: CGRect) async throws -> CGRect? {
        try await detectSubject(.file(file), at: t, rough: rough)
    }

    static func detectSubject(_ source: Source, at t: Double, rough: CGRect) async throws -> CGRect? {
        let cg = try await frame(source, at: t)
        let v = CGRect(x: rough.minX, y: 1 - rough.maxY, width: rough.width, height: rough.height)
        guard let b = best(candidates(in: cg, focus: v), for: v) else { return nil }
        let e = b.insetBy(dx: -b.width * 0.06, dy: -b.height * 0.06).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        return CGRect(x: e.minX, y: 1 - e.maxY, width: e.width, height: e.height)
    }

    // MARK: Tracking

    /// Follows one subject frame to frame. When Vision loses it (or refuses the box), it looks for the
    /// same kind of subject near the last position and carries on from there.
    final class Follower {
        private var current: VNDetectedObjectObservation
        private var handler = VNSequenceRequestHandler()
        private(set) var box: CGRect       // Vision coordinates
        /// How sure Vision was on the last frame (0 when it lost the subject).
        private(set) var confidence: Float = 0
        private var misses = 0
        /// Frames in a row Vision couldn't follow the subject.
        var lostFrames: Int { misses }

        init(box: CGRect) {
            let b = Analyzer.trackable(box)
            self.box = b
            current = VNDetectedObjectObservation(boundingBox: b)
        }

        func restart(_ b: CGRect) {
            let t = Analyzer.trackable(b)
            box = t
            current = VNDetectedObjectObservation(boundingBox: t)
            handler = VNSequenceRequestHandler()
        }

        /// The picture cut to another shot: the most likely same subject near where it was (people first), or
        /// the same spot when nothing fits.
        func cut(_ cg: CGImage) {
            let search = box.insetBy(dx: -box.width * 0.8, dy: -box.height * 0.8)
            let cands = Analyzer.candidates(in: cg, focus: search).filter { c in
                let k = (c.box.width * c.box.height) / max(box.width * box.height, 1e-6)
                return k > 0.25 && k < 4
            }
            restart(Analyzer.best(cands, for: box) ?? Analyzer.best(cands, for: search) ?? box)
            misses = 0
        }

        func step(_ cg: CGImage) -> CGRect {
            let req = VNTrackObjectRequest(detectedObjectObservation: current)
            req.trackingLevel = .accurate
            var ok = false
            confidence = 0
            do {
                try handler.perform([req], on: cg)
                if let r = req.results?.first as? VNDetectedObjectObservation, r.confidence > 0.3 {
                    confidence = r.confidence
                    let b = r.boundingBox
                    if b.width >= 0.03, b.height >= 0.03, b.width <= 0.9, b.height <= 0.9,
                       b.minX > -0.2, b.minY > -0.2, b.maxX < 1.2, b.maxY < 1.2 {
                        current = r
                        box = b
                    } else {
                        restart(b)
                    }
                    ok = true
                    misses = 0
                }
            } catch {
                ok = false
            }
            if !ok {
                misses += 1
                let search = box.insetBy(dx: -box.width * 0.5, dy: -box.height * 0.5)
                let cands = Analyzer.candidates(in: cg, focus: search)
                    .filter { c in
                        // similar size, near the last position
                        let k = (c.box.width * c.box.height) / max(box.width * box.height, 1e-6)
                        return k > 0.35 && k < 3 && c.box.intersects(search)
                    }
                if let b = Analyzer.best(cands, for: box) ?? (misses > 2 ? Analyzer.best(cands, for: search) : nil) {
                    restart(b)
                } else {
                    restart(box)   // hold the last position and try again next frame
                }
            }
            return box
        }
    }

    /// Follows the subject inside `box` (normalized, top-left origin, picked at source time `anchor`)
    /// forward to t1 and backward to t0.
    static func track(file: String, from t0: Double, to t1: Double, anchor: Double, box: CGRect, memory: Int = 60,
                      method: TrackMethod = .smart,
                      progress: @escaping @Sendable (Double) -> Void,
                      isCancelled: @escaping @Sendable () -> Bool) async throws -> [TrackSample] {
        try await track(.file(file), from: t0, to: t1, anchor: anchor, box: box, memory: memory, method: method,
                        progress: progress, isCancelled: isCancelled)
    }

    /// `cuts`: times where the picture cuts to another shot: the subject is looked for again there.
    /// `memory`: how many frames of the subject's looks the Precise tracker keeps to find it again.
    static func track(_ source: Source, from t0: Double, to t1: Double, anchor: Double, box: CGRect, cuts: [Double] = [],
                      memory: Int = 60, method: TrackMethod = .smart,
                      live: @escaping @Sendable (Double, CGRect, TrackLook?) -> Void = { _, _, _ in },
                      progress: @escaping @Sendable (Double) -> Void,
                      isCancelled: @escaping @Sendable () -> Bool) async throws -> [TrackSample] {
        func crossed(_ a: Double, _ b: Double) -> Bool {
            let lo = min(a, b), hi = max(a, b)
            return cuts.contains { $0 > lo + 1e-4 && $0 <= hi + 1e-4 }
        }
        let start = CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
        func sample(_ t: Double, _ r: CGRect) -> TrackSample {
            TrackSample(t: t, x: Double(r.midX), y: Double(1 - r.midY), w: Double(r.width), h: Double(r.height))
        }
        let total = max(t1 - t0, 0.01)
        let fwdLen = max(t1 - anchor, 0)
        let maxSide = method.maxSide

        func shown(_ s: TrackSample, _ f: SubjectFollower) {
            live(s.t, CGRect(x: s.x - s.w / 2, y: s.y - s.h / 2, width: s.w, height: s.h), f.shown)
        }

        // forward
        var forward: [TrackSample] = [], held: [Bool] = []
        var f: SubjectFollower?
        if fwdLen > 0.02 {
            var lastT = anchor
            try await readFrames(source, from: anchor, to: t1, maxSide: maxSide, rate: 30, isCancelled: isCancelled) { t, cg in
                let first = f == nil
                let g = f ?? method.follower(box: start, memory: memory, size: CGSize(width: cg.width, height: cg.height))
                f = g
                if first {
                    forward.append(sample(t, start))
                    held.append(false)
                    _ = g.step(cg)   // primes the tracker on the first frame
                    lastT = t
                    shown(forward[0], g)
                    return
                }
                if crossed(lastT, t) { g.cut(cg) }
                lastT = t
                forward.append(sample(t, g.step(cg)))
                held.append(g.holding)
                shown(forward[forward.count - 1], g)
                progress(min(1, (t - anchor) / total))
            }
            TrackSample.bridge(&forward, held)
        }

        // backward, one short chunk at a time (frames are read forward, tracked in reverse)
        var backward: [TrackSample] = []
        if anchor - t0 > 0.02 {
            held = []
            var b: SubjectFollower?
            var lastBack = anchor
            var chunkEnd = anchor
            let chunk = 1.0
            while chunkEnd - t0 > 0.01 {
                let chunkStart = max(t0, chunkEnd - chunk)
                var frames: [(Double, CGImage)] = []
                // the picked frame itself too, the first time: the tracker learns the subject on it
                let first = b == nil
                try await readFrames(source, from: chunkStart, to: chunkEnd + (first ? 0.05 : 0), maxSide: maxSide, rate: 30,
                                     isCancelled: isCancelled) { t, cg in
                    if t < chunkEnd - 1e-3 { frames.append((t, cg)) } else if first, b == nil {
                        b = method.follower(box: start, memory: memory, size: CGSize(width: cg.width, height: cg.height))
                        _ = b?.step(cg)
                    }
                }
                for (t, cg) in frames.reversed() {
                    if isCancelled() { throw CancellationError() }
                    let g = b ?? method.follower(box: start, memory: memory, size: CGSize(width: cg.width, height: cg.height))
                    b = g
                    if crossed(t, lastBack) { g.cut(cg) }
                    lastBack = t
                    backward.append(sample(t, g.step(cg)))
                    held.append(g.holding)
                    shown(backward[backward.count - 1], g)
                }
                progress(min(1, (fwdLen + anchor - chunkStart) / total))
                chunkEnd = chunkStart
            }
            TrackSample.bridge(&backward, held)
        }
        progress(1)
        let all = (backward + forward).sorted { $0.t < $1.t }
        guard !all.isEmpty else { throw CompositionBuilder.err("Could not follow the subject.") }
        return all
    }
}

// MARK: Subject tracking one way, stopping where it loses the subject

/// One run of the subject tracker: what it followed, and where it lost the subject (nil: it got to the end).
struct TrackRun {
    var samples: [TrackSample]
    var lostAt: Double?
}

extension Analyzer {
    /// Follows the subject in `box` (normalized, top-left origin, at source time `from`) towards `to` (either way).
    /// With `stopWhenLost` it stops where the subject is lost for a few frames: the shaky last frames are dropped
    /// and `lostAt` says where to fix it. `live` gets every followed frame (time, box), for the preview to show.
    static func trackRun(file: String, from: Double, to: Double, box: CGRect, memory: Int, method: TrackMethod,
                         stopWhenLost: Bool,
                         live: @escaping @Sendable (Double, CGRect, TrackLook?) -> Void,
                         progress: @escaping @Sendable (Double) -> Void,
                         isCancelled: @escaping @Sendable () -> Bool) async throws -> TrackRun {
        let start = CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)   // Vision coordinates
        func sample(_ t: Double, _ r: CGRect) -> TrackSample {
            TrackSample(t: t, x: Double(r.midX), y: Double(1 - r.midY), w: Double(r.width), h: Double(r.height))
        }
        func rect(_ s: TrackSample) -> CGRect { CGRect(x: s.x - s.w / 2, y: s.y - s.h / 2, width: s.w, height: s.h) }
        // the subject's colors: a box that slides onto something of another color is lost, however alike it
        // looks in grey
        var colors: ColorPrint?
        var colorMiss = 0
        let total = max(abs(to - from), 0.01)
        var follower: SubjectFollower?
        var out: [TrackSample] = [], held: [Bool] = []
        struct Lost: Error {}
        var lostAt: Double?
        /// One frame: false = stop here, the subject is gone.
        func take(_ t: Double, _ cg: CGImage) -> Bool {
            let f = follower ?? method.follower(box: start, memory: memory, size: CGSize(width: cg.width, height: cg.height))
            follower = f
            let b = f.step(cg)
            if out.isEmpty {
                out.append(sample(t, start))   // the picked frame keeps the picked box
            } else {
                out.append(sample(t, b))
            }
            held.append(f.holding)
            live(t, rect(out[out.count - 1]), f.shown)
            progress(min(1, abs(t - from) / total))
            if f.watchColors, let now = ColorPrint(cg, box: rect(out[out.count - 1])) {
                if let ref = colors {
                    let like = ref.likeness(now)
                    if like < 0.4 { colorMiss += 1 } else { colorMiss = 0 }
                    if like > 0.75 { colors?.blend(now, 0.05) }
                } else {
                    colors = now
                }
            }
            // lost: not found for too long (`patience`), or the colors were clearly not the subject's for 6 frames
            if stopWhenLost && (f.lostFrames >= f.patience || colorMiss >= 6) {
                let drop = min(max(f.lostFrames >= f.patience ? f.lostFrames : 0, colorMiss >= 6 ? colorMiss : 0), out.count - 1)
                lostAt = out[out.count - drop].t
                out.removeLast(drop)
                return false
            }
            return true
        }
        if to > from {
            do {
                try await readFrames(.file(file), from: from, to: to, maxSide: method.maxSide, rate: 30, isCancelled: isCancelled) { t, cg in
                    if !take(t, cg) { throw Lost() }
                }
            } catch is Lost {}
        } else {
            // backward, one short chunk at a time (frames are read forward, followed in reverse)
            var chunkEnd = from + 0.05
            var first = true
            outer: while chunkEnd - to > 0.01 {
                let chunkStart = max(to, chunkEnd - 1.0)
                var frames: [(Double, CGImage)] = []
                try await readFrames(.file(file), from: chunkStart, to: chunkEnd, maxSide: method.maxSide, rate: 30,
                                     isCancelled: isCancelled) { t, cg in
                    if first ? t <= from + 1e-3 : t < chunkEnd - 1e-3 { frames.append((t, cg)) }
                }
                first = false
                for (t, cg) in frames.reversed() {
                    if isCancelled() { throw CancellationError() }
                    if !take(t, cg) { break outer }
                }
                chunkEnd = chunkStart
            }
        }
        // still not found where the clip ends: that is lost too
        if stopWhenLost, lostAt == nil, let f = follower, f.lostFrames >= 8, out.count > f.lostFrames {
            lostAt = out[out.count - f.lostFrames].t
            out.removeLast(f.lostFrames)
        }
        TrackSample.bridge(&out, held)
        progress(1)
        return TrackRun(samples: out.sorted { $0.t < $1.t }, lostAt: lostAt)
    }
}

// MARK: Custom mask: following picked objects

extension Analyzer {
    /// Vision's objects in an upright frame.
    static func instances(_ cg: CGImage) -> InstanceMap? {
        let r = VNGenerateForegroundInstanceMaskRequest()
        let h = VNImageRequestHandler(cgImage: cg, options: [:])
        guard (try? h.perform([r])) != nil, let obs = r.results?.first else { return nil }
        return InstanceMap(obs)
    }

    /// Follows the objects a custom mask picked on the frame at `picks.anchor` through t0...t1 (source seconds):
    /// Vision splits each frame into objects, and the ones covering most of what was kept a moment before stay
    /// kept (what was removed stays removed). Forward to t1, then backward to t0.
    static func followPicks(file: String, from t0: Double, to t1: Double, picks: MaskPicks,
                            progress: @escaping @Sendable (Double) -> Void,
                            isCancelled: @escaping @Sendable () -> Bool) async throws -> [PickSample] {
        let maxSide: CGFloat = 512, rate = 15.0
        let anchor = min(max(picks.anchor, t0), t1)
        let first = try await still(file: file, at: anchor, maxSide: maxSide)
        guard let map0 = instances(first) else { throw CompositionBuilder.err("Could not find objects in this frame.") }
        let pts = picks.points(at: picks.anchor)   // the strokes themselves
        let start = PickFollower(map0, keep: pts.keep, drop: pts.drop)
        guard !start.keepCells.isEmpty else { throw CompositionBuilder.err("Paint over an object to keep it.") }
        var samples = [start.sample(anchor)]
        let total = max(t1 - t0, 0.01)

        // forward
        if t1 - anchor > 0.03 {
            let f = start.copy()
            try await readFrames(file: file, from: anchor, to: t1, maxSide: maxSide, rate: rate, isCancelled: isCancelled) { t, cg in
                guard t > anchor + 1e-3, let map = instances(cg) else { return }
                f.step(map)
                samples.append(f.sample(t))
                progress(min(1, (t - anchor) / total))
            }
        }
        // backward, one short chunk at a time (frames are read forward, followed in reverse)
        if anchor - t0 > 0.03 {
            let b = start.copy()
            var chunkEnd = anchor
            while chunkEnd - t0 > 0.01 {
                let chunkStart = max(t0, chunkEnd - 1.0)
                var frames: [(Double, CGImage)] = []
                try await readFrames(file: file, from: chunkStart, to: chunkEnd, maxSide: maxSide, rate: rate,
                                     isCancelled: isCancelled) { t, cg in
                    if t < chunkEnd - 1e-3 { frames.append((t, cg)) }
                }
                for (t, cg) in frames.reversed() {
                    if isCancelled() { throw CancellationError() }
                    guard let map = instances(cg) else { continue }
                    b.step(map)
                    samples.append(b.sample(t))
                }
                progress(min(1, (t1 - anchor + anchor - chunkStart) / total))
                chunkEnd = chunkStart
            }
        }
        progress(1)
        return samples.sorted { $0.t < $1.t }
    }
}

/// Keeps track of which objects are picked from one frame to the next, on a coarse grid.
final class PickFollower {
    static let g = 64
    private(set) var keepCells: Set<Int> = []
    private(set) var dropCells: Set<Int> = []
    private var labels: [UInt8] = []
    private var keepLabels = IndexSet()
    private var dropLabels = IndexSet()
    private var last: (keep: [Double], drop: [Double]) = ([], [])

    private init() {}

    /// The painted frame: the objects the strokes touch.
    init(_ map: InstanceMap, keep: [CGPoint], drop: [CGPoint]) {
        let p = map.pick(keep: keep, drop: drop)
        take(map.grid(Self.g), keep: p.keep, drop: p.drop)
    }

    func copy() -> PickFollower {
        let c = PickFollower()
        c.keepCells = keepCells
        c.dropCells = dropCells
        c.labels = labels
        c.keepLabels = keepLabels
        c.dropLabels = dropLabels
        c.last = last
        return c
    }

    /// Next frame: an object stays picked when much of it (or much of what was picked) lies where the
    /// picked objects were. When nothing matches (the subject left, or Vision missed it), the last places are kept.
    func step(_ map: InstanceMap) {
        let grid = map.grid(Self.g)
        var area: [Int: Int] = [:], k: [Int: Int] = [:], d: [Int: Int] = [:]
        for (i, v) in grid.enumerated() where v != 0 {
            let l = Int(v)
            area[l, default: 0] += 1
            if keepCells.contains(i) { k[l, default: 0] += 1 }
            if dropCells.contains(i) { d[l, default: 0] += 1 }
        }
        let kept = Double(keepCells.count), dropped = Double(dropCells.count)
        var keep = IndexSet(), drop = IndexSet()
        for (l, a) in area {
            let kk = Double(k[l] ?? 0), dd = Double(d[l] ?? 0), aa = Double(a)
            if kk > dd, kk >= 0.35 * aa || (kept > 0 && kk >= 0.35 * kept) {
                keep.insert(l)
            } else if dd > kk, dd >= 0.35 * aa || (dropped > 0 && dd >= 0.35 * dropped) {
                drop.insert(l)
            }
        }
        guard !keep.isEmpty else { return }
        take(grid, keep: keep, drop: drop)
    }

    private func take(_ grid: [UInt8], keep: IndexSet, drop: IndexSet) {
        labels = grid
        keepLabels = keep
        dropLabels = drop
        keepCells = Set(grid.indices.filter { grid[$0] != 0 && keep.contains(Int(grid[$0])) })
        dropCells = Set(grid.indices.filter { grid[$0] != 0 && drop.contains(Int(grid[$0])) })
        last = (keep.flatMap { points(of: $0) }, drop.flatMap { points(of: $0) })
    }

    func sample(_ t: Double) -> PickSample {
        PickSample(t: (t * 1000).rounded() / 1000, keep: last.keep, drop: last.drop)
    }

    /// A few points well inside one object: the cell nearest its middle, and the same for each quarter around it
    /// (a rider with a bike is not round, so one middle point could miss it).
    private func points(of label: Int) -> [Double] {
        let g = Self.g
        let cells = labels.indices.filter { Int(labels[$0]) == label }
        guard !cells.isEmpty else { return [] }
        func xy(_ i: Int) -> (Double, Double) { (Double(i % g) + 0.5, Double(i / g) + 0.5) }
        func nearest(_ list: [Int], _ c: (Double, Double)) -> Int? {
            list.min { a, b in
                let p = xy(a), q = xy(b)
                return hypot(p.0 - c.0, p.1 - c.1) < hypot(q.0 - c.0, q.1 - c.1)
            }
        }
        func middle(_ list: [Int]) -> (Double, Double) {
            let s = list.reduce((0.0, 0.0)) { acc, i in let p = xy(i); return (acc.0 + p.0, acc.1 + p.1) }
            return (s.0 / Double(list.count), s.1 / Double(list.count))
        }
        let c = middle(cells)
        var picked: [Int] = []
        if let m = nearest(cells, c) { picked.append(m) }
        let quarters = [
            cells.filter { xy($0).0 < c.0 && xy($0).1 < c.1 }, cells.filter { xy($0).0 >= c.0 && xy($0).1 < c.1 },
            cells.filter { xy($0).0 < c.0 && xy($0).1 >= c.1 }, cells.filter { xy($0).0 >= c.0 && xy($0).1 >= c.1 },
        ]
        for q in quarters where q.count >= 3 {
            if let m = nearest(q, middle(q)), !picked.contains(m) { picked.append(m) }
        }
        return picked.flatMap { i -> [Double] in
            let p = xy(i)
            return [(p.0 / Double(g) * 10000).rounded() / 10000, (p.1 / Double(g) * 10000).rounded() / 10000]
        }
    }
}

/// How the picture moved from one frame to the next: shift (pixels, Core Image y-up), turn (radians,
/// counterclockwise) and zoom (log scale), around the frame's center. Measured from dense optical flow
/// (Vision) with a robust fit, so things moving in the shot (a rider, a car) do not count as camera motion.
struct CameraMotion: Equatable {
    var dx: Double
    var dy: Double
    var angle: Double
    var logScale: Double
    var inliers: Double

    /// Why the last measurement came back empty (for tests and logs).
    nonisolated(unsafe) static var lastIssue = ""

    /// Tracks a few hundred well-textured points from `a` to `b` (pyramidal Lucas-Kanade, on the CPU, the same
    /// on every device and in the simulator) and fits one camera motion to them.
    static func estimate(from a: CGImage, to b: CGImage) -> CameraMotion? {
        guard let ga = GrayImage(a), let gb = GrayImage(b), ga.w == gb.w, ga.h == gb.h else {
            lastIssue = "could not read the frames"
            return nil
        }
        let pa = ga.pyramid(levels: 3), pb = gb.pyramid(levels: 3)
        let W = Double(ga.w), H = Double(ga.h)
        var src: [(Double, Double)] = [], dst: [(Double, Double)] = []
        for p in ga.corners(cells: 26) {
            guard let d = LucasKanade.track(p, from: pa, to: pb) else { continue }
            // y-up, centered on the frame
            src.append((Double(p.x) - W / 2, H / 2 - Double(p.y)))
            dst.append((Double(p.x + d.x) - W / 2, H / 2 - Double(p.y + d.y)))
        }
        guard src.count >= 12 else { lastIssue = "only \(src.count) points could be followed"; return nil }
        guard let m = fit(src, dst, tolerance: max(0.8, W / 500)) else {
            lastIssue = "no consistent motion among \(src.count) points"
            return nil
        }
        return m
    }

    /// Robust similarity fit (RANSAC on pairs of points, then least squares on the inliers).
    static func fit(_ src: [(Double, Double)], _ dst: [(Double, Double)], tolerance: Double) -> CameraMotion? {
        let n = src.count
        guard n >= 2 else { return nil }
        var seed: UInt64 = 0x9E3779B97F4A7C15
        func rnd(_ m: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 33) % UInt64(m))
        }
        func model(_ idx: [Int]) -> (a: Double, b: Double, tx: Double, ty: Double)? {
            var mx = 0.0, my = 0.0, nx = 0.0, ny = 0.0
            for i in idx { mx += src[i].0; my += src[i].1; nx += dst[i].0; ny += dst[i].1 }
            let k = Double(idx.count)
            mx /= k; my /= k; nx /= k; ny /= k
            var sxx = 0.0, sab = 0.0, sba = 0.0
            for i in idx {
                let px = src[i].0 - mx, py = src[i].1 - my, qx = dst[i].0 - nx, qy = dst[i].1 - ny
                sxx += px * px + py * py
                sab += px * qx + py * qy
                sba += px * qy - py * qx
            }
            guard sxx > 1e-6 else { return nil }
            let a = sab / sxx, b = sba / sxx
            return (a, b, nx - (a * mx - b * my), ny - (b * mx + a * my))
        }
        func inliers(_ m: (a: Double, b: Double, tx: Double, ty: Double)) -> [Int] {
            (0..<n).filter { i in
                let x = src[i].0, y = src[i].1
                let ex = m.a * x - m.b * y + m.tx - dst[i].0, ey = m.b * x + m.a * y + m.ty - dst[i].1
                return ex * ex + ey * ey <= tolerance * tolerance
            }
        }
        var best: [Int] = []
        for _ in 0..<160 {
            let i = rnd(n), j = rnd(n)
            guard i != j, let m = model([i, j]) else { continue }
            let s = hypot(m.a, m.b)
            guard s > 0.8, s < 1.25 else { continue }
            let inl = inliers(m)
            if inl.count > best.count { best = inl }
        }
        guard best.count >= max(6, n / 5), var m = model(best) else { return nil }
        // once more on everything that agrees with the refined fit
        let again = inliers(m)
        if again.count >= best.count, let m2 = model(again) { m = m2; best = again }
        return CameraMotion(dx: m.tx, dy: m.ty, angle: atan2(m.b, m.a), logScale: log(hypot(m.a, m.b)),
                            inliers: Double(best.count) / Double(n))
    }
}

/// An 8-bit gray copy of a frame as floats (row 0 at the top).
struct GrayImage {
    let w: Int
    let h: Int
    var px: [Float]

    init(w: Int, h: Int, px: [Float]) { self.w = w; self.h = h; self.px = px }

    init?(_ cg: CGImage) {
        let w = cg.width, h = cg.height
        guard w > 16, h > 16 else { return nil }
        var bytes = [UInt8](repeating: 0, count: w * h)
        let ok = bytes.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        self.w = w
        self.h = h
        self.px = bytes.map { Float($0) }
    }

    @inline(__always) func at(_ x: Int, _ y: Int) -> Float {
        px[min(max(y, 0), h - 1) * w + min(max(x, 0), w - 1)]
    }

    /// Bilinear sample (edges held).
    @inline(__always) func sample(_ x: Float, _ y: Float) -> Float {
        let x0 = Int(x.rounded(.down)), y0 = Int(y.rounded(.down))
        let fx = x - Float(x0), fy = y - Float(y0)
        let a = at(x0, y0), b = at(x0 + 1, y0), c = at(x0, y0 + 1), d = at(x0 + 1, y0 + 1)
        return (a * (1 - fx) + b * fx) * (1 - fy) + (c * (1 - fx) + d * fx) * fy
    }

    func half() -> GrayImage {
        let nw = max(1, w / 2), nh = max(1, h / 2)
        var out = [Float](repeating: 0, count: nw * nh)
        for y in 0..<nh {
            for x in 0..<nw {
                out[y * nw + x] = (at(2 * x, 2 * y) + at(2 * x + 1, 2 * y) + at(2 * x, 2 * y + 1) + at(2 * x + 1, 2 * y + 1)) / 4
            }
        }
        return GrayImage(w: nw, h: nh, px: out)
    }

    func pyramid(levels: Int) -> [GrayImage] {
        var out = [self]
        while out.count < levels, out[out.count - 1].w > 40 { out.append(out[out.count - 1].half()) }
        return out
    }

    /// The most trackable point (strongest corner) in each cell of a grid, away from the borders.
    func corners(cells: Int) -> [SIMD2<Float>] {
        let rows = max(6, cells * h / max(w, 1))
        let cw = w / cells, ch = h / rows
        var out: [SIMD2<Float>] = []
        let margin = 12
        for gy in 0..<rows {
            for gx in 0..<cells {
                var best: Float = 0, bx = 0, by = 0
                var y = gy * ch + 2
                while y < (gy + 1) * ch - 2 {
                    var x = gx * cw + 2
                    while x < (gx + 1) * cw - 2 {
                        if x > margin, y > margin, x < w - margin, y < h - margin {
                            // smaller eigenvalue of the structure tensor over a 5x5 patch
                            var sxx: Float = 0, syy: Float = 0, sxy: Float = 0
                            for dy in -2...2 {
                                for dx in -2...2 {
                                    let ix = (at(x + dx + 1, y + dy) - at(x + dx - 1, y + dy)) / 2
                                    let iy = (at(x + dx, y + dy + 1) - at(x + dx, y + dy - 1)) / 2
                                    sxx += ix * ix; syy += iy * iy; sxy += ix * iy
                                }
                            }
                            let tr = sxx + syy, det = sxx * syy - sxy * sxy
                            let minEig = tr / 2 - sqrt(max(0, tr * tr / 4 - det))
                            if minEig > best { best = minEig; bx = x; by = y }
                        }
                        x += 2
                    }
                    y += 2
                }
                if best > 25 { out.append(SIMD2(Float(bx), Float(by))) }
            }
        }
        return out
    }
}

/// Pyramidal Lucas-Kanade: where a point of one frame went in the next.
enum LucasKanade {
    static let radius = 7

    /// Displacement of `p` (level-0 pixels) from `a` to `b`, or nil if it cannot be followed.
    static func track(_ p: SIMD2<Float>, from a: [GrayImage], to b: [GrayImage]) -> SIMD2<Float>? {
        follow(p, from: a, to: b)?.move
    }

    /// Like `track`, plus how different the window still looks where it landed (mean grey difference per pixel):
    /// high for a point on an object's outline, where part of the window is background that stays behind.
    static func follow(_ p: SIMD2<Float>, from a: [GrayImage], to b: [GrayImage]) -> (move: SIMD2<Float>, residual: Float)? {
        var g = SIMD2<Float>(0, 0)
        var residual: Float = 0
        for level in stride(from: a.count - 1, through: 0, by: -1) {
            let A = a[level], B = b[level]
            let scale = Float(1 << level)
            let c = p / scale
            // gradients of A in the window (fixed for this level)
            var gxs: [Float] = [], gys: [Float] = [], vals: [Float] = []
            var sxx: Float = 0, syy: Float = 0, sxy: Float = 0
            for dy in -radius...radius {
                for dx in -radius...radius {
                    let x = c.x + Float(dx), y = c.y + Float(dy)
                    let ix = (A.sample(x + 1, y) - A.sample(x - 1, y)) / 2
                    let iy = (A.sample(x, y + 1) - A.sample(x, y - 1)) / 2
                    gxs.append(ix); gys.append(iy); vals.append(A.sample(x, y))
                    sxx += ix * ix; syy += iy * iy; sxy += ix * iy
                }
            }
            let det = sxx * syy - sxy * sxy
            guard det > 1e-3 else { return nil }
            var d = g
            for _ in 0..<12 {
                var bx: Float = 0, by: Float = 0
                var k = 0
                for dy in -radius...radius {
                    for dx in -radius...radius {
                        let it = vals[k] - B.sample(c.x + Float(dx) + d.x, c.y + Float(dy) + d.y)
                        bx += it * gxs[k]; by += it * gys[k]
                        k += 1
                    }
                }
                let ux = (syy * bx - sxy * by) / det, uy = (sxx * by - sxy * bx) / det
                d += SIMD2(ux, uy)
                if ux * ux + uy * uy < 0.0009 { break }
            }
            if level == 0 {
                var k = 0
                for dy in -radius...radius {
                    for dx in -radius...radius {
                        residual += abs(vals[k] - B.sample(c.x + Float(dx) + d.x, c.y + Float(dy) + d.y))
                        k += 1
                    }
                }
                residual /= Float(k)
            }
            g = level > 0 ? d * 2 : d
        }
        guard g.x.isFinite, g.y.isFinite, abs(g.x) < Float(a[0].w) / 4, abs(g.y) < Float(a[0].h) / 4 else { return nil }
        return (g, residual)
    }
}

// MARK: Overlay tracking: following a point with its turn and zoom

extension GrayImage {
    /// The most trackable point in each cell of a grid laid over `rect` (pixels), strongest corners only.
    func corners(in rect: CGRect, cells: Int, threshold: Float) -> [SIMD2<Float>] {
        let x0 = max(Int(rect.minX), 3), y0 = max(Int(rect.minY), 3)
        let x1 = min(Int(rect.maxX), w - 4), y1 = min(Int(rect.maxY), h - 4)
        guard x1 - x0 > 6, y1 - y0 > 6 else { return [] }
        let cw = max(3, (x1 - x0) / cells), ch = max(3, (y1 - y0) / cells)
        var out: [SIMD2<Float>] = []
        var gy = y0
        while gy < y1 {
            var gx = x0
            while gx < x1 {
                var best: Float = 0, bx = 0, by = 0
                var y = gy
                while y < min(gy + ch, y1) {
                    var x = gx
                    while x < min(gx + cw, x1) {
                        var sxx: Float = 0, syy: Float = 0, sxy: Float = 0
                        for dy in -2...2 {
                            for dx in -2...2 {
                                let ix = (at(x + dx + 1, y + dy) - at(x + dx - 1, y + dy)) / 2
                                let iy = (at(x + dx, y + dy + 1) - at(x + dx, y + dy - 1)) / 2
                                sxx += ix * ix; syy += iy * iy; sxy += ix * iy
                            }
                        }
                        let tr = sxx + syy, det = sxx * syy - sxy * sxy
                        let minEig = tr / 2 - sqrt(max(0, tr * tr / 4 - det))
                        if minEig > best { best = minEig; bx = x; by = y }
                        x += 2
                    }
                    y += 2
                }
                if best > threshold { out.append(SIMD2(Float(bx), Float(by))) }
                gx += cw
            }
            gy += ch
        }
        return out
    }
}

/// Follows a patch of the picture frame to frame: the points inside it are tracked (Lucas-Kanade) and one
/// shift + turn + zoom is fitted to them (robustly, so a few points sliding off do not count), so the patch's
/// middle, its turn and its size are known in every frame.
final class PatchFollower {
    private(set) var cx: Double
    private(set) var cy: Double
    private var hw: Double
    private var hh: Double
    private(set) var a = 0.0
    private(set) var z = 0.0
    private var prev: [GrayImage]?
    private var W = 0.0, H = 0.0

    /// `box`: normalized, top-left origin; `size`: the frames' pixel size.
    init(box: CGRect, size: CGSize) {
        W = Double(size.width)
        H = Double(size.height)
        cx = Double(box.midX) * W
        cy = Double(box.midY) * H
        hw = min(max(Double(box.width) * W / 2, 12), W / 2)
        hh = min(max(Double(box.height) * H / 2, 12), H / 2)
    }

    /// Normalized middle, turn and zoom since the start.
    func sample(_ t: Double) -> PinSample {
        PinSample(t: t, x: cx / max(W, 1), y: cy / max(H, 1), a: a, z: z)
    }

    func step(_ cg: CGImage) {
        // contrast-boosted, like the subject tracker: more corners to follow on flat footage
        guard let g = GrayImage(Analyzer.trackingFrame(cg)) else { return }
        let next = g.pyramid(levels: 3)
        defer { prev = next }
        guard let pa = prev, pa[0].w == g.w, pa[0].h == g.h else { return }
        let rect = CGRect(x: cx - hw, y: cy - hh, width: 2 * hw, height: 2 * hh)
        var pts = pa[0].corners(in: rect, cells: 7, threshold: 25)
        if pts.count < 10 { pts = pa[0].corners(in: rect, cells: 7, threshold: 4) }
        var src: [(Double, Double)] = [], dst: [(Double, Double)] = []
        for p in pts {
            guard let d = LucasKanade.track(p, from: pa, to: next) else { continue }
            let px = Double(p.x) - cx, py = Double(p.y) - cy
            src.append((px, py))
            dst.append((px + Double(d.x), py + Double(d.y)))
        }
        if src.count >= 6, let m = CameraMotion.fit(src, dst, tolerance: max(0.8, W / 500)) {
            // centered on the patch: the fit's shift is the patch middle's shift (y down: + turn = clockwise)
            cx += m.dx
            cy += m.dy
            a += m.angle
            z += m.logScale
            let k = exp(m.logScale)
            hw = min(max(hw * k, 12), W / 2)
            hh = min(max(hh * k, 12), H / 2)
        } else if src.count >= 2 {
            // too few to turn or zoom: move with the points
            let xs = zip(src, dst).map { $1.0 - $0.0 }.sorted(), ys = zip(src, dst).map { $1.1 - $0.1 }.sorted()
            cx += xs[xs.count / 2]
            cy += ys[ys.count / 2]
        }
        cx = min(max(cx, 0), W)
        cy = min(max(cy, 0), H)
    }
}

extension Analyzer {
    /// Follows the patch in `box` (normalized, top-left origin, picked at source time `anchor`): where its middle
    /// goes, how it turns and how it grows, forward to t1 and backward to t0 (an overlay sticks to it).
    /// `live` gets every followed frame, for the preview to show.
    static func pin(file: String, from t0: Double, to t1: Double, anchor: Double, box: CGRect,
                    live: @escaping @Sendable (Double, TrackLook) -> Void = { _, _ in },
                    progress: @escaping @Sendable (Double) -> Void,
                    isCancelled: @escaping @Sendable () -> Bool) async throws -> [PinSample] {
        let total = max(t1 - t0, 0.01)
        let fwdLen = max(t1 - anchor, 0)
        let maxSide: CGFloat = 640

        // forward (its first frame is the picked one)
        var forward: [PinSample] = [], held: [Bool] = []
        var follower: SmartFollower?
        try await readFrames(file: file, from: anchor, to: max(t1, anchor + 0.05), maxSide: maxSide, rate: 30,
                             isCancelled: isCancelled) { t, cg in
            if follower == nil {
                follower = SmartFollower(box: box, size: CGSize(width: cg.width, height: cg.height))
            }
            guard let f = follower else { return }
            if !forward.isEmpty && t > t1 + 1e-3 { return }
            f.step(cg)
            forward.append(f.pin(t))
            held.append(f.holding)
            live(t, f.look)
            progress(min(1, (t - anchor) / total))
        }

        PinSample.bridge(&forward, held)

        // backward, one short chunk at a time (frames are read forward, followed in reverse),
        // starting again from the picked frame
        var backward: [PinSample] = []
        if anchor - t0 > 0.02 {
            held = []
            var back: SmartFollower?
            var chunkEnd = anchor
            let chunk = 1.0
            var first = true
            while chunkEnd - t0 > 0.01 {
                let chunkStart = max(t0, chunkEnd - chunk)
                var frames: [(Double, CGImage)] = []
                var seed: CGImage?
                try await readFrames(file: file, from: chunkStart, to: chunkEnd + (first ? 0.05 : 0), maxSide: maxSide, rate: 30,
                                     isCancelled: isCancelled) { t, cg in
                    if t < chunkEnd - 1e-3 { frames.append((t, cg)) } else if first && seed == nil { seed = cg }
                }
                if first {
                    first = false
                    guard let s = seed ?? frames.last?.1 else { break }
                    let b = SmartFollower(box: box, size: CGSize(width: s.width, height: s.height))
                    b.step(s)
                    back = b
                }
                guard let b = back else { break }
                for (t, cg) in frames.reversed() {
                    if isCancelled() { throw CancellationError() }
                    b.step(cg)
                    backward.append(b.pin(t))
                    held.append(b.holding)
                    live(t, b.look)
                }
                progress(min(1, (fwdLen + anchor - chunkStart) / total))
                chunkEnd = chunkStart
            }
            PinSample.bridge(&backward, held)
        }
        progress(1)
        let all = (backward + forward).sorted { $0.t < $1.t }
        guard all.count > 1 else { throw CompositionBuilder.err("Could not follow that point.") }
        return all
    }
}

// MARK: What the tracker would hold on to

/// What the tracker sees in a picked box, before it starts (iOS 1.6 06).
struct TrackProbe: Equatable {
    /// The parts of a face the points sit on.
    enum Part: String { case eyes, brows, nose, mouth, beard, hair }
    var look: TrackLook
    /// Spots too weak to rely on (`TrackLook.Spot.id`).
    var weak: Set<Int>
    /// Firm corners in the box.
    var firm: Int
    /// For a face: where most of its points are, most first.
    var parts: [Part]

    /// Nothing to hold on to: smooth, and nothing that stands out as a whole either.
    var smooth: Bool { look.kind == .surface && firm < SmartFollower.enough }
}

extension Analyzer {
    /// The tracker's first look at `box` (normalized, top-left origin), on the very frame it will start from.
    static func probe(_ source: Source, at t: Double, box: CGRect) async throws -> TrackProbe {
        probe(try await frame(source, at: t, maxSide: 640), box: box)
    }

    static func probe(_ cg: CGImage, box: CGRect) -> TrackProbe {
        let f = SmartFollower(box: box, size: CGSize(width: cg.width, height: cg.height))
        f.step(cg)
        let look = f.look
        return TrackProbe(look: look, weak: f.weak, firm: f.firm, parts: look.kind == .face ? parts(cg, look) : [])
    }

    private static func parts(_ cg: CGImage, _ look: TrackLook) -> [TrackProbe.Part] {
        let r = VNDetectFaceLandmarksRequest()
        try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([r])
        let c = look.center
        func far(_ f: VNFaceObservation) -> CGFloat { hypot(f.boundingBox.midX - c.x, 1 - f.boundingBox.midY - c.y) }
        guard let f = (r.results ?? []).min(by: { far($0) < far($1) }), let l = f.landmarks else { return [] }
        let b = f.boundingBox
        // in face heights, so near and far faces are alike
        let aspect = CGFloat(cg.width) / CGFloat(cg.height)
        func points(_ g: VNFaceLandmarkRegion2D?) -> [CGPoint] {
            (g?.normalizedPoints ?? []).map { CGPoint(x: b.minX + $0.x * b.width, y: 1 - b.minY - $0.y * b.height) }
        }
        let groups: [(TrackProbe.Part, [CGPoint])] = [
            (.eyes, points(l.leftEye) + points(l.rightEye)), (.brows, points(l.leftEyebrow) + points(l.rightEyebrow)),
            (.nose, points(l.nose)), (.mouth, points(l.outerLips)),
        ]
        let lips = groups[3].1.map(\.y).min() ?? 1, brow = groups[1].1.map(\.y).min() ?? 0
        var n: [TrackProbe.Part: Int] = [:]
        for s in look.spots {
            var best: (TrackProbe.Part?, CGFloat) = (nil, 0.09)
            for (part, all) in groups {
                for p in all {
                    let dx: CGFloat = (p.x - CGFloat(s.x)) * aspect, dy: CGFloat = p.y - CGFloat(s.y)
                    let d: CGFloat = (dx * dx + dy * dy).squareRoot() / max(b.height, 0.01)
                    if d < best.1 { best = (part, d) }
                }
            }
            if let p = best.0 { n[p, default: 0] += 1 } else if CGFloat(s.y) > lips { n[.beard, default: 0] += 1 } else if CGFloat(s.y) < brow { n[.hair, default: 0] += 1 }
        }
        return n.filter { $0.value > 1 }.sorted { ($0.value, $1.key.rawValue) > ($1.value, $0.key.rawValue) }.map(\.key)
    }
}

// MARK: Frames it was covered on

/// Goes straight from the last sure place to the next one over frames where the subject was covered (`held`), so
/// nothing stands still and then jumps. At either end there is nothing to go to: those stay.
private func bridged<S>(_ all: inout [S], _ held: [Bool], time: (S) -> Double, mix: (S, S, S, Double) -> S) {
    var k = 0
    let n = min(all.count, held.count)
    while k < n {
        guard held[k] else { k += 1; continue }
        var e = k
        while e < n, held[e] { e += 1 }
        if k > 0, e < n {
            let a = all[k - 1], b = all[e]
            let len = time(b) - time(a)
            if abs(len) > 1e-6 { for i in k..<e { all[i] = mix(all[i], a, b, (time(all[i]) - time(a)) / len) } }
        }
        k = e
    }
}

extension TrackSample {
    static func bridge(_ all: inout [TrackSample], _ held: [Bool]) {
        bridged(&all, held, time: \.t) { s, a, b, u in
            TrackSample(t: s.t, x: a.x + (b.x - a.x) * u, y: a.y + (b.y - a.y) * u, w: a.w + (b.w - a.w) * u, h: a.h + (b.h - a.h) * u)
        }
    }
}

extension PinSample {
    static func bridge(_ all: inout [PinSample], _ held: [Bool]) {
        bridged(&all, held, time: \.t) { s, a, b, u in
            PinSample(t: s.t, x: a.x + (b.x - a.x) * u, y: a.y + (b.y - a.y) * u, a: a.a + (b.a - a.a) * u, z: a.z + (b.z - a.z) * u)
        }
    }
}
