import Foundation

/// What a connected model may do with one project. Kept on this Mac and never in the project file: a project that comes
/// from someone else brings no permissions with it. Nothing here: it sees nothing and proposes nothing.
struct Access: Codable, Equatable {
    enum See: String, Codable, CaseIterable { case nothing, text, frames }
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

    func add(_ doc: ProjectDoc) throws { try save(doc, old: nil) }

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
        let old = try load(id)
        var doc = old
        let out = try await body(&doc)
        try save(doc, old: old)
        return out
    }

    private func load(_ id: UUID) throws -> ProjectDoc {
        guard let data = try? Data(contentsOf: projectURL(id)) else { throw EditError("the project is gone") }
        let p = try JSONDecoder().decode(Project.self, from: data)
        let state = dir(id).appendingPathComponent("state.json")
        guard let saved = try? Data(contentsOf: state) else { return ProjectDoc(p) }
        // (a broken state must not be thrown away quietly: it holds locks and what the person decided)
        var doc: ProjectDoc
        do { doc = try JSONDecoder().decode(ProjectDoc.self, from: saved) } catch { throw EditError("the project's edit history can't be read (\(state.path))") }
        let undo = doc.undoRevs.compactMap { rev -> ProjectDoc.Snapshot? in
            guard let d = try? Data(contentsOf: undoURL(id, rev)), let p = try? JSONDecoder().decode(Project.self, from: d) else { return nil }
            return ProjectDoc.Snapshot(rev: rev, project: p)
        }
        // a step that can't be read ends the way back: jumping over it would undo two things at once
        doc.restore(undo: Array(undo.reversed().enumerated().prefix { $0.element.rev == doc.undoRevs.reversed()[$0.offset] }.map(\.element).reversed()))
        // The project file differs from what this Mac wrote last: it was changed on another device. (Unless the app died
        // between writing the two files, then the file holds the step before.)
        if p != doc.project, p != doc.undoStack.last?.project { doc.takeChanges(from: p) }
        return doc
    }

    private func undoURL(_ id: UUID, _ rev: Int) -> URL { dir(id).appendingPathComponent("undo", isDirectory: true).appendingPathComponent("\(rev).json") }

    private func save(_ doc: ProjectDoc, old: ProjectDoc?) throws {
        let id = doc.project.id, enc = JSONEncoder()
        try FileManager.default.createDirectory(at: undoURL(id, 0).deletingLastPathComponent(), withIntermediateDirectories: true)
        let had = Set(old?.undoStack.map(\.rev) ?? []), has = Set(doc.undoStack.map(\.rev))
        for s in doc.undoStack where !had.contains(s.rev) { try enc.encode(s.project).write(to: undoURL(id, s.rev), options: .atomic) }
        var d = doc
        d.undoRevs = doc.undoStack.map(\.rev)
        try enc.encode(d).write(to: dir(id).appendingPathComponent("state.json"), options: .atomic)
        // an untouched project's file stays as it is, to the byte
        if old == nil || doc.rev != old!.rev { try enc.encode(doc.project).write(to: projectURL(id), options: .atomic) }
        for rev in had.subtracting(has) { try? FileManager.default.removeItem(at: undoURL(id, rev)) }
    }

    // MARK: Permissions

    private func accessURL(_ id: UUID) -> URL { dir(id).appendingPathComponent("access.json") }

    func access(_ id: UUID, _ model: String) -> Access {
        guard let d = try? Data(contentsOf: accessURL(id)), let all = try? JSONDecoder().decode([String: Access].self, from: d) else { return Access() }
        return all[model] ?? Access()
    }

    /// Only from the person's hands (the app's window, the command line in a terminal).
    func allow(_ id: UUID, _ model: String, _ a: Access) throws {
        try FileManager.default.createDirectory(at: dir(id), withIntermediateDirectories: true)
        var all = (try? JSONDecoder().decode([String: Access].self, from: Data(contentsOf: accessURL(id)))) ?? [:]
        all[model] = a
        try JSONEncoder().encode(all).write(to: accessURL(id), options: .atomic)
    }
}
