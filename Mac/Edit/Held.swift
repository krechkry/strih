import Foundation

/// What is seen and heard while a stretch of footage plays, wherever on the timeline it sits. Two of these are the same
/// when the stretch plays the same. A lock compares them before and after every edit, so it doesn't have to know what
/// an edit does.
///
/// Music that only runs through under it may slide (something before it got shorter), sounds that start in it may not.
struct Held {
    private struct Moment {
        var at: Double          // seconds from the start of its run
        var look: Clip          // the clip without its timing
        var stack: ClipStack?
        var cuts: [CutTransition] = []
        var running: [Double]   // its speed, and how far its zoom, animations, fades and transitions are (-1: not running)
    }
    private struct Over {
        var layer: Overlay? = nil, sound: AudioItem? = nil, words = "", times: [Double]
        /// What the layer covers here.
        var covers: Set<UUID> = []
    }
    private struct Run { var first: Double, last: Double, start: Double, end: Double, clip: Int, moments: [Moment] = [], over: [Over] = [] }
    private var runs: [Run] = []
    /// (a piece that was split off has another id and plays the same)
    private static let anyID = UUID()

    init(_ media: String, _ from: Double, _ to: Double, in p: Project) {
        let starts = p.clipStarts
        for (i, c) in p.clips.enumerated() where c.mediaFile == media && c.inPoint < to - 0.002 && c.outPoint > from + 0.002 {
            let rt = c.retime, d = rt.outDuration, a = max(c.inPoint, from), b = min(c.outPoint, to)
            func time(_ s: Double) -> Double { starts[i] + rt.local(atSource: s) }
            if let l = runs.last, l.clip == i - 1, abs(l.last - a) < 0.002, abs(l.end - time(a)) < 0.002 {
                (runs[runs.count - 1].last, runs[runs.count - 1].end, runs[runs.count - 1].clip) = (b, time(b), i)
            } else {
                runs.append(Run(first: a, last: b, start: time(a), end: time(b), clip: i))
            }
            var look = c.withoutTiming
            (look.id, look.volume, look.disabled) = (Self.anyID, c.volume, c.isOff ? true : nil)
            var stack = p.stacks.first { $0.clipIDs.contains(c.id) }
            let around = stack.flatMap { s in !s.keyframes.isEmpty || s.autoZoom != nil || !s.anim.isNone ? p.stackTime(s) : nil }
            stack?.clipIDs = []
            stack?.layerIDs = []
            stack?.open = false
            let before = p.cutShape(i), after = p.cutShape(i + 1)
            for k in 0...16 {
                let s = from + (to - from) * Double(k) / 16
                guard s >= a - 1e-9, s < b - 1e-9 || b == to && k == 16 else { continue }
                let l = rt.local(atSource: s), t = starts[i] + l
                var m = Moment(at: t - runs[runs.count - 1].start, look: look, stack: stack, running: [])
                func running(_ on: Bool, _ v: Double) { m.running.append(on ? v : -1) }
                running(true, rt.speed(atLocal: l))
                running(c.autoZoom != nil, l / max(d, 0.001))
                running(c.anim.inAnim != .none && l < c.anim.inDur, l)
                running(c.anim.outAnim != .none && d - l < c.anim.outDur, d - l)
                // (the tiny fade a cut puts on its edges is no change)
                running(c.fades.in > 0.05 && l < c.fades.in, l)
                running(c.fades.out > 0.05 && d - l < c.fades.out, d - l)
                let long = before.head + before.shrink + before.tail
                running(long > 0 && l + before.head < long, l + before.head)
                if long > 0, l + before.head < long, let x = c.cut { m.cuts.append(x) }
                if i + 1 < p.clips.count, after.head + after.shrink + after.tail > 0 {
                    let into = t - (starts[i + 1] - after.head)
                    running(into > 0, into)
                    if into > 0, let x = p.clips[i + 1].cut { m.cuts.append(x) }
                } else { running(false, 0) }
                if let around { m.running += [t - around.start, around.end - t] }
                runs[runs.count - 1].moments.append(m)
            }
        }
        for k in runs.indices {
            let (a, b) = (runs[k].start, runs[k].end)
            // (on which track they lie doesn't matter, only what covers what)
            let layers = p.overlays.enumerated().filter { min($1.end, b) - max($1.start, a) > 0.02 }
            func drawn(_ x: (offset: Int, element: Overlay)) -> (Int, Int) { (-(x.element.track ?? 0), x.offset) }
            for l in layers.sorted(by: { $0.element.id.uuidString < $1.element.id.uuidString }) {
                let o = l.element
                var x = o, times = [max(o.start, a) - a, min(o.end, b) - a]
                (x.start, x.duration, x.track, x.lane, x.log) = (0, 0, nil, nil, nil)
                x.clip?.clip.log = nil
                // a picture that moves is at another moment when its start slid, a still text over the whole part isn't
                let moves = o.kind.isVideo || o.kind.isSticker || !o.keys.isEmpty || o.autoZoom != nil || o.spinTrigger != nil
                if moves || o.anim.inAnim != .none && o.start + o.anim.inDur > a { times.append(o.start - a) }
                if o.autoZoom != nil || o.anim.outAnim != .none && o.end - o.anim.outDur < b { times.append(o.end - a) }
                let covers = layers.filter { min($0.element.end, o.end) - max($0.element.start, o.start) > 0.02 && drawn($0) < drawn(l) }.map(\.element.id)
                runs[k].over.append(Over(layer: x, times: times, covers: Set(covers)))
            }
            for s in p.audio.sorted(by: { $0.id.uuidString < $1.id.uuidString }) where s.start > a - 0.02 && s.start < b - 0.02 {
                var x = s
                (x.start, x.duration, x.lane, x.role) = (0, 0, nil, nil)
                runs[k].over.append(Over(sound: x, times: [s.start - a, min(s.end, b) - a]))
            }
            for q in p.captionTracks.flatMap(\.cues) where q.start < b && q.end > a {
                for w in q.words.isEmpty ? [CaptionWord(text: q.text, start: max(q.start, a), end: min(q.end, b))] : q.words where (w.start + w.end) / 2 > a && (w.start + w.end) / 2 < b {
                    runs[k].over.append(Over(words: w.text + (q.disabled == true ? " off" : ""), times: [w.start - a]))
                }
            }
        }
    }

    func same(as other: Held) -> Bool {
        func near(_ a: [Double], _ b: [Double]) -> Bool { a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) < 0.03 } }
        return runs.count == other.runs.count && zip(runs, other.runs).allSatisfy { a, b in
            near([a.first, a.last, a.end - a.start], [b.first, b.last, b.end - b.start])
                && a.moments.count == b.moments.count && zip(a.moments, b.moments).allSatisfy { x, y in
                    abs(x.at - y.at) < 0.03 && x.look == y.look && x.stack == y.stack && x.cuts == y.cuts && near(x.running, y.running)
                }
                && a.over.count == b.over.count && zip(a.over, b.over).allSatisfy { x, y in
                    x.layer == y.layer && x.sound == y.sound && x.words == y.words && x.covers == y.covers && near(x.times, y.times)
                }
        }
    }
}
