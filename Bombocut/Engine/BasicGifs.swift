import CoreGraphics
import Foundation

/// Basic GIFs (iOS 1.5.2 34, Krystof 2026-12-22: "základní GIFy na rychlo"): hand-drawn looking circles and arrows,
/// drawn in code (no pictures, nothing copied). Each draws itself on in under half a second, then the line "boils"
/// (a light wiggle, 8 times a second, like a hand-drawn animation). One color (the layer's, lime at first) with a
/// soft dark edge so it reads on bright and dark footage. Arrows point right: turn the layer to point elsewhere.
/// Drawn by the same moment every time (seconds since the layer starts), so preview and export match.
enum BasicGif: String, CaseIterable {
    case circle, oval, scribble, thinCircle
    case arrow, thinArrow, curvedArrow, handArrow, blockArrow

    /// English name (translated with `loc`).
    var name: String {
        switch self {
        case .circle: return "Circle"
        case .oval: return "Oval"
        case .scribble: return "Scribble circle"
        case .thinCircle: return "Thin circle"
        case .arrow: return "Arrow"
        case .thinArrow: return "Thin arrow"
        case .curvedArrow: return "Curved arrow"
        case .handArrow: return "Hand-drawn arrow"
        case .blockArrow: return "Block arrow"
        }
    }

    /// How long drawing it on takes (seconds).
    var drawOn: Double {
        switch self {
        case .scribble: return 0.6
        case .blockArrow: return 0.3
        default: return 0.45
        }
    }

    /// A moment where it is fully drawn (thumbnails, Reduce Motion).
    static let still = 1.0

    /// Line width, a share of the side.
    private var width: CGFloat {
        switch self {
        case .circle, .oval: return 0.045
        case .scribble: return 0.032
        case .thinCircle, .thinArrow: return 0.022
        case .arrow: return 0.06
        case .curvedArrow: return 0.045
        case .handArrow: return 0.04
        case .blockArrow: return 0.03
        }
    }

    /// How far the line wiggles, a share of the side.
    private var wiggle: CGFloat {
        switch self {
        case .scribble, .handArrow: return 0.011
        case .blockArrow: return 0.005
        default: return 0.007
        }
    }

    // MARK: Drawing

    /// Draws it in a `side` square (y down, like Stickers.swift) at moment `t`.
    func draw(in ctx: CGContext, side: CGFloat, t: Double, ink: CGColor) {
        let progress = min(1, max(0, t / drawOn))
        let p = 1 - pow(1 - progress, 2.2)   // fast start, soft landing, like a hand
        let boil = Int(floor(max(0, t) * 8))
        let warp = Warp(seed: boil &* 31 &+ (BasicGif.allCases.firstIndex(of: self) ?? 0), amount: wiggle)
        let edge = CGColor(gray: 0, alpha: 0.42)

        ctx.saveGState()
        ctx.scaleBy(x: side, y: side)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        if self == .blockArrow {
            guard p > 0 else { ctx.restoreGState(); return }
            let shape = CGMutablePath()
            shape.addLines(between: Self.blockArrowOutline.map(warp.apply))
            shape.closeSubpath()
            // grows out from its tail
            ctx.clip(to: CGRect(x: 0, y: 0, width: 0.08 + 0.9 * p, height: 1))
            ctx.addPath(shape)
            ctx.setStrokeColor(edge)
            ctx.setLineWidth(width)
            ctx.strokePath()
            ctx.addPath(shape)
            ctx.setFillColor(ink)
            ctx.fillPath()
        } else {
            let lines = Self.cut(strokes.map { $0.map(warp.apply) }, at: p)
            guard !lines.isEmpty else { ctx.restoreGState(); return }
            let path = CGMutablePath()
            for l in lines where l.count > 1 { path.addLines(between: l) }
            // the dark edge under the line, then the line
            ctx.addPath(path)
            ctx.setStrokeColor(edge)
            ctx.setLineWidth(width + 0.018)
            ctx.strokePath()
            ctx.addPath(path)
            ctx.setStrokeColor(ink)
            ctx.setLineWidth(width)
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    /// The lines in the order they are drawn, in a 1 x 1 square.
    private var strokes: [[CGPoint]] {
        switch self {
        case .circle: return [Self.loop(rx: 0.36, ry: 0.36, turns: 1.08, start: -1.9, lumpy: 0.025, inward: 0.035, seed: 1)]
        case .oval: return [Self.loop(rx: 0.39, ry: 0.24, turns: 1.08, start: -2.2, lumpy: 0.02, inward: 0.03, seed: 2)]
        case .thinCircle: return [Self.loop(rx: 0.38, ry: 0.37, turns: 1.05, start: -1.7, lumpy: 0.012, inward: 0.02, seed: 3)]
        case .scribble: return [Self.loop(rx: 0.37, ry: 0.33, turns: 2.25, start: -2.0, lumpy: 0.05, inward: 0.07, seed: 4)]
        case .arrow:
            return Self.straightArrow(from: CGPoint(x: 0.14, y: 0.5), to: CGPoint(x: 0.82, y: 0.5), head: 0.2, spread: 0.62, bend: 0.01)
        case .thinArrow:
            return Self.straightArrow(from: CGPoint(x: 0.12, y: 0.5), to: CGPoint(x: 0.86, y: 0.5), head: 0.13, spread: 0.5, bend: 0)
        case .curvedArrow:
            let shaft = Self.curve(CGPoint(x: 0.14, y: 0.74), CGPoint(x: 0.3, y: 0.2), CGPoint(x: 0.8, y: 0.46))
            return [shaft] + Self.head(shaft, length: 0.17, spread: 0.6, open: false)
        case .handArrow:
            // a wavy shaft, then the head in one go (left barb, tip, right barb), a bit lopsided
            var shaft: [CGPoint] = []
            for i in 0...40 {
                let s = CGFloat(i) / 40
                let wave: CGFloat = 0.035 * sin(s * CGFloat.pi * 2.2)
                let x: CGFloat = 0.12 + 0.72 * s
                let y: CGFloat = 0.6 - 0.16 * s + wave
                shaft.append(CGPoint(x: x, y: y))
            }
            return [shaft] + Self.head(shaft, length: 0.19, spread: 0.7, open: true)
        case .blockArrow: return []
        }
    }

    /// A hand-drawn loop around the middle: a bit lumpy, going past where it started and ending a little inside.
    private static func loop(rx: CGFloat, ry: CGFloat, turns: CGFloat, start: CGFloat, lumpy: CGFloat,
                             inward: CGFloat, seed: Int) -> [CGPoint] {
        let n = Int(72 * turns)
        let a1: CGFloat = BasicNoise.unit(seed, 1) * 6.28
        let a2: CGFloat = BasicNoise.unit(seed, 2) * 6.28
        let a3: CGFloat = BasicNoise.unit(seed, 3) * 6.28
        return (0...n).map { i in
            // (split into small steps: long sums of CGFloat take the compiler too long on CI)
            let s: CGFloat = CGFloat(i) / CGFloat(n)
            let a: CGFloat = start + s * turns * 2 * CGFloat.pi
            let h2: CGFloat = sin(2 * a + a1)
            let h3: CGFloat = 0.6 * sin(3 * a + a2)
            let h5: CGFloat = 0.4 * sin(5 * a + a3)
            let k: CGFloat = 1 + lumpy * (h2 + h3 + h5) - inward * s
            // the loops of a scribble drift a little, so they don't sit on each other
            let dx: CGFloat = 0.02 * sin(s * CGFloat.pi * turns)
            let dy: CGFloat = 0.015 * s
            let x: CGFloat = 0.5 + dx + rx * k * cos(a)
            let y: CGFloat = 0.5 + dy + ry * k * sin(a)
            return CGPoint(x: x, y: y)
        }
    }

    private static func straightArrow(from a: CGPoint, to b: CGPoint, head: CGFloat, spread: CGFloat,
                                      bend: CGFloat) -> [[CGPoint]] {
        let shaft = curve(a, CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 - bend), b)
        return [shaft] + Self.head(shaft, length: head, spread: spread, open: false)
    }

    /// A quadratic curve as 40 points.
    private static func curve(_ a: CGPoint, _ c: CGPoint, _ b: CGPoint) -> [CGPoint] {
        (0...40).map { i in
            let s: CGFloat = CGFloat(i) / 40
            let u: CGFloat = 1 - s
            let wa: CGFloat = u * u, wc: CGFloat = 2 * u * s, wb: CGFloat = s * s
            let x: CGFloat = wa * a.x + wc * c.x + wb * b.x
            let y: CGFloat = wa * a.y + wc * c.y + wb * b.y
            return CGPoint(x: x, y: y)
        }
    }

    /// The arrow's head at the shaft's end, along its last stretch. Two barbs from the tip, or (`open`) one line
    /// over the tip.
    private static func head(_ shaft: [CGPoint], length: CGFloat, spread: CGFloat, open: Bool) -> [[CGPoint]] {
        guard let tip = shaft.last, shaft.count > 4 else { return [] }
        let back = shaft[shaft.count - 5]
        let dir = atan2(tip.y - back.y, tip.x - back.x)
        func barb(_ side: CGFloat, _ k: CGFloat) -> CGPoint {
            let a: CGFloat = dir + CGFloat.pi + side * spread
            let r: CGFloat = length * k
            return CGPoint(x: tip.x + r * cos(a), y: tip.y + r * sin(a))
        }
        if open { return [[barb(-1, 1.08), tip, barb(1, 0.9)]] }
        return [[tip, barb(-1, 1)], [tip, barb(1, 1)]]
    }

    /// The block arrow's outline (filled).
    private static let blockArrowOutline: [CGPoint] = [
        CGPoint(x: 0.12, y: 0.42), CGPoint(x: 0.55, y: 0.41), CGPoint(x: 0.54, y: 0.28), CGPoint(x: 0.87, y: 0.5),
        CGPoint(x: 0.54, y: 0.72), CGPoint(x: 0.55, y: 0.59), CGPoint(x: 0.12, y: 0.58),
    ]

    /// The lines drawn up to `p` (0 ... 1) of their whole length, in order.
    static func cut(_ lines: [[CGPoint]], at p: Double) -> [[CGPoint]] {
        func len(_ l: [CGPoint]) -> CGFloat {
            var sum: CGFloat = 0
            for (a, b) in zip(l, l.dropFirst()) { sum += hypot(b.x - a.x, b.y - a.y) }
            return sum
        }
        var total: CGFloat = 0
        for l in lines { total += len(l) }
        guard p > 0, total > 0 else { return [] }
        if p >= 1 { return lines }
        var left = total * CGFloat(p)
        var out: [[CGPoint]] = []
        for l in lines {
            guard left > 0, let first = l.first else { break }
            var part = [first]
            for (a, b) in zip(l, l.dropFirst()) {
                let d = hypot(b.x - a.x, b.y - a.y)
                if d <= left {
                    part.append(b)
                    left -= d
                } else {
                    let k = d > 0 ? left / d : 0
                    part.append(CGPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k))
                    left = 0
                    break
                }
            }
            out.append(part)
        }
        return out
    }
}

/// The boil: a smooth, gentle bend of the whole drawing, new 8 times a second (so the line looks redrawn by hand,
/// without getting jagged).
private struct Warp {
    let p: (CGFloat, CGFloat, CGFloat, CGFloat)
    let amount: CGFloat
    let turn: CGFloat

    init(seed: Int, amount: CGFloat) {
        let p0: CGFloat = BasicNoise.unit(seed, 11) * 6.28
        let p1: CGFloat = BasicNoise.unit(seed, 12) * 6.28
        let p2: CGFloat = BasicNoise.unit(seed, 13) * 6.28
        let p3: CGFloat = BasicNoise.unit(seed, 14) * 6.28
        p = (p0, p1, p2, p3)
        self.amount = amount
        turn = (BasicNoise.unit(seed, 15) - 0.5) * 0.02   // about half a degree either way
    }

    func apply(_ q: CGPoint) -> CGPoint {
        let x: CGFloat = q.x - 0.5, y: CGFloat = q.y - 0.5
        let c: CGFloat = cos(turn), s: CGFloat = sin(turn)
        let rx: CGFloat = x * c - y * s
        let ry: CGFloat = x * s + y * c
        let wx: CGFloat = sin(q.y * 8.2 + p.0) + 0.5 * sin(q.x * 5.1 + p.1)
        let wy: CGFloat = sin(q.x * 7.7 + p.2) + 0.5 * sin(q.y * 4.3 + p.3)
        return CGPoint(x: 0.5 + rx + amount * wx, y: 0.5 + ry + amount * wy)
    }
}

/// The same "random" number for the same inputs, 0 ..< 1.
private enum BasicNoise {
    static func unit(_ a: Int, _ b: Int) -> CGFloat {
        var z = UInt64(bitPattern: Int64(a &* 73_856_093 ^ b &* 19_349_663)) &+ 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return CGFloat(z >> 11) / CGFloat(1 << 53)
    }
}
