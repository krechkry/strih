import Foundation

/// A model asks to be let into a folder. It only writes the question down, next to the projects' histories: the window
/// shows it and the person decides there, with one click. A model can't answer, and nothing here opens a folder.
struct FolderAsk: Codable, Equatable, Identifiable {
    enum Answer: String, Codable { case yes, no }

    var id = UUID()
    var who: String
    /// What the model said: a path, or only a name.
    var folder: String
    var at = Date()
    var pid = getpid()
    /// The window has it on the screen.
    var shown = false
    var answer: Answer?
    /// The folder the person really let it into (they can choose another one).
    var gave: String?

    var isPath: Bool { folder.hasPrefix("/") }
    var isOpen: Bool { answer == nil && Running.is(pid) && at > Date(timeIntervalSinceNow: -900) }

    /// How long a model waits for the click before it says that the question is in the window.
    @MainActor static var limit = 28.0

    static func folder(_ store: DocStore) -> URL { store.root.appendingPathComponent("asks", isDirectory: true) }
    private static func url(_ id: UUID, _ store: DocStore) -> URL { folder(store).appendingPathComponent(id.uuidString + ".json") }

    @MainActor
    static func all(_ store: DocStore) -> [FolderAsk] {
        Folders.children(of: folder(store)).compactMap { try? JSONDecoder().decode(FolderAsk.self, from: Data(contentsOf: $0)) }.sorted { $0.at < $1.at }
    }

    @MainActor
    func write(_ store: DocStore) throws {
        try FileManager.default.createDirectory(at: Self.folder(store), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: Self.url(id, store), options: .atomic)
    }

    /// What the person gave lately when asked for this folder, wherever it is.
    @MainActor
    static func gave(_ folder: String, _ store: DocStore) -> String? {
        let name = String(long(folder).filter { !$0.isNewline }.prefix(500))
        return all(store).last { $0.folder == name && $0.answer == .yes && $0.at > Date(timeIntervalSinceNow: -86_400) }?.gave
    }

    /// Puts the question in the window and waits a while for the click. Gives where the person let it in.
    @MainActor
    static func ask(_ folder: String, who: String, _ store: DocStore) async throws -> URL {
        let name = String(long(folder).filter { !$0.isNewline }.prefix(500))
        try narrow(name)
        let before = all(store)
        for old in before where old.at < Date(timeIntervalSinceNow: -86_400) { try? FileManager.default.removeItem(at: url(old.id, store)) }
        // (no means no: it isn't asked again and again)
        if before.contains(where: { $0.folder == name && $0.answer == .no && $0.at > Date(timeIntervalSinceNow: -3600) }) {
            throw EditError("the person said no to this folder. Don't ask again, go on without it. They can add it themselves in the Bombocut window: Settings, Claude")
        }
        var a = before.last { $0.folder == name && $0.isOpen && $0.pid == getpid() } ?? FolderAsk(who: String(who.prefix(40)), folder: name)
        try a.write(store)
        let start = Date()
        while Date().timeIntervalSince(start) < limit, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(150))
            guard let now = (try? Data(contentsOf: url(a.id, store))).flatMap({ try? JSONDecoder().decode(FolderAsk.self, from: $0) }) else { break }
            a = now
            if a.answer == .no { throw EditError("the person said no to this folder. Don't ask again, go on without it") }
            if a.answer == .yes, let g = a.gave { return URL(fileURLWithPath: g, isDirectory: true) }
            // nobody shows it: the window isn't open
            if !a.shown, Date().timeIntervalSince(start) > 3 { break }
        }
        throw EditError(a.shown
            ? "the question whether to let you into \"\(name)\" is in the Bombocut window, the person hasn't answered yet. Tell them to click Let in there (in Czech: Pustit), then call the same thing again"
            : "you may not look into \"\(name)\" yet and the Bombocut window isn't open. Tell the person to open Bombocut, the question with a button is there, and then call the same thing again. Footage dropped into the window needs no folder at all: that is storyboard with project")
    }

    /// The person's own home, also in the sandbox (there the system says the app's folder).
    nonisolated static let home = getpwuid(getuid()).flatMap { $0.pointee.pw_dir }.map { String(cString: $0) } ?? NSHomeDirectory()
    nonisolated static func long(_ path: String) -> String { path == "~" || path.hasPrefix("~/") ? home + path.dropFirst() : path }
    /// "~/Movies/Klub", for the person.
    var place: String { folder.hasPrefix(Self.home + "/") ? "~" + folder.dropFirst(Self.home.count) : folder }

    /// A folder with footage, not a whole disk or the person's whole home.
    private static func narrow(_ path: String) throws {
        guard path.hasPrefix("/") else { return }
        let parts = URL(fileURLWithPath: path).standardizedFileURL.pathComponents.filter { $0 != "/" }
        let wide = parts.isEmpty || (parts.count == 1) || (parts[0] == "Users" && parts.count < 3) || (parts[0] == "Volumes" && parts.count < 2) || ["System", "Library", "private", "usr", "bin", "etc"].contains(parts[0]) || (parts.count >= 3 && parts[0] == "Users" && (parts[2] == "Library" || parts[2].hasPrefix(".")))
        if wide { throw EditError("\"\(path)\" is too much, ask for the folder with the footage itself") }
    }
}
