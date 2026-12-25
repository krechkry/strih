import SwiftUI
import UIKit

// MARK: Model

extension EditorModel {
    /// Autotune or an effect is on what's selected (the tool in the bar is lime).
    var audioFXOn: Bool {
        let s = editedSound
        return s.speech?.autotune != nil || !s.chain.known.isEmpty
    }

    /// A tap on an effect: on (last in the order, as it was set the last time) and it plays, or off. One undo step.
    func toggleAudioFX(_ kind: AudioFXKind) {
        let on = editedSound.chain.contains { $0.kind == kind }
        changeSound(play: !on) { _, chain in chain.toggle(kind) }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    /// A slider let go: the new setting is kept for the next time too.
    func setAudioFX(_ f: AudioFXItem) {
        AudioFXMemory.keep(f)
        changeSound(play: true) { _, chain in
            guard let i = chain.firstIndex(where: { $0.name == f.name }) else { return }
            chain[i] = f
        }
    }

    /// The Order list: the effects in a new order, or one taken off there (one undo step).
    func setAudioFXOrder(_ list: [AudioFXItem]) {
        changeSound(play: true) { _, chain in chain = chain.reordered(list) }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    /// What is selected is turned all the way down or disabled: its effects can't be heard.
    var editedSoundSilent: Bool {
        switch soundTarget {
        case .clip(let i)?: return project.clips[i].volume <= 0.001 || project.clips[i].isOff
        case .sound(let i)?: return project.audio[i].volume <= 0.001 || project.audio[i].isOff
        case .layer(let i)?: return project.overlays[i].volume <= 0.001 || project.overlays[i].isOff
        case .stack?, nil: return false
        }
    }
}

// MARK: Panel

/// Audio FX (iOS 1.6, Krystof 2026-12-24): effects on the sound of a clip, a Stack, a video layer or a sound, Autotune
/// one of them. The sliders of the one tapped last are on top, the library is under them. A tap puts an effect on and
/// plays it, another takes it off; the numbers say in which order the sound goes through them.
struct AudioFXSheet: View {
    @ObservedObject var model: EditorModel
    @ObservedObject private var cleanup = SpeechCleanup.shared
    /// The tile tapped last.
    @State private var picked: AudioFXTile?
    /// Autotune is looking for the key.
    @State private var finding = false
    /// The Order list is open.
    @State private var ordering = false
    /// The slider under the finger: which one, and where it is.
    @State private var drag: (slider: String, value: Double)?
    @Environment(\.panelHeight) private var panelHeight
    @Environment(\.closePanel) private var close
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let sound = model.editedSound
        let chain = sound.chain.known
        let tune = sound.speech?.autotune
        Group {
            // the sliders stay on top while the effects scroll under them (big text: everything scrolls)
            if textSize.isAccessibilitySize {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        header(chain, tune)
                        settings(chain, tune)
                        library(chain, tune)
                        footer(chain, tune)
                    }
                    .padding(20)
                }
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    header(chain, tune)
                    settings(chain, tune)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            library(chain, tune)
                            footer(chain, tune)
                        }
                        .padding(.bottom, 20)
                    }
                    .scrollIndicators(.hidden)
                }
                .padding([.horizontal, .top], 20)
            }
        }
        .onChange(of: chain.count + (tune == nil ? 0 : 1)) { _, n in if n < 2 { ordering = false } }
        .onChange(of: selection) { _, _ in picked = nil; drag = nil; finding = false }
        .onChange(of: model.soundTarget == nil) { _, gone in if gone { close() } }
        .panelMenu(isPresented: $ordering, height: panelHeight) { AudioFXOrderList(model: model) }
    }

    private var selection: [UUID?] { [model.selectedClipID, model.selectedStackID, model.selectedOverlayID, model.selectedAudioID] }

    // MARK: Top

    private func header(_ chain: [AudioFXItem], _ tune: AutotuneFX?) -> some View {
        HStack(spacing: 10) {
            Text("Audio FX").font(.title3.weight(.heavy)).lineLimit(1).minimumScaleFactor(0.7).layoutPriority(1)
            Spacer(minLength: 0)
            status
            if chain.count + (tune == nil ? 0 : 1) > 1 {
                Button { ordering = true } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "square.3.layers.3d").font(.system(size: 12, weight: .heavy))
                        Text("Order").font(.footnote.weight(.heavy)).textCase(.uppercase)
                            .lineLimit(1).minimumScaleFactor(0.5)
                    }
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.horizontal, 12).frame(height: 30)
                    .background(Theme.panel2, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(loc("Order"))
            }
        }
        .frame(minHeight: 30)
    }

    /// How far the sound is: a percentage while it is made, a tick when it is there.
    @ViewBuilder
    private var status: some View {
        let steps = model.editedSoundSources.flatMap(\.steps)
        let keys = steps.compactMap { SpeechCleanup.key($0) }
        let running = keys.filter { cleanup.progress[$0] != nil }
        if !running.isEmpty {
            let left: Double = running.reduce(0.0) { sum, key in sum + 1 - (cleanup.progress[key] ?? 0) }
            let done: Double = 1 - left / Double(keys.count)
            HStack(spacing: 6) {
                ProgressView().controlSize(.small).tint(Theme.accent)
                Text(verbatim: "\(Int(100 * done)) %")
                    .font(.subheadline.weight(.bold).monospacedDigit()).foregroundStyle(Theme.muted)
            }
        } else if keys.contains(where: { cleanup.failed.contains($0) }) {
            Label(loc("Could not make it"), systemImage: "exclamationmark.triangle.fill")
                .font(.footnote.weight(.bold)).foregroundStyle(.orange)
                .lineLimit(1).minimumScaleFactor(0.7)
        } else if !steps.isEmpty, !steps.contains(where: { cleanup.needsWork($0) }) {
            Label(loc("Ready"), systemImage: "checkmark.circle.fill")
                .font(.footnote.weight(.bold)).foregroundStyle(Theme.accent)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
    }

    // MARK: Sliders

    /// The effect the sliders are of: the one tapped last while it is on, else the last one that is.
    private func shown(_ chain: [AudioFXItem], _ tune: AutotuneFX?) -> AudioFXTile? {
        switch picked {
        case .autotune? where tune != nil || finding: return .autotune
        case .fx(let k)? where chain.contains { $0.kind == k }: return picked
        default: return chain.last?.kind.map { .fx($0) } ?? (tune != nil ? .autotune : nil)
        }
    }

    private func settings(_ chain: [AudioFXItem], _ tune: AutotuneFX?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            switch shown(chain, tune) {
            case .autotune?:
                if let at = tune {
                    slider("autotune.vocoder", loc("Autotune") + " · " + loc("Vocoder"), value: at.vocoder, reset: 0, text: percent) { v in
                        var a = at; a.vocoder = v; model.setAutotune(a)
                    }
                    slider("autotune.robo", loc("Robo"), value: at.robo, reset: 0, text: percent) { v in
                        var a = at; a.robo = v; model.setAutotune(a)
                    }
                    AutotuneKeyRow(model: model, at: at)
                } else {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small).tint(Theme.accent)
                        Text("Finding the key…").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                    }
                }
            case .fx(let k)?:
                if let f = chain.last(where: { $0.kind == k }) { sliders(k, f) }
            case nil:
                Text("Tap an effect: it goes on and plays right away. Tap it again to take it off.")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        // the same height with one slider, two or none: the tiles under it don't move away from the finger
        .frame(maxWidth: .infinity, minHeight: 124, alignment: .leading)
        .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 14))
        // a low panel takes the room from the tiles, never from the sliders
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func sliders(_ k: AudioFXKind, _ f: AudioFXItem) -> some View {
        slider(k.rawValue + ".amount", ([k.title] + [k.amountTitle].compactMap { $0 }).map { loc($0) }.joined(separator: " · "),
               value: f.a, reset: k.defaults.amount, ends: k.amountEnds, middle: k == .pan, text: { k.amountText($0) }) { v in
            var g = f; g.amount = v; model.setAudioFX(g)
        }
        if let second = k.secondTitle {
            slider(k.rawValue + ".second", loc(second), value: f.b, reset: k.defaults.second, ends: k.secondEnds,
                   text: { k.secondIsWord ? loc(k.secondText($0)) : k.secondText($0) }) { v in
                var g = f; g.second = v; model.setAudioFX(g)
            }
        }
        if k == .orbit { note("It circles around your head, so listen with headphones.") }
        if let title = k.switchTitle {
            Toggle(isOn: Binding(get: { f.b > 0.5 }, set: { on in
                var g = f; g.second = on ? 1 : 0; model.setAudioFX(g)
            })) {
                Text(loc(title)).font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
            }
            .tint(Theme.accent)
        }
        if k == .brake {
            let place = Brake.Place(f.b)
            Picker(loc(k.title), selection: Binding(get: { place }, set: { p in
                var g = f; g.second = p.rawValue; model.setAudioFX(g)
            })) {
                ForEach(Brake.Place.allCases, id: \.self) { Text(loc($0.title)).tag($0) }
            }
            .pickerStyle(.segmented)
            note(place.note)
        }
    }

    private func note(_ s: String) -> some View {
        Text(loc(s)).font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func percent(_ v: Double) -> String { "\(Int((v * 100).rounded())) %" }

    /// One slider. The sound is made again only when the finger lets go. `middle`: it holds in the middle.
    private func slider(_ id: String, _ title: String, value: Double, reset: Double, ends: (String, String)? = nil,
                        middle: Bool = false, text: (Double) -> String, set: @escaping (Double) -> Void) -> some View {
        let now = drag?.slider == id ? drag?.value ?? value : value
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.7)
                Spacer()
                Text(text(now)).monospacedDigit().lineLimit(1)
            }
            .font(.subheadline.weight(.bold))
            BSlider(value: Binding(get: { now }, set: { drag = (id, $0) }), in: 0...1, onEditingChanged: { e in
                guard !e, let d = drag, d.slider == id else { return }
                set(d.value < 0.02 ? 0 : min(middle && abs(d.value - 0.5) < 0.02 ? 0.5 : d.value, 1))
                drag = nil
            })
            .tint(Theme.accent)
            .doubleTapReset { drag = nil; set(reset) }
            .accessibilityLabel(title)
            .accessibilityValue(text(now))
            if let ends {
                HStack {
                    Text(loc(ends.0))
                    Spacer()
                    Text(loc(ends.1))
                }
                .font(.caption2.weight(.semibold)).foregroundStyle(Theme.muted)
            }
        }
    }

    // MARK: Library

    private func library(_ chain: [AudioFXItem], _ tune: AutotuneFX?) -> some View {
        let first = tune == nil ? 0 : 1
        let top = shown(chain, tune)
        return LibraryShelfView(library: .audioFX, categories: AudioFXTile.categories,
                                emptyHint: "No favorites yet. Tap the heart on an effect (or hold it) to keep it here, in every project.",
                                heartLast: true) { shelf, favorites, toggle in
            let tiles = LibraryShelf.filter(AudioFXTile.library, shelf: shelf, favorites: favorites, id: \.id, categories: \.categories)
            LazyVGrid(columns: Device.grid(3, spacing: 8, padMin: 120), spacing: 8) {
                ForEach(tiles) { t in
                    AudioFXTileView(tile: t, number: number(t, chain, tune, first), front: t == top,
                                    liked: favorites.contains(t.id), toggleLike: { toggle(t.id) }) { tap(t, chain, tune) }
                }
            }
        }
    }

    /// Its place in the order, from 1 (nil: it is off).
    private func number(_ t: AudioFXTile, _ chain: [AudioFXItem], _ tune: AutotuneFX?, _ first: Int) -> Int? {
        switch t {
        case .autotune: return tune != nil || finding ? 1 : nil
        case .fx(let k): return chain.firstIndex { $0.kind == k }.map { $0 + 1 + first }
        }
    }

    private func tap(_ t: AudioFXTile, _ chain: [AudioFXItem], _ tune: AutotuneFX?) {
        picked = t
        switch t {
        case .autotune:
            if tune != nil { model.setAutotune(nil, play: false) } else { findKey() }
            UISelectionFeedbackGenerator().selectionChanged()
        case .fx(let k): model.toggleAudioFX(k)
        }
    }

    /// Autotune on: the key is found first (a second or so), then the voice is made once with it.
    private func findKey() {
        guard !finding else { finding = false; return }
        model.pause()
        let src = model.autotuneKeySource()
        let here = selection
        finding = true
        Task {
            var found: MusicKey?
            if let s = src {
                found = s.music ? await KeyDetect.key(ofMusicFile: s.url, from: s.from, seconds: s.seconds)
                                : await KeyDetect.key(ofVoiceFile: s.url, from: s.from, seconds: s.seconds)
            }
            // tapped off, or the selection moved on meanwhile: nothing to turn on
            guard finding, here == selection else { return }
            finding = false
            guard model.editedAutotune == nil else { return }
            var at = AutotuneFX()
            at.found = found
            model.setAutotune(at)
        }
    }

    // MARK: Bottom

    @ViewBuilder
    private func footer(_ chain: [AudioFXItem], _ tune: AutotuneFX?) -> some View {
        if !chain.isEmpty || tune != nil {
            if model.editedSoundSilent {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "speaker.slash.fill").font(.footnote.weight(.bold))
                    Text("Its sound is off. Turn it up in Volume to hear the effects.").font(.footnote.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(.orange)
            }
            ApplyRow(model: model, kind: model.selectedAudioIndex != nil ? .soundAudioFX : .audioFX)
        }
        Text("Works best on a voice on its own. Everything is made on your iPhone once and kept, so playback and export play the same sound.")
            .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A tile of the Audio FX library: an amber icon, lime with its number while it is on, a thicker frame on the one whose
/// sliders are on top.
private struct AudioFXTileView: View {
    let tile: AudioFXTile
    let number: Int?
    let front: Bool
    let liked: Bool
    let toggleLike: () -> Void
    let pick: () -> Void

    private var on: Bool { number != nil }

    var body: some View {
        Button(action: pick) {
            VStack(spacing: 6) {
                Image(systemName: tile.icon)
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(on ? Theme.accent : (ToolGroup.sound.tint ?? .white))
                    .frame(maxWidth: .infinity).frame(height: 50)
                    .background(Color.white.opacity(on ? 0.14 : 0.05), in: RoundedRectangle(cornerRadius: 8))
                Text(loc(tile.title)).font(.caption.weight(.bold)).lineLimit(1).minimumScaleFactor(0.5)
                    .foregroundStyle(on ? Theme.accent : .white)
            }
            .padding(6).padding(.bottom, 2)
            .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(on ? Theme.accent : .clear, lineWidth: front ? 2.5 : 1.2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(loc(tile.title))
        .accessibilityValue(number.map { String(format: loc("Number %lld in the order"), $0) } ?? "")
        .accessibilityAddTraits(on ? .isSelected : [])
        .overlay(alignment: .topTrailing) { LikeHeart(liked: liked, toggle: toggleLike) }
        .overlay(alignment: .topLeading) {
            if let number {
                Text(verbatim: "\(number)")
                    .font(.system(size: 12, weight: .heavy).monospacedDigit()).foregroundStyle(.black)
                    .frame(width: 20, height: 20)
                    .background(Theme.accent, in: Circle())
                    .padding(9)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .contextMenu {
            Button(action: toggleLike) {
                Label(loc(liked ? "Remove from Favorites" : "Add to Favorites"), systemImage: liked ? "heart.slash" : "heart")
            }
        }
    }
}

// MARK: Order

/// The order the sound goes through the effects, the first on top. Autotune is always first: it needs the clean voice.
struct AudioFXOrderList: View {
    @ObservedObject var model: EditorModel
    @Environment(\.closeMenu) private var closeMenu
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let sound = model.editedSound
        let chain = sound.chain.known
        let tune = sound.speech?.autotune != nil
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Order").font(.title3.weight(.heavy))
                Spacer()
                EndButton(end: .done) { if let closeMenu { closeMenu() } else { dismiss() } }
            }
            Text(loc(tune ? "The sound goes through them from the top down. Drag to change the order. Autotune is always first, it needs the clean voice."
                          : "The sound goes through them from the top down. Drag to change the order."))
                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            List {
                if tune {
                    ForEach([AudioFXTile.autotune]) { t in row(1, t).moveDisabled(true) }
                        .onDelete { _ in model.setAutotune(nil) }
                }
                ForEach(Array(chain.enumerated()), id: \.element.name) { item in
                    if let k = item.element.kind { row(item.offset + (tune ? 2 : 1), .fx(k)) }
                }
                .onMove { from, to in
                    var list = chain
                    list.move(fromOffsets: from, toOffset: to)
                    model.setAudioFXOrder(list)
                }
                .onDelete { rows in
                    var list = chain
                    list.remove(atOffsets: rows)
                    model.setAudioFXOrder(list)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .environment(\.editMode, .constant(.active))
        }
        .padding(20)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func row(_ n: Int, _ t: AudioFXTile) -> some View {
        HStack(spacing: 12) {
            Text(verbatim: "\(n)")
                .font(.system(size: 12, weight: .heavy).monospacedDigit()).foregroundStyle(.black)
                .frame(width: 22, height: 22).background(Theme.accent, in: Circle())
            Image(systemName: t.icon).font(.subheadline.weight(.bold)).frame(width: 22)
            Text(loc(t.title)).font(.subheadline.weight(.bold))
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .listRowBackground(Theme.panel2)
    }
}
