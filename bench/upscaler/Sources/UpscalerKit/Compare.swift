import CoreGraphics
import Foundation

/// One tested shot, read from a JSON file kept outside the repo (it names private footage).
public struct Shot: Codable {
    public var name: String
    public var title: String
    public var lines: [String]?
    /// A video or a picture.
    public var file: String
    public var start: Double?
    /// How many frames to go through and which one to show.
    public var frames: Int?
    public var pick: Int?
    /// Cut out of the source: x, y, width, height.
    public var crop: [Int]?
    /// Make the picture this many times smaller first; the picture before that is the original to compare with.
    public var shrink: Int?
    /// Send it through H.264 with this data rate first.
    public var kbps: Int?
    public var scale: Int
    /// S-Log3 footage: turn it to normal colours first.
    public var log: Bool?
    /// Try three ways of working with LOG instead of the plain comparison.
    public var logWays: Bool?
    /// Left top corners (in the big picture) of the windows to show, and their size. `zoom` 2 shows dots doubled.
    public var views: [[Int]]
    public var cell: [Int]?
    public var zoom: Int?
    /// Also make a side by side video.
    public var video: Bool?
}

public struct Score: Codable {
    public var shot: String, model: String
    public var likeness: Measure.Likeness?
    /// Changes between frames in the places that stand: every dot, and only what is bigger than about 4 dots (the eye
    /// sees the second one as flicker, the first one also counts fine grain).
    public var shimmer: Double?, flicker: Double?, stillShare: Double?
    public var brightness: Double
}

public final class Comparison {
    let models: Models, look: LogLook, out: URL, work: URL
    private var made: [String: Upscaler] = [:]

    public init(models: Models, look: LogLook, out: URL, work: URL) {
        self.models = models
        self.look = look
        self.out = out
        self.work = work
    }

    private func upscaler(_ k: Models.Kind, still: Bool) throws -> Upscaler {
        let key = "\(k)\(still)"
        if let u = made[key] { return u }
        let u = try models.make(k, still: still)
        made[key] = u
        return u
    }

    private struct Input {
        var list: [Picture] = [], truth: [Picture] = [], first: Picture, crop: CGRect, fps = 30.0, still = false
    }

    private func load(_ s: Shot, look: LogLook?) throws -> Input {
        let file = URL(fileURLWithPath: s.file)
        var whole: Picture?, big: [Picture] = [], small: [Picture] = [], rect = CGRect.zero
        let pick = s.pick ?? 0
        func take(_ i: Int, _ frame: Picture) {
            var p = frame
            let c = s.crop ?? [0, 0, p.w, p.h]
            rect = CGRect(x: c[0], y: c[1], width: c[2], height: c[3])
            if i == pick || whole == nil { whole = look?.apply(p) ?? p }
            p = p.window(x: c[0], y: c[1], w: c[2], h: c[3])
            if let look { p = look.apply(p) }
            p = p.clamped()
            if let n = s.shrink {
                big.append(p)
                small.append(p.resized(w: p.w / n, h: p.h / n).clamped())
            } else {
                small.append(p)
            }
        }
        let photo = ["jpg", "jpeg", "png", "gif", "heic", "webp"].contains(file.pathExtension.lowercased())
        if photo { take(0, try Picture(file: file)) } else { try Clip.frames(file, start: s.start ?? 0, count: s.frames ?? 8) { take($0, $1) } }
        let fps = photo ? 30 : Clip.fps(file)
        if let k = s.kbps { small = try Clip.squeezed(small, fps: fps, kbps: k, temp: work) }
        return Input(list: small, truth: big, first: whole!, crop: rect, fps: fps, still: photo)
    }

    /// One shot: numbers, a side by side picture for every view and possibly a video.
    public func run(_ s: Shot) throws -> [Score] {
        if s.logWays == true { return try logWays(s) }
        let input = try load(s, look: s.log == true ? look : nil)
        let small = input.list[0], w = small.w * s.scale, h = small.h * s.scale, pick = min(s.pick ?? 0, input.list.count - 1)
        print("\(s.name): \(small.size) -> \(w)x\(h), \(input.list.count) snímků")
        var masks: [[Float]] = []   // where the scene stands, judged on the plain resize
        var results: [Score] = [], shown: [Models.Kind: Picture] = [:]
        var film: [Models.Kind: [CGImage]] = [:]
        let cell = s.cell ?? [640, 640], zoom = s.zoom ?? 1

        func window(_ p: Picture, _ v: [Int]) -> CGImage {
            let part = p.window(x: v[0], y: v[1], w: cell[0] / zoom, h: cell[1] / zoom).clamped()
            if zoom == 1 { return part.cgImage }
            return Picture(w: cell[0], h: cell[1]) { x, y in
                let i = y / zoom * part.w + x / zoom
                return (part.planes[0][i], part.planes[1][i], part.planes[2][i])
            }.cgImage
        }
        for k in Models.Kind.allCases {
            let u = try upscaler(k, still: input.still)
            var before: [Float]?, sums = Measure.Likeness(psnr: 0, ssim: 0, detail: 0, match: 0), bright = 0.0
            let shimmer = Measure.Shimmer(w: w, h: h), flicker = Measure.Shimmer(w: w, h: h), nothing = [Float](repeating: 0, count: w * h)
            for (i, p) in input.list.enumerated() {
                let big = try u.enlarge(p, scale: s.scale, fresh: i == 0), y = big.luma
                if k == .plain { masks.append(before.map { Measure.still($0, y, w: w, h: h) } ?? []) }
                shimmer.add(y, still: masks[i].isEmpty ? nothing : masks[i])
                if input.list.count > 1 { flicker.add(Measure.blurred(y, w, h, 2), still: masks[i].isEmpty ? nothing : masks[i]) }
                before = y
                bright += Double(y.reduce(0, +)) / Double(w * h)
                if !input.truth.isEmpty {
                    let l = Measure.likeness(y, input.truth[i].luma, w: w, h: h)
                    sums.psnr += l.psnr; sums.ssim += l.ssim; sums.detail += l.detail; sums.match += l.match
                }
                if i == pick { shown[k] = big }
                if s.video == true { film[k, default: []].append(window(big, s.views[0])) }
            }
            let n = Double(input.list.count)
            let share = masks.dropFirst().reduce(0.0) { $0 + Double($1.reduce(0, +)) } / max(n - 1, 1) / Double(w * h)
            results.append(Score(shot: s.name, model: k.title,
                                 likeness: input.truth.isEmpty ? nil : .init(psnr: sums.psnr / n, ssim: sums.ssim / n, detail: sums.detail / n, match: sums.match / n),
                                 shimmer: input.list.count > 1 ? shimmer.value : nil, flicker: input.list.count > 1 ? flicker.value : nil, stillShare: input.list.count > 1 ? share : nil, brightness: bright / n))
        }
        if input.truth.count > 1 {
            let shimmer = Measure.Shimmer(w: w, h: h), flicker = Measure.Shimmer(w: w, h: h), nothing = [Float](repeating: 0, count: w * h)
            for (i, t) in input.truth.enumerated() {
                let y = t.luma, m = masks[i].isEmpty ? nothing : masks[i]
                shimmer.add(y, still: m)
                flicker.add(Measure.blurred(y, w, h, 2), still: m)
            }
            results.append(Score(shot: s.name, model: "Originál", likeness: nil, shimmer: shimmer.value, flicker: flicker.value, stillShare: nil,
                                 brightness: input.truth.map { Double($0.luma.reduce(0, +)) / Double(w * h) }.reduce(0, +) / Double(input.truth.count)))
        }

        for (n, v) in s.views.enumerated() {
            var cells: [Board.Cell] = []
            if input.truth.isEmpty {
                // no original: show what goes in, dots enlarged
                let source = input.list[pick], f = s.scale
                let blocks = Picture(w: w, h: h) { x, y in
                    let i = y / f * source.w + x / f
                    return (source.planes[0][i], source.planes[1][i], source.planes[2][i])
                }
                cells.append(.init("Vstup", "body zdroje, \(small.size)", window(blocks, v)))
            } else {
                cells.append(.init("Originál", "skutečný záběr, \(w)x\(h)", window(input.truth[pick], v)))
            }
            for k in Models.Kind.allCases {
                let score = results.first { $0.model == k.title }?.likeness
                let note = score.map { String(format: "podobnost %.1f %%, detailů %.0f %%", $0.ssim * 100, $0.detail * 100) } ?? "\(s.scale)x"
                cells.append(.init(k.title, note, window(shown[k]!, v)))
            }
            // where in the frame we are
            let f = s.shrink == nil ? Double(s.scale) : 1
            let place = CGRect(x: input.crop.minX + Double(v[0]) / f, y: input.crop.minY + Double(v[1]) / f, width: Double(cell[0] / zoom) / f, height: Double(cell[1] / zoom) / f)
            cells.append(.init("Kde to je", "celý záběr, \(input.first.size)", Board.map(input.first, window: place, cell: (cell[0], cell[1]))))
            let board = Board.draw(title: s.title, lines: s.lines ?? [], cells: cells, columns: 2, cell: (cell[0], cell[1]))
            try saveImage(board, out.appendingPathComponent(s.name + (s.views.count > 1 ? "-\(n + 1)" : "") + ".png"))
        }
        if s.video == true {
            let kinds = Models.Kind.allCases, count = input.list.count
            var writer: Clip.Writer?
            for i in 0..<count {
                let b = Board.draw(title: s.title, lines: s.lines ?? [],
                                   cells: kinds.map { .init($0.title, "\(s.scale)x, bod na bod", film[$0]![i]) }, columns: 2, cell: (cell[0], cell[1]))
                if writer == nil { writer = try .init(out.appendingPathComponent(s.name + ".mp4"), w: b.width / 2 * 2, h: b.height / 2 * 2, fps: input.fps, kbps: 45_000) }
                try writer!.add(b)
            }
            try writer?.finish()
        }
        return results
    }

    /// LOG three ways: normal colours first, the flat LOG picture as it is, and only its brightness.
    private func logWays(_ s: Shot) throws -> [Score] {
        let raw = try load(s, look: nil), done = try load(s, look: look)
        let small = raw.list[0], w = small.w * s.scale, h = small.h * s.scale, pick = min(s.pick ?? 0, raw.list.count - 1)
        print("\(s.name): \(small.size) -> \(w)x\(h), LOG třemi cestami")
        let cell = s.cell ?? [420, 420], v = s.views[0]
        func window(_ p: Picture) -> CGImage { p.window(x: v[0], y: v[1], w: cell[0], h: cell[1]).clamped().cgImage }
        let ways = ["Nejdřív převod", "Přímo LOG", "Jen jas z LOGu"]
        var results: [Score] = [], cells: [Board.Cell] = []
        let plain = look.apply(try upscaler(.plain, still: false).enlarge(raw.list[pick], scale: s.scale, fresh: true))
        if !done.truth.isEmpty { cells.append(.init("Originál", "skutečný záběr", window(done.truth[pick]))) }
        cells.append(.init("Obyčejné zvětšení", "", window(plain)))
        cells.append(.init("Kde to je", "", Board.map(done.first, window: CGRect(x: done.crop.minX + Double(v[0]), y: done.crop.minY + Double(v[1]), width: Double(cell[0]), height: Double(cell[1])), cell: (cell[0], cell[1]))))
        for k in [Models.Kind.piper, .esrgan, .apple] {
            for (n, way) in ways.enumerated() {
                let u = try upscaler(k, still: false)
                var last: Picture?
                for i in 0...pick {
                    switch n {
                    case 0: last = try u.enlarge(done.list[i], scale: s.scale, fresh: i == 0)
                    case 1: last = look.apply(try u.enlarge(raw.list[i], scale: s.scale, fresh: i == 0))
                    default:
                        let p = raw.list[i], y = p.luma, grey = Picture(w: p.w, h: p.h, planes: [y, y, y])
                        let big = try u.enlarge(grey, scale: s.scale, fresh: i == 0)
                        last = look.apply(p.resized(w: w, h: h).withLuma(big.luma))
                    }
                }
                let l = done.truth.isEmpty ? nil : Measure.likeness(last!.luma, done.truth[pick].luma, w: w, h: h)
                results.append(Score(shot: s.name, model: "\(k.title), \(way.lowercased())", likeness: l, shimmer: nil, flicker: nil, stillShare: nil,
                                     brightness: Double(last!.luma.reduce(0, +)) / Double(w * h)))
                cells.append(.init(k.title, way + (l.map { String(format: ", %.1f %%", $0.ssim * 100) } ?? ""), window(last!)))
            }
        }
        try saveImage(Board.draw(title: s.title, lines: s.lines ?? [], cells: cells, columns: 3, cell: (cell[0], cell[1])), out.appendingPathComponent(s.name + ".png"))
        return results
    }
}
