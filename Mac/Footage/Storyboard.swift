import AVFoundation
import CoreImage
import Vision

/// A file at a glance: where its picture changes, and one frame for every such part. Chosen by the app and kept, so a
/// second look costs nothing. What is said and heard in each part is put beside it when somebody asks (`Overview`).
struct PictureBoard: Codable, Equatable, Sendable {
    struct Cell: Codable, Equatable, Sendable {
        var from: Double, to: Double
        /// The frame that shows it best.
        var at: Double
        /// How different it is from the part before it (0 the same picture, about 1 another place).
        var change: Double
        /// What is written in that frame.
        var reads: String?
    }

    var version: Int
    var cells: [Cell]
    /// Somebody looked for what is written in the frames.
    var read: Bool?
    /// Its frames were chosen before the picture was measured: from the middle of every part, not where it is sharpest.
    var rough: Bool?

    /// Fewer parts: the ones most alike, next to each other, become one first. `all`: parts of more files in a row, they
    /// share the pictures there is room for.
    static func fewer(_ all: [[Cell]], _ most: Int) -> [[Cell]] {
        var all = all
        var count = all.reduce(0) { $0 + $1.count }
        let whole = max(1, all.joined().reduce(0) { $0 + $1.to - $1.from })
        while count > most {
            var best: (cost: Double, file: Int, cell: Int)?
            for (i, c) in all.enumerated() where c.count > 1 {
                for k in 1..<c.count {
                    let short = min(c[k].to - c[k].from, c[k - 1].to - c[k - 1].from)
                    let long = (c[k].to - c[k - 1].from) / whole
                    // (a flash of another picture says less than a part one can use)
                    let cost = c[k].change * min(1, max(0.3, short / 2)) + long
                    if best == nil || cost < best!.cost { best = (cost, i, k) }
                }
            }
            guard let b = best else { break }
            let x = all[b.file][b.cell - 1], y = all[b.file][b.cell]
            let longer = x.to - x.from >= y.to - y.from ? x : y
            all[b.file][b.cell - 1] = Cell(from: x.from, to: y.to, at: longer.at, change: x.change, reads: longer.reads ?? x.reads ?? y.reads)
            all[b.file].remove(at: b.cell)
            count -= 1
        }
        return all
    }
}

@MainActor
enum Storyboard {
    /// Goes up when parts are chosen in another way.
    static let version = 1
    /// The longer side of a kept frame.
    nonisolated static let side = 480
    nonisolated private static let most = 120
    nonisolated(unsafe) private static let ci = CIContext(options: [.cacheIntermediates: false])

    nonisolated private static func folder(_ key: String) -> URL { Footage.store.appendingPathComponent("boards/\(key)", isDirectory: true) }
    nonisolated private static func saved(_ key: String) -> PictureBoard? {
        let b = (try? Data(contentsOf: folder(key).appendingPathComponent("board.json"))).flatMap { try? JSONDecoder().decode(PictureBoard.self, from: $0) }
        return b?.version == version ? b : nil
    }
    static func isReady(_ f: FootageFile) -> Bool { f.kind != .video || f.problem != nil || (f.unseen == true ? saved(f.key)?.read == true : isReady(f.key)) }
    static func isReady(_ key: String) -> Bool { saved(key).map { $0.read == true && $0.rough != true } ?? false }

    /// The parts of a file, looked for now when nobody did yet, with their frames kept.
    static func board(_ url: URL, _ f: FootageFile) async throws -> PictureBoard {
        guard f.kind == .video, f.problem == nil, f.length > 0 else { return PictureBoard(version: version, cells: f.kind == .photo ? [.init(from: 0, to: 0, at: 0, change: 1)] : []) }
        func good(_ b: PictureBoard) -> Bool { b.rough != true || f.unseen == true }
        if let b = saved(f.key), good(b) { return b }
        return try await InWork.alone("board-" + f.key, "") { _ in
            let was = saved(f.key)
            if let was, good(was) { return was }
            guard FileManager.default.fileExists(atPath: url.path) else { throw EditError("its file isn't on this Mac now (is its disk connected?)") }
            var b: PictureBoard
            if let was {
                // (the parts stay, now it is known where each of them looks best)
                b = was
                b.rough = nil
                for k in b.cells.indices { b.cells[k].at = r(best(b.cells[k].from, b.cells[k].to, f.moments)) }
            } else { b = PictureBoard(version: version, cells: try await parts(url, f), rough: f.unseen) }
            // (one bad place in a file doesn't take the others with it)
            var bad: Error?, good = 0
            for c in b.cells { do { _ = try await frame(url, f, c.at); good += 1 } catch { bad = error } }
            if let bad, good == 0 { throw bad }
            try JSONEncoder().encode(b).write(to: folder(f.key).appendingPathComponent("board.json"), options: .atomic)
            return b
        }
    }

    /// Finds what is written in the frames of a board. On its own, because the Mac gets its reading ready for most of a
    /// minute the first time in every new version of the app, and nobody should wait for that.
    static func readSigns(_ url: URL, _ f: FootageFile) async throws {
        guard f.kind == .video, f.problem == nil, let b = saved(f.key), b.read != true else { return }
        try await InWork.alone("board-" + f.key, "") { _ in
            guard var b = saved(f.key), b.read != true else { return }
            for (k, t) in try await written(url, b.cells.map(\.at), log: f.filter).enumerated() { b.cells[k].reads = t }
            b.read = true
            try JSONEncoder().encode(b).write(to: folder(f.key).appendingPathComponent("board.json"), options: .atomic)
        }
        canRead = true
    }
    /// The Mac has its reading ready, a picture takes a tenth of a second.
    private(set) static var canRead = false

    /// What is written in the chosen frames, read from bigger ones than the kept.
    nonisolated private static func written(_ url: URL, _ at: [Double], log: String?) async throws -> [String?] {
        try await Task.detached(priority: Footage.pace) {
            let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 1280, height: 1280)
            let near = CMTime(seconds: 0.2, preferredTimescale: 600)
            (gen.requestedTimeToleranceBefore, gen.requestedTimeToleranceAfter) = (near, near)
            var out: [String?] = [], breath = Breath()
            for t in at {
                var picture = try? await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)).image
                if let l = log, let i = picture {
                    let p = FilterRenderer.apply(CIImage(cgImage: i), LookFilter(id: l))
                    picture = ci.createCGImage(p, from: p.extent) ?? i
                }
                out.append(picture.flatMap { i in autoreleasepool { Meeting.reads(i) } })
                await breath.take()
            }
            return out
        }.value
    }

    /// One frame as it will look (log in normal colors), small, kept for the next time.
    static func frame(_ url: URL, _ f: FootageFile, _ at: Double) async throws -> CGImage {
        let t = f.kind == .photo ? 0 : min(max(0, at), max(0, f.length - 0.05))
        let place = folder(f.key).appendingPathComponent("\(Int((t * 1000).rounded())).jpg")
        if let s = CGImageSourceCreateWithURL(place as CFURL, nil), let i = CGImageSourceCreateImageAtIndex(s, 0, nil) { return i }
        var i: CGImage
        // (a photo in a project is a short film of it)
        if f.kind == .photo, Footage.kind(url) == .photo {
            let small: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: side]
            guard let s = CGImageSourceCreateWithURL(url as CFURL, nil), let p = CGImageSourceCreateThumbnailAtIndex(s, 0, small as CFDictionary) else { throw EditError("the photo \(f.name) can't be read") }
            i = p
        } else {
            let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: side, height: side)
            (gen.requestedTimeToleranceBefore, gen.requestedTimeToleranceAfter) = (.zero, .zero)
            let time = CMTime(seconds: t, preferredTimescale: 600)
            do { i = try await gen.image(at: time).image } catch {
                // (the sound is longer than the picture, or a frame is damaged: the nearest one before)
                (gen.requestedTimeToleranceBefore, gen.requestedTimeToleranceAfter) = (CMTime(seconds: 2, preferredTimescale: 600), CMTime(seconds: 0.5, preferredTimescale: 600))
                i = try await gen.image(at: time).image
            }
        }
        if let l = f.filter {
            let p = FilterRenderer.apply(CIImage(cgImage: i), LookFilter(id: l))
            i = ci.createCGImage(p, from: p.extent) ?? i
        }
        try? FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
        let d = NSMutableData()
        if let to = CGImageDestinationCreateWithData(d, "public.jpeg" as CFString, 1, nil) {
            CGImageDestinationAddImage(to, i, [kCGImageDestinationLossyCompressionQuality: 0.72] as CFDictionary)
            if CGImageDestinationFinalize(to) { try? (d as Data).write(to: place, options: .atomic) }
        }
        return i
    }

    /// Where the picture becomes another one. Compared by what is in it (Apple's own print of a picture), so a hand that
    /// shakes or a light that flickers isn't a change, a new place, person or size of the shot is.
    private static func parts(_ url: URL, _ f: FootageFile) async throws -> [PictureBoard.Cell] {
        let step = f.length <= 180 ? 0.5 : f.length <= 1200 ? 1.0 : 2.0
        let looks = try await prints(url, f.length, step)
        let cuts = Self.cuts(looks.map(\.at), length: f.length) { a, b in
            var d: Float = 0
            try? looks[a].print.computeDistance(&d, to: looks[b].print)
            return Double(d)
        }
        return cells(cuts, f)
    }

    nonisolated private static func prints(_ url: URL, _ length: Double, _ step: Double) async throws -> [(at: Double, print: VNFeaturePrintObservation)] {
        try await Task.detached(priority: Footage.pace) {
            let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 300, height: 300)
            // (whichever frame near it is the quickest to get)
            let near = CMTime(seconds: step * 0.45, preferredTimescale: 600)
            (gen.requestedTimeToleranceBefore, gen.requestedTimeToleranceAfter) = (near, near)
            let times = stride(from: min(step / 2, length / 2), to: length, by: step).map { CMTime(seconds: $0, preferredTimescale: 600) }
            var out: [(at: Double, print: VNFeaturePrintObservation)] = [], breath = Breath()
            for await r in gen.images(for: times) {
                guard let i = try? r.image, let t = try? r.actualTime.seconds else { continue }
                autoreleasepool {
                    let ask = VNGenerateImageFeaturePrintRequest()
                    try? VNImageRequestHandler(cgImage: i).perform([ask])
                    if let p = ask.results?.first as? VNFeaturePrintObservation, t > (out.last?.at ?? -1) { out.append((t, p)) }
                }
                await breath.take()
            }
            return out
        }.value
    }

    /// How different a picture has to be from the one before, and from where the part began. Measured: a talking head
    /// that waves its hands stays under 0.6 (0.7 from the beginning), another place is over 0.8 (1.3).
    nonisolated static let other = (step: 0.7, way: 0.85)

    /// Where a new part starts and how different it is: another picture than the one before, or a slow way far enough
    /// from where the part began.
    nonisolated static func cuts(_ at: [Double], length: Double, _ far: (Int, Int) -> Double) -> [(at: Double, change: Double)] {
        guard !at.isEmpty else { return [(0, 1)] }
        var out: [(at: Double, change: Double)] = [(0, 1)], start = 0
        for k in 1..<max(1, at.count) {
            let step = far(k - 1, k), way = far(start, k)
            guard step > other.step || way > other.way else { continue }
            out.append(((at[k - 1] + at[k]) / 2, max(step, way)))
            start = k
        }
        return out
    }

    /// Parts with their frames: very short ones join a neighbour, a long one (someone talks for a minute) is cut where
    /// they pause.
    nonisolated static func cells(_ cuts: [(at: Double, change: Double)], _ f: FootageFile) -> [PictureBoard.Cell] {
        var parts: [(from: Double, to: Double, change: Double)] = []
        for (k, c) in cuts.enumerated() {
            let to = k + 1 < cuts.count ? cuts[k + 1].at : f.length
            if let l = parts.last, l.to - l.from < 0.9 { parts[parts.count - 1] = (l.from, to, max(l.change, c.change)) } else { parts.append((c.at, to, c.change)) }
        }
        if parts.count > 1, let l = parts.last, l.to - l.from < 0.9 { parts.removeLast(); parts[parts.count - 1].to = l.to }
        let longest = max(8, f.length / 24)
        var out: [PictureBoard.Cell] = []
        for p in parts {
            let n = max(1, Int(((p.to - p.from) / longest).rounded(.up)))
            var from = p.from
            for k in 1...n {
                var to = k == n ? p.to : p.from + (p.to - p.from) * Double(k) / Double(n)
                if k < n { to = max(from + 1, pause(near: to, within: longest / 4, f.words)) }
                guard to > from else { continue }
                out.append(PictureBoard.Cell(from: r(from), to: r(to), at: r(best(from, to, f.moments)), change: r(k == 1 ? p.change : 0.05)))
                from = to
            }
        }
        return PictureBoard.fewer([out], most)[0]
    }

    nonisolated private static func r(_ v: Double) -> Double { (v * 100).rounded() / 100 }

    /// The middle of the longest pause around a time (the time itself when nobody pauses there).
    nonisolated private static func pause(near t: Double, within d: Double, _ words: [Spoken.Word]) -> Double {
        var best = (gap: 0.15, at: t)
        for (a, b) in zip(words, words.dropFirst()) where b.from > t - d && a.to < t + d && b.from - a.to > best.gap { best = (b.from - a.to, (a.to + b.from) / 2) }
        return min(max(best.at, t - d), t + d)
    }

    /// The sharpest and calmest moment, not right at the edges, rather one where a face looks at the camera.
    nonisolated private static func best(_ a: Double, _ b: Double, _ m: [FootageFile.Moment]) -> Double {
        let edge = min(0.4, (b - a) / 4), here = m.filter { $0.at >= a + edge && $0.at <= b - edge }
        let top = here.map(\.sharp).max() ?? 0
        func score(_ x: FootageFile.Moment) -> Double {
            let clear = top > 0 ? x.sharp / top : 0, dark = x.light < 0.06 || x.light > 0.94 ? 0.5 : 0
            return clear - min(1, x.shake / 2.5) * 0.4 + (x.front && x.face > 0.06 ? 0.25 : 0) - dark
        }
        return here.max { score($0) < score($1) }?.at ?? (a + b) / 2
    }
}
