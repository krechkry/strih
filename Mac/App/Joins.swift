import AppKit
import SwiftUI
@testable import Bombocut

// Transitions on the timeline: a band across the cut exactly as long as the transition is, its edges in the hand, and
// what the right button offers on a cut.

extension JoinPull {
    /// What stops it at the longest it can be now.
    @MainActor var whyNoLonger: String? {
        for leading in [true, false] { if let s = pulled(leading: leading, 5, frame: 0.02).stop { return why(s, leading: leading) } }
        return nil
    }
    /// Why it can't be longer, said at the mouse.
    @MainActor func why(_ s: Stop, leading: Bool) -> String {
        switch s {
        case .most: L("\(most.secs) is the longest it can be", "Nejdelší může být \(most.secs)")
        case .short: L("The clip is too short for a longer one", "Na delší přechod je klip krátký")
        case .footage:
            leading ? L("\(Files.name(joint.after.mediaFile)) has nothing more before the cut", "\(Files.name(joint.after.mediaFile)) už před střihem nic nemá")
                : L("\(Files.name(joint.before.mediaFile)) has nothing more after the cut", "\(Files.name(joint.before.mediaFile)) už za střihem nic nemá")
        }
    }
}

extension Session {
    private static let lastKey = "macLastCut"
    /// The transition put on a cut the last time, the first one is a crossfade.
    static var lastCut: CutTransition { UserDefaults.standard.string(forKey: lastKey).map(CutTransition.init(key:)) ?? CutTransition(key: "fade") }
    static func used(_ c: CutTransition) { UserDefaults.standard.set(c.key, forKey: lastKey) }

    /// Another kind as long as the one that is there.
    private func swapped(_ c: CutTransition, _ old: CutTransition?) -> CutTransition {
        guard let old else { return c }
        var n = c
        n.duration = c.kind == .smooth && c.style == nil ? min(old.duration, 0.6) : old.duration
        return n
    }
    func lengthen(_ id: UUID, to d: Double) {
        guard var c = p.joints.first(where: { $0.id == id })?.cut else { return }
        c.duration = d
        c.handles = true
        let new = c
        arrange(L("Length of the transition", "Délka přechodu")) { try $0.setCut(id, new) }
        pickCut(before: id)
    }

    /// What can be done with a cut: a transition on it, or with the one that is there.
    func cutItems(_ j: Project.Joint) -> [NSMenuItem] {
        let id = j.id, old = j.cut
        func all(_ title: String) -> NSMenuItem {
            let top = NSMenuItem(title: title, action: nil, keyEquivalent: ""), m = NSMenu()
            for (n, g) in CutTransition.groups.enumerated() {
                if n > 0 { m.addItem(.separator()) }
                m.addItem(.sectionHeader(title: g.0))
                for c in g.1 {
                    let i = ClosureItem(c.name) { [self] in transition(swapped(c, old), at: id) }
                    i.on = { c.key == old?.key }
                    m.addItem(i)
                }
            }
            top.submenu = m
            return top
        }
        guard let old else {
            let fade = CutTransition(key: "fade"), last = Session.lastCut
            var out: [NSMenuItem] = [ClosureItem(L("Add a transition: \(fade.name)", "Přidat přechod: \(fade.name)")) { [self] in transition(fade, at: id) }]
            if last.key != fade.key { out.append(ClosureItem(L("Add a transition: \(last.name)", "Přidat přechod: \(last.name)")) { [self] in transition(last, at: id) }) }
            return out + [all(L("Other transitions", "Další přechody"))]
        }
        let long = NSMenuItem(title: L("Length", "Délka"), action: nil, keyEquivalent: ""), m = NSMenu(), pull = JoinPull(j)
        for d in [0.2, 0.3, 0.5, 0.8, 1, 1.5, 2, 3] {
            let i = ClosureItem(d.secs) { [self] in lengthen(id, to: d) }
            i.on = { abs(d - old.duration) < 0.03 }
            i.can = { pull?.fits(d) ?? false }
            m.addItem(i)
        }
        long.submenu = m
        return [.sectionHeader(title: L("Transition: \(old.name)", "Přechod: \(old.name)")), all(L("Change to", "Změnit na")), long,
                ClosureItem(L("This transition on all cuts", "Tenhle přechod na všechny střihy")) { [self] in transitionEverywhere(old) },
                ClosureItem(L("Delete the transition", "Smazat přechod")) { [self] in transition(nil, at: id) }]
    }
    /// All of them at the button on the cut.
    func cutMenu(_ j: Project.Joint) -> NSMenu {
        let m = NSMenu(), last = Session.lastCut, fade = CutTransition(key: "fade"), id = j.id
        for c in last.key == fade.key ? [fade] : [fade, last] { m.addItem(ClosureItem(c.name) { [self] in transition(c, at: id) }) }
        for g in CutTransition.groups {
            m.addItem(.sectionHeader(title: g.0))
            for c in g.1 where c.key != fade.key && c.key != last.key { m.addItem(ClosureItem(c.name) { [self] in transition(c, at: id) }) }
        }
        return m
    }
}

/// A transition as it lies on the cut: from where it starts to where it ends. The brighter half is the clip that comes.
final class JoinBand: CALayer {
    private let half = CAShapeLayer(), label = CATextLayer(), ring = CALayer(), grip = CALayer(), grip2 = CALayer()
    private var text = "", wide: CGFloat = 0
    static let fill = NSColor(srgbRed: 0.46, green: 0.33, blue: 0.86, alpha: 0.94), light = NSColor(srgbRed: 0.68, green: 0.57, blue: 1, alpha: 0.9)

    override init() {
        super.init()
        actions = Box.still
        cornerRadius = 4
        masksToBounds = true
        for l in [half, label, grip, grip2, ring] as [CALayer] { l.actions = Box.still; addSublayer(l) }
        half.fillColor = Self.light.cgColor
        label.alignmentMode = .center
        label.fontSize = 11
        label.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        label.foregroundColor = NSColor.white.cgColor
        label.shadowOpacity = 0.55
        label.shadowRadius = 1.5
        label.shadowOffset = .zero
        for g in [grip, grip2] { g.backgroundColor = NSColor.white.cgColor; g.cornerRadius = 1 }
        ring.cornerRadius = 4
        backgroundColor = Self.fill.cgColor
    }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ name: String, _ f: CGRect, picked: Bool, over: Bool, seen: ClosedRange<CGFloat>, scale: CGFloat) {
        frame = f
        let p = CGMutablePath()
        p.addLines(between: [CGPoint(x: 0, y: f.height), CGPoint(x: f.width, y: 0), CGPoint(x: f.width, y: f.height)])
        p.closeSubpath()
        half.path = p
        ring.frame = bounds
        ring.borderWidth = picked ? 2 : 1
        ring.borderColor = (picked ? NSColor(srgbRed: 0.894, green: 1, blue: 0.353, alpha: 1) : NSColor.white.withAlphaComponent(over ? 0.9 : 0.35)).cgColor
        // what the hand can take
        for (g, x) in [(grip, 3.5), (grip2, f.width - 5.5)] { g.isHidden = !(picked || over) || f.width < 22; g.frame = CGRect(x: x, y: f.height / 2 - 4, width: 2, height: 8) }
        if text != name {
            text = name
            label.string = name
            wide = ceil((name as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold)]).width)
        }
        label.contentsScale = scale
        // in the middle of what is in sight
        let a = max(0, seen.lowerBound - f.minX), b = min(f.width, seen.upperBound - f.minX)
        label.isHidden = b - a < wide + 18
        label.frame = CGRect(x: a, y: (f.height - 14) / 2, width: max(0, b - a), height: 15)
    }
}

/// On a picked cut without a transition: one press puts one there, the arrow has all of them.
final class JoinButton: CALayer {
    private let label = CATextLayer(), line = CALayer(), arrow = CAShapeLayer()
    static let arrowWidth: CGFloat = 20, high: CGFloat = 20
    static var title: String { L("+ Transition", "+ Přechod") }
    static var width: CGFloat { ceil((title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11.5, weight: .semibold)]).width) + 16 + arrowWidth }

    override init() {
        super.init()
        actions = Box.still
        cornerRadius = 5
        for l in [label, line, arrow] as [CALayer] { l.actions = Box.still; addSublayer(l) }
        label.fontSize = 11.5
        label.font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        label.alignmentMode = .center
        arrow.lineWidth = 1.6
        arrow.fillColor = nil
        arrow.lineCap = .round
        arrow.lineJoin = .round
        shadowOpacity = 0.4
        shadowRadius = 3
        shadowOffset = CGSize(width: 0, height: 1)
    }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }

    /// `small`: only a plus, all of them are under the right button then.
    func show(_ f: CGRect, small: Bool, over: Bool, scale: CGFloat) {
        frame = f
        let ink = Ink.nsOnLime
        backgroundColor = (over ? Ink.nsLime.blended(withFraction: 0.25, of: .white) ?? Ink.nsLime : Ink.nsLime).cgColor
        label.contentsScale = scale
        label.string = small ? "+" : Self.title
        line.isHidden = small
        arrow.isHidden = small
        label.foregroundColor = ink.cgColor
        label.frame = CGRect(x: 0, y: (f.height - 15) / 2, width: small ? f.width : f.width - Self.arrowWidth, height: 16)
        line.frame = CGRect(x: f.width - Self.arrowWidth, y: 4, width: 1, height: f.height - 8)
        line.backgroundColor = ink.withAlphaComponent(0.25).cgColor
        let m = CGPoint(x: f.width - Self.arrowWidth / 2, y: f.height / 2), p = CGMutablePath()
        p.addLines(between: [CGPoint(x: m.x - 3.5, y: m.y - 1.8), CGPoint(x: m.x, y: m.y + 1.8), CGPoint(x: m.x + 3.5, y: m.y - 1.8)])
        arrow.path = p
        arrow.strokeColor = ink.cgColor
    }
}
