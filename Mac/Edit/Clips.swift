import Foundation

/// A piece of footage. Marks in the text of an interview hold on to it, not to the time in the video, which moves with every cut.
struct Heard: Codable, Hashable {
    var media: String
    /// Seconds of the footage.
    var from: Double
    var to: Double
    /// The clip it was marked on, for footage used more than once.
    var clip: UUID?

    /// The footage under this part of the timeline.
    static func under(_ r: ClosedRange<Double>, _ p: Project) -> [Heard] {
        let starts = p.clipStarts
        return p.clips.indices.compactMap { i in
            let c = p.clips[i], a = max(0, r.lowerBound - starts[i]), b = min(c.duration, r.upperBound - starts[i])
            guard !c.isGap, b - a > 0.02 else { return nil }
            let x = c.retime.source(atLocal: a), y = c.retime.source(atLocal: b)
            return Heard(media: c.mediaFile, from: min(x, y), to: max(x, y), clip: c.id)
        }
    }

    /// Where it is on the timeline now. What was cut out is left out; when the rest is in more places, the longest one counts.
    /// `off`: clips switched off count too.
    static func place(_ list: [Heard], _ p: Project, off: Bool = false) -> ClosedRange<Double>? {
        let starts = p.clipStarts
        var parts: [(from: Double, to: Double, own: Bool)] = []
        for (i, c) in p.clips.enumerated() where !c.isGap && (off || !c.isOff) {
            for h in list where h.media == c.mediaFile {
                let a = max(h.from, c.inPoint), b = min(h.to, c.outPoint)
                guard b - a > 0.02 else { continue }
                let x = starts[i] + c.retime.local(atSource: a), y = starts[i] + c.retime.local(atSource: b)
                parts.append((min(x, y), max(x, y), h.clip == c.id))
            }
        }
        // (a short picture put in between doesn't make it two places)
        var best: ClosedRange<Double>?, most = 0.0, from = 0.0, to = -100.0, sum = 0.0
        for q in parts.sorted(by: { $0.from < $1.from }) {
            if q.from - to > 5 { (from, sum) = (q.from, 0) }
            to = max(to, q.to)
            sum += (q.to - q.from) * (q.own ? 2 : 1)
            if sum > most { (most, best) = (sum, from...to) }
        }
        return best
    }
}

/// A passage of a long talk that a model suggests as a video of its own. The video itself doesn't change: the window marks
/// it in the text, and the person makes a video from it, moves its edges or throws it away.
struct ClipIdea: Codable, Equatable {
    var at: Heard
    var name: String
    var why: String?
    /// The model.
    var who: String

    // MARK: Waiting for the window

    /// With the project's other things, so they go when the project does.
    static func folder(_ project: UUID, _ store: DocStore) -> URL {
        store.root.appendingPathComponent(project.uuidString, isDirectory: true).appendingPathComponent("clips", isDirectory: true)
    }
    /// Every call is a file of its own, so the model never writes into one the window is just reading.
    static func save(_ list: [ClipIdea], _ project: UUID, _ store: DocStore) throws {
        let f = folder(project, store), name = "\(Int(Date().timeIntervalSince1970 * 1000))-\(UUID().uuidString.prefix(4)).json"
        try FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
        try JSONEncoder().encode(list).write(to: f.appendingPathComponent(name), options: .atomic)
    }
    static func waiting(_ project: UUID, _ store: DocStore) -> [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(at: folder(project, store), includingPropertiesForKeys: nil)) ?? []
        return all.filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
    /// The window takes them over, the oldest first. A file it can't read is put aside, not thrown away.
    static func take(_ project: UUID, _ store: DocStore) -> [ClipIdea] {
        waiting(project, store).flatMap { u -> [ClipIdea] in
            guard let list = try? JSONDecoder().decode([ClipIdea].self, from: Data(contentsOf: u)) else {
                try? FileManager.default.moveItem(at: u, to: u.appendingPathExtension("unread"))
                return []
            }
            try? FileManager.default.removeItem(at: u)
            return list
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
            let at = Heard(media: s.media, from: s.words[a - 1].from, to: s.words[b - 1].to)
            guard Heard.place([at], doc.project) != nil else { throw EditError("clip \(n + 1): words \(a) to \(b) are not in the video") }
            let why = (x["why"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return ClipIdea(at: at, name: String(name.prefix(80)), why: why.isEmpty ? nil : why, who: who)
        }
    }

    static func text(_ list: [ClipIdea], _ p: Project) -> String {
        list.compactMap { i -> String? in
            guard let r = Heard.place([i.at], p) else { return nil }
            let long = r.upperBound - r.lowerBound
            var t = "\"\(i.name)\" \(r.lowerBound.short)-\(r.upperBound.short), \(long.short) s"
            if long > 90 { t += " (long for a reel)" } else if long < 5 { t += " (very short)" }
            if long < (i.at.to - i.at.from) * 0.6 { t += " (the rest of it is cut out, moved or faster in the video)" }
            return t
        }.joined(separator: "\n")
    }
}
