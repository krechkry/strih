import SwiftUI
@testable import Bombocut

/// Auto Mix on the right: where the video goes (one click mixes for it), music under speech, and what was heard, so what
/// was heard wrong can be put right.
struct MixPart: View {
    let s: Session
    var body: some View {
        let m = s.p.autoMix
        Fold(tool: .mix, changed: m != nil, reset: { s.level(off: true) }, fixed: true) {
            if m == nil { small(L("Voices equally loud, music quieter under them. Best in the end, right before the export.", "Hlasy stejně nahlas, hudba se pod nimi ztiší. Nejlíp až nakonec, těsně před exportem.")) }
            if let m, !m.setsLoudness {
                // (a mix of a part leaves the loudness of the rest, so there is no target for the whole)
                small(L("Only the part you leveled. The rest of the video stayed as it was.", "Jen ve vyrovnaném úseku. Zbytek videa zůstal, jak byl."))
            } else if s.part == nil || m != nil {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible())], spacing: 6) {
                    ForEach(LoudnessTarget.allCases, id: \.self) { t in Target(t: t, on: m?.settings.target == t) { level { $0.target = t } } }
                }.disabled(s.leveling).opacity(s.leveling ? 0.5 : 1).padding(.vertical, 3)
            }
            if s.leveling { HStack(spacing: 6) { ProgressView().controlSize(.mini); small(L("Listening to the sound…", "Poslouchám zvuk…")) } }
            if let m {
                SwitchRow(title: L("Music down under speech", "Hudba pod řečí tišeji"), on: m.settings.duckMusic) { v in level { $0.duckMusic = v } }
                if m.settings.duckMusic { DuckDial(s: s, value: m.settings.duckDB) }
            }
            if m != nil || s.part != nil {
                Button { s.level() } label: { Text((m == nil ? L("Even out the sound", "Vyrovnat zvuk") : L("Even out again", "Vyrovnat znovu")) + (s.part.map { Scope.part($0).ending } ?? "")) }.buttonStyle(Plain()).disabled(s.leveling).padding(.top, 2)
            }
        }
        if let m, !m.sources.isEmpty {
            Fold(title: loc("What Auto Mix heard"), open: false) {
                ForEach(m.sources) { Heard(s: s, x: $0) }
                small(L("Heard something wrong? Pick what it is and it mixes again.", "Slyšel něco špatně? Vyber, co to je, a namíchá to znovu."))
            }.environment(\.shut, nil)
        }
    }
    private func small(_ t: String) -> some View { Text(t).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true) }
    private func level(_ change: (inout AutoMixSettings) -> Void) { var n = s.p.autoMix?.settings ?? .saved; change(&n); s.level(n) }

    /// Where the video goes, and how loud that one wants it.
    private struct Target: View {
        let t: LoudnessTarget, on: Bool, go: () -> Void
        @State private var over = false
        var body: some View {
            Button(action: go) {
                VStack(spacing: 1) {
                    Text(loc(t.title)).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(on ? Ink.pick : Ink.text).lineLimit(1)
                    Text(t.lufs.map { String(format: loc("%lld LUFS"), Int($0)) } ?? loc("Loudness stays")).font(.system(size: 11).monospacedDigit()).foregroundStyle(Ink.soft).lineLimit(1).minimumScaleFactor(0.8)
                }.frame(maxWidth: .infinity).frame(height: 42).background(RoundedRectangle(cornerRadius: 8).fill(over ? Ink.raised : Ink.control))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(on ? Ink.pick : Ink.line, lineWidth: on ? 1.5 : 1)).contentShape(Rectangle())
            }.buttonStyle(.plain).onHover { over = $0 }.accessibilityLabel(loc(t.title)).accessibilityAddTraits(on ? .isSelected : [])
        }
    }

    /// One sound: how loud it was and what it was taken for.
    private struct Heard: View {
        let s: Session, x: AutoMixSource
        /// (the mix numbers clips, here they have names)
        private var name: String { s.p.footage.first { $0.clip.id == x.id }.map { Files.name($0.clip.mediaFile) } ?? s.p.audio.first { $0.id == x.id }?.name ?? x.name }
        var body: some View {
            HStack(spacing: 8) {
                Image(systemName: x.isClip ? "film" : "waveform").font(.system(size: 11)).foregroundStyle(Ink.faint).frame(width: 16)
                VStack(alignment: .leading, spacing: 0) {
                    Text(name).font(.system(size: 12)).foregroundStyle(Ink.text).lineLimit(1).truncationMode(.middle)
                    Text((x.category == .dialogue ? x.speechLUFS ?? x.lufs : x.lufs).map { String(format: loc("Was %lld LUFS"), Int($0.rounded())) } ?? loc("Silent")).font(.system(size: 11).monospacedDigit()).foregroundStyle(Ink.faint)
                }
                Spacer(minLength: 4)
                Menu { ForEach(MixCategory.allCases, id: \.self) { c in Button { s.heard(x.id, as: c) } label: { Label(loc(c.title), systemImage: c == x.category ? "checkmark" : c.icon) } } } label: { Pull(text: loc(x.category.title)) }
                    .menuStyle(.button).buttonStyle(Plain()).fixedSize().disabled(s.leveling).accessibilityLabel(name + ", " + loc(x.category.title))
            }.frame(height: 34)
        }
    }
}

extension AutoMixSettings {
    /// What the last video was mixed for (the rest is always as usual), in the same place as on the iPhone.
    static var saved: AutoMixSettings {
        get {
            var out = AutoMixSettings()
            if let d = UserDefaults.standard.data(forKey: "autoMixSettings"), let s = try? JSONDecoder().decode(AutoMixSettings.self, from: d) { out.target = s.target }
            return out
        }
        set { if let d = try? JSONEncoder().encode(newValue) { UserDefaults.standard.set(d, forKey: "autoMixSettings") } }
    }
}

extension Session {
    /// The person says what a sound really is, and it is mixed again by it.
    func heard(_ id: UUID, as c: MixCategory) {
        guard !leveling, var m = p.autoMix, let k = m.sources.firstIndex(where: { $0.id == id }), m.sources[k].category != c else { return }
        m.sources[k].category = c
        var q = p
        q.autoMix = m
        leveling = true
        job { [q] in
            defer { leveling = false }
            do {
                let new = try await Mixing.again(q, m, spoken: doc.spoken)
                change(L("What the mix heard", "Co mix slyšel"), still: true) { try $0.apply(.mix(new)) }
            } catch { Desk.shared.say(inWords(error), bad: true) }
        }
    }
}
