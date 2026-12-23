import Foundation

/// The project's own tempo, typed in like in a music app (Ableton, FL Studio): beats per minute, where the first
/// beat is on the timeline and how many beats make a bar. The timeline shows the beats and bars as a grid and
/// cuts, texts and sounds snap to it. Kept while off, so turning it back on brings the same grid back.
struct ProjectTempo: Codable, Hashable {
    var extra = Extra()
    /// Beats per minute (decimals allowed, 20 to 400).
    var bpm: Double
    /// Where a bar starts on the timeline (seconds); the grid runs both ways from here.
    var offset: Double = 0
    /// Beats in a bar (4 = 4/4).
    var beatsPerBar: Int = 4
    /// The grid and the snapping (off keeps the numbers).
    var on: Bool = true
    /// Which marks: 1 = every bar, 2 = every other beat, 4 = every beat (nil), 8 = halves, 16 = quarters.
    var note: Int?

    static let range = 20.0...400.0

    init(bpm: Double, offset: Double = 0, beatsPerBar: Int = 4, on: Bool = true, note: Int? = nil) {
        self.bpm = Self.clamped(bpm)
        self.offset = offset
        self.beatsPerBar = max(1, beatsPerBar)
        self.on = on
        self.note = note
    }

    enum CodingKeys: String, CodingKey { case extra, bpm, offset, beatsPerBar, on, note }

    /// Missing keys take their defaults (a hand-edited or older file still opens).
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        self.init(bpm: try c.decode(Double.self, forKey: .bpm),
                  offset: try c.decodeIfPresent(Double.self, forKey: .offset) ?? 0,
                  beatsPerBar: try c.decodeIfPresent(Int.self, forKey: .beatsPerBar) ?? 4,
                  on: try c.decodeIfPresent(Bool.self, forKey: .on) ?? true,
                  note: try c.decodeIfPresent(Int.self, forKey: .note))
        extra = try c.decode(Extra.self, forKey: .extra)
    }

    static func clamped(_ bpm: Double) -> Double { min(max(bpm.isFinite ? bpm : 120, range.lowerBound), range.upperBound) }

    /// Seconds from one beat to the next.
    var beat: Double { 60 / Self.clamped(bpm) }

    /// Every mark from `from` to `to` (timeline seconds) and how strong it is (2 = bar, 1 = beat, 0 = between
    /// beats), at `note` (the tempo's own when nil). The same note values as the beats found in music.
    func marks(from: Double, to: Double, note: Int? = nil) -> [(t: Double, level: Int)] {
        let n = note ?? self.note ?? 4
        let bar = max(1, beatsPerBar)
        let step: Double, per: Int   // seconds between marks, marks per beat
        if n >= 4 {
            per = max(1, n / 4); step = beat / Double(per)
        } else {
            per = 1; step = n == 1 ? beat * Double(bar) : beat * Double(4 / max(n, 1))
        }
        guard to >= from, step > 1e-4, (to - from) / step < 200_000 else { return [] }
        var out: [(t: Double, level: Int)] = []
        var k = Int(((from - offset) / step).rounded(.up))
        while true {
            let t = offset + Double(k) * step
            if t > to + 1e-9 { break }
            let level: Int
            if n >= 4 {
                if k % per != 0 { level = 0 } else {
                    let b = k / per
                    level = ((b % bar) + bar) % bar == 0 ? 2 : 1
                }
            } else if n == 1 {
                level = 2
            } else {
                let beats = k * (4 / max(n, 1))
                level = ((beats % bar) + bar) % bar == 0 ? 2 : 1
            }
            out.append((t, level))
            k += 1
        }
        return out
    }

    /// Mark times only, from `from` to `to`.
    func times(from: Double, to: Double, note: Int? = nil) -> [Double] {
        marks(from: from, to: to, note: note).map(\.t)
    }

    /// The nearest mark to `t` (at the tempo's note).
    func nearest(_ t: Double, note: Int? = nil) -> Double {
        let m = marks(from: t - beat * Double(max(1, beatsPerBar)) * 2, to: t + beat * Double(max(1, beatsPerBar)) * 2, note: note)
        return m.min { abs($0.t - t) < abs($1.t - t) }?.t ?? t
    }

    /// A first beat at `t` moved to the bar nearest the timeline's start (the same grid, a tidier number).
    static func tidyOffset(_ t: Double, bpm: Double, beatsPerBar: Int) -> Double {
        let bar = 60 / clamped(bpm) * Double(max(1, beatsPerBar))
        guard bar > 0, t.isFinite else { return 0 }
        let r = t.truncatingRemainder(dividingBy: bar)
        return r < 0 ? r + bar : r
    }
}

/// Tap tempo: taps on the beat, the tempo from their spacing (a pause of more than 2 s starts over).
struct TapTempo {
    private(set) var taps: [Double] = []

    /// Adds a tap at `t` (seconds, any clock) and gives the tempo once there are at least two taps.
    mutating func tap(_ t: Double) -> Double? {
        if let last = taps.last, t - last > 2 || t <= last { taps.removeAll() }
        taps.append(t)
        if taps.count > 8 { taps.removeFirst(taps.count - 8) }
        guard taps.count >= 2 else { return nil }
        let gap = (taps[taps.count - 1] - taps[0]) / Double(taps.count - 1)
        return gap > 0 ? ProjectTempo.clamped(60 / gap) : nil
    }
}

extension Project {
    /// Where the last thing on the timeline ends (clips, layers, sounds, captions).
    var contentEnd: Double {
        var end = duration
        for o in overlays { end = max(end, o.end) }
        for a in audio { end = max(end, a.end) }
        for t in captionTracks { for c in t.cues { end = max(end, c.end) } }
        return end
    }
}
