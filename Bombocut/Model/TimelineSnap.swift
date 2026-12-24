import Foundation

/// Where a layer's edge lands when it is moved or trimmed on the timeline (iOS 1.5.2 36, Krystof: "overlay nedopadá
/// přesně na okraj klipu, mám tam pak vždycky jeden frame bez overlay").
///
/// The cuts between clips fall wherever the clips' lengths put them: footage at 25 or 24 fps, a speed change or a
/// trim puts them between the editor's 30 fps frames. A layer edge that snapped onto a cut used to be rounded to the
/// next 30 fps frame afterwards, so it sat a hair after the cut (or, moved by its other end, a hair before it), and
/// the frames in between showed the clip without the layer. Now an edge on a clip edge stays exactly on it, and the
/// composition decides "is the layer on this frame" in the same ticks it uses for the clips themselves.
enum TimelineSnap {
    /// The composition's clock: times are rounded to 1/60000 s when the clips are put in (`CompositionBuilder`).
    static let timescale = 60_000.0

    /// A layer edge this close to a clip edge is on it (the old `onFrame` tolerance; under half a frame at 120 fps).
    static let onEdge = 0.002

    /// How far (in points on screen) an edge pulls: clip edges and cuts pull harder than other edges, so a trim
    /// toward a clip edge stops on it and only a bit more movement takes it past.
    static let reachPoints = 10.0
    static let clipReachPoints = 18.0

    struct Target: Equatable {
        /// Where the edge lands.
        var t: Double
        /// A clip edge (a cut, the start or end of a clip): pulls harder and gives a firmer tick.
        var clip: Bool
        /// Where it catches the edge, when that is not where it lands: the playhead on the first frame after a cut
        /// catches where you see it and lands on the cut.
        var at: Double

        init(t: Double, clip: Bool, at: Double? = nil) {
            self.t = t
            self.clip = clip
            self.at = at ?? t
        }
    }

    /// A time in the composition's ticks (the same rounding as `CMTime(seconds:preferredTimescale: 60000)`).
    static func ticks(_ s: Double) -> Int64 { Int64((s * timescale).rounded()) }

    /// Is a layer from `start` to `end` on the frame at `t`? Compared in ticks, like the clips, so a layer whose
    /// start is a clip's start shows on every frame of that clip, however the seconds were added up.
    static func covers(_ t: Double, start: Double, end: Double) -> Bool {
        let k = ticks(t)
        return k >= ticks(start) && k < ticks(end)
    }

    /// Pushing a layer out over the video's start or end (iOS 1.6 05): the first this many points only hold it there,
    /// so a layer slid to the start or the end lands on it and the video gets longer only when it is meant to.
    static let holdPoints = 44.0

    /// An edge dragged to `t` over the video's ends (0 and `end`): held on them first (`hold` seconds), then further.
    static func past(_ t: Double, end: Double, hold: Double) -> Double {
        if t < 0 { return min(0, t + hold) }
        if t > end { return max(end, t - hold) }
        return t
    }

    /// The same for a whole layer `length` long moved to start at `start`: its start at the video's start, its end at
    /// the video's end.
    static func past(start: Double, length: Double, end: Double, hold: Double) -> Double {
        if start < 0 { return min(0, start + hold) }
        if start + length > end { return min(start, max(0, end - length, start - hold)) }
        return start
    }

    /// Every clip edge on the timeline: where each clip starts and ends.
    static func clipEdges(starts: [Double], durations: [Double]) -> [Double] {
        var out: [Double] = []
        out.reserveCapacity(starts.count * 2)
        for (s, d) in zip(starts, durations) { out.append(s); out.append(s + d) }
        return out
    }

    /// The playhead dropped on a cut rests on the first whole frame after it (so the next clip shows): as a snap
    /// target it stands for the cut itself, else a layer snapped "to the playhead there" would start a hair late.
    static func playhead(_ t: Double, clipEdges: [Double], fps: Double) -> Double {
        let frame = 1 / fps
        let cut = clipEdges.filter { $0 <= t + 1e-9 && t - $0 < frame - 1e-6 }.max()
        guard let cut, ((cut * fps - 1e-6).rounded(.up) / fps - t).magnitude < 1e-6 else { return t }
        return cut
    }

    /// The nearest target within reach of `t` (clip edges reach further and, at the same pull, win).
    static func nearest(_ t: Double, _ targets: [Target], reach: Double, clipReach: Double) -> Target? {
        var best: (score: Double, target: Target)?
        for e in targets {
            let r = e.clip ? clipReach : reach
            let d = abs(e.at - t)
            guard d < r else { continue }
            let score = d / r
            if score < (best?.score ?? .infinity) { best = (score, e) }
        }
        return best?.target
    }

    /// A block `length` long moved to start at `start`: its start or end onto the nearest target within reach.
    /// Returns the new start (exactly on the target, or exactly the target minus the length) and the target.
    static func move(start: Double, length: Double, _ targets: [Target], reach: Double, clipReach: Double)
        -> (start: Double, at: Target)? {
        let a = nearest(start, targets, reach: reach, clipReach: clipReach)
        let b = nearest(start + length, targets, reach: reach, clipReach: clipReach)
        func pull(_ x: Target?, _ from: Double) -> Double {
            guard let x else { return .infinity }
            return abs(x.at - from) / (x.clip ? clipReach : reach)
        }
        switch (a, b) {
        case (nil, nil): return nil
        case (let a?, nil): return (a.t, a)
        case (nil, let b?): return (b.t - length, b)
        case (let a?, let b?):
            return pull(a, start) <= pull(b, start + length) ? (a.t, a) : (b.t - length, b)
        }
    }

    /// Where a layer moved or trimmed to `start` really starts. On a clip edge: exactly there. Moved (`length`
    /// given, the whole block goes) with its end on a clip edge: exactly that edge minus the length. Left where it
    /// was (`kept`): as it was. Anywhere else: the start of the 30 fps frame on screen there, as before (a layer
    /// starting at the playhead shows on the paused frame). `lowest`: a layer can go in front of the video's start
    /// (iOS 1.6 05).
    static func place(start: Double, length: Double?, clipEdges: [Double], kept: Double? = nil, fps: Double,
                      lowest: Double = 0) -> Double {
        if let e = clipEdges.min(by: { abs($0 - start) < abs($1 - start) }), abs(e - start) < onEdge { return e }
        if let k = kept, abs(k - start) < 1e-9 { return k }
        if let length {
            let end = start + length
            if let e = clipEdges.min(by: { abs($0 - end) < abs($1 - end) }), abs(e - end) < onEdge { return max(lowest, e - length) }
        }
        return max(lowest, (start * fps + 1e-6).rounded(.down) / fps)
    }
}
