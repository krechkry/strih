import Foundation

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
    /// (a closed Stack acts as one clip and has its own way in and out). Nil without clips.
    enum EdgeOwner: Equatable { case clip(Int), stack(Int) }

    func edgeOwner(start: Bool) -> EdgeOwner? {
        guard !clips.isEmpty else { return nil }
        let i = start ? 0 : clips.count - 1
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
        if first.duration * pxPerSec >= minWidth { out.append(EdgeButton(start: true, hasTransition: edgeAnim(start: true) != .none)) }
        if last.duration * pxPerSec >= minWidth { out.append(EdgeButton(start: false, hasTransition: edgeAnim(start: false) != .none)) }
        return out
    }
}

enum CutButtons {
    /// A clip narrower than this (points) on screen: no button on its cuts.
    static let minClipWidth = 44.0
    /// The drawn circle and the area that takes the tap.
    static let size = 24.0
    static let hitSize = 38.0
}

/// Only a clean tap on a transition button counts (Krystof, 1.5): one finger, short, barely moving, with the timeline
/// still. A touch that stops a fling, starts a scrub or a pinch, or comes right after one does nothing.
enum CleanTap {
    /// Longest press that is still a tap (seconds).
    static let maxDuration = 0.35
    /// How far the finger may move (points).
    static let maxMovement = 8.0
    /// The timeline has to be still this long before the finger comes down (seconds).
    static let settle = 0.3

    /// `settled`: when the timeline last moved (scroll, fling or zoom), nil if never. `busy`: it is moving now.
    static func accepts(down: Date, up: Date, moved: Double, touches: Int, settled: Date?, busy: Bool) -> Bool {
        guard touches == 1, !busy, moved <= maxMovement, up.timeIntervalSince(down) <= maxDuration else { return false }
        guard let settled else { return true }
        return down.timeIntervalSince(settled) >= settle
    }
}
