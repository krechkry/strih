import AppKit
@testable import Bombocut

// An exact length written with the keyboard: a double click on an edge of a clip opens a small field at it. "8,5" is the
// new length, "+10" or "-10" are frames more or less. What it does is seen at once, Enter keeps it, Esc doesn't.

enum TypedLength {
    /// The length in seconds that was meant. nil: it says nothing yet.
    static func read(_ t: String, now: Double, frame: Double) -> Double? {
        let t = t.replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "s", with: "")
        if t.hasPrefix("+") || t.hasPrefix("-") { return Double(t).map { now + $0 * frame } }
        // 1:20 is a minute and twenty seconds
        let parts = t.split(separator: ":", omittingEmptySubsequences: false).map { Double($0) }
        guard !parts.isEmpty, parts.count < 4, parts.allSatisfy({ $0 != nil }) else { return nil }
        return parts.reduce(0) { $0 * 60 + $1! }
    }
    static func text(_ v: Double, comma: Bool) -> String {
        var t = String(format: "%.2f", v)
        while t.contains("."), t.hasSuffix("0") || t.hasSuffix(".") { t.removeLast() }
        return comma ? t.replacingOccurrences(of: ".", with: ",") : t
    }
}

final class LengthField: NSView, NSTextFieldDelegate {
    private let field = NSTextField(), label = NSTextField(labelWithString: ""), unit = NSTextField(labelWithString: "s")
    private var change: ((String) -> String)?, end: ((Bool) -> Void)?
    private(set) var isOpen = false
    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 210, height: 34))
        wantsLayer = true
        layer!.cornerRadius = 8
        layer!.zPosition = 60
        isHidden = true
        field.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        (field.isBordered, field.drawsBackground, field.focusRingType, field.alignment) = (false, false, .none, .right)
        field.delegate = self
        field.setAccessibilityLabel(L("Length in seconds", "Délka v sekundách"))
        for l in [label, unit] { l.font = .systemFont(ofSize: 11.5) }
        for v in [label, field, unit] as [NSView] { addSubview(v) }
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func mouseDown(with e: NSEvent) {}

    /// `change`: what was written so far, gives back what it comes to. `end`: true to keep it.
    func open(_ length: Double, at p: CGPoint, in b: CGRect, note: String, change: @escaping (String) -> String, end: @escaping (Bool) -> Void) {
        (self.change, self.end) = (change, end)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer!.backgroundColor = Ink.nsControl.cgColor
            layer!.borderColor = Ink.nsPick.cgColor
            layer!.borderWidth = 1.5
        }
        (field.textColor, label.textColor, unit.textColor) = (Ink.nsText, Ink.nsSoft, Ink.nsFaint)
        field.stringValue = TypedLength.text(length, comma: L("en", "cs") == "cs")
        frame.origin = CGPoint(x: min(max(4, p.x - 40), b.width - frame.width - 4), y: min(max(4, p.y), b.height - frame.height - 4))
        field.frame = CGRect(x: 8, y: 8, width: 62, height: 18)
        unit.frame = CGRect(x: 71, y: 9, width: 12, height: 16)
        label.frame = CGRect(x: 88, y: 9, width: frame.width - 94, height: 16)
        label.stringValue = note
        isHidden = false
        isOpen = true
        window?.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
    }
    func close(_ keep: Bool) {
        guard isOpen else { return }
        isOpen = false
        isHidden = true
        let e = end
        (change, end) = (nil, nil)
        if let s = superview { window?.makeFirstResponder(s) }
        e?(keep)
    }
    func controlTextDidChange(_ n: Notification) { if let t = change?(field.stringValue) { label.stringValue = t } }
    func control(_ c: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        switch sel {
        case #selector(cancelOperation(_:)): close(false); return true
        case #selector(insertNewline(_:)), #selector(insertTab(_:)): close(true); return true
        default: return false
        }
    }
    func controlTextDidEndEditing(_ n: Notification) { close(true) }
}
