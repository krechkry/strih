import AppKit
import SwiftUI
@testable import Bombocut

extension Session {
    // MARK: The frames at a cut

    func show(_ k: Peek) {
        guard k != peek else { return }
        peek = k
    }

    func shape(_ w: Double, _ h: Double) { change(L("Shape", "Tvar videa")) { $0.canvas = Canvas(ratioW: w, ratioH: h) } }

    // MARK: Footage from the panel

    func putPicked(_ how: Put) {
        let some = laid(true).filter { shelfPick.contains($0.file) }
        guard !some.isEmpty else { return }
        put(some, at: stage.time, how: how)
    }

    // MARK: Menus

    func openItem(_ id: UUID) {
        for (k, t) in p.captionTracks.enumerated() where t.cues.contains(where: { $0.id == id }) { tab = .captions; picked = [id]; track = k; return }
        picked = [id]
    }
}
