import AppKit
import SwiftUI
@testable import Bombocut

// A podcast filmed by more cameras and microphones: they are laid on each other by what they heard, every camera has its
// track, and the person says which one is seen.

/// Cameras and microphones being laid on each other, in the background. What comes out is one step back.
@MainActor @Observable
final class RigJob {
    enum State: Equatable { case none, runs(String, Double?), failed(String) }
    private(set) var state = State.none
    @ObservationIgnored private var task: Task<Void, Never>?
    var runs: Bool { if case .runs = state { true } else { false } }

    func cancel() { task?.cancel(); task = nil; state = .none }

    /// `adding`: these come to a podcast that is on the timeline already. nil: everything in the project, from nothing.
    func begin(_ s: Session, adding: [Shot]? = nil) {
        guard !runs else { return }
        let some = (adding ?? s.shots).filter { $0.kind != .photo }
        guard !some.isEmpty else { return }
        var base: [Rig.Part] = []
        if adding != nil {
            guard let b = s.p.rigBase({ Files.name($0) }) else {
                state = .failed(L("This works while only one camera is on the timeline.", "Tohle jde, dokud je na timeline jen jedna kamera."))
                return
            }
            base = b
        }
        let files = some.map { RigAlign.File(file: $0.file, name: $0.name, isSound: $0.kind == .sound, length: $0.length, aspect: $0.aspect, taken: $0.taken) }
        let made = Dictionary(some.map { ($0.file, $0.whole) }, uniquingKeysWith: { a, _ in a })
        let hear = L("Listening to what every camera and microphone hears…", "Poslouchám, co slyší každá kamera a každý mikrofon…"), lay = L("Lining them up by the sound…", "Srovnávám je podle zvuku…")
        state = .runs(hear, 0)
        s.stage.pause()
        task = Task { [weak s] in
            do {
                let parts = try await RigAlign.align(files, known: base, url: { Paths.mediaURL($0) }) { step in
                    Task { @MainActor [weak self] in
                        guard let self, runs else { return }
                        switch step {
                        case .listening(let f): state = .runs(hear, f * 0.7)
                        case .laying(let k, let n): state = .runs(lay, 0.7 + 0.3 * Double(k) / Double(max(1, n)))
                        }
                    }
                }
                guard let s, !Task.isCancelled else { return }
                (state, task) = (.none, nil)
                s.laid(parts, base: base, made: made, fresh: adding == nil)
            } catch { if !Task.isCancelled { (state, task) = (.failed(inWords(error)), nil) } }
        }
    }
}

extension Shot {
    /// All of it, whatever was marked: a podcast is cut later.
    var whole: Clip {
        var s = self
        (s.from, s.to) = (nil, nil)
        return s.made()
    }
}

extension Session {
    /// Footage of a podcast that isn't on the timeline yet.
    var waitsForCameras: Bool { p.isPodcast && p.rig?.parts.isEmpty != false && p.clips.allSatisfy(\.isGap) && shots.filter { $0.kind != .photo }.count > 1 }

    fileprivate func laid(_ parts: [Rig.Part], base: [Rig.Part], made: [String: Clip], fresh: Bool) {
        let ok = change(fresh ? L("Line up cameras and sound", "Srovnat kamery a zvuk") : L("Add to the podcast", "Přidat do podcastu"), at: fresh ? 0 : nil, settled: true) { q in
            guard !fresh else {
                guard q.clips.allSatisfy(\.isGap) else { throw EditError(L("There is something on the timeline already.", "Na timeline už něco je.")) }
                q.layRig(parts, made: made)
                // (nothing was found between them: at least the longest camera is there)
                guard !q.clips.isEmpty else { throw EditError(L("There is no camera in it.", "Není mezi tím žádná kamera.")) }
                return
            }
            if q.rig?.parts.isEmpty != false { q.rig?.parts = base }
            q.joinRig(parts, made: made)
        }
        guard ok else { return }
        let new = parts.filter { x in !base.contains { $0.file == x.file } }, lost = new.filter { $0.at == nil }
        if lost.isEmpty {
            let what = Tongue.count(new.count, ("recording", "recordings"), ("nahrávka", "nahrávky", "nahrávek"))
            Desk.shared.say(L("Lined up by the sound: \(what).", "Srovnáno podle zvuku: \(what)."))
        }
        Preparing.take(Preparing.worth(shots, p))
        if fresh || captions == nil { words.begin(self) }
    }

    /// Footage in the project that isn't in the podcast and nobody said it shouldn't be.
    var moreForPodcast: [Shot] {
        guard p.isPodcast, !waitsForCameras else { return [] }
        let used = Set(p.rig?.parts.map(\.file) ?? []).union(p.mediaFiles)
        return shots.filter { $0.kind != .photo && !used.contains($0.file) }
    }
    /// The person doesn't want this recording in the podcast. It stays in the footage.
    func leaveOut(_ part: Rig.Part) {
        change(L("Leave a recording out", "Nepoužít nahrávku"), settled: true) { q in
            if let k = q.rig?.parts.firstIndex(where: { $0.file == part.file }) { q.rig?.parts[k].how = Rig.Part.aside }
        }
    }

    func addCameras() {
        let o = NSOpenPanel()
        o.allowsMultipleSelection = true
        o.canChooseDirectories = true
        o.allowedContentTypes = [.movie, .video, .audio, .folder]
        o.prompt = L("Add", "Přidat")
        o.message = L("Another camera of the same talk, or its sound from a microphone", "Další kamera ze stejného povídání, nebo jeho zvuk z mikrofonu")
        guard o.runModal() == .OK else { return }
        let files = Bringing.files(o.urls).filter { Bringing.kind($0) != .photo }
        guard !files.isEmpty else { return }
        Task {
            let new = await Desk.shared.bring(files).filter { x in p.rig?.parts.contains { $0.file == x.file } != true }
            guard !new.isEmpty else { return }
            add(new)
            cameras.begin(self, adding: new)
        }
    }

    // MARK: By hand

    func tryOut(_ part: Rig.Part) {
        let made = shots.first { $0.file == part.file }?.whole, t = stage.grid(stage.time)
        stage.pause()
        if change(L("Line up by hand", "Srovnat ručně"), settled: true, { $0.tryOut(part.file, at: t, made: made) }) { picked = [.made(from: part.file, "by hand")] }
    }
    func dropTryOut(_ part: Rig.Part) {
        let id = UUID.made(from: part.file, "by hand")
        change(L("Line up by hand", "Srovnat ručně"), settled: true) { q in q.overlays.removeAll { $0.id == id }; q.audio.removeAll { $0.id == id } }
    }
    /// The person says it lies right. The last frames are found by the sound, when it can be heard at all.
    func settle(_ part: Rig.Part) {
        guard let at = p.triedOut(part.file), let g = p.rig?.parts.filter({ $0.at != nil }).max(by: { ($0.heard ? 1 : 0, $0.length) < ($1.heard ? 1 : 0, $1.length) }) else { return }
        let made = shots.first { $0.file == part.file }?.whole
        Task {
            let near = await RigAlign.nudge(part, at: at, to: g) { Paths.mediaURL($0) }
            change(L("Line up by hand", "Srovnat ručně"), settled: true) { $0.settle(part.file, at: near?.at ?? at, rate: near?.rate ?? 1, rests: near?.rests, made: made) }
        }
    }

    // MARK: Which camera is seen

    /// This camera from the playhead to the next change.
    func look(_ camera: Int) {
        guard p.isRigged, let rig = p.rig, rig.cameras.contains(camera) else { return }
        let t = stage.grid(stage.time), shots = p.rigShots
        guard let k = shots.firstIndex(where: { t > $0.from - 0.001 && t < $0.to - 0.001 }) ?? shots.indices.last, shots[k].camera != camera else { return }
        // right after a change it is the change that was meant
        let from = t - shots[k].from < 0.25 ? shots[k].from : t, to = shots[k].to
        change(L("Camera \(camera)", "Kamera \(camera)"), settled: true) { $0.show(camera: camera, from...to) }
    }

    /// The sound of this recording is heard, or not.
    func hear(_ file: String, _ on: Bool) {
        change(on ? L("Hear this sound", "Zapnout zvuk") : L("Mute this sound", "Ztlumit zvuk"), settled: true) { $0.hear(file, on) }
    }

    /// Pieces of cameras are never just switched off: another camera is seen there instead. false: these are other things.
    func switchCameras(_ ids: Set<UUID>) -> Bool {
        guard p.isRigged, !ids.isEmpty else { return false }
        let some = ids.compactMap { id in p.rigCamera(id).flatMap { n in n > 1 ? p.overlays.first { $0.id == id }.map { (n: n, from: $0.start, to: $0.end, off: $0.isOff) } : nil } }
        guard some.count == ids.count else { return false }
        let off = some.contains { !$0.off }
        change(off ? L("Camera 1", "Kamera 1") : L("Camera \(some[0].n)", "Kamera \(some[0].n)"), settled: true) { q in
            for x in some where x.off != off { q.show(camera: off ? 1 : x.n, x.from...x.to) }
        }
        return true
    }

    /// Delete in a podcast, by what it is a piece of. What is left over is nothing of the podcast.
    func removeFromPodcast(_ ids: Set<UUID>) -> Set<UUID> {
        let d = p.rigDelete(ids), long = p.duration
        if !d.talk.isEmpty {
            if rigLocked() { return [] }
            let all = p.clips.filter { !$0.isGap }.reduce(0) { $0 + $1.duration }, gone = d.talk.reduce(0) { $0 + $1.upperBound - $1.lowerBound }
            guard gone < all - 0.5 else {
                Desk.shared.say(L("This is the whole episode. Split it with the B key at the start and at the end of what should go, then delete only that piece.",
                                  "Tohle je celý díl. Rozděl ho klávesou B na začátku a na konci toho, co má pryč, a smaž jen ten kus."), bad: true)
                return []
            }
            guard change(L("Delete", "Smazat"), at: min(d.talk.map(\.lowerBound).min()!, stage.time), settled: true, { $0.cutThrough(d.talk) }) else { return [] }
            let s = (long - p.duration).secs
            Desk.shared.say(L("\(s) out of all cameras and microphones.", "Vystřiženo ze všech kamer i mikrofonů: \(s)."))
        } else if !d.pictures.isEmpty || !d.sounds.isEmpty {
            change(L("Delete", "Smazat"), settled: true) { q in
                q.show(d.pictures.map { Project.RigShot(from: $0.from, to: $0.to, camera: 1) })
                q.takeOut(d.sounds, close: false)
                q.quietRig()
            }
            if d.pictures.isEmpty {
                Desk.shared.say(L("Only this microphone is silent there, the talk goes on.", "Ztichl tu jen tenhle mikrofon, povídání běží dál."))
            } else { Desk.shared.say(L("Another camera is seen there now. To take out the talk too, delete it in the text or on the track Camera 1.", "Je tu teď vidět jiná kamera. Když má zmizet i řeč, smaž ji v textu nebo na stopě Kamera 1.")) }
        } else if d.hidden > 0 {
            Desk.shared.say(L("This camera isn't seen here, so there is nothing to delete. To take out the talk, delete it in the text or on the track Camera 1.", "Tahle kamera tu není vidět, není co smazat. Řeč smažeš v textu nebo na stopě Kamera 1."))
        }
        picked = d.rest
        return d.rest
    }

    /// A track of the podcast that is locked would stay where it is while the others move.
    func rigLocked() -> Bool {
        guard p.isRigged, let t = p.tracks, !t.locked.isEmpty else { return false }
        let names = p.sorts().names, some = t.locked.map { names[$0] ?? $0 }.joined(separator: ", ")
        Desk.shared.say(L("\(some) is locked. A cut goes through all cameras and microphones, so unlock it first.",
                          "Zamčená stopa: \(some). Střih jde přes všechny kamery i mikrofony, tak ji nejdřív odemkni."), bad: true)
        return true
    }
}

// MARK: By who speaks

/// The cameras of a podcast changed by who speaks: first it finds out who speaks when and who is on which camera, then
/// it switches. What it isn't sure about the person picks.
@MainActor @Observable
final class SwitchJob {
    enum State: Equatable { case none, runs(String, Double?), model, failed(String) }
    private(set) var state = State.none
    private(set) var talk: RigTalk?
    /// Cameras the app doesn't know who is on.
    private(set) var unsure: Set<Int> = []
    var pace = Switching.Pace.normal
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var known: [Rig.Part] = []
    var runs: Bool { if case .runs = state { true } else { false } }

    func cancel() { task?.cancel(); task = nil; state = .none }

    /// What it depends on: the same recordings at the same places.
    private static func base(_ r: Rig) -> [Rig.Part] { r.parts.map { p in var p = p; (p.voice, p.wide, p.rests) = (nil, false, nil); return p } }
    func isKnown(_ r: Rig) -> Bool { talk != nil && known == Self.base(r) }

    /// `apply`: switches at once when everything is clear.
    func begin(_ s: Session, apply: Bool = true) {
        guard !runs, let rig = s.p.rig, rig.cameras.count > 1 else { return }
        if isKnown(rig), let talk { if apply { s.switchBy(talk, pace) }; return }
        let who = L("Finding out who speaks when…", "Zjišťuju, kdo kdy mluví…"), eyes = L("Looking who is on which camera…", "Dívám se, kdo je na které kameře…")
        state = .runs(who, 0)
        task = Task { [weak s] in
            do {
                var t = try await RigTalk.byMics(rig, url: { Paths.mediaURL($0) }) { f in Task { @MainActor [weak self] in if let self, runs { state = .runs(who, f * 0.5) } } }
                if t == nil {
                    // (it may be listening to it right now)
                    let files = rig.parts.filter { $0.heard && $0.at != nil }.map { Spoken(name: $0.name, media: $0.file, words: []) }
                    if Footage.tells() {
                        state = .runs(who, nil)
                        Ready.shared.want(files, first: true, words: true)
                        _ = await Ready.shared.wait(files, 3600, words: true)
                    }
                    t = try RigTalk.byVoices(rig, czech: Tongue.czech)
                }
                guard let t, let s, !Task.isCancelled else { return }
                // what the person said about a camera stays
                let told = rig.parts.contains { !$0.isMic && ($0.wide || $0.voice.map { v in t.voices.contains { $0.id == v } } == true) }
                var guess = RigEyes.Guess()
                if !told {
                    state = .runs(eyes, 0.5)
                    guess = await RigEyes.find(rig, t) { [weak self] f in if let self, runs { state = .runs(eyes, 0.5 + 0.5 * f) } }
                    guard !Task.isCancelled else { return }
                }
                (talk, known, unsure, state, task) = (t, Self.base(rig), guess.unsure, .none, nil)
                if apply, guess.unsure.isEmpty { s.switchBy(t, pace, guess: told ? nil : guess) } else if !told { s.place(guess) }
            } catch RigTalk.Need.model { (state, task) = (.model, nil) } catch RigTalk.Need.words, RigTalk.Need.sound {
                (state, task) = (.failed(L("I can't hear who speaks in it. You can change the cameras yourself.", "Neslyším, kdo v tom mluví. Kamery můžeš přepínat ručně.")), nil)
            } catch { if !Task.isCancelled { (state, task) = (.failed(inWords(error)), nil) } }
        }
    }
    /// The person said who is on this camera.
    func settled(_ camera: Int) { unsure.remove(camera) }
}

extension Session {
    fileprivate func place(_ g: RigEyes.Guess) {
        guard !g.who.isEmpty || !g.wide.isEmpty else { return }
        change(L("Who is on which camera", "Kdo je na které kameře"), settled: true) { q in
            for c in q.rig?.cameras ?? [] { q.rig?.put(g.who[c], wide: g.wide.contains(c), on: c) }
        }
    }
    /// The person says who is on a camera: a voice, everybody, or nobody in particular (then it isn't used).
    func put(_ voice: String?, wide: Bool, on camera: Int) {
        change(L("Who is on camera \(camera)", "Kdo je na kameře \(camera)"), settled: true) { $0.rig?.put(voice, wide: wide, on: camera) }
        switching.settled(camera)
    }
    fileprivate func switchBy(_ t: RigTalk, _ pace: Switching.Pace, guess: RigEyes.Guess? = nil) {
        guard !rigLocked() else { return }
        let ok = change(L("Change cameras by who speaks", "Přepnout podle toho, kdo mluví"), settled: true) { q in
            if let g = guess { for c in q.rig?.cameras ?? [] { q.rig?.put(g.who[c], wide: g.wide.contains(c), on: c) } }
            guard q.rig?.canSwitch(t.voices.map(\.id)) == true else { throw EditError(L("Say who is on which camera first.", "Nejdřív vyber, kdo je na které kameře.")) }
            guard q.switchCameras(t.said, pace: pace) else { throw EditError(L("There is nobody to switch to.", "Není mezi kým přepínat.")) }
        }
        guard ok else { return }
        let n = p.rigShots.count - 1
        Desk.shared.say(n > 0 ? L("Cameras change \(n)×. Any of them can be moved or changed by hand.", "Kamery se střídají \(n)×. Každý střih můžeš posunout nebo změnit ručně.") : L("One camera fits all of it.", "Celé to sedí na jednu kameru."))
    }
}

// MARK: The steps

/// What was filmed and recorded, and how it lies on each other.
struct CamerasStep: View {
    let s: Session, n: Int
    var body: some View {
        let job = s.cameras, parts = (s.p.rig?.parts ?? []).filter { $0.how != Rig.Part.aside }, more = s.moreForPodcast, lost = parts.filter { $0.at == nil }, waits = s.waitsForCameras
        GuideStep(n: n, title: L("Cameras and sound", "Kamery a zvuk"), done: !job.runs && !waits && lost.isEmpty, note: note(parts, lost, waits)) {
            switch job.state {
            case .runs(let what, let part):
                Text(what).font(.body13).foregroundStyle(Ink.text).fixedSize(horizontal: false, vertical: true)
                Bar(part: part)
                Button(L("Stop", "Zastavit")) { job.cancel() }.buttonStyle(Plain())
            case .failed(let why): Text(why).font(.body13).foregroundStyle(Ink.warn).fixedSize(horizontal: false, vertical: true)
            case .none: EmptyView()
            }
            if !job.runs {
                if waits { Button(L("Line up by the sound", "Srovnat podle zvuku")) { job.begin(s) }.buttonStyle(Main()) }
                if !parts.isEmpty {
                    VStack(alignment: .leading, spacing: 2) { ForEach(parts.filter { $0.at != nil }, id: \.file) { PartRow(s: s, x: $0) } }
                    ForEach(lost, id: \.file) { LostRow(s: s, x: $0) }
                }
                if !more.isEmpty {
                    Button(more.count == 1 ? L("Line up \(more[0].name) too", "Srovnat taky: \(more[0].name)") : L("Line up \(more.count) more from the footage", "Srovnat další ze záběrů (\(more.count))")) { job.begin(s, adding: more) }.buttonStyle(Plain())
                }
                if !waits { Button(L("Add a camera or sound…", "Přidat kameru nebo zvuk…")) { s.addCameras() }.buttonStyle(Plain()) }
            }
        }
    }
    private func note(_ parts: [Rig.Part], _ lost: [Rig.Part], _ waits: Bool) -> String? {
        if s.cameras.runs { return nil }
        if waits { return L("I find by the sound when each of them was filmed and put them over each other.", "Podle zvuku najdu, kdy co běželo, a dám to na timeline nad sebe.") }
        if parts.isEmpty { return L("One camera. If you have another one or sound from a microphone, I line them up by what they heard.", "Jedna kamera. Jestli máš další, nebo zvuk z mikrofonu, srovnám je podle toho, co slyšely.") }
        if parts.count == lost.count + 1 { return L("I found no sound they have in common.", "Nenašel jsem v nich žádný společný zvuk.") }
        return L("They play at the same time, each on its own track. A cut goes through all of them.", "Hrají ve stejnou chvíli, každá na své stopě. Střih jde přes všechny najednou.")
    }
}

private struct PartRow: View {
    let s: Session, x: Rig.Part
    @State private var over = false
    var body: some View {
        HStack(spacing: 9) {
            Badge(x: x)
            VStack(alignment: .leading, spacing: 1) {
                Text(x.name).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Ink.text).lineLimit(1).truncationMode(.middle)
                Text(how).font(.system(size: 11.5)).foregroundStyle(x.torn ? Ink.warn : Ink.soft).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button { s.hear(x.file, !x.heard) } label: { Image(systemName: x.heard ? "speaker.wave.2.fill" : "speaker.slash").font(.system(size: 12)).foregroundStyle(x.heard ? Ink.pick : Ink.faint).frame(width: 26, height: 24) }
                .buttonStyle(Plain(bare: true)).help(x.heard ? L("It is heard. Click to mute it", "Je slyšet. Kliknutím ztlumíš") : L("Muted. Click to hear it", "Je ztlumená. Kliknutím zapneš"))
                .accessibilityLabel(x.heard ? L("Mute \(x.name)", "Ztlumit \(x.name)") : L("Hear \(x.name)", "Zapnout zvuk \(x.name)"))
        }
        .padding(.vertical, 4).padding(.horizontal, 5).background(RoundedRectangle(cornerRadius: 7).fill(over ? Ink.control : .clear)).onHover { over = $0 }
    }
    private var how: String {
        if x.torn { return L("It was stopped on the way, only a part of it lies right", "Nahrávání se mezitím přerušilo, sedí jen část") }
        let a = x.isMic ? "ý" : "á"
        let on: String = switch x.how {
        case Rig.Part.next: L("goes on after the file before it", "navazuje na předchozí soubor")
        case Rig.Part.same: L("from the same recorder", "ze stejného rekordéru")
        case Rig.Part.hand: L("lined up by hand", "srovnan\(a) ručně")
        default: L("lined up by its sound", "srovnan\(a) podle zvuku")
        }
        return (x.isMic ? L("Microphone", "Mikrofon") : L("Camera \(x.number)", "Kamera \(x.number)")) + ", " + on
    }
}

/// The number of a camera, or a microphone.
private struct Badge: View {
    let x: Rig.Part
    var body: some View {
        RoundedRectangle(cornerRadius: 6).fill(Ink.raised).frame(width: 26, height: 26)
            .overlay { if x.isMic { Image(systemName: "mic.fill").font(.system(size: 11)).foregroundStyle(Ink.soft) } else { Text("\(x.number)").font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.text) } }
            .accessibilityHidden(true)
    }
}

/// A recording whose sound the others don't have.
private struct LostRow: View {
    let s: Session, x: Rig.Part
    var body: some View {
        let on = s.p.isTriedOut(x.file)
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundStyle(Ink.warn)
                Text(x.name).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Ink.text).lineLimit(1).truncationMode(.middle)
            }
            Text(on ? L("Move it on the timeline until it sits, a clap or the first word helps. Then say so.", "Posuň ji na timeline, až bude sedět. Pomůže tlesknutí nebo první slovo. Pak to potvrď.")
                    : L("I couldn't line it up, its sound has nothing in common with the others. It isn't in the video.", "Nepodařilo se ji srovnat, nemá s ostatními společný zvuk. Ve videu teď není."))
                .font(.system(size: 12)).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                if on {
                    Button(L("It sits", "Sedí")) { s.settle(x) }.buttonStyle(Main())
                    Button(L("Cancel", "Zrušit")) { s.dropTryOut(x) }.buttonStyle(Plain(bare: true))
                } else {
                    Button(L("Line up by hand", "Srovnat ručně")) { s.tryOut(x) }.buttonStyle(Plain())
                    Button(L("Leave it out", "Nepoužít")) { s.leaveOut(x) }.buttonStyle(Plain(bare: true))
                }
            }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading).background(RoundedRectangle(cornerRadius: 9).fill(Ink.control))
    }
}

/// Which camera is seen: a picture of each as it is at the playhead, a click shows it from there on.
struct SwitchStep: View {
    let s: Session, n: Int
    @State private var shots: [Project.RigShot] = []
    @State private var spans: [Project.RigSpan] = []
    @State private var switched = false
    var body: some View {
        let cams = s.p.rig?.cameras ?? []
        GuideStep(n: n, title: L("Change the cameras", "Přepínej kamery"), done: switched,
                  note: L("The app shows whoever speaks, now and then everybody. A short yes doesn't change anything.", "Appka ukáže toho, kdo mluví, a občas všechny. Krátké jo obraz nepřepne.")) {
            BySpeaker(s: s, cams: cams, again: switched)
            Text(L("Or by hand: click the camera that should be seen from the playhead on, also while it plays. Keys \(keys(cams.count)) do the same.", "Nebo ručně: klikni na kameru, která má být vidět od playheadu dál, jde to i při přehrávání. Stejně fungují klávesy \(keys(cams.count))."))
                .font(.system(size: 12)).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true).padding(.top, 4)
            SwiftUI.TimelineView(.periodic(from: .now, by: 0.4)) { _ in
                let t = s.stage.now, on = shots.last { $0.from <= t + 0.001 }.flatMap { t < $0.to ? $0.camera : nil }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: cams.count > 4 ? 3 : 2), spacing: 8) {
                    ForEach(cams, id: \.self) { c in CameraTile(s: s, camera: c, at: picture(c, t), on: on == c) }
                }
            }
            if switched {
                Text(L("Changes: \(shots.count - 1). Drag the edge of a piece on the timeline to move one.", "Střihů mezi kamerami: \(shots.count - 1). Posuneš je na timeline tažením za hranu.")).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
            }
        }
        .task(id: s.doc.rev) {
            let p = s.p
            let x = await Task.detached(priority: .userInitiated) { (p.rigShots, p.rigSpans, p.isSwitched) }.value
            if !Task.isCancelled { (shots, spans, switched) = x }
        }
    }
    private func keys(_ n: Int) -> String { (1...max(1, min(9, n))).map(String.init).joined(separator: ", ") }
    /// The file of a camera and its own second at a time of the timeline.
    private func picture(_ c: Int, _ t: Double) -> (file: String, at: Double)? {
        guard let rig = s.p.rig, let x = spans.last(where: { $0.from <= t + 0.001 }) ?? spans.first else { return nil }
        let clock = x.clock + min(max(0, t - x.from), x.length), some = rig.camera(c)
        guard let p = some.last(where: { $0.at! <= clock }), clock < p.end! else { return nil }
        // (whole seconds: a new picture sixty times a second is nobody's business)
        return (p.file, max(0, p.own(clock)).rounded(.down))
    }
}

/// Who is on which camera and how lively it changes, with the button that does it.
private struct BySpeaker: View {
    let s: Session, cams: [Int], again: Bool
    @ObservedObject private var model = VoicesModel.shared
    private enum On: Hashable { case voice(String), all, none }
    var body: some View {
        let job = s.switching, voices = s.p.rig.map(job.isKnown) == true ? job.talk?.voices ?? [] : []
        VStack(alignment: .leading, spacing: 9) {
            switch job.state {
            case .runs(let what, let part):
                Text(what).font(.body13).foregroundStyle(Ink.text).fixedSize(horizontal: false, vertical: true)
                if let part { Bar(part: part) } else { ProgressView().controlSize(.small) }
                Button(L("Stop", "Zastavit")) { job.cancel() }.buttonStyle(Plain())
            case .model where model.state != .ready:
                Text(L("Everybody is in one sound, so the app has to tell the voices apart. It needs one download, \(VoicesModel.size), then it works without the internet.",
                       "Všichni jsou v jednom zvuku, takže appka musí rozlišit hlasy. Potřebuje k tomu jedno stažení, \(VoicesModel.size), pak to jde i bez internetu."))
                    .font(.system(size: 12.5)).foregroundStyle(Ink.text).fixedSize(horizontal: false, vertical: true)
                if case .downloading(let f) = model.state { Bar(part: f) } else { Button(L("Download (\(VoicesModel.size))", "Stáhnout (\(VoicesModel.size))")) { model.download() }.buttonStyle(Main()) }
            case .failed(let why):
                Text(why).font(.body13).foregroundStyle(Ink.warn).fixedSize(horizontal: false, vertical: true)
                go(L("Try again", "Zkusit znovu"))
            default:
                if !voices.isEmpty {
                    // (Claude may have said it meanwhile)
                    let open = job.unsure.filter { on($0) == .none }
                    if !open.isEmpty {
                        Text(L("I don't know who is on camera \(list(open)). Pick it, then switch.", "Nevím, kdo je na kameře \(list(open)). Vyber to a pak přepni.")).font(.system(size: 12.5)).foregroundStyle(Ink.warn).fixedSize(horizontal: false, vertical: true)
                    }
                    VStack(alignment: .leading, spacing: 5) { ForEach(cams, id: \.self) { c in row(c, voices, open.contains(c)) } }
                }
                Choice(pick: Binding { job.pace } set: { job.pace = $0 }, all: [(.calm, L("Calm", "Klidně")), (.normal, L("Normal", "Normálně")), (.lively, L("Lively", "Svižně"))])
                go(again ? L("Change them again by who speaks", "Přepnout znovu podle mluvčích") : L("Change by who speaks", "Přepnout podle toho, kdo mluví"))
                if again { Text(L("It replaces the changes made by hand. One step back returns them.", "Nahradí i ruční střihy. Krok zpět je vrátí.")).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true) }
            }
        }
    }
    /// A camera with its picture from the middle of the talk, and who is on it.
    private func row(_ c: Int, _ voices: [RigTalk.Voice], _ open: Bool) -> some View {
        let all: [(On, String)] = voices.map { (.voice($0.id), $0.name) } + [(.all, L("Everybody", "Všichni")), (.none, L("Don't use", "Nepoužívat"))]
        let now = on(c), name = open ? L("Who is it?", "Kdo to je?") : all.first { $0.0 == now }?.1 ?? L("Who is it?", "Kdo to je?")
        return HStack(spacing: 9) {
            if let x = s.p.rig?.camera(c).max(by: { $0.length < $1.length }), let shot = s.shots.first(where: { $0.file == x.file }) {
                ShotPicture(shot: shot, at: x.length / 2).frame(width: 58, height: 33).clipShape(RoundedRectangle(cornerRadius: 5))
                    .overlay(alignment: .topLeading) { Text("\(c)").font(.system(size: 10, weight: .bold)).foregroundStyle(.white).frame(width: 15, height: 15).background(RoundedRectangle(cornerRadius: 4).fill(.black.opacity(0.6))).padding(2) }
            }
            Menu { ForEach(all, id: \.0) { v, n in Button(n) { pick(v, c) } } } label: { Pull(text: name).foregroundStyle(open ? Ink.warn : Ink.text) }
                .menuStyle(.button).buttonStyle(Plain()).fixedSize().accessibilityLabel(L("Camera \(c): \(name)", "Kamera \(c): \(name)"))
            Spacer(minLength: 0)
        }
    }
    private func pick(_ x: On, _ c: Int) {
        switch x {
        case .voice(let v): s.put(v, wide: false, on: c)
        case .all: s.put(nil, wide: true, on: c)
        case .none: s.put(nil, wide: false, on: c)
        }
    }
    @ViewBuilder private func go(_ name: String) -> some View {
        if again { Button(name) { s.switching.begin(s) }.buttonStyle(Plain()) } else { Button(name) { s.switching.begin(s) }.buttonStyle(Main()) }
    }
    private func on(_ c: Int) -> On {
        guard let x = s.p.rig?.camera(c).first else { return .none }
        return x.wide ? .all : x.voice.map { .voice($0) } ?? .none
    }
    private func list(_ l: Set<Int>) -> String { l.sorted().map(String.init).joined(separator: ", ") }
}

private struct CameraTile: View {
    let s: Session, camera: Int, at: (file: String, at: Double)?, on: Bool
    @State private var over = false
    var body: some View {
        Button { s.look(camera) } label: {
            Ink.control.aspectRatio(16.0 / 9, contentMode: .fit)
                .overlay {
                    if let at, let x = s.shots.first(where: { $0.file == at.file }) { ShotPicture(shot: x, at: at.at) } else {
                        Text(L("didn't run here", "tady neběžela")).font(.system(size: 11)).foregroundStyle(Ink.faint)
                    }
                }
                .overlay(alignment: .topLeading) {
                    Text("\(camera)").font(.system(size: 11.5, weight: .bold)).foregroundStyle(on ? Ink.onLime : .white).frame(width: 20, height: 20)
                        .background(RoundedRectangle(cornerRadius: 5).fill(on ? Ink.lime : .black.opacity(0.6))).padding(5)
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(on ? Ink.lime : over ? Ink.soft : Ink.line, lineWidth: on ? 2.5 : 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { over = $0 }.disabled(at == nil)
        .accessibilityLabel(on ? L("Camera \(camera), it is seen", "Kamera \(camera), je vidět") : L("Show camera \(camera)", "Ukázat kameru \(camera)"))
    }
}
