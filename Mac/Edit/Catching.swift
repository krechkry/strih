import Foundation

/// Where a thing in the hand catches on the timeline. The rule is the iPhone's (`TimelineSnap`): edges of clips pull from
/// farther than anything else and what catches lies exactly on them, not on the frame next to them, so there is never a
/// frame without the layer between two clips.
enum Catching {
    /// How near it has to be, in points of the screen. (A mouse is more exact than a finger.)
    static let near = 8.0, nearClip = 12.0

    /// `ends`: the times that can catch. Gives back how much to add so the nearest of them sits right, and where that is.
    static func nearest(_ ends: [Double], _ targets: [TimelineSnap.Target], px: Double) -> (by: Double, at: Double)? {
        var best: (score: Double, by: Double, at: Double)?
        for e in ends {
            guard let t = TimelineSnap.nearest(e, targets, reach: near / px, clipReach: nearClip / px) else { continue }
            let score = abs(t.at - e) / (t.clip ? nearClip : near)
            if score < best?.score ?? .infinity { best = (score, t.t - e, t.t) }
        }
        return best.map { ($0.by, $0.at) }
    }
    /// Let go where nothing catches it (or with snapping off): on a frame, but an end that is a hair away from an edge of a
    /// clip lies on it.
    static func free(_ ends: [Double], by d: Double, edges: [Double], grid: (Double) -> Double) -> Double {
        for e in ends { if let c = edges.first(where: { abs($0 - e - d) < TimelineSnap.onEdge }) { return c - e } }
        guard let first = ends.first else { return d }
        return grid(first + d) - first
    }
}
