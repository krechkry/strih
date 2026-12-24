import SwiftUI
@testable import Bombocut

extension Session {
    func slip(_ ids: Set<UUID>, by d: Double) {
        guard abs(p.slipRoom(ids).clamp(d)) > 1e-6 else { return }
        arrange(Tool.slip.name) { $0.slip(ids, by: d) }
    }
    /// An adjustment layer at the playhead, over everything that is there: colors, filters and effects for more clips at once.
    func addLayer() {
        // (over the marked part when there is one)
        let r = part, t = r?.lowerBound ?? stage.grid(min(stage.time, max(0, p.duration - 0.5))), long = r?.long ?? min(Defaults.layerLength, max(0.5, p.duration - t)), id = UUID()
        let ok = change(Tool.layer.name, still: true) { q in
            var o = Overlay(kind: .adjustment, start: t, duration: long)
            o.id = id
            q.placeNewOverlay(&o)
            q.overlays.append(o)
            q.sortIn([id])
        }
        if ok { stage.pause(); picked = [id]; point(.adjust); if let r { come(into: r); sayOver(r, L("The adjustment layer", "Vrstva úprav")) } }
    }
    /// Only adjustment layers are selected: they have no picture of their own to move, crop or mask.
    var picksLayer: Bool { let some = p.overlays.filter { picked.contains($0.id) }; return !some.isEmpty && some.count == picked.count && some.allSatisfy(\.isAdjustment) }
}

extension TimelineView.Thing {
    func slipped(by d: Double) -> Self {
        switch self { case .clip(let c): .clip(c.slipped(by: d)); case .sound(let a): .sound(a.slipped(by: d)); default: self }
    }
}

/// Says on the timeline that Slip is on, a click on it ends it.
final class SlipPill: CALayer {
    private let label = CATextLayer()
    override init() {
        super.init()
        actions = Box.still
        cornerRadius = 5
        isHidden = true
        label.actions = Box.still
        label.fontSize = 11.5
        label.font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        label.alignmentMode = .center
        addSublayer(label)
    }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }
    /// `at`: its right top corner.
    func show(_ at: CGPoint, over: Bool, scale: CGFloat) {
        let text = L("Slip: drag inside a clip, it stays and its content moves  ✕", "Slip: táhni uvnitř klipu, zůstane na místě a posune se obsah  ✕"), w = ceil((text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11.5, weight: .semibold)]).width) + 18
        frame = CGRect(x: at.x - w, y: at.y, width: w, height: 20)
        backgroundColor = (over ? Ink.nsLime.blended(withFraction: 0.25, of: .white) ?? Ink.nsLime : Ink.nsLime).cgColor
        label.contentsScale = scale
        label.string = text
        label.foregroundColor = Ink.nsOnLime.cgColor
        label.frame = CGRect(x: 0, y: 2.5, width: w, height: 16)
    }

    /// Two arrows inside a clip, white with a dark edge.
    static let cursor: NSCursor = {
        let size = NSSize(width: 26, height: 20)
        let image = NSImage(size: size, flipped: false) { _ in
            let p = NSBezierPath()
            for x in [3.0, 23] { p.move(to: NSPoint(x: x, y: 3)); p.line(to: NSPoint(x: x, y: 17)) }
            p.move(to: NSPoint(x: 7, y: 10)); p.line(to: NSPoint(x: 19, y: 10))
            for (x, d) in [(7.0, 3.5), (19, -3.5)] { p.move(to: NSPoint(x: x + d, y: 13.5)); p.line(to: NSPoint(x: x, y: 10)); p.line(to: NSPoint(x: x + d, y: 6.5)) }
            p.lineCapStyle = .round
            p.lineJoinStyle = .round
            NSColor.black.setStroke(); p.lineWidth = 4.5; p.stroke()
            NSColor.white.setStroke(); p.lineWidth = 1.8; p.stroke()
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: 13, y: 10))
    }()
}
