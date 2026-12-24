import SwiftUI
@testable import Bombocut

// The right panel for music and sounds, and what the volume and a clean voice look like everywhere.

/// How loud, in decibels: 0 is as recorded, all the way down is silence. When each of the selected things is as loud as
/// another, the slider makes all of them louder or quieter by the same, so what was leveled stays leveled.
struct LoudDial: View {
    let all: [Double]
    /// What a volume becomes.
    let live: (@escaping (Double) -> Double) -> Void
    let done: () -> Void
    static let low = -36.0
    private static func dB(_ v: Double) -> Double { v < 0.016 ? low : max(low, 20 * log10(v)) }
    private static func loud(_ d: Double) -> Double { d <= low + 0.2 ? 0 : pow(10, min(12, d) / 20) }
    var body: some View {
        let d = all.map(Self.dB), name = L("Volume", "Hlasitost")
        if let a = d.min(), let b = d.max(), b - a > 0.4 {
            Dial(title: name, value: 0, range: -24...max(0.5, 12 - b), zero: 0, times: 1, unit: "dB", mixed: true,
                 written: { v in live { _ in Self.loud(max(Self.low, v)) } }, live: { v in live { was in was < 0.001 ? was : Self.loud(Self.dB(was) + v) } }, done: done)
            Text(L("Each stays as loud against the others as it is.", "Rozdíly mezi nimi zůstanou.")).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
        } else {
            Dial(title: name, value: d.first ?? 0, range: Self.low...12, zero: 0, times: 1, unit: "dB", live: { v in live { _ in Self.loud(v) } }, done: done)
        }
    }
}

/// Cleaning a voice: how much, and what it is just doing.
struct CleanRows: View {
    let speech: SpeechFX?
    let live: (Double) -> Void
    let done: () -> Void
    @ObservedObject private var work = SpeechCleanup.shared
    var body: some View {
        Dial(title: L("How much", "Jak moc"), value: speech?.denoise ?? 0, range: 0...1, zero: 0.85, unit: "%", live: live, done: done)
        Text(L("Takes away noise, wind and hum.", "Odstraní šum, vítr a hučení.")).font(.small).foregroundStyle(Ink.soft)
        if !work.progress.isEmpty { HStack(spacing: 6) { ProgressView().controlSize(.mini); Text(L("Cleaning…", "Čistím…")).font(.small).foregroundStyle(Ink.soft) } }
    }
}

// MARK: Music and sounds

struct SoundPart: View {
    let s: Session, all: [AudioItem]
    @ObservedObject private var beats = BeatCache.shared
    private var one: AudioItem { all[0] }
    private func each(_ q: inout Project, _ body: (inout AudioItem) -> Void) { let i = Set(all.map(\.id)); for k in q.audio.indices where i.contains(q.audio[k].id) { body(&q.audio[k]) } }
    private func live(_ body: @escaping (inout AudioItem) -> Void) { s.preview(still: true) { each(&$0, body) } }
    private func set(_ what: String, _ body: @escaping (inout AudioItem) -> Void) { s.change(what, still: true) { each(&$0, body) } }

    var body: some View {
        let end = s.p.duration
        Head(title: all.count > 1 ? Tongue.count(all.count, ("sound", "sounds"), ("zvuk", "zvuky", "zvuků")) : one.name, note: all.count > 1 ? L("What you change here changes on all of them.", "Co tady změníš, změní se u všech.") : one.duration.secs)
        Rows {
            Group {
                Fold(tool: .volume, changed: s.isOn(.volume)) {
                    LoudDial(all: all.map(\.volume), live: { to in live { $0.volume = to($0.volume) } }, done: { s.keepPreview(L("Volume", "Hlasitost"), still: true) })
                    if all.count == 1, let d = s.p.autoMix?.duck(for: one.id), !d.spans.isEmpty { Text(L("Goes down by \(Int(d.depthDB.rounded())) dB when someone talks.", "Když někdo mluví, sama se ztiší o \(Int(d.depthDB.rounded())) dB.")).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true) }
                    if all.count == 1, abs(one.end - end) > 0.05, one.start < end - 0.5, one.sourceDuration - one.inPoint >= (end - one.start) * one.speed - 0.05 || one.end > end {
                        Button(one.end > end ? L("End with the video", "Skončit s videem") : L("Play to the end of the video", "Hrát do konce videa")) {
                            set(L("Length of the sound", "Délka zvuku")) { $0.duration = min(end - $0.start, ($0.sourceDuration - $0.inPoint) / $0.speed); if $0.fadeOut == nil { $0.fadeOut = min(1.5, $0.duration / 4) } }
                        }.buttonStyle(Plain()).padding(.top, 2)
                    }
                }
                if s.has(.speech) {
                    Fold(tool: .speech, remove: { off(.speech) { $0.speech = nil } }, some: some { $0.speech != nil }) {
                        CleanRows(speech: having { $0.speech != nil }.speech, live: { v in live { $0.speech?.denoise = v } }, done: { s.keepPreview(L("Clean the voice", "Vyčistit hlas"), still: true) })
                    }
                }
                if s.has(.fades) {
                    let f = having { $0.fades.in + $0.fades.out > 0.001 }.fades
                    Fold(tool: .fades, remove: { off(.fades) { ($0.fadeIn, $0.fadeOut) = (nil, nil) } }, some: some { $0.fades.in + $0.fades.out > 0.001 }) {
                        Dial(title: L("Fade in", "Nástup"), value: f.in, range: 0...Fade.most, zero: 0, times: 1, unit: "s", digits: 1, mixed: mix { $0.fades.in }, live: { v in live { $0.fadeIn = v > 0.01 ? v : nil } }, done: { s.keepPreview(L("Fade in", "Nástup"), still: true) })
                        Dial(title: L("Fade out", "Doznění"), value: f.out, range: 0...Fade.most, zero: 0, times: 1, unit: "s", digits: 1, mixed: mix { $0.fades.out }, live: { v in live { $0.fadeOut = v > 0.01 ? v : nil } }, done: { s.keepPreview(L("Fade out", "Doznění"), still: true) })
                    }
                }
                if s.has(.beats) {
                    let b = having { $0.beatsOn == true }
                    Fold(tool: .beats, remove: { off(.beats) { $0.beatsOn = nil } }, some: some { $0.beatsOn == true }) { beat(b) }
                }
            }
        }
    }
    private func having(_ has: (AudioItem) -> Bool) -> AudioItem { all.first(where: has) ?? one }
    private func some(_ has: (AudioItem) -> Bool) -> String? { onSome(all.filter(has).count, of: all.count) }
    private func mix(_ get: (AudioItem) -> Double) -> Bool { all.contains { abs(get($0) - get(one)) > 0.04 } }
    private func off(_ t: Tool, _ body: @escaping (inout AudioItem) -> Void) { s.drop(t) { each(&$0, body) } }
    @ViewBuilder private func beat(_ a: AudioItem) -> some View {
        Text(L("Marks on the timeline that cuts snap to.", "Značky na timeline, střihy se na ně chytají.")).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
        if let b = beats.known(a.file) {
            if b.isEmpty { Text(L("I can't hear a steady beat in it.", "Pravidelný rytmus v tom neslyším.")).font(.small).foregroundStyle(Ink.soft) } else {
                PickRow(title: L("How often", "Jak hustě"), value: a.beatNote ?? 4, all: [(1, L("Every bar", "Každý takt")), (2, L("Every other beat", "Každá druhá doba")), (4, L("Every beat", "Každá doba"))]) { v in set(L("Beats", "Rytmus")) { $0.beatNote = v == 4 ? nil : v } }
            }
        } else { HStack(spacing: 6) { ProgressView().controlSize(.mini); Text(L("Listening for the beat…", "Hledám rytmus…")).font(.small).foregroundStyle(Ink.soft) }.task { _ = beats.beats(a.file) } }
    }
}
