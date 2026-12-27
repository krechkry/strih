import Foundation

// Shrink / grow of a drawn mask (iOS 1.6 13, Krystof 2026-12-27: "the easing goes from the middle of the edge, but when
// I have an object picked exactly I want to push it out"). The edge moves by the same distance all along its line: every
// pixel closer to the kept part than the distance is kept, too, so corners round off on the way out, a hole gets smaller
// and shapes that touch stay one. The way in is the same thing done to what is left out.
//
// It works on the drawn picture of the mask, not on its lines, so it never minds how the shapes cross. Pure math without
// system libraries, so Android and Mac count the same.

extension CropRect {
    /// Shrink / grow, -1...1. 0: the edge is where it was drawn.
    var growth: Double {
        get { min(max(grow ?? 0, -1), 1) }
        set { grow = newValue == 0 ? nil : newValue }
    }

    /// Its mask looks different from what older versions would show: they don't know Shrink / grow.
    var needsGrow: Bool { kind != .rect && !keepsAll && growth != 0 }
}

extension CropEllipse {
    /// The ellipse with its edge moved, on a picture `w` x `h` pixels: its radii in pixels and how much of them the soft
    /// edge takes (0...1). nil: nothing is left of it. It stays an ellipse, moved by the distance at its four tips.
    ///
    /// Its soft edge runs from the line inside. Pushed all the way out it is past the line, whatever the ellipse's size.
    func grown(_ g: Double, feather: Double, _ w: Double, _ h: Double) -> (rx: Double, ry: Double, band: Double)? {
        let band = max(0.006, min(feather, 1) * 0.7)
        let x = max(0.001, rx) * w, y = max(0.001, ry) * h
        guard g != 0 else { return (x, y, band) }
        let step = MaskGrow.reach * min(w, h)
        let s = min(x, y), l = max(x, y)
        guard g > 0 else {
            let d = -g * step
            return s - d > 0.5 ? (x - d, y - d, band) : nil
        }
        // the way out that leaves even the long tip whole up to its line
        let p = s * (1 - band)
        let past = (-p + (p * p + 4 * band * s * l).squareRoot()) / 2
        let d = g * max(step, past)
        return (x + d, y + d, band * s / (s + d))
    }
}

enum MaskGrow {
    /// The farthest the edge moves, a part of the picture's short side. The softest edge of a curve (a blur of 5 %) is then
    /// all outside the line: what was drawn stays whole.
    static let reach = 0.18

    /// Moves the edge of `mask` (0...255, `w` x `h`, white is kept) by `d` pixels: out when positive, in when negative.
    /// The picture's own edge isn't an edge of the mask: something cut off by the frame stays cut off there.
    static func move(_ mask: inout [UInt8], _ w: Int, _ h: Int, by d: Double) {
        guard abs(d) > 0.001, w > 2, h > 2, mask.count == w * h else { return }
        if d > 0 { spread(&mask, w, h, d, skip: 0); return }
        for i in mask.indices { mask[i] = 255 - mask[i] }
        // (a hair of nothing between the line and the picture's edge isn't a gap)
        spread(&mask, w, h, -d, skip: 2)
        for i in mask.indices { mask[i] = 255 - mask[i] }
    }

    /// What is white grows by `d` pixels. White closer than `skip` pixels to the picture's edge doesn't.
    private static func spread(_ mask: inout [UInt8], _ w: Int, _ h: Int, _ d: Double, skip: Int) {
        let none = Int32(1 << 20)
        let reach = Int32(d.rounded(.up)) + 2
        let was = mask
        // the nearest white pixel up or down the column: its row
        var row = [Int32](repeating: -none, count: w * h)
        was.withUnsafeBufferPointer { m in
            row.withUnsafeMutableBufferPointer { r in
                for y in 0..<h {
                    let inside = y >= skip && y < h - skip
                    for x in 0..<w {
                        let i = y * w + x
                        if inside && m[i] >= 128 && x >= skip && x < w - skip { r[i] = Int32(y) } else if y > 0 { r[i] = r[i - w] }
                    }
                }
                for y in stride(from: h - 2, through: 0, by: -1) {
                    for x in 0..<w {
                        let i = y * w + x
                        let below = r[i + w]
                        if abs(below - Int32(y)) < abs(Int32(y) - r[i]) { r[i] = below }
                    }
                }
            }
        }
        // along each row the nearest of those (the lower envelope of their parabolas), the rows side by side
        was.withUnsafeBufferPointer { m in
            row.withUnsafeBufferPointer { r in
                mask.withUnsafeMutableBufferPointer { out in
                    let job = Rows(m: m, row: r, out: out, w: w, h: h, d: d, reach: reach)
                    DispatchQueue.concurrentPerform(iterations: (h + 31) / 32) { n in
                        job.run(n * 32..<min(h, n * 32 + 32))
                    }
                }
            }
        }
    }

    /// Each row is written by one thread only.
    private struct Rows: @unchecked Sendable {
        let m: UnsafeBufferPointer<UInt8>
        let row: UnsafeBufferPointer<Int32>
        let out: UnsafeMutableBufferPointer<UInt8>
        let w: Int, h: Int
        let d: Double
        let reach: Int32

        func run(_ rows: Range<Int>) {
            var site = [Int32](repeating: 0, count: w)      // columns of the envelope
            var from = [Int32](repeating: 0, count: w)      // where each of them starts to be the nearest
            for y in rows {
                let base = y * w
                func high(_ x: Int32) -> Int32 { let v = row[base + Int(x)] - Int32(y); return v * v }
                var n = 0
                for x in 0..<Int32(w) where abs(row[base + Int(x)] - Int32(y)) <= reach {
                    let gx = high(x)
                    var start: Int32 = 0
                    while n > 0 {
                        let s = site[n - 1]
                        // the first column where x is nearer than s
                        let num = x * x + gx - s * s - high(s), den = 2 * (x - s)
                        start = num < 0 ? 0 : num / den + 1
                        if start <= from[n - 1] { n -= 1; start = 0 } else { break }
                    }
                    if start < Int32(w) { site[n] = x; from[n] = n == 0 ? 0 : start; n += 1 }
                }
                guard n > 0 else { continue }
                var k = 0
                let near = max(0, d - 2), far = d + 2
                for x in 0..<w {
                    while k + 1 < n && from[k + 1] <= Int32(x) { k += 1 }
                    let i = base + x
                    if m[i] == 255 { continue }
                    let s = site[k], dx = Int32(x) - s
                    let far2 = Double(dx * dx + high(s))
                    if far2 < near * near { out[i] = 255; continue }
                    if far2 > far * far { continue }
                    let v = edge(x, y, Int(s), Int(row[base + Int(s)]))
                    if v > out[i] { out[i] = v }
                }
            }
        }

        /// A pixel the new edge may run through: how much of it is inside. (sx, sy): the white pixel nearest to it.
        private func edge(_ x: Int, _ y: Int, _ sx: Int, _ sy: Int) -> UInt8 {
            let own = Double(m[y * w + x]) / 255
            if own > 0.5 { return UInt8(min(1, own + d) * 255 + 0.5) }
            var best = Double.infinity
            var bx = sx, by = sy
            // the nearest white pixel tends to a step of a slanted line, so from there along the line while it gets nearer
            for _ in 0..<32 {
                let (cx, cy) = (bx, by)
                for qy in max(0, cy - 1)...min(h - 1, cy + 1) {
                    for qx in max(0, cx - 1)...min(w - 1, cx + 1) where m[qy * w + qx] > 0 && m[qy * w + qx] < 255 {
                        let v = off(x, y, qx, qy)
                        if v < best { (best, bx, by) = (v, qx, qy) }
                    }
                }
                if bx == cx && by == cy { break }
            }
            // (the line runs exactly between two pixels)
            if best == .infinity { best = off(x, y, sx, sy) }
            // (at a sharp tip: that white pixel is inside, whatever the line there looks like)
            let ax = Double(x - sx), ay = Double(y - sy)
            best = min(best, ax * ax + ay * ay)
            let v = min(max(d - best.squareRoot() + 0.5, 0), 1)
            return UInt8(max(own, v) * 255 + 0.5)
        }

        /// From the middle of pixel (x, y) to where the line runs through pixel (qx, qy), squared: from that one's middle
        /// toward its dark side.
        private func off(_ x: Int, _ y: Int, _ qx: Int, _ qy: Int) -> Double {
            func at(_ a: Int, _ b: Int) -> Double { Double(m[min(max(b, 0), h - 1) * w + min(max(a, 0), w - 1)]) }
            let left = at(qx - 1, qy - 1) + 2 * at(qx - 1, qy) + at(qx - 1, qy + 1)
            let right = at(qx + 1, qy - 1) + 2 * at(qx + 1, qy) + at(qx + 1, qy + 1)
            let up = at(qx - 1, qy - 1) + 2 * at(qx, qy - 1) + at(qx + 1, qy - 1)
            let down = at(qx - 1, qy + 1) + 2 * at(qx, qy + 1) + at(qx + 1, qy + 1)
            let gx = left - right, gy = up - down
            let long = (gx * gx + gy * gy).squareRoot()
            var ex = Double(qx), ey = Double(qy)
            if long > 0 {
                let nx = gx / long, ny = gy / long
                let t = MaskGrow.depth(at(qx, qy) / 255, abs(nx), abs(ny))
                ex += nx * t
                ey += ny * t
            }
            let ax = Double(x) - ex, ay = Double(y) - ey
            return ax * ax + ay * ay
        }
    }

    /// How far from a pixel's middle a straight line runs that leaves `a` (0...1) of the pixel white; `nx`, `ny`: its
    /// direction (both positive). Positive: the middle is on the white side.
    static func depth(_ a: Double, _ nx: Double, _ ny: Double) -> Double {
        let big = max(nx, ny), small = min(nx, ny)
        let corner = 0.5 * small / big
        if a < corner { return -(0.5 * (big + small) - (2 * big * small * a).squareRoot()) }
        if a <= 1 - corner { return (a - 0.5) * big }
        return 0.5 * (big + small) - (2 * big * small * (1 - a)).squareRoot()
    }
}
