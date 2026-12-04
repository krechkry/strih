import Foundation

/// The transitions as they are right now, for the preview: a slider in the Transition panel changes the look
/// (Flash Mask glow, motion blur, snappiness...) while it moves, without building the video again. The built
/// video keeps the cut's timing (where and how long); only its look is read from here. Never in exports.
final class CutLive: @unchecked Sendable {
    static let shared = CutLive()
    private let lock = NSLock()
    private var cuts: [UUID: CutTransition] = [:]

    /// Every clip's cut (keyed by the clip coming in).
    func update(_ clips: [Clip]) {
        var map: [UUID: CutTransition] = [:]
        for c in clips { if let cut = c.cut { map[c.id] = cut } }
        lock.lock()
        cuts = map
        lock.unlock()
    }

    /// `built` with the current look of the cut into `clipID`, when it is still the same kind of transition.
    func live(_ built: CutTransition, into clipID: UUID, preview: Bool) -> CutTransition {
        guard preview else { return built }
        lock.lock()
        let now = cuts[clipID]
        lock.unlock()
        guard let now, now.kind == built.kind, now.style?.kind == built.style?.kind else { return built }
        var out = built
        out.style = now.style
        out.snap = now.snap
        out.shutter = now.shutter
        return out
    }
}
