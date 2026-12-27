import SwiftUI
import UIKit

// MARK: Model actions

extension EditorModel {
    /// What the Effects panel works on: the selected layer (texts, pictures, videos since iOS 1.4.1, adjustment
    /// layers since iOS 1.5 24), the selected Stack (iOS 1.5 24), else the selected clip.
    enum FXTarget: Equatable {
        case clip(Int), layer(Int), stack(Int)
    }

    var fxTarget: FXTarget? {
        if let oi = selectedOverlayIndex { return .layer(oi) }
        if let k = selectedStackIndex { return .stack(k) }
        return selectedIndex.map { .clip($0) }
    }

    /// The panel is on a layer (text, picture, video, adjustment), not a clip or Stack.
    var fxOnLayer: Bool { if case .layer = fxTarget { return true }; return false }

    /// The panel is on a Stack.
    var fxOnStack: Bool { if case .stack = fxTarget { return true }; return false }

    /// The panel is on an adjustment layer (its effects go on the whole frame under it).
    var fxOnAdjustment: Bool { if case .layer(let oi) = fxTarget { return project.overlays[oi].isAdjustment }; return false }

    /// The effects the selected clip, layer or Stack can take (a text doesn't take VHS or Dadcam, an adjustment
    /// layer and a Stack only the ones that work on a whole picture, see `FXKind.fits` and `FXKind.fitsStack`).
    func fxFits(_ kind: FXKind) -> Bool {
        switch fxTarget {
        case .layer(let oi): return kind.fits(project.overlays[oi])
        case .stack: return kind.fitsStack
        default: return true
        }
    }

    private func fxValue(in p: Project, _ t: FXTarget) -> [ClipFX] {
        switch t {
        case .clip(let i): return p.clips[i].fxs
        case .layer(let oi): return p.overlays[oi].fxs
        case .stack(let k): return p.stacks[k].fxs
        }
    }

    private func storeFX(in p: inout Project, _ t: FXTarget, _ fxs: [ClipFX]) {
        switch t {
        case .clip(let i): p.clips[i].fxs = fxs
        case .layer(let oi): p.overlays[oi].fxs = fxs
        case .stack(let k): p.stacks[k].fxs = fxs
        }
    }

    /// Every effect on the selected clip or layer, in order (the first goes on first).
    var selectedFXs: [ClipFX] { fxTarget.map { fxValue(in: project, $0) } ?? [] }

    /// The effect being adjusted (the one Adjust is open on; with a single effect, that one).
    var selectedFX: ClipFX? {
        let all = selectedFXs
        if let k = fxFocus, let f = all.first(k) { return f }
        return all.count == 1 ? all[0] : nil
    }

    /// Effects stack (iOS 1.5 13, Krystof 2026-12-14): a tap on an effect puts it on top of the others, a tap on one
    /// that is on takes it off (like Filters, no None tile). One undo step each. A short note when it doesn't go
    /// well with what is there.
    func toggleFX(_ kind: FXKind) {
        guard let t = fxTarget else { return }
        var all = fxValue(in: project, t)
        if let j = all.firstIndex(where: { $0.kind == kind }) {
            all.remove(at: j)
            if fxFocus == kind { fxFocus = nil }
        } else {
            guard fxFits(kind) else { return }
            let before = FXStack.warning(all)
            all.append(ClipFX.remembered(kind))
            if let w = FXStack.warning(all), w != before { showToast(loc(w)) }
        }
        mutateLook { self.storeFX(in: &$0, t, all) }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    /// Puts the effect on (if it isn't yet) and opens its Adjust.
    func focusFX(_ kind: FXKind) {
        if !selectedFXs.contains(where: { $0.kind == kind }) { toggleFX(kind) }
        fxFocus = kind
    }

    /// Takes every effect off (one undo step).
    func clearFX() {
        guard let t = fxTarget, !fxValue(in: project, t).isEmpty else { return }
        fxFocus = nil
        mutateLook { self.storeFX(in: &$0, t, []) }
    }

    /// The Order list: the effects in a new order, or one taken off there (one undo step).
    func setFXOrder(_ all: [ClipFX]) {
        guard let t = fxTarget, all != fxValue(in: project, t) else { return }
        if let k = fxFocus, !all.contains(where: { $0.kind == k }) { fxFocus = nil }
        mutateLook { self.storeFX(in: &$0, t, all) }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    /// A saved stack of effects (iOS 1.5.2 37): its effects instead of the ones on, in its order with its settings,
    /// one undo step (a preset: tapped twice it stays the same). The ones that don't work here are left out (a text
    /// takes no VHS, a Stack no Censor), with a short note.
    func applyFXStack(_ s: SavedFXStack) {
        guard let t = fxTarget else { return }
        let fitting = s.fitting(fxFits)
        guard !fitting.isEmpty else {
            showToast(loc("None of these effects work here."))
            return
        }
        fxFocus = nil
        if fitting != fxValue(in: project, t) { mutateLook { self.storeFX(in: &$0, t, fitting) } }
        findStackEyes()
        if fitting.count < s.effects.count {
            showToast(loc("Some effects of this stack don't work here and were left out."))
        }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    /// A Censor Bar from a saved stack: the eyes of this footage are looked for right away. Until its
    /// settings were opened it covered nobody, without a word (audit 1.5.2).
    private func findStackEyes() {
        guard selectedFXs.contains(where: { $0.kind == .censorBar }) else { return }
        fxFocus = .censorBar
        if censorFootage != nil, censorEyeState != .ready { analyzeCensorEyes() }
        fxFocus = nil
    }

    /// The one being adjusted, changed in the stack.
    private func editFocused(_ change: (inout ClipFX) -> Void) -> (FXTarget, [ClipFX], ClipFX)? {
        guard let t = fxTarget, let k = selectedFX?.kind else { return nil }
        var all = fxValue(in: project, t)
        guard let j = all.firstIndex(where: { $0.kind == k }) else { return nil }
        change(&all[j])
        return (t, all, all[j])
    }

    /// A slider moving (wrap in liveEditBegan / liveEditEnded): seen right away, remembered for next time.
    func editFX(_ change: (inout ClipFX) -> Void) {
        guard let (t, all, fx) = editFocused(change) else { return }
        storeFX(in: &project, t, all)
        publishLook()
        fx.remember()
    }

    /// A tap (a style, a switch, a new seed): one undo step, remembered for next time.
    func changeFX(_ change: (inout ClipFX) -> Void) {
        guard let (t, all, fx) = editFocused(change), all != fxValue(in: project, t) else { return }
        mutateLook { self.storeFX(in: &$0, t, all) }
        fx.remember()
    }

    /// The effect's factory settings (also what it starts with next time).
    func resetFX() {
        guard let k = selectedFX?.kind else { return }
        let fresh = ClipFX.factory(k)
        guard let (t, all, _) = editFocused({ $0 = fresh }) else { return }
        mutateLook { self.storeFX(in: &$0, t, all) }
        fresh.remember()
    }
}

// MARK: Panel

/// Effects: tap effects in the library to put them on the clip (they stack, iOS 1.5 13), tap one that is on to take
/// it off. With two or more, each shows its number and Order (top right) changes the order. Settings behind Adjust.
struct FXSheet: View {
    @ObservedObject var model: EditorModel
    /// The picked effect's details (Adjust) instead of the library.
    @State private var adjusting = false
    /// The Order list is open.
    @State private var ordering = false
    /// The saved effect stacks (iOS 1.5.2 37), first in Favorites.
    @ObservedObject private var savedStacks = FXFavoriteStacks.shared
    /// The saved stack being renamed, and the name typed.
    @State private var renamingStack: SavedFXStack?
    @State private var stackName = ""
    @Environment(\.panelHeight) private var panelHeight
    /// The NEW labels on the tiles.
    var news = NewLabels()

    var body: some View {
        ScrollView {
            PanelStack(spacing: 16, span: 1) {
                if model.fxTarget != nil {
                    let fx = model.selectedFX
                    let on = model.selectedFXs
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
                        case .lowQuality: LowQualityControls(model: model, q: fx.lowQualitySettings)
                        case .lensBlur: LensBlurControls(model: model, l: fx.lensSettings)
                        case .helios: HeliosControls(model: model, h: fx.heliosSettings)
                        case .gaussianBlur: GaussianBlurControls(model: model, g: fx.gaussianSettings)
                        case .invertColor: InvertColorControls(model: model, v: fx.invertSettings)
                        case .wiggle: WiggleControls(model: model, w: fx.wiggleSettings)
                        case .paper: PaperControls(model: model, p: fx.paperSettings)
                        case .lensDistortion: LensDistortionControls(model: model, d: fx.distortionSettings)
                        case .fisheye: FisheyeControls(model: model, f: fx.fisheyeSettings)
                        }
                        Button { model.resetFX() } label: {
                            Text("Reset").font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity).frame(height: 40)
                                .background(Theme.panel2, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        applyRow
                    } else {
                        header(on)
                        // Favorites, All and the categories on top (iOS 1.4 31, Krystof 2026-12-07)
                        LibraryShelfView(library: .effects,
                                         categories: LibraryShelf.used(FXKind.categories, itemCategories: offered.map(\.categories)),
                                         emptyHint: "No favorites yet. Tap the heart on an effect (or hold it) to keep it here, in every project.",
                                         moreFavorites: !stacksHere.isEmpty) { shelf, favorites, toggle in
                            if shelf == LibraryShelf.favorites, !stacksHere.isEmpty {
                                LazyVGrid(columns: Device.grid(3, spacing: 8, padMin: 120), spacing: 8) {
                                    ForEach(stacksHere) { st in
                                        FXStackCard(stack: st, selected: st.matches(on)) { model.applyFXStack(st) }
                                            .contextMenu {
                                                Button {
                                                    stackName = st.name
                                                    renamingStack = st
                                                } label: { Label(loc("Rename"), systemImage: "pencil") }
                                                Button(role: .destructive) { savedStacks.delete(st.id) } label: {
                                                    Label(loc("Delete"), systemImage: "trash")
                                                }
                                            }
                                    }
                                }
                            }
                            let kinds = LibraryShelf.filter(offered, shelf: shelf, favorites: favorites,
                                                            id: \.favoriteID, categories: \.categories)
                            LazyVGrid(columns: Device.grid(3, spacing: 8, padMin: 120), spacing: 8) {
                                ForEach(kinds) { k in
                                    let n = on.firstIndex { $0.kind == k }
                                    LibraryTile(title: k.title, selected: n != nil,
                                                pick: {
                                                    news.tapped(.effect(k))
                                                    pick(k, on: n != nil)
                                                },
                                                adjust: {
                                                    news.tapped(.effect(k))
                                                    model.focusFX(k)
                                                    adjusting = true
                                                },
                                                badge: on.count > 1 ? n.map { $0 + 1 } : nil,
                                                isNew: news.shows(.effect(k)),
                                                liked: favorites.contains(k.favoriteID),
                                                toggleLike: { toggle(k.favoriteID) }) {
                                        FXPreview(kind: k)
                                    }
                                }
                            }
                        }
                        if let w = FXStack.warning(on) { warningNote(w) }
                        if model.fxOnAdjustment {
                            Text(loc(model.editedArea == nil ? "On everything under this layer, for as long as it runs."
                                     : "On the layer's area (Area tool), for as long as it runs."))
                                .font(.footnote).foregroundStyle(Theme.muted)
                        } else if model.fxOnStack {
                            Text(loc("On the whole group. Censor, Stop Motion and Slow Shutter go on the clips inside (Open group)."))
                                .font(.footnote).foregroundStyle(Theme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if !on.isEmpty { applyRow }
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
        .onChange(of: model.selectedFXs.count) { _, n in if n < 2 { ordering = false } }
        .onChange(of: adjusting) { _, a in if !a { model.fxFocus = nil } }
        .panelMenu(isPresented: $ordering, height: panelHeight) {
            FXOrderList(model: model)
        }
        .alert(loc("Rename"), isPresented: Binding(get: { renamingStack != nil }, set: { if !$0 { renamingStack = nil } })) {
            TextField(loc("Name"), text: $stackName)
            Button(loc("Save")) {
                if let st = renamingStack { savedStacks.rename(st.id, to: stackName) }
                renamingStack = nil
            }
            Button(loc("Cancel"), role: .cancel) { renamingStack = nil }
        }
        .onChange(of: model.selectedClipID) { _, _ in adjusting = false }
        .onChange(of: model.selectedOverlayID) { _, _ in adjusting = false }
        .onChange(of: model.selectedStackID) { _, _ in adjusting = false }
    }

    /// "Effects", and with two or more on: Order (top right), which opens the list to change their order.
    private func header(_ on: [ClipFX]) -> some View {
        HStack(spacing: 10) {
            Text("Effects").font(.title3.weight(.heavy))
            Spacer()
            if on.count > 1 {
                Button { ordering = true } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "square.3.layers.3d").font(.system(size: 12, weight: .heavy))
                        Text("Order").font(.footnote.weight(.heavy)).textCase(.uppercase)
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.horizontal, 12).frame(height: 30)
                    .background(Theme.panel2, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(loc("Order"))
            }
        }
    }

    /// A tap on an effect in the library. Censor Bar ("Cenzura 2") opens its settings right away when it goes on,
    /// which starts finding the eyes: on its own it shows nothing until they are found (Krystof 2026-12-15).
    private func pick(_ k: FXKind, on: Bool) {
        if k == .censorBar, !on {
            model.focusFX(k)
            adjusting = true
        } else {
            model.toggleFX(k)
        }
    }

    /// Censor Blur's settings are showing (its area is drawn on the preview).
    private var censorOpen: Bool { adjusting && model.selectedFX?.isCensor == true }

    /// The saved stacks with something that works on what is selected.
    private var stacksHere: [SavedFXStack] { savedStacks.all.filter { !$0.fitting(model.fxFits).isEmpty } }

    /// The effects on offer for what is selected (a text: no VHS or Dadcam).
    private var offered: [FXKind] { FXKind.library.filter(model.fxFits) }

    /// A short note under the tiles when the effects on don't go well together (nothing is blocked).
    private func warningNote(_ w: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").font(.footnote.weight(.bold))
            Text(loc(w)).font(.footnote.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(.orange)
    }

    /// The same effect (settings included) on every clip, or on the clips picked in the timeline (Krystof 2026-12-06).
    /// On a layer: on every layer that takes it, or the picked ones.
    /// Between any item types (iOS 1.5 24): a clip's effects onto an adjustment layer or a Stack and back.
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
        if !model.fxOnLayer || model.fxOnAdjustment {   // a layer's edges show anyway: it shakes without zooming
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
        // an adjustment layer (iOS 1.5.2 28): faces and eyes are found in the finished frame as it plays, nothing to
        // analyse ahead, and the drawn area stays on the frame (the layer's own Area and Track move a part)
        let live = model.fxOnAdjustment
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
            if live {
                OnOffRow(title: "Censor faces", subtitle: "Finds the faces in the picture under the layer, frame by frame",
                         isOn: c.faces) { on in model.setCensorFaces(on) }
                OnOffRow(title: "Censor people", subtitle: "Covers whole people, frame by frame", isOn: c.people) { on in
                    model.setCensorPeople(on)
                }
                OnOffRow(title: "Blur only the eyes", subtitle: "Squares or blur over the eyes of every person, cat and dog",
                         isOn: c.eyeBlur) { on in model.setCensorEyeBlur(on) }
            } else if moving {
                OnOffRow(title: "Censor faces", subtitle: "Finds every face in the clip and covers each one as it moves",
                         isOn: c.faces) { on in model.setCensorFaces(on) }
                if c.faces { analysisRow(model.censorFaceState, again: "Find faces again") { model.analyzeCensorFaces() } }
            }
            if !live {
                OnOffRow(title: "Censor people", subtitle: "Covers whole people, frame by frame", isOn: c.people) { on in
                    model.setCensorPeople(on)
                }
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
        if model.fxOnAdjustment {
            // an adjustment layer (iOS 1.5.2 28): the eyes are found in the picture under it as it plays
            Text(loc("A bar over the eyes of every person, cat and dog in the picture under the layer, found frame by frame"))
                .font(.footnote).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            barSettings(c)
        } else if model.censorFootage != nil {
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
        let set = { (change: (inout VHSFX) -> Void) in model.editFX { $0.vhs = { var n = v; change(&n); return n }() } }
        let flip = { (change: (inout VHSFX) -> Void) in model.changeFX { $0.vhs = { var n = v; change(&n); return n }() } }
        slider("Intensity", v.intensity, 0...1, percent: true) { x in set { $0.intensity = x } }
        slider("Softness", v.softness, 0...1, percent: true) { x in set { $0.softness = x } }
        slider("Color bleed", v.bleed, 0...1, percent: true) { x in set { $0.bleed = x } }
        slider("Jitter", v.jitter, 0...1, percent: true) { x in set { $0.jitter = x } }
        slider("Noise", v.noise, 0...1, percent: true) { x in set { $0.noise = x } }
        slider("Dropouts", v.dropouts, 0...1, percent: true) { x in set { $0.dropouts = x } }
        slider("Scanlines", v.scanlines, 0...1, percent: true) { x in set { $0.scanlines = x } }
        OnOffRow(title: "Tracking band", subtitle: "The noisy, torn strip near the bottom of the picture", isOn: v.tracking) { on in
            flip { $0.tracking = on }
        }
        if v.tracking {
            slider("Tracking", v.trackingAmount, 0...1, percent: true) { x in set { $0.trackingAmount = x } }
        }
        OnOffRow(title: "Torn bottom", subtitle: "The noisy strip at the very bottom, like a VCR's head switching", isOn: v.bottomNoise) { on in
            flip { $0.bottomNoise = on }
        }
        OnOffRow(title: "Dark edges", subtitle: "Ragged black edges left and right, like a tape on a TV", isOn: v.edges) { on in
            flip { $0.edges = on }
        }
        VStack(alignment: .leading, spacing: 6) {
            Text(loc("Screen text")).font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
            HStack(spacing: 8) {
                ForEach(VHSText.allCases, id: \.self) { tx in
                    Button { flip { $0.text = tx } } label: {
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
        OnOffRow(title: "Clock", subtitle: "When the clip was shot, under SP, like 3:48 PM", isOn: v.time) { on in
            flip { $0.time = on }
        }
        OnOffRow(title: "Date stamp", subtitle: "The day the clip was shot, bottom right, like a camcorder", isOn: v.date) { on in
            flip { $0.date = on }
        }
        OnOffRow(title: "Timecode", subtitle: "A running timecode in a black box", isOn: v.timecode) { on in
            flip { $0.timecode = on }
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
        Text(loc("The picture stands on its bottom edge. Follows a cut-out, a GIF or a crop.")).font(.footnote)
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

/// The Order list (iOS 1.5 13): the effects on the clip or layer, the top one goes on last (on top of the others),
/// like layers. Drag to change the order, the minus takes one off. Each keeps the number its tile shows.
struct FXOrderList: View {
    @ObservedObject var model: EditorModel
    @ObservedObject private var savedStacks = FXFavoriteStacks.shared
    @Environment(\.closeMenu) private var closeMenu
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let all = model.selectedFXs
        // shown top to bottom: the last one (on top) first
        let shown = Array(all.enumerated().reversed())
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Order").font(.title3.weight(.heavy))
                Spacer()
                EndButton(end: .done) { if let closeMenu { closeMenu() } else { dismiss() } }
            }
            Text(loc("Drag to change the order. The top one goes on last, on top of the others."))
                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            List {
                ForEach(shown, id: \.element.kind) { item in
                    HStack(spacing: 12) {
                        Text(verbatim: "\(item.offset + 1)")
                            .font(.caption.weight(.heavy).monospacedDigit()).foregroundStyle(.black)
                            .frame(width: 22, height: 22).background(Theme.accent, in: Circle())
                        Image(systemName: item.element.kind.icon).font(.subheadline.weight(.bold)).frame(width: 22)
                        Text(loc(item.element.kind.title)).font(.subheadline.weight(.bold))
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(.white)
                    .listRowBackground(Theme.panel2)
                }
                .onMove { from, to in
                    var list = shown.map(\.element)
                    list.move(fromOffsets: from, toOffset: to)
                    model.setFXOrder(list.reversed())
                }
                .onDelete { rows in
                    var list = shown.map(\.element)
                    list.remove(atOffsets: rows)
                    model.setFXOrder(list.reversed())
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .environment(\.editMode, .constant(.active))
            .frame(minHeight: CGFloat(all.count) * 48 + 40)
            saveButton(all)
            Text(loc("The order changes how the picture looks mix (VHS, Dadcam) and the two shadows. Censor, Camera Shake, Stop Motion and Slow Shutter always work at their own step."))
                .font(.footnote).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            if let w = FXStack.warning(all) {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.footnote.weight(.bold))
                    Text(loc(w)).font(.footnote.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(.orange)
            }
        }
        .padding(20)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    /// Save to Favorites (iOS 1.5.2 37, Krystof: "uložit Stack efektů do oblíbených", in Order): the whole stack, in
    /// this order with every setting, under the effects' names (hold it in Favorites to rename it). Already saved:
    /// a lime "In Favorites".
    private func saveButton(_ all: [ClipFX]) -> some View {
        let saved = savedStacks.all.contains { $0.matches(all) }
        return Button {
            guard !saved, savedStacks.add(all, title: { loc($0.title) }) != nil else { return }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            model.showToast(loc("Saved to Favorites in Effects"))
        } label: {
            Label(loc(saved ? "In Favorites" : "Save to Favorites"), systemImage: saved ? "heart.fill" : "heart")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(saved ? .black : .white)
                .frame(maxWidth: .infinity).frame(height: 40)
                .background(saved ? Theme.accent : Theme.panel2, in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(saved)
    }
}

/// A saved stack of effects in Favorites (iOS 1.5.2 37): its effect cards lying on each other like a little deck
/// (the first effect on top, at most three shown, "+2" for more), still pictures, its name under it. Tap puts it
/// on; a lime frame when it is what is on.
struct FXStackCard: View {
    let stack: SavedFXStack
    let selected: Bool
    let apply: () -> Void

    var body: some View {
        Button(action: apply) {
            VStack(spacing: 4) {
                deck.frame(height: 78).frame(maxWidth: .infinity)
                Text(verbatim: stack.name).font(.caption.weight(.bold))
                    .lineLimit(2).minimumScaleFactor(0.7).multilineTextAlignment(.center)
                    .foregroundStyle(selected ? Theme.accent : .white)
                    .frame(height: 30)
            }
            .padding(6)
            .frame(maxWidth: .infinity)
            .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(selected ? Theme.accent : .clear, lineWidth: 2.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(stack.name)
        .accessibilityHint(loc("Saved stack of effects"))
    }

    private var deck: some View {
        let shown = Array(stack.effects.prefix(3).enumerated())
        let more = stack.effects.count - shown.count
        return ZStack {
            // back to front: the last shown card lies at the back, turned and moved up a little
            ForEach(shown.reversed(), id: \.element.kind) { item in
                let k = Double(item.offset)
                VStack(spacing: 2) {
                    FXPreview(kind: item.element.kind, still: 0.3)
                        .frame(height: 40)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    Text(loc(item.element.kind.title)).font(.system(size: 8, weight: .bold))
                        .lineLimit(1).minimumScaleFactor(0.6).foregroundStyle(.white.opacity(0.85))
                }
                .padding(4)
                .background(Theme.bg, in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
                .frame(width: 74)
                .rotationEffect(.degrees(6 * k))
                .offset(x: 9 * k, y: -6 * k)
                .shadow(color: .black.opacity(0.4), radius: 3, y: 1)
            }
        }
        .offset(x: -6, y: 6)
        .overlay(alignment: .topTrailing) {
            if more > 0 {
                Text(verbatim: "+\(more)").font(.caption2.weight(.heavy).monospacedDigit()).foregroundStyle(.black)
                    .padding(.horizontal, 6).frame(height: 18)
                    .background(Theme.accent, in: Capsule())
            }
        }
    }
}
