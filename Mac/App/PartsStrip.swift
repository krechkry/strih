import AppKit
@testable import Bombocut

// The parts of the video (VideoParts.swift) in the window: a colored strip right under the ruler, over all tracks.
// It is there only when the video has parts. A click goes to the start of a part, a double click renames it, the edge
// between two moves with the mouse, the rest is in the menu under the right button.

extension VideoPart {
    /// The bar at its start is bright, the rest is only tinted, so the clips under it stay what is seen first.
    static func ink(_ n: Int) -> (bar: NSColor, back: NSColor) { inks[((n % colors) + colors) % colors] }
    private static let inks: [(bar: NSColor, back: NSColor)] = {
        let dark: [UInt32] = [0x8EC5FF, 0xC4A9FF, 0xF2CF66, 0xFF9EC4, 0x8FE0A4, 0xFFB27A, 0x74DDD8, 0xB4B4BC]
        let light: [UInt32] = [0x2F7FD0, 0x7A55D6, 0xB98900, 0xD0407F, 0x2E9A52, 0xD06A1C, 0x12908C, 0x77777F]
        func color(_ d: UInt32, _ l: UInt32, _ a: CGFloat) -> NSColor {
            func c(_ h: UInt32) -> NSColor { NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a) }
            let (dark, light) = (c(d), c(l))
            return NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light }
        }
        return zip(dark, light).map { (bar: color($0, $1, 1), back: color($0, $1, 0.27)) }
    }()
}

@MainActor
final class PartsStrip: NSView, NSTextFieldDelegate, NSViewToolTipOwner {
    static let high: CGFloat = 26, bar: CGFloat = 4, reach: CGFloat = 6
    private let s: Session
    private var ox: CGFloat = 0, px = 80.0
    /// A line through all tracks where an edge in the hand is (nil: none).
    var guide: ((Double?) -> Void)?

    private enum Spot: Equatable { case none, head, part(UUID), edge(UUID) }
    private enum Drag { case press(UUID), edge(UUID, from: CGFloat, moved: Bool) }
    private var drag: Drag?
    /// The parts as they are while an edge is in the hand.
    private var held: [VideoPart]?
    private var over: Spot = .none
    private let playhead = CALayer()
    private var field: NSTextField?, naming: UUID?
    /// Where the playhead was before the first click of a double click.
    private var before: Double?
    /// What each tool tip says. AppKit doesn't keep the owner of one, so the owner is the strip, never a text.
    private var tips: [NSView.ToolTipTag: String] = [:], tipped: [Tip] = []
    private struct Tip: Equatable { var frame: CGRect, text: String }

    init(_ s: Session) {
        self.s = s
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = true
        playhead.actions = Box.still
        s.stage.ticks.append { [weak self] _ in self?.putPlayhead() }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }

    private func x(_ t: Double) -> CGFloat { TimelineView.head + CGFloat(t * px) - ox }
    private func time(_ x: CGFloat) -> Double { Double(x - TimelineView.head + ox) / px }
    private var spans: [(part: VideoPart, end: Double)] {
        guard let held else { return s.p.partSpans }
        var p = s.p
        p.parts = held
        return p.partSpans
    }
    /// Where a part is on the strip, also the piece of it that is scrolled away.
    private func frame(_ part: VideoPart, _ end: Double) -> CGRect {
        let a = x(part.start)
        return CGRect(x: a, y: 2, width: max(2, x(end) - a - 1), height: Self.high - 4)
    }

    func show(ox: CGFloat, px: Double) {
        (self.ox, self.px) = (ox, px)
        needsDisplay = true
        putPlayhead()
        let room = CGRect(x: TimelineView.head, y: 0, width: 1e6, height: Self.high)
        let new = spans.map { Tip(frame: frame($0.part, $0.end).intersection(room), text: Self.words($0.part, $0.end)) }.filter { $0.frame.width > 1 }
        if new != tipped {
            removeAllToolTips()
            tips = Dictionary(new.map { (addToolTip($0.frame, owner: self, userData: nil), $0.text) }, uniquingKeysWith: { a, _ in a })
            tipped = new
        }
        setAccessibilityLabel(L("Video parts", "Části videa") + ": " + spans.map { Self.words($0.part, $0.end) }.joined(separator: "; "))
        if let id = naming { if let f = field, let q = spans.first(where: { $0.part.id == id }) { f.frame = place(q.part, q.end); ground(f, q.part, q.end) } else { stopNaming() } }
        if let id = s.newPart, s.p.parts?.contains(where: { $0.id == id }) == true {
            s.newPart = nil
            DispatchQueue.main.async { MainActor.assumeIsolated { self.rename(id) } }
        }
    }
    func view(_ v: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData: UnsafeMutableRawPointer?) -> String { tips[tag] ?? "" }
    private static func words(_ p: VideoPart, _ end: Double) -> String { "\(p.name)  \(p.start.clock) - \(end.clock)" }

    private func putPlayhead() {
        if playhead.superlayer == nil { layer?.addSublayer(playhead) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let h = x(s.stage.time).rounded()
        playhead.frame = CGRect(x: h - 0.75, y: 0, width: 1.5, height: Self.high)
        effectiveAppearance.performAsCurrentDrawingAppearance { playhead.backgroundColor = Ink.nsPick.cgColor }
        playhead.isHidden = h < TimelineView.head
        CATransaction.commit()
    }

    override func draw(_ dirty: NSRect) {
        Ink.nsBack.setFill()
        bounds.fill()
        let font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        let cut = NSMutableParagraphStyle()
        cut.lineBreakMode = .byTruncatingTail
        (L("Video parts", "Části videa") as NSString).draw(at: CGPoint(x: 11, y: Self.high / 2 - 7), withAttributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: Ink.nsSoft])
        Ink.nsLine.setFill()
        CGRect(x: TimelineView.head - 1, y: 0, width: 1, height: Self.high).fill(using: .sourceOver)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        CGRect(x: TimelineView.head, y: 0, width: bounds.width - TimelineView.head, height: Self.high).clip()
        for (part, end) in spans {
            let f = frame(part, end), ink = VideoPart.ink(part.color)
            guard f.maxX > TimelineView.head, f.minX < bounds.width else { continue }
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: f, xRadius: 4, yRadius: 4).addClip()
            ink.back.setFill()
            f.fill(using: .sourceOver)
            if over == .part(part.id) { Ink.nsText.withAlphaComponent(0.07).setFill(); f.fill(using: .sourceOver) }
            ink.bar.setFill()
            CGRect(x: f.minX, y: f.minY, width: over == .edge(part.id) ? Self.bar + 2 : Self.bar, height: f.height).fill()
            // the name stays in sight when the start of the part is scrolled away
            let from = max(f.minX + Self.bar, TimelineView.head) + 6, room = f.maxX - 5 - from
            if room > 12, naming != part.id {
                (part.name as NSString).draw(in: CGRect(x: from, y: f.midY - 7.5, width: room, height: 16), withAttributes: [.font: font, .foregroundColor: Ink.nsText, .paragraphStyle: cut])
            }
            NSGraphicsContext.restoreGraphicsState()
        }
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true; putPlayhead() }

    // MARK: Under the mouse

    private func spot(_ at: CGPoint) -> Spot {
        guard at.x >= TimelineView.head else { return .head }
        let all = spans
        // of a short part something stays to click on
        for (k, q) in all.enumerated() where k > 0 || q.part.start > 0 {
            let room = min(frame(q.part, q.end).width, k > 0 ? frame(all[k - 1].part, all[k - 1].end).width : 100)
            if abs(at.x - x(q.part.start)) <= max(2, min(Self.reach, room / 4)) { return .edge(q.part.id) }
        }
        return all.first { frame($0.part, $0.end).contains(CGPoint(x: at.x, y: Self.high / 2)) }.map { .part($0.part.id) } ?? .none
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func cursorUpdate(with e: NSEvent) { point(e) }
    override func mouseMoved(with e: NSEvent) { point(e) }
    override func mouseExited(with e: NSEvent) { NSCursor.arrow.set(); setOver(.none) }
    private func setOver(_ q: Spot) { if over != q { over = q; needsDisplay = true } }
    private func point(_ e: NSEvent) {
        guard drag == nil else { return }
        let q = spot(convert(e.locationInWindow, from: nil))
        switch q {
        case .edge: NSCursor.resizeLeftRight.set()
        case .part: NSCursor.pointingHand.set()
        default: NSCursor.arrow.set()
        }
        setOver(q)
    }

    override func mouseDown(with e: NSEvent) {
        if e.modifierFlags.contains(.control) { return super.mouseDown(with: e) }   // (that is the menu)
        window?.makeFirstResponder(superview)
        let at = convert(e.locationInWindow, from: nil)
        switch spot(at) {
        // (of a very short part there is only the edge to click on)
        case .edge(let id): if e.clickCount == 2 { rename(id) } else { drag = .edge(id, from: at.x, moved: false) }
        case .part(let id):
            if e.clickCount == 2 { if let t = before { s.stage.seek(t) }; rename(id) } else { drag = .press(id) }
        default: break
        }
    }
    override func mouseDragged(with e: NSEvent) {
        guard case .edge(let id, let from, let moved) = drag, s.export?.running != true else { return }
        let at = convert(e.locationInWindow, from: nil)
        guard moved || abs(at.x - from) > 2, let was = s.p.parts?.first(where: { $0.id == id }) else { return }
        drag = .edge(id, from: from, moved: true)
        var t = was.start + Double(at.x - from) / px, caught = false
        if s.snapping, !e.modifierFlags.contains(.command), let c = catches.min(by: { abs($0 - t) < abs($1 - t) }), abs(c - t) * px < 8 { t = c; caught = true }
        var p = s.p
        p.movePart(id, to: caught ? t : s.stage.grid(t))
        held = p.parts
        guide?(p.parts?.first { $0.id == id }?.start)
        show(ox: ox, px: px)
    }
    override func mouseUp(with e: NSEvent) {
        defer { drag = nil; held = nil; guide?(nil); show(ox: ox, px: px) }
        switch drag {
        case .press(let id):
            guard spot(convert(e.locationInWindow, from: nil)) == .part(id), let q = s.p.parts?.first(where: { $0.id == id }) else { return }
            s.stage.pause()
            before = s.stage.time
            s.stage.seek(q.start)
        case .edge(let id, _, true):
            guard let t = held?.first(where: { $0.id == id })?.start else { return }
            s.change(L("Move the edge of a part", "Posunout hranici části"), settled: true) { $0.movePart(id, to: t) }
        default: break
        }
    }
    /// Where an edge catches: cuts and edges of everything, the playhead.
    private var catches: [Double] {
        let p = s.p
        return p.cutTimes + p.picture.all.flatMap { [$0.start, $0.end] } + p.audio.flatMap { [$0.start, $0.end] } + [s.stage.time]
    }

    // MARK: The menu

    override func menu(for e: NSEvent) -> NSMenu? {
        let at = convert(e.locationInWindow, from: nil), m = NSMenu()
        stopNaming()
        let q: VideoPart? = switch spot(at) { case .part(let id), .edge(let id): s.p.parts?.first { $0.id == id }; default: nil }
        if let q {
            m.addItem(ClosureItem(L("Rename", "Přejmenovat")) { [weak self] in self?.rename(q.id) })
            let colors = NSMenuItem(title: L("Color", "Barva"), action: nil, keyEquivalent: ""), cm = NSMenu()
            for n in 0..<VideoPart.colors {
                let i = ClosureItem(VideoPart.colorTitle(n)) { [s] in s.change(L("Color of a part", "Barva části"), settled: true) { $0.editPart(q.id) { $0.color = n } } }
                i.on = { q.color % VideoPart.colors == n }
                i.image = NSImage(size: NSSize(width: 14, height: 14), flipped: false) { r in
                    VideoPart.ink(n).bar.setFill()
                    NSBezierPath(roundedRect: r.insetBy(dx: 1, dy: 1), xRadius: 3, yRadius: 3).fill()
                    return true
                }
                cm.addItem(i)
            }
            colors.submenu = cm
            m.addItem(colors)
            m.addItem(.separator())
            let t = s.stage.grid(time(at.x))
            m.addItem(ClosureItem(L("New part from here", "Nová část odtud")) { [s] in s.addPart(at: t) })
            m.addItem(ClosureItem(L("Remove the label (clips stay)", "Zrušit označení části (klipy zůstanou)")) { [s] in s.change(L("Remove the label of a part", "Zrušit označení části"), settled: true) { $0.removePart(q.id) } })
            m.addItem(.separator())
        }
        m.addItem(ClosureItem(Act.chapters.title) { Act.chapters.run() })
        m.addItem(ClosureItem(L("Remove all labels (clips stay)", "Zrušit označení všech částí (klipy zůstanou)")) { [s] in s.change(L("Remove the labels of all parts", "Zrušit označení všech částí"), settled: true) { $0.parts = nil } })
        // (a walk has nobody to choose from it: it is only listed)
        if SelfDrive.on { SelfDrive.log("  menu: " + m.items.map { $0.isSeparatorItem ? "-" : $0.title }.joined(separator: " | ")); return nil }
        return m
    }

    // MARK: The name

    private func place(_ part: VideoPart, _ end: Double) -> CGRect {
        let f = frame(part, end), from = max(f.minX, TimelineView.head) + 5
        return CGRect(x: min(from, bounds.width - 140) - 1, y: Self.high / 2 - 7.5, width: max(130, min(260, f.maxX - from - 3)), height: 16)
    }
    /// A field wider than its part lies over the next one, so it needs a ground of its own.
    private func ground(_ f: NSTextField, _ part: VideoPart, _ end: Double) {
        f.drawsBackground = f.frame.maxX > frame(part, end).maxX
        f.backgroundColor = Ink.nsBack
    }
    func rename(_ id: UUID) {
        stopNaming()
        guard let q = spans.first(where: { $0.part.id == id }) else { return }
        let f = NSTextField(string: q.part.name)
        f.font = .systemFont(ofSize: 11.5, weight: .semibold)
        f.isBordered = false
        f.textColor = Ink.nsText
        f.focusRingType = .none
        f.usesSingleLineMode = true
        f.cell?.isScrollable = true
        f.setAccessibilityLabel(L("Name of the part", "Název části"))
        f.delegate = self
        f.frame = place(q.part, q.end)
        ground(f, q.part, q.end)
        (field, naming) = (f, id)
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
        let id = naming, name = String(f.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        (field, naming) = (nil, nil)
        let back = window?.firstResponder === f.currentEditor() || window?.firstResponder === window
        f.removeFromSuperview()
        if back { window?.makeFirstResponder(superview) }
        needsDisplay = true
        if let id, !name.isEmpty, s.p.parts?.first(where: { $0.id == id })?.name != name { s.name(id, name) }
    }
    private func stopNaming() { if field != nil { window?.makeFirstResponder(superview) } }

    /// Where a walk finds a part: its middle, or its start.
    func place(_ n: Int, edge: Bool) -> CGPoint? {
        let all = spans
        guard all.indices.contains(n - 1) else { return nil }
        let f = frame(all[n - 1].part, all[n - 1].end)
        return CGPoint(x: edge ? f.minX : f.midX, y: f.midY)
    }
}

extension Session {
    /// A new part from the playhead (or `at`) on, its name is written right away.
    func addPart(at t: Double? = nil) {
        let t = t ?? stage.time, id = UUID()
        var q = p
        guard q.addPart(at: t, id: id, name: { _ in "" }) != nil else {
            let there = p.parts?.contains { abs($0.start - t) < VideoPart.shortest } == true || (p.parts?.first?.start == 0 && t < VideoPart.shortest)
            return Desk.shared.say(there ? L("A part already begins here. Move the playhead to where the next one should begin.", "Tady už jedna část začíná. Dej playhead tam, kde má začít další.") : L("The video ends here. Move the playhead to where the part should begin.", "Tady video končí. Dej playhead tam, kde má část začít."))
        }
        newPart = id
        change(Self.makes, settled: true) { $0.addPart(at: t, id: id) { L("Part \($0)", "Část \($0)") } }
        newborn = (id, t)
    }
    private static var makes: String { L("New part of the video", "Nová část videa") }
    /// A name for a part. The first one of a part that was just made belongs to making it: one step back takes both.
    func name(_ id: UUID, _ name: String) {
        if let (new, t) = newborn.map({ ($0.id, $0.at) }), new == id, undoName == Self.makes {
            undo()
            change(Self.makes, settled: true) { q in
                q.addPart(at: t, id: id) { L("Part \($0)", "Část \($0)") }
                q.editPart(id) { $0.name = name }
            }
        } else { change(L("Rename a part", "Přejmenovat část"), settled: true) { $0.editPart(id) { $0.name = name } } }
        newborn = nil
    }
    /// Parts that have no time left after an edit of the clips went with them, that isn't done without a word.
    func sayGone(_ was: Project) {
        guard let had = was.parts, was.clips != p.clips || was.overlays != p.overlays || was.audio != p.audio else { return }
        let left = Set((p.parts ?? []).map(\.id)), gone = had.filter { !left.contains($0.id) }.map(\.name)
        guard let one = gone.first else { return }
        let all = gone.joined(separator: ", ")
        Desk.shared.say(gone.count == 1 ? L("The part \"\(one)\" is gone, nothing of it is left in the video.", "Část „\(one)“ zmizela, ve videu z ní nic nezbylo.") : L("These parts are gone, nothing of them is left in the video: \(all).", "Tyhle části zmizely, ve videu z nich nic nezbylo: \(all)."))
    }

    /// Parts read off the talk. Only on a word of the person, and only when it is plain where they are.
    func guessParts() {
        switch PartsGuess.of(doc) {
        case .parts(let g):
            let seed = UUID()
            guard change(L("Parts of the video", "Části videa"), settled: true, { $0.take(g, seed: seed) }) else { return }
            Desk.shared.say(L("The video has \(g.count) parts. A double click renames one, the edge between two moves with the mouse.", "Video má \(Tongue.count(g.count, ("part", "parts"), ("část", "části", "částí"))). Dvojklik část přejmenuje, hranici mezi nimi posuneš myší."))
        case .unheard where !WordsJob.isReady:
            // (without speech recognition nobody ever listens to it: the download is on the page that opens)
            Desk.shared.settings = .app
            Desk.shared.say(L("The parts are found in what is said. For that your Mac needs speech recognition, one download: Writing captions from speech.", "Části se poznají podle toho, co se ve videu říká. K tomu tvůj Mac potřebuje jedno stažení: Přepis řeči na titulky."))
        case .unheard: Desk.shared.say(L("Some of the footage hasn't been listened to yet. Try it again in a while.", "Některé záběry ještě nejsou poslechnuté. Zkus to za chvíli znovu."))
        case .unsure: Desk.shared.say(L("It isn't clear where the parts are here. Put the playhead where one begins and choose New part from the playhead.", "Tady nejde s jistotou poznat, kde jsou části. Dej playhead tam, kde jedna začíná, a zvol Nová část od playheadu."))
        }
    }

    func copyChapters() {
        guard let c = Chapters(p) else { return }
        // (a walk leaves the person's clipboard alone)
        if SelfDrive.on { SelfDrive.log("  chapters: " + c.text.replacingOccurrences(of: "\n", with: ", ")) } else {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(c.text, forType: .string)
        }
        Desk.shared.say([L("The chapters are copied, paste them into the description on YouTube.", "Kapitoly jsou zkopírované, vlož je do popisu videa na YouTube."), c.sentence].compactMap { $0 }.joined(separator: " "))
    }
}
