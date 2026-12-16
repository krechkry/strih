import SwiftUI

/// Mac (block 29, Krystof 2026-12-02: "Inspector vpravo nahoře jako v DaVinci Resolve"): the column right of the video
/// shows the basic properties of what is selected, one slider per value (`MacSliderRow`): placement (position, scale,
/// rotation), crop, composite (blend mode, opacity), speed and volume. The values are the same ones the panels and
/// the fingers on the preview change, through the same model calls, so keyframes work exactly as they do there: on a
/// keyframe the value changes that keyframe (lime), between keyframes it adds one. A tool panel opened from the bar
/// takes the same column (same width, so the video never jumps) and the Inspector comes back when it closes.
/// iPhone and iPad never show it.
struct MacInspector: View {
    @ObservedObject var model: EditorModel
    /// Opens a full tool panel in the same column ("More…" under a section).
    let open: (EditorSheet) -> Void
    /// Hides the Inspector (the cross; the top bar's Inspector button brings it back).
    let close: () -> Void

    @Environment(\.mac) private var mac
    @AppStorage(UIMode.key) private var uiMode = UIMode.pro.rawValue
    /// Sections folded by a click on their heading (remembered, the 13" screen has room for about one open section).
    @AppStorage("macInspectorFolded") private var foldedRaw = "Composite,Crop"
    /// The speed slider while it is dragged (speed changes the clip's length: one undo step when it is let go).
    @State private var speedDraft: Double?
    /// Autotune is looking for the key before it turns on (a second or so).
    @State private var autotuneFinding = false
    /// Vocoder / Robo while dragged (the voice is made again only when the slider is let go).
    @State private var vocoderDraft: Double?
    @State private var roboDraft: Double?
    /// Tap tempo's taps (block 31).
    @State private var tapper = TapTempo()

    private var pro: Bool { uiMode == UIMode.pro.rawValue }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView(.vertical) {
                // rows 28 + 4 apart like the panels (blok 30, Q-3)
                VStack(alignment: .leading, spacing: mac.pt(4)) {
                    content
                }
                .padding(.horizontal, mac.pt(14))
                .padding(.bottom, mac.pt(14))
            }
            .scrollBounceBehavior(.basedOnSize)
            .contentMargins(.trailing, mac.pt(8), for: .scrollContent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .background(
            RoundedRectangle(cornerRadius: 20)
                .fill(Theme.panel)
                .shadow(color: .black.opacity(0.35), radius: 12)
        )
        // a new selection: the half dragged speed of the last one is gone
        .onChange(of: subjectKey) {
            speedDraft = nil
            vocoderDraft = nil
            roboDraft = nil
            autotuneFinding = false
        }
    }

    // MARK: What is selected

    private enum Subject {
        case none, clip(Int), stack(Int), layer(Int), sound(Int), captions
    }

    private var subject: Subject {
        if let k = model.selectedStackIndex { return .stack(k) }
        if let o = model.selectedOverlayIndex { return .layer(o) }
        if let a = model.selectedAudioIndex { return .sound(a) }
        if let i = model.selectedIndex { return .clip(i) }
        if model.captionsSelected { return .captions }
        return .none
    }

    private var subjectKey: String {
        [model.selectedClipID, model.selectedStackID, model.selectedOverlayID, model.selectedAudioID]
            .map { $0?.uuidString ?? "-" }.joined(separator: "|")
    }

    /// The name and icon on top: what kind of thing the values belong to.
    private var kind: (title: String, icon: String) {
        switch subject {
        case .none: return ("Project", "film.stack")
        case .captions: return ("Captions", "captions.bubble")
        case .stack: return ("Stack group", "square.stack.3d.up")
        case .sound: return ("Sound", "waveform")
        case .clip(let i):
            return model.project.clips[i].still ? ("Photo", "photo") : ("Video clip", "film")
        case .layer(let o):
            let ov = model.project.overlays[o]
            if ov.isText { return ("Text", "textformat") }
            if ov.isAdjustment { return ("Adjustment layer", "slider.horizontal.3") }
            return ov.kind.isVideo ? ("Video layer", "film.stack") : ("Picture layer", "photo.on.rectangle")
        }
    }

    // MARK: Header

    /// The same heading as a tool panel in this column (name, heavy, then the cross; critic K-8 of block 29), so the
    /// column doesn't change its look when a panel replaces the Inspector.
    private var header: some View {
        HStack(spacing: 8) {
            Text(loc(kind.title)).font(.system(size: mac.title, weight: .heavy)).lineLimit(1)
            Spacer(minLength: 0)
            if pro && model.keysSelection { keys }
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: mac.pt(12), weight: .bold))
                    .foregroundStyle(.white.opacity(0.8))
                    .frame(width: mac.pt(26), height: mac.pt(26))
                    .background(Theme.panel2, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(loc("Hide the Inspector"))
            .accessibilityLabel(loc("Hide the Inspector"))
        }
        .padding(.leading, 16)
        .padding(.trailing, 12)
        .frame(maxWidth: .infinity, minHeight: max(44, mac.pt(40)), maxHeight: max(44, mac.pt(40)))
    }

    /// Previous keyframe, the diamond (add or delete the keyframe under the playhead), next keyframe: the same as in
    /// the tool bar, right where the values are.
    private var keys: some View {
        let here = model.keyHere
        return HStack(spacing: 0) {
            keyButton("chevron.left", "Previous keyframe", on: model.canStepKey(-1)) { model.stepAnyKeyframe(-1) }
            keyButton(here ? "diamond.fill" : "diamond", here ? "Delete keyframe" : "Add keyframe", on: true,
                      tint: here ? Theme.accent : .white) { model.toggleAnyKeyframe() }
            keyButton("chevron.right", "Next keyframe", on: model.canStepKey(1)) { model.stepAnyKeyframe(1) }
        }
    }

    private func keyButton(_ icon: String, _ label: String, on: Bool, tint: Color = .white,
                           _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: mac.pt(13), weight: .bold))
                .foregroundStyle(tint.opacity(on ? 0.95 : 0.3))
                .frame(width: mac.pt(28), height: mac.pt(28))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!on)
        .help(loc(label))
        .accessibilityLabel(loc(label))
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        switch subject {
        case .none:
            empty
        case .captions:
            note("Captions have their own panel: style, words, timing and translation.")
            moreButton("Captions", .captions)
        case .sound(let a):
            soundSection(model.project.audio[a])
            autotuneSection
        // the everyday values first (block 29 critic K-3): placement, speed, sound; then opacity and crop (folded)
        case .clip(let i):
            transformSection
            speedSection(clip: i)
            if !model.project.clips[i].still {
                volumeSection
                autotuneSection
            }
            effectsSection
            compositeSection(layer: nil)
            cropSection
        case .stack:
            transformSection
            volumeSection
            autotuneSection
            compositeSection(layer: nil)
            cropSection
        case .layer(let o):
            let ov = model.project.overlays[o]
            if !ov.isAdjustment { transformSection }
            if ov.kind.isVideo {
                layerSpeedSection(ov)
                volumeSection
            }
            if !ov.isAdjustment { effectsSection }
            compositeSection(layer: o)
            if ov.isMedia { cropSection }
        }
    }

    /// Nothing selected: what the column is for, and the project in a few numbers.
    private var empty: some View {
        VStack(alignment: .leading, spacing: mac.pt(10)) {
            note("Click a clip, text or sound on the timeline: its position, scale, rotation, crop, opacity, speed and volume show up here.")
            infoRow("Length", Fmt.time(model.duration))
            infoRow("Clips", "\(model.project.clips.count)")
            infoRow("Layers", "\(model.project.overlays.count)")
            infoRow("Sounds", "\(model.project.audio.count)")
            moreButton("Aspect", .canvas)
            tempoSection
        }
        .padding(.top, mac.pt(4))
    }

    // MARK: Project BPM (block 31)

    /// The project's tempo: on or off, BPM (slider, typed, dragged on the number), tap tempo, the first beat at the
    /// playhead and the bar. The grid shows on the timeline and things snap to it (N / ⌘ as everywhere).
    @ViewBuilder
    private var tempoSection: some View {
        let t = model.project.tempo
        let on = t?.on == true
        section("Project BPM", panel: ("Beats", .beats, nil))
        if isOpen("Project BPM") {
            Toggle(isOn: Binding(get: { on }, set: { model.setTempoOn($0) })) {
                Text(loc("Beats grid")).font(.system(size: mac.textLabel, weight: .medium)).foregroundStyle(.white.opacity(0.75))
            }
            .tint(Theme.accent)
            .frame(minHeight: mac.pt(24))
            MacSliderRow(title: "BPM",
                         value: Binding(get: { t?.bpm ?? model.musicTempo?.bpm.rounded() ?? 120 },
                                        set: { model.dragTempo(bpm: ($0 * 10).rounded() / 10, done: false) }),
                         range: ProjectTempo.range,
                         display: { v in v == v.rounded() ? "\(Int(v))" : String(format: "%.1f", v) },
                         onEditingChanged: { e in if !e { model.tempoDragDone() } },
                         typed: { n in ProjectTempo.clamped(n) },
                         changed: on)
            HStack(spacing: mac.pt(6)) {
                tempoButton("Tap", "hand.tap") {
                    if let bpm = tapper.tap(CACurrentMediaTime()) { model.setTempo(bpm: (bpm * 10).rounded() / 10) }
                }
                tempoButton("First beat here", "arrow.right.to.line") { model.tempoFirstBeatHere() }
            }
            if on, let t {
                HStack(spacing: mac.pt(4)) {
                    ForEach([2, 3, 4, 6], id: \.self) { n in
                        tempoPill("\(n)/\(n == 6 ? 8 : 4)", lit: t.beatsPerBar == n) { model.setBeatsPerBar(n) }
                    }
                }
                HStack(spacing: mac.pt(4)) {
                    ForEach(BeatGrid.notes, id: \.self) { n in
                        tempoPill("1/\(n)", lit: (t.note ?? 4) == n) { model.setTempoNote(n) }
                    }
                }
            }
        }
    }

    private func tempoButton(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(loc(title), systemImage: icon)
                .font(.system(size: mac.textLabel, weight: .semibold))
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: mac.pt(26))
                .background(Theme.panel2, in: RoundedRectangle(cornerRadius: mac.pt(7)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
    }

    private func tempoPill(_ title: String, lit: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: title)
                .font(.system(size: mac.textLabel, weight: .bold).monospacedDigit())
                .foregroundStyle(lit ? .black : .white)
                .frame(maxWidth: .infinity, minHeight: mac.pt(24))
                .background(lit ? Theme.accent : Theme.panel2, in: RoundedRectangle(cornerRadius: mac.pt(6)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(loc(title)).font(.system(size: mac.textLabel, weight: .medium)).foregroundStyle(.white.opacity(0.75))
            Spacer()
            Text(verbatim: value).font(.system(size: mac.textLabel, weight: .semibold).monospacedDigit())
        }
        .frame(minHeight: mac.pt(22))
    }

    // MARK: Transform

    @ViewBuilder
    private var transformSection: some View {
        if let t = model.editedTransform {
            let keyed = model.transformKeyed
            section("Transform", reset: {
                model.setTransform { $0.x = 0; $0.y = 0; $0.scale = 1; $0.rotation = 0 }
            }, canReset: t.x != 0 || t.y != 0 || t.scale != 1 || t.rotation != 0,
               panel: ("Transform", .crop, { model.transformTab = .transform }))
            if isOpen("Transform") {
            plainRow("Position X", t.x * 100, -100...100, keyed, unit: " %") { v, tr in tr.x = v / 100 } reset: { $0.x = 0 }
            plainRow("Position Y", t.y * 100, -100...100, keyed, unit: " %") { v, tr in tr.y = v / 100 } reset: { $0.y = 0 }
            MacSliderRow(title: "Scale",
                         value: Binding(get: { log2(max(t.scale, 0.01)) },
                                        set: { v in model.editTransform { $0.scale = pow(2, v) } }),
                         range: log2(0.1)...log2(5),
                         display: { "\(Int((pow(2, $0) * 100).rounded())) %" },
                         onEditingChanged: lookEdit,
                         reset: { model.setTransform { $0.scale = 1 } },
                         typed: { n in log2(min(max(n / 100, 0.1), 5)) },
                         keyed: keyed, changed: abs(t.scale - 1) > 0.0005)
            plainRow("Rotation", t.rotation * 180 / .pi, -180...180, keyed, unit: "°") { v, tr in
                tr.rotation = v * .pi / 180
            } reset: { $0.rotation = 0 }
            }
        }
    }

    /// One placement value shown in `unit` (percent or degrees).
    private func plainRow(_ title: String, _ shown: Double, _ range: ClosedRange<Double>, _ keyed: Bool, unit: String,
                          set: @escaping (Double, inout ClipTransform) -> Void,
                          reset: @escaping (inout ClipTransform) -> Void) -> some View {
        MacSliderRow(title: title,
                     value: Binding(get: { shown }, set: { v in model.editTransform { set(v, &$0) } }),
                     range: range,
                     display: { "\(Int($0.rounded()))\(unit)" },
                     onEditingChanged: lookEdit,
                     reset: { model.setTransform(reset) },
                     keyed: keyed, changed: abs(shown) > 0.05)
    }

    private func lookEdit(_ editing: Bool) {
        if editing { model.lookEditBegan() } else { model.lookEditEnded() }
    }

    private func liveEdit(_ editing: Bool) {
        if editing { model.liveEditBegan() } else { model.liveEditEnded() }
    }

    // MARK: Crop

    @ViewBuilder
    private var cropSection: some View {
        if model.editsCrop {
            let c = model.editedCrop ?? CropRect()
            let keyed = model.cropKeyed
            section("Crop", reset: {
                var n = c
                n.left = 0; n.right = 0; n.top = 0; n.bottom = 0
                model.setCropShape(n)
            }, canReset: c.kind == .rect && (c.left > 0 || c.right > 0 || c.top > 0 || c.bottom > 0),
               panel: ("Crop", .crop, { model.transformTab = .crop }))
            if isOpen("Crop") {
            if c.kind == .rect {
                cropRow("Left", c.left, other: c.right, keyed) { v in model.editCrop { $0.left = v } }
                cropRow("Right", c.right, other: c.left, keyed) { v in model.editCrop { $0.right = v } }
                cropRow("Top", c.top, other: c.bottom, keyed) { v in model.editCrop { $0.top = v } }
                cropRow("Bottom", c.bottom, other: c.top, keyed) { v in model.editCrop { $0.bottom = v } }
            } else {
                note(c.kind == .ellipse ? "Cropped to an ellipse. Change it in the Crop panel."
                                        : "Cropped to a drawn shape. Change it in the Crop panel.")
            }
            }
        }
    }

    /// One edge cut off, 0 ... 95 % of the picture (never so far that the opposite edge is passed).
    private func cropRow(_ title: String, _ value: Double, other: Double, _ keyed: Bool, set: @escaping (Double) -> Void) -> some View {
        let most = max(0, 0.95 - other)
        return MacSliderRow(title: title,
                            value: Binding(get: { value }, set: { set(min(max($0, 0), most)) }),
                            range: 0...0.95,
                            display: { "\(Int(($0 * 100).rounded())) %" },
                            onEditingChanged: liveEdit,
                            reset: { model.liveEditBegan(); set(0); model.liveEditEnded() },
                            keyed: keyed, changed: value > 0.0005)
    }

    // MARK: Composite

    @ViewBuilder
    private func compositeSection(layer: Int?) -> some View {
        section("Composite")
        if isOpen("Composite") {
        if let o = layer {
            let ov = model.project.overlays[o]
            if !ov.isAdjustment { blendRow(ov) }
            let op = ov.pose(at: model.currentTime).opacity
            MacSliderRow(title: ov.isAdjustment ? "Strength" : "Opacity",
                         value: Binding(get: { op }, set: { model.editOverlayOpacity($0) }),
                         range: ov.isAdjustment ? 0...1 : 0.05...1,
                         display: { "\(Int(($0 * 100).rounded())) %" },
                         onEditingChanged: liveEdit,
                         reset: { model.liveEditBegan(); model.editOverlayOpacity(1); model.liveEditEnded() },
                         keyed: model.isKeyed(.opacity), changed: op < 0.995)
        } else {
            let op = model.adjustLook().opacity
            MacSliderRow(title: "Opacity",
                         value: Binding(get: { op }, set: { v in model.editLook { $0.opacity = v } }),
                         range: 0...1,
                         display: { "\(Int(($0 * 100).rounded())) %" },
                         onEditingChanged: lookEdit,
                         reset: { model.lookEditBegan(); model.editLook { $0.opacity = 1 }; model.lookEditEnded() },
                         keyed: model.isKeyed(.opacity), changed: op < 0.995)
        }
        }
    }

    /// The blend mode as a pop-up menu (the full list of pills is in the layer's Composite panel).
    private func blendRow(_ ov: Overlay) -> some View {
        HStack(spacing: mac.pt(8)) {
            Text(loc("Blend mode"))
                .font(.system(size: mac.textLabel, weight: .medium))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: mac.sliderLabel, alignment: .leading)
            Menu {
                ForEach(BlendMode.allCases, id: \.self) { b in
                    Button { model.setOverlay { $0.blend = b } } label: {
                        if ov.blend == b { Label(loc(b.title), systemImage: "checkmark") } else { Text(loc(b.title)) }
                    }
                }
            } label: {
                HStack {
                    Text(loc(ov.blend.title)).font(.system(size: mac.textLabel, weight: .semibold))
                        .foregroundStyle(ov.blend == .normal ? .white : Theme.accent)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: mac.pt(10), weight: .bold))
                        .foregroundStyle(.white.opacity(0.6))
                }
                .padding(.horizontal, mac.pt(8))
                .frame(height: mac.pt(24))
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: mac.pt(5)))
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .help(loc("Blend mode"))
        }
        .frame(minHeight: mac.sliderRow)
    }

    // MARK: Speed

    @ViewBuilder
    private func speedSection(clip i: Int) -> some View {
        let c = model.project.clips[i]
        if !c.still {
            section("Speed", panel: ("Speed", .speed, nil))
            if isOpen("Speed") {
            if c.hasCurve {
                note("This clip has a speed curve. Change it in the Speed panel or in the Animation band.")
            } else {
                speedRow(current: c.speed) { model.setSpeed($0) }
            }
            }
        }
    }

    @ViewBuilder
    private func layerSpeedSection(_ ov: Overlay) -> some View {
        section("Speed")
        if isOpen("Speed") {
        if (ov.speedCurve?.count ?? 0) >= 2 {
            note("This layer has a speed curve. Change it in the layer's Speed panel.")
        } else {
            speedRow(current: ov.speed) { model.setOverlaySpeed($0) }
        }
        }
    }

    /// Speed on a log slider (0.1x ... 10x, even steps for slower and faster). The clip's length follows the speed,
    /// so the timeline changes once, when the slider is let go (one undo step); the number shows the speed meanwhile.
    private func speedRow(current: Double, set: @escaping (Double) -> Void) -> some View {
        let shown = speedDraft ?? current
        return MacSliderRow(title: "Speed",
                            value: Binding(get: { log2(max(shown, 0.1)) }, set: { speedDraft = pow(2, $0) }),
                            range: log2(0.1)...log2(10),
                            display: { Self.speedText(pow(2, $0)) },
                            onEditingChanged: { editing in
                                if editing {
                                    model.pause()
                                } else if let d = speedDraft {
                                    speedDraft = nil
                                    // a hair off 1x snaps to 1x (the slider has no detent)
                                    set(abs(d - 1) < 0.02 ? 1 : (d * 100).rounded() / 100)
                                }
                            },
                            reset: { speedDraft = nil; set(1) },
                            typed: { n in log2(min(max(n, 0.1), 10)) },
                            changed: abs(shown - 1) > 0.005)
    }

    static func speedText(_ v: Double) -> String {
        let r = (v * 100).rounded() / 100
        let s = r == r.rounded() ? String(Int(r)) : String(format: r * 10 == (r * 10).rounded() ? "%.1f" : "%.2f", r)
        return s + "x"
    }

    // MARK: Volume

    @ViewBuilder
    private var volumeSection: some View {
        if let v = model.editedVolume {
            section("Sound", panel: ("Volume", .volume, nil))
            if isOpen("Sound") {
            HStack(spacing: mac.pt(6)) {
                MacGainRow(gain: v, set: { model.setVolume($0, live: true) },
                           onEditingChanged: { model.volumeEditing($0) },
                           reset: { model.volumeEditing(true); model.setVolume(1, live: true); model.volumeEditing(false) })
                muteButton(muted: v < 0.01) { model.setVolume(v < 0.01 ? 1 : 0, live: false) }
            }
            }
        }
    }

    @ViewBuilder
    private func soundSection(_ a: AudioItem) -> some View {
        section("Sound", panel: ("Audio", .audio, nil))
        if isOpen("Sound") {
        HStack(spacing: mac.pt(6)) {
            MacGainRow(gain: a.volume, set: { model.setAudioVolume($0, done: false) },
                       onEditingChanged: { e in if !e { model.audioVolumeDone() } },
                       reset: { model.setAudioVolume(1, done: true) })
            muteButton(muted: a.volume < 0.01) { model.setAudioVolume(a.volume < 0.01 ? 1 : 0, done: true) }
        }
        }
    }

    private func muteButton(muted: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .font(.system(size: mac.pt(13), weight: .semibold))
                .foregroundStyle(muted ? Theme.accent : .white.opacity(0.85))
                .frame(width: mac.pt(28), height: mac.pt(28))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(loc(muted ? "Unmute" : "Mute"))
    }

    // MARK: Autotune (Mac 1.5)

    /// Autotune on the selected voice (a clip, a Stack, a sound), like its panel: the switch (it finds the key
    /// first), Vocoder and Robo (the voice is made again when a slider is let go) and the song key.
    @ViewBuilder
    private var autotuneSection: some View {
        if model.canAutotune {
            let at = model.editedAutotune
            section("Autotune", panel: ("Autotune", .autotune, nil))
            if isOpen("Autotune") {
                Toggle(isOn: Binding(get: { at != nil || autotuneFinding }, set: { turnAutotune($0) })) {
                    HStack(spacing: mac.pt(6)) {
                        Text(loc("Autotune")).font(.system(size: mac.textLabel, weight: .medium)).foregroundStyle(.white.opacity(0.75))
                        if autotuneFinding && at == nil {
                            ProgressView().controlSize(.mini).tint(Theme.accent)
                            Text(loc("Finding the key…")).font(.system(size: mac.textHelp, weight: .medium)).foregroundStyle(Theme.muted)
                        }
                    }
                }
                .tint(Theme.accent)
                .frame(minHeight: mac.pt(24))
                if let at {
                    autotuneSlider("Vocoder", at.vocoder, draft: $vocoderDraft) { v in var a = at; a.vocoder = v; model.setAutotune(a) }
                    autotuneSlider("Robo", at.robo, draft: $roboDraft) { v in var a = at; a.robo = v; model.setAutotune(a) }
                    keyRow(at)
                }
            }
        }
    }

    private func autotuneSlider(_ title: String, _ value: Double, draft: Binding<Double?>,
                                set: @escaping (Double) -> Void) -> some View {
        MacSliderRow(title: title,
                     value: Binding(get: { draft.wrappedValue ?? value }, set: { draft.wrappedValue = $0 }),
                     range: 0...1,
                     display: { "\(Int(($0 * 100).rounded())) %" },
                     onEditingChanged: { e in
                         if e { model.pause() } else if let v = draft.wrappedValue {
                             draft.wrappedValue = nil
                             set(v < 0.02 ? 0 : min(v, 1))
                         }
                     },
                     reset: { draft.wrappedValue = nil; set(0) },
                     typed: { n in min(max(n / 100, 0), 1) },
                     changed: (draft.wrappedValue ?? value) > 0.005)
    }

    /// The song key: Auto (found in the music or the voice) or one picked by hand.
    private func keyRow(_ at: AutotuneFX) -> some View {
        let czech = AppLanguage.current == "cs"
        let auto = at.found.map { String(format: loc("Auto · %@"), $0.title(czech: czech)) } ?? loc("Auto")
        return HStack(spacing: mac.pt(6)) {
            Text(loc("Song key")).font(.system(size: mac.textLabel, weight: .medium)).foregroundStyle(.white.opacity(0.75))
            Spacer(minLength: 0)
            Menu {
                Button { var a = at; a.key = nil; model.setAutotune(a) } label: {
                    if at.key == nil { Label(auto, systemImage: "checkmark") } else { Text(auto) }
                }
                Divider()
                ForEach(MusicKey.all, id: \.self) { k in
                    Button { var a = at; a.key = k; model.setAutotune(a) } label: {
                        if at.key == k { Label(k.title(czech: czech), systemImage: "checkmark") } else { Text(k.title(czech: czech)) }
                    }
                }
            } label: {
                HStack(spacing: mac.pt(4)) {
                    Text(at.key.map { $0.title(czech: czech) } ?? auto).lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: mac.pt(9), weight: .bold))
                }
                .font(.system(size: mac.textLabel, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, mac.pt(10))
                .frame(minHeight: mac.pt(24))
                .background(Theme.panel2, in: Capsule())
                .contentShape(Capsule())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .frame(minHeight: mac.sliderRow)
    }

    /// The panel's switch (`AutotuneSheet.turn`): on finds the key first, then the voice is made once with it.
    private func turnAutotune(_ on: Bool) {
        guard on else { model.setAutotune(nil); return }
        guard model.editedAutotune == nil, !autotuneFinding else { return }
        model.pause()
        let src = model.autotuneKeySource()
        let selection = [model.selectedClipID, model.selectedStackID, model.selectedAudioID]
        autotuneFinding = true
        Task {
            var found: MusicKey?
            if let s = src {
                found = s.music ? await KeyDetect.key(ofMusicFile: s.url, from: s.from, seconds: s.seconds)
                                : await KeyDetect.key(ofVoiceFile: s.url, from: s.from, seconds: s.seconds)
            }
            autotuneFinding = false
            // the selection moved on meanwhile: nothing to turn on
            guard selection == [model.selectedClipID, model.selectedStackID, model.selectedAudioID] else { return }
            var at = AutotuneSheet.lastUsed
            at.found = found
            model.setAutotune(at)
        }
    }

    // MARK: Effects (Mac 1.5)

    /// The effects on the clip or layer, in the order they go on (the first one first), like the Effects panel's
    /// stack: Adjust opens the panel on that effect, the arrows change the order, the cross takes it off. "Add
    /// effect" lists the ones that fit and aren't on yet. Each change is one undo step (same calls as the panel).
    @ViewBuilder
    private var effectsSection: some View {
        let on = model.selectedFXs
        section("Effects", reset: { model.clearFX() }, canReset: !on.isEmpty, panel: ("Effects", .fx, nil))
        if isOpen("Effects") {
            if on.isEmpty {
                note("No effects yet. Add one here, drag one from the Effects tab or use the Effects panel.")
            }
            ForEach(Array(on.enumerated()), id: \.element.kind) { i, fx in
                effectRow(fx.kind, index: i, all: on)
            }
            addEffectMenu(on)
        }
    }

    private func effectRow(_ k: FXKind, index i: Int, all: [ClipFX]) -> some View {
        HStack(spacing: mac.pt(6)) {
            if all.count > 1 {
                Text(verbatim: "\(i + 1)")
                    .font(.system(size: mac.textLabel, weight: .heavy).monospacedDigit())
                    .foregroundStyle(.black)
                    .frame(width: mac.pt(18), height: mac.pt(18))
                    .background(Theme.accent, in: Circle())
            }
            Image(systemName: k.icon)
                .font(.system(size: mac.pt(12), weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: mac.pt(18))
            Button { adjust(k) } label: {
                Text(loc(k.title))
                    .font(.system(size: mac.textBody, weight: .semibold))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(loc("Adjust"))
            if all.count > 1 {
                effectIcon("chevron.up", "Move up", enabled: i > 0) { move(i, by: -1, all) }
                effectIcon("chevron.down", "Move down", enabled: i < all.count - 1) { move(i, by: 1, all) }
            }
            effectIcon("slider.horizontal.3", "Adjust", enabled: true) { adjust(k) }
            effectIcon("xmark", "Remove", enabled: true) { model.toggleFX(k) }
        }
        .frame(minHeight: mac.sliderRow)
    }

    private func effectIcon(_ icon: String, _ label: String, enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: mac.pt(11), weight: .bold))
                .foregroundStyle(.white.opacity(enabled ? 0.8 : 0.25))
                .frame(width: mac.pt(24), height: mac.pt(24))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .hoverEffect(.highlight)
        .help(loc(label))
        .accessibilityLabel(loc(label))
    }

    /// The effects that fit what is selected and aren't on yet, in the library's order.
    private func addEffectMenu(_ on: [ClipFX]) -> some View {
        let offered = FXKind.library.filter { k in model.fxFits(k) && !on.contains { $0.kind == k } }
        return Menu {
            ForEach(offered, id: \.self) { k in
                Button {
                    // Censor Bar shows nothing until the eyes are found: its settings open right away (like the panel)
                    if k == .censorBar { adjust(k) } else { model.toggleFX(k) }
                } label: { Label(loc(k.title), systemImage: k.icon) }
            }
        } label: {
            HStack(spacing: mac.pt(4)) {
                Image(systemName: "plus")
                Text(loc("Add effect"))
            }
            .font(.system(size: mac.textLabel, weight: .semibold))
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, mac.pt(6))
            .frame(minHeight: mac.pt(24))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(offered.isEmpty)
        .padding(.bottom, mac.pt(6))
    }

    /// Puts it on if it isn't, then opens the Effects panel on its settings.
    private func adjust(_ k: FXKind) {
        model.focusFX(k)
        open(.fx)
    }

    private func move(_ i: Int, by d: Int, _ all: [ClipFX]) {
        let j = i + d
        guard all.indices.contains(i), all.indices.contains(j) else { return }
        var a = all
        a.swapAt(i, j)
        model.setFXOrder(a)
    }

    // MARK: Pieces

    private func isOpen(_ title: String) -> Bool { !foldedRaw.split(separator: ",").contains(Substring(title)) }

    private func toggle(_ title: String) {
        var f = Set(foldedRaw.split(separator: ",").map(String.init))
        if f.contains(title) { f.remove(title) } else { f.insert(title) }
        withAnimation(.easeOut(duration: 0.15)) { foldedRaw = f.sorted().joined(separator: ",") }
    }

    /// A section's heading: a chevron and the name (click folds the section), "Reset section" on the right.
    /// `panel`: the full tool panel for the section (its name, the panel, what to set first), a quiet icon on the
    /// right of the heading (block 29 critic round 2 K-3: a row of its own under each section cost the 13" screen
    /// the Volume row).
    private func section(_ title: String, reset: (() -> Void)? = nil, canReset: Bool = true,
                         panel: (String, EditorSheet, (() -> Void)?)? = nil) -> some View {
        let open = isOpen(title)
        return HStack(spacing: mac.pt(6)) {
            Button { toggle(title) } label: {
                // the name first, the fold arrow on the right (R-33, Q-15)
                HStack(spacing: mac.pt(6)) {
                    Text(loc(title)).font(.system(size: mac.textBody, weight: .bold)).fontWeight(.bold).lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: mac.pt(10), weight: .heavy))
                        .foregroundStyle(.white.opacity(0.6))
                        .rotationEffect(.degrees(open ? 90 : 0))
                        .frame(width: mac.pt(12))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(loc(open ? "Fold" : "Unfold"))
            // only when there is something to reset (a grey Reset looked broken, critic K-10)
            if let reset, open, canReset { MacResetButton(action: reset) }
            if let (name, sheet, before) = panel {
                let help = String(format: loc("Open the %@ panel"), loc(name))
                Button { before?(); self.open(sheet) } label: {
                    Image(systemName: "arrow.up.right.square")
                        .font(.system(size: mac.pt(13), weight: .semibold))
                        .foregroundStyle(.white.opacity(0.7))
                        .frame(width: mac.pt(28), height: mac.pt(28))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .help(help)
                .accessibilityLabel(help)
            }
        }
        .frame(minHeight: mac.sectionRow)
        .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1) }
    }

    private func note(_ s: String) -> some View {
        Text(loc(s))
            .font(.system(size: mac.textHelp, weight: .medium))
            .foregroundStyle(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, mac.pt(2))
    }

    /// A quiet link to the full tool panel ("Transform…"), right-aligned under its section.
    private func moreButton(_ title: String, _ sheet: EditorSheet, before: (() -> Void)? = nil) -> some View {
        HStack {
            Spacer(minLength: 0)
            Button {
                before?()
                open(sheet)
            } label: {
                HStack(spacing: mac.pt(4)) {
                    Text(loc(title) + "…")
                    Image(systemName: "arrow.up.right.square")
                }
                .font(.system(size: mac.textLabel, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, mac.pt(6))
                .frame(minHeight: mac.pt(24))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hoverEffect(.highlight)
            .help(String(format: loc("Open the %@ panel"), loc(title)))
        }
        .padding(.bottom, mac.pt(6))
    }

    private func moreButton(_ title: String, _ sheet: EditorSheet, _ before: @escaping () -> Void) -> some View {
        moreButton(title, sheet, before: before)
    }
}
