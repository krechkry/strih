import CoreMedia

/// Export part of the timeline (iOS 1.5): an In point and an Out point, set with the two buttons next to Play when
/// nothing is selected and moved with the handles on the ruler. Saved in the project (key `exportRange`, missing in
/// older projects), undoable. Times are timeline seconds; the end is where the export stops (its last frame is the
/// one just before it).
struct ExportRange: Codable, Hashable {
    var extra = Extra()
    var start: Double
    var end: Double

    var length: Double { end - start }

    /// The shortest part that can be exported (seconds).
    static let minLength = 0.1

    /// The range inside a video `duration` long (the video got shorter since): nil when too little of it is left.
    func clamped(to duration: Double) -> ExportRange? {
        let s = min(max(0, start), duration), e = min(max(0, end), duration)
        guard e - s >= Self.minLength - 1e-9 else { return nil }
        return ExportRange(start: s, end: e)
    }

    /// "[ In" at `t`: the start goes there. The end stays unless it would come before the start, then it goes to the
    /// end of the video. nil when `t` is too close to the end for anything to be exported.
    static func settingIn(_ old: ExportRange?, at t: Double, duration: Double) -> ExportRange? {
        let t = min(max(0, t), duration)
        guard duration - t >= minLength - 1e-9 else { return nil }
        var end = old?.clamped(to: duration)?.end ?? duration
        if end - t < minLength - 1e-9 { end = duration }
        return ExportRange(start: t, end: end)
    }

    /// "Out ]" at `t`: the end goes there. The start stays unless it would come after the end, then it goes to the
    /// start of the video. nil when `t` is too close to the start.
    static func settingOut(_ old: ExportRange?, at t: Double, duration: Double) -> ExportRange? {
        let t = min(max(0, t), duration)
        guard t >= minLength - 1e-9 else { return nil }
        var start = old?.clamped(to: duration)?.start ?? 0
        if t - start < minLength - 1e-9 { start = 0 }
        return ExportRange(start: start, end: t)
    }

    /// One handle dragged to `t`: it stays at least `minLength` away from the other one and inside the video.
    func moving(start isStart: Bool, to t: Double, duration: Double) -> ExportRange {
        var r = self
        if isStart {
            r.start = min(max(0, t), end - Self.minLength)
        } else {
            r.end = max(min(duration, t), start + Self.minLength)
        }
        return r
    }

    /// The whole part moved to start at `start` (same length), kept inside the video.
    func sliding(to start: Double, duration: Double) -> ExportRange {
        let len = min(length, duration)
        let s = min(max(0, start), max(0, duration - len))
        return ExportRange(start: s, end: s + len)
    }

    /// The whole part dragged to start at `start`: whichever of its two ends is nearer a cut (within `cutReach`)
    /// lands on it; otherwise on the nearest of `others`. `at`: the edge it snapped to (nil: none).
    static func snapMove(start: Double, length: Double, cuts: [Double], others: [Double],
                         cutReach: Double, reach: Double) -> (start: Double, at: Double?) {
        func best(_ targets: [Double], _ within: Double) -> (shift: Double, at: Double)? {
            var b: (d: Double, shift: Double, at: Double)?
            for e in targets {
                for edge in [start, start + length] {
                    let d = abs(e - edge)
                    if d <= within && d < (b?.d ?? .infinity) { b = (d, e - edge, e) }
                }
            }
            return b.map { ($0.shift, $0.at) }
        }
        if let c = best(cuts, cutReach) ?? best(others, reach) { return (start + c.shift, c.at) }
        return (start, nil)
    }

    /// A dragged handle at `t`: the nearest clip edge (a cut) within `cutReach` wins, so cuts always catch it
    /// (Krystof 2026-12-13); otherwise the nearest of `others` (beats, the playhead, the start and end) within `reach`.
    /// nil: nothing near.
    static func snap(_ t: Double, cuts: [Double], others: [Double], cutReach: Double, reach: Double) -> Double? {
        if let c = cuts.min(by: { abs($0 - t) < abs($1 - t) }), abs(c - t) <= cutReach { return c }
        if let o = others.min(by: { abs($0 - t) < abs($1 - t) }), abs(o - t) <= reach { return o }
        return nil
    }

    /// The export's frames: the first one and the one after the last, counted on the export's frame grid (frames at
    /// 0, fd, 2 fd…). A time on a frame boundary (a cut, the playhead on a frame) lands on that frame exactly; the
    /// timeline shows the same frames there.
    func frames(frameDuration fd: Double) -> (first: Int, end: Int) {
        let first = Self.frame(atOrAfter: start, fd)
        let last = max(first + 1, Self.frame(atOrAfter: end, fd))
        return (first, last)
    }

    /// The first frame at `t` or after it (`t` on the composition's clock, like the cuts). The nearest one could lie
    /// just before a cut: the part opened with one frame of the clip before, and one frame of the video's end
    /// flashed before the end card (audit 1.5.2).
    static func frame(atOrAfter t: Double, _ fd: Double) -> Int {
        max(0, Int((Double(TimelineSnap.ticks(t)) / TimelineSnap.timescale / fd - 1e-6).rounded(.up)))
    }

    /// The part of the composition the export reads, on the export's frame grid.
    func timeRange(frameDuration fd: CMTime) -> CMTimeRange {
        let f = frames(frameDuration: fd.seconds)
        return CMTimeRange(start: CMTimeMultiply(fd, multiplier: Int32(f.first)),
                           end: CMTimeMultiply(fd, multiplier: Int32(f.end)))
    }
}

extension Project {
    /// The part to export when one is set and still inside the video.
    var exportPart: ExportRange? { exportRange?.clamped(to: duration) }
}

extension Fmt {
    /// 5.5 → "5.5 s" ("5,5 s" in Czech).
    static func seconds(_ t: Double) -> String {
        let s = String(format: "%.1f s", max(0, t))
        return AppLanguage.current == "cs" ? s.replacingOccurrences(of: ".", with: ",") : s
    }
}
