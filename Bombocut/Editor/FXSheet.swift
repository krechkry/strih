import SwiftUI
import UIKit

// MARK: Model actions

extension EditorModel {
    /// What the Effects panel works on: the selected text, picture or video layer (iOS 1.4.1), else the selected clip.
    enum FXTarget: Equatable {
        case clip(Int), layer(Int)
    }

    var fxTarget: FXTarget? {
        if let oi = selectedOverlayIndex { return project.overlays[oi].isAdjustment ? nil : .layer(oi) }
        return selectedIndex.map { .clip($0) }
    }

    /// The panel is on a layer (text, picture, video), not a clip.
    var fxOnLayer: Bool { if case .layer = fxTarget { return true }; return false }

    /// The effects the selected clip or layer can take (a text doesn't take VHS or Dadcam, see `FXKind.fits`).
    func fxFits(_ kind: FXKind) -> Bool {
        if case .layer(let oi) = fxTarget { return kind.fits(project.overlays[oi]) }
        return true
    }

    private func fxValue(in p: Project, _ t: FXTarget) -> ClipFX? {
        switch t {
        case .clip(let i): return p.clips[i].fx
        case .layer(let oi): return p.overlays[oi].fx
        }
    }

    private func storeFX(in p: inout Project, _ t: FXTarget, _ fx: ClipFX?) {
        switch t {
        case .clip(let i): p.clips[i].fx = fx
        case .layer(let oi): p.overlays[oi].fx = fx
        }
    }

    /// The selected clip's (or layer's) effect.
    var selectedFX: ClipFX? { fxTarget.flatMap { fxValue(in: project, $0) } }

    /// Puts an effect on the selected clip or layer (nil: none). One each: another one replaces it, with a short note.
    func setFX(_ kind: FXKind?) {
        guard let t = fxTarget else { return }
        let old = fxValue(in: project, t)
        guard old?.kind != kind else { return }
        if let kind {
            guard fxFits(kind) else { return }
            if old != nil {
                showToast(fxOnLayer ? loc("Only one effect per layer, replacing the previous one")
                          : loc("Only one effect per clip, replacing the previous one"))
            }
            mutateLook { self.storeFX(in: &$0, t, ClipFX.remembered(kind)) }
        } else {
            mutateLook { self.storeFX(in: &$0, t, nil) }
        }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    /// A slider moving (wrap in liveEditBegan / liveEditEnded): seen right away, remembered for next time.
    func editFX(_ change: (inout ClipFX) -> Void) {
        guard let t = fxTarget, var fx = fxValue(in: project, t) else { return }
        change(&fx)
        storeFX(in: &project, t, fx)
        publishLook()
        fx.remember()
    }

    /// A tap (a style, a switch, a new seed): one undo step, remembered for next time.
    func changeFX(_ change: (inout ClipFX) -> Void) {
        guard let t = fxTarget, var fx = fxValue(in: project, t) else { return }
        change(&fx)
        guard fx != fxValue(in: project, t) else { return }
        mutateLook { self.storeFX(in: &$0, t, fx) }
        fx.remember()
    }

    /// The effect's factory settings (also what it starts with next time).
    func resetFX() {
        guard let t = fxTarget, let fx = fxValue(in: project, t) else { return }
        let fresh = ClipFX.factory(fx.kind)
        mutateLook { self.storeFX(in: &$0, t, fresh) }
        fresh.remember()
    }
}

// MARK: Panel

/// Effects: pick one for the clip (or none) from the library; its settings are behind Adjust.
struct FXSheet: View {
    @ObservedObject var model: EditorModel
    /// The picked effect's details (Adjust) instead of the library.
    @State private var adjusting = false

    var body: some View {
        ScrollView {
            PanelStack(spacing: 16, span: 1) {
                if model.fxTarget != nil {
                    let fx = model.selectedFX
                    if adjusting, let fx {
                        AdjustHeader(title: fx.kind.title) { adjusting = false }
                        switch fx.kind {
                        case .cameraShake: shakeControls(fx.shakeSettings)
                        case .censor: censorControls(fx.censorSettings)
                        case .censorBar: censorBarControls(fx.censorSettings)
                        case .vhs: vhsControls(fx.vhsSettings)
                        case .dropShadow: shadowControls(fx.shadowSettings)
                        case .stopMotion: stopMotionControls(fx.stopMotionSettings)
                        case .slowShutter: slowShutterControls(fx.slowShutterSettings)
                        case .dadcam: DadcamControls(model: model, d: fx.dadcamSettings)
                        case .contactShadow: contactControls(fx.contactSettings)
                        }
                        Button { model.resetFX() } label: {
                            Text("Reset").font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity).frame(height: 40)
                                .background(Theme.panel2, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        applyRow
                    } else {
                        Text("Effects").font(.title3.weight(.heavy))
                        // Favorites, All and the categories on top (iOS 1.4 31, Krystof 2026-12-07)
                        LibraryShelfView(library: .effects,
                                         categories: LibraryShelf.used(FXKind.categories, itemCategories: offered.map(\.categories)),
                                         emptyHint: "No favorites yet. Tap the heart on an effect (or hold it) to keep it here, in every project.") { shelf, favorites, toggle in
                            let kinds = LibraryShelf.filter(offered, shelf: shelf, favorites: favorites,
                                                            id: \.favoriteID, categories: \.categories)
                            LazyVGrid(columns: Device.grid(3, spacing: 8, padMin: 120), spacing: 8) {
                                LibraryTile(title: "None", selected: fx == nil, pick: { model.setFX(nil) }) { FXPreview(kind: nil) }
                                ForEach(kinds) { k in
                                    LibraryTile(title: k.title, selected: fx?.kind == k, pick: { model.setFX(k) },
                                                adjust: {
                                                    model.setFX(k)
                                                    adjusting = true
                                                },
                                                liked: favorites.contains(k.favoriteID),
                                                toggleLike: { toggle(k.favoriteID) }) {
                                        FXPreview(kind: k)
                                    }
                                }
                            }
                        }
                        if fx != nil { applyRow }
                    }
                } else {
                    Text("Effects").font(.title3.weight(.heavy))
                }
            }
            .padding(20)
        }
        .onChange(of: censorOpen, initial: true) { _, on in
            model.censorPanelOpen = on
            // Censor Bar: the eyes are looked for as soon as its settings open (nothing to draw first)
            if on, model.editedCensorIsBar, model.censorFootage != nil, model.censorEyeState == .none { model.analyzeCensorEyes() }
        }
        .onDisappear { model.censorPanelOpen = false }
        .onChange(of: model.selectedClipID) { _, _ in adjusting = false }
        .onChange(of: model.selectedOverlayID) { _, _ in adjusting = false }
    }

    /// Censor Blur's settings are showing (its area is drawn on the preview).
    private var censorOpen: Bool { adjusting && model.selectedFX?.isCensor == true }

    /// The effects on offer for what is selected (a text: no VHS or Dadcam).
    private var offered: [FXKind] { FXKind.library.filter(model.fxFits) }

    /// The same effect (settings included) on every clip, or on the clips picked in the timeline (Krystof 2026-12-06).
    /// On a layer: on every layer that takes it, or the picked ones.
    private var applyRow: some View { ApplyRow(model: model, kind: model.fxOnLayer ? .overlayFX : .fx) }

    // MARK: Camera Shake

    @ViewBuilder
    private func shakeControls(_ s: CameraShakeFX) -> some View {
        HStack(spacing: 8) {
            ForEach(ShakeStyle.allCases, id: \.self) { st in
                Button { model.changeFX { $0.shake = { var n = s; n.style = st; return n }() } } label: {
                    Text(loc(st.title)).font(.subheadline.weight(.bold))
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundStyle(s.style == st ? .black : .white)
                        .frame(maxWidth: .infinity).frame(height: 36)
                        .background(s.style == st ? Theme.accent : Theme.panel2, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        slider("Intensity", s.intensity, 0...1, percent: true) { v in model.editFX { $0.shake = { var n = s; n.intensity = v; return n }() } }
        slider("Speed", s.frequency, 0...1, percent: true) { v in model.editFX { $0.shake = { var n = s; n.frequency = v; return n }() } }
        slider("Rotation", s.rotation, 0...1, percent: true) { v in model.editFX { $0.shake = { var n = s; n.rotation = v; return n }() } }
        slider("Motion blur", s.shutter, 0...360, percent: false) { v in model.editFX { $0.shake = { var n = s; n.shutter = v.rounded(); return n }() } }
        if !model.fxOnLayer {   // a layer's edges show anyway: it shakes without zooming
            OnOffRow(title: "Hide edges", subtitle: "Zooms in just enough that the frame's edges never show", isOn: s.autoZoom) { on in
                model.changeFX { $0.shake = { var n = s; n.autoZoom = on; return n }() }
            }
        }
        Button { model.changeFX { $0.shake = { var n = s; n.seed += 1; return n }() } } label: {
            Label(loc("Shuffle"), systemImage: "dice").font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity).frame(height: 40)
                .background(Theme.panel2, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: Censor Blur

    @ViewBuilder
    private func censorControls(_ c: CensorFX) -> some View {
        let moving = model.censorFootage != nil
        segment("Look", CensorStyle.allCases, c.style, title: { $0.title }) { st in model.changeCensor { $0.style = st } }
        slider(c.style == .pixels ? "Block size" : "Blur strength", c.blockSize, 0...1, percent: true) { v in
            model.editCensor { $0.blockSize = v }
        }
        segment("Area", [CensorArea.whole, .rect, .ellipse], c.area, title: { $0.title }) { a in model.setCensorArea(a) }
        if c.area.drawn {
            Text(loc("Move and resize the area on the picture.")).font(.footnote).foregroundStyle(Theme.muted)
            if moving {
                OnOffRow(title: "Follow the area", subtitle: "The area moves with what is under it, the picture stays still",
                         isOn: c.track) { on in model.setCensorTrack(on) }
                if c.track {
                    OnOffRow(title: "Pick what to follow",
                             subtitle: "A second box: put it on the thing to follow, the area keeps its own place",
                             isOn: c.target != nil) { on in model.setCensorTarget(on) }
                    OnOffRow(title: "Grow and shrink with it", subtitle: "Off: the area keeps its size and only moves",
                             isOn: c.scale) { on in model.setCensorScale(on) }
                    analysisRow(model.censorAreaState, again: "Follow again") { model.analyzeCensorArea() }
                }
            }
        }
        if c.area.drawn || c.faces || c.people || c.eyeBlur {
            slider("Soft edge", c.feather, 0...1, percent: true) { v in model.editCensor { $0.feather = v } }
        }
        VStack(alignment: .leading, spacing: 6) {
            Text(loc("Quick")).font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
            if moving {
                OnOffRow(title: "Censor faces", subtitle: "Finds every face in the clip and covers each one as it moves",
                         isOn: c.faces) { on in model.setCensorFaces(on) }
                if c.faces { analysisRow(model.censorFaceState, again: "Find faces again") { model.analyzeCensorFaces() } }
            }
            OnOffRow(title: "Censor people", subtitle: "Covers whole people, frame by frame", isOn: c.people) { on in
                model.setCensorPeople(on)
            }
            if moving {
                OnOffRow(title: "Blur only the eyes", subtitle: "Squares or blur over the eyes of every person, cat and dog",
                         isOn: c.eyeBlur) { on in model.setCensorEyeBlur(on) }
                if c.eyeBlur { analysisRow(model.censorEyeState, again: "Find eyes again") { model.analyzeCensorEyes() } }
                // a project from the first 1.5 test build may still have the bar here: it can be turned off
                // (the bar itself is the Censor Bar effect now)
                if c.eyes {
                    OnOffRow(title: "Bar over the eyes", subtitle: "A bar over the eyes of every person, cat and dog, as they move",
                             isOn: c.eyes) { on in model.setCensorEyes(on) }
                    if !c.eyeBlur { analysisRow(model.censorEyeState, again: "Find eyes again") { model.analyzeCensorEyes() } }
                    barSettings(c)
                }
            }
        }
    }

    /// Censor Bar (iOS 1.5 11, "Cenzura 2"): a bar over the eyes of every person, cat and dog.
    @ViewBuilder
    private func censorBarControls(_ c: CensorFX) -> some View {
        if model.censorFootage != nil {
            Text(loc("A bar over the eyes of every person, cat and dog, as they move"))
                .font(.footnote).foregroundStyle(Theme.muted)
            analysisRow(model.censorEyeState, again: "Find eyes again") { model.analyzeCensorEyes() }
            barSettings(c)
        } else {
            Text(loc("The bar needs a video: it finds the eyes as they move."))
                .font(.footnote).foregroundStyle(Theme.muted)
        }
    }

    @ViewBuilder
    private func barSettings(_ c: CensorFX) -> some View {
        slider("Bar thickness", c.barThickness, 0...1, percent: true) { v in model.editCensor { $0.barThickness = v } }
        slider("Bar width", c.barWidth, 0...1, percent: true) { v in model.editCensor { $0.barWidth = v } }
        VStack(alignment: .leading, spacing: 6) {
            Text(loc("Bar color")).font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
            ColorControl(current: c.barColor, set: { col in model.changeCensor { $0.barColor = col } },
                         began: { model.liveEditBegan() },
                         live: { col in model.editCensor { $0.barColor = col } },
                         ended: { model.liveEditEnded() })
        }
    }

    /// Whether an analysis covers what plays: a note and a button when it doesn't (trimmed longer, other footage,
    /// the area drawn again).
    @ViewBuilder
    private func analysisRow(_ state: CensorTrackState, again: String, run: @escaping () -> Void) -> some View {
        if state != .ready {
            VStack(alignment: .leading, spacing: 6) {
                Text(loc(state == .none ? "Not analyzed yet." : "The clip or the area changed since the last analysis."))
                    .font(.footnote).foregroundStyle(Theme.muted)
                Button(action: run) {
                    Label(loc(state == .none ? "Analyze" : again), systemImage: "viewfinder")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity).frame(height: 40)
                        .background(Theme.panel2, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// A row of choices (one is on).
    private func segment<T: Hashable>(_ label: String, _ options: [T], _ current: T, title: @escaping (T) -> String,
                                      pick: @escaping (T) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(loc(label)).font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
            HStack(spacing: 8) {
                ForEach(options, id: \.self) { o in
                    let on = o == current
                    Button { pick(o) } label: {
                        Text(loc(title(o))).font(.subheadline.weight(.bold))
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .foregroundStyle(on ? .black : .white)
                            .frame(maxWidth: .infinity).frame(height: 36)
                            .background(on ? Theme.accent : Theme.panel2, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: VHS

    @ViewBuilder
    private func vhsControls(_ v: VHSFX) -> some View {
        slider("Intensity", v.intensity, 0...1, percent: true) { x in model.editFX { $0.vhs = { var n = v; n.intensity = x; return n }() } }
        slider("Scanlines", v.scanlines, 0...1, percent: true) { x in model.editFX { $0.vhs = { var n = v; n.scanlines = x; return n }() } }
        slider("Noise", v.noise, 0...1, percent: true) { x in model.editFX { $0.vhs = { var n = v; n.noise = x; return n }() } }
        slider("Jitter", v.jitter, 0...1, percent: true) { x in model.editFX { $0.vhs = { var n = v; n.jitter = x; return n }() } }
        slider("Color bleed", v.bleed, 0...1, percent: true) { x in model.editFX { $0.vhs = { var n = v; n.bleed = x; return n }() } }
        OnOffRow(title: "Tracking band", subtitle: "The noisy, torn strip near the bottom of the picture", isOn: v.tracking) { on in
            model.changeFX { $0.vhs = { var n = v; n.tracking = on; return n }() }
        }
        if v.tracking {
            slider("Tracking", v.trackingAmount, 0...1, percent: true) { x in model.editFX { $0.vhs = { var n = v; n.trackingAmount = x; return n }() } }
        }
        VStack(alignment: .leading, spacing: 6) {
            Text(loc("Screen text")).font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
            HStack(spacing: 8) {
                ForEach(VHSText.allCases, id: \.self) { tx in
                    Button { model.changeFX { $0.vhs = { var n = v; n.text = tx; return n }() } } label: {
                        Text(loc(tx.title)).font(.subheadline.weight(.bold))
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .foregroundStyle(v.text == tx ? .black : .white)
                            .frame(maxWidth: .infinity).frame(height: 36)
                            .background(v.text == tx ? Theme.accent : Theme.panel2, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        OnOffRow(title: "Date stamp", subtitle: "Today's date in the corner, like a camcorder", isOn: v.date) { on in
            model.changeFX { $0.vhs = { var n = v; n.date = on; return n }() }
        }
    }

    // MARK: Drop Shadow

    @ViewBuilder
    private func shadowControls(_ s: DropShadowFX) -> some View {
        Text(loc("Shows where the picture doesn't fill the frame: cropped, zoomed out or moving.")).font(.footnote)
            .foregroundStyle(Theme.muted)
        VStack(alignment: .leading, spacing: 6) {
            Text(loc("Shadow color")).font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
            ColorControl(current: s.color, set: { c in model.changeFX { $0.shadow = { var n = s; n.color = c; return n }() } },
                         began: { model.liveEditBegan() },
                         live: { c in model.editFX { $0.shadow = { var n = s; n.color = c; return n }() } },
                         ended: { model.liveEditEnded() })
        }
        slider("Shadow opacity", s.opacity, 0...1, percent: true) { v in model.editFX { $0.shadow = { var n = s; n.opacity = v; return n }() } }
        slider("Shadow blur", s.blur, 0...1, percent: true) { v in model.editFX { $0.shadow = { var n = s; n.blur = v; return n }() } }
        slider("Shadow distance", s.distance, 0...1, percent: true) { v in model.editFX { $0.shadow = { var n = s; n.distance = v; return n }() } }
        slider("Shadow angle", s.angle, 0...360, percent: false) { v in model.editFX { $0.shadow = { var n = s; n.angle = v.rounded(); return n }() } }
    }

    // MARK: Contact Shadow

    @ViewBuilder
    private func contactControls(_ s: ContactShadowFX) -> some View {
        Text(loc("The picture stands on its bottom edge. Follows a cut-out, a sticker or a crop.")).font(.footnote)
            .foregroundStyle(Theme.muted)
        VStack(alignment: .leading, spacing: 6) {
            Text(loc("Shadow direction")).font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
            HStack(spacing: 8) {
                ForEach([false, true], id: \.self) { back in
                    let on = s.behind == back
                    Button { model.changeFX { $0.contact = { var n = s; n.behind = back; return n }() } } label: {
                        Text(loc(back ? "Behind" : "In front")).font(.subheadline.weight(.bold))
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .foregroundStyle(on ? .black : .white)
                            .frame(maxWidth: .infinity).frame(height: 36)
                            .background(on ? Theme.accent : Theme.panel2, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        slider("Shadow angle", s.angle, ContactShadowFX.angles, percent: false) { v in model.editFX { $0.contact = { var n = s; n.angle = v.rounded(); return n }() } }
        slider("Shadow length", s.length, 0...1, percent: true) { v in model.editFX { $0.contact = { var n = s; n.length = v; return n }() } }
        slider("Shadow opacity", s.opacity, 0...1, percent: true) { v in model.editFX { $0.contact = { var n = s; n.opacity = v; return n }() } }
        slider("Shadow blur", s.blur, 0...1, percent: true) { v in model.editFX { $0.contact = { var n = s; n.blur = v; return n }() } }
        slider("Shadow fade", s.fade, 0...1, percent: true) { v in model.editFX { $0.contact = { var n = s; n.fade = v; return n }() } }
    }

    // MARK: Stop Motion / Slow Shutter

    /// The frame rates as buttons (a new rate builds the video again, so no slider).
    @ViewBuilder
    private func rateButtons(_ fps: Double, set: @escaping (Double) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(loc("Frame rate")).font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
            HStack(spacing: 8) {
                ForEach(StopMotionFX.rates, id: \.self) { r in
                    let on = abs(fps - r) < 0.01
                    Button { set(r) } label: {
                        Text(verbatim: "\(Int(r)) fps").font(.subheadline.weight(.bold))
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .foregroundStyle(on ? .black : .white)
                            .frame(maxWidth: .infinity).frame(height: 36)
                            .background(on ? Theme.accent : Theme.panel2, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private func stopMotionControls(_ m: StopMotionFX) -> some View {
        Text(loc("Each picture is held, the keyframes step with it. Nothing slows down.")).font(.footnote)
            .foregroundStyle(Theme.muted)
        rateButtons(m.fps) { r in model.changeFX { $0.stopMotion = { var n = m; n.fps = r; return n }() } }
    }

    @ViewBuilder
    private func slowShutterControls(_ m: SlowShutterFX) -> some View {
        Text(loc("A long exposure for every picture, then held like stop motion.")).font(.footnote)
            .foregroundStyle(Theme.muted)
        rateButtons(m.fps) { r in model.changeFX { $0.slowShutter = { var n = m; n.fps = r; return n }() } }
        slider("Exposure", m.shutter, 0.1...1, percent: true) { v in model.editFX { $0.slowShutter = { var n = m; n.shutter = v; return n }() } }
    }

    private func slider(_ title: String, _ value: Double, _ range: ClosedRange<Double>, percent: Bool,
                        set: @escaping (Double) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(loc(title)).font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                Spacer()
                Text(verbatim: percent ? "\(Int((value * 100).rounded()))" : "\(Int(value.rounded()))°")
                    .font(.subheadline.weight(.bold).monospacedDigit())
            }
            BSlider(value: Binding(get: { value }, set: set), in: range,
                    onEditingChanged: { e in if e { model.liveEditBegan() } else { model.liveEditEnded() } })
        }
    }
}
