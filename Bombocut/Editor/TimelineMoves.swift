import CoreGraphics

/// A finger near the left or right side of the screen, holding something in the timeline: how hard it pushes the
/// strip that way. One that came down there already (the edge of a clip that happens to be at the side) doesn't
/// push yet, what it holds ran away before you could move it: it has to head for the side first, or come from the
/// middle (inbox 2026-12-23, the same rule as on Android).
struct EdgePush {
    /// The place farthest from the sides the finger has been at.
    private var from: CGFloat?
    private var heading = false

    /// -1...1, 0: no push. Ask with every step of the finger.
    mutating func push(_ x: CGFloat, width: CGFloat, zone: CGFloat = 50) -> CGFloat {
        if !heading {
            let f = from.map { abs(x - width / 2) < abs($0 - width / 2) ? x : $0 } ?? x
            from = f
            heading = (f >= zone && f <= width - zone) || (x < zone && (x < f - 4 || x < 2))
                || (x > width - zone && (x > f + 4 || x > width - 2))
        }
        guard heading else { return 0 }
        return x < zone ? -(zone - x) / zone : (x > width - zone ? (x - (width - zone)) / zone : 0)
    }
}

/// Moving clips in the timeline.
enum ClipMove {
    /// Where a held block lands among the others: `left` is the block's left edge, `units` the others in a row
    /// without it (a closed Stack is one unit, how many clips and how wide). It passes a neighbour once its edge
    /// is over the neighbour's middle, on both sides alike: a block that hasn't moved stays where it is. (Its middle
    /// was compared before: with an equally long neighbour on the right the slightest move swapped them, with a
    /// shorter one no move at all.)
    static func slot(left: CGFloat, units: [(count: Int, width: CGFloat)]) -> Int {
        var to = 0
        var x: CGFloat = 0
        for u in units {
            if left > x + u.width / 2 { to += u.count }
            x += u.width
        }
        return to
    }
}
