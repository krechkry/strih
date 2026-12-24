import CryptoKit
import Foundation

/// What a connected model may do with one project. A new project is open: the model sees its transcript and pictures and
/// edits by itself, a whole job is one step back and a version is kept before it (Krystof 2026-12-23). The person can
/// close a project, for one model or for all of them. Kept on this Mac and never in the project file.
struct Access: Codable, Equatable {
    enum See: String, Codable, CaseIterable, Comparable {
        case nothing, text, frames
        static func < (a: See, b: See) -> Bool { allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)! }
    }
    enum Trust: String, Codable, CaseIterable {
        /// Everything waits for the person.
        case ask
        /// Cuts of measured silence happen by themselves, the rest waits.
        case clear
        /// It works by itself in a separate version of the project, the original stays as it is.
        case version
        /// It works by itself right in the project.
        case direct
    }
    var see = See.frames
    var trust = Trust.direct
    /// Instead of a model's name: every model nothing was said about.
    static let everyone = "all"
}

/// Opens and saves projects with what belongs to them. The project itself stays where the iPhone app keeps it
/// (`Projects/<id>.json`, the same format), the rest lies in `Edits/<id>/` on this Mac.
@MainActor
final class DocStore {
    let root: URL
    /// What the window has in its list for a project, for a program without it.
    var list: ((UUID) -> [Listed]?)?
    init(root: URL = Folders.support.appendingPathComponent("Edits", isDirectory: true)) {
        self.root = root
        Paths.ensure()
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    private func dir(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }
    private func projectURL(_ id: UUID) -> URL { Paths.projects.appendingPathComponent(id.uuidString + ".json") }

    /// All projects, the newest first.
    func projects() -> [Project] {
        Folders.children(of: Paths.projects).filter { $0.pathExtension == "json" }
            .compactMap { try? ProjectCoder.decode(Project.self, from: Data(contentsOf: $0)) }
            .sorted { $0.modified > $1.modified }
    }

    /// By its whole id, the start of it, or its exact name.
    func find(_ s: String) throws -> Project {
        let all = projects()
        let hits = s.count >= 4 ? all.filter { $0.id.uuidString.lowercased().hasPrefix(s.lowercased()) } : []
        let named = all.filter { $0.name == s }
        guard let p = (hits + named).first else { throw EditError("there is no project \"\(s)\"") }
        guard Set((hits + named).map(\.id)).count == 1 else { throw EditError("more projects match \"\(s)\", use the id") }
        return p
    }

    func add(_ doc: ProjectDoc) throws {
        try save(doc, old: nil)
        if let of = doc.versionOf, let by = doc.versionBy { try JSONEncoder().encode(Origin(of: of, by: by)).write(to: originURL(doc.project.id), options: .atomic) }
    }

    /// Opens a project, lets `body` work with it and saves it. Only one at a time, across processes too (the person's
    /// window and a model's tool). When `body` throws, nothing is saved.
    ///
    /// Long work (listening, measuring, drawing, an export) doesn't belong inside: the person edits meanwhile. Take a copy
    /// with `copy`, work with that, and come back with the edits and the revision they were made on.
    func session<T>(_ id: UUID, _ body: (inout ProjectDoc) async throws -> T) async throws -> T {
        try FileManager.default.createDirectory(at: dir(id), withIntermediateDirectories: true)
        let fd = open(dir(id).appendingPathComponent("lock").path, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else { throw EditError("the project's folder can't be opened") }
        defer { close(fd) }
        var tries = 0
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            tries += 1
            guard tries < 200 else { throw EditError("the project is busy, try again") }
            try await Task.sleep(for: .milliseconds(50))
        }
        defer { flock(fd, LOCK_UN) }
        let (old, stale, kept) = try load(id)
        var doc = old
        if let l = list?(id) { doc.know(l) }
        doc.measured()
        let out = try await body(&doc)
        doc.lookAtFirst()
        // (made by a newer version with something this one doesn't know: writing it would lose that)
        if old.project.videos.contains(where: \.isSealed), doc.rev != old.rev { throw EditError("this project was made in a newer version of BOMBOCUT and uses something this one doesn't know. Here it can only be looked at") }
        // (the window watches this folder: writing what is there already would wake it up again and again)
        if !kept || stale || !doc.isSame(as: old) { try save(doc, old: old, stale: stale) }
        return out
    }

    /// When the project's own file was written last.
    func changed(_ id: UUID) -> Date? { (try? FileManager.default.attributesOfItem(atPath: projectURL(id).path))?[.modificationDate] as? Date }

    /// The project as it is now, to look at.
    func copy(_ id: UUID) async throws -> ProjectDoc { try await session(id) { $0 } }

    /// What was read or written last, as it lies on the disk. A long project takes a while to read, and between two edits
    /// of the same hand nobody changed it: then only the bytes are compared.
    private var last: (id: UUID, file: Data, state: Data, doc: ProjectDoc)?

    private static func print(of file: Data?) -> String? { file.map { SHA256.hash(data: $0).map { String(format: "%02x", $0) }.joined() } }

    /// `stale`: the project's own file is older than the rest and has to be written again. `kept`: what is on the disk is
    /// exactly this.
    private func load(_ id: UUID) throws -> (doc: ProjectDoc, stale: Bool, kept: Bool) {
        guard let data = try? Data(contentsOf: projectURL(id)) else { throw EditError("the project is gone") }
        let last = last?.id == id ? last : nil, p = try last?.file == data ? last!.doc.project : ProjectCoder.decode(Project.self, from: data)
        let state = dir(id).appendingPathComponent("state.json")
        guard let saved = try? Data(contentsOf: state) else { return (ProjectDoc(p), false, false) }
        // (a broken state must not be thrown away quietly: it holds locks and what the person decided)
        var doc: ProjectDoc
        do { doc = try last?.state == saved ? last!.doc : ProjectCoder.decode(ProjectDoc.self, from: saved) } catch { throw EditError("the project's edit history can't be read (\(state.path))") }
        // a step whose file is gone ends the way back (and the way forward): jumping over it would undo two things at once
        let tidied = Set(doc.shelfRevs), marks = Dictionary(doc.marks.map { ($0.rev, $0) }, uniquingKeysWith: { a, _ in a }), only = doc.project.id
        func step(_ rev: Int, _ url: URL) -> ProjectDoc.Snapshot? {
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            func read<T: Codable>(_ u: URL) -> T? { (try? Data(contentsOf: u)).flatMap { try? ProjectCoder.decode(T.self, from: $0) } }
            return ProjectDoc.Snapshot(marks[rev] ?? .init(rev: rev, on: only, wide: tidied.contains(rev) ? true : nil), read: { read(url) }, turn: { read(url) }, shelf: tidied.contains(rev) ? { read(Self.shelfURL(url)) } : nil)
        }
        var undo: [ProjectDoc.Snapshot] = [], redo: [ProjectDoc.Undone] = []
        for rev in doc.undoRevs.reversed() { if let s = step(rev, undoURL(id, rev)) { undo.insert(s, at: 0) } else { break } }
        for n in doc.redoNotes.reversed() { if let s = step(n.rev, redoURL(id, n.rev)) { redo.insert(.init(before: s, note: n), at: 0) } else { break } }
        self.last = (id, p == doc.project ? data : Data(), saved, doc)
        doc.restore(undo: undo, redo: redo)
        guard p != doc.project else { return (doc, false, undo.count == doc.undoRevs.count && redo.count == doc.redoNotes.count) }
        // The app died between writing the two files: the project's file is still the one from before the last save.
        if let was = doc.fileWas, was == Self.print(of: data) { return (doc, true, false) }
        // Otherwise it was changed on another device.
        doc.takeChanges(from: p)
        return (doc, false, false)
    }

    private func undoURL(_ id: UUID, _ rev: Int) -> URL { dir(id).appendingPathComponent("undo", isDirectory: true).appendingPathComponent("\(rev).json") }

    private func redoURL(_ id: UUID, _ rev: Int) -> URL { dir(id).appendingPathComponent("redo", isDirectory: true).appendingPathComponent("\(rev).json") }

    /// The folders of the footage before a step that changed them, next to the project before it.
    private static func shelfURL(_ step: URL) -> URL { step.deletingPathExtension().appendingPathExtension("shelf.json") }

    private func save(_ doc: ProjectDoc, old: ProjectDoc?, stale: Bool = false) throws {
        let id = doc.project.id
        for u in [undoURL(id, 0), redoURL(id, 0)] { try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true) }
        // (what is on disk, not what `old` has: a change that came from the phone is in it, but its step isn't saved yet)
        let had = Set(old?.undoRevs ?? []), has = Set(doc.undoStack.map(\.rev))
        // (the project before the step, or the change of the row of timelines that takes it back)
        func write(_ s: ProjectDoc.Snapshot, _ url: URL) throws {
            if s.mark.about != nil { if let t = s.turn { try ProjectCoder.encode(t).write(to: url, options: .atomic) } } else if let p = s.project { try ProjectCoder.encode(p).write(to: url, options: .atomic) }
        }
        for s in doc.undoStack where !had.contains(s.rev) { try write(s, undoURL(id, s.rev)) }
        let hadRedo = Set(old?.redoNotes.map(\.rev) ?? []), hasRedo = Set(doc.redoStack.map(\.note.rev))
        for u in doc.redoStack where !hadRedo.contains(u.note.rev) { try write(u.before, redoURL(id, u.note.rev)) }
        let hadShelf = Set(old?.shelfRevs ?? [])
        let steps = doc.undoStack.map { ($0, undoURL(id, $0.rev)) } + doc.redoStack.map { ($0.before, redoURL(id, $0.note.rev)) }
        for (s, url) in steps where s.tidied && !hadShelf.contains(s.rev) { if let x = s.shelf { try ProjectCoder.encode(x).write(to: Self.shelfURL(url), options: .atomic) } }
        for (v, p) in doc.unsaved where doc.versions.contains(where: { $0.id == v }) {
            try FileManager.default.createDirectory(at: versionURL(id, v).deletingLastPathComponent(), withIntermediateDirectories: true)
            try ProjectCoder.encode(p).write(to: versionURL(id, v), options: .atomic)
        }
        var d = doc
        d.lookAtFirst()
        d.undoRevs = doc.undoStack.map(\.rev)
        d.redoNotes = doc.redoStack.map(\.note)
        d.marks = steps.map(\.0.mark)
        d.shelfRevs = steps.filter(\.0.tidied).map(\.0.rev)
        // an untouched project's file stays as it is, to the byte
        let changed = old == nil || doc.rev != old!.rev || stale
        if changed { d.fileWas = Self.print(of: try? Data(contentsOf: projectURL(id))) }
        // (versions are in files of their own by now)
        // (both at once: a long project with more timelines takes a while to write down)
        var made = [Result<Data, Error>](repeating: .success(Data()), count: 2)
        made.withUnsafeMutableBufferPointer { b in
            nonisolated(unsafe) let (b, d) = (b, d)
            DispatchQueue.concurrentPerform(iterations: changed ? 2 : 1) { k in b[k] = Result { try k == 0 ? ProjectCoder.encode(d) : ProjectCoder.encode(d.project) } }
        }
        let state = try made[0].get(), file = changed ? try made[1].get() : last?.id == id ? last!.file : Data()
        last = nil
        try state.write(to: dir(id).appendingPathComponent("state.json"), options: .atomic)
        if changed { try file.write(to: projectURL(id), options: .atomic) }
        d.saved()
        d.restore(undo: [], redo: [])
        last = (id, file, state, d)
        for u in had.subtracting(has).map({ undoURL(id, $0) }) + hadRedo.subtracting(hasRedo).map({ redoURL(id, $0) }) {
            try? FileManager.default.removeItem(at: u)
            try? FileManager.default.removeItem(at: Self.shelfURL(u))
        }
        let gone = Set(old?.versions.map(\.id) ?? []).subtracting(doc.versions.map(\.id))
        for v in gone { try? FileManager.default.removeItem(at: versionURL(id, v)) }
    }

    private func versionURL(_ id: UUID, _ v: String) -> URL { dir(id).appendingPathComponent("versions", isDirectory: true).appendingPathComponent(v + ".json") }

    /// The project as a kept version has it.
    func saved(_ v: String, of doc: ProjectDoc) throws -> (ProjectDoc.SavedVersion, Project) {
        guard let s = doc.versions.first(where: { $0.id == v }) else { throw EditError("there is no version \(v)" + (doc.versions.isEmpty ? "" : ", only \(doc.versions.map(\.id).joined(separator: ", "))")) }
        if let p = doc.unsaved[v] { return (s, p) }
        guard let d = try? Data(contentsOf: versionURL(doc.project.id, v)), var p = try? ProjectCoder.decode(Project.self, from: d) else { throw EditError("version \(v) can't be read") }
        p.id = doc.project.id
        return (s, p)
    }

    // MARK: Permissions

    /// A version a model made for itself, and of what.
    private struct Origin: Codable { var of: UUID; var by: String }
    private func originURL(_ id: UUID) -> URL { dir(id).appendingPathComponent("origin.json") }

    private func accessURL(_ id: UUID) -> URL { dir(id).appendingPathComponent("access.json") }

    /// A model's own version is as open to it as the project it came from is now, and never more. (Once that project is
    /// deleted, what the person said about the version counts.)
    func access(_ id: UUID, _ model: String) -> Access {
        let said = (try? JSONDecoder().decode([String: Access].self, from: Data(contentsOf: accessURL(id)))) ?? [:]
        let own = said[model] ?? said[Access.everyone]
        guard let o = try? JSONDecoder().decode(Origin.self, from: Data(contentsOf: originURL(id))), FileManager.default.fileExists(atPath: projectURL(o.of).path) else { return own ?? Access() }
        let from = access(o.of, model)
        guard var a = own else { return from }
        if a.see > from.see { a.see = from.see }
        return a
    }

    /// Only from the person's hands (the app's window, the command line in a terminal). `model`: a name, or `everyone`.
    func allow(_ id: UUID, _ model: String, _ a: Access) throws {
        try FileManager.default.createDirectory(at: dir(id), withIntermediateDirectories: true)
        var all = (try? JSONDecoder().decode([String: Access].self, from: Data(contentsOf: accessURL(id)))) ?? [:]
        all[model] = a
        try JSONEncoder().encode(all).write(to: accessURL(id), options: .atomic)
    }
}
