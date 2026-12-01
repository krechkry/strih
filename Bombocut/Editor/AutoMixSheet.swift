import SwiftUI
import UIKit

// MARK: Model actions

extension EditorModel {
    private static let autoMixSettingsKey = "autoMixSettings"

    /// The settings shown in the panel: the project's (after a run), else the last ones used anywhere.
    /// Only the platform is picked (inbox 2026-11-29: presets only, one tap); the rest is always the standard mix.
    var autoMixSettings: AutoMixSettings {
        var out = AutoMixSettings()
        if let s = project.autoMix?.settings {
            out.target = s.target
        } else if let d = UserDefaults.standard.data(forKey: Self.autoMixSettingsKey),
                  let s = try? JSONDecoder().decode(AutoMixSettings.self, from: d) {
            out.target = s.target
        }
        return out
    }

    /// One tap on a platform: mixed for it. Listens first unless the sounds are the same as at the last listening
    /// (then only the master target changes, right away).
    func autoMix(for target: LoudnessTarget) {
        var s = autoMixSettings
        s.target = target
        if let st = project.autoMix, Self.sameSounds(st, project) {
            setAutoMixSettings(s)
            showToast(loc("Mixed"))
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            return
        }
        if let d = try? JSONEncoder().encode(s) { UserDefaults.standard.set(d, forKey: Self.autoMixSettingsKey) }
        runAutoMix()
    }

    /// The sounds Auto Mix listened to are still the ones that play, where they were.
    private static func sameSounds(_ st: AutoMixState, _ p: Project) -> Bool {
        let now = AutoMixAnalyzer.inputs(p)
        guard now.count == st.sources.count else { return false }
        return now.allSatisfy { i in
            st.sources.contains { $0.id == i.id && abs($0.span.start - i.timelineStart) < 0.01 && abs($0.span.end - i.timelineEnd) < 0.01 }
        }
    }

    /// A setting changed: remembered for next time; a project already mixed is mixed again with it right away
    /// (one undo step, no listening again).
    func setAutoMixSettings(_ s: AutoMixSettings) {
        if let d = try? JSONEncoder().encode(s) { UserDefaults.standard.set(d, forKey: Self.autoMixSettingsKey) }
        guard var st = project.autoMix else { objectWillChange.send(); return }
        guard st.settings != s else { return }
        st.settings = s
        mutate { EditorModel.applyAutoMix(st, into: &$0) }
    }

    /// Mix: listens to every sound, then sets the volumes and ducking (one undo step).
    func runAutoMix() {
        guard autoMixWorking == nil else { return }
        pause()
        let inputs = AutoMixAnalyzer.inputs(project)
        guard !inputs.isEmpty else { showNote(loc("There's no sound to mix yet.")); return }
        autoMixWorking = 0
        let total = Double(inputs.count)
        autoMixTask = Task { @MainActor [weak self] in
            let found = await AutoMixAnalyzer.analyze(inputs) { n in
                Task { @MainActor in self?.autoMixWorking = Double(n) / total }
            }
            guard let self else { return }
            self.autoMixWorking = nil
            self.autoMixTask = nil
            if Task.isCancelled { return }
            guard !found.isEmpty else { self.showNote(loc("There's no sound to mix yet.")); return }
            let old = self.project.autoMix
            let sources = found.map { src -> AutoMixSource in
                var s = src
                if let o = old?.sources.first(where: { $0.id == src.id }) {
                    s.before = o.before                                   // Remove goes back to before the first mix
                    if o.category != o.guessed { s.category = o.category } // a category the user picked stays
                }
                return s
            }
            let st = AutoMixState(settings: self.autoMixSettings, sources: sources, ducks: [])
            self.mutate { EditorModel.applyAutoMix(st, into: &$0) }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            self.showToast(loc("Mixed"))
        }
    }

    func cancelAutoMix() {
        autoMixTask?.cancel()
        autoMixTask = nil
        autoMixWorking = nil
    }

    /// Heard wrong: mix this sound as another category.
    func setAutoMixCategory(_ id: UUID, _ c: MixCategory) {
        guard var st = project.autoMix, let i = st.sources.firstIndex(where: { $0.id == id }),
              st.sources[i].category != c else { return }
        st.sources[i].category = c
        mutate { EditorModel.applyAutoMix(st, into: &$0) }
    }

    /// Back to the volumes from before Auto Mix, no ducking, no master stage.
    func removeAutoMix() {
        guard let st = project.autoMix else { return }
        mutate { p in
            for s in st.sources {
                // muted since: stays muted
                if let i = p.clips.firstIndex(where: { $0.id == s.id }), p.clips[i].volume > 0.001 { p.clips[i].volume = s.before }
                if let i = p.audio.firstIndex(where: { $0.id == s.id }), p.audio[i].volume > 0.001 { p.audio[i].volume = s.before }
            }
            p.autoMix = nil
        }
    }

    /// Volumes and ducks from the sources and settings, into the project.
    static func applyAutoMix(_ state: AutoMixState, into p: inout Project) {
        var st = state
        let volumes = AutoMixPlan.volumes(st.sources, st.settings)
        // a sound muted or switched off since the listening stays that way (Krystof: muted clips came back loud)
        for (id, v) in volumes {
            if let i = p.clips.firstIndex(where: { $0.id == id }), p.clips[i].volume > 0.001, !p.clips[i].isOff { p.clips[i].volume = v }
            if let i = p.audio.firstIndex(where: { $0.id == id }), p.audio[i].volume > 0.001, !p.audio[i].isOff { p.audio[i].volume = v }
        }
        st.ducks = AutoMixPlan.ducks(st.sources, st.settings)
        p.autoMix = st
    }
}

// MARK: Panel

/// Auto Mix: pick where the video goes, one tap mixes for it. What was heard is folded away under Details.
struct AutoMixSheet: View {
    @ObservedObject var model: EditorModel
    @State private var details = false

    var body: some View {
        let st = model.project.autoMix
        VStack(alignment: .leading, spacing: 16) {
            Text("Auto Mix").font(.pTitle3.weight(.heavy))
            tip
            if let w = model.autoMixWorking { working(w) }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(LoudnessTarget.allCases, id: \.self) { t in
                    tile(t, on: st?.settings.target == t)
                }
            }
            .disabled(model.autoMixWorking != nil)
            .opacity(model.autoMixWorking != nil ? 0.5 : 1)
            if let st, !st.sources.isEmpty, model.autoMixWorking == nil { mixed(st) }
        }
        .padding(20)
        .presentationBackground(Theme.panel)
    }

    private var tip: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "lightbulb.fill").foregroundStyle(Theme.accent)
            Text("Best to use when the whole project is finished, right before export.")
                .font(.pSubheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 12))
    }

    private func detail(_ t: LoudnessTarget) -> String {
        guard let l = t.lufs else { return loc("Loudness stays") }
        return String(format: loc("%lld LUFS"), Int(l))
    }

    /// Like the export presets: lime when the project is mixed for it.
    private func tile(_ t: LoudnessTarget, on: Bool) -> some View {
        Button { model.autoMix(for: t) } label: {
            VStack(spacing: 2) {
                Text(loc(t.title)).font(.pSubheadline.weight(.bold))
                    .lineLimit(1).minimumScaleFactor(Device.mac ? max(0.7, 0.9) : 0.7)
                Text(verbatim: detail(t))
                    .font(.pCaption.weight(.semibold).monospacedDigit())
                    .lineLimit(1).minimumScaleFactor(Device.mac ? max(0.7, 0.9) : 0.7)
                    .opacity(0.65)
            }
            .foregroundStyle(on ? .black : .white)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(on ? Theme.accent : Theme.panel2, in: RoundedRectangle(cornerRadius: 14))
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }

    private func working(_ w: Double) -> some View {
        HStack(spacing: 12) {
            ProgressView().tint(.black)
            Text(String(format: loc("Listening… %lld %%"), Int(w * 100)))
                .font(.pHeadline).foregroundStyle(.black).monospacedDigit()
            Spacer()
            Button { model.cancelAutoMix() } label: {
                Image(systemName: "xmark").font(.ms(14, weight: .heavy)).foregroundStyle(.black)
            }
            .accessibilityLabel(loc("Cancel"))
        }
        .padding(.horizontal, 18)
        .frame(height: 52)
        .background(Theme.accent.opacity(0.7), in: Capsule())
    }

    @ViewBuilder
    private func mixed(_ st: AutoMixState) -> some View {
        Button { withAnimation(.easeOut(duration: 0.2)) { details.toggle() } } label: {
            HStack {
                Text("What Auto Mix heard").font(.pSubheadline.weight(.bold))
                Spacer()
                Image(systemName: details ? "chevron.up" : "chevron.down").font(.ms(13, weight: .bold))
            }
            .foregroundStyle(Theme.muted)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        if details {
            ForEach(st.sources) { src in row(src) }
            Text("Tap a category to fix what was heard wrong.")
                .font(.pCaption.weight(.semibold)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        Button(role: .destructive) { model.removeAutoMix() } label: {
            Text("Remove Auto Mix").font(.pSubheadline.weight(.semibold))
                .lineLimit(1).minimumScaleFactor(Device.mac ? max(0.7, 0.9) : 0.7)
                .frame(maxWidth: .infinity).frame(height: 44)
                .background(Theme.panel2, in: Capsule())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.red)
    }

    private func row(_ src: AutoMixSource) -> some View {
        HStack(spacing: 10) {
            Image(systemName: src.isClip ? "film" : "music.note.list")
                .foregroundStyle(Theme.muted).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(src.name).font(.pSubheadline.weight(.semibold)).lineLimit(1)
                if let l = src.category == .dialogue ? (src.speechLUFS ?? src.lufs) : src.lufs {
                    Text(String(format: loc("Was %lld LUFS"), Int(l.rounded())))
                        .font(.pCaption.monospacedDigit()).foregroundStyle(Theme.muted)
                } else {
                    Text("Silent").font(.pCaption).foregroundStyle(Theme.muted)
                }
            }
            Spacer(minLength: 8)
            Menu {
                ForEach(MixCategory.allCases, id: \.self) { c in
                    Button { model.setAutoMixCategory(src.id, c) } label: {
                        Label(loc(c.title), systemImage: c == src.category ? "checkmark" : c.icon)
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: src.category.icon).font(.ms(12, weight: .bold))
                    Text(loc(src.category.title)).font(.pSubheadline.weight(.bold)).lineLimit(1)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12).frame(height: 32)
                .background(Theme.panel2, in: Capsule())
            }
        }
    }
}
