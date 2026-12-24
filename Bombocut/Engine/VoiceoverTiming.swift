import Foundation

/// Where a take goes on the timeline (pure math, tested).
enum VoiceoverTiming {
    /// `firstTimeline`: the timeline time of the take's first sample. `from`: where the picture started playing.
    /// The pre-roll before `from` is skipped with the in point; nothing reaches past the video's end.
    static func place(firstTimeline: Double, from: Double, takeLength: Double, projectDuration: Double)
        -> (start: Double, inPoint: Double, duration: Double)? {
        let start = max(0, max(from, firstTimeline))
        let inPoint = max(0, start - firstTimeline)
        let duration = min(takeLength - inPoint, projectDuration - start)
        guard duration >= 0.3 else { return nil }
        return (start, inPoint, duration)
    }

    /// The timeline time at host time `heard` (seconds), from one reading of the player's clock: at host `clock`
    /// the item was at `item`, moving at `rate`.
    static func timeline(atHost heard: Double, anchorItem item: Double, anchorClock clock: Double, rate: Double) -> Double {
        item + (heard - clock) * rate
    }
}
