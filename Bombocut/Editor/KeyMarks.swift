import SwiftUI

/// The keyframes of a clip, a layer or a Stack as diamonds on the timeline (iOS 1.6 11). Each function has its own: the
/// ones being edited (the open panel's, Transform without one) are full, the others small and quiet. Keyframes of two
/// functions at the same moment stand next to each other, so both can be seen and tapped.
struct KeyMark: Identifiable {
    let key: Keyframe
    /// Its middle, points from the start of the block.
    let x: CGFloat
    let full: Bool
    var id: UUID { key.id }

    /// In drawing order: the quiet ones first. `side`: how far one steps aside.
    static func all(_ keys: [Keyframe], editing: KeyGroup, side: CGFloat, x: (Keyframe) -> CGFloat) -> [KeyMark] {
        guard !keys.isEmpty else { return [] }
        let full = keys.filter { $0.group == editing }.map { KeyMark(key: $0, x: x($0), full: true) }
        var quiet: [KeyMark] = []
        for k in keys where k.group != editing {
            let at = x(k)
            func taken(_ p: CGFloat) -> Bool { full.contains { abs($0.x - p) < 2 } || quiet.contains { abs($0.x - p) < 2 } }
            let place = [at, at + side, at - side].first { !taken($0) } ?? at
            quiet.append(KeyMark(key: k, x: place, full: false))
        }
        return quiet + full
    }
}
