import AppKit
@testable import Bombocut

/// The heads of the tracks: a stripe of color and a name by what is on the track, nothing else. The switches come under
/// the mouse, those that are on stay in sight. A double click on the name changes it, the edge of a head its height.
final class TrackHeads: NSView, NSViewToolTipOwner, NSTextFieldDelegate {
    let s: Session
    weak var timeline: TimelineView?
    private var rows: [TimelineView.Row] = [], tops: [CGFloat] = [], split: CGFloat = 0, roof: CGFloat = 0, held = false
    private var spots: [Spot] = [], tips: [NSView.ToolTipTag: String] = [:], tipped: [Tip] = [], heard: [Element] = []
    private struct Tip: Equatable { var frame: CGRect, text: String }
    /// The track under the mouse, and the one whose height can be taken there.
    private var over: String?, edge: String?
    private var pull: (key: String, up: Bool, from: CGFloat, was: CGFloat)?
    private var field: NSTextField?, naming: String?
    init(_ s: Session) { self.s = s; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }

    enum Button: Equatable { case words(Int), track(Project.Switch) }
    struct Spot { var row: Int, frame: CGRect, button: Button, on: Bool, name: String }

    func show(_ r: [TimelineView.Row], top: [CGFloat], split: CGFloat, roof: CGFloat, held: Bool) {
        (rows, tops, self.split, self.roof, self.held) = (r, top, split, roof, held)
        spots = made()
        // (AppKit doesn't hold on to who answers for a tool tip: a text given here would be gone before it is read)
        let new = spots.map { Tip(frame: $0.frame.intersection(side($0.row)), text: $0.name) }
            + rows.indices.map { Tip(frame: CGRect(x: 10, y: tops[$0], width: Self.first(rows[$0].kind) - 12, height: rows[$0].h).intersection(side($0)), text: L("\(rows[$0].name): a double click renames it", "\(rows[$0].name): dvojklik přejmenuje")) }
        if new != tipped {
            removeAllToolTips()
            tipped = new
            tips = Dictionary(new.filter { !$0.frame.isEmpty }.map { (addToolTip($0.frame, owner: self, userData: nil), $0.text) }) { $1 }
        }
        if let k = naming { if let n = rows.firstIndex(where: { $0.kind.key == k }) { field?.frame = place(n) } else { stopNaming() } }
        needsDisplay = true
    }
    func view(_ v: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData: UnsafeMutableRawPointer?) -> String { tips[tag] ?? "" }

    /// The part of the head where a track of this side is seen.
    private func side(_ n: Int) -> CGRect {
        rows[n].kind.isSound ? CGRect(x: 0, y: split + 1, width: bounds.width, height: max(0, bounds.height - split - 1)) : CGRect(x: 0, y: roof, width: bounds.width, height: max(0, split - 1 - roof))
    }
    /// The middle of what is seen of a head, for its name and switches.
    private func mid(_ n: Int) -> CGFloat {
        let a = max(tops[n], side(n).minY), b = min(tops[n] + rows[n].h, side(n).maxY)
        return b - a >= 16 ? (a + b) / 2 : a > tops[n] ? b - 8 : a + 8
    }
    /// Only a strip of it can be seen: too little for a name.
    private func isSliver(_ n: Int) -> Bool { min(tops[n] + rows[n].h, side(n).maxY) - max(tops[n], side(n).minY) < 12 }
    private static let wide: CGFloat = 18
    /// Where the switches begin: every kind of them has its own column, on all tracks the same.
    private static func first(_ k: TimelineView.Kind) -> CGFloat { TimelineView.head - 6 - wide * CGFloat(k.isPic ? 4 : k.isSound ? 3 : 1) }

    private func made() -> [Spot] {
        rows.enumerated().flatMap { n, r -> [Spot] in
            let t = r.name, x = Self.first(r.kind), high = min(18, r.h)
            func place(_ k: Int) -> CGRect { CGRect(x: x + CGFloat(k) * Self.wide, y: mid(n) - high / 2, width: Self.wide, height: high) }
            if case .words(let k) = r.kind {
                let off = s.p.captionTracks.indices.contains(k) && s.p.captionTracks[k].isOff
                return [Spot(row: n, frame: place(0), button: .words(k), on: off, name: off ? L("Show the track \(t)", "Ukázat stopu \(t)") : L("Hide the track \(t)", "Skrýt stopu \(t)"))]
            }
            return (r.kind.isPic ? [.hidden, .silent, .alone, .locked] : [Project.Switch.silent, .alone, .locked]).enumerated().map { k, w in
                let on = s.p.isOn(w, r.kind.key)
                let name = switch w {
                case .hidden: on ? L("Show the track \(t)", "Ukázat stopu \(t)") : L("Hide the track \(t)", "Skrýt stopu \(t)")
                case .silent: on ? L("Sound of the track \(t) on", "Zapnout zvuk stopy \(t)") : L("Mute the track \(t)", "Ztlumit stopu \(t)")
                case .alone: on ? L("Play everything again", "Hrát zase všechno") : L("Play only the track \(t)", "Hrát jen stopu \(t)")
                case .locked: on ? L("Unlock the track \(t)", "Odemknout stopu \(t)") : L("Lock the track \(t): nothing on it moves", "Zamknout stopu \(t): nic se na ní nepohne")
                }
                return Spot(row: n, frame: place(k), button: .track(w), on: on, name: name)
            }
        }
    }
    private func isSeen(_ b: Spot) -> Bool { b.on || rows[b.row].kind.key == over }

    // MARK: Drawing

    override func draw(_ dirty: NSRect) {
        Ink.nsBack.setFill()
        bounds.fill()
        for n in rows.indices where !side(n).intersection(CGRect(x: 0, y: tops[n], width: bounds.width, height: rows[n].h)).isEmpty {
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: side(n)).addClip()
            head(n)
            NSGraphicsContext.restoreGraphicsState()
        }
        // the line between pictures and sounds, with something to take it by
        (held ? Ink.nsPick : Ink.nsDivide).setFill()
        CGRect(x: 0, y: split - (held ? 1.5 : 0.5), width: bounds.width, height: held ? 3 : 1).fill()
        (held ? Ink.nsPick : Ink.nsFaint).setFill()
        NSBezierPath(roundedRect: CGRect(x: bounds.midX - 13, y: split - 2, width: 26, height: 4), xRadius: 2, yRadius: 2).fill()
        Ink.nsPanel.setFill()
        CGRect(x: 0, y: 0, width: bounds.width, height: TimelineView.ruler).fill()
        Ink.nsLine.setFill()
        CGRect(x: 0, y: TimelineView.ruler - 1, width: bounds.width, height: 1).fill(using: .sourceOver)
        CGRect(x: bounds.width - 1, y: 0, width: 1, height: bounds.height).fill(using: .sourceOver)
    }

    private func head(_ n: Int) {
        let r = rows[n], f = CGRect(x: 4, y: tops[n], width: bounds.width - 5, height: r.h), own = spots.filter { $0.row == n }
        let off = own.contains { $0.on && [.words(r.kind.lane), .track(.hidden), .track(.silent)].contains($0.button) }
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: f, xRadius: 5, yRadius: 5).addClip()
        Ink.nsPanel.withAlphaComponent(r.locked ? 0.4 : 1).setFill()
        f.fill(using: .sourceOver)
        (r.tint.map(Ink.mark) ?? Ink.nsRaised).withAlphaComponent(off || r.locked ? 0.45 : 1).setFill()
        CGRect(x: f.minX, y: f.minY, width: 4, height: f.height).fill(using: .sourceOver)
        NSGraphicsContext.restoreGraphicsState()
        if edge == r.kind.key || pull?.key == r.kind.key {
            Ink.nsPick.setFill()
            CGRect(x: 4, y: r.kind.isSound ? f.maxY - 2 : f.minY, width: f.width, height: 2).fill()
        }
        guard !isSliver(n) else { return }
        for b in own where isSeen(b) { icon(b) }
        guard naming != r.kind.key else { return }
        let end = own.first(where: isSeen)?.frame.minX ?? bounds.width - 4
        let look: [NSAttributedString.Key: Any] = [.font: Self.font, .foregroundColor: off ? Ink.nsFaint : Ink.nsText], t = Self.short(r.name, end - 17, look)
        (t as NSString).draw(at: CGPoint(x: 15, y: mid(n) - 7.5), withAttributes: look)
    }
    private static let font = NSFont.systemFont(ofSize: 12, weight: .medium)
    /// A name in the room it has. The number at its end stays: it tells two tracks of the same kind apart.
    private static func short(_ name: String, _ room: CGFloat, _ look: [NSAttributedString.Key: Any]) -> String {
        func fits(_ t: String) -> Bool { (t as NSString).size(withAttributes: look).width <= room }
        guard !fits(name) else { return name }
        let last = name.split(separator: " ").last.flatMap { Int($0) }.map { " \($0)" } ?? ""
        var body = String(name.dropLast(last.count))
        while !body.isEmpty, !fits(body + "…" + last) { body.removeLast() }
        return body.isEmpty ? String(last.dropFirst()) : body.trimmingCharacters(in: .whitespaces) + "…" + last
    }
    private func icon(_ b: Spot) {
        let (name, tint): (String, NSColor) = switch b.button {
        case .words, .track(.hidden): (b.on ? "eye.slash.fill" : "eye", b.on ? Ink.nsWarn : Ink.nsSoft)
        case .track(.silent): (b.on ? "speaker.slash.fill" : "speaker.wave.2.fill", b.on ? Ink.nsWarn : Ink.nsSoft)
        case .track(.alone): ("headphones", b.on ? Ink.nsPick : Ink.nsSoft)
        case .track(.locked): (b.on ? "lock.fill" : "lock.open", b.on ? Ink.nsPick : Ink.nsSoft)
        }
        let c = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .medium).applying(.init(paletteColors: [tint, tint, tint]))
        guard let i = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(c) else { return }
        i.draw(in: CGRect(x: b.frame.midX - i.size.width / 2, y: b.frame.midY - i.size.height / 2, width: i.size.width, height: i.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    // MARK: The mouse

    /// The mouse is there, or isn't over the heads at all.
    func point(_ at: CGPoint?) {
        guard pull == nil else { return }
        let on = at.flatMap(row), e = at.flatMap(edge)
        if on.map({ rows[$0].kind.key }) != over || e != edge { over = on.map { rows[$0].kind.key }; edge = e; needsDisplay = true }
        guard let at else { return }
        if e != nil || timeline?.isLine(at.y) == true { NSCursor.resizeUpDown.set() } else if button(at) != nil { NSCursor.pointingHand.set() } else { NSCursor.arrow.set() }
    }
    private func row(_ at: CGPoint) -> Int? { rows.indices.first { side($0).contains(at) && at.y >= tops[$0] && at.y < tops[$0] + rows[$0].h } }
    private func button(_ at: CGPoint) -> Spot? { spots.first { side($0.row).contains(at) && $0.frame.contains(at) } }
    /// The edge of a head that is away from the line: pictures grow up from it, sounds down, so the edge follows the mouse.
    private func edge(_ at: CGPoint) -> String? {
        guard timeline?.isLine(at.y) != true else { return nil }
        return rows.indices.first { n in
            let r = rows[n], y = r.kind.isSound ? tops[n] + r.h : tops[n]
            guard r.kind.isPic || r.kind.isSound, side(n).contains(at) else { return false }
            return r.kind.isSound ? at.y >= y - 3 && at.y <= y + 4 : at.y >= y - 4 && at.y <= y + 3
        }.map { rows[$0].kind.key }
    }

    override func mouseDown(with e: NSEvent) {
        let at = convert(e.locationInWindow, from: nil)
        // (the ruler and the line go to the timeline, with everything that follows)
        guard !e.modifierFlags.contains(.control), at.y >= roof, timeline?.isLine(at.y) != true else { return super.mouseDown(with: e) }
        stopNaming()
        if let k = edge(at), let r = rows.first(where: { $0.kind.key == k }) {
            if e.clickCount == 2 { timeline?.set(k, high: nil) } else { pull = (k, !r.kind.isSound, at.y, r.h) }
            return needsDisplay = true
        }
        if let b = button(at) { return go(b) }
        if e.clickCount == 2, let n = row(at) { rename(n) }
    }
    override func mouseDragged(with e: NSEvent) {
        guard let q = pull else { return super.mouseDragged(with: e) }
        let d = convert(e.locationInWindow, from: nil).y - q.from
        if abs(d) > 1 { timeline?.set(q.key, high: Double(q.was + (q.up ? -d : d))) }
    }
    override func mouseUp(with e: NSEvent) {
        guard pull != nil else { return super.mouseUp(with: e) }
        pull = nil
        point(convert(e.locationInWindow, from: nil))
        needsDisplay = true
    }
    private func go(_ b: Spot) {
        switch b.button {
        case .words(let k): s.change(b.on ? L("Show captions", "Ukázat titulky") : L("Hide captions", "Skrýt titulky"), settled: true) { if $0.captionTracks.indices.contains(k) { $0.captionTracks[k].disabled = $0.captionTracks[k].isOff ? nil : true } }
        case .track(let w): s.flip(w, rows[b.row].kind.key)
        }
    }

    override func menu(for e: NSEvent) -> NSMenu? {
        let at = convert(e.locationInWindow, from: nil), m = NSMenu()
        stopNaming()
        guard let n = row(at) else { return nil }
        let r = rows[n], key = r.kind.key
        m.addItem(ClosureItem(L("Rename the track", "Přejmenovat stopu")) { [weak self] in self?.rename(key) })
        if s.p.tracks?.names[key] != nil { m.addItem(ClosureItem(L("Name it by what is on it", "Pojmenovat podle obsahu")) { [s] in s.call(track: key, nil) }) }
        m.addItem(.separator())
        for b in spots where b.row == n { m.addItem(ClosureItem(b.name) { [weak self] in self?.go(b) }) }
        m.addItem(.separator())
        if s.heights[key] != nil { m.addItem(ClosureItem(L("Usual height of this track", "Výchozí výška téhle stopy")) { [weak self] in self?.timeline?.set(key, high: nil) }) }
        m.addItem(ClosureItem(Act.evenTracks.title) { Act.evenTracks.run() })
        return m
    }

    // MARK: The name

    private func place(_ n: Int) -> CGRect { CGRect(x: 12, y: mid(n) - 8.5, width: bounds.width - 18, height: 17) }
    private func rename(_ key: String) { if let n = rows.firstIndex(where: { $0.kind.key == key }) { rename(n) } }
    private func rename(_ n: Int) {
        stopNaming()
        let f = NSTextField(string: rows[n].name)
        f.font = Self.font
        f.isBordered = false
        f.backgroundColor = Ink.nsBack
        f.textColor = Ink.nsText
        f.focusRingType = .none
        f.usesSingleLineMode = true
        f.cell?.isScrollable = true
        f.setAccessibilityLabel(L("Name of the track", "Jméno stopy"))
        f.delegate = self
        f.frame = place(n)
        (field, naming) = (f, rows[n].kind.key)
        addSubview(f)
        needsDisplay = true
        window?.makeFirstResponder(f)   // (that selects all of it)
    }
    func control(_ c: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        guard sel == #selector(cancelOperation(_:)) else { return false }
        naming = nil   // (nothing is written)
        window?.makeFirstResponder(superview)
        return true
    }
    func controlTextDidEndEditing(_ n: Notification) {
        guard let f = field else { return }
        let key = naming, name = f.stringValue
        (field, naming) = (nil, nil)
        let back = window?.firstResponder === f.currentEditor() || window?.firstResponder === window
        f.removeFromSuperview()
        if back { window?.makeFirstResponder(superview) }
        needsDisplay = true
        // (left as it was it isn't a name by hand)
        if let key, let r = rows.first(where: { $0.kind.key == key }), name.trimmingCharacters(in: .whitespaces) != r.name { s.call(track: key, name) }
    }
    private func stopNaming() { if field != nil { window?.makeFirstResponder(superview) } }

    // MARK: For those who can't see it

    private final class Element: NSAccessibilityElement {
        var go: () -> Void = {}
        override func accessibilityPerformPress() -> Bool { go(); return true }
    }
    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityChildren() -> [Any]? {
        let all: [(CGRect, String, Bool, () -> Void)] = rows.indices.map { n in (CGRect(x: 10, y: tops[n], width: 60, height: rows[n].h), rows[n].name, false, { [weak self] in self?.rename(n) }) }
            + spots.map { b in (b.frame, b.name, true, { [weak self] in self?.go(b) }) }
        // the same ones every time: nobody else holds on to them, and VoiceOver would lose the one it stands on
        if heard.count != all.count { heard = all.map { _ in Element() } }
        return zip(all, heard).map { b, e -> Any in
            e.setAccessibilityRole(b.2 ? .button : .staticText)
            e.setAccessibilityLabel(b.1)
            e.setAccessibilityParent(self)
            e.setAccessibilityFrame(window?.convertToScreen(convert(b.0, to: nil)) ?? .zero)
            e.go = b.3
            return e
        } + (field.map { [$0] } ?? [])
    }
}
