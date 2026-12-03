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

enum CutButtons {
    /// A clip narrower than this (points) on screen: no button on its cuts.
    static let minClipWidth = 44.0
    /// The drawn circle and the area that takes the tap.
    static let size = 24.0
    static let hitSize = 38.0
}
