import Foundation

/// Who made a change.
enum Who: Codable, Hashable {
    case person
    /// A connected model, by the name it introduced itself with.
    case model(String)
    /// The project changed outside this Mac (it came back from the iPhone).
    case elsewhere
}

/// An open project with everything around it: revisions, one undo stack, proposals next to the timeline (never in it
/// until a person says yes), locks and the log. It knows nothing about windows, files or models.
///
/// A value: work on a copy and keep it only when everything went well.
struct ProjectDoc: Codable {
    private(set) var project: Project
    /// Goes up with every change, undo included.
    private(set) var rev = 1
    private(set) var log: [LogLine] = []
    private(set) var proposals: [Proposal] = []
    private(set) var locks: [Lock] = []
    /// Short names people and models use for clips, caption lines, layers and sounds (c12, t5, l3, s1). Never reused.
    private(set) var names: [UUID: String] = [:]
    private var named: [String: Int] = [:]
    /// The words said in each file, numbered once and for all.
    private(set) var spoken: [Spoken] = []
    /// What a person took back or refused after a model did it or wanted to: never done by itself again.
    private(set) var returned: [Touch] = []
    /// This project is a model's own version of another one.
    var versionOf: UUID?
    var versionBy: String?
    /// The folder its footage came from. Finished videos go there.
    var folder: String?
    /// Its footage stays where it is (a disk full of it), the Media folder has only links to it. The project plays only
    /// with that disk connected.
    var linked = false
    /// Its footage in folders and under names people understand.
    private(set) var shelf = Shelf()
    /// Where its finished videos go, when it isn't next to the footage.
    var results: String?
    /// The whole tasks models worked on ("cut the video from the brief"), the newest last.
    private(set) var jobs: [Job] = []
    /// The project as it was at some moment, to come back to. One is made before every job.
    private(set) var versions: [SavedVersion] = []
    /// The window's list as it is now, when someone told (a file taken out of it isn't offered any more).
    private var listed: Set<String>?
    /// Versions not on the disk yet, see `DocStore`.
    private(set) var unsaved: [String: Project] = [:]
    static let versionLimit = 30

    /// The project before each change that can still be taken back. Kept in separate files, see `DocStore`.
    private(set) var undoStack: [Snapshot] = []
    static let undoLimit = 100
    /// The revisions `undoStack` has steps for, as saved.
    var undoRevs: [Int] = []
    /// Those of them (and of the ones that can be done again) that moved footage between folders too.
    var shelfRevs: [Int] = []
    /// Where each of them was done, as saved. One without a mark is an edit from before there were more timelines.
    var marks: [Mark] = []
    /// A fingerprint of the project's file before the last save, see `DocStore`.
    var fileWas: String?

    /// What was taken back and can be done again, the last one first in line. Any other change empties it.
    private(set) var redoStack: [Undone] = []
    var redoNotes: [Undone.Note] = []

    /// What a step back is about. Every timeline goes back by itself: the last step done on it, or one that belongs to all
    /// of them (`wide`: folders and names of footage, the name of the project, the row of timelines).
    struct Mark: Codable, Equatable {
        var rev: Int
        /// The timeline it was done on.
        var on: UUID
        var wide: Bool?
        /// The name of the project changed.
        var renamed: Bool?
        /// A change of the row of timelines (see `TimelineTurn`): the timeline it is about, and which way it goes.
        var about: UUID?, drops: Bool?, puts: Bool?
        /// Done together with others on more timelines (the revision of the first one): they go back together.
        var chain: Int?
    }

    /// A project as it was. One from the disk is read when it is needed, not every time the project opens.
    struct Snapshot {
        var mark: Mark
        var rev: Int { mark.rev }
        private let made: Project?
        private let later: Later<Project>?
        private let turned: TimelineTurn?
        private let turnLater: Later<TimelineTurn>?
        /// The change of the row that takes this one back. (Then there is no project here.)
        var turn: TimelineTurn? { turned ?? turnLater?.value }
        private var shelfMade: Shelf?
        private var shelfLater: Later<Shelf>?
        /// nil: its file can't be read any more.
        var project: Project? { made ?? later?.value }
        /// This step moved footage between folders or renamed it. Without that the folders stay as they are now.
        var tidied: Bool { shelfMade != nil || shelfLater != nil }
        var shelf: Shelf? { shelfMade ?? shelfLater?.value }

        init(_ mark: Mark, project: Project, shelf: Shelf? = nil) { (self.mark, made, later, turned, turnLater, shelfMade) = (mark, project.alone, nil, nil, nil, shelf) }
        init(_ mark: Mark, turn: TimelineTurn) { (self.mark, made, later, turned, turnLater) = (mark, nil, nil, turn, nil) }
        init(_ mark: Mark, read: @escaping () -> Project?, turn: @escaping () -> TimelineTurn?, shelf: (() -> Shelf?)? = nil) {
            (self.mark, made, turned, shelfLater) = (mark, nil, nil, shelf.map(Later.init))
            (later, turnLater) = mark.about == nil ? (Later(read), nil) : (nil, Later(turn))
        }
        /// The folders of a step that came right after and was dropped: they were the same before this one.
        mutating func takeShelf(of o: Snapshot) {
            if !tidied { (shelfMade, shelfLater) = (o.shelfMade, o.shelfLater) }
            if o.mark.renamed == true { mark.renamed = true }
        }
        /// It can be taken back from this timeline. (What made a timeline only from that one: it would be gone with all
        /// that was done on it since.)
        func shows(on t: UUID) -> Bool { mark.about == nil ? mark.on == t || mark.wide == true : mark.drops != true || mark.about == t }

        private final class Later<T> {
            private(set) lazy var value: T? = read()
            private let read: () -> T?
            init(_ read: @escaping () -> T?) { self.read = read }
        }
    }

    struct Undone {
        /// The project before it was taken back, under the revision that took it back.
        var before: Snapshot
        var note: Note
        struct Note: Codable, Equatable {
            var rev: Int
            var what: String
            /// The lines of the log it took back.
            var lines: [Int]
        }
    }

    struct LogLine: Codable, Equatable {
        var rev: Int
        var who: Who
        var what: String
        var at = Date()
        var proposal: String?
        var edits: [String]?
        var touches: Set<Touch> = []
        /// What each edit of a proposal touched.
        var parts: [String: Set<Touch>]?
        /// Taken back since.
        var undone = false
        /// This line is an undo of that revision (the first one, when it took back more at once).
        var undoes: Int?
        /// The job it was a part of.
        var job: String?
        /// Files and folders it moved or renamed in the list of footage (nothing in the video).
        var tidied: Set<String>?
        /// The timeline it was done on. nil: the only one there was.
        var on: UUID?
    }

    /// One task of a model, in as many calls as it needs. The person takes it back in one step.
    struct Job: Codable, Equatable {
        var id: String
        var title: String
        var by: Who
        /// The version made before it began.
        var version: String
    }

    struct SavedVersion: Codable, Equatable {
        var id: String
        var name: String
        var at = Date()
        var rev: Int
    }

    struct Lock: Codable, Equatable {
        var id: String
        var media: String
        var from: Double
        var to: Double
        var why: String
        /// It holds on this timeline. nil: the only one there was.
        var on: UUID?
    }

    struct Edit: Codable, Equatable {
        enum State: String, Codable { case waiting, accepted, rejected, returned }
        var id: String
        var why: String
        var command: EditCommand
        var state = State.waiting
        /// Edits of the same proposal this one makes no sense without.
        var with: [String] = []
        /// Why it can't be done now.
        var problem: String?
        var open: Bool { state == .waiting || state == .returned }
    }

    struct Proposal: Codable, Equatable {
        var id: String
        var title: String
        var by: Who
        /// The revision its author was looking at.
        var base: Int
        var edits: [Edit]
        /// The timeline it lies next to. nil: the only one there was.
        var on: UUID?
        var open: Bool { edits.contains(where: \.open) }
    }

    enum CodingKeys: String, CodingKey {
        case project, rev, log, proposals, locks, names, named, spoken, returned, versionOf, versionBy, folder, linked, results, jobs, versions, undoRevs, redoNotes, fileWas, shelf, shelfRevs, marks
    }

    /// (a state saved by an older version misses what was added since, and still opens)
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ k: CodingKeys, _ none: T) throws -> T { try c.decodeIfPresent(T.self, forKey: k) ?? none }
        project = try c.decode(Project.self, forKey: .project)
        rev = try c.decode(Int.self, forKey: .rev)
        log = try get(.log, [])
        proposals = try get(.proposals, [])
        locks = try get(.locks, [])
        names = try get(.names, [:])
        named = try get(.named, [:])
        spoken = try get(.spoken, [])
        returned = try get(.returned, [])
        versionOf = try c.decodeIfPresent(UUID.self, forKey: .versionOf)
        versionBy = try c.decodeIfPresent(String.self, forKey: .versionBy)
        folder = try c.decodeIfPresent(String.self, forKey: .folder)
        linked = try get(.linked, false)
        results = try c.decodeIfPresent(String.self, forKey: .results)
        jobs = try get(.jobs, [])
        versions = try get(.versions, [])
        undoRevs = try get(.undoRevs, [])
        redoNotes = try get(.redoNotes, [])
        fileWas = try c.decodeIfPresent(String.self, forKey: .fileWas)
        shelf = try get(.shelf, Shelf())
        shelfRevs = try get(.shelfRevs, [])
        marks = try get(.marks, [])
    }

    // MARK: Timelines

    /// The timeline everything here works on: `project` holds it. Another one is held by `look(at:)`, that is no change.
    var timeline: UUID { project.timelineID }
    /// Something done, locked or proposed belongs to the timeline that is held now.
    func isHere(_ on: UUID?) -> Bool { (on ?? project.id) == timeline }

    @discardableResult
    mutating func look(at id: UUID) -> Bool { project.hold(id) }
    /// This project once for every timeline with something on it, each held in turn.
    var whole: [ProjectDoc] {
        project.timelineIDs.compactMap { id in var d = self; d.look(at: id); return d.project.clips.contains { !$0.isOff } ? d : nil }
    }
    /// The first one, as the project lies in its file.
    mutating func lookAtFirst() { project.holdFirst() }

    /// A change of the row of timelines: a new one, one out, another name or place.
    mutating func turn(_ t: TimelineTurn, what: String, who: Who = .person, job: String? = nil) throws {
        try commit(t, LogLine(rev: 0, who: who, what: what, job: job))
    }

    private mutating func commit(_ t: TimelineTurn, _ line: LogLine, chain: Int? = nil) throws {
        var p = project, line = line
        let back = try p.turn(t)
        let mark = Mark(rev: rev + 1, on: timeline, about: back.about, drops: back.drops ? true : nil, puts: back.puts ? true : nil, chain: chain)
        remember(Snapshot(mark, turn: back))
        line.on = t.about
        done(p, line)
    }

    /// Everything the project was at another moment, on every timeline. Each goes back by itself, and all at once until
    /// something else is done on one of them.
    private mutating func become(_ new: Project, _ line: LogLine) throws {
        let here = timeline
        func content(_ p: Project, _ id: UUID) -> Project? { p.holding(id)?.alone }
        func same(_ a: Project?, _ b: Project?) -> Bool {
            guard var a, let b else { return a == nil && b == nil }
            (a.modified, a.created) = (b.modified, b.created)
            return a == b
        }
        let ids = new.timelineIDs, now = project.timelineIDs
        guard project.timelines != nil || new.timelines != nil else { return commit(new, line) }
        let chain = rev + 1
        for (k, id) in ids.enumerated() where !now.contains(id) {
            guard let v = content(new, id), let tab = new.tab(id) else { continue }
            try commit(.put(OtherTimeline(tab: tab, video: v), at: k, hold: false), line, chain: chain)
        }
        for id in ids where now.contains(id) {
            guard let v = content(new, id), !same(content(project, id), v) else { continue }
            project.hold(id)
            var p = v
            p.timelines = project.timelines
            commit(p, line, chain: chain)
        }
        for id in now where !ids.contains(id) { try commit(.drop(id), line, chain: chain) }
        for id in ids { if let a = new.tab(id), let b = project.tab(id), a.name != b.name || a.named != b.named { try commit(.name(id, a.name, named: a.named), line, chain: chain) } }
        for (k, id) in ids.enumerated() where project.timelineIDs[k] != id { try commit(.move(id, k), line, chain: chain) }
        project.hold(here)
    }

    /// Nothing that is kept differs, so it needn't be written again.
    func isSame(as o: ProjectDoc) -> Bool {
        rev == o.rev && log == o.log && proposals == o.proposals && locks == o.locks && names == o.names && named == o.named && returned == o.returned
            && versionOf == o.versionOf && versionBy == o.versionBy && folder == o.folder && linked == o.linked && results == o.results && jobs == o.jobs && versions == o.versions
            && unsaved.isEmpty && undoStack.map(\.rev) == o.undoStack.map(\.rev) && redoStack.map(\.note) == o.redoStack.map(\.note) && spoken == o.spoken && shelf == o.shelf && project == o.project
    }

    init(_ p: Project) {
        project = p
        nameThings(p)
        listen()
    }

    // MARK: Changing

    /// Several edits as one: all of them or none, one step back. The person's own hands, or a model the person lets work
    /// by itself (whether it may is decided in `Assistant`, a document knows nothing about permissions).
    ///
    /// `job`: the task it belongs to, see `begin`. `base`: the revision its author looked at. What someone else changed
    /// since stays theirs: the edits are refused, only the `loose` ones (one step on many clips at once) go on without
    /// the clips it is about. Gives back which were left out and why.
    @discardableResult
    mutating func perform(_ commands: [EditCommand], what: String, who: Who = .person, job: String? = nil, base: Int? = nil, loose: Set<Int> = []) throws -> [Int: String] {
        var p = project, left: [Int: String] = [:]
        for (k, c) in commands.enumerated() {
            do {
                if let base, let l = changed(c.needs, since: base, but: who) { throw EditError("changed since revision \(base): \(l.what)") }
                p = try step(p, c)
            } catch {
                guard loose.contains(k) else {
                    let text = (error as? EditError)?.text ?? error.localizedDescription
                    throw commands.count == 1 ? EditError(text) : EditError("nothing was done. Edit \(k + 1): \(text)")
                }
                left[k] = (error as? EditError)?.text ?? error.localizedDescription
            }
        }
        guard left.isEmpty || left.count < commands.count else { throw EditError("nothing was done: " + Set(left.values).sorted().joined(separator: "; ")) }
        commit(p, LogLine(rev: 0, who: who, what: what, job: job))
        return left
    }

    /// An edit of the person's hand in the window (`Project.edit`): saved, watched by the locks and taken back like any other.
    mutating func change(_ what: String, who: Who = .person, still: Bool = false, settled: Bool = false, _ body: (inout Project) throws -> Void) throws {
        var p = project
        try p.edit(still: still, settled: settled, body)
        guard p != project else { return }
        if let l = lock(brokenBy: nil, from: project, to: p) { throw EditError("locked (\(l.id): \(l.why)), unlock it first") }
        let heard = project.captionTracks.map(\.words.count)
        commit(p, LogLine(rev: 0, who: who, what: what))
        // transcribed in the window: a model can read it from now on
        if project.captionTracks.map(\.words.count) != heard { listen() }
    }

    /// The last change by someone else since `base` that meets what an edit stands on.
    private func changed(_ needs: Set<Touch>, since base: Int, but who: Who) -> LogLine? {
        log.last { l in
            l.rev > base && l.who != who && !l.undone && isHere(l.on) && (l.undoes ?? 0) <= base && l.touches.contains { t in needs.contains { $0.meets(t) } }
        }
    }

    /// A job begins (or goes on, when the last one of the same author has the same title). The project as it is now is
    /// kept as a version first.
    mutating func begin(_ title: String, by who: Who) -> String {
        if let j = jobs.last(where: { $0.by == who }), j.title == title { return j.id }
        let v = keep("before: " + title)
        let j = Job(id: "j\(jobs.count + 1)", title: title, by: who, version: v.id)
        jobs.append(j)
        return j.id
    }

    /// Keeps the project as it is now.
    @discardableResult
    mutating func keep(_ name: String) -> SavedVersion {
        let v = SavedVersion(id: "v\((versions.compactMap { Int($0.id.dropFirst()) }.max() ?? 0) + 1)", name: name, rev: rev)
        versions.append(v)
        var whole = project
        whole.holdFirst()
        unsaved[v.id] = whole
        if versions.count > Self.versionLimit { versions.removeFirst(versions.count - Self.versionLimit) }
        return v
    }

    /// Back to a version (`old`: what `DocStore` has for it). A change like any other: one step takes it back.
    mutating func goBack(to v: SavedVersion, _ old: Project, who: Who = .person) throws {
        for l in locks {
            let on = l.on ?? project.id
            guard let a = project.holding(on), let b = old.holding(on) else { continue }
            if !Held(l.media, l.from, l.to, in: a).same(as: Held(l.media, l.from, l.to, in: b)) { throw EditError("locked (\(l.id): \(l.why)), unlock it first") }
        }
        var d = self
        try d.become(old, LogLine(rev: 0, who: who, what: "back to \(v.id), \(v.name)"))
        self = d
    }

    /// One edit on a project, with the locks watched.
    private func step(_ p: Project, _ c: EditCommand) throws -> Project {
        var n = p
        try n.apply(c)
        if let l = lock(brokenBy: c, from: p, to: n) { throw EditError("locked by the person (\(l.id): \(l.why)), leave this part as it is") }
        return n
    }

    /// Folders and names of the footage, one step back like anything else. The video itself stays as it is, only its sounds
    /// are called what the footage is called now. Gives back whether anything changed.
    @discardableResult
    mutating func arrange(_ what: String, who: Who = .person, job: String? = nil, _ body: (inout Shelf) throws -> Void) rethrows -> Bool {
        var n = shelf
        try body(&n)
        guard n != shelf else { return false }
        var p = project
        call(&p, from: shelf, to: n)
        commit(p, LogLine(rev: 0, who: who, what: what, job: job, tidied: n.changes(since: shelf)), shelf: n)
        return true
    }
    /// The sounds of a project under the names their files have now, on all its timelines.
    private func call(_ p: inout Project, from old: Shelf, to new: Shelf) {
        let files = Set(new.names.keys).union(old.names.keys).filter { new.names[$0] != old.names[$0] }
        guard !files.isEmpty else { return }
        func name(_ p: inout Project) {
            for k in p.audio.indices where files.contains(p.audio[k].file) {
                let f = p.audio[k].file, came = spoken.first { $0.media == f }?.title, was = old.names[f] ?? came
                // (one the person called something else on the timeline keeps that)
                if p.audio[k].name == was { p.audio[k].name = new.names[f] ?? came ?? p.audio[k].name }
            }
        }
        name(&p)
        p.eachOther(name)
    }

    /// What the person did to these files and folders in the list since a revision.
    func tidied(_ ids: Set<String>, since base: Int, but who: Who) -> LogLine? {
        log.last { l in l.rev > base && l.who != who && !l.undone && (l.undoes ?? 0) <= base && l.tidied?.isDisjoint(with: ids) == false }
    }

    private mutating func commit(_ p: Project, _ line: LogLine, shelf new: Shelf? = nil, chain: Int? = nil) {
        var line = line, p = p
        let renamed = p.name != project.name
        // (a new name of the project, or of its footage, isn't an edit of one timeline)
        let wide = new != nil || renamed && { var q = p; q.name = project.name; return q.timingKey == project.timingKey && q.touches(since: project).isEmpty }()
        remember(Snapshot(Mark(rev: rev + 1, on: timeline, wide: wide ? true : nil, renamed: renamed ? true : nil, chain: chain), project: project, shelf: new == nil ? nil : shelf))
        if let new { shelf = new }
        if line.touches.isEmpty { line.touches = p.touches(since: project) }
        // the person's own hands (or the phone) at footage a model took out: that decision is theirs from now on
        if line.proposal == nil, line.who == .person || line.who == .elsewhere {
            let cuts = log.filter { l in !l.undone && l.undoes == nil && (l.proposal != nil || ![.person, .elsewhere].contains(l.who)) }.flatMap(\.touches)
            returned += line.touches.filter { t in if case .footage = t { cuts.contains { $0.meets(t) } } else { false } }
        }
        p.nameByShape(since: project.canvas)
        line.on = timeline
        done(p, line)
    }

    /// The project is this from now on, with a line in the log.
    private mutating func done(_ p: Project, _ line: LogLine) {
        var line = line
        rev += 1
        line.rev = rev
        log.append(line)
        project = p
        project.modified = Date()
        nameThings(project)
        bury()
    }

    /// A change that only completes the last one (more of a followed place). No step of its own: it goes back with that
    /// one, and what was taken back here can still be done again.
    mutating func fill(_ what: String, _ body: (inout Project) throws -> Void) throws {
        let undone = redoStack, was = Set(undoStack.map(\.rev))
        try change(what, still: true, body)
        if let last = undoStack.last, !was.contains(last.rev) { undoStack.removeLast() }
        redoStack = undone
    }

    /// The project as it is now is a step to come back to. What was taken back here before can't be done again any more.
    private mutating func remember(_ s: Snapshot) {
        let here = timeline
        redoStack.removeAll { $0.before.shows(on: here) || $0.before.mark.about != nil }
        undoStack.append(s)
        trim()
    }
    private mutating func trim() {
        let here = timeline
        while true {
            let mine = undoStack.indices.filter { undoStack[$0].shows(on: here) }
            guard mine.count > Self.undoLimit else { return }
            // the way back before a long job stays: its steps in the middle go first
            let (a, b) = (mine[0], mine[1]), first = job(at: undoStack[a].rev)
            let middle = first != nil && first == job(at: undoStack[b].rev) && undoStack[a].mark.about == nil && undoStack[b].mark.about == nil
            if middle { undoStack[a].takeShelf(of: undoStack[b]) }
            undoStack.remove(at: middle ? b : a)
        }
    }
    /// Steps of a timeline that is gone for good.
    private mutating func bury() {
        let here = Set(project.timelineIDs), marks: [Mark] = undoStack.map(\.mark) + redoStack.map(\.before.mark)
        guard marks.contains(where: { !here.contains($0.on) }) else { return }
        var back = here
        for m in marks where m.puts == true { if let id = m.about { back.insert(id) } }
        func dead(_ m: Mark) -> Bool { m.about == nil && m.wide != true && !back.contains(m.on) }
        undoStack.removeAll { dead($0.mark) }
        redoStack.removeAll { dead($0.before.mark) }
    }

    private func job(at rev: Int) -> String? { log.last { $0.rev == rev }?.job }

    /// The next step back of a timeline, and with it the rest of a long job, or what was done together on others.
    private func nextUndo(_ here: UUID, whole: Bool) -> [Int] {
        let mine = undoStack.indices.filter { undoStack[$0].shows(on: here) }
        guard let last = mine.last else { return [] }
        var take = [last]
        if whole, let j = job(at: undoStack[last].rev) {
            for i in mine.dropLast().reversed() { if job(at: undoStack[i].rev) == j { take.append(i) } else { break } }
        } else if whole, let c = undoStack[last].mark.chain {
            for i in undoStack.indices.reversed() where i != last && undoStack[i].mark.chain == c {
                let m = undoStack[i].mark, on = m.about ?? m.on
                // (somebody went on working on that one)
                if !undoStack[(i + 1)...].contains(where: { $0.mark.chain != c && ($0.mark.about ?? $0.mark.on) == on }) { take.append(i) }
            }
        }
        return take.sorted(by: >)
    }

    /// Takes back the last change of this timeline, whoever made it. A model can only take back its own, one step at a time
    /// (`whole`: its job). For the person a model's job is one step, up to where they or someone else changed something in
    /// between.
    @discardableResult
    mutating func undo(who: Who = .person, whole: Bool = false) throws -> String {
        let take = nextUndo(timeline, whole: who == .person || whole)
        guard let first = take.first, let k = log.lastIndex(where: { $0.rev == undoStack[first].rev }) else { throw EditError("nothing to undo") }
        if who != .person, log[k].who != who { throw EditError("the last change is not yours, only the person can take it back") }
        let job = log[k].job, all = take.map { undoStack[$0] }
        // a run of edits of one timeline goes back at once, a change of the row by itself
        var runs: [[Snapshot]] = []
        for s in all {
            var goesOn = false
            if s.mark.about == nil, let r = runs.last?.last, r.mark.about == nil { goesOn = job != nil || r.mark.on == s.mark.on }
            if goesOn { runs[runs.count - 1].append(s) } else { runs.append([s]) }
        }
        var d = self
        for i in take { d.undoStack.remove(at: i) }
        let here = timeline, chain = runs.count > 1 ? rev + 1 : nil
        var whats: [String] = []
        for r in runs { whats.append(try d.takeBack(Array(r.reversed()), job: job, who: who, chain: chain)) }
        // (a step that belongs to another timeline doesn't take the person there, unless this one is gone or came back)
        if chain != nil, all.contains(where: { $0.mark.chain != nil }) { d.look(at: here) }
        d.bury()
        self = d
        return whats[0]
    }

    /// `steps`: from the oldest. They are out of the stack already.
    private mutating func takeBack(_ steps: [Snapshot], job j: String?, who: Who, chain: Int?) throws -> String {
        let gone = EditError("this step can't be read any more, so it can't be taken back"), first = steps[0]
        let revs = Set(steps.map(\.rev)), newest = steps.last!.rev
        // (more than the steps when some of a long job's were dropped)
        let lines = log.indices.filter { i in
            let l = log[i]
            guard !l.undone, l.undoes == nil else { return false }
            if revs.contains(l.rev) { return true }
            guard j != nil, l.job == j, first.mark.about == nil, l.rev > first.rev, l.rev < newest else { return false }
            return (l.on ?? project.id) == first.mark.on
        }
        let own = log.last { $0.rev == newest }?.what ?? "", what = lines.count > 1 && j != nil ? jobs.first { $0.id == j }?.title ?? own : own
        let was = shelf
        var line = LogLine(rev: rev + 1, who: who, what: "undo: " + what, undoes: first.rev), undone: Snapshot
        if first.mark.about != nil {
            guard let t = first.turn else { throw gone }
            var p = project
            let again = try p.turn(t)
            undone = Snapshot(Mark(rev: rev + 1, on: first.mark.on, about: again.about, drops: again.drops ? true : nil, puts: again.puts ? true : nil, chain: chain), turn: again)
            line.on = t.about
            project = p
        } else {
            // (what belongs to all timelines can be taken back on another one than it was done on: the edit stays then)
            if let on = steps.last(where: { $0.mark.wide != true })?.mark.on, on != timeline { project.hold(on) }
            let mine = steps.first { $0.mark.on == timeline }, tidied = steps.first(where: \.tidied), named = steps.first { $0.mark.renamed == true }
            var p = project
            if let mine {
                guard let old = mine.project else { throw gone }
                p = old
                (p.id, p.name, p.timelines, p.cloudPhotos) = (project.id, project.name, project.timelines, project.timelines == nil ? old.cloudPhotos : project.cloudPhotos)
            }
            if let named { guard let old = named.project else { throw gone }; p.name = old.name }
            if let tidied {
                guard let s = tidied.shelf else { throw gone }
                if mine == nil { call(&p, from: shelf, to: s) } else { p.eachOther { q in call(&q, from: was, to: s) } }
                shelf = s
            }
            line.touches = p.touches(since: project)
            if let l = lock(brokenBy: nil, from: project, to: p) { throw EditError("locked (\(l.id): \(l.why)), unlock it first") }
            undone = Snapshot(Mark(rev: rev + 1, on: timeline, wide: steps.allSatisfy { $0.mark.wide == true } ? true : nil, renamed: named == nil ? nil : true, chain: chain), project: project, shelf: tidied == nil ? nil : was)
            line.on = timeline
            line.tidied = tidied == nil ? nil : shelf.changes(since: was)
            p.nameByShape(since: project.canvas)
            project = p
        }
        rev += 1
        redoStack.append(Undone(before: undone, note: .init(rev: rev, what: what, lines: lines.map { log[$0].rev })))
        for i in lines { log[i].undone = true }
        log.append(line)
        project.modified = Date()
        nameThings(project)
        // edits of a proposal wait again, and never happen by themselves any more
        for l in lines {
            guard let id = log[l].proposal, let i = proposals.firstIndex(where: { $0.id == id }) else { continue }
            for e in proposals[i].edits.indices where log[l].edits?.contains(proposals[i].edits[e].id) == true {
                proposals[i].edits[e].state = .returned
                returned += Array(proposals[i].edits[e].command.needs)
            }
        }
        return what
    }

    /// Takes back a whole job on every timeline where nothing was done since.
    mutating func undo(job j: String) throws {
        let here = timeline
        var d = self
        for id in project.timelineIDs where d.lastJob(on: id) == j { d.look(at: id); try d.undo() }
        d.look(at: here)
        self = d
    }
    /// Nothing was done since on any timeline it touched.
    func canUndo(job j: String) -> Bool {
        let mine = undoStack.filter { job(at: $0.rev) == j }
        return !mine.isEmpty && mine.allSatisfy { s in
            let on = s.mark.about == nil ? s.mark.on : s.mark.drops == true ? s.mark.about! : timeline
            return lastJob(on: on) == j
        }
    }
    /// The job of the last step on a timeline.
    func lastJob(on id: UUID) -> String? { undoStack.last { $0.shows(on: id) }.flatMap { job(at: $0.rev) } }

    /// The next step forward of a timeline.
    private func nextRedo(_ here: UUID) -> [Int] {
        guard let last = redoStack.lastIndex(where: { $0.before.shows(on: here) || $0.before.mark.about != nil }) else { return [] }
        guard let c = redoStack[last].before.mark.chain else { return [last] }
        return redoStack.indices.filter { redoStack[$0].before.mark.chain == c }.reversed()
    }

    /// Does again what was taken back last, a whole job at once. Only the person does this, so it is their change now.
    @discardableResult
    mutating func redo() throws -> String {
        let take = nextRedo(timeline), here = timeline
        guard !take.isEmpty else { throw EditError("nothing to do again") }
        let what = redoStack[take[0]].note.what
        var d = self
        for i in take { d.redoStack.remove(at: i) }
        let chain = take.count > 1 ? rev + 1 : nil
        for i in take { try d.again(redoStack[i], chain: chain) }
        // (as with the way back: only a timeline that came or went takes the person elsewhere)
        if take.count > 1, !take.contains(where: { redoStack[$0].before.mark.about != nil }) { d.look(at: here) }
        self = d
        return what
    }

    private mutating func again(_ u: Undone, chain: Int?) throws {
        let gone = EditError("this step can't be read any more, so it can't be done again"), m = u.before.mark
        var line = LogLine(rev: rev + 1, who: .person, what: u.note.what)
        if m.about != nil {
            guard let t = u.before.turn else { throw gone }
            var p = project
            let back = try p.turn(t)
            undoStack.append(Snapshot(Mark(rev: rev + 1, on: m.on, about: back.about, drops: back.drops ? true : nil, puts: back.puts ? true : nil, chain: chain), turn: back))
            line.on = t.about
            project = p
        } else {
            if m.wide != true { project.hold(m.on) }
            guard let old = u.before.project, !u.before.tidied || u.before.shelf != nil else { throw gone }
            var p = project
            let was = shelf
            if m.on == timeline {
                p = old
                (p.id, p.name, p.timelines, p.cloudPhotos) = (project.id, project.name, project.timelines, project.timelines == nil ? old.cloudPhotos : project.cloudPhotos)
            }
            if m.renamed == true { p.name = old.name }
            if let l = lock(brokenBy: nil, from: project, to: p) { throw EditError("locked (\(l.id): \(l.why)), unlock it first") }
            undoStack.append(Snapshot(Mark(rev: rev + 1, on: timeline, wide: m.wide, renamed: m.renamed, chain: chain), project: project, shelf: u.before.tidied ? shelf : nil))
            if let s = u.before.shelf {
                if m.on == timeline { p.eachOther { q in call(&q, from: was, to: s) } } else { call(&p, from: was, to: s) }
                line.tidied = s.changes(since: shelf)
                shelf = s
            }
            line.touches = p.touches(since: project)
            line.on = timeline
            // edits of a proposal are accepted again, and wait again when this is taken back
            if u.note.lines.count == 1, let was = log.first(where: { $0.rev == u.note.lines[0] }), let i = proposals.firstIndex(where: { $0.id == was.proposal }) {
                (line.proposal, line.edits, line.parts) = (was.proposal, was.edits, was.parts)
                for e in proposals[i].edits.indices where was.edits?.contains(proposals[i].edits[e].id) == true && proposals[i].edits[e].state == .returned { proposals[i].edits[e].state = .accepted }
            }
            p.nameByShape(since: project.canvas)
            project = p
        }
        trim()
        rev += 1
        log.append(line)
        project.modified = Date()
        nameThings(project)
    }

    /// What the next step back takes back and the next step forward does again (nil: there is none).
    var undoWhat: String? {
        let take = nextUndo(timeline, whole: true)
        guard let k = take.first, let l = log.last(where: { $0.rev == undoStack[k].rev }) else { return nil }
        return take.count > 1 && l.job != nil ? jobs.first { $0.id == l.job }?.title ?? l.what : l.what
    }
    var redoWhat: String? { nextRedo(timeline).first.map { redoStack[$0].note.what } }
    var canUndo: Bool { let here = timeline; return undoStack.contains { $0.shows(on: here) } }
    var canRedo: Bool { !nextRedo(timeline).isEmpty }

    /// The project came back changed from another device. One step back returns this Mac's version.
    mutating func takeChanges(from new: Project) {
        var p = new
        lookAtFirst()
        // (an app that lost them never knew them. Only the Mac takes a timeline out)
        if p.timelines == nil, project.timelines != nil { p.timelines = project.timelines }
        // (what it is made in is picked only on the Mac, too)
        if p.videoSize == nil { p.videoSize = project.videoSize }
        // (the iPhone doesn't move the parts of the video along)
        p.holdParts(since: project)
        let when = p.modified
        do { try become(p, LogLine(rev: 0, who: .elsewhere, what: "changed on another device")) } catch { commit(p, LogLine(rev: 0, who: .elsewhere, what: "changed on another device")) }
        project.modified = when
        listen()
    }

    // MARK: Proposals

    /// Edits laid next to the timeline. They are tried out first: one that can't be done sends the whole proposal back
    /// with the reasons, so its author fixes it.
    mutating func propose(_ title: String, base: Int, _ edits: [(why: String, command: EditCommand)], by: Who) throws -> Proposal {
        guard !edits.isEmpty else { throw EditError("a proposal needs at least one edit") }
        guard base <= rev, base > 0 else { throw EditError("the project is at revision \(rev), there is no \(base). Look at it again") }
        var n = Proposal(id: "p\((proposals.compactMap { Int($0.id.dropFirst()) }.max() ?? 0) + 1)", title: title, by: by, base: base, edits: [], on: timeline)
        var p = project, made: [UUID: String] = [:], halved: [UUID: Int] = [:], did: [(id: String, touches: Set<Touch>)] = [], wrong: [String] = []
        for (k, x) in edits.enumerated() {
            var e = Edit(id: "e\(k + 1)", why: x.why, command: x.command)
            if let c = conflict(e, base: base, in: n) { e.problem = c }
            do {
                // A cut inside a clip leaves two pieces and the name stays with the first. An edit of the whole clip after
                // it would quietly miss the second, so it has to come before.
                if let c = e.command.names.first(where: { halved[$0] != nil }) {
                    throw EditError("\(name(c)) is in two pieces after edit \(halved[c]!), put this edit before it")
                }
                let after = try step(p, e.command)
                let t = after.touches(since: p)
                if case .cut = e.command { for case let .clip(c, .split) in t { halved[c] = k + 1 } }
                e.with = did.filter { d in e.command.needs.contains { need in d.touches.contains { $0.meets(need) } } }.map(\.id)
                    + e.command.names.compactMap { made[$0] }
                e.with = Array(Set(e.with)).sorted { $0.count == $1.count ? $0 < $1 : $0.count < $1.count }
                for id in after.ids.subtracting(p.ids) { made[id] = e.id }
                did.append((e.id, t))
                p = after
            } catch {
                wrong.append("edit \(k + 1): \(e.problem ?? (error as? EditError)?.text ?? error.localizedDescription)")
            }
            n.edits.append(e)
        }
        guard wrong.isEmpty else { throw EditError("nothing was proposed. " + wrong.joined(separator: "; ")) }
        nameThings(p)
        proposals.append(n)
        return n
    }

    /// Someone else changed what this edit stands on, since its author looked. Or an edit that comes after it in the
    /// proposal is done already and changed it: done now, it would mean something else than what was shown.
    private func conflict(_ e: Edit, base: Int, in pr: Proposal) -> String? {
        let needs = e.command.needs
        // (a change taken back since then cancels out; taking back one its author still saw is a change like any other)
        for l in log where l.rev > base && !l.undone && (l.undoes ?? 0) <= base && isHere(l.on) {
            if l.proposal == pr.id {
                let later = pr.edits.drop { $0.id != e.id }.dropFirst()
                if let x = later.first(where: { l.parts?[$0.id]?.contains { t in needs.contains { $0.meets(t) } } == true }) {
                    return "it comes before \(x.id), which is done already: take that back first, or ask for this one again"
                }
            } else if l.touches.contains(where: { t in needs.contains { $0.meets(t) } }) { return "changed since revision \(base): \(l.what)" }
        }
        return nil
    }

    /// These edits of a proposal and everything they make no sense without.
    private func whole(_ pr: Proposal, _ ids: Set<String>) throws -> Set<String> {
        if let no = ids.first(where: { c in !pr.edits.contains { $0.id == c } }) { throw EditError("\(pr.id) has no edit \(no)") }
        var out = ids, more = true
        while more {
            let with = Set(pr.edits.filter { out.contains($0.id) }.flatMap(\.with)).subtracting(out)
            out.formUnion(with)
            more = !with.isEmpty
        }
        return out
    }

    /// The project as it would be with the open edits of a proposal (`only`: just these and those they belong to), and
    /// what stands in the way of the others. Changes nothing. Accepting does exactly this.
    func result(of id: String, only: Set<String>? = nil) throws -> (project: Project, done: [String], problems: [String: String], touches: [String: Set<Touch>]) {
        let pr = try proposal(id), chosen = try only.map { try whole(pr, $0) }
        // (it is about its own timeline, whichever is held now)
        if !isHere(pr.on) {
            var d = self
            guard d.look(at: pr.on ?? project.id) else { throw EditError("the timeline of \(id) isn't there any more") }
            return try d.result(of: id, only: only)
        }
        var p = project, done: [String] = [], problems: [String: String] = [:], touches: [String: Set<Touch>] = [:]
        for e in pr.edits where e.open && chosen?.contains(e.id) ?? true {
            if let c = conflict(e, base: pr.base, in: pr) { problems[e.id] = c; continue }
            if let w = e.with.first(where: { w in !done.contains(w) && pr.edits.first { $0.id == w }?.state != .accepted }) {
                problems[e.id] = "belongs with \(w)"
                continue
            }
            do {
                let n = try step(p, e.command)
                touches[e.id] = n.touches(since: p)
                p = n
                done.append(e.id)
            } catch { problems[e.id] = (error as? EditError)?.text ?? error.localizedDescription }
        }
        return (p, done, problems, touches)
    }

    /// A person takes the open edits of a proposal (nil: all of them), with those they belong to. What can't be done
    /// stays open and says why; it is never written down as accepted.
    /// Only the app's own buttons and keys may call this. There is no tool for it a model could use.
    @discardableResult
    mutating func accept(_ id: String, _ edits: Set<String>? = nil) throws -> (done: [String], problems: [String: String]) {
        try take(id, edits, who: .person)
    }

    /// Edits the app itself measured as clear (see `ClearCuts`), under the person's standing permission.
    mutating func takeClear(_ id: String, _ edits: Set<String>) throws -> [String] {
        let pr = try proposal(id)
        guard !log.contains(where: { $0.rev > pr.base && $0.who != pr.by && !($0.tidied != nil && $0.touches.isEmpty) }) else { return [] }
        var fine = edits.filter { e in
            guard let x = pr.edits.first(where: { $0.id == e }), case .cut = x.command, x.state == .waiting else { return false }
            return !x.command.needs.contains { need in returned.contains { $0.meets(need) } }
        }
        // What stands on an edit the person hasn't decided about waits with it. So does what would stand in the way of one
        // that comes before it.
        while !fine.isEmpty {
            let alone = pr.edits.filter { fine.contains($0.id) && $0.with.contains { w in !fine.contains(w) && pr.edits.first { $0.id == w }?.state != .accepted } }.map(\.id)
            if !alone.isEmpty { fine.subtract(alone); continue }
            let r = try result(of: id, only: fine)
            var earlier: Set<Touch> = [], blocks: [String] = []
            for e in pr.edits {
                if !fine.contains(e.id) { if e.open { earlier.formUnion(e.command.needs) } } else if r.touches[e.id]?.contains(where: { t in earlier.contains { $0.meets(t) } }) == true { blocks.append(e.id) }
            }
            if blocks.isEmpty { break }
            fine.subtract(blocks)
        }
        return fine.isEmpty ? [] : try take(id, fine, who: pr.by).done
    }

    private mutating func take(_ id: String, _ edits: Set<String>?, who: Who) throws -> (done: [String], problems: [String: String]) {
        let pr = try proposal(id), here = timeline
        guard look(at: pr.on ?? project.id) else { throw EditError("the timeline of \(id) isn't there any more") }
        defer { look(at: here) }
        let chosen = try whole(pr, edits ?? Set(pr.edits.filter(\.open).map(\.id)))
        let r = try result(of: id, only: chosen)
        let i = proposals.firstIndex { $0.id == id }!
        for e in proposals[i].edits.indices where chosen.contains(proposals[i].edits[e].id) { proposals[i].edits[e].problem = r.problems[proposals[i].edits[e].id] }
        guard !r.done.isEmpty else { return ([], r.problems) }
        for e in proposals[i].edits.indices where r.done.contains(proposals[i].edits[e].id) { proposals[i].edits[e].state = .accepted }
        commit(r.project, LogLine(rev: 0, who: who, what: "\(pr.title) (\(r.done.count) of \(pr.edits.count))", proposal: id, edits: r.done, parts: r.touches))
        return (r.done, r.problems)
    }

    /// The person doesn't want these (nil: all open ones), and those that belong to them go too.
    mutating func reject(_ id: String, _ edits: Set<String>? = nil) throws {
        let was = try proposal(id)
        try close(id, edits)
        for (a, b) in zip(was.edits, try proposal(id).edits) where a.open && !b.open { returned += Array(a.command.needs) }
    }

    private mutating func close(_ id: String, _ edits: Set<String>?) throws {
        _ = try proposal(id)
        let i = proposals.firstIndex { $0.id == id }!
        var no = edits ?? Set(proposals[i].edits.map(\.id))
        for e in proposals[i].edits where !no.isDisjoint(with: e.with) { no.insert(e.id) }
        for e in proposals[i].edits.indices where no.contains(proposals[i].edits[e].id) && proposals[i].edits[e].open { proposals[i].edits[e].state = .rejected }
    }

    /// Its author takes back what is still open.
    mutating func withdraw(_ id: String, by: Who) throws {
        guard try proposal(id).by == by else { throw EditError("\(id) is not your proposal") }
        try close(id, nil)
    }

    func proposal(_ id: String) throws -> Proposal {
        guard let p = proposals.first(where: { $0.id == id }) else { throw EditError("there is no proposal \(id)") }
        return p
    }

    // MARK: Locks

    /// From now on this stretch of footage plays exactly as it does now, whoever edits. Moving it as a whole in time
    /// (because something before it got shorter) is fine.
    @discardableResult
    mutating func lock(_ media: String, _ from: Double, _ to: Double, why: String) throws -> Lock {
        guard to > from, project.clips.contains(where: { $0.mediaFile == media && $0.inPoint < to && $0.outPoint > from }) else {
            throw EditError("this footage is not on the timeline")
        }
        let l = Lock(id: "k\((locks.compactMap { Int($0.id.dropFirst()) }.max() ?? 0) + 1)", media: media, from: from, to: to, why: why, on: timeline)
        locks.append(l)
        return l
    }

    mutating func unlock(_ id: String) throws {
        guard locks.contains(where: { $0.id == id }) else { throw EditError("there is no lock \(id)") }
        locks.removeAll { $0.id == id }
    }

    private func lock(brokenBy command: EditCommand?, from a: Project, to b: Project) -> Lock? {
        locks.first { l in
            guard isHere(l.on) else { return false }
            // moving the locked clip itself elsewhere is not "something before it got shorter"
            if case let .move(c, _)? = command, a.clips.map(\.id) != b.clips.map(\.id),
               a.clips.contains(where: { $0.id == c && $0.mediaFile == l.media && $0.inPoint < l.to - 0.001 && $0.outPoint > l.from + 0.001 }) { return true }
            return !Held(l.media, l.from, l.to, in: a).same(as: Held(l.media, l.from, l.to, in: b))
        }
    }

    // MARK: Names and words

    private mutating func nameThings(_ p: Project) {
        func give(_ id: UUID, _ letter: String) {
            guard names[id] == nil else { return }
            named[letter, default: 0] += 1
            names[id] = letter + String(named[letter]!)
        }
        for p in p.videos {
            for c in p.clips { give(c.id, "c") }
            for q in p.captionTracks.flatMap(\.cues) { give(q.id, "t") }
            for o in p.overlays { give(o.id, "l") }
            for a in p.audio { give(a.id, "s") }
            for x in p.stacks { give(x.id, "g") }
        }
        for m in p.videos.flatMap(\.clips).map(\.mediaFile) where m != Clip.gapFile && !spoken.contains(where: { $0.media == m }) {
            spoken.append(Spoken(name: "A\((spoken.compactMap { $0.name.hasPrefix("A") ? Int($0.name.dropFirst()) : nil }.max() ?? 0) + 1)", media: m, words: []))
        }
    }

    /// The thing with this short name.
    func id(_ name: String) throws -> UUID {
        guard let id = names.first(where: { $0.value == name })?.key else { throw EditError("there is no \(name)") }
        func has(_ p: Project) -> Bool { p.stacks.contains { $0.id == id } || p.clips.contains { $0.id == id } || p.overlays.contains { $0.id == id } || p.audio.contains { $0.id == id } || p.captionTracks.contains { $0.cues.contains { $0.id == id } } }
        if project.hasMoreTimelines, !has(project), let other = project.timelines?.others.first(where: { has($0.video) }) { throw EditError("\(name) is on another timeline, \"\(other.tab.name)\"") }
        return id
    }

    func name(_ id: UUID) -> String { names[id] ?? "?" }

    func file(_ name: String) throws -> Spoken {
        guard let s = spoken.first(where: { $0.name == name }) else {
            throw EditError("there is no footage \(name), only \(spoken.map(\.name).joined(separator: ", "))")
        }
        return s
    }

    /// Words of files that have none yet, taken from the project's captions.
    mutating func listen() {
        for (media, words) in Spoken.words(from: project) {
            if let k = spoken.firstIndex(where: { $0.media == media }), spoken[k].words.isEmpty { spoken[k].words = words }
        }
    }

    /// The footage of a folder, in the order it was shot: A1, A2 and songs M1, M2. Files the project knows stay as they are
    /// called, so a folder can grow.
    mutating func know(_ found: [Footage.Found]) {
        for x in found where x.file.problem == nil && !spoken.contains(where: { $0.key == x.file.key }) {
            let letter = x.file.kind == .sound && x.file.words.isEmpty ? "M" : "A", n = spoken.compactMap { $0.name.hasPrefix(letter) ? Int($0.name.dropFirst()) : nil }.max() ?? 0
            spoken.append(Spoken(name: letter + String(n + 1), media: Footage.media(x.url, key: x.file.key), words: x.file.words, path: x.url.path, key: x.file.key,
                                 length: x.file.kind == .photo ? StillVideo.length : x.file.length, title: (x.file.name as NSString).deletingPathExtension))
        }
    }

    /// Files the person has in the window's list, on the timeline or not: a model can use them all.
    mutating func know(_ list: [Listed]) {
        listed = Set(list.map(\.media))
        for x in list {
            let k: Int
            if let i = spoken.firstIndex(where: { $0.media == x.media }) { k = i } else {
                let letter = x.sound ? "M" : "A", n = spoken.compactMap { $0.name.hasPrefix(letter) ? Int($0.name.dropFirst()) : nil }.max() ?? 0
                spoken.append(Spoken(name: letter + String(n + 1), media: x.media, words: []))
                k = spoken.count - 1
            }
            // (one that was on the timeline first has only its name)
            if spoken[k].length == nil { spoken[k].length = x.length }
            if spoken[k].title == nil { spoken[k].title = x.title }
            if x.still { spoken[k].still = true }
            if let t = x.taken { spoken[k].taken = t }
        }
    }

    /// What was measured since the project was opened last. Footage from the window then has all that footage from a folder
    /// has. Words the person has already (from captions made in the window) stay as they are, the rest of the file comes
    /// around them.
    @MainActor mutating func measured() {
        for k in spoken.indices where spoken[k].key == nil || (spoken[k].words.isEmpty && !Footage.isSilent(spoken[k])) {
            guard let f = Footage.known(spoken[k]), f.problem == nil else { continue }
            if spoken[k].key == nil {
                spoken[k].key = f.key
                spoken[k].length = spoken[k].length ?? (f.length > 0 ? f.length : nil)
                spoken[k].words = Spoken.whole(spoken[k].words, f.words)
            } else { spoken[k].words = f.words }
        }
    }

    /// Footage that isn't in the video (yet).
    var unused: [Spoken] {
        let used = project.mediaFiles
        return spoken.filter { s in !used.contains(s.media) && !shelf.gone.contains(s.media) && (s.path != nil || listed?.contains(s.media) ?? true) }
    }

    /// The words of a file from a speech model.
    mutating func heard(_ words: [Spoken.Word], in media: String) throws {
        guard let k = spoken.firstIndex(where: { $0.media == media }) else { throw EditError("the project doesn't use this file") }
        spoken[k].words = words.sorted { $0.from < $1.from }
    }

    /// A copy of a project comes with its folders.
    mutating func take(shelf s: Shelf) { shelf = s }

    /// A separate project for a model to work in by itself: the same clips, names, words and locks under a new id.
    func version(by model: String, name: String) -> ProjectDoc {
        var d = self
        d.project.id = UUID()
        d.project.name = name
        d.project.created = Date()
        d.project.modified = Date()
        (d.log, d.proposals, d.returned, d.undoStack, d.fileWas) = ([], [], [], [], nil)
        (d.jobs, d.versions, d.unsaved, d.redoStack) = ([], [], [:], [])
        // (its only timeline is called by the project's id)
        for k in d.locks.indices where d.locks[k].on == nil || d.locks[k].on == project.id { d.locks[k].on = project.timelines == nil ? d.project.id : project.id }
        d.versionOf = project.id
        d.versionBy = model
        return d
    }

    /// For `DocStore`: the steps back come from their own files.
    mutating func restore(undo: [Snapshot], redo: [Undone]) { (undoStack, redoStack) = (undo, redo) }
    mutating func saved() { unsaved = [:] }
}

extension Project {
    /// Everything an edit can name.
    var ids: Set<UUID> { Set(clips.map(\.id) + overlays.map(\.id) + captionTracks.flatMap(\.cues).map(\.id)) }
}

/// A file in the window's list, as the window knows it.
struct Listed {
    var media: String, title: String, length: Double
    var sound = false, still = false
    var taken: Date?
}

/// What is said in one file. The numbers of the words never change, so edits can name them.
struct Spoken: Codable, Equatable {
    struct Word: Codable, Equatable {
        var text: String
        var from: Double   // seconds in the source
        var to: Double
    }

    /// The short name of the footage (A1).
    var name: String
    var media: String
    var words: [Word]
    /// Footage from a folder: where the original lies, its print (see `Footage.key`), its length, what it is called. The
    /// file comes into the Media folder when it is used the first time.
    var path: String?
    var key: String?
    var length: Double?
    var title: String?
    /// A photo (a short film of it lies in the Media folder), and when it was taken.
    var still: Bool?
    var taken: Date?

    /// The words a file has here and those a later listening to all of it found: where some are already, they are right.
    static func whole(_ own: [Word], _ all: [Word]) -> [Word] {
        guard !own.isEmpty else { return all }
        var known: [(from: Double, to: Double)] = []
        for w in own.sorted(by: { $0.from < $1.from }) {
            if let l = known.last, w.from - l.to < 2 { known[known.count - 1].to = max(l.to, w.to) } else { known.append((w.from, w.to)) }
        }
        let rest = all.filter { w in let m = (w.from + w.to) / 2; return !known.contains { m > $0.from - 0.15 && m < $0.to + 0.15 } }
        return (own + rest).sorted { $0.from < $1.from }
    }

    /// Words by file, from the captions made on the timeline: each word goes back to the moment of footage it is on.
    static func words(from p: Project) -> [String: [Word]] {
        guard let c = p.captions else { return [:] }
        let list = c.words.isEmpty ? c.cues.flatMap(\.words) : c.words
        var out: [String: [Word]] = [:]
        for w in list {
            guard let a = p.locate(w.start + 0.001), let b = p.locate(max(w.start + 0.002, w.end - 0.001)), a.id == b.id, b.src > a.src else { continue }
            // the same footage used twice is heard once
            if out[a.media]?.contains(where: { abs($0.from - a.src) < 0.05 && $0.text == w.text }) == true { continue }
            out[a.media, default: []].append(Word(text: w.text, from: a.src, to: b.src))
        }
        return out.mapValues { $0.sorted { $0.from < $1.from } }
    }

    /// The footage of these words, with the silence around them, but for a short breath next to the words that stay.
    func range(_ from: Int, _ to: Int, length: Double, breath: Double = 0.12) throws -> (from: Double, to: Double) {
        guard !words.isEmpty else { throw EditError("\(name) has no transcript yet") }
        guard from >= 1, to <= words.count, from <= to else { throw EditError("\(name) has words 1 to \(words.count), not \(from) to \(to)") }
        let a = words[from - 1], b = words[to - 1]
        let x = from > 1 ? min(words[from - 2].to + breath, a.from) : 0
        let y = to < words.count ? max(words[to].from - breath, b.to) : length
        return (x, max(y, x + EditCommand.shortest))
    }

    /// These words with a small breath on both sides, never into the word next to them.
    func around(_ from: Int, _ to: Int, length: Double) throws -> (from: Double, to: Double) {
        _ = try range(from, to, length: length)
        let a = words[from - 1], b = words[to - 1]
        return (max(from > 1 ? min(words[from - 2].to, a.from) : 0, a.from - 0.15), min(to < words.count ? max(words[to].from, b.to) : length, b.to + 0.2))
    }

    func text(_ from: Int, _ to: Int) -> String { words[(from - 1)...(to - 1)].map(\.text).joined(separator: " ") }
}

extension Project {
    /// Files of the video that can't be read now (see `Reading`). An empty place misses nothing.
    var lost: [String] { Reading.bad(alone.neededFiles).keys.sorted() }
}
