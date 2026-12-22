import Foundation
enum EditorModel {
    static func clipHalves(_ c: Clip, at src: Double) -> (Clip, Clip)? {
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
