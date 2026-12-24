import SwiftUI
@testable import Bombocut

// MARK: Nothing selected: what belongs to the whole video

/// The background, the mix or the pauses of the whole video, once somebody opened them. The cross closes it again.
struct WholePart: View {
    let s: Session, tool: Tool
    var body: some View {
        let p = s.p
        if let r = s.part { MarkedHead(s: s, r: r) }
        Rows {
            Group {
                switch tool {
                case .mix: mix
                case .voice: VoicePart(s: s)
                case .tempo: TempoPart(s: s)
                case .silence: if !s.talking.isEmpty { QuietPart(s: s, clips: s.talking, part: s.part) }
                default:
                    Fold(tool: .back, changed: p.background != nil, reset: { s.change(Tool.back.name, still: true) { $0.background = nil } }, fixed: true) {
                        ColorRow(title: L("Color", "Barva"), color: p.background.map { RGBA(r: $0[0], g: $0[1], b: $0[2]) } ?? .black,
                                 live: { c in s.preview(still: true) { $0.background = c.near(.black) ? nil : [c.r, c.g, c.b] } }, done: { s.keepPreview(Tool.back.name, still: true) })
                        Text(s.part == nil ? L("Shows where no picture is.", "Je vidět tam, kde není obraz.") : L("For the whole video, also outside the marked part.", "Pro celé video, i mimo označený úsek.")).font(.small).foregroundStyle(Ink.soft)
                    }
                }
            }
        }.environment(\.shut) { s.opened = nil }
    }
    private var mix: some View {
        let m = s.p.autoMix
        return Fold(tool: .mix, changed: m != nil, reset: { s.level(off: true) }, fixed: true) {
            if let m {
                if !m.setsLoudness {
                    // (a mix of a part leaves the loudness of the rest, so there is no target for the whole)
                    Text(L("Only the part you leveled. The rest of the video stayed as it was.", "Jen ve vyrovnaném úseku. Zbytek videa zůstal, jak byl.")).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
                } else { PickRow(title: L("Made for", "Pro"), value: m.settings.target, all: [(.instagram, "Instagram, TikTok"), (.youtube, "YouTube"), (.podcast, "Podcast"), (.tv, "TV"), (.none, L("Only leveled", "Jen vyrovnat"))]) { v in level { $0.target = v } } }
                SwitchRow(title: L("Music down under speech", "Hudba pod řečí tišeji"), on: m.settings.duckMusic) { v in level { $0.duckMusic = v } }
                if m.settings.duckMusic { DuckDial(s: s, value: m.settings.duckDB) }
            } else { Text(L("Voices equally loud, music quieter under them.", "Hlasy stejně nahlas, hudba se pod nimi ztiší.")).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true) }
            if s.leveling { HStack(spacing: 6) { ProgressView().controlSize(.mini); Text(L("Listening to the sound…", "Poslouchám zvuk…")).font(.small).foregroundStyle(Ink.soft) } } else {
                Button { s.level() } label: { Text((m == nil ? L("Even out the sound", "Vyrovnat zvuk") : L("Even out again", "Vyrovnat znovu")) + (s.part.map { Scope.part($0).ending } ?? "")) }.buttonStyle(Plain())
            }
        }
    }
    private func level(_ change: (inout AutoMixSettings) -> Void) { var n = s.p.autoMix?.settings ?? AutoMixSettings(); change(&n); s.level(n) }
}
struct DuckDial: View {
    let s: Session, value: Double
    @State private var now: Double?
    var body: some View {
        Dial(title: L("How much", "O kolik"), value: now ?? value, range: 3...20, zero: 10, times: 1, unit: "dB", live: { now = $0 }) { if let n = now { var m = s.p.autoMix?.settings ?? AutoMixSettings(); m.duckDB = n; s.level(m) }; now = nil }
    }
}
