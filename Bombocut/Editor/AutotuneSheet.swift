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
        if let at {
            UserDefaults.standard.set(at.strength, forKey: AutotuneSheet.strengthKey)
            UserDefaults.standard.set(at.speed, forKey: AutotuneSheet.speedKey)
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

/// Autotune (AUD-01): the voice snapped to the notes of the key, hard and robotic by default. Its own icon in the
/// sound tools (Krystof 2026-12-05); the audio Effects tab (AUD-00) comes in 1.5.
struct AutotuneSheet: View {
    @ObservedObject var model: EditorModel
    @ObservedObject private var cleanup = SpeechCleanup.shared
    @State private var strength: Double?
    @State private var speed: Double?
    @State private var finding = false

    static let strengthKey = "autotune.strength"
    static let speedKey = "autotune.speed"

    /// The settings a new Autotune starts with: the last ones used, at first full strength and instant.
    static var lastUsed: AutotuneFX {
        var at = AutotuneFX()
        let d = UserDefaults.standard
        if d.object(forKey: strengthKey) != nil { at.strength = min(max(d.double(forKey: strengthKey), 0.1), 1) }
        if d.object(forKey: speedKey) != nil { at.speed = min(max(d.double(forKey: speedKey), 0), 1) }
        return at
    }

    private var czech: Bool { AppLanguage.current == "cs" }

    var body: some View {
        ScrollView {
            PanelStack(spacing: 16, span: 1) {
                HStack {
                    Text("Autotune").font(.title3.weight(.heavy))
                    Spacer()
                    statusView
                }
                card {
                    OnOffRow(title: "Autotune",
                             subtitle: "Snaps the voice to the notes of the key. Hard and robotic, like rap autotune.",
                             isOn: model.editedAutotune != nil || finding) { on in turn(on) }
                }
                if finding && model.editedAutotune == nil {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small).tint(Theme.accent)
                        Text("Finding the key…").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                    }
                }
                if let at = model.editedAutotune {
                    card { sliders(at) }
                    card { keyRow(at) }
                }
                PanelBreak()
                Text("Works best on a voice on its own. Everything runs on your iPhone: the tuned voice is made once and kept, so playback and export play the same sound.")
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(20)
        }
        .scrollIndicators(.hidden)
    }

    // MARK: Parts

    @ViewBuilder
    private func sliders(_ at: AutotuneFX) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Strength").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                Spacer()
                Text("\(Int(((strength ?? at.strength) * 100).rounded())) %")
                    .font(.subheadline.weight(.bold).monospacedDigit())
            }
            BSlider(value: Binding(get: { strength ?? at.strength }, set: { strength = $0 }), in: 0.1...1,
                    onEditingChanged: { e in
                if !e, let v = strength { var a = at; a.strength = v; model.setAutotune(a); strength = nil }
            })
            .tint(Theme.accent)
            .doubleTapReset { var a = at; a.strength = 1; model.setAutotune(a); strength = nil }

            HStack {
                Text("Speed").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                Spacer()
                Text(loc((speed ?? at.speed) > 0.97 ? "Instant" : "\(Int(((speed ?? at.speed) * 100).rounded())) %"))
                    .font(.subheadline.weight(.bold).monospacedDigit())
            }
            BSlider(value: Binding(get: { speed ?? at.speed }, set: { speed = $0 }), in: 0...1,
                    onEditingChanged: { e in
                if !e, let v = speed { var a = at; a.speed = v; model.setAutotune(a); speed = nil }
            })
            .tint(Theme.accent)
            .doubleTapReset { var a = at; a.speed = 1; model.setAutotune(a); speed = nil }
            HStack {
                Text("Natural")
                Spacer()
                Text("Robotic")
            }
            .font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
        }
    }

    @ViewBuilder
    private func keyRow(_ at: AutotuneFX) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Song key").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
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
                            .font(.subheadline.weight(.bold)).lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.bold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14).frame(minHeight: 36)
                    .background(Theme.panel, in: Capsule())
                }
            }
            if at.key == nil {
                Text(model.autotuneKeySource()?.music == true ? "Auto: found in the project's music."
                     : "Auto: found in the voice. Pick the key by hand if it sounds off.")
                    .font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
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
                    Text("\(Int(p * 100)) %").font(.subheadline.weight(.bold).monospacedDigit()).foregroundStyle(Theme.muted)
                }
            } else if cleanup.failed.contains(k) {
                Label(loc("Could not make it"), systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote.weight(.bold)).foregroundStyle(.orange)
            } else if FileManager.default.fileExists(atPath: SpeechCleanup.url(forKey: k).path) {
                Label(loc("Ready"), systemImage: "checkmark.circle.fill")
                    .font(.footnote.weight(.bold)).foregroundStyle(Theme.accent)
            }
        }
    }

    private func card<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        content()
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 14))
    }
}
