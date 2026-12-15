import Foundation

/// Animated GIFs (1.5): the GIF is turned into a movie that repeats it (see `GifVideo`), so a GIF clip or layer
/// is a plain video with one extra number, the length of one loop in source seconds. This is the timing side:
/// where the loops end on the timeline, and an edge dragged near one lands on it.
enum GifLoop {
    /// Timeline moments where a loop ends, for a block whose footage starts (source 0) at `origin` and plays
    /// `loop` source seconds per loop at `rate`. Only those strictly inside `from...to`.
    static func ends(origin: Double, loop: Double, rate: Double, from: Double, to: Double) -> [Double] {
        let step = loop / max(rate, 0.01)
        guard step > 0.02, to > from else { return [] }
        let first = Int(((from - origin) / step).rounded(.down)) + 1
        var out: [Double] = []
        var k = max(1, first)
        while out.count < 2000 {
            let t = origin + Double(k) * step
            if t >= to - 1e-6 { break }
            if t > from + 1e-6 { out.append(t) }
            k += 1
        }
        return out
    }

    /// An edge at timeline `t` lands on the nearest loop end within `reach` (nil: none near).
    static func snap(_ t: Double, origin: Double, loop: Double, rate: Double, reach: Double) -> Double? {
        let step = loop / max(rate, 0.01)
        guard step > 0.02 else { return nil }
        let k = ((t - origin) / step).rounded()
        guard k >= 0 else { return nil }
        let e = origin + k * step
        return abs(e - t) <= reach ? e : nil
    }

    /// The first length of a new GIF clip or layer: whole loops, at least `atLeast` seconds (one loop when a
    /// single loop is already longer), never past `most`.
    static func startLength(loop: Double, atLeast: Double, most: Double) -> Double {
        guard loop > 0.02 else { return min(atLeast, most) }
        let loops = max(1, (atLeast / loop).rounded(.up))
        var l = loops * loop
        while l > most + 1e-6 && l - loop > 0.02 { l -= loop }
        return min(l, most)
    }

    /// How many times the movie repeats the GIF: about a minute of loops (at least 2), and no more than
    /// `maxFrames` frames in all.
    static func repeats(loop: Double, frames: Int, minute: Double = 60, maxFrames: Int = 4000) -> Int {
        guard loop > 0, frames > 0 else { return 1 }
        let want = max(2, Int((minute / loop).rounded(.up)))
        let cap = max(1, maxFrames / frames)
        return max(1, min(want, cap))
    }

    /// GIF frame delays as browsers play them: a missing or tiny delay (under 0.02 s) plays at 0.1 s.
    static func playedDelay(_ d: Double?) -> Double {
        guard let d, d >= 0.02 else { return 0.1 }
        return d
    }
}
