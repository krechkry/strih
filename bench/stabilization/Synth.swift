import Foundation

// Made-up footage with a known shake: a drawn scene seen by a camera that turns the way we tell it, reads its picture
// out line by line, blurs what moves, adds grain and (when asked) flattens the contrast like LOG. Nothing here comes
// from anybody's real video.

struct Rng {
    var s: UInt64
    init(_ seed: UInt64) { s = seed &* 0x9E3779B97F4A7C15 | 1 }
    mutating func next() -> Double {
        s ^= s << 13; s ^= s >> 7; s ^= s << 17
        return Double(s >> 11) / Double(1 << 53)
    }
    mutating func gauss() -> Double { (-2 * log(max(next(), 1e-12))).squareRoot() * cos(2 * .pi * next()) }
}

struct SynthShot {
    var name: String
    var seconds = 8.0
    var fps = 25.0
    /// Camera angles (radians: right, up, turn) and zoom (log) at a moment.
    var camera: (Double) -> (yaw: Double, pitch: Double, roll: Double, zoom: Double)
    /// Focal length in picture heights (1.2: a normal lens on 16:9).
    var focal = 1.2
    /// Seconds from the first line read to the last.
    var readout = 0.0
    var shutter = 0.01
    var grain = 2.0
    var log = false
    /// People (blobs of their own texture) walking through: how many and how big (picture heights).
    var people = 0
    var personSize = 0.5
    /// Things nearer to the camera shifting against the background when the camera is carried: 0 none.
    var depth = 0.0

    /// Scene -> picture at a moment (the scene is the picture of a camera looking straight).
    func view(_ t: Double, focal f: Double? = nil) -> Mat3 {
        let c = camera(t), f = f ?? focal
        let cy = cos(c.yaw), sy = sin(c.yaw), cx = cos(c.pitch), sx = sin(c.pitch), cz = cos(c.roll), sz = sin(c.roll)
        // turning the camera right moves the picture left; angles applied turn, up, right
        let ry = Mat3(a: cy, b: 0, c: -sy, d: 0, e: 1, f: 0, g: sy, h: 0, i: cy)
        let rx = Mat3(a: 1, b: 0, c: 0, d: 0, e: cx, f: -sx, g: 0, h: sx, i: cx)
        let rz = Mat3(a: cz, b: sz, c: 0, d: -sz, e: cz, f: 0, g: 0, h: 0, i: 1)
        let k = f * exp(c.zoom)
        return Mat3(a: k, e: k, i: 1).times(rz).times(rx).times(ry).times(Mat3(a: 1 / f, e: 1 / f, i: 1)).normalized
    }

    var frames: Int { Int((seconds * fps).rounded()) }
    func time(_ i: Int) -> Double { Double(i) / fps }
    /// How many frames a second the camera took, when some of them are in the footage twice.
    var taken: Double?
    /// The moment frame `i` was taken at.
    func moment(_ i: Int) -> Double { taken.map { floor(time(i) * $0 + 1e-6) / $0 } ?? time(i) }

    /// When the line at height y (up) is read, seconds after the middle one (top line first).
    func line(_ y: Double) -> Double { -y * readout }

    /// Where a point of the scene is in the picture taken at t, and back.
    func seen(_ p: (x: Double, y: Double), _ t: Double) -> (x: Double, y: Double) {
        var q = view(t).apply(p.x, p.y)
        if readout > 0 { for _ in 0..<4 { q = view(t + line(q.y)).apply(p.x, p.y) } }
        return q
    }
    func scene(_ q: (x: Double, y: Double), _ t: Double) -> (x: Double, y: Double) {
        view(t + line(q.y)).inverse.apply(q.x, q.y)
    }
}

/// Shake like a hand's: a few slow sways and a fast tremble.
func handheld(seed: UInt64, size: Double, fast: Double = 1) -> (Double) -> (Double, Double, Double) {
    var r = Rng(seed)
    var waves: [[(f: Double, a: Double, p: Double)]] = []
    for axis in 0..<3 {
        var w: [(Double, Double, Double)] = []
        for _ in 0..<10 {
            let f = 0.3 * pow(30, r.next())          // 0.3 to 9 times a second
            let a = size / pow(max(f, 0.8), 1.1) * (f > 3 ? fast : 1) * (axis == 2 ? 0.7 : 1) * (0.5 + r.next())
            w.append((f, a, r.next() * 2 * .pi))
        }
        waves.append(w)
    }
    return { t in
        let v = waves.map { w in w.reduce(0) { $0 + $1.a * sin(2 * .pi * $1.f * t + $1.p) } }
        return (v[0], v[1], v[2])
    }
}

/// From 0 to 1 between a and b, easing at both ends.
func ramp(_ t: Double, _ a: Double, _ b: Double) -> Double {
    let x = min(max((t - a) / (b - a), 0), 1)
    return x * x * (3 - 2 * x)
}

/// A big drawn picture: soft noise of many sizes, boxes and lines.
final class Scene {
    let w = 3600, h = 2000
    let perUnit = 700.0      // pixels for one picture height
    var px: [Float]

    init(seed: UInt64) {
        var r = Rng(seed)
        var out = [Float](repeating: 110, count: 3600 * 2000)
        let W = 3600, H = 2000
        for (cell, amp) in [(260, 60.0), (90, 34.0), (30, 20.0), (11, 12.0), (5, 8.0)] {
            let gw = W / cell + 3, gh = H / cell + 3
            let g = (0..<(gw * gh)).map { _ in Float((r.next() - 0.5) * amp) }
            out.withUnsafeMutableBufferPointer { b in
                let o = UncheckedBox(b)
                DispatchQueue.concurrentPerform(iterations: H) { y in
                    let fy = Float(y) / Float(cell), y0 = Int(fy), ty = fy - Float(y0)
                    for x in 0..<W {
                        let fx = Float(x) / Float(cell), x0 = Int(fx), tx = fx - Float(x0)
                        let a = g[y0 * gw + x0], b = g[y0 * gw + x0 + 1], c = g[(y0 + 1) * gw + x0], d = g[(y0 + 1) * gw + x0 + 1]
                        o.value[y * W + x] += (a + (b - a) * tx) + ((c + (d - c) * tx) - (a + (b - a) * tx)) * ty
                    }
                }
            }
        }
        for _ in 0..<420 {
            let bw = 12 + Int(r.next() * 170), bh = 12 + Int(r.next() * 170)
            let x0 = Int(r.next() * Double(W - bw)), y0 = Int(r.next() * Double(H - bh))
            let v = Float((r.next() - 0.5) * 120)
            let hollow = r.next() < 0.4
            for y in y0..<(y0 + bh) {
                for x in x0..<(x0 + bw) where !hollow || x < x0 + 5 || x >= x0 + bw - 5 || y < y0 + 5 || y >= y0 + bh - 5 {
                    out[y * W + x] += v
                }
            }
        }
        px = out
    }

    @inline(__always) func at(_ p: (x: Double, y: Double)) -> Float {
        // mirrored outside, so a wide pan never runs out of scene
        func fold(_ v: Double, _ n: Int) -> Double {
            let m = 2 * Double(n - 2)
            var x = v.truncatingRemainder(dividingBy: m)
            if x < 0 { x += m }
            return x > Double(n - 2) ? m - x : x
        }
        let x = fold(p.x * perUnit + Double(w) / 2, w), y = fold(Double(h) / 2 - p.y * perUnit, h)
        let x0 = Int(x), y0 = Int(y)
        let fx = Float(x - Double(x0)), fy = Float(y - Double(y0))
        let i = y0 * w + x0
        let a = px[i] + (px[i + 1] - px[i]) * fx, b = px[i + w] + (px[i + w + 1] - px[i + w]) * fx
        return a + (b - a) * fy
    }
}

/// Draws one frame of a shot as gray pixels (row 0 on top).
final class Painter {
    let shot: SynthShot
    let w: Int, h: Int
    let scene: Scene, near: Scene
    init(_ s: SynthShot, w: Int, h: Int) {
        shot = s
        self.w = w
        self.h = h
        scene = Scene(seed: 7)
        near = Scene(seed: 21)
    }

    func draw(_ i: Int, into out: UnsafeMutablePointer<Float>) {
        let t = shot.moment(i)
        let blur = shot.shutter > 0 ? 5 : 1
        let o = UncheckedBox(out)
        DispatchQueue.concurrentPerform(iterations: h) { [self] row in
            var r = Rng(UInt64(i * 10007 + row * 31 + 5))
            let y = (Double(h) / 2 - Double(row) - 0.5) / Double(h)
            let tl = t + shot.line(y)
            let views = (0..<blur).map { b -> Mat3 in
                shot.view(tl + (Double(b) / Double(max(blur - 1, 1)) - 0.5) * (blur > 1 ? shot.shutter : 0)).inverse
            }
            for col in 0..<w {
                let x = (Double(col) + 0.5 - Double(w) / 2) / Double(h)
                var v: Float = 0
                for m in views { v += color(m.apply(x, y), tl) }
                v /= Float(blur)
                v = v + Float(r.gauss() * shot.grain)
                if shot.log { v = 95 + v * 0.22 }
                o.value[row * w + col] = min(max(v.rounded(), 0), 255)
            }
        }
    }

    /// The scene at a point, with whoever walks in front of it.
    private func color(_ p: (x: Double, y: Double), _ t: Double) -> Float {
        for k in 0..<shot.people {
            let speed = 0.25 + 0.1 * Double(k), dir = k % 2 == 0 ? 1.0 : -1.0
            let cx = dir * (-0.9 + speed * t) + 0.35 * Double(k), cy = -0.1 + 0.04 * sin(t * 9 + Double(k))
            let sx = shot.personSize * 0.45, sy = shot.personSize
            let u = (p.x - cx) / sx, v = (p.y - cy) / sy
            if u * u + v * v < 1 { return near.at((p.x - cx + Double(k) * 1.3, p.y - cy)) }
        }
        return scene.at(p)
    }
}

/// The shots the bench knows.
enum Shots {
    static let all: [SynthShot] = {
        var out: [SynthShot] = []
        let hand = handheld(seed: 3, size: 0.010)
        out.append(SynthShot(name: "ruka na miste", camera: { t in let h = hand(t); return (h.0, h.1, h.2, 0) }))
        out.append(SynthShot(name: "ruka, vlneni 16 ms", camera: { t in let h = hand(t); return (h.0, h.1, h.2, 0) }, readout: 0.016))
        let hard = handheld(seed: 5, size: 0.022, fast: 1.6)
        out.append(SynthShot(name: "silny otres, vlneni 20 ms", camera: { t in let h = hard(t); return (h.0, h.1, h.2, 0) }, readout: 0.02))
        out.append(SynthShot(name: "ruka LOG a sum", camera: { t in let h = hand(t); return (h.0, h.1, h.2, 0) }, grain: 4, log: true))
        let pan = handheld(seed: 8, size: 0.009)
        out.append(SynthShot(name: "panning", camera: { t in let h = pan(t); return (h.0 + 1.1 * ramp(t, 2, 6), h.1, h.2, 0) }, readout: 0.012))
        let walk = handheld(seed: 11, size: 0.008)
        out.append(SynthShot(name: "chuze", camera: { t in
            let h = walk(t)
            return (h.0 + 0.012 * sin(2 * .pi * 0.95 * t) + 0.05 * sin(0.7 * t), h.1 + 0.016 * abs(sin(.pi * 1.9 * t)), h.2 + 0.008 * sin(2 * .pi * 0.95 * t + 1), 0.02 * t)
        }, readout: 0.016))
        out.append(SynthShot(name: "lide pres pul obrazu", camera: { t in let h = hand(t); return (h.0, h.1, h.2, 0) }, readout: 0.01, people: 3, personSize: 0.62))
        out.append(SynthShot(name: "60 fps", seconds: 6, fps: 60, camera: { t in let h = hand(t); return (h.0, h.1, h.2, 0) }, readout: 0.008, shutter: 0.005))
        out.append(SynthShot(name: "24 v 30", fps: 30, camera: { t in let h = hand(t); return (h.0, h.1, h.2, 0) }, readout: 0.016, taken: 24))
        out.append(SynthShot(name: "kazdy snimek dvakrat", seconds: 6, fps: 60, camera: { t in let h = hand(t); return (h.0, h.1, h.2, 0) }, readout: 0.016, taken: 30))
        out.append(SynthShot(name: "tele, rychly tres", camera: { t in let h = hard(t); return (h.0 * 0.35, h.1 * 0.35, h.2 * 0.6, 0) }, focal: 3.5, readout: 0.016))
        return out
    }()
}
