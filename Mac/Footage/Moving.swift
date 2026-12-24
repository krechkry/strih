import CoreVideo
import Foundation
import Vision

/// How the camera moves, measured from the way the picture flows between frames a tenth of a second apart. A shot worth
/// using is where it stands or goes one way evenly. Setting up, the jerk before the end and the way back between two
/// takes in one file are what an editor cuts off.
enum Moving {
    /// What the picture did in one step, in percent of its width a second: to the side, up and down, at the edge by
    /// getting bigger, at the edge by turning. `depth`: how much faster near things go than far ones.
    struct Step: Codable, Equatable, Sendable {
        var at: Double
        var x = 0.0, y = 0.0, zoom = 0.0, turn = 0.0
        var depth = 0.0
        /// Detail in the picture, no unit.
        var sharp: Double
        fileprivate var ways: [Double] { [x, y, zoom, turn] }
    }

    /// Fits one shift, one zoom and one turn to the flow. What moves by itself (people, machines) is left out.
    static func step(from a: CVPixelBuffer, to b: CVPixelBuffer, at t: Double, after gap: Double, sharp: Double) -> Step {
        var s = Step(at: t, sharp: sharp)
        let ask = VNGenerateOpticalFlowRequest(targetedCVPixelBuffer: b)
        ask.computationAccuracy = .medium
        ask.outputPixelFormat = kCVPixelFormatType_TwoComponent32Float
        try? VNImageRequestHandler(cvPixelBuffer: a).perform([ask])
        guard gap > 0.01, let f = ask.results?.first?.pixelBuffer else { return s }
        CVPixelBufferLockBaseAddress(f, .readOnly)
        CVPixelBufferLockBaseAddress(a, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(f, .readOnly); CVPixelBufferUnlockBaseAddress(a, .readOnly) }
        let w = CVPixelBufferGetWidth(a), h = CVPixelBufferGetHeight(a), row = CVPixelBufferGetBytesPerRow(a)
        guard let g = CVPixelBufferGetBaseAddress(a)?.assumingMemoryBound(to: UInt8.self), let p = CVPixelBufferGetBaseAddress(f)?.assumingMemoryBound(to: Float.self) else { return s }
        let fw = CVPixelBufferGetWidth(f), fh = CVPixelBufferGetHeight(f), fr = CVPixelBufferGetBytesPerRow(f) / 4, k = Double(fw)
        var pts: [(x: Double, y: Double, u: Double, v: Double)] = []
        // only where there is something to hold on to, a plain wall flows any way
        for y in stride(from: 10, to: h - 10, by: 10) { for x in stride(from: 10, to: w - 10, by: 10) {
            var e = 0
            for dy in stride(from: -4, through: 4, by: 2) { for dx in stride(from: -4, through: 4, by: 2) {
                let o = (y + dy) * row + x + dx
                e += abs(Int(g[o + 1]) - Int(g[o - 1])) + abs(Int(g[o + row]) - Int(g[o - row]))
            } }
            guard e > 120 else { continue }
            let fx = x * fw / w, fy = y * fh / h, q = fy * fr + fx * 2
            pts.append(((Double(fx) - Double(fw) / 2) / k, (Double(fy) - Double(fh) / 2) / k, Double(p[q]) / k, Double(p[q + 1]) / k))
        } }
        guard pts.count >= 12 else { return s }
        func middle(_ v: [Double]) -> Double { v.sorted()[v.count / 2] }
        var tx = middle(pts.map(\.u)), ty = middle(pts.map(\.v)), a = 0.0, b = 0.0
        for _ in 0..<12 {
            let rest: [Double] = pts.map { z in
                let u: Double = tx + a * z.x - b * z.y, v: Double = ty + b * z.x + a * z.y
                return hypot(z.u - u, z.v - v)
            }
            let near: Double = max(0.0004, middle(rest) * 1.5)
            let trust: [Double] = rest.map { (r: Double) -> Double in r < near ? 1.0 : (near / r) * (near / r) }
            let all: Double = trust.reduce(0, +)
            var (mx, my, mu, mv) = (0.0, 0.0, 0.0, 0.0)
            for (z, o) in zip(pts, trust) { mx += o * z.x / all; my += o * z.y / all; mu += o * z.u / all; mv += o * z.v / all }
            var (size, along, across) = (0.0, 0.0, 0.0)
            for (z, o) in zip(pts, trust) {
                let x = z.x - mx, y = z.y - my, u = z.u - mu, v = z.v - mv
                size += o * (x * x + y * y)
                along += o * (x * u + y * v)
                across += o * (x * v - y * u)
            }
            guard size > 0 else { break }
            (a, b) = (along / size, across / size)
            (tx, ty) = (mu - a * mx + b * my, mv - b * mx - a * my)
        }
        let one = 100 / gap
        (s.x, s.y, s.zoom, s.turn) = (tx * one, ty * one, a * one * 0.3, b * one * 0.3)
        let way = hypot(tx, ty)
        if way > 0.0005 {
            let ahead: [Double] = pts.map { z in
                let u: Double = z.u - (tx + a * z.x - b * z.y), v: Double = z.v - (ty + b * z.x + a * z.y)
                return (u * tx + v * ty) / way
            }.sorted()
            s.depth = (ahead[ahead.count * 9 / 10] - ahead[ahead.count / 10]) * one
        }
        return s
    }

    /// How bad every step is: 1 is where an editor would cut. Trembling, a move that isn't even, a fast one, blur.
    static func faults(_ s: [Step]) -> [Double] {
        guard s.count > 2 else { return s.map { _ in 9 } }
        let ways = (0..<4).map { w in s.map { $0.ways[w] } }
        let slow = ways.map { smooth($0, 4) }, quick = ways.map { smooth($0, 1) }
        func size(_ i: Int, _ f: (Int, Int) -> Double) -> Double { sqrt((0..<4).reduce(0.0) { $0 + f($1, i) * f($1, i) }) }
        let trembling = smooth(s.indices.map { size($0) { ways[$0][$1] - quick[$0][$1] } }, 3)
        let uneven = smooth(s.indices.map { size($0) { quick[$0][$1] - slow[$0][$1] } }, 3)
        let speed = s.indices.map { size($0) { slow[$0][$1] } }
        let best = s.map(\.sharp).sorted()[s.count * 85 / 100]
        return s.indices.map { (i: Int) -> Double in
            guard i > 0, best > 0 else { return 9 }
            let blur: Double = (1 - s[i].sharp / best) / 0.28, fast: Double = (speed[i] - 1.5) / 3
            return max(uneven[i] / 1.1, trembling[i] / 0.6, fast, blur)
        }
    }

    /// The steady stretches of a file, in order. When there is none, the border moves (hand-held footage), up to two and
    /// a half times.
    static func passes(_ s: [Step], length: Double) -> [FootageFile.Pass] {
        let bad = faults(s)
        for border in [1.0, 1.6, 2.5] {
            var out: [FootageFile.Pass] = [], i = 0
            while i < s.count {
                guard bad[i] < border else { i += 1; continue }
                var j = i
                // (a single bad step inside doesn't end it)
                while j + 1 < s.count, bad[(j + 1)...min(s.count - 1, j + 4)].contains(where: { $0 < border }) { j += 1 }
                while bad[j] >= border { j -= 1 }
                let to = j == s.count - 1 ? length : s[j].at
                if to - s[i].at >= 1.5 {
                    let q = bad[i...j].map { min(2, $0) }.reduce(0, +) / Double(j - i + 1)
                    out.append(.init(from: s[i].at, to: to, move: move(Array(s[i...j])), score: Int((100 * max(0, 1 - q / 2.5)).rounded())))
                }
                i = j + 1
            }
            if !out.isEmpty { return out }
        }
        return []
    }

    /// The part of a steady stretch to use: without its beginning and end, rather later in it, when the camera has
    /// settled and what the shot is about is in the picture. Measured on a cut an editor made by hand.
    static func best(_ p: FootageFile.Pass, _ long: Double = 4) -> FootageFile.Span {
        let l = p.to - p.from, a = p.from + min(0.5, l * 0.1), b = p.to - min(0.4, l * 0.1), n = min(long, b - a), at = a + (b - a - n) * 0.75
        return .init(from: at, to: at + n)
    }

    /// The camera's work in a word, from what it did most of the time.
    static func move(_ s: [Step]) -> FootageFile.Move {
        func mean(_ v: [Double]) -> Double { v.reduce(0, +) / Double(max(1, v.count)) }
        let x = mean(s.map(\.x)), y = mean(s.map(\.y)), zoom = mean(s.map(\.zoom)), depth = mean(s.map(\.depth))
        let (side, height, near) = (abs(x), abs(y), abs(zoom))
        guard max(side, height, near) > 0.25 else { return .still }
        if near >= max(side, height) * 0.6 { return zoom > 0 ? .forward : .back }
        // near things pass faster than far ones: the camera itself goes to the side, around what it looks at
        if side >= height { return depth > 1.2 ? .around : .pan }
        return .tilt
    }

    private static func smooth(_ v: [Double], _ width: Double) -> [Double] {
        let n = Int(width * 3) + 1, w = (-n...n).map { exp(-0.5 * pow(Double($0) / width, 2)) }
        return v.indices.map { i in
            var (sum, all) = (0.0, 0.0)
            for j in -n...n where v.indices.contains(i + j) { sum += w[j + n] * v[i + j]; all += w[j + n] }
            return sum / all
        }
    }
}
