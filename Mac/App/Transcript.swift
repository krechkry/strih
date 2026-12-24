import AppKit
import SwiftUI
@testable import Bombocut

/// What was said, as text to read and to select in. Used for cutting by the text and for picking clips from an
/// interview. Clicking a word plays from it.
struct Transcript: NSViewRepresentable {
    let words: [CaptionWord]
    let stage: Stage
    var size: CGFloat = 15
    /// Passages that are picked (word numbers).
    var marks: [ClosedRange<Int>] = []
    var find = ""
    /// The selection is a passage right away (picking clips), otherwise it waits for Backspace.
    var marksOnSelect = false
    /// Only words in these stretches of the timeline are worked with, the others are pale. nil: all of them.
    var only: [ClosedRange<Double>]?
    /// The words where somebody else starts to speak, and what they are called.
    var voices: [Speakers.Start] = []
    var onVoice: ((Int) -> Void)?
    /// Where another shot starts, the text goes on in a new paragraph.
    var breaks: [Double] = []
    let onSelect: (ClosedRange<Int>?) -> Void
    var onDelete: ((ClosedRange<Int>) -> Void)?

    func makeNSView(context: Context) -> TranscriptScroll { TranscriptScroll(self) }
    func updateNSView(_ v: TranscriptScroll, context: Context) { v.show(self) }
}

final class TranscriptScroll: NSScrollView, NSTextViewDelegate {
    private let text = Text()
    private var now: Transcript
    private var ranges: [NSRange] = []
    private var names: [(range: NSRange, person: Int)] = [], voiced: [Speakers.Start] = [], broken: [Double] = []
    private var shown: [CaptionWord] = [], sized: CGFloat = 0, lit: Int?, dark: Bool?
    private var selected: ClosedRange<Int>?, aimedAt: [ClosedRange<Double>]?

    final class Text: NSTextView {
        var word: ((Int) -> Void)?, keys: ((NSEvent) -> Bool)?, done: (() -> Void)?
        override func mouseDown(with e: NSEvent) {
            super.mouseDown(with: e)   // comes back when the mouse is up
            if selectedRange().length == 0, let l = layoutManager, let c = textContainer {
                let p = convert(e.locationInWindow, from: nil)
                word?(l.characterIndex(for: NSPoint(x: p.x - textContainerInset.width, y: p.y - textContainerInset.height), in: c, fractionOfDistanceBetweenInsertionPoints: nil))
            } else { done?() }
        }
        override func keyDown(with e: NSEvent) { if keys?(e) != true { super.keyDown(with: e) } }
        override var acceptsFirstResponder: Bool { true }
        override func acceptsFirstMouse(for e: NSEvent?) -> Bool { SelfDrive.on }
    }

    /// Draws the marked passages as strips that hold the text, not whole lines.
    final class Marks: NSLayoutManager {
        var marks: [(range: NSRange, color: NSColor)] = []
        override func drawBackground(forGlyphRange g: NSRange, at o: NSPoint) {
            let text = textStorage?.string as NSString?
            for m in marks {
                let r = NSIntersectionRange(glyphRange(forCharacterRange: m.range, actualCharacterRange: nil), g)
                guard r.length > 0 else { continue }
                m.color.setFill()
                enumerateLineFragments(forGlyphRange: r) { _, used, box, line, _ in
                    var c = self.characterRange(forGlyphRange: NSIntersectionRange(line, r), actualGlyphRange: nil)
                    while c.length > 0, let text, [32, 10].contains(text.character(at: c.location + c.length - 1)) { c.length -= 1 }
                    guard c.length > 0 else { return }
                    let b = self.boundingRect(forGlyphRange: self.glyphRange(forCharacterRange: c, actualCharacterRange: nil), in: box)
                    NSBezierPath(roundedRect: NSRect(x: b.minX + o.x - 3, y: used.minY + o.y + used.height * 0.14, width: b.width + 6, height: used.height * 0.86), xRadius: 4, yRadius: 4).fill()
                }
            }
            super.drawBackground(forGlyphRange: g, at: o)
        }
    }
    private let marker = Marks()

    init(_ t: Transcript) {
        now = t
        super.init(frame: .zero)
        text.textContainer!.replaceLayoutManager(marker)
        drawsBackground = false
        hasVerticalScroller = true
        autohidesScrollers = true
        text.isEditable = false
        text.isSelectable = true
        text.drawsBackground = false
        text.textContainerInset = NSSize(width: 14, height: 10)
        text.isVerticallyResizable = true
        text.autoresizingMask = .width
        text.textContainer?.widthTracksTextView = true
        text.delegate = self
        documentView = text
        text.word = { [weak self] at in guard let self else { return }; if let n = names.first(where: { at >= $0.range.location && at < NSMaxRange($0.range) }) { now.onVoice?(n.person); return }; guard let k = word(at) else { return }; now.stage.pause(); now.stage.seek(shown[k].start + 0.001); pick(nil) }
        text.done = { [weak self] in self?.select() }
        text.keys = { [weak self] e in
            guard let self else { return false }
            if [51, 117].contains(e.keyCode), let r = selected { now.onDelete?(r); text.setSelectedRange(NSRange(location: 0, length: 0)); pick(nil); return true }
            if e.keyCode == 49 { now.stage.toggle(); return true }
            return false
        }
        now.stage.ticks.append { [weak self] t in self?.light(t) }
        setAccessibilityLabel(L("Transcript", "Přepis"))
    }
    required init?(coder: NSCoder) { fatalError() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); dark = nil; show(now) }

    /// Paragraphs: a long pause, or the end of a sentence once there is enough of it.
    private static func paragraphs(_ w: [CaptionWord], _ turns: Set<Int>, _ breaks: [Double]) -> Set<Int> {
        var out: Set<Int> = [0], from = 0, next = breaks[...]
        for k in w.indices.dropFirst() {
            var new = false
            while let b = next.first, b <= (w[k].start + w[k].end) / 2 { next.removeFirst(); new = b > (w[k - 1].start + w[k - 1].end) / 2 }
            if new || turns.contains(k) { out.insert(k); from = k; continue }
            let gap = w[k].start - w[k - 1].end, ends = w[k - 1].text.last.map { ".?!…".contains($0) } ?? false
            if gap > 1.3 || (ends && k - from > 28) || k - from > 90 { out.insert(k); from = k }
        }
        return out
    }

    func show(_ t: Transcript) {
        let old = now
        now = t
        let d = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if t.words != shown || t.size != sized || d != dark || t.voices != voiced || t.breaks != broken {
            // (names come later than the text: it stays where the person reads)
            let same = t.words == shown && t.size == sized, top = same ? word(at: contentView.bounds.minY) : nil
            (shown, sized, dark, lit, selected, voiced, broken) = (t.words, t.size, d, nil, nil, t.voices, t.breaks)
            let who = Dictionary(voiced.map { ($0.word, $0) }, uniquingKeysWith: { a, _ in a })
            let s = NSMutableAttributedString(), start = Self.paragraphs(shown, Set(who.keys), broken)
            (ranges, names) = ([], [])
            let para = NSMutableParagraphStyle()
            para.lineHeightMultiple = 1.35
            para.headIndent = 46
            para.paragraphSpacing = t.size * 0.9
            para.tabStops = [NSTextTab(textAlignment: .left, location: 46)]
            let base: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: t.size), .foregroundColor: Ink.nsText, .paragraphStyle: para]
            for (k, w) in shown.enumerated() {
                if start.contains(k) {
                    s.append(NSAttributedString(string: (k > 0 ? "\n" : "") + w.start.clock + "\t", attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular), .foregroundColor: Ink.nsFaint, .paragraphStyle: para]))
                    if let v = who[k] {
                        let n = NSAttributedString(string: v.name, attributes: [.font: NSFont.systemFont(ofSize: t.size * 0.86, weight: .semibold), .foregroundColor: Ink.nsSoft, .paragraphStyle: para])
                        if let p = v.person { names.append((NSRange(location: s.length, length: n.length), p)) }
                        s.append(n)
                        s.append(NSAttributedString(string: "  ", attributes: base))
                    }
                } else { s.append(NSAttributedString(string: " ", attributes: base)) }
                ranges.append(NSRange(location: s.length, length: (w.text as NSString).length))
                var a = base
                if CaptionCue.isUnsure(w) { a[.underlineStyle] = NSUnderlineStyle.thick.rawValue | NSUnderlineStyle.patternDot.rawValue; a[.underlineColor] = Ink.nsWarn }
                s.append(NSAttributedString(string: w.text, attributes: a))
            }
            text.textStorage?.setAttributedString(s)
            text.selectedTextAttributes = [.backgroundColor: Ink.nsLime.withAlphaComponent(d ? 0.35 : 0.7)]
            paint()
            if let top, let y = place(of: top) { contentView.scroll(to: NSPoint(x: 0, y: y)); reflectScrolledClipView(contentView) }
        } else if old.marks != t.marks || old.find != t.find || old.only != t.only { paint() }
        if old.find != t.find, !t.find.isEmpty, let k = found.first { text.scrollRangeToVisible(ranges[k]) }
        // the marked part comes into view
        if t.only != aimedAt {
            aimedAt = t.only
            if t.only != nil, let k = shown.indices.first(where: { !isOut($0) }) { DispatchQueue.main.async { [weak self] in self?.top(k) } }
        }
    }

    private var found: [Int] { now.find.count < 2 ? [] : shown.indices.filter { shown[$0].text.range(of: now.find, options: [.caseInsensitive, .diacriticInsensitive]) != nil } }

    /// The word lies outside of what is worked with.
    private func isOut(_ k: Int) -> Bool {
        guard let some = now.only else { return false }
        let m = (shown[k].start + shown[k].end) / 2
        return !some.contains { $0.contains(m) }
    }

    private func paint() {
        guard let s = text.textStorage, s.length > 0 else { return }
        let all = NSRange(location: 0, length: s.length)
        marker.removeTemporaryAttribute(.foregroundColor, forCharacterRange: all)
        marker.marks = []
        s.beginEditing()
        for (k, r) in ranges.enumerated() { s.addAttribute(.foregroundColor, value: isOut(k) ? Ink.nsFaint : Ink.nsText, range: r) }
        for m in now.marks where m.upperBound < ranges.count {
            marker.marks.append((NSUnionRange(ranges[m.lowerBound], ranges[m.upperBound]), Ink.nsLime))
            for k in m { s.addAttribute(.foregroundColor, value: Ink.nsOnLime, range: ranges[k]) }
        }
        for k in found { marker.marks.append((ranges[k], Ink.nsWarn.withAlphaComponent(0.45))) }
        s.endEditing()
        text.needsDisplay = true
        lit = nil
        light(now.stage.time)
    }

    /// The word that is being said.
    private func light(_ t: Double) {
        guard !ranges.isEmpty else { return }
        var lo = 0, hi = shown.count - 1, k: Int?
        while lo <= hi { let m = (lo + hi) / 2; if shown[m].start <= t + 0.001 { k = m; lo = m + 1 } else { hi = m - 1 } }
        if let x = k, t > shown[x].end + 0.6 { k = nil }
        guard k != lit, let l = text.layoutManager else { return }
        if let lit, lit < ranges.count { l.removeTemporaryAttribute(.foregroundColor, forCharacterRange: ranges[lit]) }
        if let k, !now.marks.contains(where: { $0.contains(k) }) { l.addTemporaryAttribute(.foregroundColor, value: Ink.nsPick, forCharacterRange: ranges[k]) }
        lit = k
        if let k, now.stage.playing { text.scrollRangeToVisible(ranges[k]) }
    }

    private func word(_ at: Int) -> Int? {
        ranges.firstIndex { at >= $0.location && at <= $0.location + $0.length } ?? ranges.firstIndex { $0.location >= at }
    }
    private func pick(_ r: ClosedRange<Int>?) { selected = r; now.onSelect(r) }

    /// The selection always holds whole words.
    private func select() {
        let r = text.selectedRange()
        var hit = ranges.indices.filter { NSIntersectionRange(ranges[$0], r).length > 0 }
        // (all of it is all of the marked part)
        if now.only != nil, !hit.isEmpty, hit.count == ranges.count { hit = hit.filter { !isOut($0) } }
        guard let a = hit.first, let b = hit.last else { return pick(nil) }
        if now.marksOnSelect { text.setSelectedRange(NSRange(location: r.location + r.length, length: 0)) } else { text.setSelectedRange(NSUnionRange(ranges[a], ranges[b])) }
        pick(a...b)
    }

    /// The first word in the window, and where a word is.
    private func word(at y: CGFloat) -> Int? {
        guard y > 1, let l = text.layoutManager, let c = text.textContainer else { return nil }
        let at = l.characterIndex(for: NSPoint(x: 60, y: y - text.textContainerInset.height + 4), in: c, fractionOfDistanceBetweenInsertionPoints: nil)
        return word(at)
    }
    private func top(_ k: Int) {
        guard let y = place(of: k) else { return }
        contentView.scroll(to: NSPoint(x: 0, y: max(0, min(y - 8, text.frame.height - contentView.bounds.height))))
        reflectScrolledClipView(contentView)
    }
    private func place(of k: Int) -> CGFloat? {
        guard ranges.indices.contains(k), let l = text.layoutManager, let c = text.textContainer else { return nil }
        return l.boundingRect(forGlyphRange: l.glyphRange(forCharacterRange: ranges[k], actualCharacterRange: nil), in: c).minY + text.textContainerInset.height
    }

    // For the walk-through: where a word is in the window, and picking without a hand.
    func place(_ k: Int) -> CGPoint? {
        guard ranges.indices.contains(k), let l = text.layoutManager, let c = text.textContainer else { return nil }
        let r = l.boundingRect(forGlyphRange: l.glyphRange(forCharacterRange: ranges[k], actualCharacterRange: nil), in: c)
        return text.convert(CGPoint(x: r.midX + text.textContainerInset.width, y: r.midY + text.textContainerInset.height), to: nil)
    }
    func choose(_ r: ClosedRange<Int>) {
        window?.makeFirstResponder(text)
        text.setSelectedRange(NSUnionRange(ranges[r.lowerBound], ranges[r.upperBound]))
        select()
    }
}
