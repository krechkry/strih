import CoreGraphics
import Foundation

/// What the user does with their finger in a step. The ball acts it out (`HelperMime`), so it shows the
/// action, not just the place.
enum HelperGesture: Equatable {
    /// A short tap.
    case tap
    /// Touch and hold.
    case hold
    /// One finger sliding sideways (the timeline, the tools, a slider). The finger goes from right to left.
    case swipe
    /// Two fingers apart and back together (zooming the timeline).
    case pinch
}

/// The acted-out gesture at one moment: targets for the ball's springs, so it never jumps.
struct HelperMimePose: Equatable {
    /// Along a swipe: 0 at the start (right), 1 at the end (left).
    var along: CGFloat = 0
    /// The finger is up in the air, on its way back for the next swipe (smaller, see-through).
    var lift: CGFloat = 0
    /// Pinch: 0 one ball, 1 two halves far apart.
    var split: CGFloat = 0
    /// Tap and hold: pressed into the screen.
    var press: CGFloat = 0
}

/// The rules of acting out a gesture, without the screen (tested in `HelperTests`).
enum HelperMime {
    /// Seconds the ball gets to fly to the control and open up before it starts acting.
    static let lead: TimeInterval = 0.9
    /// A swipe or pinch is acted out once, then the ball rests by its bubble this long before the next round.
    static let rest: TimeInterval = 1.6

    /// Where an acted-out swipe or pinch is `t` seconds after the step began (lead, a round, a rest, again).
    /// nil: the ball rests by its bubble now.
    static func round(_ g: HelperGesture, since t: TimeInterval) -> HelperMimePose? {
        let t = t - lead
        guard t >= 0 else { return nil }
        let c = t.truncatingRemainder(dividingBy: cycle(g) + rest)
        return c < cycle(g) ? pose(g, at: c) : nil
    }

    /// One round of the gesture, it repeats until the user does it.
    static func cycle(_ g: HelperGesture) -> TimeInterval {
        switch g {
        case .tap: return 2.0
        case .hold: return 2.8
        case .swipe: return 2.6
        case .pinch: return 3.4
        }
    }

    /// Where the gesture is `t` seconds after it started (before 0: still resting).
    static func pose(_ g: HelperGesture, at t: TimeInterval) -> HelperMimePose {
        var p = HelperMimePose()
        guard t >= 0 else { return p }
        let c = t.truncatingRemainder(dividingBy: cycle(g))
        switch g {
        case .tap:
            p.press = c >= 0.6 && c < 0.78 ? 1 : 0
        case .hold:
            p.press = c >= 0.6 && c < 1.7 ? 1 : 0
        case .swipe:
            // touch down on the right, slide to the left, lift off, float back in the air, touch down again
            if c < 0.35 {
                p.along = 0
            } else if c < 1.35 {
                p.along = ease((c - 0.35) / 1.0)
            } else if c < 1.6 {
                p.along = 1; p.lift = 1
            } else if c < 2.3 {
                p.along = 0; p.lift = 1
            } else {
                p.along = 0
            }
        case .pinch:
            // apart (zoom in), a moment, back together (zoom out), a moment
            if c < 0.5 {
                p.split = 0
            } else if c < 1.5 {
                p.split = ease((c - 0.5) / 1.0)
            } else if c < 2.1 {
                p.split = 1
            } else if c < 2.9 {
                p.split = 1 - ease((c - 2.1) / 0.8)
            } else {
                p.split = 0
            }
        }
        return p
    }

    /// Smooth start and end.
    static func ease(_ x: Double) -> CGFloat {
        let x = min(1, max(0, x))
        return CGFloat(x * x * (3 - 2 * x))
    }

    /// What the ball acts out on this step now. A tool further along the bar: a swipe on the tools. Nothing
    /// once the user did it (a swipe or pinch on a step that's only looked at), and nothing on look-only steps
    /// without a gesture.
    static func gesture(for step: HelperStep, offscreen: Bool, done: Bool) -> HelperGesture? {
        if offscreen { return done ? nil : .swipe }
        guard let g = step.hint, !done else { return nil }
        return g
    }
}

extension HelperStep {
    /// The gesture this step asks for: its own, else a tap when the user does the step on its control. Steps
    /// that only show something have none.
    var hint: HelperGesture? {
        if let gesture { return gesture }
        return anchor != nil && (until != nil || !tapTargets.isEmpty || tryIt) ? .tap : nil
    }
}
