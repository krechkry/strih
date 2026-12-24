import SwiftUI
@testable import Bombocut

// Settings of a sound that are the same for a clip and for a sound on a track: a clean voice, speed, backwards.

/// Speech, as on the iPhone: noise out, the voice made new, and the voice out of a spatial recording.
struct SpeechRows: View {
    let s: Session
    let speech: SpeechFX?
    /// Of everything that is selected.
    var all: [SpeechFX?] = []
    /// Whose sound it is, for what is just being done with it.
    var clip: Clip?, sound: AudioItem?
    /// `live`: only shown, `true` in the end: kept as one step.
    let edit: (_ body: @escaping (inout SpeechFX?) -> Void) -> Void
    let keep: () -> Void
    @ObservedObject private var work = SpeechCleanup.shared
    @ObservedObject private var voice = VoiceRestoreModel.shared
    @State private var spatial = false

    private func set(_ body: @escaping (inout SpeechFX) -> Void) {
        edit { o in var f = o ?? SpeechFX(); body(&f); o = f.isActive ? f : nil }
    }
    /// Only where it is on already.
    private func turn(_ k: WritableKeyPath<SpeechFX, Double>, _ v: Double) { edit { o in if let f = o, f[keyPath: k] > 0.001 { o?[keyPath: k] = v } } }
    private func mixed(_ get: (SpeechFX) -> Double) -> Bool { let some = all.compactMap { $0 }.map(get).filter { $0 > 0.001 }; return (some.max() ?? 0) - (some.min() ?? 0) > 0.004 }
    var body: some View {
        let f = speech ?? SpeechFX()
        SwitchRow(title: loc("Remove noise"), on: f.denoise > 0.001, note: L("Wind, traffic, hum and echo go, the voice stays.", "Vítr, auta, hučení a ozvěna pryč, hlas zůstane.")) { v in set { $0.denoise = v ? 1 : 0 }; keep() }
        if f.denoise > 0.001 { Dial(title: L("Strength", "Síla"), value: f.denoise, range: 0.1...1, zero: 1, unit: "%", mixed: mixed(\.denoise), live: { v in turn(\.denoise, v) }, done: keep) }
        SwitchRow(title: loc("Enhance voice"), on: f.restore > 0.001, note: L("The voice is made new, as if it was recorded close to a good microphone.", "Hlas vznikne znovu, jako by byl nahraný zblízka na dobrý mikrofon.")) { v in set { $0.restore = v ? 1 : 0 }; keep() }
        if f.restore > 0.001 {
            if voice.isReady { Dial(title: L("Strength", "Síla"), value: f.restore, range: 0.1...1, zero: 1, unit: "%", mixed: mixed(\.restore), live: { v in turn(\.restore, v) }, done: keep) } else { download }
            small(loc("It rebuilds the voice, so it can sound a little different. Music and other sounds in the clip go too."))
        }
        if spatial || f.mix != nil {
            Named(name: L("Voice from a spatial recording", "Hlas z prostorové nahrávky")) {
                Choice(pick: Binding { f.mix } set: { v in set { $0.mix = v }; keep() }, all: [(nil, loc("Off"))] + SpatialMixStyle.allCases.map { ($0, loc($0.title)) }, wide: true)
            }
            if f.mix != nil { Dial(title: L("Strength", "Síla"), value: f.mixIntensity, range: 0...1, zero: SpeechFX().mixIntensity, unit: "%", live: { v in set { $0.mixIntensity = v } }, done: keep) }
        }
        state.onChange(of: voice.isReady) { _, ready in if ready { s.wantCopies() } }
            .task(id: clip?.mediaFile) { spatial = if let c = clip { await SpeechCleanup.hasSpatialAudio(Paths.mediaURL(c.mediaFile)) } else { false } }
    }
    private func small(_ t: String) -> some View { Text(t).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true) }

    /// How far the cleaned sound is.
    @ViewBuilder private var state: some View {
        let part = clip.flatMap { work.isWorking($0) } ?? sound.flatMap { work.isWorking($0) }, key = clip.flatMap { SpeechCleanup.key($0) } ?? sound.flatMap { SpeechCleanup.key($0) }
        if let part { HStack(spacing: 6) { ProgressView().controlSize(.mini); Text(L("Cleaning, \(Int(part * 100)) %", "Čistím, \(Int(part * 100)) %")).font(.small.monospacedDigit()).foregroundStyle(Ink.soft) } } else if let key, work.failed.contains(key) { Label(loc("Could not clean up"), systemImage: "exclamationmark.triangle.fill").font(.small).foregroundStyle(Ink.warn) } else { Color.clear.frame(height: 0) }
    }

    /// The model isn't on this Mac yet: how big it is, then how far it is.
    @ViewBuilder private var download: some View {
        switch voice.state {
        case .downloading(let p), .paused(let p):
            let paused = if case .paused = voice.state { true } else { false }
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(String(format: loc(paused ? "Paused at %lld %%" : voice.waitingForNetwork ? "Waiting for the network · %lld %%" : "Downloading %lld %%"), Int(p * 100))).font(.small.monospacedDigit()).foregroundStyle(Ink.soft)
                    Bar(part: p)
                }
                Button { paused ? voice.start() : voice.pause() } label: { Image(systemName: paused ? "play.fill" : "pause.fill") }.buttonStyle(Plain()).accessibilityLabel(loc(paused ? "Resume download" : "Pause download"))
            }
        case .preparing: HStack(spacing: 6) { ProgressView().controlSize(.mini); Text(loc("Preparing the model…")).font(.small).foregroundStyle(Ink.soft) }
        default:
            Button { voice.start() } label: { Label(String(format: loc("Download the model (%@)"), VoiceRestore.sizeLabel), systemImage: "arrow.down") }.buttonStyle(Main())
            if voice.state == .failed { Text(L("The download stopped. Try again, it goes on where it ended.", "Stahování se zastavilo. Zkus to znovu, bude pokračovat tam, kde skončilo.")).font(.small).foregroundStyle(Ink.warn).fixedSize(horizontal: false, vertical: true) }
        }
    }
}

/// How fast a sound plays, its pitch stays, and whether it plays backwards.
struct SoundSpeedPart: View {
    let s: Session, all: [AudioItem]
    static let some = [0.5, 0.75, 1, 1.25, 1.5, 2]
    var body: some View {
        let one = all[0], ids = Set(all.map(\.id)), mixed = all.contains { abs($0.speed - one.speed) > 0.004 }, turned = all.allSatisfy { $0.reverse != nil }
        Fold(tool: .speed, changed: all.contains { abs($0.speed - 1) > 0.001 || $0.reverse != nil }, reset: { s.soundSpeed(ids, 1) }) {
            Choice(pick: Binding { mixed ? -1 : one.speed } set: { s.soundSpeed(ids, $0) }, all: Self.some.map { ($0, Self.name($0)) }, wide: true)
            Dial(title: L("Exactly", "Přesně"), value: one.speed, range: 0.25...4, zero: 1, unit: "%", mixed: mixed, live: { v in s.preview(still: true) { $0.soundSpeed(ids, v) } }, done: { s.keepPreview(Tool.speed.name, still: true) })
            SwitchRow(title: L("Backwards", "Pozpátku"), on: turned) { _ in s.turnSounds(ids) }
        }
    }
    static func name(_ v: Double) -> String {
        let t = v == v.rounded() ? String(Int(v)) : String(v)
        return (Tongue.czech ? t.replacingOccurrences(of: ".", with: ",") : t) + "×"
    }
}

extension Session {
    func soundSpeed(_ ids: Set<UUID>, _ v: Double) { change(Tool.speed.name, still: true) { $0.soundSpeed(ids, v) } }

    /// The selected sounds play backwards, or forwards when all of them already do.
    func turnSounds(_ ids: Set<UUID>) {
        let some = p.audio.filter { ids.contains($0.id) }, on = some.filter { $0.reverse == nil }
        guard !on.isEmpty else {
            change(Tool.reverse.name, still: true) { q in for k in q.audio.indices where ids.contains(q.audio[k].id) { q.audio[k] = q.audio[k].forwards } }
            return
        }
        stage.pause()
        work(L("Turning the sound backwards", "Otáčím zvuk pozpátku")) { [self] w in
            var made: [String: (file: String, length: Double)] = [:]
            for (n, f) in Set(on.map(\.file)).sorted().enumerated() {
                w.part = Double(n) / Double(Set(on.map(\.file)).count)
                let r = try await AudioReverser.reverse(f)
                try Task.checkCancellation()
                made[f] = (r.0, r.1)
                Files.rename(r.0, Files.name(f) + L(", backwards", ", pozpátku"), made: true)
            }
            let turned = made
            change(Tool.reverse.name, still: true) { q in
                for k in q.audio.indices where ids.contains(q.audio[k].id) && q.audio[k].reverse == nil { if let t = turned[q.audio[k].file] { q.audio[k] = q.audio[k].turned(to: t.file, length: t.length) } }
            }
        }
    }
}
