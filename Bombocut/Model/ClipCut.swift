import Foundation

extension Clip {
    /// The clip cut in two at source time `src` (nil when either piece would be too short).
    func halves(at src: Double) -> (Clip, Clip)? {
        let c = self
        guard src - c.inPoint > 0.05, c.outPoint - src > 0.05 else { return nil }
        var a = c, b = c
        a.outPoint = src
        b.id = UUID()
        b.inPoint = src
        // the cut in stays with the first piece; the clip's in / out animations stay at its ends
        b.cut = nil
        a.anim.outAnim = .none
        b.anim.inAnim = .none
        // the sound fades stay at the outer ends
        a.fadeOut = 0
        b.fadeIn = 0
        if c.hasCurve {
            let u = (src - c.inPoint) / (c.outPoint - c.inPoint)
            a.speedCurve = c.subCurve(0, u)
            b.speedCurve = c.subCurve(u, 1)
        }
        return (a, b)
    }
}
