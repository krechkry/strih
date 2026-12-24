import SwiftUI
import UIKit

/// Motion blur for the selected clip: smears what moves, like a slow camera shutter.
struct MotionBlurSheet: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        PanelStack(spacing: 16, span: 1) {
            if let c = model.editedBlur {
                let stack = model.selectedStackIndex != nil
                Toggle(isOn: Binding(get: { c.on }, set: { model.setMotionBlurOn($0) })) {
                    Text("Motion blur").font(.title3.weight(.heavy))
                }
                .tint(Theme.accent)
                HStack {
                    Text("Amount").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                    Spacer()
                    Text("\(Int((c.amount * 100).rounded()))").font(.subheadline.weight(.bold).monospacedDigit())
                        .doubleTapNumberReset { model.liveEditBegan(); model.setMotionBlur(0.5); model.liveEditEnded() }
                }
                .opacity(c.on ? 1 : 0.4)
                BSlider(value: Binding(get: { c.amount }, set: { model.setMotionBlur($0) }), in: 0.01...1,
                       onEditingChanged: { e in if e { model.liveEditBegan() } else { model.liveEditEnded() } })
                    .tint(Theme.accent)
                    .doubleTapReset { model.liveEditBegan(); model.setMotionBlur(0.5); model.liveEditEnded() }
                    .disabled(!c.on)
                    .opacity(c.on ? 1 : 0.4)
                HStack(spacing: 8) {
                    ForEach(BlurDirection.allCases, id: \.self) { d in
                        Button { model.setBlurDirection(d) } label: {
                            Text(loc(d.title)).font(.subheadline.weight(.bold))
                                .lineLimit(1).minimumScaleFactor(0.7)
                                .foregroundStyle(c.direction == d ? .black : .white)
                                .padding(.horizontal, 14).frame(height: 36)
                                .background(c.direction == d ? Theme.accent : Theme.panel2, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                PanelBreak()
                Text(loc(stack ? "Smears whatever moves in all the stack's clips, and the stack's own moves (keyframes, AutoZoom, way in and out), like a slow camera shutter."
                     : "Smears whatever moves, like a slow camera shutter. Made on your iPhone by Apple's frame engine. The editor plays a lighter version so it keeps up; the export renders it in full quality."))
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                ApplyRow(model: model, kind: .motionBlur)
            }
        }
        .padding(20)
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// "Apply to: All clips · Pick clips" under a clip panel's settings.
struct ApplyRow: View {
    @ObservedObject var model: EditorModel
    let kind: EditorModel.ApplyKind
    /// The "Apply to" label above the buttons (off where the buttons float on their own).
    var title = true
    @Environment(\.closePanel) private var close

    var body: some View {
        if count > 1 {
            VStack(alignment: .leading, spacing: 8) {
                if title {
                    Text("Apply to").font(.footnote.weight(.semibold)).textCase(.uppercase).foregroundStyle(Theme.muted)
                }
                HStack(spacing: 8) {
                    if allCount > 1 {
                        button(allTitle, "square.stack.3d.up.fill") { model.applyToAll(kind) }
                    }
                    button(pickTitle, "hand.tap.fill") {
                        model.startPick(kind)
                        close()
                    }
                }
            }
        }
    }

    /// The properties that go between item types (iOS 1.5 24): what the source is decides "All", picking takes
    /// clips, layers and Stacks alike.
    private var crosses: Bool { kind.copyProp != nil && model.applySource(kind) != nil }

    private var sourceRef: ItemRef? { model.applySource(kind).flatMap { CrossCopy.ref($0, in: model.project) } }

    private var allTitle: String {
        if kind.forSounds { return "All sounds" }
        if kind.textsOnly { return "All texts" }
        switch sourceRef {
        case .stack?: return "All stacks"
        case .overlay(let id)?:
            return model.project.overlays.first { $0.id == id }?.isAdjustment == true ? "All adjustment layers" : "All overlays"
        case .clip?: return "All clips"
        case nil: return kind.forOverlays ? "All overlays" : "All clips"
        }
    }

    private var pickTitle: String {
        if kind.forSounds { return "Pick sounds" }
        if kind.textsOnly { return "Pick texts" }
        if crosses { return "Pick" }
        return kind.forOverlays ? "Pick overlays" : "Pick clips"
    }

    /// How many of the source's own type there are ("All" shows with two or more).
    private var allCount: Int { crosses ? model.applySameTypeCount(kind) : count }

    /// How many could take it (the selected one included).
    private var count: Int {
        if crosses { return model.applyTakersCount(kind) }
        if kind.forSounds { return model.project.audio.count }
        if kind.textsOnly { return model.project.overlays.filter(\.isText).count }
        if kind == .overlayCrop { return model.project.overlays.filter(\.isMedia).count }
        if kind.forOverlays { return model.project.overlays.count }
        return model.project.clips.count
    }

    private func button(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(loc(title), systemImage: icon)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, minHeight: 38)
                .background(Theme.panel2, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// Transitions of the selected clip. With clips on both sides of a cut: the transition between the two (the cut
/// the panel was opened on; the round button on a cut opens that cut). A single clip: its own way in from black
/// and out to black. Opened from a half button on the video's start or end: only that edge. Length on top, the library under it, each one with its details behind Adjust.
struct ClipAnimSheet: View {
    @ObservedObject var model: EditorModel
    @Environment(\.closePanel) private var close
    /// The details of the picked transition (Adjust) instead of the library.
    @State private var adjusting = false

    var body: some View {
        ScrollView {
            PanelStack(spacing: 16, span: 1) {
                if let st = model.selectedStack, let r = model.project.stackRange(st) {
                    let n = model.project.clips.count
                    if let e = model.transitionEdge, e ? r.lowerBound == 0 : r.upperBound == n - 1 {
                        let length = model.project.stackTime(st).map { $0.end - $0.start } ?? 1
                        edgeEditor(st.anim, start: e, maxLength: length, live: { model.editStackAnim($0) })
                    } else {
                        Text("Transition").font(.title3.weight(.heavy))
                        stackEdges(st, r)
                    }
                } else if let i = model.selectedIndex {
                    let n = model.project.clips.count
                    if let e = model.transitionEdge, e ? i == 0 : i == n - 1 {
                        let c = model.project.clips[i]
                        edgeEditor(c.anim, start: e, maxLength: c.duration, live: { a in model.editClip { $0.anim = a } })
                    } else if let k = model.transitionCut, k + 1 < n, k == i - 1 || k == i {
                        cutEditor(k)
                    } else {
                        Text("Transition").font(.title3.weight(.heavy))
                        let c = model.project.clips[i]
                        AnimEditor(anim: c.anim, maxLength: c.duration,
                                   set: { model.setClipAnim($0) },
                                   live: { a in model.editClip { $0.anim = a } },
                                   began: { model.liveEditBegan() }, ended: { model.liveEditEnded() },
                                   preview: { model.previewClipAnim() }, picture: true)
                        ApplyRow(model: model, kind: .animation)
                    }
                }
            }
            .padding(20)
        }
        .scrollIndicators(.hidden)
        .onDisappear { model.cutDurationEnded() }
        .onChange(of: model.transitionCut) { _, _ in adjusting = false }
        .onChange(of: model.selectedClipID) { _, _ in adjusting = false }
    }

    /// A Stack: the cut into it (or out of it) with the clip next to it, and the Stack's own ways in and out
    /// (its whole picture moves, whatever its clips do).
    @ViewBuilder
    private func stackEdges(_ st: ClipStack, _ r: ClosedRange<Int>) -> some View {
        let n = model.project.clips.count
        if let k = model.transitionCut, k + 1 < n, k == r.lowerBound - 1 || k == r.upperBound {
            cutEditor(k, title: false)
            if adjusting { EmptyView() } else { PanelBreak() }
        }
        if !adjusting {
            let length = model.project.stackTime(st).map { $0.end - $0.start } ?? 1
            Text(loc("The stack's own way in and out"))
                .font(.footnote.weight(.semibold)).textCase(.uppercase).foregroundStyle(Theme.muted)
            AnimEditor(anim: st.anim, maxLength: length,
                       set: { model.setClipAnim($0) },
                       live: { a in model.editStackAnim(a) },
                       began: { model.liveEditBegan() }, ended: { model.liveEditEnded() },
                       preview: { model.previewClipAnim() }, picture: true)
        }
    }

    /// The video's start (the way in from black) or end (the way out to black), opened from the half button on
    /// that edge: Length on top, then only the ways in / out that work against black (no Smooth cut, no looks
    /// that need a clip on the other side).
    @ViewBuilder
    private func edgeEditor(_ anim: AnimPair, start: Bool, maxLength: Double,
                            live: @escaping (AnimPair) -> Void) -> some View {
        let current = start ? anim.inAnim : anim.outAnim
        let length = start ? anim.inDur : anim.outDur
        VStack(alignment: .leading, spacing: 2) {
            Text(loc(start ? "In" : "Out")).font(.title3.weight(.heavy))
            Text(loc(start ? "From black" : "To black")).font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
        }
        if current != .none {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Length").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                    Spacer()
                    Text(String(format: "%.1fs", length)).font(.subheadline.weight(.bold).monospacedDigit())
                }
                BSlider(value: Binding(get: { length }, set: { d in
                            var n = anim
                            if start { n.inDur = d } else { n.outDur = d }
                            live(n)
                        }), in: 0.1...max(0.2, min(3, maxLength / 2)),
                        onEditingChanged: { e in
                            if e { model.liveEditBegan() } else { model.liveEditEnded(); model.previewEdge(start: start) }
                        })
                    .tint(Theme.accent)
                    .doubleTapReset {
                        model.liveEditBegan()
                        var n = anim
                        if start { n.inDur = Defaults.transitionLength } else { n.outDur = Defaults.transitionLength }
                        live(n)
                        model.liveEditEnded()
                        model.previewEdge(start: start)
                    }
            }
        }
        LazyVGrid(columns: Device.grid(3, spacing: 8, padMin: 120), spacing: 8) {
            ForEach(MotionAnim.animations, id: \.self) { m in
                LibraryTile(title: m.title, selected: current == m,
                            pick: {
                                var n = anim
                                if start { n.inAnim = m } else { n.outAnim = m }
                                model.setClipAnim(n)
                                if m != .none { model.previewEdge(start: start) }
                            }) {
                    InOutPreview(anim: m, exiting: !start, picture: true)
                }
            }
        }
    }

    /// A zoom / slide / pop setting: the transition loops while it moves and shows every change, double tap resets it.
    private func motionSlider(_ title: String, value: Double, range: ClosedRange<Double>, text: String, reset: Double,
                              set: @escaping (Double) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(loc(title)).font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                Spacer()
                Text(verbatim: text).font(.subheadline.weight(.bold).monospacedDigit())
            }
            BSlider(value: Binding(get: { value }, set: set), in: range,
                    onEditingChanged: { e in
                        if e { model.cutSliderBegan() }
                        if !e {
                            model.cutDurationEnded()
                            model.previewCut()
                        }
                    })
                .tint(Theme.accent)
                .doubleTapReset {
                    set(reset)
                    model.cutDurationEnded()
                    model.previewCut()
                }
        }
    }

    /// The cut between clip k and k + 1: the clip after comes in over the clip before while both play.
    /// The library (Length on top), or the picked transition's details (Adjust).
    @ViewBuilder
    private func cutEditor(_ k: Int, title: Bool = true) -> some View {
        let cut = model.cutTransition(k)
        let current = cut?.kind ?? .none
        let style = cut?.style
        if adjusting, let cut, cut.moves || style != nil {
            AdjustHeader(title: style.map { $0.kind.title } ?? current.title) { adjusting = false }
            if let style {
                CutStyleControls(model: model, style: style)
            } else {
                motionSlider("Snappiness", value: cut.snapAmount, range: 0...1, text: "\(Int((cut.snapAmount * 100).rounded()))",
                             reset: CutTransition.defaultSnap) { model.cutMotionChanged(snap: $0) }
                motionSlider("Motion blur", value: cut.shutterAngle, range: 0...360, text: "\(Int(cut.shutterAngle.rounded()))°",
                             reset: CutTransition.defaultShutter) { model.cutMotionChanged(shutter: $0.rounded()) }
            }
        } else {
            if title { Text("Transition").font(.title3.weight(.heavy)) }
            if current != .none { lengthSlider(k, current).helperAnchor(HelperAnchor.panelTransitionLength) }
            // Favorites, All and the categories on top (iOS 1.4 31, Krystof 2026-12-07)
            LibraryShelfView(library: .transitions,
                             categories: LibraryShelf.used(TransitionItem.categories, itemCategories: TransitionItem.library.map(\.categories)),
                             emptyHint: "No favorites yet. Tap the heart on a transition (or hold it) to keep it here, in every project.") { shelf, favorites, toggle in
                let items = LibraryShelf.filter(TransitionItem.library, shelf: shelf, favorites: favorites,
                                                id: \.id, categories: \.categories)
                LazyVGrid(columns: Device.grid(3, spacing: 8, padMin: 120), spacing: 8) {
                    LibraryTile(title: MotionAnim.none.title, selected: current == .none && style == nil,
                                pick: { model.setCutTransition(.none) }) {
                        TransitionPreview(kind: .none)
                    }
                    ForEach(items) { item in
                        let liked = favorites.contains(item.id)
                        switch item {
                        case .anim(let m):
                            let moves = CutTransition(kind: m).moves
                            LibraryTile(title: m == .fade ? "Crossfade" : m.title, selected: current == m && style == nil,
                                        pick: {
                                            model.setCutTransition(m)
                                            model.previewCut()
                                        },
                                        adjust: moves ? {
                                            if current != m || style != nil { model.setCutTransition(m) }
                                            adjusting = true
                                            model.previewCut()
                                        } : nil,
                                        liked: liked, toggleLike: { toggle(item.id) }) {
                                TransitionPreview(kind: m)
                            }
                        case .style(let s):
                            // the transition looks (1.4): Flash, Shake, Light Leak, Glitch, Flash Mask...
                            LibraryTile(title: s.title, selected: style?.kind == s,
                                        pick: {
                                            model.setCutStyle(s)
                                            model.previewCut()
                                        },
                                        adjust: {
                                            model.setCutStyle(s)
                                            adjusting = true
                                            model.previewCut()
                                        },
                                        liked: liked, toggleLike: { toggle(item.id) }) {
                                TransitionPreview(kind: .fade, style: s)
                            }
                        }
                    }
                }
            }
            // Bombo points at the tiles, and knows once a transition is on this cut
            .helperAnchor(HelperAnchor.panelTransitions)
            .helperAnchor(HelperAnchor.panelTransitionOn, if: current != .none || style != nil)
            if current != .none, model.project.clips.count > 2 {
                // the same transition on every cut, or on the cuts picked in the timeline (Krystof 2026-12-05)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Apply to").font(.footnote.weight(.semibold)).textCase(.uppercase).foregroundStyle(Theme.muted)
                    HStack(spacing: 8) {
                        applyButton("All cuts", "square.stack.3d.up.fill") { model.applyCutToAll() }
                        applyButton("Pick cuts", "hand.tap.fill") {
                            model.startPick(.cut)
                            close()
                        }
                    }
                }
            }
        }
    }

    private func applyButton(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(loc(title), systemImage: icon)
                .font(.subheadline.weight(.bold)).foregroundStyle(.white)
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 38)
                .background(Theme.panel2, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func lengthSlider(_ k: Int, _ current: MotionAnim) -> some View {
        let maxLen = model.maxCutDuration(k)
        let length = min(model.cutTransition(k)?.duration ?? 0.5, maxLen)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Length").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                Spacer()
                Text(String(format: current == .smooth ? "%.2fs" : "%.1fs", length)).font(.subheadline.weight(.bold).monospacedDigit())
            }
            BSlider(value: Binding(get: { length }, set: { model.cutDurationChanged($0) }),
                   in: current == .smooth ? 0.04...max(0.08, min(0.6, maxLen)) : 0.1...max(0.2, min(3, maxLen)),
                   onEditingChanged: { e in
                       if e { model.cutSliderBegan() }
                       if !e {
                           model.cutDurationEnded()
                           model.previewCut()
                       }
                   })
                .tint(Theme.accent)
                .doubleTapReset {
                    model.cutDurationChanged(current == .smooth ? 0.2 : Defaults.transitionLength)
                    model.cutDurationEnded()
                    model.previewCut()
                }
        }
    }
}

/// A library tile (transitions, effects): the little picture playing and the name; tap picks it. With details:
/// an Adjust button under it that picks it and opens them.
struct LibraryTile<Picture: View>: View {
    let title: String
    let selected: Bool
    let pick: () -> Void
    var adjust: (() -> Void)? = nil
    /// Its number in the order (effects stack, iOS 1.5 13), in the picture's top left corner.
    var badge: Int? = nil
    /// The NEW label in the same corner (`WhatsNew`). The number goes first.
    var isNew = false
    /// In Favorites (nil: the tile can't be kept, like None).
    var liked: Bool? = nil
    var toggleLike: () -> Void = {}
    @ViewBuilder let picture: () -> Picture

    var body: some View {
        tile
            .overlay(alignment: .topTrailing) { heart }
            .overlay(alignment: .topLeading) {
                if let badge {
                    Text(verbatim: "\(badge)")
                        .font(.caption.weight(.heavy).monospacedDigit()).foregroundStyle(.black)
                        .frame(width: 22, height: 22)
                        .background(Theme.accent, in: Circle())
                        .padding(10)
                        .allowsHitTesting(false)
                        .accessibilityLabel(String(format: loc("Number %lld in the order"), badge))
                }
            }
            .contextMenu {
                if let liked {
                    Button(action: toggleLike) {
                        Label(loc(liked ? "Remove from Favorites" : "Add to Favorites"), systemImage: liked ? "heart.slash" : "heart")
                    }
                }
            }
    }

    /// The heart in the picture's corner: tap keeps it in Favorites (lime when it is there).
    @ViewBuilder
    private var heart: some View {
        if let liked { LikeHeart(liked: liked, toggle: toggleLike) }
    }

    private var tile: some View {
        VStack(spacing: 4) {
            Button(action: pick) {
                VStack(spacing: 4) {
                    picture()
                        .frame(height: 52)
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(alignment: .topLeading) { if isNew, badge == nil { NewLabel().padding(4) } }
                    Text(loc(title)).font(.caption.weight(.bold)).lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundStyle(selected ? Theme.accent : .white)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let adjust {
                Button(action: adjust) {
                    Label(loc("Fine-tune"), systemImage: "slider.horizontal.3")
                        .font(.caption2.weight(.bold)).lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundStyle(selected ? .black : .white)
                        .frame(maxWidth: .infinity).frame(height: 26)
                        .background(selected ? Theme.accent : Color.white.opacity(0.08), in: Capsule())
                }
                .buttonStyle(.plain)
            } else {
                Color.clear.frame(height: 26)
            }
        }
        .padding(6)
        .frame(maxWidth: .infinity)
        .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(selected ? Theme.accent : .clear, lineWidth: 2.5))
    }
}

/// The heart in a library tile's corner (effects, transitions, GIFs): tap keeps it in Favorites (lime when it is there).
struct LikeHeart: View {
    let liked: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: {
            toggle()
            UISelectionFeedbackGenerator().selectionChanged()
        }) {
            Image(systemName: liked ? "heart.fill" : "heart")
                .font(.system(size: 11, weight: .heavy))
                .foregroundStyle(liked ? Theme.accent : .white.opacity(0.8))
                .frame(width: 22, height: 22)
                .background(Color.black.opacity(0.45), in: Circle())
                .frame(width: 34, height: 34)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(4)
        .accessibilityLabel(loc(liked ? "Remove from Favorites" : "Add to Favorites"))
    }
}

/// The top of a details page (Adjust): back to the library and the name of what is being adjusted.
struct AdjustHeader: View {
    let title: String
    let back: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: back) {
                Image(systemName: "chevron.left").font(.headline.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(Theme.panel2, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(loc("Back"))
            Text(loc(title)).font(.title3.weight(.heavy)).lineLimit(1)
            Spacer(minLength: 0)
        }
    }
}

/// The selected sound on the audio lane.
struct AudioSheet: View {
    @ObservedObject var model: EditorModel

    private static let speeds: [Double] = [0.5, 0.75, 1, 1.25, 1.5, 2]

    var body: some View {
        ScrollView {
            PanelStack(spacing: 16, span: 1) {
                if let i = model.selectedAudioIndex {
                    let a = model.project.audio[i]
                    HStack {
                        Label(a.name, systemImage: "waveform").font(.title3.weight(.heavy)).lineLimit(1)
                        Spacer()
                        Text(Fmt.duration(a.duration)).font(.subheadline.weight(.bold).monospacedDigit()).foregroundStyle(Theme.muted)
                    }
                    volumeRow(a)
                    FadeSliders(fadeIn: a.fadeIn ?? 0, fadeOut: a.fadeOut ?? 0, length: a.duration,
                                set: { fin, fout in model.setAudioFade(in: fin, out: fout, done: false) },
                                done: { model.setAudioFade(done: true) })
                    ApplyRow(model: model, kind: .soundFade)
                    PanelBreak()
                    speedRow(a)
                    Text("Hold and slide the sound on the timeline to move it; drag its edges to trim.")
                        .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(20)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
    }

    private func volumeRow(_ a: AudioItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Volume").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
            HStack(spacing: 14) {
                Button { model.setAudioVolume(a.volume < 0.01 ? 1 : 0, done: true) } label: {
                    Image(systemName: a.volume < 0.01 ? "speaker.slash.fill" : "speaker.wave.2.fill").frame(width: 28)
                }
                .tint(.white)
                // read from the model when it is used, never the value this row was drawn with
                BSlider(value: Binding(get: { Gain.position(model.selectedAudio?.volume ?? a.volume) },
                                       set: { model.setAudioVolume(Gain.gain(position: $0), done: false) }), in: 0...1,
                        onEditingChanged: { e in if !e { model.audioVolumeDone() } })
                    .doubleTapReset { model.setAudioVolume(1, done: true) }
                Text(Gain.label(a.volume)).font(.subheadline.weight(.bold).monospacedDigit())
                    .frame(width: 66, alignment: .trailing)
            }
        }
    }

    /// Faster or slower, pitch kept.
    private func speedRow(_ a: AudioItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Speed").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
            HStack(spacing: 6) {
                ForEach(Self.speeds, id: \.self) { v in
                    let on = abs(a.speed - v) < 0.001
                    Button { model.setAudioSpeed(v) } label: {
                        Text(verbatim: Fmt.speed(v)).font(.subheadline.weight(.bold).monospacedDigit())
                            .foregroundStyle(on ? .black : .white)
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .background(on ? Theme.accent : Theme.panel2, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

/// Fade in and fade out of a sound or a clip's sound, in seconds (each at most half its length, 5 s at most).
struct FadeSliders: View {
    let fadeIn: Double
    let fadeOut: Double
    let length: Double
    /// Live while a slider moves (nil: that one is unchanged).
    let set: (_ fadeIn: Double?, _ fadeOut: Double?) -> Void
    /// A slider let go: one undo step.
    let done: () -> Void
    var began: () -> Void = {}

    private var most: Double { max(0.1, min(Fade.most, length / 2)) }

    var body: some View {
        row("Fade in", fadeIn) { v in set(v, nil) }
        row("Fade out", fadeOut) { v in set(nil, v) }
    }

    private func row(_ title: String, _ value: Double, _ change: @escaping (Double) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(loc(title)).font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                Spacer()
                Text(verbatim: value < 0.05 ? loc("Off") : String(format: "%.1f s", min(value, most)))
                    .font(.subheadline.weight(.bold).monospacedDigit())
            }
            BSlider(value: Binding(get: { min(value, most) }, set: { change($0) }), in: 0...most,
                    onEditingChanged: { e in if e { began() } else { done() } })
                .doubleTapReset { began(); change(0); done() }
        }
    }
}

/// Speech of the selected clip: remove noise, Restore voice (an optional AI model), and Apple's Audio Mix for
/// spatial recordings.
struct SpeechSheet: View {
    @ObservedObject var model: EditorModel
    @ObservedObject private var cleanup = SpeechCleanup.shared
    @ObservedObject private var voice = VoiceRestoreModel.shared
    @State private var strength: Double?
    @State private var restoreStrength: Double?
    @State private var intensity: Double?
    @State private var spatial = false
    @State private var askMobile = false

    var body: some View {
        ScrollView {
            PanelStack(spacing: 16, span: 1) {
                if let fx = currentFX {
                    HStack {
                        Text("Speech").font(.title3.weight(.heavy))
                        Spacer()
                        statusView
                    }
                    card {
                        VStack(alignment: .leading, spacing: 12) {
                            OnOffRow(title: "Remove noise", subtitle: "Wind, traffic, hum and room echo out, the voice stays.",
                                     isOn: fx.denoise > 0.001) { on in
                                var f = fx; f.denoise = on ? 1 : 0; set(f)
                            }
                            if fx.denoise > 0.001 {
                                HStack {
                                    Text("Strength").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                                    Spacer()
                                    Text("\(Int(((strength ?? fx.denoise) * 100).rounded())) %")
                                        .font(.subheadline.weight(.bold).monospacedDigit())
                                }
                                BSlider(value: Binding(get: { strength ?? fx.denoise }, set: { strength = $0 }), in: 0.1...1,
                                       onEditingChanged: { e in
                                    if !e, let v = strength { var f = fx; f.denoise = v; set(f); strength = nil }
                                })
                                .tint(Theme.accent)
                                .doubleTapReset { var f = fx; f.denoise = 1; set(f); strength = nil }
                            }
                        }
                    }
                    card { restoreCard(fx) }
                    PanelBreak()
                    if !forSound && (spatial || fx.mix != nil) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Audio Mix").font(.footnote.weight(.semibold)).textCase(.uppercase).foregroundStyle(Theme.muted)
                            HStack(spacing: 8) {
                                chip("Off", on: fx.mix == nil) { var f = fx; f.mix = nil; set(f) }
                                ForEach(SpatialMixStyle.allCases, id: \.self) { st in
                                    chip(st.title, on: fx.mix == st) { var f = fx; f.mix = st; set(f) }
                                }
                            }
                            if fx.mix != nil {
                                BSlider(value: Binding(get: { intensity ?? fx.mixIntensity }, set: { intensity = $0 }), in: 0...1,
                                       onEditingChanged: { e in
                                    if !e, let v = intensity { var f = fx; f.mixIntensity = v; set(f); intensity = nil }
                                })
                                .tint(Theme.accent)
                                .doubleTapReset { var f = fx; f.mixIntensity = SpeechFX().mixIntensity; set(f); intensity = nil }
                            }
                            Text("Apple's voice isolation, for videos recorded with spatial audio on iPhone 16 and newer.")
                                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Text("Everything runs on your iPhone. The cleaned sound is made once and kept, so playback and export use it right away.")
                        .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    if forSound {
                        ApplyRow(model: model, kind: .soundSpeech)
                    } else if model.selectedStackIndex == nil {
                        ApplyRow(model: model, kind: .speech)
                    } else {
                        Text("Goes to every clip in the stack.")
                            .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                    }
                }
            }
            .padding(20)
        }
        .scrollIndicators(.hidden)
        .task(id: model.selectedClipID) {
            spatial = false
            guard !forSound, let i = model.selectedIndex else { return }
            spatial = await SpeechCleanup.hasSpatialAudio(Paths.mediaURL(model.project.clips[i].mediaFile))
        }
        // the model just arrived: clips waiting for it get their restored sound
        .onChange(of: voice.isReady) { _, ready in if ready { model.rebuild() } }
        .alert("Download on mobile data?", isPresented: $askMobile) {
            Button("Download anyway") { voice.start() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(String(format: loc("The Enhance voice model is %@. Wi-Fi is better."), VoiceRestore.sizeLabel))
        }
    }

    /// Restore voice: on / off, then the model download (size first) or the strength.
    @ViewBuilder
    private func restoreCard(_ fx: SpeechFX) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            OnOffRow(title: "Enhance voice",
                     subtitle: "AI rebuilds the voice as if it was recorded up close on a good mic: no room echo, clearer and fuller.",
                     isOn: fx.restore > 0.001) { on in var f = fx; f.restore = on ? 1 : 0; set(f) }
            if fx.restore > 0.001 {
                if voice.isReady {
                    HStack {
                        Text("Strength").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                        Spacer()
                        Text("\(Int(((restoreStrength ?? fx.restore) * 100).rounded())) %")
                            .font(.subheadline.weight(.bold).monospacedDigit())
                    }
                    BSlider(value: Binding(get: { restoreStrength ?? fx.restore }, set: { restoreStrength = $0 }), in: 0.1...1,
                           onEditingChanged: { e in
                        if !e, let v = restoreStrength { var f = fx; f.restore = v; set(f); restoreStrength = nil }
                    })
                    .tint(Theme.accent)
                    .doubleTapReset { var f = fx; f.restore = 1; set(f); restoreStrength = nil }
                } else {
                    restoreDownload
                }
                Text("It rebuilds the voice, so it can sound a little different. Music and other sounds in the clip go too.")
                    .font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The model isn't on the phone yet: its size, then progress with pause / resume.
    @ViewBuilder
    private var restoreDownload: some View {
        switch voice.state {
        case .downloading(let f), .paused(let f):
            let paused: Bool = { if case .paused = voice.state { return true }; return false }()
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(paused ? String(format: loc("Paused at %lld %%"), Int(f * 100))
                         : voice.waitingForNetwork ? String(format: loc("Waiting for the network · %lld %%"), Int(f * 100))
                         : String(format: loc("Downloading %lld %%"), Int(f * 100)))
                        .font(.subheadline.weight(.bold)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.7)
                    ProgressView(value: f).tint(Theme.accent)
                }
                Button { paused ? voice.start() : voice.pause() } label: {
                    Image(systemName: paused ? "play.fill" : "pause.fill").font(.subheadline.weight(.heavy))
                        .foregroundStyle(paused ? .black : .white)
                        .frame(width: 36, height: 36)
                        .background(paused ? Theme.accent : Theme.panel, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(loc(paused ? "Resume download" : "Pause download"))
            }
        case .preparing:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small).tint(Theme.accent)
                Text("Preparing the model…").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
        default:
            Button {
                if NetworkWatch.shared.onMobileData { askMobile = true } else { voice.start() }
            } label: {
                Label(String(format: loc("Download the model (%@)"), VoiceRestore.sizeLabel), systemImage: "arrow.down")
                    .font(.subheadline.weight(.bold)).foregroundStyle(.black)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .background(Theme.accent, in: Capsule())
            }
            .buttonStyle(.plain)
            if voice.state == .failed {
                Text("Download failed. Tap to try again, it continues where it stopped.")
                    .font(.caption.weight(.semibold)).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// A sound on the sound lane is selected (no Audio Mix: that needs a video's spatial track).
    private var forSound: Bool { model.selectedAudioIndex != nil }

    /// The settings shown: the selected sound's, or the selected clip's (a Stack: its first clip's).
    private var currentFX: SpeechFX? {
        if let ai = model.selectedAudioIndex { return model.project.audio[ai].speech ?? SpeechFX() }
        guard let i = model.selectedIndex ?? model.stackFirstIndex else { return nil }
        return model.project.clips[i].speech ?? SpeechFX()
    }

    private func set(_ f: SpeechFX) {
        if forSound { model.setAudioSpeech(f) } else { model.setSpeech(f) }
    }

    @ViewBuilder
    private var statusView: some View {
        if let ai = model.selectedAudioIndex {
            let a = model.project.audio[ai]
            status(working: cleanup.isWorking(a), key: SpeechCleanup.key(a), ready: SpeechCleanup.readyURL(a) != nil)
        } else if let i = model.selectedIndex ?? model.stackFirstIndex {
            let c = model.project.clips[i]
            status(working: cleanup.isWorking(c), key: SpeechCleanup.key(c), ready: SpeechCleanup.readyURL(c) != nil)
        }
    }

    @ViewBuilder
    private func status(working: Double?, key: String?, ready: Bool) -> some View {
        if let p = working {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small).tint(Theme.accent)
                Text("\(Int(p * 100)) %").font(.subheadline.weight(.bold).monospacedDigit()).foregroundStyle(Theme.muted)
            }
        } else if let k = key, cleanup.failed.contains(k) {
            Label(loc("Could not clean up"), systemImage: "exclamationmark.triangle.fill")
                .font(.footnote.weight(.bold)).foregroundStyle(.orange)
        } else if ready {
            Label(loc("Ready"), systemImage: "checkmark.circle.fill")
                .font(.footnote.weight(.bold)).foregroundStyle(Theme.accent)
        }
    }

    private func card<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        content()
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 14))
    }

    private func chip(_ title: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(loc(title)).font(.subheadline.weight(.bold))
                .foregroundStyle(on ? .black : .white)
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 36)
                .background(on ? Theme.accent : Theme.panel, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}
