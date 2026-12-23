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
    /// What a person took back after a model did it: never done by itself again.
    private(set) var returned: [Touch] = []
    /// This project is a model's own version of another one: there it edits directly.
    var versionOf: UUID?
    var versionBy: String?

    /// The project before each change that can still be taken back. Kept in separate files, see `DocStore`.
    private(set) var undoStack: [Snapshot] = []
    static let undoLimit = 100
    /// The revisions `undoStack` has steps for, as saved.
    var undoRevs: [Int] = []

    struct Snapshot { var rev: Int; var project: Project }

    struct LogLine: Codable {
        var rev: Int
        var who: Who
        var what: String
        var at = Date()
        var proposal: String?
        var edits: [String]?
        var touches: Set<Touch> = []
        /// Taken back since.
        var undone = false
        /// This line is an undo of that revision.
        var undoes: Int?
    }

    struct Lock: Codable, Equatable {
        var id: String
        var media: String
        var from: Double
        var to: Double
        var why: String
    }

    struct Edit: Codable {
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

    struct Proposal: Codable {
        var id: String
        var title: String
        var by: Who
        /// The revision its author was looking at.
        var base: Int
        var edits: [Edit]
        var open: Bool { edits.contains(where: \.open) }
    }

    enum CodingKeys: String, CodingKey {
        case project, rev, log, proposals, locks, names, named, spoken, returned, versionOf, versionBy, undoRevs
    }

    init(_ p: Project) {
        project = p
        nameThings(p)
        listen()
    }

    // MARK: Changing

    /// Several edits as one: all of them or none, one step back. For the person's own hands (and a model in its own
    /// version, see `Assistant`).
    mutating func perform(_ commands: [EditCommand], what: String, who: Who = .person) throws {
        if case let .model(m) = who, versionBy != m { throw EditError("a model edits directly only in its own version, here it can propose") }
        var p = project
        for c in commands { p = try step(p, c) }
        commit(p, LogLine(rev: 0, who: who, what: what))
    }

    /// One edit on a project, with the locks watched.
    private func step(_ p: Project, _ c: EditCommand) throws -> Project {
        var n = p
        try n.apply(c)
        if let l = lock(hitBy: n.touches(since: p), of: c, from: p, to: n) { throw EditError("locked by the person (\(l.id): \(l.why)), leave this part as it is") }
        return n
    }

    private mutating func commit(_ p: Project, _ line: LogLine) {
        var line = line
        undoStack.append(Snapshot(rev: rev + 1, project: project))
        if undoStack.count > Self.undoLimit { undoStack.removeFirst(undoStack.count - Self.undoLimit) }
        if line.touches.isEmpty { line.touches = p.touches(since: project) }
        rev += 1
        line.rev = rev
        log.append(line)
        project = p
        project.modified = Date()
        nameThings(project)
    }

    /// Takes back the last change, whoever made it. A model can only take back its own.
    @discardableResult
    mutating func undo(who: Who = .person) throws -> String {
        guard let last = undoStack.last, let k = log.lastIndex(where: { $0.rev == last.rev }) else { throw EditError("nothing to undo") }
        if who != .person, log[k].who != who { throw EditError("the last change is not yours, only the person can take it back") }
        let touched = last.project.touches(since: project)
        if let l = lock(hitBy: touched, of: nil, from: project, to: last.project) { throw EditError("locked (\(l.id): \(l.why)), unlock it first") }
        undoStack.removeLast()
        rev += 1
        log[k].undone = true
        log.append(LogLine(rev: rev, who: who, what: "undo: " + log[k].what, touches: touched, undoes: last.rev))
        project = last.project
        project.modified = Date()
        nameThings(project)
        // edits of a proposal wait again, and never happen by themselves any more
        if let id = log[k].proposal, let i = proposals.firstIndex(where: { $0.id == id }) {
            for e in proposals[i].edits.indices where log[k].edits?.contains(proposals[i].edits[e].id) == true {
                proposals[i].edits[e].state = .returned
                returned += Array(proposals[i].edits[e].command.needs)
            }
        }
        return log[k].what
    }

    /// The project came back changed from another device. One step back returns this Mac's version.
    mutating func takeChanges(from p: Project) {
        let touched = p.touches(since: project)
        let when = p.modified
        commit(p, LogLine(rev: 0, who: .elsewhere, what: "changed on another device", touches: touched))
        project.modified = when
        listen()
    }

    // MARK: Proposals

    /// Edits laid next to the timeline. They are tried out first: one that can't be done sends the whole proposal back
    /// with the reasons, so its author fixes it.
    mutating func propose(_ title: String, base: Int, _ edits: [(why: String, command: EditCommand)], by: Who) throws -> Proposal {
        guard !edits.isEmpty else { throw EditError("a proposal needs at least one edit") }
        guard base <= rev, base > 0 else { throw EditError("the project is at revision \(rev), there is no \(base). Look at it again") }
        var n = Proposal(id: "p\((proposals.compactMap { Int($0.id.dropFirst()) }.max() ?? 0) + 1)", title: title, by: by, base: base, edits: [])
        var p = project, made: [UUID: String] = [:], halved: [UUID: Int] = [:], did: [(id: String, touches: Set<Touch>)] = [], wrong: [String] = []
        for (k, x) in edits.enumerated() {
            var e = Edit(id: "e\(k + 1)", why: x.why, command: x.command)
            if let c = conflict(e, base: base, proposal: n.id) { e.problem = c }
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

    /// Someone else changed what this edit stands on, since its author looked.
    private func conflict(_ e: Edit, base: Int, proposal: String) -> String? {
        let needs = e.command.needs
        // (a change taken back since then cancels out; taking back one its author still saw is a change like any other)
        for l in log where l.rev > base && !l.undone && (l.undoes ?? 0) <= base && l.proposal != proposal {
            if l.touches.contains(where: { t in needs.contains { $0.meets(t) } }) { return "changed since revision \(base): \(l.what)" }
        }
        return nil
    }

    /// The project as it would be with the open edits of a proposal (`only`: just these), and what stands in the way of
    /// the others. Changes nothing.
    func result(of id: String, only: Set<String>? = nil) throws -> (project: Project, done: [String], problems: [String: String]) {
        let pr = try proposal(id)
        var p = project, done: [String] = [], problems: [String: String] = [:]
        for e in pr.edits where e.open && only?.contains(e.id) ?? true {
            if let c = conflict(e, base: pr.base, proposal: id) { problems[e.id] = c; continue }
            if let w = e.with.first(where: { w in !done.contains(w) && pr.edits.first { $0.id == w }?.state != .accepted }) {
                problems[e.id] = "belongs with \(w)"
                continue
            }
            do {
                p = try step(p, e.command)
                done.append(e.id)
            } catch { problems[e.id] = (error as? EditError)?.text ?? error.localizedDescription }
        }
        return (p, done, problems)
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
        guard !log.contains(where: { $0.rev > pr.base && $0.who != pr.by }) else { return [] }
        let fine = edits.filter { e in
            guard let x = pr.edits.first(where: { $0.id == e }), case .cut = x.command, x.state == .waiting else { return false }
            return !x.command.needs.contains { need in returned.contains { $0.meets(need) } }
        }
        return fine.isEmpty ? [] : try take(id, fine, who: pr.by).done
    }

    private mutating func take(_ id: String, _ edits: Set<String>?, who: Who) throws -> (done: [String], problems: [String: String]) {
        let pr = try proposal(id)
        var chosen = edits ?? Set(pr.edits.filter(\.open).map(\.id))
        if let no = chosen.first(where: { c in !pr.edits.contains { $0.id == c } }) { throw EditError("\(id) has no edit \(no)") }
        var more = true
        while more {
            let with = Set(pr.edits.filter { chosen.contains($0.id) }.flatMap(\.with)).subtracting(chosen)
            chosen.formUnion(with)
            more = !with.isEmpty
        }
        let r = try result(of: id, only: chosen)
        let i = proposals.firstIndex { $0.id == id }!
        for e in proposals[i].edits.indices where chosen.contains(proposals[i].edits[e].id) { proposals[i].edits[e].problem = r.problems[proposals[i].edits[e].id] }
        guard !r.done.isEmpty else { return ([], r.problems) }
        for e in proposals[i].edits.indices where r.done.contains(proposals[i].edits[e].id) { proposals[i].edits[e].state = .accepted }
        commit(r.project, LogLine(rev: 0, who: who, what: "\(pr.title) (\(r.done.count) of \(pr.edits.count))", proposal: id, edits: r.done))
        return (r.done, r.problems)
    }

    /// The person doesn't want these (nil: all open ones), and those that belong to them go too.
    mutating func reject(_ id: String, _ edits: Set<String>? = nil) throws {
        _ = try proposal(id)
        let i = proposals.firstIndex { $0.id == id }!
        var no = edits ?? Set(proposals[i].edits.map(\.id))
        for e in proposals[i].edits where !no.isDisjoint(with: e.with) { no.insert(e.id) }
        for e in proposals[i].edits.indices where no.contains(proposals[i].edits[e].id) && proposals[i].edits[e].open { proposals[i].edits[e].state = .rejected }
    }

    /// Its author takes back what is still open.
    mutating func withdraw(_ id: String, by: Who) throws {
        guard try proposal(id).by == by else { throw EditError("\(id) is not your proposal") }
        try reject(id)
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
        let l = Lock(id: "k\((locks.compactMap { Int($0.id.dropFirst()) }.max() ?? 0) + 1)", media: media, from: from, to: to, why: why)
        locks.append(l)
        return l
    }

    mutating func unlock(_ id: String) throws {
        guard locks.contains(where: { $0.id == id }) else { throw EditError("there is no lock \(id)") }
        locks.removeAll { $0.id == id }
    }

    private func lock(hitBy touches: Set<Touch>, of command: EditCommand?, from a: Project, to b: Project) -> Lock? {
        guard !locks.isEmpty else { return nil }
        func holds(_ l: Lock, _ clip: UUID) -> Bool {
            [a, b].contains { $0.clips.contains { $0.id == clip && $0.mediaFile == l.media && $0.inPoint < l.to - 0.001 && $0.outPoint > l.from + 0.001 } }
        }
        func holds(_ l: Lock, at t: Double?, in p: Project) -> Bool {
            guard let t, let x = p.locate(t) else { return false }
            return x.media == l.media && x.src >= l.from - 0.001 && x.src <= l.to + 0.001
        }
        /// The words of a caption line over the locked part (a cut next to it may shorten the rest of the line).
        func said(_ l: Lock, _ line: UUID, _ p: Project) -> [String] {
            guard let q = p.captionTracks.flatMap(\.cues).first(where: { $0.id == line }) else { return [] }
            let words = q.words.isEmpty ? [CaptionWord(text: q.text, start: q.start, end: q.end)] : q.words
            return words.filter { holds(l, at: ($0.start + $0.end) / 2, in: p) }.map { $0.text + (q.disabled == true ? " off" : "") }
        }
        return locks.first { l in
            if case let .move(c, _)? = command, holds(l, c) { return true }
            return touches.contains { t in
                switch t {
                case let .footage(m, x, y): m == l.media && x < l.to - 0.001 && y > l.from + 0.001
                case let .clip(c, part): [.volume, .speed, .off, .look].contains(part) && holds(l, c)
                case let .line(id): said(l, id, a) != said(l, id, b)
                case let .layer(id): [a, b].contains { p in holds(l, at: p.overlays.first { $0.id == id }.map { $0.start + 0.001 }, in: p) }
                case let .sound(id): [a, b].contains { p in holds(l, at: p.audio.first { $0.id == id }.map { $0.start + 0.001 }, in: p) }
                case .project: false
                }
            }
        }
    }

    // MARK: Names and words

    private mutating func nameThings(_ p: Project) {
        func give(_ id: UUID, _ letter: String) {
            guard names[id] == nil else { return }
            named[letter, default: 0] += 1
            names[id] = letter + String(named[letter]!)
        }
        for c in p.clips { give(c.id, "c") }
        for q in p.captionTracks.flatMap(\.cues) { give(q.id, "t") }
        for o in p.overlays { give(o.id, "l") }
        for a in p.audio { give(a.id, "s") }
        for m in p.clips.map(\.mediaFile) where !spoken.contains(where: { $0.media == m }) {
            spoken.append(Spoken(name: "A\(spoken.count + 1)", media: m, words: []))
        }
    }

    /// The thing with this short name.
    func id(_ name: String) throws -> UUID {
        guard let id = names.first(where: { $0.value == name })?.key else { throw EditError("there is no \(name)") }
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

    /// The words of a file from a speech model.
    mutating func heard(_ words: [Spoken.Word], in media: String) throws {
        guard let k = spoken.firstIndex(where: { $0.media == media }) else { throw EditError("the project doesn't use this file") }
        spoken[k].words = words.sorted { $0.from < $1.from }
    }

    /// A separate project for a model to work in by itself: the same clips, names, words and locks under a new id.
    func version(by model: String, name: String) -> ProjectDoc {
        var d = self
        d.project.id = UUID()
        d.project.name = name
        d.project.created = Date()
        d.project.modified = Date()
        (d.log, d.proposals, d.returned, d.undoStack) = ([], [], [], [])
        d.versionOf = project.id
        d.versionBy = model
        return d
    }

    /// For `DocStore`: the steps back come from their own files.
    mutating func restore(undo: [Snapshot]) { undoStack = undo }
}

extension Project {
    /// Everything an edit can name.
    var ids: Set<UUID> { Set(clips.map(\.id) + overlays.map(\.id) + captionTracks.flatMap(\.cues).map(\.id)) }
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

    func text(_ from: Int, _ to: Int) -> String { words[(from - 1)...(to - 1)].map(\.text).joined(separator: " ") }
}
