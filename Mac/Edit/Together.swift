import Foundation

/// The person and a model at the same project. The window says what the person has in hand, a model says what it is
/// doing. Both are small files next to the projects' histories, so any process can read them. Nothing here changes a
/// project, and a file left behind by a program that is gone means nothing.

/// What the person has open and picked, written by the window (`write`) whenever it changes.
struct InHand: Codable, Equatable {
    var project: UUID
    /// Seconds on the timeline.
    var playhead: Double
    /// Clips, caption lines, layers and sounds.
    var selected: [UUID] = []
    /// A marked stretch of the timeline, from and to.
    var range: [Double]?
    /// The timeline that is open there.
    var timeline: UUID?
    var at = Date()
    /// The program with the window.
    var pid = getpid()

    static func url(_ store: DocStore) -> URL { store.root.appendingPathComponent("window.json") }

    func write(_ store: DocStore) throws { try JSONEncoder().encode(self).write(to: Self.url(store), options: .atomic) }

    /// What is in hand in a project now, nil when it isn't open in a running window.
    static func now(_ id: UUID, _ store: DocStore) -> InHand? {
        guard let d = try? Data(contentsOf: url(store)), let h = try? JSONDecoder().decode(InHand.self, from: d), h.project == id, Running.is(h.pid) else { return nil }
        return h
    }

    /// For a model. Names of things that are gone are left out.
    func text(_ doc: ProjectDoc) -> String {
        let names = selected.compactMap { doc.names[$0] }
        let there = timeline.flatMap { doc.project.tab($0) }, open = doc.project.hasMoreTimelines ? there.map { " on the timeline \"\($0.name)\"" } ?? "" : ""
        var out = "The person has this project open\(open), playhead at \(playhead.short) s"
        if let r = range, r.count == 2 { out += ", marked \(r[0].short)-\(r[1].short) s" }
        return out + ", selected: " + (names.isEmpty ? "nothing" : names.joined(separator: ", "))
    }
    /// The marked stretch.
    var marked: ClosedRange<Double>? { stretch }
    /// The same, when it is a stretch of the timeline `doc` holds.
    func marked(on doc: ProjectDoc) -> ClosedRange<Double>? { timeline == nil || timeline == doc.timeline ? stretch : nil }
    private var stretch: ClosedRange<Double>? { range.flatMap { $0.count == 2 && $0[0] < $0[1] ? $0[0]...$0[1] : nil } }
}

/// What a connected model is doing, for the window. One file for a model and project, the newest thing it did.
struct Activity: Codable, Equatable {
    var who: String
    var project: UUID?
    /// The tool: look, edit, export...
    var tool: String
    /// The job or the title of the edit, in the words of the model; for others nil.
    var what: String?
    var since = Date()
    /// How far it is (0 to 1), and with what (a file).
    var done: Double?
    var note: String?
    /// When it ended, nil while it runs.
    var ended: Date?
    var pid = getpid()

    var isRunning: Bool { ended == nil && Running.is(pid) }

    private static func folder(_ store: DocStore) -> URL { store.root.appendingPathComponent("activity", isDirectory: true) }

    /// What all models did last, the newest first.
    @MainActor
    static func all(_ store: DocStore) -> [Activity] {
        Folders.children(of: folder(store)).compactMap { try? JSONDecoder().decode(Activity.self, from: Data(contentsOf: $0)) }
            .sorted { ($0.ended ?? .distantFuture, $0.since) > ($1.ended ?? .distantFuture, $1.since) }
    }

    /// Runs `body` and lets the window know. It must never get in the way: when the file can't be written, nothing happens.
    @MainActor
    static func during<T>(_ a: Activity, _ store: DocStore, _ body: (_ at: @escaping @Sendable (Double?, String?) -> Void) async throws -> T) async throws -> T {
        let name = "\(a.who) \(a.project?.uuidString.prefix(8) ?? "")".map { $0.isLetter || $0.isNumber ? String($0) : "-" }.joined()
        let url = folder(store).appendingPathComponent(String(name.prefix(80)) + ".json"), file = Writer(url, a)
        try? FileManager.default.createDirectory(at: folder(store), withIntermediateDirectories: true)
        for old in Folders.children(of: folder(store)) {
            let t = (try? old.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let t, t < Date(timeIntervalSinceNow: -86_400) { try? FileManager.default.removeItem(at: old) }
        }
        file.write { _ in }
        writers.append(file)
        defer {
            file.write { $0.ended = Date() }
            writers.removeAll { $0 === file }
            // (another call of the same model still runs here)
            writers.last { $0.url == url }?.write { _ in }
        }
        return try await body { done, note in file.progress(done, note) }
    }

    @MainActor private static var writers: [Writer] = []

    /// (an export reports from its own queue, many times a second)
    private final class Writer: @unchecked Sendable {
        let url: URL
        private let lock = NSLock()
        private var a: Activity, last = Date.distantPast

        init(_ url: URL, _ a: Activity) { (self.url, self.a) = (url, a) }

        func write(_ change: (inout Activity) -> Void) {
            lock.withLock {
                change(&a)
                last = Date()
                try? JSONEncoder().encode(a).write(to: url, options: .atomic)
            }
        }

        func progress(_ done: Double?, _ note: String?) {
            lock.withLock {
                guard a.ended == nil else { return }
                (a.done, a.note) = (done ?? a.done, note ?? a.note)
                guard Date().timeIntervalSince(last) > 0.4 else { return }
                last = Date()
                try? JSONEncoder().encode(a).write(to: url, options: .atomic)
            }
        }
    }
}

enum Running {
    /// A program with this number lives (one this program may not touch does too).
    static func `is`(_ pid: Int32) -> Bool { pid > 0 && (kill(pid, 0) == 0 || errno == EPERM) }
}
