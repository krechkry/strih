import AppKit
import AVFoundation
import SwiftUI
@testable import Bombocut

/// One open project: what the person sees, has picked and does. Every change goes through the command layer
/// (`ProjectDoc`), has a name and one step back, and is saved right away.
@MainActor @Observable
final class Session {
    enum Tab: String, CaseIterable { case shots, captions, music, effects }

    let id: UUID
    @ObservationIgnored let store: DocStore
    let stage = Stage()
    private(set) var doc: ProjectDoc { didSet { if oldValue.project.timingKey != doc.project.timingKey { movePicks() } } }
    /// What the hand is just doing (a drag, a slider): shown, not written yet.
    private(set) var draft: Project?
    private(set) var shots: [Shot]

    /// LUT files came in: the panel lists them again.
    var lutsAdded = 0
    var tab = Tab.shots {
        didSet {
            guard tab != oldValue else { return }
            shelfPick = []
            // captions open with their styles on the right, not with a clip picked before
            if tab == .captions { picked = picked.filter { id in p.captionTracks.contains { $0.cues.contains { $0.id == id } } } }
        }
    }
    /// Clips, layers, sounds and caption lines that are selected on the timeline.
    var picked: Set<UUID> = []
    /// Files selected in the panel.
    var shelfPick: Set<String> = []
    /// How the panel shows them.
    var order = UserDefaults.standard.string(forKey: "macShotsOrder").flatMap(ShotOrder.init) ?? .added { didSet { UserDefaults.standard.set(order.rawValue, forKey: "macShotsOrder") } }
    var orderBack = UserDefaults.standard.bool(forKey: "macShotsBack") { didSet { UserDefaults.standard.set(orderBack, forKey: "macShotsBack") } }
    var filter = ShotFilter() { didSet { if filter != oldValue { shelfPick.formIntersection(shown.map(\.file)); keepShots() } } }
    var sorted: [Shot] { order.sorted(shots, back: orderBack) }
    /// What the panel shows, in its order.
    var shown: [Shot] {
        guard filter.isOn else { return sorted }
        let used = p.mediaFiles
        return sorted.filter { (filter.kind == nil || $0.kind == filter.kind) && !(filter.unused && used.contains($0.file)) }
    }
    /// The in and out points on the timeline (I and O).
    var range: ClosedRange<Double>?
    var closeGaps: Bool = UserDefaults.standard.object(forKey: "macCloseGaps") as? Bool ?? true { didSet { UserDefaults.standard.set(closeGaps, forKey: "macCloseGaps") } }
    var snapping: Bool = UserDefaults.standard.object(forKey: "macSnapping") as? Bool ?? true { didSet { UserDefaults.standard.set(snapping, forKey: "macSnapping") } }
    let words = WordsJob()
    let zoom = Zoom()
    /// How close the player looks at the picture.
    let lens = Lens()
    /// The frames at the cut whose edge is in the hand.
    var peek: Peek? { didSet { frames.show(peek, canvas: p.canvas) } }
    let frames = PeekFrames()
    var fullPicture = false
    /// The tool that was just pressed in the bar: its place lights up.
    var aim: Aim?
    /// Safe zones of the networks over the picture.
    var guides = false
    /// The caption track in the panel.
    var track = 0
    /// Passages of an interview that will be videos.
    var picks: [Pick] = []
    /// Marks whose words are cut out of the video.
    var aside: [Pick] = []
    var making = false
    /// The page with the text is the one it opens on.
    @ObservationIgnored var talk = false { didSet { if talk != oldValue { keepShots() } } }
    var export: ExportJob?
    var showsClaude = false
    /// Goes up when the person lets a model in or stops it.
    var allowed = 0
    /// The sound is being measured.
    var leveling = false
    /// Where the music goes down when things moved since the sound was leveled.
    @ObservationIgnored var fresh: (key: String, ducks: [AutoMixDuck])?
    @ObservationIgnored var hearing: Task<Void, Never>?
    /// What is being made right now.
    var work: Work?
    /// Faces are being looked for (how far).
    var hunting: Double?
    /// A text that was just added, its field waits for the letters.
    @ObservationIgnored var newText: UUID?
    /// What it was opened for.
    @ObservationIgnored private(set) var start: Start?

    /// The project as it shows now.
    var p: Project { draft ?? doc.project }

    init(_ doc: ProjectDoc, store: DocStore) {
        self.doc = doc
        self.store = store
        id = doc.project.id
        Files.learn(doc)
        var l = ShotList.load(doc.project.id)
        l.add(missing: doc.project)
        shots = l.shots
        filter = l.filter ?? ShotFilter()
        picks = (l.picks ?? []).map { k in
            var k = k
            if k.at == nil { k.at = Heard.under(min(k.from, k.to)...max(k.from, k.to), doc.project) }
            return k
        }
        // (clips somebody suggested are on the page with the text)
        talk = l.talk == true || !ClipIdea.waiting(doc.project.id, store).isEmpty
        // (the video may have changed without the window, and marks cut out of it are kept too)
        placePicks()
    }

    static func open(_ id: UUID, store: DocStore) async throws -> Session {
        let doc = try await store.copy(id)
        let s = Session(doc, store: store)
        Files.reach(doc.project.mediaFiles.union(s.shots.map(\.file)))
        return s
    }

    /// The window shows it for the first time.
    func began(_ start: Start?) {
        self.start = start
        Proxies.shared.changed = { [weak self] in self?.stage.refresh() }
        SpeechCleanup.shared.wanted = { [weak self] in Set(self.map { s in s.p.clips.compactMap { SpeechCleanup.key($0) } + s.p.audio.compactMap { SpeechCleanup.key($0) } } ?? []) }
        stage.show(played(p))
        wantCopies()
        watch()
        if shots.contains(where: { x in !doc.spoken.contains { $0.media == x.file } }) { tellShots() }
        if start == .captions || (start == nil && p.captions != nil && !p.captions!.cues.isEmpty) { tab = .captions }
        if start == .captions || start == .talk { words.begin(self) }
    }

    func close() {
        words.cancel()
        work?.task?.cancel()
        eyes?.cancel()
        eyes = nil
        let id = id, stage = stage
        stage.pause()
        Task {
            if let i = await stage.picture() { Posters.shared.put(id, i) }
            stage.close()
        }
    }

    private func wantCopies() {
        Proxies.shared.want(p.clips.filter { !$0.isGap }.map(\.mediaFile) + p.overlays.compactMap { o in if case .video(let f, _, _) = o.kind { f } else { nil } })
        let speech = SpeechCleanup.shared.missing(in: p)
        if !speech.isEmpty { SpeechCleanup.shared.process(sources: speech) { [weak self] in self?.stage.refresh() } }
    }

    // MARK: Changing

    typealias Change = @MainActor (inout ProjectDoc) throws -> Void
    @ObservationIgnored private var waiting: [Change] = []
    @ObservationIgnored private var saving = false
    private(set) var saved = true

    /// Shows a change without writing it.
    func preview(still: Bool = false, _ body: (inout Project) throws -> Void) {
        guard export?.running != true else { return }
        var q = doc.project
        guard (try? q.edit(still: still, body)) != nil else { return }
        q.musicToEnd(from: doc.project)
        draft = q
        stage.show(played(q))
    }
    /// The preview becomes a change.
    @discardableResult
    func keepPreview(_ what: String, still: Bool = false) -> Bool {
        guard let d = draft else { return false }
        return change(what, still: still) { q in
            let id = q.id
            q = d
            q.id = id
        }
    }
    func dropPreview() { if draft != nil { draft = nil; stage.show(played(p)) } }

    /// Writes a change. `body` runs again on what is saved (Claude may have changed something meanwhile), so it names
    /// things by their id and makes the same ones every time.
    @discardableResult
    func change(_ what: String, at: Double? = nil, still: Bool = false, _ body: @escaping (inout Project) throws -> Void) -> Bool {
        guard export?.running != true else { return false }
        draft = nil
        let body: (inout Project) throws -> Void = { q in let was = q; try body(&q); q.musicToEnd(from: was) }
        do { try doc.change(what, still: still, body) } catch {
            stage.show(played(p))
            Desk.shared.say(inWords(error), bad: true)
            return false
        }
        if Desk.shared.says?.bad == true { Desk.shared.says = nil }   // it worked now, the old complaint is over
        after(at) { try $0.change(what, still: still, body) }
        return true
    }

    private func after(_ at: Double? = nil, _ again: @escaping Change) {
        let have = p.ids.union(p.audio.map(\.id))
        picked.formIntersection(have)
        stage.show(played(p), at: at)
        wantCopies()
        waiting.append(again)
        save()
    }

    private func save() {
        saved = false
        guard !saving else { return }
        saving = true
        Task {
            while !waiting.isEmpty {
                let now = waiting
                waiting = []
                do {
                    let d = try await store.session(id) { d in
                        for c in now { do { try c(&d) } catch { Desk.shared.say(inWords(error), bad: true) } }
                        return d
                    }
                    if waiting.isEmpty { take(d) }
                } catch {
                    Desk.shared.say(L("The project can't be saved: ", "Projekt nejde uložit: ") + inWords(error), bad: true)
                }
            }
            saving = false
            saved = true
        }
    }

    /// Waits until everything is on the disk.
    func written() async { while saving || !waiting.isEmpty { try? await Task.sleep(for: .milliseconds(10)) } }

    /// What is on the disk, with what someone else did.
    private func take(_ d: ProjectDoc) {
        var theirs = d.project
        theirs.modified = doc.project.modified
        let other = theirs != doc.project
        let doc0 = doc.project
        doc = d
        if other, SelfDrive.on { SelfDrive.differ(theirs, doc0) }
        Files.learn(d)
        guard other else { return }
        picked.formIntersection(p.ids.union(p.audio.map(\.id)))
        var l = ShotList(shots: shots)
        l.add(missing: d.project)
        shots = l.shots
        Files.reach(d.project.mediaFiles)
        if draft == nil { stage.show(played(p)) }
        wantCopies()
    }

    var canUndo: Bool { !doc.undoStack.isEmpty }
    var canRedo: Bool { !doc.redoStack.isEmpty }
    var undoName: String? { doc.undoWhat }
    var redoName: String? { doc.redoWhat }

    func undo() { step { _ = try $0.undo() } }
    func redo() { step { _ = try $0.redo() } }
    func step(_ go: @escaping Change) {
        guard export == nil else { return }
        draft = nil
        do { try go(&doc); after(nil, go) } catch { Desk.shared.say(inWords(error), bad: true) }
    }

    // MARK: Someone else's changes (Claude, the phone)

    @ObservationIgnored private var eyes: DispatchSourceFileSystemObject?
    private func watch() {
        let dir = store.root.appendingPathComponent(id.uuidString)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fd = Darwin.open(dir.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let e = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        e.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.look() } }
        e.setCancelHandler { Darwin.close(fd) }
        e.resume()
        eyes = e
    }

    @ObservationIgnored private var looking = false
    private func look() {
        guard !looking, !saving else { return }
        looking = true
        Task {
            try? await Task.sleep(for: .milliseconds(120))
            looking = false
            guard !saving, waiting.isEmpty, let d = try? await store.copy(id), d.rev != doc.rev || d.proposals.map(\.open) != doc.proposals.map(\.open), waiting.isEmpty else { return }
            take(d)
        }
    }

    // MARK: The files

    /// Claude can use everything that is in the list.
    private func tellShots() {
        let list = shots.map(\.listed)
        waiting.append { $0.know(list) }
        save()
        Preparing.take(shots)
    }

    func keepShots() { ShotList(shots: shots, picks: picks.isEmpty && aside.isEmpty ? nil : picks + aside, talk: talk ? true : nil, filter: filter.isOn ? filter : nil).save(id) }

    func add(_ new: [Shot]) {
        for s in new where !shots.contains(where: { $0.file == s.file }) { shots.append(s) }
        keepShots()
        tellShots()
    }

    /// Files dropped on the panel (`at` nil) or straight on the timeline.
    func bring(_ urls: [URL], at: Double? = nil, how: Put = .insert) {
        // captions and LUTs go where they belong
        let ends = { (u: URL, list: [String]) in list.contains(u.pathExtension.lowercased()) }
        let words = urls.filter { ends($0, ["srt", "vtt"]) }, luts = urls.filter { ends($0, ["cube"]) }, urls = urls.filter { !ends($0, ["srt", "vtt", "cube"]) }
        if let u = words.first { loadSRT(u) }
        if !luts.isEmpty { addLUTs(luts); tab = .effects }
        guard !urls.isEmpty || words.isEmpty && luts.isEmpty else { return }
        let files = Bringing.files(urls)
        guard !files.isEmpty else { return Desk.shared.say(L("There is nothing in it I can put into a video.", "Nic z toho do videa dát nejde."), bad: true) }
        Task {
            let new = Desk.byTime(await Desk.shared.bring(files))
            guard !new.isEmpty else { return }
            add(new)
            if let at { put(new, at: at, how: how) }
        }
    }

    func chooseFiles() {
        let o = NSOpenPanel()
        o.allowsMultipleSelection = true
        o.canChooseDirectories = true
        o.allowedContentTypes = Bringing.types
        o.prompt = L("Add", "Přidat")
        if o.runModal() == .OK { bring(o.urls) }
    }

    /// The person shows where a missing file is.
    func find(_ file: String) {
        let o = NSOpenPanel()
        o.message = L("Where is \(Files.name(file)) now?", "Kde je teď \(Files.name(file))?")
        o.allowedContentTypes = [.movie, .video, .image, .audio]
        guard o.runModal() == .OK, let u = o.url else { return }
        do { try Files.relink(file, to: u) } catch { return Desk.shared.say(inWords(error), bad: true) }
        ThumbnailCache.shared.request(file)
        stage.show(played(p))
    }

    func update(_ file: String, _ change: (inout Shot) -> Void) {
        guard let k = shots.firstIndex(where: { $0.file == file }) else { return }
        change(&shots[k])
        keepShots()
    }

    /// Takes files out of the project's list (those in the video stay).
    func forget(_ files: Set<String>) {
        let used = p.mediaFiles
        if !files.isDisjoint(with: used) { Desk.shared.say(L("What is in the video stays in the list.", "Co je ve videu, zůstane v seznamu.")) }
        shots.removeAll { files.contains($0.file) && !used.contains($0.file) }
        shelfPick = []
        keepShots()
    }

    enum Put { case end, insert, overwrite, over }
    /// Footage onto the timeline: at the end, between (F9), over what is there (F10), on the track above (F12).
    func put(_ new: [Shot], at t: Double, how: Put) {
        let clips = new.filter { $0.kind != .sound }.map { $0.made() }
        let at = stage.grid(max(0, t))
        let sounds = new.filter { $0.kind == .sound }.map { s in
            var a = AudioItem(file: s.file, name: s.name, sourceDuration: s.length, start: at, duration: (s.to ?? s.length) - (s.from ?? 0))
            a.inPoint = s.from ?? 0
            return a
        }
        let shape = p.clips.isEmpty && p.overlays.isEmpty ? new.first { $0.kind != .sound }?.size : nil
        var ids = Set<UUID>()
        let ok = change(L("Add footage", "Přidat záběr"), still: how == .overwrite || how == .over) { q in
            if let shape { q.canvas = Media.canvas(for: shape) }
            switch how {
            case .end: q.clips += clips
            case .insert: q.insert(clips, at: min(at, q.duration))
            case .overwrite: q.overwrite(clips, at: min(at, q.duration))
            case .over:
                var s = at
                for c in clips {
                    var o = q.overlay(from: c, at: s)
                    o.volume = 0
                    if q.duration - s > 0.3 { o.duration = min(o.duration, q.duration - s) }   // not past the end of the video
                    q.placeNewOverlay(&o)
                    q.overlays.append(o)
                    s += c.duration
                }
            }
            // music as long as the video, not the other way round
            let end = q.duration
            for var a in sounds { if end > a.start + 1 { a.duration = min(a.duration, end - a.start) }; q.audio.append(a) }
        }
        if ok { ids = Set(clips.map(\.id) + sounds.map(\.id)); picked = ids }
    }

    // MARK: What the keys and the menus do

    func split() {
        let t = stage.time, who = picked
        // a line of the captions that is selected breaks there, the video doesn't
        if kind == .words, let q = captions?.cues.first(where: { who.contains($0.id) }) {
            guard t > q.start + 0.05, t < q.end - 0.05 else { return Desk.shared.say(L("Put the playhead inside the caption.", "Posuň playhead do titulku."), bad: true) }
            words(L("Break a line", "Rozdělit titulek")) { $0.splitCue(q.id, at: t) }
            return
        }
        change(L("Cut", "Rozdělit")) { try $0.split(who, at: t) }
    }

    /// `close` nil: by the switch.
    func removePicked(close: Bool? = nil) {
        if let range, picked.isEmpty { return removeRange(range) }
        let ids = picked
        guard !ids.isEmpty else { return }
        let first = p.starts.first { ids.contains($0.clip.id) }?.start
        let c = close ?? closeGaps
        change(L("Delete", "Smazat"), at: first.map { min($0, stage.time) }, still: !c) { $0.remove(ids, close: c) }
        picked = []
    }

    func removeRange(_ r: ClosedRange<Double>) {
        let c = closeGaps
        change(L("Delete a part", "Smazat úsek"), at: r.lowerBound, still: !c) { q in
            let end = q.duration
            q.setPlaced(Project.carved(q.placedClips, r))
            if c { let gap = q.starts.first { $0.clip.isGap && $0.start < r.upperBound && $0.start + $0.clip.duration > r.lowerBound }; if let gap { q.clips.removeAll { $0.id == gap.clip.id } } } else { q.holdEnd(end) }
        }
        range = nil
    }

    /// The edge of the picked clip (or the one under the playhead) comes to the playhead.
    func trimHere(leading: Bool) {
        let t = stage.time
        if let o = p.overlays.first(where: { picked.contains($0.id) }), t > o.start + 0.05, t < o.end - 0.05 {
            let id = o.id
            change(L("Trim", "Zkrátit")) { q in
                guard let k = q.overlays.firstIndex(where: { $0.id == id }), let n = q.overlays[k].trimmed(head: leading ? t - q.overlays[k].start : 0, tail: leading ? 0 : q.overlays[k].end - t) else { return }
                q.overlays[k] = n
            }
            return
        }
        guard let (c, start) = p.clip(at: t), t > start + 0.05, t < start + c.duration - 0.05, !c.isGap else { return }
        let id = c.id, l = leading ? start + c.duration - t : t - start, close = closeGaps
        change(L("Trim", "Zkrátit"), at: leading && close ? start : t, still: !close) { $0.trim(id, leading: leading, toLength: l, close: close) }
    }

    func nudge(_ frames: Int) {
        let d = Double(frames) * stage.frame, ids = picked
        guard !ids.isEmpty else { return stage.step(frames) }
        change(L("Move", "Posunout"), still: true) { q in
            for k in q.overlays.indices where ids.contains(q.overlays[k].id) { q.overlays[k].start = max(0, q.overlays[k].start + d) }
            for k in q.audio.indices where ids.contains(q.audio[k].id) { q.audio[k].start = max(0, q.audio[k].start + d) }
            let clips = Set(q.clips.map(\.id)).intersection(ids)
            if !clips.isEmpty { q.moveOver(clips, by: d) }
        }
    }

    func jump(_ d: Int) {
        let e = stage.frame / 2, t = stage.time
        var cuts = p.cutTimes + p.overlays.flatMap { [$0.start, $0.end] }
        cuts.sort()
        stage.pause()
        if let to = d > 0 ? cuts.first(where: { $0 > t + e }) : cuts.last(where: { $0 < t - e }) { stage.seek(to) }
    }

    func mark(start: Bool) {
        let t = stage.time, end = p.duration
        let a = start ? t : min(range?.lowerBound ?? 0, t), b = start ? max(range?.upperBound ?? end, t) : t
        range = b - a > 0.05 ? a...b : nil
    }

    func pickAll() { picked = Set(p.clips.filter { !$0.isGap }.map(\.id)) }
}
