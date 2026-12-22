import SwiftUI

/// The selected overlay, in tabs: Text (words, font, color, size), Style (outline, box, shadow),
/// Animation (in / out), Blend (blend mode, opacity, behind subject, sound) and Speed (videos).
struct OverlaySheet: View {
    @ObservedObject var model: EditorModel
    @Environment(\.closePanel) private var close
    @FocusState private var typing: Bool
    @Environment(\.panelCompact) private var compact
    /// Mac: the tall panel beside the video shows a text's Presets, Font and Style one under the other.
    @Environment(\.panelSide) private var side
    @State private var tab: Tab = .text
    @State private var speed: Double?          // while the speed slider moves
    @State private var snapped = false

    enum Tab: String, CaseIterable {
        case text, font, style, presets, animation, blend, speed
        var title: String {
            switch self {
            case .text: return "Text"
            case .font: return "Font"
            case .style: return "Style"
            case .presets: return "Presets"
            case .animation: return "Animation"
            case .blend: return "Blend"
            case .speed: return "Speed"
            }
        }
    }

    /// Each part has its own button in the overlay toolbar (Text, Transition, Composite, Speed), so the panel shows
    /// only that part; a text's words and its style stay together.
    private func tabs(_ o: Overlay) -> [Tab] {
        switch tab {
        case .text, .font, .style, .presets:
            if case .text = o.kind { return UIMode.isPro ? [.text, .font, .style, .presets] : [.text, .font, .presets] }
            if o.kind.isSticker { return [.style] }   // a sticker's Style is its color
            return [.animation]
        case .speed: return o.kind.isVideo ? [.speed] : [.animation]
        case .animation, .blend: return [tab]
        }
    }

    /// An adjustment layer's two parts have their own names (its only transition is a fade).
    private func title(_ t: Tab, _ o: Overlay) -> String {
        if o.kind.isSticker, t == .style { return "Color" }
        guard o.isAdjustment else { return t.title }
        switch t {
        case .animation: return "Transition"
        case .blend: return "Opacity"
        default: return t.title
        }
    }

    /// The overlay toolbar asked for a tab (Speed).
    private func takeRequestedTab() {
        guard let raw = model.overlayTab else { return }
        model.overlayTab = nil
        if let t = Tab(rawValue: raw) { tab = t }
    }

    var body: some View {
        // follows the playhead: since 1.5 the time is on `model.clock`, which doesn't redraw the editor
        PlayheadReader(clock: model.clock) { _ in timedBody }
    }

    @ViewBuilder private var timedBody: some View {
        if let i = model.selectedOverlayIndex {
            let o = model.project.overlays[i]
            let shown = tabs(o).contains(tab) ? tab : tabs(o)[0]
            // Mac: a text's tabs all at once (the words on top, then Presets, Font, Style)
            let stacked = side && !compact && tabs(o).count > 1
            VStack(alignment: .leading, spacing: 14) {
                // header: tabs, or just Done while typing (the text field below keeps its place, so the keyboard stays)
                HStack(spacing: 6) {
                    if compact {
                        Spacer()
                        DoneCheck(size: 32, fill: Theme.check, ink: Theme.bg) { typing = false }
                    } else {
                        if stacked {
                            // Mac: the panel's title already says Text (K-17)
                            if !Device.mac { Text(loc("Text")).font(.pTitle3.weight(.heavy)) }
                            Spacer()
                        } else if tabs(o).count == 1 {
                            Text(loc(title(shown, o))).font(.pTitle3.weight(.heavy))
                            Spacer()
                        } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(tabs(o), id: \.self) { t in
                                    Button { tab = t } label: {
                                        Text(loc(t.title)).font(.pSubheadline.weight(.bold))
                                            .lineLimit(1).minimumScaleFactor(Device.mac ? max(0.7, 0.9) : 0.7)
                                            .foregroundStyle(shown == t ? .black : .white)
                                            .padding(.horizontal, 14).frame(height: 36)
                                            .background(shown == t ? Theme.accent : Theme.panel2, in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        }
                        Text(Fmt.duration(o.duration)).font(.pSubheadline.weight(.bold).monospacedDigit())
                            .foregroundStyle(Theme.muted)
                    }
                }
                if case .text(let text) = o.kind, shown == .text || stacked { textField(text) }
                if stacked {
                    ScrollView { textSections(o).padding(.top, 6).padding(.bottom, 30) }
                        .scrollIndicators(.hidden)
                } else if !compact {
                    ScrollView {
                        // landscape iPad: two columns
                        PanelStack(spacing: 18) {
                            switch shown {
                            case .text: EmptyView()   // just the text field above (size and spacing are in Font)
                            case .font: fontTab(o)
                            case .style:
                                if case .sticker(_, let color) = o.kind { stickerColor(color) } else { styleTab(o.style) }
                            case .presets:
                                TextPresetsTab(model: model, style: o.style)
                                ApplyRow(model: model, kind: .textStyle)
                            case .animation: animationTab(o)
                            case .blend: blendTab(o)
                            case .speed: speedTab(o)
                            }
                        }
                        .padding(.bottom, 30)
                    }
                    .scrollIndicators(.hidden)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .frame(maxHeight: .infinity, alignment: .top)
            .onAppear {
                if case .text = o.kind { if model.focusNewText { tab = .text } } else { tab = .animation }
                takeRequestedTab()
            }
            .onChange(of: model.overlayTab) { takeRequestedTab() }
            .onChange(of: model.editTextRequest) { editTapped() }
        }
    }

    // MARK: Sticker

    /// A Bombo sticker's one color (lime unless picked otherwise).
    private func stickerColor(_ current: RGBA) -> some View {
        func paint(_ c: RGBA) -> (inout Overlay) -> Void {
            { o in if case .sticker(let id, _) = o.kind { o.kind = .sticker(id, color: c) } }
        }
        return colors("Color", current, { c in model.setOverlay(paint(c)) }, live: { c in model.editOverlay(paint(c)) })
    }

    // MARK: Text

    /// Mac: Presets (a grid across the width), Font and Style (Advanced) one under the other, no tabs.
    private func textSections(_ o: Overlay) -> some View {
        VStack(alignment: .leading, spacing: 26) {
            SideSection(title: "Presets", line: false) {
                TextPresetsTab(model: model, style: o.style)
            }
            SideSection(title: "Font") {
                PanelStack(spacing: 18) { fontTab(o) }
            }
            if UIMode.isPro {
                SideSection(title: "Style") {
                    PanelStack(spacing: 18) { styleTab(o.style) }
                }
            }
        }
    }

    private func textField(_ text: String) -> some View {
        TextField("Text", text: Binding(get: { text }, set: { t in
            model.liveEditBegan()
            model.editOverlay { $0.kind = .text(t) }
        }), axis: .vertical)
        .font(.pTitle3.weight(.bold))
        .lineLimit(1...4)
        .focused($typing)
        .padding(12)
        .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 12))
        .onChange(of: typing) { was, now in
            guard let i = model.selectedOverlayIndex, case .text(let t) = model.project.overlays[i].kind else { return }
            if now && t == loc("Text") {
                // the placeholder word goes away as you start typing
                model.liveEditBegan()
                model.editOverlay { $0.kind = .text("") }
            }
            if was && !now {
                if t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { model.editOverlay { $0.kind = .text(loc("Text")) } }
                model.liveEditEnded()
            }
        }
        .onAppear {
            if model.focusNewText {
                model.focusNewText = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { typing = true }
            }
        }
    }

    /// A text was tapped on the preview while this panel was already open.
    private func editTapped() {
        model.focusNewText = false
        tab = .text
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { typing = true }
    }

    @ViewBuilder
    private func textLook(_ s: CaptionStyle) -> some View {
        slider("Size", value: s.size, def: Overlay.defaultTextStyle.size, in: 0.03...0.4) { v in model.editOverlay { $0.style.size = v } }
        PanelBreak()
        slider("Letter spacing", value: s.tracking, def: Overlay.defaultTextStyle.tracking, in: -0.2...1) { v in model.editOverlay { $0.style.tracking = v } }
        slider("Line spacing", value: s.lineSpacing, def: Overlay.defaultTextStyle.lineSpacing, in: 0.2...4) { v in model.editOverlay { $0.style.lineSpacing = v } }
    }

    // MARK: Style

    // MARK: Font

    @ViewBuilder
    private func fontTab(_ o: Overlay) -> some View {
        if case .text(let t) = o.kind {
            FontMenu(style: o.style, sample: t, pick: { c in model.setOverlay { c.apply(&$0.style) } },
                     began: { model.liveEditBegan() },
                     live: { c in model.editOverlay { c.apply(&$0.style) } },
                     ended: { model.liveEditEnded() })
            // size and spacing live with the font (Krystof, 2026-11-29; they were on the Text tab)
            PanelBreak()
            textLook(o.style)
            ApplyRow(model: model, kind: .textFont)
        }
    }

    @ViewBuilder
    private func styleTab(_ s: CaptionStyle) -> some View {
        colors("Color", s.text, { c in model.setOverlay { $0.style.text = c } },
               live: { c in model.editOverlay { $0.style.text = c } })
        colors("Outline", s.stroke, { c in model.setOverlay { $0.style.stroke = c } },
               live: { c in model.editOverlay { $0.style.stroke = c } })
        slider("Outline width", value: s.strokeWidth, def: Overlay.defaultTextStyle.strokeWidth, in: 0...2) { v in model.editOverlay { $0.style.strokeWidth = v } }
        if s.strokeWidth > 0 {
            OnOffRow(title: "Outline outside only", isOn: s.strokeOutside) { v in model.setOverlay { $0.style.strokeOutside = v } }
        }
        PanelBreak()
        OnOffRow(title: "Shadow", isOn: s.shadow) { v in model.setOverlay { $0.style.shadow = v } }
        if s.shadow {
            slider("Shadow opacity", value: s.shadowOpacity, def: Overlay.defaultTextStyle.shadowOpacity, in: 0.05...1) { v in model.editOverlay { $0.style.shadowOpacity = v } }
            slider("Shadow blur", value: s.shadowBlur, def: Overlay.defaultTextStyle.shadowBlur, in: 0...1.2) { v in model.editOverlay { $0.style.shadowBlur = v } }
            slider("Shadow distance", value: s.shadowDistance, def: Overlay.defaultTextStyle.shadowDistance, in: 0...0.6) { v in model.editOverlay { $0.style.shadowDistance = v } }
            slider("Shadow angle", value: s.shadowAngle, def: Overlay.defaultTextStyle.shadowAngle, in: 0...360) { v in model.editOverlay { $0.style.shadowAngle = v } }
        }
        OnOffRow(title: "Box", isOn: s.box) { v in model.setOverlay { $0.style.box = v } }
        if s.box {
            colors("Box color", s.boxColor, { c in model.setOverlay { $0.style.boxColor = c } },
                   live: { c in model.editOverlay { $0.style.boxColor = c } })
            slider("Box opacity", value: s.boxOpacity, def: Overlay.defaultTextStyle.boxOpacity, in: 0.1...1) { v in model.editOverlay { $0.style.boxOpacity = v } }
        }
        OnOffRow(title: "Capital letters", isOn: s.caps) { v in model.setOverlay { $0.style.caps = v } }
        ApplyRow(model: model, kind: .textStyle)
    }

    // MARK: Animation

    @ViewBuilder
    private func animationTab(_ o: Overlay) -> some View {
        AnimEditor(anim: o.isAdjustment ? o.anim.fadesOnly : o.anim, maxLength: o.duration,
                   set: { a in model.setOverlay { $0.anim = a } },
                   live: { a in model.editOverlay { $0.anim = a } },
                   began: { model.liveEditBegan() }, ended: { model.liveEditEnded() },
                   preview: { model.previewOverlayAnim() },
                   choices: o.isAdjustment ? [.none, .fade] : MotionAnim.animations)
    }

    // MARK: Blend

    @ViewBuilder
    private func blendTab(_ o: Overlay) -> some View {
        if o.isAdjustment { adjustmentStrength(o) } else { layerBlend(o) }
    }

    /// An adjustment layer: how much of its change shows (keyframes work like a layer's opacity).
    @ViewBuilder
    private func adjustmentStrength(_ o: Overlay) -> some View {
        slider("Opacity", value: o.pose(at: model.currentTime).opacity, def: 1, in: 0...1,
               keyed: model.isKeyed(.opacity)) { v in model.editOverlayOpacity(v) }
        Text("Changes everything under it: the clips and the layers in the rows below. Layers above it stay as they are.")
            .font(.pFootnote.weight(.semibold)).foregroundStyle(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
        HStack(spacing: 10) {
            pill("Duplicate", on: false) { model.duplicateOverlay() }
            pill("Delete", on: false) { model.deleteOverlay(); close() }
        }
    }

    @ViewBuilder
    private func layerBlend(_ o: Overlay) -> some View {
        section("Blend") {
            // Mac: wraps onto more lines, every blend mode in view
            PillRow {
                ForEach(BlendMode.allCases, id: \.self) { b in
                    pill(b.title, on: o.blend == b) { model.setOverlay { $0.blend = b } }
                }
            }
        }
        slider("Opacity", value: o.pose(at: model.currentTime).opacity, def: 1, in: 0.05...1,
               keyed: model.isKeyed(.opacity)) { v in model.editOverlayOpacity(v) }
        PanelBreak()
        OnOffRow(title: "Behind subject", subtitle: "Needs a subject mask on the clip below (Mask tool)",
                 isOn: o.behindSubject) { v in model.setOverlay { $0.behindSubject = v } }
        if model.project.overlays.count > 1 { ApplyRow(model: model, kind: .overlayStyle) }
        HStack(spacing: 10) {
            pill("Duplicate", on: false) { model.duplicateOverlay() }
            pill("Delete", on: false) { model.deleteOverlay(); close() }
        }
    }

    // MARK: Speed (video overlays)

    private static let ticks: [Double] = [0.25, 0.5, 1, 2, 4]

    @ViewBuilder
    private func speedTab(_ o: Overlay) -> some View {
        let v = speed ?? o.speed
        // source seconds it plays now
        let full = o.isCurved ? o.sourceTime(at: o.end) - o.sourceTime(at: o.start) : o.duration * o.speed
        if o.isCurved {
            Label(loc("Plays the speed curve of its clip. Pick a speed to replace it."), systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                .font(.pFootnote.weight(.bold)).foregroundStyle(Theme.accent)
                .fixedSize(horizontal: false, vertical: true)
        }
        HStack(alignment: .firstTextBaseline) {
            Text(Fmt.speed(v))
                .font(.ms(44, weight: .heavy).monospacedDigit())
                .doubleTapNumberReset { model.setOverlaySpeed(1) }
            Spacer()
            Text(verbatim: "\(Fmt.duration(o.duration)) → \(Fmt.duration(full / max(v, 0.01)))")
                .font(.pSubheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(Theme.muted)
        }
        if Device.mac {
            MacSliderRow(title: "Speed", value: Binding(
                get: { log10(max(v, 0.1)) },
                set: { x in
                    var s = pow(10, x)
                    for t in Self.ticks where abs(log10(t) - x) < 0.025 { s = t }
                    speed = (s * 100).rounded() / 100
                }
            ), range: -1...1, display: { Fmt.speed(pow(10, $0)) }, onEditingChanged: { editing in
                if !editing, let s = speed { model.setOverlaySpeed(s); speed = nil }
            }, reset: { speed = nil; model.setOverlaySpeed(1) }, typed: { log10(min(max($0, 0.1), 10)) })
        } else {
            BSlider(value: Binding(
                get: { log10(max(v, 0.1)) },
                set: { x in
                    var s = pow(10, x)
                    var hit = false
                    for t in Self.ticks where abs(log10(t) - x) < 0.025 { s = t; hit = true }
                    if hit && !snapped { UISelectionFeedbackGenerator().selectionChanged() }
                    snapped = hit
                    speed = (s * 100).rounded() / 100
                }
            ), in: -1...1, onEditingChanged: { editing in
                if !editing, let s = speed { model.setOverlaySpeed(s); speed = nil }
            })
            .doubleTapReset { speed = nil; model.setOverlaySpeed(1) }
        }
        HStack(spacing: 8) {
            ForEach(Self.ticks, id: \.self) { t in
                pill(Fmt.speed(t), on: !o.isCurved && abs(v - t) < 0.001) { speed = nil; model.setOverlaySpeed(t) }
            }
        }
        PanelBreak()
        HStack {
            Image(systemName: "waveform").font(.pBody.weight(.semibold)).frame(width: 24)
            Text("Keep pitch").font(.pBody.weight(.semibold))
            Spacer()
            Toggle("", isOn: Binding(get: { o.keepsPitch }, set: { model.setPitch($0) }))
                .labelsHidden()
        }
        if UIMode.isPro && model.project.overlays.filter({ $0.kind.isVideo }).count > 1 {
            ApplyRow(model: model, kind: .overlaySpeed)
        }
    }

    // MARK: Parts

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(loc(title)).font(.pSubheadline.weight(.bold)).foregroundStyle(Theme.muted)
            content()
        }
    }

    private func pill(_ title: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(loc(title)).font(.pSubheadline.weight(.bold))
                .lineLimit(1).minimumScaleFactor(Device.mac ? max(0.7, 0.9) : 0.7)
                .foregroundStyle(on ? .black : .white)
                .padding(.horizontal, 14).frame(height: 36)
                .background(on ? Theme.accent : Theme.panel2, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func slider(_ title: String, value: Double, def: Double, in range: ClosedRange<Double>, keyed: Bool = false,
                        _ set: @escaping (Double) -> Void) -> some View {
        if Device.mac {
            MacSliderRow(title: title, value: Binding(get: { value }, set: set), range: range,
                         display: MacSliderRow.display(for: title), onEditingChanged: { e in
                if e { model.liveEditBegan() } else { model.liveEditEnded() }
            }, reset: { model.liveEditBegan(); set(def); model.liveEditEnded() }, keyed: keyed)
        } else {
        section(title) {
            BSlider(value: Binding(get: { value }, set: set), in: range, onEditingChanged: { e in
                if e { model.liveEditBegan() } else { model.liveEditEnded() }
            })
            .keyed(keyed)
            .doubleTapReset { model.liveEditBegan(); set(def); model.liveEditEnded() }
        }
        }
    }

    private func colors(_ title: String, _ current: RGBA, _ set: @escaping (RGBA) -> Void,
                        live: ((RGBA) -> Void)? = nil) -> some View {
        section(title) {
            ColorControl(current: current, set: set,
                         began: live == nil ? nil : { model.liveEditBegan() },
                         live: live,
                         ended: live == nil ? nil : { model.liveEditEnded() })
        }
    }

}

/// In / out animation picker with lengths, shared by overlays and clips.
struct AnimEditor: View {
    let anim: AnimPair
    let maxLength: Double
    let set: (AnimPair) -> Void          // one undo step
    let live: (AnimPair) -> Void         // while a slider moves
    let began: () -> Void
    let ended: () -> Void
    let preview: () -> Void
    /// Only the way in (true) or only the way out (false); nil shows both.
    var only: Bool? = nil
    /// The ways in / out to pick from.
    var choices: [MotionAnim] = MotionAnim.animations
    @Environment(\.panelSide) private var side
    /// Clips and Stacks: the previews move a little picture instead of a sample word.
    var picture = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if only != false {
                row("In", anim.inAnim, anim.inDur) { a in var n = anim; n.inAnim = a; set(n); preview() }
                    dur: { d in var n = anim; n.inDur = d; live(n) }
            }
            if only != true {
                row("Out", anim.outAnim, anim.outDur) { a in var n = anim; n.outAnim = a; set(n); preview() }
                    dur: { d in var n = anim; n.outDur = d; live(n) }
            }
        }
    }

    private func tile(_ a: MotionAnim, _ current: MotionAnim, exiting: Bool, pick: @escaping (MotionAnim) -> Void) -> some View {
        Button { pick(a) } label: {
            PreviewTile(title: a.title, selected: current == a, width: side ? nil : 84) {
                InOutPreview(anim: a, exiting: exiting, picture: picture)
            }
        }
        .buttonStyle(.plain)
    }

    private func row(_ title: String, _ current: MotionAnim, _ duration: Double,
                     pick: @escaping (MotionAnim) -> Void, dur: @escaping (Double) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(loc(title)).font(.pSubheadline.weight(.bold)).foregroundStyle(Theme.muted)
                Spacer()
                if current != .none {
                    Text(String(format: "%.1fs", duration)).font(.pSubheadline.weight(.bold).monospacedDigit())
                }
            }
            if side {
                // Mac: every way in / out in view, a grid across the panel
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                    ForEach(choices, id: \.self) { a in tile(a, current, exiting: title == "Out", pick: pick) }
                }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(choices, id: \.self) { a in tile(a, current, exiting: title == "Out", pick: pick) }
                    }
                }
            }
            if current != .none {
                if Device.mac {
                    MacSliderRow(title: "Length", value: Binding(get: { duration }, set: dur), range: 0.1...max(0.2, min(2, maxLength / 2)),
                                 display: { String(format: "%.1f s", $0) },
                                 onEditingChanged: { e in if e { began() } else { ended(); preview() } },
                                 reset: { began(); dur(0.4); ended(); preview() }, typed: { $0 })
                } else {
                    BSlider(value: Binding(get: { duration }, set: dur), in: 0.1...max(0.2, min(2, maxLength / 2)),
                           onEditingChanged: { e in if e { began() } else { ended(); preview() } })
                        .doubleTapReset { began(); dur(0.4); ended(); preview() }
                }
            }
        }
    }
}
