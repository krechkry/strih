import AVFoundation
import CoreImage
import Vision

/// How the picture of a file looks, measured on small copies of its frames: light, sharpness, how the camera moves,
/// faces and whether they talk to the camera, what is in the picture. All on this Mac.
enum Watching {
    struct Result: Sendable {
        var moments: [FootageFile.Moment] = []
        var steps: [Moving.Step] = []
        var tags: [String] = []
        var night: Bool?
    }

    /// What was seen in a file up to a time.
    private struct Part: Codable {
        var version: Int, length: Double, to = 0.0
        var moments: [FootageFile.Moment] = [], steps: [Moving.Step] = [], seen: [String: Double] = [:], looks = 0
    }
    /// Long footage goes in pieces of so many seconds: the app may be closed any time, and goes on from the last one.
    nonisolated(unsafe) static var piece = 300.0

    private static let side = 960.0
    /// How often the camera's movement is measured, and how often everything else (seconds).
    private static let fine = 0.1, coarse = 0.25
    nonisolated(unsafe) private static let ci = CIContext(options: [.cacheIntermediates: false])

    /// `filter`: what turns log footage into normal colors, the picture is judged as it will look. `kept`: where the pieces
    /// that are done are written.
    static func watch(_ url: URL, filter: String?, kept: URL? = nil, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> Result {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { return Result() }
        let (size, turn, range) = try await track.load(.naturalSize, .preferredTransform, .timeRange)
        let k = min(1, side / max(size.width, size.height))
        let settings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
            kCVPixelBufferWidthKey as String: Int(size.width * k / 2) * 2, kCVPixelBufferHeightKey as String: Int(size.height * k / 2) * 2,
        ]
        let up = FrameCompositor.orientation(for: turn), length = range.duration.seconds, end = range.end.seconds
        return try await Task.detached(priority: Footage.pace) {
            var all = Part(version: Footage.version, length: length)
            if let kept, let d = try? Data(contentsOf: kept), let p = try? JSONDecoder().decode(Part.self, from: d), p.version == all.version, abs(p.length - length) < 0.01 { all = p }
            var breath = Breath()
            repeat {
                // (a short rest goes with the piece before it)
                let from = all.to, to = end - from < piece * 1.2 ? end : from + piece
                let reader = try AVAssetReader(asset: asset), out = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
                out.alwaysCopiesSampleData = false
                reader.add(out)
                // (it begins a little sooner: how the camera moves shows between two frames)
                let start = from > 0 ? from - 2 * fine : 0
                if from > 0 || to < end { reader.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 60_000), end: to < end ? CMTime(seconds: to, preferredTimescale: 60_000) : .positiveInfinity) }
                guard reader.startReading() else { throw reader.error ?? EditError("the picture can't be read") }
                var eye = Eye(filter: filter, up: up, tagEvery: max(1, length / 10), from: from), next = start
                while let sb = out.copyNextSampleBuffer() {
                    let t = sb.presentationTimeStamp.seconds
                    guard t >= next - 1e-4, let pb = CMSampleBufferGetImageBuffer(sb) else { continue }
                    next = max(next + fine, t + fine * 0.5)
                    autoreleasepool { eye.see(pb, at: t) }
                    await breath.take()
                    progress(min(1, t / max(0.1, length)))
                }
                if reader.status == .failed { throw reader.error ?? EditError("the picture can't be read") }
                eye.add(to: &all, from: from)
                all.to = to
                if to < end, let kept { try? JSONEncoder().encode(all).write(to: kept, options: .atomic) }
            } while all.to < end
            return result(all)
        }.value
    }

    /// A photo.
    static func watch(photo url: URL) -> Result {
        guard let img = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else { return Result() }
        let k = min(1, side / max(img.extent.width, img.extent.height))
        let small = img.transformed(by: CGAffineTransform(scaleX: k, y: k))
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(nil, Int(small.extent.width / 2) * 2, Int(small.extent.height / 2) * 2, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pb)
        guard let pb else { return Result() }
        ci.render(small, to: pb)
        var eye = Eye(filter: nil, up: .up, tagEvery: 1, from: 0), all = Part(version: 0, length: 0)
        eye.see(pb, at: 0)
        eye.add(to: &all, from: 0)
        return result(all)
    }

    /// Names that say nothing.
    private static let dull: Set<String> = ["structure", "material", "textile", "clothing", "land", "machine", "conveyance", "liquid", "wood_processed", "consumer_electronics", "container", "optical_equipment", "light"]

    private static func result(_ all: Part) -> Result {
        let moments = all.moments
        let sure = all.seen.mapValues { $0 / Double(max(1, all.looks)) }
        let light = mean(moments.map(\.light))
        let day = max(sure["blue_sky"] ?? 0, sure["daytime"] ?? 0, sure["sun"] ?? 0), dark = sure["night_sky"] ?? 0
        let inside = max(sure["interior_room"] ?? 0, sure["interior_shop"] ?? 0)
        var r = Result(moments: moments, steps: all.steps)
        r.tags = sure.filter { $0.value > 0.25 && !dull.contains($0.key) }.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.prefix(10).map(\.key)
        r.night = moments.isEmpty ? nil : (dark > 0.3 && dark > day) || (light < 0.24 && day < 0.3 && inside < 0.5)
        return r
    }

    /// Only who is in this part of a file, in a second: for one whose picture isn't measured yet.
    static func faces(_ url: URL, filter: String?, _ from: Double, _ to: Double) async -> [FootageFile.Moment] {
        await Task.detached(priority: .userInitiated) {
            let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url)), step = max(coarse, (to - from) / 160)
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: side, height: side)
            let near = CMTime(seconds: step * 0.4, preferredTimescale: 600)
            (gen.requestedTimeToleranceBefore, gen.requestedTimeToleranceAfter) = (near, near)
            var out: [FootageFile.Moment] = []
            for await r in gen.images(for: stride(from: from + step / 2, to: to, by: step).map { CMTime(seconds: $0, preferredTimescale: 600) }) {
                guard var cg = try? r.image, let t = try? r.actualTime.seconds else { continue }
                autoreleasepool {
                    if let filter {
                        let p = FilterRenderer.apply(CIImage(cgImage: cg), LookFilter(id: filter))
                        cg = ci.createCGImage(p, from: p.extent) ?? cg
                    }
                    let ask = VNDetectFaceLandmarksRequest()
                    try? VNImageRequestHandler(cgImage: cg).perform([ask])
                    var m = FootageFile.Moment(at: round3(t), light: 0.5, sharp: 0, shake: 0, pan: 0, move: 0)
                    Eye.put(ask.results ?? [], &m)
                    out.append(m)
                }
            }
            return out
        }.value
    }

    /// Goes through the frames of one file.
    private struct Eye {
        let filter: String?, up: CGImagePropertyOrientation, tagEvery: Double
        private let curve: [Float]
        private var before: CVPixelBuffer?, small: [Float] = [], step: (x: Double, y: Double)?
        private var gray: (picture: CVPixelBuffer, at: Double)?, steps: [Moving.Step] = []
        private var shakes: [Double] = [], pans: [Double] = [], moves: [Double] = []
        private var nextLook = 0.0, nextTag = 0.0
        private var moments: [FootageFile.Moment] = [], seen: [String: Double] = [:], looks = 0

        init(filter: String?, up: CGImagePropertyOrientation, tagEvery: Double, from: Double) {
            (self.filter, self.up, self.tagEvery) = (filter, up, tagEvery)
            (nextLook, nextTag) = (from, from)
            // log brightness to how bright it will look
            curve = (0..<256).map { k in
                let y = Double(k) / 255
                switch filter {
                case "logNeutral":
                    let light = Self.fromAppleLog(y)
                    return Float(pow(min(1, max(0, light)), 1 / 2.2))
                case nil: return Float(y)
                default: return Float(pow(min(1, max(0, SLog3.light(y))), 1 / 2.2))
                }
            }
        }

        private static func fromAppleLog(_ y: Double) -> Double {
            var (a, b) = (-0.06, 12.0)
            for _ in 0..<40 { let m = (a + b) / 2; if SLog3.appleLog(m) < y { a = m } else { b = m } }
            return a
        }

        mutating func see(_ pb: CVPixelBuffer, at t: Double) {
            let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
            CVPixelBufferLockBaseAddress(pb, .readOnly)
            let base = CVPixelBufferGetBaseAddressOfPlane(pb, 0)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
            var now: [Float] = []
            let s = max(1, w / 120)
            now.reserveCapacity((w / s + 1) * (h / s + 1))
            for y in stride(from: 0, to: h, by: s) { for x in stride(from: 0, to: w, by: s) { now.append(curve[Int(base[y * row + x])]) } }
            let light = now.reduce(0, +) / Float(max(1, now.count))
            if small.count == now.count {
                var d: Float = 0
                for i in now.indices { d += abs(now[i] - small[i]) }
                // (of how bright the picture is: a dark street moves as much as a sunny one)
                moves.append(min(1, Double(d / Float(now.count) / max(0.08, light)) * 4))
            }
            small = now
            let looking = t >= nextLook - 1e-4
            let sharp = Self.detail(base, row, w, h, curve), half = Self.half(base, row, w, h, curve)
            CVPixelBufferUnlockBaseAddress(pb, .readOnly)
            if let half {
                steps.append(gray.map { Moving.step(from: $0.picture, to: half, at: t, after: t - $0.at, sharp: sharp) } ?? .init(at: t, sharp: sharp))
                gray = (half, t)
            }

            if let before {
                let r = VNTranslationalImageRegistrationRequest(targetedCVPixelBuffer: pb)
                try? VNImageRequestHandler(cvPixelBuffer: before).perform([r])
                if let a = r.results?.first as? VNImageTranslationAlignmentObservation {
                    let v = (x: Double(a.alignmentTransform.tx) / Double(w) * 100, y: Double(a.alignmentTransform.ty) / Double(w) * 100)
                    pans.append(hypot(v.x, v.y))
                    if let step { shakes.append(hypot(v.x - step.x, v.y - step.y)) }
                    step = v
                }
            }
            before = pb
            guard looking else { return }
            nextLook = max(nextLook + coarse, t + coarse * 0.5)

            var m = FootageFile.Moment(at: round3(t), light: round3(Double(light)), sharp: round3(sharp), shake: round3(mean(shakes)), pan: round3(mean(pans)), move: round3(mean(moves)))
            (shakes, pans, moves) = ([], [], [])
            var picture = CIImage(cvPixelBuffer: pb)
            if let filter { picture = FilterRenderer.apply(picture, LookFilter(id: filter)) }
            guard let cg = ci.createCGImage(picture, from: picture.extent) else { moments.append(m); return }
            let faces = VNDetectFaceLandmarksRequest()
            var ask: [VNRequest] = [faces]
            let classify = VNClassifyImageRequest(), tagging = t >= nextTag - 1e-4
            if tagging { ask.append(classify); nextTag = t + tagEvery }
            try? VNImageRequestHandler(cgImage: cg, orientation: up).perform(ask)
            Self.put(faces.results ?? [], &m)
            if tagging {
                looks += 1
                for o in classify.results ?? [] where o.confidence > 0.1 { seen[o.identifier, default: 0] += Double(o.confidence) }
            }
            moments.append(m)
        }

        /// Who is in a frame.
        static func put(_ all: [VNFaceObservation], _ m: inout FootageFile.Moment) {
            let found = all.filter { $0.confidence > 0.5 }
            m.faces = found.count
            if !found.isEmpty {
                m.who = found.sorted { $0.boundingBox.height > $1.boundingBox.height }.prefix(4).map { f in
                    let ys = f.landmarks?.innerLips?.normalizedPoints.map(\.y) ?? []
                    return FootageFile.Face(x: round3(f.boundingBox.midX), y: round3(1 - f.boundingBox.midY), size: round3(f.boundingBox.height), mouth: round3(Double((ys.max() ?? 0) - (ys.min() ?? 0))))
                }.sorted { $0.x < $1.x }
            }
            if let f = found.max(by: { $0.boundingBox.height < $1.boundingBox.height }) {
                m.face = round3(f.boundingBox.height)
                m.front = abs(f.yaw?.doubleValue ?? 0) < 0.45 && abs(f.pitch?.doubleValue ?? 0) < 0.5
                if let lips = f.landmarks?.innerLips?.normalizedPoints, let a = lips.map(\.y).min(), let b = lips.map(\.y).max() { m.mouth = round3(Double(b - a)) }
            }
        }

        /// Puts what it saw since `from` to the rest of the file.
        func add(to all: inout Part, from: Double) {
            all.moments += moments.filter { $0.at >= from - 1e-3 }
            all.steps += steps.filter { $0.at >= from - 1e-3 }
            all.seen.merge(seen) { $0 + $1 }
            all.looks += looks
        }

        /// The picture in gray as it will look, half the size.
        private static func half(_ p: UnsafePointer<UInt8>, _ row: Int, _ w: Int, _ h: Int, _ curve: [Float]) -> CVPixelBuffer? {
            var out: CVPixelBuffer?
            CVPixelBufferCreate(nil, w / 2, h / 2, kCVPixelFormatType_OneComponent8, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &out)
            guard let out else { return nil }
            CVPixelBufferLockBaseAddress(out, [])
            defer { CVPixelBufferUnlockBaseAddress(out, []) }
            guard let d = CVPixelBufferGetBaseAddress(out)?.assumingMemoryBound(to: UInt8.self) else { return nil }
            let r = CVPixelBufferGetBytesPerRow(out), look = curve.map { $0 * 255 / 4 }
            look.withUnsafeBufferPointer { c in
                for y in 0..<(h / 2) { for x in 0..<(w / 2) {
                    let a = 2 * y * row + 2 * x
                    d[y * r + x] = UInt8(min(255, c[Int(p[a])] + c[Int(p[a + 1])] + c[Int(p[a + row])] + c[Int(p[a + row + 1])]))
                } }
            }
            return out
        }

        /// How much fine detail there is in the sharpest quarter of the picture (the background may be out of focus).
        private static func detail(_ p: UnsafePointer<UInt8>, _ row: Int, _ w: Int, _ h: Int, _ curve: [Float]) -> Double {
            let columns = 10, rows = 6, tw = (w - 2) / columns, th = (h - 2) / rows
            guard tw > 4, th > 4 else { return 0 }
            var tiles: [Float] = []
            curve.withUnsafeBufferPointer { c in
                for j in 0..<rows { for i in 0..<columns {
                    var sum: Float = 0
                    for y in stride(from: 1 + j * th, to: 1 + (j + 1) * th, by: 2) {
                        let r = p + y * row
                        for x in (1 + i * tw)..<(1 + (i + 1) * tw) {
                            sum += abs(4 * c[Int(r[x])] - c[Int(r[x - 1])] - c[Int(r[x + 1])] - c[Int((r - row)[x])] - c[Int((r + row)[x])])
                        }
                    }
                    tiles.append(sum / Float(tw * (th / 2)))
                } }
            }
            let top = tiles.sorted(by: >).prefix(columns * rows / 4)
            return Double(top.reduce(0, +) / Float(top.count)) * 100
        }
    }

    private static func mean(_ v: [Double]) -> Double { v.isEmpty ? 0 : v.reduce(0, +) / Double(v.count) }
    private static func round3(_ v: Double) -> Double { v.isFinite ? (v * 1000).rounded() / 1000 : 0 }

    /// The stretches worth using as a short shot: sharp for this file, the camera calm enough, light. A long good
    /// stretch is given as its best three seconds, a few times.
    static func good(_ m: [FootageFile.Moment], length: Double) -> [FootageFile.Good] {
        guard m.count >= 3 else { return [] }
        let best = m.map(\.sharp).sorted()[m.count * 8 / 10]
        func score(_ x: FootageFile.Moment) -> Double {
            guard best > 0 else { return 0 }
            let s = min(1, x.sharp / best)
            if s < 0.55 || x.shake > 2.5 { return 0 }
            let calm = max(0, 1 - x.shake / 2.5), alive = min(1, x.move * 2), person = x.face > 0.05 ? 0.1 : 0
            let all: Double = 0.5 * s + 0.25 * calm + 0.15 * alive + person
            return x.light < 0.06 || x.light > 0.92 ? all * 0.3 : all
        }
        let v = m.map(score)
        var out: [FootageFile.Good] = [], a = 0
        func add(_ i: Int, _ j: Int) {   // moments i..<j
            let to = j < m.count ? m[j].at : length
            guard to - m[i].at >= 0.8 else { return }
            out.append(FootageFile.Good(from: m[i].at, to: to, score: Int((v[i..<j].reduce(0, +) / Double(j - i) * 100).rounded())))
        }
        while a < v.count {
            guard v[a] > 0 else { a += 1; continue }
            var b = a
            while b < v.count, v[b] > 0 { b += 1 }
            let three = 12
            if b - a <= three * 2 { add(a, b) } else {
                // its best windows, not over each other
                var windows: [(at: Int, sum: Double)] = [], taken: [Int] = []
                for i in a...(b - three) { windows.append((i, v[i..<(i + three)].reduce(0.0, +))) }
                windows.sort { x, y in x.sum == y.sum ? x.at < y.at : x.sum > y.sum }
                while let w = windows.first, taken.count < 5 {
                    taken.append(w.at)
                    windows.removeAll { x in abs(x.at - w.at) < three * 3 / 2 }
                }
                for i in taken.sorted() { add(i, i + three) }
            }
            a = b
        }
        return out
    }

    /// Where someone looks at the camera and their mouth moves while something is said.
    static func talk(_ m: [FootageFile.Moment], _ words: [Spoken.Word]) -> [FootageFile.Span] {
        var out: [FootageFile.Span] = []
        for w in words {
            if let l = out.last, w.from - l.to < 1.2 { out[out.count - 1].to = w.to } else { out.append(FootageFile.Span(from: w.from, to: w.to)) }
        }
        return out.filter { s in
            let here = m.filter { $0.at >= s.from - 0.2 && $0.at <= s.to + 0.2 }
            guard s.length > 0.6, here.count >= 3 else { return false }
            let facing = here.filter { $0.front && $0.face > 0.06 }
            guard Double(facing.count) > 0.5 * Double(here.count) else { return false }
            let open = facing.map(\.mouth), mid = mean(open)
            return sqrt(mean(open.map { ($0 - mid) * ($0 - mid) })) > 0.012
        }
    }
}
