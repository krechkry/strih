import AppKit
import AVFoundation
import SwiftUI
@testable import Bombocut

/// One open project: what the person sees, has picked and does. Every change goes through the command layer
/// (`ProjectDoc`), has a name and one step back, and is saved right away.
@MainActor @Observable
final class Session {
    /// `guide`: what a podcast or a vlog needs, step by step. Only those have it.
    enum Tab: String, CaseIterable { case guide, shots, captions, effects, music }

    let id: UUID
    @ObservationIgnored let store: DocStore
    let stage = Stage()
    private(set) var doc: ProjectDoc {
        didSet {
            // (marks of another timeline are its own, see `settle(from:)`)
            if oldValue.timeline == doc.timeline, oldValue.project.timingKey != doc.project.timingKey { movePicks() }
            if oldValue.shelf.names != doc.shelf.names { nameShots() }
            if oldValue.shelf.gone != doc.shelf.gone || !doc.shelf.gone.isEmpty && oldValue.rev != doc.rev { showShots() }
        }
    }
    /// What the hand is just doing (a drag, a slider): shown, not written yet.
    private(set) var draft: Project?
    private(set) var shots: [Shot]
    /// With what was taken out of the project too: a step back returns it where it was.
    @ObservationIgnored private var every: [Shot]
    /// How the other timelines were left (see Timelines.swift in this folder).
    @ObservationIgnored var spots: [UUID: Spot] = [:]
    /// The timeline a job was started on: what it does when it is done belongs there, wherever the person is by then.
    @TaskLocal nonisolated static var home: UUID?

    /// LUT files came in: the panel lists them again.
    var lutsAdded = 0
    var tab = Tab.shots {
        didSet {
            guard tab != oldValue else { return }
            unpickShelf()
            opened = nil
            // captions open with their styles on the right, not with a clip picked before. It stays picked: the captions can
            // be made only for it.
            brought = tab == .captions ? picked.filter { id in !p.captionTracks.contains { $0.cues.contains { $0.id == id } } } : []
        }
    }
    /// What was picked when the captions opened.
    var brought: Set<UUID> = []
    /// Clips, layers, sounds and caption lines that are selected on the timeline.
    /// A cut that was clicked on: what comes after it. Picked is the cut, not the two clips.
    @ObservationIgnored private(set) var cutAt: UUID?
    var pickedCut: UUID? { cutAt.flatMap { picked == [Project.mark(cutBefore: $0)] ? $0 : nil } }
    func pickCut(before id: UUID) { cutAt = id; picked = [Project.mark(cutBefore: id)] }
    var picked: Set<UUID> = [] {
        didSet {
            guard picked != oldValue else { return }
            // (a clip in a closed Stack stands for the whole of it)
            let all = p.folded(picked, open: openStacks)
            if all != picked { picked = all; return }
            if picked != brought, !brought.isEmpty { brought = [] }
            if let m = inPicture, picked != [m.id] { inPicture = nil }
            if let m = matte, picked != [m] { matte = nil }
            if !pickedKeys.isEmpty { pickedKeys = [] }
            if !picked.isEmpty { opened = nil }
            // (a line of the other language was picked: the panel and the style are about that one)
            if let id = picked.first, p.captionTracks.count > 1, let k = p.captionTracks.firstIndex(where: { $0.cues.contains { $0.id == id } }), k != track { track = k }
        }
    }
    /// What is being pasted from one thing on others, while it is only shown.
    var pasting: Pasting?
    /// (also what was selected before an edit or a step back made a Stack of it)
    private func whole(_ ids: Set<UUID>) -> Set<UUID> { p.folded(ids, open: openStacks) }
    /// Stacks whose clips are edited one by one. The window remembers it, no step back does.
    var openStacks: Set<UUID> = []
    /// The tab of the right panel, see `Page`. It stays when another clip is picked.
    var page = UserDefaults.standard.string(forKey: "macPage").flatMap(Page.init) ?? .transform { didSet { UserDefaults.standard.set(page.rawValue, forKey: "macPage") } }
    var textPage = Page.text
    /// What was added from the bar: its section stays until it is removed, also when it stands at zero.
    var added: [UUID: Set<Tool>] = [:]
    /// A tool of the whole video that is open on the right while nothing is selected.
    var opened: Tool?
    /// Keyframes that were clicked on. They are moved and deleted together, the clips stay as they are.
    var pickedKeys: Set<UUID> = []
    /// Keyframes are seen on every clip, not only on what is selected.
    var allKeys = UserDefaults.standard.bool(forKey: "macAllKeys") { didSet { UserDefaults.standard.set(allKeys, forKey: "macAllKeys") } }
    /// The mouse moves what plays inside a clip and the clip stays (Slip), until Esc.
    var slipping = false { didSet { if slipping, !oldValue { pickedKeys = [] } } }
    /// The crop is dragged or a color is clicked in the picture.
    var inPicture: InPicture? { didSet { if inPicture != oldValue { tellPicture() } } }
    /// What is being marked and followed in the picture (Following.swift).
    var follow: Follow?
    /// Clips whose shake is being measured (Steady.swift).
    let steady = SteadyWork()
    /// Faces, eyes and areas being looked for (Effects.swift).
    @ObservationIgnored let searches = Searches()
    /// Places that things stick to being followed further, and stretches that were tried already.
    @ObservationIgnored var pinning = false
    @ObservationIgnored var pinsTried: Set<String> = []
    /// The clip whose chroma key shows in black and white.
    var matte: UUID? { didSet { if matte != oldValue { tellPicture() } } }
    /// Files selected in the panel, or folders there: never both.
    var shelfPick: Set<String> = [] { didSet { if !shelfPick.isEmpty, !folderPick.isEmpty { folderPick = [] } } }
    var folderPick: Set<UUID> = [] { didSet { if !folderPick.isEmpty, !shelfPick.isEmpty { shelfPick = [] } } }
    var hasShelfPick: Bool { !shelfPick.isEmpty || !folderPick.isEmpty }
    func unpickShelf() { (shelfPick, folderPick) = ([], []) }
    /// How the panel shows them.
    var order = UserDefaults.standard.string(forKey: "macShotsOrder").flatMap(ShotOrder.init) ?? .added { didSet { UserDefaults.standard.set(order.rawValue, forKey: "macShotsOrder") } }
    var orderBack = UserDefaults.standard.bool(forKey: "macShotsBack") { didSet { UserDefaults.standard.set(orderBack, forKey: "macShotsBack") } }
    var filter = ShotFilter() { didSet { if filter != oldValue { narrow(); keepShots() } } }
    /// What is written in the search field of the panel.
    var looked = "" { didSet { if looked != oldValue { narrow() } } }
    /// Only a part of the footage is shown. All folders are open then, and one that is closed meanwhile is closed only for now.
    var isNarrow: Bool { filter.isOn || !looked.isEmpty }
    private var closedNow: Set<UUID> = []
    /// The folders of every project closed in what was found, and the one that has to come into view.
    var shutNow: Set<AtHand.Folder> = []
    var reveal: AtHand.Folder?
    /// The panel is so low that only a row or two of it is seen.
    var isLow = false
    private func narrow() {
        (closedNow, shutNow, folderPick) = ([], [], [])
        guard !shelfPick.isEmpty else { return }
        let gifs = gifsShown.flatMap(\.some).map(\.file)
        shelfPick.formIntersection(shown.map(\.file) + ownShown.map(\.file) + gifs)
    }
    var shut: Set<UUID> { get { isNarrow ? closedNow : closed } set { if isNarrow { closedNow = newValue } else { closed = newValue } } }
    /// Folders of the panel that are closed.
    var closed: Set<UUID> = [] { didSet { if closed != oldValue { keepShots() } } }
    /// The folder (its id) or the file whose name is just being written.
    var naming: String?
    /// The folder made last, that still waits for its first name, and what it was made with.
    @ObservationIgnored var justMade: (id: UUID, rev: Int, at: UUID?, files: Set<String>)?
    /// Where in the panel something carried would land.
    var landing: Landing?
    var sorted: [Shot] { order.sorted(shots, back: orderBack) }
    /// What the panel shows, in its order.
    var shown: [Shot] {
        guard filter.isOn || !looked.isEmpty else { return sorted }
        let used = p.mediaFiles, words = Search.asked(looked), shelf = doc.shelf
        return sorted.filter { x in
            guard filter.kind == nil || x.kind == filter.kind, !(filter.unused && used.contains(x.file)) else { return false }
            if words.isEmpty { return true }
            // (by the name it came with and by its folder too)
            let all = Search.plain([x.name, x.original ?? "", shelf.path(shelf.place[x.file])].joined(separator: " "))
            return words.allSatisfy { all.contains($0) }
        }
    }
    /// The in and out points on the timeline (I and O). The project remembers them.
    var range: ClosedRange<Double>? {
        didSet {
            guard range != oldValue else { return }
            keepRange()
            // (the layer made for the last part is picked: the next look is for the new part, not for that layer)
            if let oldValue, picked.count == 1, let o = p.layer(over: oldValue), picked == [o.id] { picked = [] }
        }
    }
    /// Heights of single tracks the person has set ("V2": 90), and where the line between pictures and sounds is, 0 to 1
    /// from the top. The project remembers them. They aren't a step back: nothing in the video changes.
    var heights: [String: Double] = [:] { didSet { if heights != oldValue { keepRange() } } }
    var line: Double? { didSet { if line != oldValue { keepRange() } } }
    @ObservationIgnored private var keeping: Task<Void, Never>?
    /// The marked stretch before and after an edit that made it shorter or used it up: a step back returns it too.
    @ObservationIgnored var spans: [[Double]: ClosedRange<Double>?] = [:]
    /// Off to begin with: a gap stays where something was taken away, as on any timeline.
    /// How far slower clips have pushed what comes after them (see `setSpeed`).
    @ObservationIgnored var pushed: [UUID: Double] = [:]
    var closeGaps: Bool = UserDefaults.standard.bool(forKey: "macGapsClose") { didSet { UserDefaults.standard.set(closeGaps, forKey: "macGapsClose") } }
    var snapping: Bool = UserDefaults.standard.object(forKey: "macSnapping") as? Bool ?? true { didSet { UserDefaults.standard.set(snapping, forKey: "macSnapping") } }
    let words = WordsJob()
    /// Captions being put into another language.
    let translating = TranslateJob()
    var wantsTranslate = false
    /// Cameras and microphones of a podcast being lined up.
    let cameras = RigJob()
    let switching = SwitchJob()
    let zoom = Zoom()
    /// How close the player looks at the picture.
    let lens = Lens()
    /// The frames at the cut whose edge is in the hand.
    var peek: Peek? { didSet { if peek != nil { stage.stir() }; frames.show(peek, canvas: p.canvas) } }
    let frames = PeekFrames()
    var fullPicture = false
    /// The tool that was just pressed in the bar: its place lights up.
    var aim: Aim?
    /// The list of shapes of the video is open.
    var shaping = false
    /// The list of new timelines is open.
    var adding = false
    /// Safe zones of the networks over the picture.
    var guides = false
    /// Lines to compose by were changed (Guides.swift).
    var gridsSeen = 0
    /// The caption track in the panel.
    var track = 0
    /// The captions show as a text, what is deleted there leaves the video.
    var byText = false
    /// A vlog that will be put together from the talk as soon as it is known what is said.
    var waitsForTalk = false
    @ObservationIgnored var talkTask: Task<Void, Never>?
    /// Passages of an interview that will be videos.
    var picks: [Pick] = []
    /// Marks whose words are cut out of the video.
    var aside: [Pick] = []
    var making = false
    /// Only silence longer than this is a pause, the same everywhere it is cleaned.
    var longPause = 1.0
    /// The page with the text is the one it opens on.
    @ObservationIgnored var talk = false { didSet { if talk != oldValue { keepShots() } } }
    var export: ExportJob? { didSet { if export != nil { leaveVoice() } } }
    /// The overview of what would go into which folder.
    var sorter: Sorter? { didSet { if sorter != nil { leaveVoice() } } }
    /// A GIF of the person's own being made.
    var gif: GifMaking? { didSet { if gif != nil { leaveVoice() } } }
    /// Something covers the window: the microphone doesn't listen where nobody sees it.
    private func leaveVoice() { if opened == .voice { opened = nil }; Voice.shared.close() }
    var showsClaude = false
    /// Goes up when the person lets a model in or stops it.
    var allowed = 0
    /// The sound is being measured.
    var leveling = false
    /// Where the music goes down when things moved since the sound was leveled.
    @ObservationIgnored var fresh: (key: String, ducks: [AutoMixDuck])?
    @ObservationIgnored var hearing: Task<Void, Never>?
    /// Waits for a sound with a new effect, to play it.
    @ObservationIgnored var soundTask: Task<Void, Never>?
    /// What is being made right now.
    var work: Work?
    /// Faces are being looked for (how far).
    var hunting: Double?
    /// A text that was just added, its field waits for the letters.
    @ObservationIgnored var newText: UUID?
    /// A part of the video that was just made: its name is written first.
    @ObservationIgnored var newPart: UUID?
    /// The part made last and where, until it has a name.
    @ObservationIgnored var newborn: (id: UUID, at: Double)?
    /// What it was opened for.
    @ObservationIgnored private(set) var start: Start?

    /// The project as it shows now.
    var p: Project {
        if let h = Self.home, h != doc.timeline { return doc.project.holding(h) ?? doc.project }
        return draft ?? doc.project
    }

    init(_ doc: ProjectDoc, store: DocStore) {
        self.doc = doc
        self.store = store
        id = doc.project.id
        Files.learn(doc)
        var l = ShotList.load(doc.project.id)
        for v in doc.project.videos { l.add(missing: v) }
        every = l.shots
        shots = l.shots
        picks = (l.picks ?? []).map { k in
            var k = k
            if k.at == nil { k.at = Heard.under(min(k.from, k.to)...max(k.from, k.to), doc.project) }
            return k
        }
        // (clips somebody suggested are on the page with the text)
        // (the podcast itself is the project, the clips from it are a visit)
        talk = l.talk == true && !doc.project.isPodcast || !ClipIdea.waiting(doc.project.id, store).isEmpty
        if let m = l.marked, m.count == 2, m[0] < m[1] { range = doc.project.marked(m[0]...m[1]) }
        (heights, line) = (l.heights ?? [:], l.line)
        openStacks = l.stacks ?? Set(doc.project.stacks.filter(\.open).map(\.id))
        spots = (l.rest ?? [:]).mapValues(Spot.init)
        // (the video may have changed without the window, and marks cut out of it are kept too)
        placePicks()
        // (these save the list as they change, so only once all of it is here)
        filter = l.filter ?? ShotFilter()
        closed = l.closed ?? []
        nameShots()
        showShots()
    }

    /// Every file is called what the person (or Claude, or the sorting) called it. The name it came with stays known.
    private func nameShots() {
        let given = doc.shelf.names
        Files.given = given
        var n = every
        for k in n.indices {
            let came = n[k].original ?? n[k].name, now = given[n[k].file]
            (n[k].name, n[k].original) = (now ?? came, now == nil ? nil : came)
        }
        guard n != every else { return }
        every = n
        showShots()
        keepShots()
    }
    /// The panel has everything but what was taken out. (What came to the video since is back.)
    private func showShots() {
        let gone = doc.shelf.gone.subtracting(doc.shelf.gone.isEmpty ? [] : doc.project.mediaFiles), n = gone.isEmpty ? every : every.filter { !gone.contains($0.file) }
        guard n != shots else { return }
        shots = n
        let there = Set(n.map(\.file))
        shelfPick = shelfPick.filter { area($0) != .project || there.contains($0) }
    }

    static func open(_ id: UUID, store: DocStore) async throws -> Session {
        var doc = try await store.copy(id)
        // (the timeline the person was on)
        if let on = ShotList.load(id).on { doc.look(at: on) }
        let s = Session(doc, store: store)
        Files.reach(doc.project.mediaFiles.union(s.shots.map(\.file)))
        Reading.learn(doc)
        await Grants.shared.looks(doc.project.neededFiles.union(s.shots.map(\.file)))
        return s
    }

    /// The window shows it for the first time.
    func began(_ start: Start?) {
        self.start = start
        Proxies.shared.changed = { [weak self] in self?.stage.refresh() }
        SpeechCleanup.shared.wanted = { [weak self] in Set(self.map { s in ([s.p] + s.doc.project.videos).flatMap(\.soundSources).compactMap { $0 }.flatMap(\.steps).compactMap { SpeechCleanup.key($0) } } ?? []) }
        tellPicture()
        // who wants to see it play has finished with the crop
        stage.changes.append { [weak self] in if let self { if stage.playing { inPicture = nil; Listen.shared.stop(); FXPeek.shared.out(nil) } else { fillPins(); dropWork() } } }
        wantCopies()
        watch()
        // (footage a new project was made from is in it already, but nobody has listened to it)
        if shots.contains(where: { x in !doc.spoken.contains { $0.media == x.file && $0.title != nil } }) { tellShots() } else { Preparing.take(Preparing.worth(shots, p)) }
        if start == .captions || (start == nil && p.captions != nil && !p.captions!.cues.isEmpty) { tab = .captions }
        if p.rig != nil { tab = .guide; byText = true }
        if p.isVlog { Preparing.take(shots) }   // its steps stand on what is said in every shot
        if start == .podcast, waitsForCameras { cameras.begin(self) } else if start == .captions || start == .talk || start == .podcast { words.begin(self) }
    }

    func close() {
        Voice.shared.close()
        soundTask?.cancel()
        words.cancel()
        translating.cancel()
        cameras.cancel()
        switching.cancel()
        if keeping != nil { keepShots() }
        talkTask?.cancel()
        (inPicture, matte) = (nil, nil)
        steady.stop(Set(steady.part.keys))
        searches.stop()
        work?.task?.cancel()
        eyes?.cancel()
        eyes = nil
        // (a picture of what can't be read would stay on the home screen after it is back)
        let id = id, stage = stage, whole = Grants.shared.isWhole(self)
        stage.pause()
        Task {
            if whole, let i = await stage.picture() { Posters.shared.put(id, i) }
            stage.close()
        }
    }

    func wantCopies() {
        // (light copies of three cameras over three hours would take tens of gigabytes: a podcast plays from its own files)
        let long = p.isPodcast ? Set(p.footage.map(\.clip).filter { $0.sourceDuration > 1200 }.map(\.mediaFile)) : []
        let files = p.clips.filter { !$0.isGap }.map(\.mediaFile) + p.overlays.compactMap { o in if case .video(let f, _, _) = o.kind { f } else { nil } }
        Proxies.shared.want(files.filter { !long.contains($0) })
        let logs = p.filesWithoutLog
        if !logs.isEmpty { Task { await LogFiles.look(logs) } }   // (Adjust counts differently on them, see `settleLight`)
        let speech = SpeechCleanup.shared.missing(in: p)
        if !speech.isEmpty { SpeechCleanup.shared.process(sources: speech) { [weak self] in self?.stage.refresh() } }
    }

    // MARK: Changing

    typealias Change = @MainActor (inout ProjectDoc) throws -> Void
    @ObservationIgnored private var waiting: [(on: UUID, go: Change)] = []
    @ObservationIgnored private var saving = false
    private(set) var saved = true

    /// Shows a change without writing it.
    func preview(still: Bool = false, settled: Bool = false, _ body: (inout Project) throws -> Void) {
        guard export?.running != true, Self.home == nil || Self.home == timeline else { return }
        var q = doc.project
        let open = openStacks
        guard (try? q.edit(still: still, settled: settled, { Project.hand?.open = open; try body(&$0) })) != nil else { return }
        q.musicToEnd(from: doc.project)
        q.hear(since: doc.project)
        if q.tracks != nil { q.applySwitches() }
        draft = q
        stage.show(played(q))
    }
    /// The preview becomes a change.
    @discardableResult
    func keepPreview(_ what: String, still: Bool = false, settled: Bool = false) -> Bool {
        guard let d = draft else { return false }
        let ok = change(what, still: still, settled: settled) { q in
            let id = q.id
            q = d
            q.id = id
            Project.hand?.held = true
        }
        if ok, settled { sayAside() }
        return ok
    }
    func dropPreview() { if draft != nil { draft = nil; stage.show(played(p)) } }

    /// Writes a change. `body` runs again on what is saved (Claude may have changed something meanwhile), so it names
    /// things by their id and makes the same ones every time.
    @discardableResult
    func change(_ what: String, at: Double? = nil, still: Bool = false, settled: Bool = false, _ body: @escaping (inout Project) throws -> Void) -> Bool {
        guard export?.running != true else { return false }
        let there = Self.home.flatMap { $0 == timeline ? nil : $0 }
        if there == nil { draft = nil }
        let body: (inout Project) throws -> Void = { [open = openStacks] q in
            let was = q
            Project.hand?.open = open
            try body(&q)
            q.musicToEnd(from: was)
            q.hear(since: was)
            if q.tracks != nil { q.applySwitches() }
            if q.isRigged, was.isRigged, !q.isInStep, was.isInStep { throw EditError(Self.together) }
        }
        if let there { return change(there, what, still: still, settled: settled, body) }
        let was = p, here = timeline
        do { try doc.change(what, still: still, settled: settled, body) } catch {
            stage.show(played(p))
            Desk.shared.say(inWords(error), bad: true)
            return false
        }
        if Desk.shared.says?.bad == true { Desk.shared.says = nil }   // it worked now, the old complaint is over
        after(at, on: here) { try $0.change(what, still: still, settled: settled, body) }
        sayGone(was)
        return true
    }

    /// What would put a camera of a podcast out of step with the sound isn't done at all.
    nonisolated static var together: String {
        L("The cameras and microphones of a podcast hold together, so one of them can't move alone. Take a passage out in the text, change the camera with a click on another one.",
          "Kamery a mikrofony podcastu drží pohromadě, jedna sama se posunout nedá. Kus vystřihneš v textu, kameru změníš kliknutím na jinou.")
    }

    /// A change of the folders and names only: nothing in the video moves, so the player isn't touched.
    @discardableResult
    func tidy(_ go: @escaping Change) -> Bool {
        guard export?.running != true else { return false }
        let was = doc.rev
        do { try go(&doc) } catch { Desk.shared.say(inWords(error), bad: true); return false }
        guard doc.rev != was else { return false }
        waiting.append((timeline, go))
        save()
        return true
    }

    /// Fills in what the last change needs. It is no step of its own: it goes back together with that change, and what
    /// was taken back can still be done again.
    @discardableResult
    func fill(_ what: String, _ body: @escaping (inout Project) throws -> Void) -> Bool {
        guard export?.running != true, draft == nil, Self.home == nil || Self.home == timeline else { return false }
        let here = timeline
        do { try doc.fill(what, body) } catch { return false }
        after(on: here) { try $0.fill(what, body) }
        return true
    }

    /// `on`: the timeline that was seen when it was done.
    private func after(_ at: Double? = nil, on here: UUID, _ again: @escaping Change) {
        if timeline != here { settle(from: here) } else {
            picked = whole(p.still(picked, cut: cutAt))
            stage.show(played(p), at: at)
        }
        wantCopies()
        waiting.append((here, again))
        save()
    }

    /// A change of a timeline the person isn't on now.
    private func change(_ there: UUID, _ what: String, still: Bool, settled: Bool, _ body: @escaping (inout Project) throws -> Void) -> Bool {
        var d = doc
        do {
            guard d.look(at: there) else { throw EditError(L("The timeline it was for isn't here any more.", "Timeline, pro kterou to bylo, už tu není.")) }
            try d.change(what, still: still, settled: settled, body)
        } catch { Desk.shared.say(inWords(error), bad: true); return false }
        d.look(at: timeline)
        doc = d
        waiting.append((there, { try $0.change(what, still: still, settled: settled, body) }))
        save()
        if let t = doc.project.tab(there) { Desk.shared.say(L("\(what): done on the timeline “\(t.name)”.", "\(what): hotovo na timeline „\(t.name)“.")) }
        return true
    }

    /// A change of the row of timelines (see Timelines.swift in this folder).
    @discardableResult
    func turn(_ t: TimelineTurn, _ what: String) -> Bool {
        // (a job that made one works for the timeline it began on, this is about what is seen)
        guard Self.home == nil else { return Self.$home.withValue(nil) { turn(t, what) } }
        guard export?.running != true else { return false }
        draft = nil
        let here = timeline
        do { try doc.turn(t, what: what) } catch { Desk.shared.say(inWords(error), bad: true); return false }
        if Desk.shared.says?.bad == true { Desk.shared.says = nil }
        after(on: here) { try $0.turn(t, what: what) }
        return true
    }
    /// Another timeline is seen. Nothing in the project changes.
    func see(_ id: UUID) {
        let here = timeline
        guard id != here, export?.running != true else { return }
        draft = nil
        guard doc.look(at: id) else { return }
        settle(from: here)
        wantCopies()
    }

    private func save() {
        saved = false
        guard !saving else { return }
        saving = true
        // (it saves what was done on any timeline, not only the one of the job that has just finished)
        Self.$home.withValue(nil) { Task {
            while !waiting.isEmpty {
                let now = waiting
                waiting = []
                do {
                    let d = try await store.session(id) { d in
                        for c in now { do {
                            guard d.look(at: c.on) else { throw EditError(L("This timeline isn't here any more.", "Tahle timeline už tu není.")) }
                            try c.go(&d)
                        } catch { Desk.shared.say(inWords(error), bad: true) } }
                        return d
                    }
                    if waiting.isEmpty { take(d) }
                } catch {
                    Desk.shared.say(L("The project can't be saved: ", "Projekt nejde uložit: ") + inWords(error), bad: true)
                }
            }
            saving = false
            saved = true
        } }
    }

    /// Waits until everything is on the disk.
    func written() async {
        if keeping != nil { keepShots() }
        while saving || !waiting.isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
    }

    /// What is on the disk, with what someone else did.
    private func take(_ new: ProjectDoc) {
        var d = new
        let here = timeline, row = doc.project.timelineIDs, at = row.firstIndex(of: here) ?? 0
        if !d.look(at: here), let near = (row[..<at].reversed() + row[at...]).first(where: { d.project.timelineIDs.contains($0) }) ?? d.project.timelineIDs.first { d.look(at: near) }
        var theirs = d.project
        theirs.modified = doc.project.modified
        let other = theirs != doc.project
        let doc0 = doc.project
        doc = d
        if other, SelfDrive.on { SelfDrive.differ(theirs, doc0) }
        Files.learn(d)
        guard other else { return }
        if timeline != here { settle(from: here) } else { picked = whole(p.still(picked, cut: cutAt)) }
        var l = ShotList(shots: every)
        for v in d.project.videos { l.add(missing: v) }
        every = l.shots
        nameShots()
        showShots()
        Files.reach(d.project.mediaFiles)
        if draft == nil { stage.show(played(p)) }
        wantCopies()
    }

    var canUndo: Bool { doc.canUndo || work != nil || AtHand.shared.back(in: self) != nil }
    var canRedo: Bool { doc.canRedo }
    var undoName: String? { AtHand.shared.back(in: self)?.name ?? doc.undoWhat }
    var redoName: String? { doc.redoWhat }

    /// While something is being made (a clip turned backwards), the step back is not to make it.
    func undo() {
        if let w = work { w.task?.cancel(); work = nil; return }
        // (what was done last with things of every project isn't a part of this one)
        if AtHand.shared.goBack(in: self) { return }
        let what = undoName
        step { _ = try $0.undo() }
        pinsTried = []
        forgetAdded(what)
    }
    func redo() { step { _ = try $0.redo() } }
    func step(_ go: @escaping Change) {
        guard !isCovered else { return }
        draft = nil
        if Desk.shared.says?.bad != true { Desk.shared.says = nil }   // what was said about the edit isn't true any more
        let here = timeline
        do { try go(&doc); after(on: here, go) } catch { Desk.shared.say(inWords(error), bad: true) }
        guard timeline == here else { return }
        // (unless another part was marked since)
        if let was = spans[p.spanKey], range == nil || spans.values.contains(range) { range = was }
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
        waiting.append((timeline, { $0.know(list) }))
        save()
        Preparing.take(Preparing.worth(shots, p))
    }

    func keepShots() {
        keeping?.cancel()
        keeping = nil
        var l = ShotList(shots: every, picks: picks.isEmpty && aside.isEmpty ? nil : picks + aside, talk: talk ? true : nil, filter: filter.isOn ? filter : nil, closed: closed.isEmpty ? nil : closed)
        l.marked = range.map { [$0.lowerBound, $0.upperBound] }
        (l.heights, l.line) = (heights.isEmpty ? nil : heights, line)
        l.stacks = openStacks.isEmpty && !doc.project.stacks.contains(where: \.open) ? nil : openStacks
        if doc.project.timelines != nil {
            l.on = timeline
            let rest = spots.filter { doc.project.timelineIDs.contains($0.key) && $0.key != timeline }.mapValues(\.kept)
            l.rest = rest.isEmpty ? nil : rest
        }
        l.save(id)
    }
    /// (an edge pulled over the ruler changes it many times a second)
    private func keepRange() {
        keeping?.cancel()
        keeping = Self.$home.withValue(nil) { Task { try? await Task.sleep(for: .milliseconds(300)); if !Task.isCancelled { keepShots() } } }
    }

    func add(_ new: [Shot]) {
        for s in new where !every.contains(where: { $0.file == s.file }) { every.append(s) }
        showShots()
        let back = doc.shelf.gone.intersection(new.map(\.file))
        if !back.isEmpty { arrange(L("Add footage", "Přidat záběry")) { s, _ in s.gone.subtract(back) } }
        keepShots()
        tellShots()
    }

    /// Files dropped on the panel (`at` nil, `into`: a folder there) or straight on the timeline.
    func bring(_ urls: [URL], at: Double? = nil, how: Put = .insert, sound: Int? = nil, into: UUID? = nil) {
        if urls.contains(where: ProjectFiles.isOne) { return ProjectFiles.shared.open(urls) }
        if AtHand.Folder.of(into) != nil { return toMine(urls) }
        // captions and LUTs go where they belong
        let ends = { (u: URL, list: [String]) in list.contains(u.pathExtension.lowercased()) }
        let words = urls.filter { ends($0, ["srt", "vtt"]) }, luts = urls.filter { ends($0, ["cube"]) }, urls = urls.filter { !ends($0, ["srt", "vtt", "cube"]) }
        if let u = words.first { loadSRT(u) }
        if !luts.isEmpty { addLUTs(luts); tab = .effects }
        guard !urls.isEmpty || words.isEmpty && luts.isEmpty else { return }
        let files = Bringing.take(urls)
        guard !files.isEmpty else { return Desk.shared.say(L("There is nothing in it I can put into a video.", "Nic z toho do videa dát nejde."), bad: true) }
        Task {
            let new = Desk.byTime(await Desk.shared.bring(files))
            guard !new.isEmpty else { return }
            // (one that has its place already stays there)
            let come = new.filter { n in into != nil || doc.shelf.place[n.file] == nil && !doc.shelf.mine.contains(n.file) }
            add(new)
            lay(come, into: into)
            if let at { put(new, at: at, how: how, sound: sound) } else if into == nil { sayWhere(new) }
        }
    }

    /// Files let go on the window wait in Media. Said when that isn't seen: another panel is open, or it is a sound.
    private func sayWhere(_ new: [Shot]) {
        let sounds = new.allSatisfy { $0.kind == .sound }
        guard tab != .shots || sounds else { return }
        let what = new.count == 1 ? L("“\(new[0].name)” is", "„\(new[0].name)“ je") : L("\(new.count) files are", "Souborů: \(new.count), jsou")
        let how = p.isVlog && sounds && new[0].length > AudioItem.songLength ? L("Put it under the video in the step Music and loudness.", "Pod video ji dáš v kroku Hudba a hlasitost.") : L("Drag it onto the timeline.", "Na timeline to přetáhneš myší.")
        Desk.shared.say(what + L(" in Media. ", " v Médiích. ") + how)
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
        Grants.shared.look([file])
    }

    func update(_ file: String, _ change: (inout Shot) -> Void) {
        guard let k = every.firstIndex(where: { $0.file == file }) else {
            guard var x = AtHand.shared.shots.first(where: { $0.file == file }) else { return }
            change(&x)
            return AtHand.shared.change(file, L("Pick a part", "Vybrat část")) { ($0.from, $0.to) = (x.from, x.to) }
        }
        change(&every[k])
        showShots()
        keepShots()
    }

    /// Takes files out of the project's list (those in the video stay). One step back, the files on the disk stay too.
    func forget(_ files: Set<String>) {
        let used = files.intersection(p.mediaFiles), go = files.subtracting(used)
        let stay = L("What is in the video stays in the list.", "Co je ve videu, zůstane v seznamu.")
        guard !go.isEmpty else { return Desk.shared.say(stay) }
        guard arrange(L("Take footage out of the project", "Vyřadit z projektu"), { s, _ in s.gone.formUnion(go) }) else { return }
        shelfPick = []
        let n = Tongue.count(go.count, ("shot", "shots"), ("záběr", "záběry", "záběrů"))
        Desk.shared.say(L("\(n) taken out of the project. ", "Z projektu vyřazeno: \(n). ") + (used.isEmpty ? "" : stay + " ") + L("\(Act.undo.keyName) takes it back.", "\(Act.undo.keyName) to vrátí."))
    }
}
