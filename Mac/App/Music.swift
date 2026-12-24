import AVFoundation
import SwiftUI
@testable import Bombocut

/// Plays one sound of the panel, to hear it before it goes into the video.
@MainActor @Observable
final class Listen: NSObject, AVAudioPlayerDelegate {
    static let shared = Listen()
    private(set) var on: String?
    private(set) var part = 0.0
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var clock: Timer?

    func toggle(_ id: String, _ file: @escaping () async throws -> URL) {
        if on == id { return stop() }
        stop()
        Desk.shared.session?.stage.pause()
        on = id
        Task {
            do {
                let u = try await file()
                guard on == id else { return }
                let p = try AVAudioPlayer(contentsOf: u)
                p.delegate = self
                p.play()
                player = p
                clock = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { if let self, let p = self.player { self.part = p.currentTime / max(0.01, p.duration) } }
                }
            } catch { stop(); Desk.shared.say(inWords(error), bad: true) }
        }
    }
    func stop() {
        player?.stop()
        clock?.invalidate()
        (player, clock, on, part) = (nil, nil, nil, 0)
    }
    nonisolated func audioPlayerDidFinishPlaying(_ p: AVAudioPlayer, successfully ok: Bool) { Task { @MainActor in if self.player === p { self.stop() } } }
}

extension SoundLibrary {
    /// The file of an item, once it really came. A server in trouble sends an empty one and the library would keep it for good.
    func whole(_ item: LibraryItem) async throws -> URL {
        let u = try await file(item), size = (try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? Int) ?? 0
        if size > (item.bytes ?? 1000) / 2 { return u }
        try? FileManager.default.removeItem(at: u)
        throw EditError(L("\(item.displayTitle) can't be downloaded now. Try it in a while.", "\(item.displayTitle) teď nejde stáhnout. Zkus to za chvíli."))
    }
}

/// Free music and sounds that come with the app, the person's own files, and one button that levels it all.
struct MusicPanel: View {
    let s: Session
    @ObservedObject private var lib = SoundLibrary.shared
    @State private var tab = SoundLibrary.Tab.music
    @State private var category: String?
    @State private var search = ""
    @State private var asking = false

    /// The whole list. Its server sometimes answers with an empty file and goes on sending it over the same connection,
    /// so the next tries go over new ones (a second library over the same folder has its own).
    private func getList() async {
        guard !asking else { return }
        asking = true
        defer { asking = false }
        await lib.refresh()
        for wait in [0.4, 1.2, 3] where !lib.haveFullList {
            do { try await Task.sleep(for: .seconds(wait)) } catch { return }
            let again = SoundLibrary()
            await again.refresh()
            if again.haveFullList { lib.loadLocal() }
        }
    }

    var body: some View {
        let list = lib.list(tab, category: category, search: search)
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                Choice(pick: Binding { tab } set: { tab = $0; category = nil }, all: [(.music, L("Music", "Hudba")), (.sfx, L("Sounds", "Zvuky")), (.liked, L("Liked", "Oblíbené"))], wide: true)
                HStack(spacing: 6) {
                    HStack(spacing: 5) {
                        Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Ink.faint)
                        TextField("", text: $search, prompt: Text(L("Search", "Hledat")).foregroundStyle(Ink.soft)).textFieldStyle(.plain).font(.system(size: 12.5)).onExitCommand { App.delegate.window?.makeFirstResponder(nil) }
                        if !search.isEmpty { Button { search = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(Ink.faint) }.buttonStyle(.plain).accessibilityLabel(L("Clear", "Smazat hledání")) }
                    }.padding(.horizontal, 8).frame(height: 28).background(RoundedRectangle(cornerRadius: 7).fill(Ink.back)).overlay(RoundedRectangle(cornerRadius: 7).stroke(Ink.line))
                    Button { s.chooseSound() } label: { Label(L("My file", "Můj soubor"), systemImage: "plus") }.buttonStyle(Plain()).help(L("Music or a sound from this Mac", "Hudba nebo zvuk z tohohle Macu"))
                }
                if tab != .liked {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            chip(L("All", "Vše"), nil)
                            ForEach(lib.categories(tab), id: \.self) { c in chip(lib.categoryName(c), c) }
                        }
                    }
                }
            }.padding(.horizontal, 12).padding(.bottom, 8)
            if list.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Text(!search.isEmpty ? L("Nothing like that here.", "Nic takového tu není.") : L("Click the heart on a sound and it stays here.", "Klikni u zvuku na srdíčko a zůstane tady.")).font(.body13).foregroundStyle(Ink.soft).multilineTextAlignment(.center)
                    Spacer()
                }.padding(.horizontal, 40)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(lib.sections(list, category: category)) { g in
                            if let t = g.title { Text(t).font(.system(size: 12, weight: .medium)).foregroundStyle(Ink.faint).padding(.leading, 8).padding(.top, 10).padding(.bottom, 4) }
                            ForEach(g.items) { SoundRow(s: s, lib: lib, item: $0) }
                        }
                        if !lib.haveFullList, tab != .liked, search.isEmpty {
                            HStack(spacing: 8) {
                                if asking { ProgressView().controlSize(.mini) }
                                Text(asking ? L("Getting the rest…", "Načítám zbytek…") : L("The rest comes from the internet and I can't reach it now.", "Zbytek se bere z internetu a teď se k němu nedostanu.")).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                                if !asking { Button(L("Try again", "Zkusit znovu")) { Task { await getList() } }.buttonStyle(Plain()) }
                            }.padding(8).padding(.top, 4)
                        }
                        Text(L("Everything here is free to use, also in videos you earn from.", "Všechno tady můžeš použít zadarmo, i ve videích, na kterých vyděláváš."))
                            .font(.small).foregroundStyle(Ink.faint).padding(8).padding(.top, 8)
                    }.padding(.horizontal, 8).padding(.bottom, 10)
                }
            }
            if s.p.audio.contains(where: { !$0.isOff }) || s.p.footage.count > 1 { LevelBar(s: s) }
        }
        .task { await getList() }
        .onDisappear { Listen.shared.stop() }
    }

    private func chip(_ name: String, _ c: String?) -> some View {
        Button { category = c } label: {
            Text(name).font(.system(size: 12)).foregroundStyle(category == c ? Ink.text : Ink.soft).padding(.horizontal, 9).frame(height: 24)
                .background(Capsule().fill(category == c ? Ink.raised : Ink.control)).contentShape(Capsule())
        }.buttonStyle(.plain).accessibilityAddTraits(category == c ? .isSelected : [])
    }
}

private struct SoundRow: View {
    let s: Session
    @ObservedObject var lib: SoundLibrary
    let item: LibraryItem
    @State private var over = false
    var body: some View {
        let plays = Listen.shared.on == item.id
        HStack(spacing: 9) {
            Button { Listen.shared.toggle(item.id) { try await lib.whole(item) } } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 6).fill(plays ? Ink.lime : Ink.control)
                    Image(systemName: plays ? "stop.fill" : "play.fill").font(.system(size: 12)).foregroundStyle(plays ? Ink.onLime : Ink.soft)
                }.frame(width: 30, height: 30)
            }.buttonStyle(.plain).accessibilityLabel((plays ? L("Stop", "Zastavit") : L("Play", "Pustit")) + " " + item.displayTitle)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.displayTitle).font(.system(size: 12.5)).foregroundStyle(Ink.text).lineLimit(1)
                Text([item.duration < 10 ? item.duration.secs : item.duration.clock, item.isMusic ? item.bpm.map { "\(Int($0.rounded())) BPM" } : nil].compactMap { $0 }.joined(separator: ", ")).font(.system(size: 11).monospacedDigit()).foregroundStyle(Ink.faint)
            }
            Spacer(minLength: 0)
            if lib.downloading.contains(item.id) { ProgressView().controlSize(.mini) }
            if over || lib.isLiked(item) {
                Button { lib.toggleLike(item) } label: { Image(systemName: lib.isLiked(item) ? "heart.fill" : "heart").foregroundStyle(lib.isLiked(item) ? Ink.pick : Ink.soft) }.buttonStyle(.plain).accessibilityLabel(L("Like", "Oblíbit"))
            }
            Button { s.add(item) } label: { Image(systemName: "plus") }.buttonStyle(Plain(bare: !over)).help(item.isMusic ? L("Add to the video", "Do videa") : L("Add to the video at the playhead", "Do videa na playhead")).accessibilityLabel(L("Add", "Přidat") + " " + item.displayTitle)
        }
        .padding(.leading, 6).padding(.trailing, 4).frame(height: 40)
        .background(alignment: .leading) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 7).fill(over || plays ? Ink.control.opacity(0.6) : .clear)
                if plays { GeometryReader { g in Ink.raised.frame(width: g.size.width * Listen.shared.part) }.clipShape(RoundedRectangle(cornerRadius: 7)) }
            }
        }
        .contentShape(Rectangle()).onHover { over = $0 }
        .onTapGesture(count: 2) { s.add(item) }
        .onDrag { NSItemProvider(object: PanelDrag.text(.sound, item.id) as NSString) }
        .accessibilityElement(children: .contain).accessibilityLabel(item.displayTitle)
    }
}

/// Voices level, music quieter under them.
private struct LevelBar: View {
    let s: Session
    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) { Text(Tool.mix.name); if s.p.autoMix != nil { Circle().fill(Ink.pick).frame(width: 5, height: 5) } }.font(.system(size: 12.5, weight: .medium))
                if let r = s.part { Text(L("Only in the marked part, ", "Jen v označeném úseku, ") + r.long.length).font(.small).foregroundStyle(Ink.pick) }
                Text(s.p.autoMix == nil ? L("Voices equally loud, music quieter under them.", "Hlasy stejně nahlas, hudba se pod nimi ztiší.") : L("Music goes down when someone talks.", "Když někdo mluví, hudba se ztiší.")).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if s.leveling { ProgressView().controlSize(.small) } else {
                if s.p.autoMix != nil { Button { s.openWhole(.mix) } label: { Image(systemName: "slider.horizontal.3") }.buttonStyle(Plain(bare: true)).help(L("Settings of the mix, on the right", "Nastavení mixu, vpravo")).accessibilityLabel(L("Settings of the mix, on the right", "Nastavení mixu, vpravo")) }
                if s.p.autoMix != nil { Button(L("Off", "Vypnout")) { s.level(off: true) }.buttonStyle(Plain(bare: true)) }
                Button(s.p.autoMix == nil ? L("Even out", "Vyrovnat") : L("Again", "Znovu")) { s.level() }.buttonStyle(Plain())
            }
        }.padding(12).overlay(alignment: .top) { Rectangle().fill(Ink.line).frame(height: 1) }.lit([.mix])
    }
}

/// Something dragged from a panel onto the timeline.
enum PanelDrag: String, CaseIterable {
    case sound, look, cut, effect
    static let mark = "bombocut-add:"
    static func text(_ k: PanelDrag, _ id: String) -> String { mark + k.rawValue + ":" + id }
    static func read(_ t: String) -> (PanelDrag, String)? {
        guard t.hasPrefix(mark) else { return nil }
        let p = t.dropFirst(mark.count).split(separator: ":", maxSplits: 1).map(String.init)
        return p.count == 2 ? PanelDrag(rawValue: p[0]).map { ($0, p[1]) } : nil
    }
}

extension Session {
    func add(_ item: LibraryItem, at: Double? = nil, lane: Int? = nil) {
        Listen.shared.stop()
        job {
            do { try await addSound(try await SoundLibrary.shared.whole(item), name: item.displayTitle, music: item.isMusic, at: at, lane: lane) }
            catch { Desk.shared.say(inWords(error), bad: true) }
        }
    }

    func chooseSound() {
        let o = NSOpenPanel()
        o.allowedContentTypes = [.audio, .movie]
        o.prompt = L("Add", "Přidat")
        guard o.runModal() == .OK, let u = o.url else { return }
        job { do { try await addSound(u, name: u.deletingPathExtension().lastPathComponent, music: nil) } catch { Desk.shared.say(inWords(error), bad: true) } }
    }

    /// Music goes under the whole video or the marked part, a sound to the playhead. `music` nil: by its length. `at`: where the hand let
    /// go of it, then it is as long as it is.
    func addSound(_ u: URL, name: String, music: Bool?, at: Double? = nil, lane: Int? = nil) async throws {
        let file = try await Files.bring(u)
        Files.note(file, name: name)
        let asset = AVURLAsset(url: Paths.mediaURL(file))
        guard try await !asset.loadTracks(withMediaType: .audio).isEmpty else { throw EditError(L("There is no sound in it.", "Není v tom žádný zvuk.")) }
        let long = try await asset.load(.duration).seconds, known = music, music = music ?? (long > 20), end = p.duration
        let first = music && !p.audio.contains { !$0.isOff && $0.duration > 8 }
        let part = music && at == nil ? part : nil
        let t = stage.grid(at ?? part?.lowerBound ?? (first ? 0 : stage.time)), to = part?.upperBound ?? end
        var a = AudioItem(file: file, name: name, sourceDuration: long, start: t, duration: long)
        if music, at == nil, to > t + (part == nil ? 1 : 0.1), long > to - t {
            a.duration = to - t
            a.fadeOut = min(2, a.duration / 4)
        }
        // music under someone who talks starts quieter, "Level the sound" does the rest
        if music, p.footage.contains(where: { !$0.clip.isOff && !$0.clip.still && $0.clip.volume > 0.01 }) { a.volume = 0.35 }
        if known != nil { a.said = music ? .music : .sounds }
        let new = a
        if change(music ? L("Add music", "Přidat hudbu") : L("Add a sound", "Přidat zvuk"), { $0.bringSounds([new], lane: lane) }), !isAway {
            picked = [new.id]
            if part != nil { Desk.shared.say(L("The music plays in the marked part.", "Hudba hraje v označeném úseku.")) }
        }
    }

    /// Listens to everything, or to the marked part, and sets the volumes: voices level and on top, music down under them.
    /// `how`: other settings for the mix that is there, those hold for all it was made for. `whole`: a new mix of the whole
    /// video, whatever is marked.
    func level(_ how: AutoMixSettings? = nil, whole: Bool = false, off: Bool = false) {
        guard !leveling else { return }
        if off { return levelOff() }
        leveling = true
        let p = p, r = how == nil ? part : nil, spoken = doc.spoken
        job {
            defer { leveling = false }
            do {
                let m: AutoMixState = if let how, !whole, let old = p.autoMix { try await Mixing.again(p, old, how, spoken: spoken) }
                    else if let r { try await Mixing.measure(p, p.autoMix?.settings ?? AutoMixSettings(), background: Self.behind(p), spoken: spoken, in: r) }
                    else { try await Mixing.measure(p, how ?? p.autoMix?.settings ?? AutoMixSettings(), background: Self.behind(p), spoken: spoken) }
                guard change(r == nil ? L("Level the sound", "Vyrovnat zvuk") : L("Level the marked part", "Vyrovnat označený úsek"), still: true, { try $0.apply(.mix(m)) }) else { return }
                if r == nil {
                    // (a change of one setting shows by itself)
                    guard how == nil else { return }
                    let n = Tongue.count(m.sources.count, ("clip or sound", "clips and sounds"), ("klip nebo zvuk", "klipy a zvuky", "klipů a zvuků")), down = m.settings.duckMusic && m.ducks.contains { !$0.spans.isEmpty }, d = Int(m.settings.duckDB.rounded())
                    return Desk.shared.say(L("Leveled: \(n).", "Vyrovnáno: \(n).") + (down ? L(" The music goes down by \(d) dB under speech.", " Hudba jde pod řečí o \(d) dB níž.") : ""))
                }
                let n = Tongue.count(m.sources.count, ("clip or sound", "clips and sounds"), ("klip nebo zvuk", "klipy a zvuky", "klipů a zvuků"))
                Desk.shared.say(L("Leveled only in the marked part: \(n). A volume always belongs to the whole clip.", "Vyrovnáno jen v označeném úseku: \(n). Hlasitost platí vždycky pro celý klip."))
            } catch {
                let none = r == nil ? L("There is no sound to level yet.", "Zatím tu není zvuk, který by šel vyrovnat.") : L("There is no sound to level in the marked part.", "V označeném úseku není zvuk, který by šel vyrovnat.")
                Desk.shared.say(error is EditError ? none : inWords(error), bad: true)
            }
        }
    }

    /// The music stops going down: everywhere, or only in the marked part. Volumes stay as they are.
    private func levelOff() {
        guard let r = part, let old = p.autoMix, let m = p.mix(without: r) else {
            change(L("Leveling off", "Vypnout vyrovnání")) { $0.autoMix = nil }
            return
        }
        var q = p
        q.autoMix = m
        leveling = true
        job { [q] in
            defer { leveling = false }
            let d = await Self.ducks(q, doc.spoken)
            guard p.autoMix == old, change(L("Leveling off in the marked part", "Vypnout vyrovnání v označeném úseku"), { $0.autoMix = m; $0.autoMix?.ducks = d ?? [] }) else { return }
            Desk.shared.say(L("The music no longer goes down in the marked part. Elsewhere it does.", "V označeném úseku se hudba už neztišuje. Jinde ano."))
        }
    }

    /// Clips the person said are only background.
    static func behind(_ p: Project) -> Set<UUID> { Set((p.autoMix?.sources ?? []).filter { $0.isClip && $0.category == .effects && $0.guessed != .effects }.map(\.id)) }

    private static func ducks(_ p: Project, _ spoken: [Spoken]) async -> [AutoMixDuck]? {
        guard let old = p.autoMix, let m = try? await Mixing.again(p, old, spoken: spoken) else { return nil }
        return AutoMixPlan.ducks(m.sources, old.settings)
    }

    /// The project as it plays: when things moved since the sound was leveled, the music goes down where people talk now.
    /// The volumes stay as the person has them.
    func played(_ q: Project) -> Project {
        guard q.mixIsOld else { return q }
        let key = AutoMixAnalyzer.inputs(q).map { "\($0.id)\(($0.timelineStart * 100).rounded())\(($0.timelineEnd * 100).rounded())" }.joined()
        if let fresh, fresh.key == key { var r = q; r.autoMix?.ducks = fresh.ducks; return r }
        guard draft == nil else { return q }
        hearing?.cancel()
        hearing = Task {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, let d = await Self.ducks(q, doc.spoken), !Task.isCancelled else { return }
            fresh = (key, d)
            if draft == nil { stage.show(played(p)) }
        }
        return q
    }
    /// The same for a finished file.
    static func leveled(_ p: Project, spoken: [Spoken]) async -> Project {
        guard p.mixIsOld, let d = await ducks(p, spoken) else { return p }
        var q = p
        q.autoMix?.ducks = d
        return q
    }
}
