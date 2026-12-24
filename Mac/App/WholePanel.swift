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
                case .mix: MixPart(s: s)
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
}
struct DuckDial: View {
    let s: Session, value: Double
    @State private var now: Double?
    var body: some View {
        Dial(title: L("How much", "O kolik"), value: now ?? value, range: 3...20, zero: 10, times: 1, unit: "dB", live: { now = $0 }) { if let n = now { var m = s.p.autoMix?.settings ?? AutoMixSettings(); m.duckDB = n; s.level(m) }; now = nil }
    }
}
