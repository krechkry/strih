import SwiftUI
import UIKit

// MARK: Model actions

extension EditorModel {
    private static let autoMixSettingsKey = "autoMixSettings"

    /// The settings shown in the panel: the project's (after a run), else the last ones used anywhere.
    var autoMixSettings: AutoMixSettings {
        if let s = project.autoMix?.settings { return s }
        guard let d = UserDefaults.standard.data(forKey: Self.autoMixSettingsKey),
              let s = try? JSONDecoder().decode(AutoMixSettings.self, from: d) else { return AutoMixSettings() }
        return s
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
                if let i = p.clips.firstIndex(where: { $0.id == s.id }) { p.clips[i].volume = s.before }
                if let i = p.audio.firstIndex(where: { $0.id == s.id }) { p.audio[i].volume = s.before }
            }
            p.autoMix = nil
        }
    }

    /// Volumes and ducks from the sources and settings, into the project.
    static func applyAutoMix(_ state: AutoMixState, into p: inout Project) {
        var st = state
        let volumes = AutoMixPlan.volumes(st.sources, st.settings)
        for (id, v) in volumes {
            if let i = p.clips.firstIndex(where: { $0.id == id }) { p.clips[i].volume = v }
            if let i = p.audio.firstIndex(where: { $0.id == id }) { p.audio[i].volume = v }
        }
        st.ducks = AutoMixPlan.ducks(st.sources, st.settings)
        p.autoMix = st
    }
}

// MARK: Panel

/// Auto Mix: where the video goes, what to do, Mix, then what was heard (fixable).
struct AutoMixSheet: View {
    @ObservedObject var model: EditorModel
    @State private var duck: Double?

    var body: some View {
        let s = model.autoMixSettings
        VStack(alignment: .leading, spacing: 16) {
            Text("Auto Mix").font(.title3.weight(.heavy))
            tip
            Text("Mix for").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
            ChipRow(items: LoudnessTarget.allCases.map { (loc($0.title), $0) }, selected: s.target) { t in
                var n = s; n.target = t; model.setAutoMixSettings(n)
            }
            Text(targetLine(s.target)).font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
            OnOffRow(title: "Level dialogue", subtitle: "Every voice at the same loudness", isOn: s.levelDialogue) { on in
                var n = s; n.levelDialogue = on; model.setAutoMixSettings(n)
            }
            OnOffRow(title: "Duck music under speech", subtitle: "Music goes down while someone talks", isOn: s.duckMusic) { on in
                var n = s; n.duckMusic = on; model.setAutoMixSettings(n)
            }
            if s.duckMusic { duckSlider(s) }
            OnOffRow(title: "Balance sound effects", subtitle: "Effects sit under the voice", isOn: s.balanceEffects) { on in
                var n = s; n.balanceEffects = on; model.setAutoMixSettings(n)
            }
            mixButton
            if let st = model.project.autoMix, !st.sources.isEmpty { found(st) }
        }
        .padding(20)
        .presentationBackground(Theme.panel)
    }

    private var tip: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "lightbulb.fill").foregroundStyle(Theme.accent)
            Text("Best to use when the whole project is finished, right before export.")
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 12))
    }

    private func targetLine(_ t: LoudnessTarget) -> String {
        guard let l = t.lufs else { return loc("Balances the sounds, the overall loudness stays as it is.") }
        return String(format: loc("Export comes out at %lld LUFS, peaks under %lld dB."), Int(l), Int(t.ceiling))
    }

    private func duckSlider(_ s: AutoMixSettings) -> some View {
        let v = duck ?? s.duckDB
        return HStack(spacing: 12) {
            Text("Duck by").font(.subheadline.weight(.semibold))
            BSlider(value: Binding(get: { v }, set: { duck = $0.rounded() }), in: 4...20) { editing in
                if !editing, let d = duck {
                    var n = s; n.duckDB = d; model.setAutoMixSettings(n)
                    duck = nil
                }
            }
            Text("\(Int(v)) dB").font(.subheadline.monospacedDigit()).foregroundStyle(Theme.muted).frame(width: 48, alignment: .trailing)
        }
    }

    @ViewBuilder
    private var mixButton: some View {
        if let w = model.autoMixWorking {
            HStack(spacing: 12) {
                ProgressView().tint(.black)
                Text(String(format: loc("Listening… %lld %%"), Int(w * 100)))
                    .font(.headline).foregroundStyle(.black).monospacedDigit()
                Spacer()
                Button { model.cancelAutoMix() } label: {
                    Image(systemName: "xmark").font(.system(size: 14, weight: .heavy)).foregroundStyle(.black)
                }
                .accessibilityLabel(loc("Cancel"))
            }
            .padding(.horizontal, 18)
            .frame(height: 52)
            .background(Theme.accent.opacity(0.7), in: Capsule())
        } else {
            Button { model.runAutoMix() } label: {
                Label(loc(model.project.autoMix == nil ? "Mix" : "Mix again"), systemImage: "wand.and.stars")
                    .font(.headline).foregroundStyle(.black)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity).frame(height: 52)
                    .background(Theme.accent, in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private func found(_ st: AutoMixState) -> some View {
        Text("What Auto Mix heard").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
        ForEach(st.sources) { src in row(src) }
        Text("Tap a category to fix what was heard wrong. Changed something in the edit? Mix again.")
            .font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
        Button(role: .destructive) { model.removeAutoMix() } label: {
            Text("Remove Auto Mix").font(.subheadline.weight(.semibold))
                .lineLimit(1).minimumScaleFactor(0.7)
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
                Text(src.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                if let l = src.category == .dialogue ? (src.speechLUFS ?? src.lufs) : src.lufs {
                    Text(String(format: loc("Was %lld LUFS"), Int(l.rounded())))
                        .font(.caption.monospacedDigit()).foregroundStyle(Theme.muted)
                } else {
                    Text("Silent").font(.caption).foregroundStyle(Theme.muted)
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
                    Image(systemName: src.category.icon).font(.system(size: 12, weight: .bold))
                    Text(loc(src.category.title)).font(.subheadline.weight(.bold)).lineLimit(1)
                }
                .foregroundStyle(.black)
                .padding(.horizontal, 12).frame(height: 32)
                .background(Theme.accent, in: Capsule())
            }
        }
    }
}
