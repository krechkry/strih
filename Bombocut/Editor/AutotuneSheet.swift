import SwiftUI

// MARK: Model

extension EditorModel {
    /// The selected voice's Autotune (a clip, a Stack's first clip, or a sound), nil = off.
    var editedAutotune: AutotuneFX? {
        if let ai = selectedAudioIndex { return project.audio[ai].speech?.autotune }
        guard let i = selectedIndex ?? stackFirstIndex else { return nil }
        return project.clips[i].speech?.autotune
    }

    /// Something with a voice is selected (a clip that isn't a still, a Stack, a sound).
    var canAutotune: Bool {
        if selectedAudioIndex != nil { return true }
        if selectedStack != nil { return true }
        guard let i = selectedIndex else { return false }
        return !project.clips[i].still
    }

    /// Sets the selected voice's Autotune (nil = off); its other speech settings stay.
    func setAutotune(_ at: AutotuneFX?) {
        if let ai = selectedAudioIndex {
            var f = project.audio[ai].speech ?? SpeechFX()
            f.autotune = at
            setAudioSpeech(f)
        } else if let i = selectedIndex ?? stackFirstIndex {
            var f = project.clips[i].speech ?? SpeechFX()
            f.autotune = at
            setSpeech(f)
        }
    }

    /// Where Auto takes the key from: the project's music when there is some (the longest other sound that isn't a
    /// tuned voice), otherwise the voice itself.
    func autotuneKeySource() -> (url: URL, from: Double, seconds: Double, music: Bool)? {
        let music = project.audio.filter { a in
            !a.isOff && a.id != selectedAudioID && a.speech?.autotune == nil && a.duration >= 5
        }.max { $0.duration < $1.duration }
        if let m = music {
            return (Paths.mediaURL(m.file), m.inPoint, m.duration * m.speed, true)
        }
        if let ai = selectedAudioIndex {
            let a = project.audio[ai]
            return (Paths.mediaURL(a.file), a.inPoint, a.duration * a.speed, false)
        }
        guard let i = selectedIndex ?? stackFirstIndex else { return nil }
        let c = project.clips[i]
        return (Paths.mediaURL(c.mediaFile), c.inPoint, c.outPoint - c.inPoint, false)
    }
}

// MARK: Panel

/// Autotune (AUD-01): the voice snapped to the notes of the key at once (0 ms, the typical autotune sound), with
/// Vocoder and Robo to add more (Krystof 2026-12-06). Its own icon in the sound tools; the audio Effects tab (AUD-00)
/// comes in 1.5.
struct AutotuneSheet: View {
    @ObservedObject var model: EditorModel
    @ObservedObject private var cleanup = SpeechCleanup.shared
    @State private var dragVocoder: Double?
    @State private var dragRobo: Double?
    @State private var finding = false

    /// A new Autotune: 0 ms, full correction, no Vocoder, no Robo (the retune slider is gone, Krystof 2026-12-06).
    static var lastUsed: AutotuneFX { AutotuneFX() }

    private var czech: Bool { AppLanguage.current == "cs" }

    var body: some View {
        ScrollView {
            PanelStack(spacing: 16, span: 1) {
                HStack {
                    Text("Autotune").font(.pTitle3.weight(.heavy))
                    Spacer()
                    statusView
                }
                card {
                    OnOffRow(title: "Autotune",
                             subtitle: "Every note of the voice snaps onto the key at once: the typical autotune sound. Add Vocoder or Robo for more.",
                             isOn: model.editedAutotune != nil || finding) { on in turn(on) }
                }
                if finding && model.editedAutotune == nil {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small).tint(Theme.accent)
                        Text("Finding the key…").font(.pSubheadline.weight(.bold)).foregroundStyle(Theme.muted)
                    }
                }
                if let at = model.editedAutotune {
                    card { sliders(at) }
                    card { keyRow(at) }
                }
                PanelBreak()
                Text("Works best on a voice on its own. Everything runs on your iPhone: the tuned voice is made once and kept, so playback and export play the same sound.")
                    .font(.pFootnote.weight(.semibold)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(20)
        }
        .scrollIndicators(.hidden)
    }

    // MARK: Parts

    @ViewBuilder
    private func sliders(_ at: AutotuneFX) -> some View {
        // 0 ms is the base (Krystof 2026-12-06); these two only add on top of it, both 0 = the plain autotune
        VStack(alignment: .leading, spacing: 16) {
            amount("Vocoder", caption: "A synth plays your tuned notes, shaped by your voice.",
                   value: dragVocoder ?? at.vocoder, drag: $dragVocoder) { v in
                var a = at; a.vocoder = v; model.setAutotune(a)
            }
            amount("Robo", caption: "Metallic robot voice.", value: dragRobo ?? at.robo, drag: $dragRobo) { v in
                var a = at; a.robo = v; model.setAutotune(a)
            }
        }
    }

    /// One 0 to 100 % slider. The sound is made again only when the finger lets go.
    @ViewBuilder
    private func amount(_ title: LocalizedStringKey, caption: LocalizedStringKey, value: Double,
                        drag: Binding<Double?>, set: @escaping (Double) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.pSubheadline.weight(.bold)).foregroundStyle(Theme.muted)
                Spacer()
                Text("\(Int((value * 100).rounded())) %").font(.pSubheadline.weight(.bold).monospacedDigit())
            }
            BSlider(value: Binding(get: { value }, set: { drag.wrappedValue = $0 }), in: 0...1,
                    onEditingChanged: { e in
                if !e, let v = drag.wrappedValue { set(v < 0.02 ? 0 : min(v, 1)); drag.wrappedValue = nil }
            })
            .tint(Theme.accent)
            .doubleTapReset { set(0); drag.wrappedValue = nil }
            Text(caption).font(.pCaption.weight(.semibold)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func keyRow(_ at: AutotuneFX) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Song key").font(.pSubheadline.weight(.bold)).foregroundStyle(Theme.muted)
                Spacer()
                Menu {
                    Button {
                        var a = at; a.key = nil; model.setAutotune(a)
                    } label: {
                        if at.key == nil { Label(autoTitle(at), systemImage: "checkmark") } else { Text(autoTitle(at)) }
                    }
                    Divider()
                    ForEach(MusicKey.all, id: \.self) { k in
                        Button {
                            var a = at; a.key = k; model.setAutotune(a)
                        } label: {
                            if at.key == k { Label(k.title(czech: czech), systemImage: "checkmark") } else { Text(k.title(czech: czech)) }
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(at.key.map { $0.title(czech: czech) } ?? autoTitle(at))
                            .font(.pSubheadline.weight(.bold)).lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down").font(.pCaption.weight(.bold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14).frame(minHeight: 36)
                    .background(Theme.panel, in: Capsule())
                }
            }
            if at.key == nil {
                Text(model.autotuneKeySource()?.music == true ? "Auto: found in the project's music."
                     : "Auto: found in the voice. Pick the key by hand if it sounds off.")
                    .font(.pCaption.weight(.semibold)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func autoTitle(_ at: AutotuneFX) -> String {
        guard let k = at.found else { return loc("Auto") }
        return String(format: loc("Auto · %@"), k.title(czech: czech))
    }

    /// On: the key is found first (a second or so), then the voice is made once with it.
    private func turn(_ on: Bool) {
        guard on else { model.setAutotune(nil); return }
        guard model.editedAutotune == nil, !finding else { return }
        model.pause()
        let src = model.autotuneKeySource()
        let selection = [model.selectedClipID, model.selectedStackID, model.selectedAudioID]
        finding = true
        Task {
            var found: MusicKey?
            if let s = src {
                found = s.music ? await KeyDetect.key(ofMusicFile: s.url, from: s.from, seconds: s.seconds)
                                : await KeyDetect.key(ofVoiceFile: s.url, from: s.from, seconds: s.seconds)
            }
            finding = false
            // the selection moved on meanwhile: nothing to turn on
            guard selection == [model.selectedClipID, model.selectedStackID, model.selectedAudioID] else { return }
            var at = Self.lastUsed
            at.found = found
            model.setAutotune(at)
        }
    }

    @ViewBuilder
    private var statusView: some View {
        let key: String? = {
            if let ai = model.selectedAudioIndex { return SpeechCleanup.key(model.project.audio[ai]) }
            if let i = model.selectedIndex ?? model.stackFirstIndex { return SpeechCleanup.key(model.project.clips[i]) }
            return nil
        }()
        if model.editedAutotune != nil, let k = key {
            if let p = cleanup.progress[k] {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small).tint(Theme.accent)
                    Text("\(Int(p * 100)) %").font(.pSubheadline.weight(.bold).monospacedDigit()).foregroundStyle(Theme.muted)
                }
            } else if cleanup.failed.contains(k) {
                Label(loc("Could not make it"), systemImage: "exclamationmark.triangle.fill")
                    .font(.pFootnote.weight(.bold)).foregroundStyle(.orange)
            } else if FileManager.default.fileExists(atPath: SpeechCleanup.url(forKey: k).path) {
                Label(loc("Ready"), systemImage: "checkmark.circle.fill")
                    .font(.pFootnote.weight(.bold)).foregroundStyle(Theme.accent)
            }
        }
    }

    private func card<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        content()
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 14))
    }
}
