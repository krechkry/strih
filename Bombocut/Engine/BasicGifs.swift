import CoreGraphics
import Foundation

/// Basic GIFs (iOS 1.5.2 34, Krystof 2026-12-22: "základní GIFy na rychlo"): hand-drawn looking circles and arrows,
/// drawn in code (no pictures, nothing copied). Each draws itself on in under a second, then the line "boils"
/// (a light wiggle, 8 times a second, like a hand-drawn animation). One color (the layer's, lime at first) with a
/// soft dark edge so it reads on bright and dark footage. Arrows point right: turn the layer to point elsewhere.
/// Drawn by the same moment every time (seconds since the layer starts), so preview and export match.
/// iOS 1.5.2 38 added sun rays, a frame, underlines, a strike, a highlighter swipe, marks (check, cross, !, ?,
/// sparkle, heart), a spiral, a speech bubble and speed lines. The order here is the order in the panel: what
/// you use most first.
enum BasicGif: String, CaseIterable {
    // around something
    case circle, oval, scribble, thinCircle, box, rays, squareRays
    // pointing at it
    case arrow, thinArrow, curvedArrow, handArrow, blockArrow
    // under or through words
    case underline, doubleUnderline, wavyUnderline, strike, highlighter
    // marks
    case check, cross, exclamation, question, sparkle, heart
    // the rest
    case spiral, bubble, speedLines

    /// English name (translated with `loc`).
    var name: String {
        switch self {
        case .circle: return "Circle"
        case .oval: return "Oval"
        case .scribble: return "Scribble circle"
        case .thinCircle: return "Thin circle"
        case .box: return "Frame"
        case .rays: return "Sun rays"
        case .squareRays: return "Square rays"
        case .arrow: return "Arrow"
        case .thinArrow: return "Thin arrow"
        case .curvedArrow: return "Curved arrow"
        case .handArrow: return "Hand-drawn arrow"
        case .blockArrow: return "Block arrow"
        case .underline: return "Underline"
        case .doubleUnderline: return "Double underline"
        case .wavyUnderline: return "Wavy line"
        case .strike: return "Strike"
        case .highlighter: return "Highlighter"
        case .check: return "Check mark"
        case .cross: return "Cross"
        case .exclamation: return "Exclamation mark"
        case .question: return "Question mark"
        case .sparkle: return "Sparkle"
        case .heart: return "Heart"
        case .spiral: return "Spiral"
        case .bubble: return "Speech bubble"
        case .speedLines: return "Speed lines"
        }
    }

    /// Each one wiggles its own way. The first nine kept the numbers they had in 1.5.2 34 (their place then),
    /// so a project made then looks the same; new ones go on the end.
    private static let seedOrder: [BasicGif] = [
        .circle, .oval, .scribble, .thinCircle, .arrow, .thinArrow, .curvedArrow, .handArrow, .blockArrow,
        .box, .rays, .squareRays, .underline, .doubleUnderline, .wavyUnderline, .strike, .highlighter,
        .check, .cross, .exclamation, .question, .sparkle, .heart, .spiral, .bubble, .speedLines,
    ]

    /// Its wiggle number (see seedOrder).
    var seed: Int { Self.seedOrder.firstIndex(of: self) ?? 0 }

    /// How long drawing it on takes (seconds).
    var drawOn: Double {
        switch self {
        case .scribble, .bubble, .sparkle: return 0.6
        case .rays, .squareRays: return 0.55
        case .spiral: return 0.7
        case .blockArrow: return 0.3
        case .underline, .strike, .highlighter, .speedLines, .check: return 0.35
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
        case .box, .rays, .squareRays: return 0.04
        case .underline, .strike: return 0.045
        case .doubleUnderline, .speedLines: return 0.036
        case .wavyUnderline: return 0.04
        case .highlighter: return 0.17
        case .check, .exclamation: return 0.055
        case .cross, .question: return 0.05
        case .sparkle, .bubble: return 0.035
        case .heart: return 0.042
        case .spiral: return 0.03
        }
    }

    /// How far the line wiggles, a share of the side.
    private var wiggle: CGFloat {
        switch self {
        case .scribble, .handArrow: return 0.011
        case .blockArrow, .highlighter: return 0.005
        case .spiral: return 0.006
        default: return 0.007
        }
    }

    // MARK: Drawing

    /// Draws it in a `side` square (y down, like Stickers.swift) at moment `t`.
    func draw(in ctx: CGContext, side: CGFloat, t: Double, ink: CGColor) {
        let progress = min(1, max(0, t / drawOn))
        let p = 1 - pow(1 - progress, 2.2)   // fast start, soft landing, like a hand
        let boil = Int(floor(max(0, t) * 8))
        let warp = Warp(seed: boil &* 31 &+ seed, amount: wiggle)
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
        } else if self == .highlighter {
            // a see-through marker swipe: no dark edge (it would darken the picture), the words show through
            let lines = Self.cut(strokes.map { $0.map(warp.apply) }, at: p)
            guard let line = lines.first, line.count > 1 else { ctx.restoreGState(); return }
            let path = CGMutablePath()
            path.addLines(between: line)
            ctx.addPath(path)
            ctx.setStrokeColor(ink.copy(alpha: 0.5) ?? ink)
            ctx.setLineWidth(width)
            ctx.strokePath()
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
        default: return newStrokes
        }
    }

    /// The shapes added in iOS 1.5.2 38, in a 1 x 1 square.
    private var newStrokes: [[CGPoint]] {
        switch self {
        case .box: return [Self.frame()]
        case .rays: return Self.sunRays(count: 12, seed: 21)
        case .squareRays: return Self.squareRays(seed: 22)
        case .underline:
            return [Self.wave(CGPoint(x: 0.08, y: 0.54), CGPoint(x: 0.92, y: 0.49), amp: 0.012, waves: 1.6, phase: 0.4)]
        case .doubleUnderline:
            // like the sketch: the upper one shorter and starting later, both a bit uneven
            let upper = Self.wave(CGPoint(x: 0.2, y: 0.45), CGPoint(x: 0.86, y: 0.41), amp: 0.008, waves: 1.2, phase: 1)
            let lower = Self.wave(CGPoint(x: 0.1, y: 0.57), CGPoint(x: 0.91, y: 0.52), amp: 0.01, waves: 1.4, phase: 2.5)
            return [upper, lower]
        case .wavyUnderline:
            return [Self.wave(CGPoint(x: 0.07, y: 0.51), CGPoint(x: 0.93, y: 0.48), amp: 0.05, waves: 4, phase: 0, n: 96)]
        case .strike:
            return [Self.wave(CGPoint(x: 0.08, y: 0.6), CGPoint(x: 0.92, y: 0.4), amp: 0.01, waves: 1, phase: 0.3)]
        case .highlighter:
            return [Self.wave(CGPoint(x: 0.14, y: 0.54), CGPoint(x: 0.86, y: 0.47), amp: 0.014, waves: 0.8, phase: 0.6)]
        case .check:
            let short = Self.through([CGPoint(x: 0.17, y: 0.5), CGPoint(x: 0.4, y: 0.75)], steps: 16)
            let long = Self.curve(CGPoint(x: 0.4, y: 0.75), CGPoint(x: 0.54, y: 0.44), CGPoint(x: 0.86, y: 0.2))
            return [Self.join([short, long])]
        case .cross:
            let one = Self.curve(CGPoint(x: 0.22, y: 0.2), CGPoint(x: 0.53, y: 0.47), CGPoint(x: 0.8, y: 0.8))
            let two = Self.curve(CGPoint(x: 0.8, y: 0.22), CGPoint(x: 0.5, y: 0.53), CGPoint(x: 0.2, y: 0.78))
            return [one, two]
        case .exclamation:
            let line = Self.curve(CGPoint(x: 0.52, y: 0.12), CGPoint(x: 0.49, y: 0.4), CGPoint(x: 0.48, y: 0.64))
            return [line, Self.dot(CGPoint(x: 0.475, y: 0.83))]
        case .question:
            let pi: CGFloat = CGFloat.pi
            let hook = Self.arc(CGPoint(x: 0.5, y: 0.33), r: 0.17, from: 0.92 * pi, to: 2.45 * pi)
            let start: CGPoint = hook.last ?? CGPoint(x: 0.53, y: 0.5)
            let stem = Self.curve(start, CGPoint(x: 0.49, y: 0.56), CGPoint(x: 0.49, y: 0.66))
            return [Self.join([hook, stem]), Self.dot(CGPoint(x: 0.49, y: 0.83))]
        case .sparkle:
            return [Self.star(CGPoint(x: 0.44, y: 0.56), r: 0.34), Self.star(CGPoint(x: 0.81, y: 0.19), r: 0.12)]
        case .heart: return [Self.heart()]
        case .spiral: return [Self.spiral()]
        case .bubble: return [Self.bubble()]
        case .speedLines:
            // drawn from the right, like they trail behind something going right
            let a = Self.wave(CGPoint(x: 0.82, y: 0.35), CGPoint(x: 0.38, y: 0.36), amp: 0.004, waves: 1, phase: 0)
            let b = Self.wave(CGPoint(x: 0.9, y: 0.5), CGPoint(x: 0.16, y: 0.5), amp: 0.005, waves: 1, phase: 1)
            let c = Self.wave(CGPoint(x: 0.8, y: 0.65), CGPoint(x: 0.45, y: 0.64), amp: 0.004, waves: 1, phase: 2)
            return [a, b, c]
        default: return []
        }
    }

    /// Lines one after another as one line (each next one starts where the last ended).
    private static func join(_ parts: [[CGPoint]]) -> [CGPoint] {
        var out: [CGPoint] = []
        for part in parts {
            if out.isEmpty { out = part } else { out.append(contentsOf: part.dropFirst()) }
        }
        return out
    }

    /// Straight stretches through the points, each in `steps` steps, so the boil bends them smoothly.
    private static func through(_ pts: [CGPoint], steps: Int) -> [CGPoint] {
        guard let first = pts.first else { return [] }
        var out: [CGPoint] = [first]
        for (a, b) in zip(pts, pts.dropFirst()) {
            for i in 1...steps {
                let s: CGFloat = CGFloat(i) / CGFloat(steps)
                let x: CGFloat = a.x + (b.x - a.x) * s
                let y: CGFloat = a.y + (b.y - a.y) * s
                out.append(CGPoint(x: x, y: y))
            }
        }
        return out
    }

    /// A line from `a` to `b` that waves across itself (`amp` high, `waves` times).
    private static func wave(_ a: CGPoint, _ b: CGPoint, amp: CGFloat, waves: CGFloat, phase: CGFloat,
                             n: Int = 48) -> [CGPoint] {
        let dx: CGFloat = b.x - a.x
        let dy: CGFloat = b.y - a.y
        let len: CGFloat = max(0.0001, hypot(dx, dy))
        let nx: CGFloat = -dy / len
        let ny: CGFloat = dx / len
        return (0...n).map { i in
            let s: CGFloat = CGFloat(i) / CGFloat(n)
            let w: CGFloat = amp * sin(s * waves * 2 * CGFloat.pi + phase)
            let x: CGFloat = a.x + dx * s + nx * w
            let y: CGFloat = a.y + dy * s + ny * w
            return CGPoint(x: x, y: y)
        }
    }

    /// Part of a circle, from angle `a0` to `a1` (y down: growing angles go clockwise).
    private static func arc(_ c: CGPoint, r: CGFloat, from a0: CGFloat, to a1: CGFloat, n: Int = 40) -> [CGPoint] {
        (0...n).map { i in
            let s: CGFloat = CGFloat(i) / CGFloat(n)
            let a: CGFloat = a0 + (a1 - a0) * s
            let x: CGFloat = c.x + r * cos(a)
            let y: CGFloat = c.y + r * sin(a)
            return CGPoint(x: x, y: y)
        }
    }

    /// The dot of ! and ?: a tiny loop, the thick line fills it.
    private static func dot(_ c: CGPoint) -> [CGPoint] {
        arc(c, r: 0.02, from: 0, to: 2.3 * CGFloat.pi, n: 20)
    }

    /// A loose hand-drawn rectangle: slightly bowed sides, going a bit past where it started.
    private static func frame() -> [CGPoint] {
        let top = curve(CGPoint(x: 0.17, y: 0.27), CGPoint(x: 0.5, y: 0.235), CGPoint(x: 0.86, y: 0.25))
        let right = curve(CGPoint(x: 0.86, y: 0.25), CGPoint(x: 0.89, y: 0.5), CGPoint(x: 0.875, y: 0.745))
        let bottom = curve(CGPoint(x: 0.875, y: 0.745), CGPoint(x: 0.5, y: 0.77), CGPoint(x: 0.13, y: 0.755))
        let left = curve(CGPoint(x: 0.13, y: 0.755), CGPoint(x: 0.12, y: 0.5), CGPoint(x: 0.145, y: 0.23))
        let over = curve(CGPoint(x: 0.145, y: 0.23), CGPoint(x: 0.22, y: 0.215), CGPoint(x: 0.34, y: 0.21))
        return join([top, right, bottom, left, over])
    }

    /// Short strokes on a ring around an empty middle (like a sun), each a bit off in length and angle.
    private static func sunRays(count: Int, seed: Int) -> [[CGPoint]] {
        var out: [[CGPoint]] = []
        for i in 0..<count {
            let step: CGFloat = 2 * CGFloat.pi / CGFloat(count)
            let base: CGFloat = -CGFloat.pi / 2 + CGFloat(i) * step
            let a: CGFloat = base + (BasicNoise.unit(seed, i) - 0.5) * 0.22
            let tilt: CGFloat = (BasicNoise.unit(seed, i + 40) - 0.5) * 0.4
            let r0: CGFloat = 0.25 + 0.04 * BasicNoise.unit(seed, i + 80)
            let len: CGFloat = 0.09 + 0.07 * BasicNoise.unit(seed, i + 120)
            let from = CGPoint(x: 0.5 + r0 * cos(a), y: 0.5 + r0 * sin(a))
            let b: CGFloat = a + tilt
            let to = CGPoint(x: from.x + len * cos(b), y: from.y + len * sin(b))
            out.append(through([from, to], steps: 6))
        }
        return out
    }

    /// Short strokes around an empty square: three on each side, one out of each corner.
    private static func squareRays(seed: Int) -> [[CGPoint]] {
        let pi: CGFloat = CGFloat.pi
        let d: CGFloat = 0.25
        let k: CGFloat = 0.14
        let c: CGFloat = 0.25
        var spots: [(CGPoint, CGFloat, Bool)] = []
        spots.append((CGPoint(x: -c, y: -c), -0.75 * pi, true))
        for x in [-k, 0, k] { spots.append((CGPoint(x: x, y: -d), -0.5 * pi, false)) }
        spots.append((CGPoint(x: c, y: -c), -0.25 * pi, true))
        for y in [-k, 0, k] { spots.append((CGPoint(x: d, y: y), 0, false)) }
        spots.append((CGPoint(x: c, y: c), 0.25 * pi, true))
        for x in [k, 0, -k] { spots.append((CGPoint(x: x, y: d), 0.5 * pi, false)) }
        spots.append((CGPoint(x: -c, y: c), 0.75 * pi, true))
        for y in [k, 0, -k] { spots.append((CGPoint(x: -d, y: y), pi, false)) }
        var out: [[CGPoint]] = []
        for (i, spot) in spots.enumerated() {
            let along: CGFloat = (BasicNoise.unit(seed, i) - 0.5) * 0.03
            let a: CGFloat = spot.1 + (BasicNoise.unit(seed, i + 40) - 0.5) * 0.16
            let extra: CGFloat = spot.2 ? 0.01 : 0
            let len: CGFloat = 0.08 + extra + 0.05 * BasicNoise.unit(seed, i + 80)
            let sx: CGFloat = -sin(spot.1) * along
            let sy: CGFloat = cos(spot.1) * along
            let from = CGPoint(x: 0.5 + spot.0.x + sx, y: 0.5 + spot.0.y + sy)
            let to = CGPoint(x: from.x + len * cos(a), y: from.y + len * sin(a))
            out.append(through([from, to], steps: 6))
        }
        return out
    }

    /// A four point sparkle: tips up, right, down, left, curved in between.
    private static func star(_ c: CGPoint, r: CGFloat) -> [CGPoint] {
        let side: CGFloat = r * 0.82
        let tips: [CGPoint] = [
            CGPoint(x: c.x, y: c.y - r), CGPoint(x: c.x + side, y: c.y), CGPoint(x: c.x, y: c.y + r),
            CGPoint(x: c.x - side, y: c.y), CGPoint(x: c.x + 0.01, y: c.y - r + 0.01),
        ]
        var parts: [[CGPoint]] = []
        for i in 0..<4 {
            let a = tips[i], b = tips[i + 1]
            let mx: CGFloat = (a.x + b.x) / 2
            let my: CGFloat = (a.y + b.y) / 2
            let ctrl = CGPoint(x: c.x + (mx - c.x) * 0.15, y: c.y + (my - c.y) * 0.15)
            parts.append(curve(a, ctrl, b))
        }
        return join(parts)
    }

    /// A heart outline, started in the dip on top, going a little past it.
    private static func heart() -> [CGPoint] {
        let n = 96
        return (0...n).map { i in
            let s: CGFloat = CGFloat(i) / CGFloat(n)
            let t: CGFloat = s * 2.07 * CGFloat.pi
            let st: CGFloat = sin(t)
            let x: CGFloat = 16 * st * st * st
            let y1: CGFloat = 13 * cos(t) - 5 * cos(2 * t)
            let y2: CGFloat = 2 * cos(3 * t) + cos(4 * t)
            let y: CGFloat = y1 - y2
            let k: CGFloat = 0.024 * (1 + 0.025 * sin(3 * t + 1) - 0.04 * s)
            return CGPoint(x: 0.5 + k * x, y: 0.47 - k * y)
        }
    }

    /// From the middle out, two and a half turns.
    private static func spiral() -> [CGPoint] {
        let n = 160
        return (0...n).map { i in
            let s: CGFloat = CGFloat(i) / CGFloat(n)
            let a: CGFloat = -CGFloat.pi / 2 + s * 2.6 * 2 * CGFloat.pi
            let r: CGFloat = 0.025 + 0.36 * s
            let x: CGFloat = 0.5 + r * cos(a)
            let y: CGFloat = 0.5 + 0.94 * r * sin(a)
            return CGPoint(x: x, y: y)
        }
    }

    /// A loose speech bubble in one line: the oval, then the tail down to the left and back.
    private static func bubble() -> [CGPoint] {
        let pi: CGFloat = CGFloat.pi
        let a0: CGFloat = 0.62 * pi
        let a1: CGFloat = 2.42 * pi
        let n = 84
        let oval: [CGPoint] = (0...n).map { i in
            let s: CGFloat = CGFloat(i) / CGFloat(n)
            let a: CGFloat = a0 + (a1 - a0) * s
            let k: CGFloat = 1 + 0.025 * sin(3 * a + 0.7)
            let x: CGFloat = 0.5 + 0.39 * k * cos(a)
            let y: CGFloat = 0.42 + 0.28 * k * sin(a)
            return CGPoint(x: x, y: y)
        }
        guard let first = oval.first, let last = oval.last else { return oval }
        let tip = CGPoint(x: 0.25, y: 0.9)
        let down = curve(last, CGPoint(x: 0.45, y: 0.8), tip)
        let up = curve(tip, CGPoint(x: 0.34, y: 0.76), CGPoint(x: first.x - 0.01, y: first.y + 0.012))
        return join([oval, down, up])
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
