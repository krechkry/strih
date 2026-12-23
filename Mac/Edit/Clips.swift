import Foundation

/// A passage of a long talk that a model suggests as a video of its own. The video itself doesn't change: the window marks
/// it in the text, and the person makes a video from it, moves its edges or throws it away.
struct ClipIdea: Codable, Equatable {
    /// Seconds on the timeline.
    var from: Double
    var to: Double
    var name: String
    var why: String?
    /// The model.
    var who: String

    // MARK: Waiting for the window

    static func folder(_ store: DocStore) -> URL { store.root.appendingPathComponent("clips", isDirectory: true) }

    /// Every call is a file of its own, so the model never writes into one the window is just reading.
    static func save(_ list: [ClipIdea], _ project: UUID, _ store: DocStore) throws {
        try FileManager.default.createDirectory(at: folder(store), withIntermediateDirectories: true)
        try JSONEncoder().encode(list).write(to: folder(store).appendingPathComponent("\(project.uuidString)-\(Int(Date().timeIntervalSince1970 * 1000))-\(UUID().uuidString.prefix(4)).json"), options: .atomic)
    }
    static func waiting(_ project: UUID, _ store: DocStore) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder(store), includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix(project.uuidString) && $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
    /// The window takes them over, the oldest first.
    static func take(_ project: UUID, _ store: DocStore) -> [ClipIdea] {
        waiting(project, store).flatMap { u in
            defer { try? FileManager.default.removeItem(at: u) }
            return (try? JSONDecoder().decode([ClipIdea].self, from: Data(contentsOf: u))) ?? []
        }
    }

    // MARK: From a model

    /// Reads what a model sent: numbers of the first and the last word, a name, a reason. All of them or none.
    static func read(_ list: [[String: Any]], _ src: String, _ doc: ProjectDoc, who: String) throws -> [ClipIdea] {
        guard !list.isEmpty, list.count <= 60 else { throw EditError("\"clips\" is a list of 1 to 60 passages") }
        let s = try doc.file(src)
        guard !s.words.isEmpty else { throw EditError("\(s.name) has no transcript yet") }
        return try list.enumerated().map { n, x in
            guard let a = x["from"] as? Int, let b = x["to"] as? Int else { throw EditError("clip \(n + 1): \"from\" and \"to\" are numbers of words") }
            guard a >= 1, a <= b, b <= s.words.count else { throw EditError("clip \(n + 1): \(s.name) has words 1 to \(s.words.count)") }
            guard let name = (x["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { throw EditError("clip \(n + 1): \"name\" is missing") }
            guard let r = place(a...b, s, doc.project) else { throw EditError("clip \(n + 1): words \(a) to \(b) are not in the video") }
            guard r.upperBound - r.lowerBound < (s.words[b - 1].to - s.words[a - 1].from) * 1.5 + 5 else { throw EditError("clip \(n + 1): words \(a) to \(b) are not one after another in the video") }
            let why = (x["why"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return ClipIdea(from: r.lowerBound, to: r.upperBound, name: String(name.prefix(80)), why: why?.isEmpty == false ? why : nil, who: who)
        }
    }

    /// Where these words of the footage are on the timeline. Words cut out of the video are left out.
    static func place(_ r: ClosedRange<Int>, _ s: Spoken, _ p: Project) -> ClosedRange<Double>? {
        let starts = p.clipStarts
        var out: ClosedRange<Double>?
        for w in s.words[(r.lowerBound - 1)...(r.upperBound - 1)] {
            let m = (w.from + w.to) / 2
            guard let i = p.clips.firstIndex(where: { $0.mediaFile == s.media && !$0.isOff && $0.inPoint <= m && m <= $0.outPoint }) else { continue }
            let c = p.clips[i], a = starts[i] + c.retime.local(atSource: max(c.inPoint, w.from)), b = starts[i] + c.retime.local(atSource: min(c.outPoint, w.to))
            out = min(out?.lowerBound ?? a, a, b)...max(out?.upperBound ?? b, a, b)
        }
        return out
    }

    static func text(_ list: [ClipIdea]) -> String {
        list.map { "\"\($0.name)\" \($0.from.short)-\($0.to.short), \(($0.to - $0.from).short) s" + ($0.to - $0.from > 90 ? " (long for a reel)" : $0.to - $0.from < 5 ? " (very short)" : "") }.joined(separator: "\n")
    }
}
