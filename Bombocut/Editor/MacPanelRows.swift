import SwiftUI

/// Mac (block 25b, R-30 to R-32): one slider on one low row, like a Mac inspector. The label on the left in a fixed
/// column, the slider, and on the right a field with the value. Click the field to type a number (Return sets it,
/// Escape leaves it as it was), or drag it sideways to change the value; arrow up and down while typing step it
/// (Shift ten steps). Double click the slider or the label: back to the default. iPhone and iPad never show it.
struct MacSliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    /// The value as the panel shows it ("35 %", "+0.3", "2.0x").
    let display: (Double) -> String
    var onEditingChanged: (Bool) -> Void = { _ in }
    /// Back to the default (double click on the slider or the label).
    var reset: (() -> Void)? = nil
    /// A typed number (as shown) to the slider's value. Nil: worked out from `display` when the shown number goes
    /// evenly from one end to the other (most do); otherwise the field can only be dragged.
    var typed: ((Double) -> Double?)? = nil
    var keyed = false
    var tint: Color = Theme.accent
    var track: [Color]? = nil
    /// The value's color (lime when changed, say).
    var ink: Color = .white
    /// A small icon before the label, lime when `changed` (the value is off its default, R-32).
    var icon: String? = nil
    var changed = false
    /// The icon is a button (Volume: mute), so nothing has to sit right of the value field (Q-7).
    var iconAction: (() -> Void)? = nil
    /// A click on the value field opens the panel's own way of typing a number (Transform's popup).
    var tap: (() -> Void)? = nil

    @Environment(\.mac) private var mac
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        HStack(spacing: mac.pt(8)) {
            HStack(spacing: mac.pt(5)) {
                if let icon {
                    let badge = Image(systemName: icon)
                        .font(.system(size: mac.pt(10), weight: .bold))
                        .foregroundStyle(changed ? Color.black : .white.opacity(0.7))
                        .frame(width: mac.pt(18), height: mac.pt(18))
                        .background(changed ? Theme.accent : Theme.panel2, in: Circle())
                    if let iconAction {
                        Button(action: iconAction) { badge }.buttonStyle(.plain)
                    } else {
                        badge
                    }
                }
                Text(loc(title))
                    .font(.system(size: mac.textLabel, weight: .medium))
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: mac.sliderLabel + (icon == nil ? 0 : mac.pt(23)), alignment: .leading)
            .contentShape(Rectangle())
                .onTapGesture(count: 2) { if enabled { reset?() } }
                .help(reset == nil ? "" : loc("Double-click to reset"))
            slider
            MacValueField(value: $value, range: range, display: display, typed: typed,
                          onEditingChanged: onEditingChanged, keyed: keyed, ink: ink, tap: tap)
        }
        .frame(minHeight: mac.sliderRow)
        .opacity(enabled ? 1 : 0.5)
        .layoutValue(key: MacRowKey.self, value: true)
    }

    @ViewBuilder
    private var slider: some View {
        let s = BSlider(value: $value, in: range, onEditingChanged: onEditingChanged).keyed(keyed).tint(tint)
        let t = track.map { s.track($0) } ?? s
        if let reset {
            t.doubleTapReset(reset)
        } else {
            t
        }
    }
}

extension MacSliderRow {
    /// A value for the text and caption style sliders, which show no number on iPhone: opacities in %, angles in
    /// degrees, everything else as a plain number (hundredths of the stored value).
    static func display(for title: String) -> (Double) -> String {
        let t = title.lowercased()
        if t.contains("opacity") { return { "\(Int(($0 * 100).rounded())) %" } }
        if t.contains("line spacing") { return { String(format: "%.1fx", $0) } }
        if t.contains("angle") { return { "\(Int($0.rounded()))°" } }
        // sizes, outline, shadow and letter spacing are shares of the frame or the font: show them in % (P-4)
        return { "\(Int(($0 * 100).rounded())) %" }
    }
}

/// Mac: the value next to a slider. Shows it; click to type, drag sideways to change it.
struct MacValueField: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let display: (Double) -> String
    var typed: ((Double) -> Double?)? = nil
    var onEditingChanged: (Bool) -> Void = { _ in }
    var keyed = false
    var ink: Color = .white
    var tap: (() -> Void)? = nil

    @Environment(\.mac) private var mac
    @Environment(\.isEnabled) private var enabled
    @State private var editing = false
    @State private var text = ""
    @State private var dragFrom: Double?
    @FocusState private var focused: Bool

    private var toValue: ((Double) -> Double?)? { typed ?? MacTyped.inferred(display, range) }

    var body: some View {
        Group {
            if editing {
                TextField("", text: $text)
                    .textFieldStyle(.plain)
                    .multilineTextAlignment(.center)
                    .font(.system(size: mac.textLabel, weight: .semibold).monospacedDigit())
                    .focused($focused)
                    .onSubmit { commit() }
                    .onKeyPress(.escape) { editing = false; return .handled }
                    .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                        step(press.key == .upArrow ? 1 : -1, big: press.modifiers.contains(.shift))
                        return .handled
                    }
                    .onChange(of: focused) { if !focused && editing { commit() } }
                    .onAppear { focused = true }
            } else {
                Text(verbatim: MacTyped.local(display(value)))
                    .font(.system(size: mac.textLabel, weight: .semibold).monospacedDigit())
                    .foregroundStyle(keyed ? Color.black : ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .padding(.horizontal, mac.pt(4))
        // one width in every row, so the sliders line up under each other (K-6)
        .frame(width: mac.sliderFieldWidth, height: mac.sliderFieldHeight)
        .background(keyed && !editing ? Theme.accent : Color.white.opacity(editing ? 0.16 : 0.08),
                    in: RoundedRectangle(cornerRadius: mac.pt(5)))
        .overlay {
            if editing { RoundedRectangle(cornerRadius: mac.pt(5)).stroke(Theme.accent.opacity(0.8), lineWidth: 1) }
        }
        .contentShape(Rectangle())
        .gesture(scrub, including: editing ? .subviews : .all)
        .onTapGesture { startTyping() }
        .help(toValue == nil && tap == nil ? loc("Drag sideways to change") : loc("Click to type a number, drag sideways to change"))
        .accessibilityHidden(true)
    }

    /// Drag the field sideways: the value follows (all of the range over about 200 points on the screen).
    private var scrub: some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { g in
                guard enabled else { return }
                if dragFrom == nil { dragFrom = value; onEditingChanged(true) }
                let span = range.upperBound - range.lowerBound
                let v = (dragFrom ?? value) + Double(g.translation.width / mac.pt(200)) * span
                value = min(max(v, range.lowerBound), range.upperBound)
            }
            .onEnded { _ in
                if dragFrom != nil { onEditingChanged(false) }
                dragFrom = nil
            }
    }

    private func startTyping() {
        if let tap, enabled { tap(); return }
        guard enabled, toValue != nil, !editing else { return }
        text = MacTyped.number(in: display(value)).map(MacTyped.text) ?? ""
        editing = true
    }

    private func commit() {
        defer { editing = false }
        guard let n = MacTyped.parse(text), let v = toValue?(n) else { return }
        set(v)
    }

    /// Arrow keys while typing: one step (a hundredth of the range), with Shift ten.
    private func step(_ dir: Double, big: Bool) {
        let span = range.upperBound - range.lowerBound
        set(value + dir * span / 100 * (big ? 10 : 1))
        text = MacTyped.number(in: display(value)).map(MacTyped.text) ?? text
    }

    private func set(_ v: Double) {
        onEditingChanged(true)
        value = min(max(v, range.lowerBound), range.upperBound)
        onEditingChanged(false)
    }
}

/// Numbers typed into a value field and read off a shown value.
enum MacTyped {
    /// The first number in a shown value: "35 %" 35, "+0,3" 0.3, "−12°" -12, "2.0x" 2.
    static func number(in s: String) -> Double? {
        let t = s.replacingOccurrences(of: "\u{2212}", with: "-")
        guard let r = t.range(of: #"[-+]?\d+([.,]\d+)?"#, options: .regularExpression) else { return nil }
        return Double(t[r].replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "+", with: ""))
    }

    /// What was typed: a number with a comma or a dot, anything else around it ignored.
    static func parse(_ s: String) -> Double? { number(in: s) }

    /// A number for the field, with the decimal separator of the language.
    static func text(_ v: Double) -> String {
        let r = (v * 100).rounded() / 100
        let s = r == r.rounded() ? String(Int(r)) : String(r)
        return local(s)
    }

    /// A shown number in the app's language: "1,2 s" in Czech, "1.2 s" in English (P-8). Only a dot between
    /// digits changes, so "2.0x" becomes "2,0x" and nothing else is touched.
    static func local(_ s: String) -> String {
        guard Device.mac, AppLanguage.current == "cs" else { return s }
        return s.replacingOccurrences(of: #"(\d)\.(\d)"#, with: "$1,$2", options: .regularExpression)
    }

    /// Typed number to value, when the shown number goes evenly from one end of the range to the other
    /// (checked in the middle and at a quarter). Nil when it doesn't (a curve, "Off" at one end).
    static func inferred(_ display: (Double) -> String, _ range: ClosedRange<Double>) -> ((Double) -> Double?)? {
        let lo = range.lowerBound, hi = range.upperBound
        guard hi > lo, let a = number(in: display(lo)), let b = number(in: display(hi)), a != b else { return nil }
        for f in [0.25, 0.5] {
            guard let m = number(in: display(lo + (hi - lo) * f)) else { return nil }
            if abs(m - (a + (b - a) * f)) > abs(b - a) * 0.03 + 0.011 { return nil }
        }
        return { n in lo + (n - a) / (b - a) * (hi - lo) }
    }
}

/// Mac (block 25b, R-33, R-32): a section's heading in a panel. 13 points bold, a low row, and on the right
/// "Reset" (dimmed when there is nothing to reset). One look for every panel.
struct MacSectionHeader: View {
    let title: String
    var reset: (() -> Void)? = nil
    var canReset = true

    @Environment(\.mac) private var mac

    var body: some View {
        HStack(spacing: mac.pt(8)) {
            Text(loc(title))
                .font(.system(size: mac.textBody, weight: .bold))
                .fontWeight(.bold)   // wins over the app's medium (P-2: headings did not look bold)
                .lineLimit(1)
            Spacer(minLength: 0)
            // hidden when there is nothing to reset, like the Inspector (Q-14: grey looked broken)
            if let reset, canReset {
                MacResetButton(enabled: canReset, action: reset)
            }
        }
        .frame(minHeight: mac.sectionRow)
    }
}

/// Mac: the quiet "Reset" text button at the right of a section heading.
struct MacResetButton: View {
    var enabled = true
    let action: () -> Void
    @Environment(\.mac) private var mac
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            // quiet white, lime only under the pointer: lime is Export's and the selection's color (block 29 K-10)
            Text(loc("Reset section"))
                .font(.system(size: mac.textLabel, weight: .semibold))
                .foregroundStyle(!enabled ? Color.white.opacity(0.3) : hover ? Theme.accent : Color.white.opacity(0.7))
                .padding(.horizontal, mac.pt(6))
                .frame(minHeight: mac.pt(22))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(loc("Back to the default"))
        .onHover { hover = $0 }
    }
}

/// A small heading over a group of controls: grey capitals on iPhone and iPad (as it always was), the panel's section
/// heading on the Mac.
struct PanelLabel: View {
    let title: String
    var reset: (() -> Void)? = nil
    var canReset = true

    var body: some View {
        if Device.mac {
            MacSectionHeader(title: title, reset: reset, canReset: canReset)
        } else {
            Text(loc(title)).font(.pFootnote.weight(.semibold)).textCase(.uppercase).foregroundStyle(Theme.muted)
        }
    }
}

/// Mac (block 32): a volume slider row in dB (`Gain`). The project keeps a plain gain (1 = 0 dB); the slider runs
/// from silence on the left through 0 dB in the middle to +32 dB on the right. Type a number in dB (comma or dot),
/// drag the field sideways, double click the slider or the label: back to 0 dB.
struct MacGainRow: View {
    var title = "Volume"
    let gain: Double
    /// A new gain while the slider or the field moves.
    let set: (Double) -> Void
    var onEditingChanged: (Bool) -> Void = { _ in }
    /// Back to 0 dB.
    let reset: () -> Void
    var icon: String? = nil
    var changed = false
    var iconAction: (() -> Void)? = nil

    var body: some View {
        MacSliderRow(title: title,
                     value: Binding(get: { Gain.position(gain) }, set: { set(Gain.gain(position: $0)) }),
                     range: 0...1,
                     display: { Gain.label(Gain.gain(position: $0)) },
                     onEditingChanged: onEditingChanged,
                     reset: reset,
                     typed: { n in Gain.position(Gain.gain(db: Gain.step(min(max(n, Gain.minDB), Gain.maxDB)))) },
                     ink: abs(gain - 1) < 0.005 ? .white : Theme.accent,
                     icon: icon, changed: changed, iconAction: iconAction)
    }
}
