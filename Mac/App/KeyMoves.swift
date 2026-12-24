import AppKit
@testable import Bombocut

// Keyframes in the hand: moved in time on their clips, several of them together.

extension Session {
    /// The picked keyframes that are still there.
    var keysInHand: Set<UUID> { pickedKeys.isEmpty ? [] : Set(p.marks(of: pickedKeys).map(\.mark.id)) }

    func removePickedKeys() {
        let some = p.marks(of: pickedKeys).map { ($0.owner, $0.mark.id) }
        pickedKeys = []
        guard !some.isEmpty else { return }
        change(some.count == 1 ? L("Remove a keyframe", "Smazat keyframe") : L("Remove keyframes", "Smazat keyframy"), still: true) { q in for (id, k) in some { q.removeKey(id, k) } }
    }
    func moveKeys(_ keys: Set<UUID>, by d: Double) {
        guard abs(p.keyRoom(keys).clamp(d)) > 1e-6 else { return }
        change(keys.count == 1 ? L("Move a keyframe", "Posunout keyframe") : L("Move keyframes", "Posunout keyframy"), still: true) { $0.moveKeys(keys, by: d) }
    }

    /// The right button on a keyframe.
    func keyMenu(_ owner: UUID) -> NSMenu {
        let m = NSMenu(), n = keysInHand.count
        m.addItem(ClosureItem(n > 1 ? L("Delete these keyframes", "Smazat tyhle keyframy") : L("Delete the keyframe", "Smazat keyframe")) { [self] in removePickedKeys() })
        let all = ClosureItem(L("Select all keyframes of the clip", "Vybrat všechny keyframy klipu")) { [self] in pickedKeys = Set(p.keyMarks(owner).map(\.id)) }
        all.can = { [self] in p.keyMarks(owner).count > keysInHand.count }
        m.addItem(all)
        m.addItem(.separator())
        let show = ClosureItem(Act.allKeys.title) { Act.allKeys.run() }
        show.on = { Act.allKeys.isOn }
        m.addItem(show)
        return m
    }
}
