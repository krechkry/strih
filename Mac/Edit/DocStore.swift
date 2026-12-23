import CryptoKit
import Foundation

/// What a connected model may do with one project. Kept on this Mac and never in the project file: a project that comes
/// from someone else brings no permissions with it. Nothing here: it sees nothing and proposes nothing.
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
    }
    var see = See.nothing
    var trust = Trust.ask
}

/// Opens and saves projects with what belongs to them. The project itself stays where the iPhone app keeps it
/// (`Projects/<id>.json`, the same format), the rest lies in `Edits/<id>/` on this Mac.
@MainActor
final class DocStore {
    let root: URL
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
            .compactMap { try? JSONDecoder().decode(Project.self, from: Data(contentsOf: $0)) }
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
        let (old, stale) = try load(id)
        var doc = old
        let out = try await body(&doc)
        try save(doc, old: old, stale: stale)
        return out
    }

    private static func print(of file: Data?) -> String? { file.map { SHA256.hash(data: $0).map { String(format: "%02x", $0) }.joined() } }

    /// `stale`: the project's own file is older than the rest and has to be written again.
    private func load(_ id: UUID) throws -> (doc: ProjectDoc, stale: Bool) {
        guard let data = try? Data(contentsOf: projectURL(id)) else { throw EditError("the project is gone") }
        let p = try JSONDecoder().decode(Project.self, from: data)
        let state = dir(id).appendingPathComponent("state.json")
        guard let saved = try? Data(contentsOf: state) else { return (ProjectDoc(p), false) }
        // (a broken state must not be thrown away quietly: it holds locks and what the person decided)
        var doc: ProjectDoc
        do { doc = try JSONDecoder().decode(ProjectDoc.self, from: saved) } catch { throw EditError("the project's edit history can't be read (\(state.path))") }
        let undo = doc.undoRevs.compactMap { rev -> ProjectDoc.Snapshot? in
            guard let d = try? Data(contentsOf: undoURL(id, rev)), let p = try? JSONDecoder().decode(Project.self, from: d) else { return nil }
            return ProjectDoc.Snapshot(rev: rev, project: p)
        }
        // a step that can't be read ends the way back: jumping over it would undo two things at once
        doc.restore(undo: Array(undo.reversed().enumerated().prefix { $0.element.rev == doc.undoRevs.reversed()[$0.offset] }.map(\.element).reversed()))
        guard p != doc.project else { return (doc, false) }
        // The app died between writing the two files: the project's file is still the one from before the last save.
        if let was = doc.fileWas, was == Self.print(of: data) { return (doc, true) }
        // Otherwise it was changed on another device.
        doc.takeChanges(from: p)
        return (doc, false)
    }

    private func undoURL(_ id: UUID, _ rev: Int) -> URL { dir(id).appendingPathComponent("undo", isDirectory: true).appendingPathComponent("\(rev).json") }

    private func save(_ doc: ProjectDoc, old: ProjectDoc?, stale: Bool = false) throws {
        let id = doc.project.id, enc = JSONEncoder()
        try FileManager.default.createDirectory(at: undoURL(id, 0).deletingLastPathComponent(), withIntermediateDirectories: true)
        // (what is on disk, not what `old` has: a change that came from the phone is in it, but its step isn't saved yet)
        let had = Set(old?.undoRevs ?? []), has = Set(doc.undoStack.map(\.rev))
        for s in doc.undoStack where !had.contains(s.rev) { try enc.encode(s.project).write(to: undoURL(id, s.rev), options: .atomic) }
        var d = doc
        d.undoRevs = doc.undoStack.map(\.rev)
        // an untouched project's file stays as it is, to the byte
        let write = old == nil || doc.rev != old!.rev || stale
        if write { d.fileWas = Self.print(of: try? Data(contentsOf: projectURL(id))) }
        try enc.encode(d).write(to: dir(id).appendingPathComponent("state.json"), options: .atomic)
        if write { try enc.encode(doc.project).write(to: projectURL(id), options: .atomic) }
        for rev in had.subtracting(has) { try? FileManager.default.removeItem(at: undoURL(id, rev)) }
    }

    // MARK: Permissions

    /// A version a model made for itself, and of what.
    private struct Origin: Codable { var of: UUID; var by: String }
    private func originURL(_ id: UUID) -> URL { dir(id).appendingPathComponent("origin.json") }

    private func accessURL(_ id: UUID) -> URL { dir(id).appendingPathComponent("access.json") }

    /// A model's own version is as open to it as the project it came from is now, and never more. (Once that project is
    /// deleted, what the person said about the version counts.)
    func access(_ id: UUID, _ model: String) -> Access {
        let own = (try? JSONDecoder().decode([String: Access].self, from: Data(contentsOf: accessURL(id))))?[model]
        guard let o = try? JSONDecoder().decode(Origin.self, from: Data(contentsOf: originURL(id))), FileManager.default.fileExists(atPath: projectURL(o.of).path) else { return own ?? Access() }
        let from = access(o.of, model)
        guard var a = own else { return o.by == model ? from : Access() }
        if a.see > from.see { a.see = from.see }
        return a
    }

    /// Only from the person's hands (the app's window, the command line in a terminal).
    func allow(_ id: UUID, _ model: String, _ a: Access) throws {
        try FileManager.default.createDirectory(at: dir(id), withIntermediateDirectories: true)
        var all = (try? JSONDecoder().decode([String: Access].self, from: Data(contentsOf: accessURL(id)))) ?? [:]
        all[model] = a
        try JSONEncoder().encode(all).write(to: accessURL(id), options: .atomic)
    }
}
