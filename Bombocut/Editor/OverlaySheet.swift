import SwiftUI

/// The selected overlay, in tabs. A text has the ones captions have: Text (its words), Style (the same sections and
/// controls, see StyleSections.swift) and Presets. The other parts open on their own: Animation (in / out), Blend (blend mode, opacity, behind subject, sound) and Speed (videos).
struct OverlaySheet: View {
    @ObservedObject var model: EditorModel
    @Environment(\.closePanel) private var close
    @FocusState private var typing: Bool
    @Environment(\.panelCompact) private var compact
    @State private var tab: Tab = .text
    @State private var speed: Double?          // while the speed slider moves
    @State private var snapped = false
    @AppStorage("textStyleTab") private var styleSection = 0
    /// A wheel in Layout is spinning.
    @State private var spinning = false

    enum Tab: String, CaseIterable {
        case text, style, presets, animation, blend, speed
        var title: String {
            switch self {
            case .text: return "Text"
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
        case .text, .style, .presets:
            if case .text = o.kind { return [.text, .style, .presets] }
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
            VStack(alignment: .leading, spacing: 14) {
                // header: tabs, or just Done while typing (the text field below keeps its place, so the keyboard stays)
                HStack(spacing: 6) {
                    if compact {
                        Spacer()
                        EndButton(end: .done) { typing = false }
                    } else {
                        if tabs(o).count == 1 {
                            Text(loc(title(shown, o))).font(.title3.weight(.heavy))
                            Spacer()
                        } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(tabs(o), id: \.self) { t in
                                    StylePanelTab(title: t.title, on: shown == t) { tab = t }
                                }
                            }
                        }
                        }
                        Text(Fmt.duration(o.duration)).font(.subheadline.weight(.bold).monospacedDigit())
                            .foregroundStyle(Theme.muted)
                    }
                }
                if case .text(let text) = o.kind, shown == .text {
                    textField(text)
                    if !compact, o.style.asText.stacked == true { bigWords(text, o) }
                }
                if case .text = o.kind, shown == .style, !compact { StyleSectionTabs(section: $styleSection) }
                if !compact {
                    ScrollView {
                        // landscape iPad: two columns
                        PanelStack(spacing: 18) {
                            switch shown {
                            case .text: EmptyView()   // just the text field above
                            case .style:
                                if case .sticker(_, let color) = o.kind { stickerColor(color, solid: o.kind.isSolid) } else { styleTab(o) }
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
            // its diamond is about the opacity where the opacity is, else about the layer's place
            .onChange(of: shown, initial: true) { _, t in
                model.overlayTabShown = t.rawValue
                model.blendTabOpen = t == .blend
            }
            .onChange(of: model.editTextRequest) { editTapped() }
            .onChange(of: tab) { showWholeText() }
            .onChange(of: styleSection) { showWholeText() }
            .onChange(of: o.style.motion?.anim) { if tab == .presets { showWholeText() } }
        }
    }

    // MARK: Sticker

    /// The one color of a drawn GIF (the muted colors, iOS 1.6 14) or of a color layer (your colors).
    private func stickerColor(_ current: RGBA, solid: Bool) -> some View {
        func paint(_ c: RGBA) -> (inout Overlay) -> Void {
            { o in if case .sticker(let id, _) = o.kind { o.kind = .sticker(id, color: c) } }
        }
        return colors("Color", current, { c in model.setOverlay(paint(c)) }, live: { c in model.editOverlay(paint(c)) },
                      swatches: solid ? nil : GifColors.presets)
    }

    // MARK: Text

    private func textField(_ text: String) -> some View {
        TextField("Text", text: Binding(get: { text }, set: { t in
            model.liveEditBegan()
            model.editOverlay { $0.retype(t) }
        }), axis: .vertical)
        .font(.title3.weight(.bold))
        .lineLimit(1...4)
        .focused($typing)
        .padding(12)
        .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 12))
        .onChange(of: typing) { was, now in
            guard let i = model.selectedOverlayIndex, case .text(let t) = model.project.overlays[i].kind else { return }
            if now && t == loc("Text") {
                // the placeholder word goes away as you start typing
                model.liveEditBegan()
                model.editOverlay { $0.retype("") }
            }
            if was && !now {
                if t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { model.editOverlay { $0.retype(loc("Text")) } }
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

    /// Stacked words: tap one to make it big or small.
    private func bigWords(_ text: String, _ o: Overlay) -> some View {
        let plan = TextPlan(text, style: o.style.asText, words: o.textWords, duration: o.duration)
        let big = plan.cues.flatMap { CaptionStyle.bigWords($0.words.map(\.text), marks: $0.words.map(\.big)) }
        return BigWordChips(words: plan.cues.flatMap { $0.words.map(\.text) }, big: big) { k in
            guard big.indices.contains(k) else { return }
            model.setOverlay { o in
                var own = o.textWords ?? TextWords()
                var marks = own.big.flatMap { $0.count == big.count ? $0 : nil } ?? Array(repeating: nil, count: big.count)
                marks[k] = !big[k]
                own.big = marks
                o.textWords = own
            }
        }
    }

    // MARK: Style

    /// The same sections and controls as captions have (StyleSections.swift).
    @ViewBuilder
    private func styleTab(_ o: Overlay) -> some View {
        if case .text(let t) = o.kind {
            let s = o.style.asText
            let section = StyleSection(rawValue: styleSection) ?? .layout
            StyleSectionView(section: section, s: s, base: Overlay.defaultTextStyle, sample: t, sizes: 0.03...0.4, notes: false,
                             hands: hands, preview: { showWholeText(); model.previewOverlayAnim() },
                             layout: { layoutSection(o, s) }, pace: { paceSlider(s) })
                .environment(\.switchNotes, false)
            ApplyRow(model: model, kind: section == .font ? .textFont : .textStyle)
        }
    }

    private var hands: StyleHands {
        StyleHands(set: { change in model.setOverlay { $0.restyle(change) } },
                   live: { change in model.editOverlay { $0.restyle(change) } },
                   began: { model.liveEditBegan() }, ended: { model.liveEditEnded() })
    }

    @ViewBuilder
    private func layoutSection(_ o: Overlay, _ s: CaptionStyle) -> some View {
        let m = s.motion ?? TextMotion()
        SidesToggle(sides: [("As typed", "text.alignleft"), ("1 line", "minus"), ("2 lines", "equal")], picked: min(m.lines ?? 0, 2)) { n in
            setCut(CaptionCut(lines: n))
        }
        CutWheels(chars: m.chars ?? 0, words: s.maxWords ?? 0, freeChars: true, live: liveCut, set: setCut)
        PanelBreak()
        OnOffRow(title: "Behind subject", isOn: o.behindSubject) { v in model.setOverlay { $0.behindSubject = v } }
        OnOffRow(title: "Stacked words", isOn: s.stacked == true) { v in hands.set { $0.stacked = v ? true : nil } }
    }

    /// A wheel while it spins: shown at once, one undo step when it rests.
    private func liveCut(_ cut: CaptionCut) {
        if !spinning {
            spinning = true
            hands.began()
        }
        hands.live(cut.applyToText)
    }

    private func setCut(_ cut: CaptionCut) {
        guard spinning else { hands.set(cut.applyToText); return }
        spinning = false
        hands.live(cut.applyToText)
        hands.ended()
    }

    /// How fast the words come, where that is up to you (Highlight and Bounce go through the whole text while it is on).
    @ViewBuilder
    private func paceSlider(_ s: CaptionStyle) -> some View {
        if s.anim.bringsWords || (s.maxWords != nil && !s.anim.goesThroughWords) {
            StyleSlider(title: "Pace", value: s.motion?.pace ?? TextMotion.usualPace, def: TextMotion.usualPace,
                        range: TextMotion.paces, hands: hands, ended: { model.previewOverlayAnim() }) { v in { $0.motion?.pace = v } }
        }
    }

    /// Style and Presets change how the text looks, so all of it has to be on screen: from where its words are still
    /// coming in (or fading) the playhead goes to where they are there. A text that doesn't move leaves it alone.
    private func showWholeText() {
        guard tab == .style || tab == .presets, let i = model.selectedOverlayIndex else { return }
        let o = model.project.overlays[i]
        guard case .text(let t) = o.kind, o.style.motion != nil else { return }
        let s = o.style.asText
        let plan = TextPlan(t, style: s, words: o.textWords, duration: o.duration)
        guard !plan.still else { return }
        let now = model.currentTime
        let inside = now >= o.start && now < o.end
        let local = plan.offset + (inside ? now - o.start : 0)
        let whole = plan.shown(at: local, s.anim)
        if inside, whole.contains(local) { return }
        model.pause()
        let to = o.start + min(whole.lowerBound + 0.03, whole.upperBound) - plan.offset
        model.scrub(to: min(max(to, o.start), max(o.start, o.end - 0.03)))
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
            .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
        HStack(spacing: 10) {
            pill("Duplicate", on: false) { model.duplicateOverlay() }
            pill("Delete", on: false) { model.deleteOverlay(); close() }
        }
    }

    @ViewBuilder
    private func layerBlend(_ o: Overlay) -> some View {
        section("Blend") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(BlendMode.allCases, id: \.self) { b in
                        pill(b.title, on: o.blend == b) { model.setOverlay { $0.blend = b } }
                    }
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
                .font(.footnote.weight(.bold)).foregroundStyle(Theme.accent)
                .fixedSize(horizontal: false, vertical: true)
        }
        HStack(alignment: .firstTextBaseline) {
            Text(Fmt.speed(v))
                .font(.system(size: 44, weight: .heavy).monospacedDigit())
                .doubleTapNumberReset { model.setOverlaySpeed(1) }
            Spacer()
            Text(verbatim: "\(Fmt.duration(o.duration)) → \(Fmt.duration(full / max(v, 0.01)))")
                .font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(Theme.muted)
        }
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
        HStack(spacing: 8) {
            ForEach(Self.ticks, id: \.self) { t in
                pill(Fmt.speed(t), on: !o.isCurved && abs(v - t) < 0.001) { speed = nil; model.setOverlaySpeed(t) }
            }
        }
        PanelBreak()
        Text("The video overlay plays faster or slower; its sound keeps its pitch.")
            .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
        if UIMode.isPro && model.project.overlays.filter({ $0.kind.isVideo }).count > 1 {
            ApplyRow(model: model, kind: .overlaySpeed)
        }
    }

    // MARK: Parts

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(loc(title)).font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
            content()
        }
    }

    private func pill(_ title: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(loc(title)).font(.subheadline.weight(.bold))
                .lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(on ? .black : .white)
                .padding(.horizontal, 14).frame(height: 36)
                .background(on ? Theme.accent : Theme.panel2, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func slider(_ title: String, value: Double, def: Double, in range: ClosedRange<Double>, keyed: Bool = false,
                        _ set: @escaping (Double) -> Void) -> some View {
        section(title) {
            BSlider(value: Binding(get: { value }, set: set), in: range, onEditingChanged: { e in
                if e { model.liveEditBegan() } else { model.liveEditEnded() }
            })
            .keyed(keyed)
            .doubleTapReset { model.liveEditBegan(); set(def); model.liveEditEnded() }
        }
    }

    private func colors(_ title: String, _ current: RGBA, _ set: @escaping (RGBA) -> Void,
                        live: ((RGBA) -> Void)? = nil, swatches: [GifSwatch]? = nil) -> some View {
        section(title) {
            ColorControl(current: current, swatches: swatches, set: set,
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

    private func row(_ title: String, _ current: MotionAnim, _ duration: Double,
                     pick: @escaping (MotionAnim) -> Void, dur: @escaping (Double) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(loc(title)).font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                Spacer()
                if current != .none {
                    Text(String(format: "%.1fs", duration)).font(.subheadline.weight(.bold).monospacedDigit())
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 8) {
                    ForEach(choices, id: \.self) { a in
                        Button { pick(a) } label: {
                            PreviewTile(title: a.title, selected: current == a) {
                                InOutPreview(anim: a, exiting: title == "Out", picture: picture)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            if current != .none {
                BSlider(value: Binding(get: { duration }, set: dur), in: 0.1...max(0.2, min(2, maxLength / 2)),
                       onEditingChanged: { e in if e { began() } else { ended(); preview() } })
                    .doubleTapReset { began(); dur(0.4); ended(); preview() }
            }
        }
    }
}
