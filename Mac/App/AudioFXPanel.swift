import AVFoundation
import SwiftUI
@testable import Bombocut

// Audio FX on the right, as on the iPhone (1.6): the effects as tiles, the sliders of the one clicked last above them. A
// click puts an effect on and plays it, another click takes it off. The mouse that waits over a tile lets it be heard first.

struct AudioFXPart: View {
    let s: Session
    /// What it is set on: clips, sounds and videos on higher tracks that are heard.
    let ids: Set<UUID>
    /// How many of the selected things have some, when not all do.
    var some: String?
    @AppStorage("macShelfAudioFX") private var shelf = LibraryShelf.all
    @AppStorage(LibraryShelf.Library.audioFX.favoritesKey) private var liked = ""
    /// The tile clicked last.
    @State private var front: AudioFXTile?
    /// The key of the song is being found, for Autotune.
    @State private var search: Task<Void, Never>?
    private var finding: Bool { search != nil }
    @State private var ordering = false
    @ObservedObject private var work = SpeechCleanup.shared

    private static let chips = [ShelfChip(id: LibraryShelf.favorites, name: loc("Favorites"), icon: "heart.fill"), ShelfChip(id: LibraryShelf.all, name: loc("All"))] + AudioFXTile.categories.map { ShelfChip(id: $0.id, name: loc($0.title)) }

    var body: some View {
        let now = s.soundFX(ids), chain = now.chain.known, tune = now.speech?.autotune, count = chain.count + (tune == nil ? 0 : 1)
        Fold(tool: .audioFX, remove: { s.dropSoundFX(ids) }, some: some) {
            settings(chain, tune)
            HStack(spacing: 6) {
                state
                Spacer(minLength: 0)
                if count > 1 {
                    Button { ordering = true } label: { Label(loc("Order"), systemImage: "square.3.layers.3d") }.buttonStyle(Plain()).help(L("In which order the sound goes through them", "V jakém pořadí jimi zvuk projde"))
                        .popover(isPresented: $ordering, arrowEdge: .leading) { FXOrder(s: s, ids: ids) }
                }
            }.frame(height: count > 0 ? 28 : 4)
            ShelfChips(all: Self.chips, pick: $shelf).padding(.horizontal, -12)
            let hearts = LibraryShelf.decode(liked), tiles = LibraryShelf.filter(AudioFXTile.library, shelf: shelf, favorites: hearts, id: \.id, categories: \.categories), top = shown(chain, tune)
            if tiles.isEmpty { small(L("Nothing yet. The heart on an effect puts it here.", "Zatím nic. Srdíčko na efektu ho sem dá.")) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 74), spacing: 6)], spacing: 6) {
                ForEach(tiles) { t in
                    FXTile(tile: t, number: number(t, chain, tune), front: t == top) { click(t, chain, tune) }
                        .modifier(Liked(on: hearts.contains(t.id), name: loc(t.title)) { Likes.flip(t.id, LibraryShelf.Library.audioFX.favoritesKey) })
                        .mouseOver { over in if over { FXPeek.shared.over(t, s, ids) } else { FXPeek.shared.out(t) } }
                }
            }
            if count > 0, s.isSilent(ids) { Label(loc("Its sound is off. Turn it up in Volume to hear the effects."), systemImage: "speaker.slash.fill").font(.small).foregroundStyle(Ink.warn).fixedSize(horizontal: false, vertical: true) }
            small(L("Best on a voice on its own. It is made once on your Mac, so the export sounds the same.", "Nejlíp na samotném hlase. Vyrobí se jednou na tvém Macu, takže export zní stejně."))
        }
        .onChange(of: ids) { front = nil; search?.cancel(); search = nil }
        .onDisappear { FXPeek.shared.out(nil); search?.cancel(); search = nil }
    }
    private func small(_ t: String) -> some View { Text(t).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true) }

    // MARK: Sliders

    /// The effect the sliders are of: the one clicked last while it is on, else the last one that is.
    private func shown(_ chain: [AudioFXItem], _ tune: AutotuneFX?) -> AudioFXTile? {
        switch front {
        case .autotune? where tune != nil || finding: .autotune
        case .fx(let k)? where chain.contains { $0.kind == k }: front
        default: chain.last?.kind.map { .fx($0) } ?? (tune != nil ? .autotune : nil)
        }
    }
    private func settings(_ chain: [AudioFXItem], _ tune: AutotuneFX?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            switch shown(chain, tune) {
            case .autotune?:
                if let at = tune {
                    FXSlide(title: loc("Autotune") + ", " + loc("Vocoder"), value: at.vocoder, zero: 0) { v in retune { $0.vocoder = v } }
                    FXSlide(title: loc("Robo"), value: at.robo, zero: 0) { v in retune { $0.robo = v } }
                    HStack {
                        Text(L("Key", "Tónina")).font(.system(size: 12.5)).foregroundStyle(Ink.soft)
                        Spacer()
                        Menu {
                            Button(auto(at)) { retune { $0.key = nil } }
                            Divider()
                            ForEach(MusicKey.all, id: \.self) { k in Button(k.title(czech: Tongue.czech)) { retune { $0.key = k } } }
                        } label: { Pull(text: at.key?.title(czech: Tongue.czech) ?? auto(at)) }.menuStyle(.button).buttonStyle(Plain()).fixedSize()
                    }.frame(height: 30)
                } else { HStack(spacing: 6) { ProgressView().controlSize(.mini); small(loc("Finding the key…")) } }
            case .fx(let k)?:
                if let f = chain.last(where: { $0.kind == k }) {
                    FXSlide(title: ([k.title] + [k.amountTitle].compactMap { $0 }).map { loc($0) }.joined(separator: ", "), value: f.a, zero: k.defaults.amount, mixed: differ(k, \.a), ends: k.amountEnds, text: k.amountText) { v in s.setSoundFX(ids, k) { $0.amount = v } }.id(k.rawValue + "a")
                    if let second = k.secondTitle {
                        FXSlide(title: loc(second), value: f.b, zero: k.defaults.second, mixed: differ(k, \.b), ends: k.secondEnds, text: { k.secondIsWord ? loc(k.secondText($0)) : k.secondText($0) }) { v in s.setSoundFX(ids, k) { $0.second = v } }.id(k.rawValue + "b")
                    }
                    if k == .orbit { small(loc("It circles around your head, so listen with headphones.")) }
                    if k == .brake { small(loc("The sound slows down to a stop at the very end.")) }
                }
            case nil: small(L("Click an effect: it goes on and plays right away, another click takes it off. Wait over one with the mouse and you hear it first.", "Klikni na efekt: zapne se a hned hraje, dalším klikem ho vypneš. Když na něm myší chvilku počkáš, uslyšíš ukázku."))
            }
        }
        .padding(10)
        // (as high with one slider as with two: the tiles don't move away from the mouse)
        .frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading).background(RoundedRectangle(cornerRadius: 8).fill(Ink.control.opacity(0.6)))
    }
    /// They don't all have the same value.
    private func differ(_ k: AudioFXKind, _ get: (AudioFXItem) -> Double) -> Bool {
        let some = s.everySoundFX(ids).compactMap { x in x.chain.first { $0.kind == k } }.map(get)
        return (some.max() ?? 0) - (some.min() ?? 0) > 0.004
    }
    private func auto(_ at: AutotuneFX) -> String { at.found.map { String(format: loc("Auto · %@"), $0.title(czech: Tongue.czech)) } ?? "Auto" }
    private func retune(_ body: @escaping (inout AutotuneFX) -> Void) {
        s.changeSoundFX(ids, loc("Autotune"), play: true) { f, _ in guard var at = f?.autotune else { return }; body(&at); f?.autotune = at }
    }

    /// How far the sound is.
    @ViewBuilder private var state: some View {
        let steps = s.soundSteps(ids), keys = steps.compactMap { SpeechCleanup.key($0) }, runs = keys.compactMap { work.progress[$0] }
        if !runs.isEmpty {
            let left = runs.reduce(0.0) { $0 + 1 - $1 }, done = 1 - left / Double(max(1, keys.count))
            HStack(spacing: 6) { ProgressView().controlSize(.mini); Text("\(Int(done * 100)) %").font(.small.monospacedDigit()).foregroundStyle(Ink.soft) }
        } else if keys.contains(where: work.failed.contains) { Label(loc("Could not make it"), systemImage: "exclamationmark.triangle.fill").font(.small).foregroundStyle(Ink.warn) }
        else if !steps.isEmpty, !steps.contains(where: { work.needsWork($0) }) { Label(loc("Ready"), systemImage: "checkmark.circle.fill").font(.small).foregroundStyle(Ink.pick) }
    }

    // MARK: Tiles

    /// Its place in the order, from 1. nil: it is off.
    private func number(_ t: AudioFXTile, _ chain: [AudioFXItem], _ tune: AutotuneFX?) -> Int? {
        switch t {
        case .autotune: tune != nil || finding ? 1 : nil
        case .fx(let k): chain.firstIndex { $0.kind == k }.map { $0 + 1 + (tune == nil ? 0 : 1) }
        }
    }
    private func click(_ t: AudioFXTile, _ chain: [AudioFXItem], _ tune: AutotuneFX?) {
        FXPeek.shared.out(nil)
        front = t
        switch t {
        case .fx(let k):
            let on = chain.contains { $0.kind == k }, new = AudioFXMemory.last(k)
            s.changeSoundFX(ids, loc(k.title), play: !on) { _, c in if on { c.removeAll { $0.kind == k } } else if !c.contains(where: { $0.kind == k }) { c.append(new) } }
        case .autotune:
            if tune != nil { return s.changeSoundFX(ids, loc("Autotune"), play: false) { f, _ in f?.autotune = nil } }
            if finding { search?.cancel(); search = nil; return }
            s.stage.pause()
            // (the key is found first, then the voice is made once with it)
            let here = ids, src = s.p.keySource(ids)
            search = Task {
                var k: MusicKey?
                if let x = src { k = x.music ? await KeyDetect.key(ofMusicFile: x.url, from: x.from, seconds: x.long) : await KeyDetect.key(ofVoiceFile: x.url, from: x.from, seconds: x.long) }
                // (another thing may be selected by now)
                guard !Task.isCancelled, here == s.soundingIDs else { return }
                search = nil
                let found = k
                s.changeSoundFX(here, loc("Autotune"), play: true) { f, _ in var x = f ?? SpeechFX(); if x.autotune == nil { var at = AutotuneFX(); at.found = found; x.autotune = at }; f = x }
            }
        }
    }
}

/// A slider of an effect. It says what it means there (0.35 s, a church) and the sound is made again when it is let go.
private struct FXSlide: View {
    let title: String, value: Double, zero: Double
    var mixed = false
    var ends: (String, String)?
    var text: (Double) -> String = { "\(Int(($0 * 100).rounded())) %" }
    let set: (Double) -> Void
    @State private var now: Double?
    var body: some View {
        let v = now ?? value
        VStack(alignment: .leading, spacing: 0) {
            HStack { Text(title).foregroundStyle(Ink.soft); Spacer(minLength: 6); Text(mixed && now == nil ? L("mixed", "různé") : text(v)).foregroundStyle(Ink.text).monospacedDigit() }.font(.system(size: 12)).lineLimit(1)
            Slide(value: Binding { v } set: { now = $0 }, range: 0...1, zero: zero) { if let n = now { set(n < 0.02 ? 0 : min(1, n)) }; now = nil }.accessibilityLabel(title)
            if let ends { HStack { Text(loc(ends.0)); Spacer(); Text(loc(ends.1)) }.font(.system(size: 10.5)).foregroundStyle(Ink.faint) }
        }
    }
}

/// An effect: its sign, its name and, while it is on, its number in the order.
private struct FXTile: View {
    let tile: AudioFXTile, number: Int?, front: Bool, go: () -> Void
    @State private var over = false
    var body: some View {
        let on = number != nil, plays = FXPeek.shared.on == tile.id
        Button(action: go) {
            VStack(spacing: 4) {
                Image(systemName: plays ? "speaker.wave.2.fill" : tile.icon).font(.system(size: 17, weight: .medium)).foregroundStyle(on ? Ink.pick : Ink.groupSound).frame(height: 24)
                Text(loc(tile.title)).font(.system(size: 11, weight: .medium)).foregroundStyle(on ? Ink.pick : Ink.text).lineLimit(1).minimumScaleFactor(0.75)
            }.padding(.horizontal, 4).frame(maxWidth: .infinity).frame(height: 54)
                .background(RoundedRectangle(cornerRadius: 8).fill(over || plays ? Ink.raised : Ink.control)).overlay(RoundedRectangle(cornerRadius: 8).stroke(on ? Ink.pick : Ink.line, lineWidth: front ? 2 : 1))
                .overlay(alignment: .topLeading) { if let number { Text("\(number)").font(.system(size: 10, weight: .bold).monospacedDigit()).foregroundStyle(Ink.onLime).frame(width: 16, height: 16).background(Circle().fill(Ink.lime)).padding(4) } }
                .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { over = $0 }.accessibilityLabel(loc(tile.title)).accessibilityValue(number.map { String(format: loc("Number %lld in the order"), $0) } ?? "").accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The order the sound goes through them, the first on top. Autotune is always the first, it needs the clean voice.
private struct FXOrder: View {
    let s: Session, ids: Set<UUID>
    var body: some View {
        let now = s.soundFX(ids), chain = now.chain.known, tune = now.speech?.autotune != nil
        VStack(alignment: .leading, spacing: 8) {
            Text(loc(tune ? "The sound goes through them from the top down. Drag to change the order. Autotune is always first, it needs the clean voice." : "The sound goes through them from the top down. Drag to change the order.")).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
            List {
                if tune { row(1, .autotune, up: nil, down: nil) { s.changeSoundFX(ids, loc("Autotune"), play: true) { f, _ in f?.autotune = nil } } }
                ForEach(Array(chain.enumerated()), id: \.element.name) { n, f in
                    if let k = f.kind { row(n + (tune ? 2 : 1), .fx(k), up: n > 0 ? { move(chain, n, n - 1) } : nil, down: n < chain.count - 1 ? { move(chain, n, n + 1) } : nil) { var l = chain; l.remove(at: n); keep(l) } }
                }.onMove { a, b in var l = chain; l.move(fromOffsets: a, toOffset: b); keep(l) }
            }.listStyle(.plain).scrollContentBackground(.hidden).environment(\.defaultMinListRowHeight, 30).frame(height: Double(chain.count + (tune ? 1 : 0)) * 32 + 12)
        }.padding(14).frame(width: 290)
    }
    private func move(_ c: [AudioFXItem], _ a: Int, _ b: Int) { var l = c; l.swapAt(a, b); keep(l) }
    private func keep(_ l: [AudioFXItem]) { s.changeSoundFX(ids, L("Order of the effects", "Pořadí efektů"), play: true) { _, c in c = c.reordered(l) } }
    private func row(_ n: Int, _ t: AudioFXTile, up: (() -> Void)?, down: (() -> Void)?, _ off: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Text("\(n)").font(.system(size: 10, weight: .bold).monospacedDigit()).foregroundStyle(Ink.onLime).frame(width: 17, height: 17).background(Circle().fill(Ink.lime))
            Image(systemName: t.icon).font(.system(size: 12)).foregroundStyle(Ink.groupSound).frame(width: 18)
            Text(loc(t.title)).font(.system(size: 12.5)).foregroundStyle(Ink.text).lineLimit(1)
            Spacer(minLength: 0)
            step("chevron.up", L("Earlier", "Dřív"), up)
            step("chevron.down", L("Later", "Později"), down)
            step("xmark", L("Take off", "Vypnout"), off)
        }.listRowInsets(EdgeInsets(top: 2, leading: 2, bottom: 2, trailing: 2)).listRowBackground(Color.clear).listRowSeparator(.hidden)
    }
    private func step(_ icon: String, _ name: String, _ go: (() -> Void)?) -> some View {
        Button { go?() } label: { Image(systemName: icon).font(.system(size: 10, weight: .semibold)).foregroundStyle(go == nil ? Ink.faint.opacity(0.4) : Ink.soft).frame(width: 18, height: 22).contentShape(Rectangle()) }.buttonStyle(.plain).disabled(go == nil).help(name).accessibilityLabel(name)
    }
}

// MARK: - What it does

/// A few seconds with the effect the mouse waits over, before anything is changed. Quiet while the video plays.
@MainActor @Observable
final class FXPeek {
    static let shared = FXPeek()
    private(set) var on: String?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var player: AVAudioPlayer?
    /// The piece of the sound that was read last.
    @ObservationIgnored private var piece: (key: String, l: [Float], r: [Float])?

    func over(_ t: AudioFXTile, _ s: Session, _ ids: Set<UUID>) {
        out(nil)
        // (Autotune needs the key of the song first, that isn't done under a passing mouse)
        guard case .fx(let k) = t, !s.stage.playing, !Voice.shared.busy, let x = s.heardPlace(ids) else { return }
        let now = s.soundFX(ids).chain
        guard !now.contains(where: { $0.kind == k }) else { return }
        task = Task {
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled, !s.stage.playing else { return }
            let key = "\(x.url.path)|\(x.from)"
            if piece?.key != key { let p = await SoundPeek.piece(x.url, from: x.from, to: x.to); piece = (key, p.l, p.r) }
            guard !Task.isCancelled, let p = piece, !p.l.isEmpty else { return }
            let chain = now + [AudioFXMemory.last(k)]
            let u = await Task.detached(priority: .userInitiated) { try? SoundPeek.made((p.l, p.r), chain) }.value
            defer { if let u { try? FileManager.default.removeItem(at: u) } }
            guard !Task.isCancelled, !s.stage.playing, let u, let a = try? AVAudioPlayer(contentsOf: u) else { return }
            a.volume = min(1, s.stage.volume * Float(min(1, x.volume)))
            a.play()
            (player, on) = (a, t.id)
            try? await Task.sleep(for: .seconds(a.duration))
            if player === a { (player, on) = (nil, nil) }
        }
    }
    /// The mouse left this tile (nil: whatever it is over).
    func out(_ t: AudioFXTile?) {
        guard t == nil || on == nil || on == t?.id else { return }
        task?.cancel()
        player?.stop()
        (task, player) = (nil, nil)
        if on != nil { on = nil }
    }
}

extension Session {
    /// The selected things that have a sound.
    var soundingIDs: Set<UUID> {
        // (a Stack sounds by its clips)
        if kind == .stack { return Set(stackedClips.filter { !$0.still }.map(\.id)) }
        // (in pieces: the older compiler of the build machine gives up on it as one)
        var ids = Set<UUID>()
        for x in p.footage where picked.contains(x.clip.id) && !x.clip.still && x.clip.gifLoop == nil { ids.insert(x.clip.id) }
        for a in p.audio where picked.contains(a.id) { ids.insert(a.id) }
        for o in p.overlays where picked.contains(o.id) && o.kind.isVideo && o.loop == nil {
            let still = o.clip?.clip.still ?? false
            if !still { ids.insert(o.id) }
        }
        return ids
    }
    /// The effects of the first of them that has some.
    func soundFX(_ ids: Set<UUID>) -> (speech: SpeechFX?, chain: [AudioFXItem]) {
        let all = everySoundFX(ids)
        return all.first { $0.speech?.autotune != nil || !$0.chain.isEmpty } ?? all.first ?? (nil, [])
    }
    func everySoundFX(_ ids: Set<UUID>) -> [(speech: SpeechFX?, chain: [AudioFXItem])] {
        p.looks(ids).map { ($0.speech, $0.audioFX ?? []) } + p.audio.filter { ids.contains($0.id) }.map { ($0.speech, $0.audioFX ?? []) }
    }
    func hasSoundFX(_ ids: Set<UUID>) -> Bool { let x = soundFX(ids); return x.speech?.autotune != nil || !x.chain.known.isEmpty }

    /// Changes the effects of all of them. `play`: it is heard as soon as it is made.
    func changeSoundFX(_ ids: Set<UUID>, _ what: String, play: Bool, _ body: @escaping (inout SpeechFX?, inout [AudioFXItem]) -> Void) {
        stage.pause()
        func both(_ f: SpeechFX?, _ c: [AudioFXItem]?) -> (SpeechFX?, [AudioFXItem]?) {
            var f = f, c = c ?? []
            body(&f, &c)
            return (f?.isActive == true ? f : nil, c.isEmpty ? nil : c)
        }
        let ok = change(what, still: true) { q in
            q.eachLook(ids) { ($0.speech, $0.audioFX) = both($0.speech, $0.audioFX) }
            for k in q.audio.indices where ids.contains(q.audio[k].id) { (q.audio[k].speech, q.audio[k].audioFX) = both(q.audio[k].speech, q.audio[k].audioFX) }
        }
        soundTask?.cancel()
        if ok, play { hearSoon(ids) }
    }
    /// A slider let go: the setting is kept for the next time too.
    /// Only what was moved changes, the other slider of each thing stays as it is.
    func setSoundFX(_ ids: Set<UUID>, _ k: AudioFXKind, _ body: @escaping (inout AudioFXItem) -> Void) {
        if var f = soundFX(ids).chain.first(where: { $0.kind == k }) { body(&f); AudioFXMemory.keep(f) }
        changeSoundFX(ids, loc(k.title), play: true) { _, c in if let i = c.firstIndex(where: { $0.kind == k }) { body(&c[i]) } }
    }
    func dropSoundFX(_ ids: Set<UUID>) {
        if hasSoundFX(ids) { changeSoundFX(ids, L("Remove", "Odebrat") + ": " + Tool.audioFX.name, play: false) { f, c in f?.autotune = nil; c.removeAll { $0.kind != nil } } }
        drop(.audioFX)
    }

    /// What has to be made for the sound of these.
    func soundSteps(_ ids: Set<UUID>) -> [SpeechSource] {
        let end = p.duration, a = p.clips.indices.filter { ids.contains(p.clips[$0].id) }.map { p.soundSource(clip: $0) }
        return (a + p.audio.filter { ids.contains($0.id) }.map { p.soundSource($0, end: end) } + p.overlays.filter { ids.contains($0.id) }.map { p.soundSource($0, end: end) }).compactMap { $0 }.flatMap(\.steps)
    }
    /// Where the first of them lies.
    private func soundSpan(_ ids: Set<UUID>) -> ClosedRange<Double>? {
        if kind == .stack, let k = pickedStacks.first, let t = p.stackTime(k) { return t.start...t.end }
        if let x = p.footage.first(where: { ids.contains($0.clip.id) }) { return x.start...(x.start + x.clip.duration) }
        if let a = p.audio.first(where: { ids.contains($0.id) }) { return a.start...max(a.start, min(a.end, p.duration)) }
        return p.overlays.first { ids.contains($0.id) }.map { $0.start...$0.end }
    }
    /// All of them are turned down or switched off.
    func isSilent(_ ids: Set<UUID>) -> Bool {
        let clips = p.footage.map(\.clip).filter { ids.contains($0.id) }, sounds = p.audio.filter { ids.contains($0.id) }
        return !(clips.isEmpty && sounds.isEmpty) && clips.allSatisfy { $0.volume <= 0.001 || $0.isOff } && sounds.allSatisfy { $0.volume <= 0.001 || $0.isOff }
    }

    /// Plays the thing with its new effect once that is made: a short one from its start, a long one from the playhead.
    private func hearSoon(_ ids: Set<UUID>) {
        let was = picked
        soundTask = Task {
            for _ in 0..<1200 {
                if Task.isCancelled || picked != was || stage.playing { return }
                if !soundSteps(ids).contains(where: { SpeechCleanup.shared.needsWork($0) }) { break }
                try? await Task.sleep(for: .milliseconds(50))
            }
            stage.refresh()
            await stage.settled()
            guard !Task.isCancelled, picked == was, !stage.playing, !Voice.shared.busy, let r = soundSpan(ids), r.upperBound - r.lowerBound > 0.05 else { return }
            let long = r.upperBound - r.lowerBound > 20, inside = stage.time > r.lowerBound && stage.time < r.upperBound - 0.5
            let from = long && inside ? stage.time : r.lowerBound
            stage.play(from: from, to: min(r.upperBound, from + 20))
        }
    }

    /// Where a piece of it is taken from to let an effect be heard: from the playhead when it is over it.
    func heardPlace(_ ids: Set<UUID>) -> (url: URL, from: Double, to: Double, volume: Double)? {
        if let x = p.footage.first(where: { ids.contains($0.clip.id) }) {
            let c = x.clip, t = stage.time - x.start, from = t > 0 && t < c.duration - 1 ? c.retime.source(atLocal: t) : c.inPoint
            return (SpeechCleanup.readyURL(c.speechSource) ?? Paths.mediaURL(c.mediaFile), from, c.outPoint, c.volume)
        }
        if let a = p.audio.first(where: { ids.contains($0.id) }) {
            let t = stage.time - a.start, from = a.inPoint + (t > 0 && t < a.duration - 1 ? t * a.speed : 0)
            return (SpeechCleanup.readyURL(a.speechSource) ?? Paths.mediaURL(a.file), from, a.inPoint + a.duration * a.speed, a.volume)
        }
        return nil
    }
}
