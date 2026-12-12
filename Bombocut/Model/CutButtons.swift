import Foundation

/// The round buttons on the cuts of the main track (when nothing is selected): one tap puts a transition there,
/// or opens the one that is there. Grey: a plain cut. White: a transition.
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

    /// Puts the default transition (a crossfade of `length` seconds) on cut k when it has none.
    /// False when it already has one or there is no such cut.
    @discardableResult
    mutating func addDefaultTransition(cut k: Int, length: Double) -> Bool {
        guard k >= 0, k + 1 < clips.count, clips[k + 1].cut == nil else { return false }
        clips[k + 1].cut = CutTransition(kind: .fade, duration: length)
        return true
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

    /// Puts a fade of `length` seconds from black (start) or to black (end) when that edge has no way in / out.
    @discardableResult
    mutating func addDefaultEdgeTransition(start: Bool, length: Double) -> Bool {
        guard edgeAnim(start: start) == .none, let owner = edgeOwner(start: start) else { return false }
        func put(_ a: inout AnimPair) {
            if start { a.inAnim = .fade; a.inDur = length } else { a.outAnim = .fade; a.outDur = length }
        }
        switch owner {
        case .clip(let i): put(&clips[i].anim)
        case .stack(let k): put(&stacks[k].anim)
        }
        return true
    }
}

enum CutButtons {
    /// A clip narrower than this (points) on screen: no button on its cuts.
    static let minClipWidth = 44.0
    /// The drawn circle and the area that takes the tap.
    static let size = 24.0
    static let hitSize = 38.0
}
