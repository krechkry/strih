import Foundation
import SwiftUI

/// The round buttons on the cuts of the main track (when nothing is selected): a clean tap opens the transitions
/// on that cut (None until one is picked), or the one that is there. Grey: a plain cut. White: a transition.
struct CutButton: Equatable {
    /// Between clip `cut` and clip `cut + 1`.
    var cut: Int
    var hasTransition: Bool
}

extension Project {
    /// The cuts that get a button: every pair of neighbouring clips on the main track, except inside a closed
    /// Stack (it acts as one clip) and where either clip is drawn narrower than `minWidth` points (zoomed far
    /// out the buttons would cover the clips).
    func cutButtons(pxPerSec: Double, minWidth: Double = CutButtons.minClipWidth) -> [CutButton] {
        guard clips.count > 1 else { return [] }
        var out: [CutButton] = []
        for k in 0..<(clips.count - 1) {
            guard isCut(k) else { continue }   // next to an empty place there is nothing to blend
            let a = clips[k], b = clips[k + 1]
            if let st = stack(of: a.id), !st.open, st.clipIDs.contains(b.id) { continue }
            if a.duration * pxPerSec < minWidth || b.duration * pxPerSec < minWidth { continue }
            out.append(CutButton(cut: k, hasTransition: b.cut != nil))
        }
        return out
    }
}

/// The half buttons on the two ends of the video (nothing selected): the first clip coming in from black
/// (`start`) and the last one going out to black. Grey: no way in / out. White: there is one.
struct EdgeButton: Equatable {
    var start: Bool
    var hasTransition: Bool
}

extension Project {
    /// Whose way in (start) or out (end) the video's edge is: the first / last clip, or its closed Stack
    /// (a closed Stack acts as one clip and has its own way in and out). Nil without clips, and where the video
    /// begins or ends with an empty place (iOS 1.6 05: a layer is there, it has its own way in and out).
    enum EdgeOwner: Equatable { case clip(Int), stack(Int) }

    func edgeOwner(start: Bool) -> EdgeOwner? {
        guard !clips.isEmpty else { return nil }
        let i = start ? 0 : clips.count - 1
        guard !clips[i].isGap else { return nil }
        if let st = stack(of: clips[i].id), !st.open, let k = stacks.firstIndex(where: { $0.id == st.id }) {
            return .stack(k)
        }
        return .clip(i)
    }

    /// The way in / out at the video's start or end (from / to black).
    func edgeAnim(start: Bool) -> MotionAnim {
        switch edgeOwner(start: start) {
        case .clip(let i): return start ? clips[i].anim.inAnim : clips[i].anim.outAnim
        case .stack(let k): return start ? stacks[k].anim.inAnim : stacks[k].anim.outAnim
        case nil: return .none
        }
    }

    /// The two half buttons, unless the clip there is drawn narrower than `minWidth` points.
    func edgeButtons(pxPerSec: Double, minWidth: Double = CutButtons.minClipWidth) -> [EdgeButton] {
        guard let first = clips.first, let last = clips.last else { return [] }
        var out: [EdgeButton] = []
        if !first.isGap, first.duration * pxPerSec >= minWidth { out.append(EdgeButton(start: true, hasTransition: edgeAnim(start: true) != .none)) }
        if !last.isGap, last.duration * pxPerSec >= minWidth { out.append(EdgeButton(start: false, hasTransition: edgeAnim(start: false) != .none)) }
        return out
    }
}

enum CutButtons {
    /// A clip narrower than this (points) on screen: no button on its cuts.
    static let minClipWidth = 44.0
    /// The drawn circle.
    static let size = 24.0
    /// The area that takes the tap (iOS 1.5.2, Krystof: "skoro se nedá trefit"): the whole height of the clip strip
    /// and up to `maxReach` points to each side of the button, so 60 wide when zoomed in. The circle stays 24.
    static let maxReach = 30.0
    /// Never less than this to a side (19 + 19 = the 38 the area had before 1.5.2).
    static let minReach = 19.0
    /// Between two buttons this much of the clip's middle stays free, for selecting the clip.
    static let keepClip = 16.0

    /// How far a button's tap area reaches towards its neighbour button `gap` points away (nil: no neighbour that
    /// side, or the empty space past the video's start / end). Neighbours split the space between them and leave
    /// `keepClip` in the middle, but never go under `minReach` (or past half the gap, so two areas never overlap).
    static func reach(gap: Double?) -> Double {
        guard let gap else { return maxReach }
        return max(0, min(gap / 2, max(minReach, min(maxReach, (gap - keepClip) / 2))))
    }

    /// The tap areas of buttons whose centers are at `xs` (points, any order): how far each reaches left and right.
    static func reaches(_ xs: [Double]) -> [(left: Double, right: Double)] {
        let sorted = xs.sorted()
        return xs.map { x in
            let prev = sorted.last(where: { $0 < x }), next = sorted.first(where: { $0 > x })
            return (reach(gap: prev.map { x - $0 }), reach(gap: next.map { $0 - x }))
        }
    }
}

/// Only a clean tap on a transition button counts (Krystof, 1.5): one finger, short, barely moving, with the timeline
/// still. A touch that stops a fling, starts a scrub or a pinch, or comes right after one does nothing.
/// iOS 1.5.2 (Krystof: "skoro se nedá trefit"): more room for a real finger (12 points, half a second, 0.2 s after the
/// timeline stops), and the finger landing on the timeline is no longer counted as the timeline moving (`moves`).
enum CleanTap {
    /// Longest press that is still a tap (seconds).
    static let maxDuration = 0.5
    /// How far the finger may move (points). A finger always rolls a little; a scroll starts at about 10.
    static let maxMovement = 12.0
    /// The timeline has to be still this long before the finger comes down (seconds).
    static let settle = 0.2

    /// `settled`: when the timeline last moved (scroll, fling or zoom), nil if never. `busy`: it is moving now.
    static func accepts(down: Date, up: Date, moved: Double, touches: Int, settled: Date?, busy: Bool) -> Bool {
        guard touches == 1, !busy, moved <= maxMovement, up.timeIntervalSince(down) <= maxDuration else { return false }
        guard let settled else { return true }
        return down.timeIntervalSince(settled) >= settle
    }

    /// Whether the timeline is really moving in this scroll phase. `.tracking` is only a finger resting on it (every
    /// tap on the button starts one): counting it made almost every tap look like it came right after a scroll.
    static func moves(_ phase: ScrollPhase) -> Bool {
        phase == .interacting || phase == .decelerating || phase == .animating
    }
}
