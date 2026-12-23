import AVFoundation
import SwiftUI
@testable import Bombocut

/// The player's picture. What can be moved with the mouse in it (texts, captions, a layer) is in `Handles`.
struct StageHost: NSViewRepresentable {
    let s: Session, picture: CGRect
    func makeNSView(context: Context) -> StageView { StageView(s) }
    func updateNSView(_ v: StageView, context: Context) { v.picture = picture }
}

final class StageView: NSView {
    let s: Session
    var picture = CGRect.zero { didSet { if picture != oldValue { needsLayout = true } } }
    init(_ s: Session) {
        self.s = s
        super.init(frame: .zero)
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        for d in s.stage.deck { layer!.insertSublayer(d.layer, at: 0) }
        needsLayout = true
    }
    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for d in s.stage.deck where d.layer.superlayer === layer { d.layer.frame = picture }
        CATransaction.commit()
    }
}
