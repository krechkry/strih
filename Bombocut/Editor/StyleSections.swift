import SwiftUI

// The Style panel captions and texts share (iOS 1.6 15): one set of controls, so the two never drift apart. What differs
// comes in from outside: where a change goes (`StyleHands`) and what is in Layout.

/// Where the controls put a change.
struct StyleHands {
    /// One change, one undo step.
    let set: ((inout CaptionStyle) -> Void) -> Void
    /// While a slider, a wheel or a color moves, between `began` and `ended`.
    let live: ((inout CaptionStyle) -> Void) -> Void
    let began: () -> Void
    let ended: () -> Void
}

/// The sections of Style, in their order.
enum StyleSection: Int, CaseIterable {
    case layout, font, color, outline, shadow, box, animation

    var title: String {
        switch self {
        case .layout: return "Layout"
        case .font: return "Font"
        case .color: return "Color"
        case .outline: return "Outline"
        case .shadow: return "Shadow"
        case .box: return "Box"
        case .animation: return "Animation"
        }
    }
}

/// The row of sections at the top of Style.
struct StyleSectionTabs: View {
    @Binding var section: Int

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(StyleSection.allCases, id: \.self) { i in
                    Button { section = i.rawValue } label: {
                        Text(loc(i.title)).font(.footnote.weight(.bold))
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .foregroundStyle(section == i.rawValue ? .black : .white.opacity(0.85))
                            .padding(.horizontal, 11).frame(height: 26)
                            .background(section == i.rawValue ? Color.white : Theme.panel2, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

/// One tab at the top of the panel (Text, Style, Presets).
struct StylePanelTab: View {
    let title: String
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(loc(title))
                .font(.subheadline.weight(.bold))
                .foregroundStyle(on ? .black : .white)
                .lineLimit(1).minimumScaleFactor(0.7)
                .padding(.horizontal, 14).frame(height: 36)
                .background(on ? Theme.accent : Theme.panel2, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// The controls of one section (put into a `PanelStack`).
struct StyleSectionView<Layout: View, Pace: View>: View {
    let section: StyleSection
    /// The style as it is drawn, with the animation in `anim`.
    let s: CaptionStyle
    /// What a double tap on a slider goes back to.
    let base: CaptionStyle
    /// What the font tiles show.
    let sample: String
    var sizes: ClosedRange<Double> = 0.03...0.28
    /// The sentences that explain a control (captions have them, texts don't).
    var notes = true
    let hands: StyleHands
    /// An animation was picked: show it on the video.
    let preview: () -> Void
    @ViewBuilder let layout: () -> Layout
    /// Under the animations.
    @ViewBuilder let pace: () -> Pace

    var body: some View {
        switch section {
        case .layout: layout()
        case .font: font
        case .color: color
        case .outline: outline
        case .shadow: shadow
        case .box: box
        case .animation: animation
        }
    }

    /// The font and how the letters sit: size, spacing, capitals.
    @ViewBuilder private var font: some View {
        if s.mixFontName != nil {
            Text("Font 1").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
        }
        FontMenu(style: s, sample: sample, pick: { c in hands.set { c.apply(&$0) } },
                 began: hands.began,
                 live: { c in hands.live { c.apply(&$0) } },
                 ended: hands.ended)
        OnOffRow(title: "Two fonts", subtitle: "The longest word of each caption in a second font",
                 isOn: s.mixFontName != nil) { v in
            hands.set { $0.mixFontName = v ? Self.mixDefault.name : nil; $0.mixFontWeight = v ? Self.mixDefault.weight : nil }
        }
        if let mix = s.mixFontName {
            // the second font in the same menu: a style that wears it, what is picked goes back to the second font
            let second = { () -> CaptionStyle in var m = s; m.fontName = mix; m.fontWeight = s.mixFontWeight; return m }()
            let apply: (FontChoice, inout CaptionStyle) -> Void = { c, st in
                guard let n = c.name else { return }      // only the app's fonts can be the second one
                st.mixFontName = n
                st.mixFontWeight = c.weight
            }
            Text("Font 2").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
            FontMenu(style: second, sample: sample, pick: { c in hands.set { apply(c, &$0) } },
                     began: hands.began,
                     live: { c in hands.live { apply(c, &$0) } },
                     ended: hands.ended)
        }
        slider("Size", value: s.size, def: base.size, in: sizes) { v in { $0.size = v } }
        PanelBreak()
        slider("Letter spacing", value: s.tracking, def: base.tracking, in: -0.2...1) { v in { $0.tracking = v } }
        slider("Line spacing", value: s.lineSpacing, def: base.lineSpacing, in: 0.2...4) { v in { $0.lineSpacing = v } }
        OnOffRow(title: "Capital letters", isOn: s.caps) { v in hands.set { $0.caps = v } }
    }

    @ViewBuilder private var color: some View {
        colorRow("Text", s.text) { c in { $0.text = c } }
        PanelBreak()
        colorRow("Highlight", s.highlight) { c in { $0.highlight = c } }
        OnOffRow(title: "Colorful words", subtitle: "Every other word purple or yellow",
                 isOn: s.wordColors != nil) { v in hands.set { $0.wordColors = v ? CaptionStyle.brainrotColors : nil } }
        PanelBreak()
        OnOffRow(title: "Spoken word in color", subtitle: "Each spoken word takes one of these colors",
                 isOn: s.activeColors != nil) { v in hands.set { $0.activeColors = v ? CaptionStyle.brainrotActive : nil } }
        if let set = s.activeColors {
            ForEach(set.indices, id: \.self) { i in
                HStack(alignment: .bottom, spacing: 8) {
                    colorRow(String(format: loc("Spoken word color %lld"), i + 1), set[i]) { c in { st in
                        if st.activeColors?.indices.contains(i) == true { st.activeColors?[i] = c }
                    } }
                    if set.count > 1 {
                        Button {
                            hands.set { st in if st.activeColors?.indices.contains(i) == true { st.activeColors?.remove(at: i) } }
                        } label: {
                            Image(systemName: "minus").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                                .frame(width: 40, height: 40).background(Theme.panel2, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(loc("Remove color"))
                        .padding(.bottom, 3)
                    }
                }
            }
            if set.count < CaptionStyle.maxActiveColors {
                Button {
                    hands.set { st in
                        let next = CaptionStyle.brainrotActive.first { c in !(st.activeColors ?? []).contains { $0.near(c) } } ?? .pink
                        st.activeColors = (st.activeColors ?? []) + [next]
                    }
                } label: {
                    Label(loc("Add color"), systemImage: "plus")
                        .font(.subheadline.weight(.bold)).foregroundStyle(.white)
                        .padding(.horizontal, 14).frame(height: 36)
                        .background(Theme.panel2, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        if notes {
            Text("Highlight colors the word being said (the Highlight animation).")
                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var outline: some View {
        colorRow("Outline", s.stroke) { c in { $0.stroke = c } }
        PanelBreak()
        slider("Outline width", value: s.strokeWidth, def: base.strokeWidth, in: 0...2) { v in { $0.strokeWidth = v } }
        if s.strokeWidth > 0 {
            OnOffRow(title: "Outline outside only", isOn: s.strokeOutside) { v in hands.set { $0.strokeOutside = v } }
        }
    }

    @ViewBuilder private var shadow: some View {
        OnOffRow(title: "Shadow", isOn: s.shadow) { v in hands.set { $0.shadow = v } }
        if s.shadow {
            slider("Shadow opacity", value: s.shadowOpacity, def: base.shadowOpacity, in: 0.05...1) { v in { $0.shadowOpacity = v } }
            slider("Shadow blur", value: s.shadowBlur, def: base.shadowBlur, in: 0...1.2) { v in { $0.shadowBlur = v } }
            PanelBreak()
            slider("Shadow distance", value: s.shadowDistance, def: base.shadowDistance, in: 0...0.6) { v in { $0.shadowDistance = v } }
            slider("Shadow angle", value: s.shadowAngle, def: base.shadowAngle, in: 0...360) { v in { $0.shadowAngle = v } }
        }
    }

    @ViewBuilder private var box: some View {
        OnOffRow(title: "Box", isOn: s.box) { v in hands.set { $0.box = v } }
        if s.box {
            colorRow("Box color", s.boxColor) { c in { $0.boxColor = c } }
            PanelBreak()
            slider("Box opacity", value: s.boxOpacity, def: base.boxOpacity, in: 0.1...1) { v in { $0.boxOpacity = v } }
            OnOffRow(title: "Square corners", isOn: s.boxRadius == 0) { v in hands.set { $0.boxRadius = v ? 0 : nil } }
        }
        PanelBreak()
        OnOffRow(title: "Box on the spoken word", subtitle: "In the highlight color, with the Highlight animation",
                 isOn: s.wordBox == true) { v in
            hands.set { $0.wordBox = v ? true : nil; if v { $0.anim = .highlight } }
        }
        if s.wordBox == true {
            colorRow("Highlight", s.highlight) { c in { $0.highlight = c } }
            OnOffRow(title: "Box slides to the next word", subtitle: "Off: it pops onto each word",
                     isOn: s.wordBoxSlide == true) { v in hands.set { $0.wordBoxSlide = v ? true : nil } }
        }
        PanelBreak()
        OnOffRow(title: "Lines above and below", isOn: s.rules != nil) { v in hands.set { $0.rules = v ? .vhsRed : nil } }
        if let rc = s.rules { colorRow("Line color", rc) { c in { $0.rules = c } } }
    }

    @ViewBuilder private var animation: some View {
        LazyVGrid(columns: Device.grid(3, spacing: 10, padMin: 170), spacing: 10) {
            ForEach(CaptionAnim.allCases, id: \.self) { a in
                Button {
                    hands.set { $0.anim = a }
                    preview()
                } label: {
                    CaptionAnimTile(anim: a, style: s, selected: s.anim == a)
                }
                .buttonStyle(.plain)
            }
        }
        PanelBreak()
        pace()
        if s.anim == .highlight { colorRow("Highlight", s.highlight) { c in { $0.highlight = c } } }
        OnOffRow(title: "VHS look", subtitle: "Color fringes, scanlines, noise and a little jitter",
                 isOn: s.vhs == true) { v in hands.set { $0.vhs = v ? true : nil } }
        if notes {
            Text("Tap one to see it on your video.")
                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
        }
    }

    // MARK: Parts

    /// The second font "Two fonts" starts with: the Mixed font preset's.
    private static var mixDefault: (name: String, weight: Double?) {
        let m = CaptionTemplate.builtIns.first { $0.name == "Mixed font" }?.style
        return (m?.mixFontName ?? "InstrumentSerif-Italic", m?.mixFontWeight)
    }

    private func slider(_ title: String, value: Double, def: Double, in range: ClosedRange<Double>,
                        _ make: @escaping (Double) -> (inout CaptionStyle) -> Void) -> some View {
        StyleSlider(title: title, value: value, def: def, range: range, hands: hands, make: make)
    }

    private func colorRow(_ title: String, _ current: RGBA,
                          _ make: @escaping (RGBA) -> (inout CaptionStyle) -> Void) -> some View {
        StyleRow(title: title) {
            ColorControl(current: current, set: { c in hands.set(make(c)) },
                         began: hands.began,
                         live: { c in hands.live(make(c)) },
                         ended: hands.ended)
        }
    }
}

/// A control under its name.
struct StyleRow<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(loc(title)).font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
            content()
        }
    }
}

/// A slider of the style; a double tap puts the usual value back.
struct StyleSlider: View {
    let title: String
    let value: Double
    let def: Double
    let range: ClosedRange<Double>
    let hands: StyleHands
    var ended: () -> Void = {}
    let make: (Double) -> (inout CaptionStyle) -> Void

    var body: some View {
        StyleRow(title: title) {
            BSlider(value: Binding(get: { value }, set: { v in hands.live(make(v)) }), in: range, onEditingChanged: { editing in
                if editing { hands.began() } else { hands.ended(); ended() }
            })
            .doubleTapReset {
                hands.began()
                hands.live(make(def))
                hands.ended()
                ended()
            }
        }
    }
}

// MARK: Layout's controls

/// What decides how captions are cut, the parts that change: lines, characters per line, words at once (0: no limit).
struct CaptionCut {
    var lines: Int?
    var chars: Int?
    var words: Int?

    mutating func take(_ o: CaptionCut) {
        lines = o.lines ?? lines
        chars = o.chars ?? chars
        words = o.words ?? words
    }

    func apply(_ s: inout CaptionStyle) {
        if let lines { s.lines = lines }
        if let chars { s.maxChars = chars }
        if let words { s.maxWords = words == 0 ? nil : words }
    }

    /// The same for a text, which can also go without a number of lines and of characters (0).
    func applyToText(_ s: inout CaptionStyle) {
        if let lines { s.motion?.lines = lines == 0 ? nil : lines }
        if let chars { s.motion?.chars = chars == 0 ? nil : chars }
        if let words { s.maxWords = words == 0 ? nil : words }
    }
}

/// Characters and words side by side, each wheel under its name; the preview follows as you spin.
struct CutWheels: View {
    /// 0: no limit (texts only).
    let chars: Int
    let words: Int
    /// Whether the characters can go without a limit.
    var freeChars = false
    let live: (CaptionCut) -> Void
    let set: (CaptionCut) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            TitledWheel(title: "Characters per line") {
                NumberWheel(values: (freeChars ? [0] : []) + Array(stride(from: 8, through: 48, by: 2)), value: chars,
                            live: { v in live(CaptionCut(chars: v)) }, text: Self.number) { v in set(CaptionCut(chars: v)) }
            }
            TitledWheel(title: "Words at once") {
                NumberWheel(values: Array(0...CaptionStyle.mostWords), value: words,
                            live: { v in live(CaptionCut(words: v)) }, text: Self.number) { v in set(CaptionCut(words: v)) }
            }
        }
    }

    private static func number(_ v: Int) -> String { v == 0 ? "∞" : "\(v)" }
}

/// A wheel with its name above it, narrow enough for two side by side (captions, texts, Remove silence).
struct TitledWheel<W: View>: View {
    let title: String
    /// What the numbers are in, after the name: "s".
    var unit: String? = nil
    @ViewBuilder let content: () -> W

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: loc(title) + (unit.map { " (\($0))" } ?? "")).font(.footnote.weight(.bold)).foregroundStyle(Theme.muted)
                .lineLimit(1).minimumScaleFactor(0.7)
                .padding(.leading, 4)
                .accessibilityHidden(true)
            content().accessibilityLabel(loc(title))
        }
    }
}

/// Stacked words: the words as chips, the big ones lit; a tap makes a word big or small.
struct BigWordChips: View {
    let words: [String]
    let big: [Bool]
    let tap: (Int) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(words.enumerated()), id: \.offset) { k, w in
                    let on = big.indices.contains(k) && big[k]
                    Button { tap(k) } label: {
                        Text(verbatim: w)
                            .font(on ? .footnote.weight(.black) : .caption.weight(.medium))
                            .foregroundStyle(on ? Color.black : Color.white)
                            .padding(.horizontal, 9).frame(height: 28)
                            .background(on ? Theme.accent : Color.white.opacity(0.1), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

// MARK: Presets

/// A preset's card: drawn by the caption renderer itself (font, colors, outline, shadow or glow, box, word colors).
struct PresetCard: View {
    let name: String
    let style: CaptionStyle
    let selected: Bool

    var body: some View {
        VStack(spacing: 6) {
            if let img = PresetSample.image(style) {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 40)
                    .padding(.horizontal, 4)
            } else {
                Text(style.caps ? "AA" : "Aa")
                    .font(Font(CaptionRenderer.uiFont(style, size: 24) as CTFont))
                    .foregroundStyle(Color(red: style.text.r, green: style.text.g, blue: style.text.b))
            }
            Text(verbatim: name).font(.caption2.weight(.bold)).foregroundStyle(.white).lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, minHeight: 84)
        // a dim gray like footage, so black boxes and outlines show
        .background(LinearGradient(colors: [Color(white: 0.3), Color(white: 0.17)], startPoint: .top, endPoint: .bottom),
                    in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(selected ? Theme.accent : Theme.line, lineWidth: selected ? 2.5 : 1))
    }
}

/// The tile that saves the look as a preset.
struct SavePresetTile: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: "plus").font(.system(size: 22, weight: .bold))
                Text("Save").font(.caption2.weight(.bold)).lineLimit(1)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 84)
            .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }
}

extension EnvironmentValues {
    /// Off: the small sentences under the switches stay away (the text panel).
    @Entry var switchNotes = true
}
