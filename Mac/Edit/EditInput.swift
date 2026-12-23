import Foundation

/// Edits as a model writes them: short names, word numbers, seconds in the footage. Turned into `EditCommand`s with
/// real ids at once, so what the person decides about later can't mean something else by then.
@MainActor
struct EditInput {
    let doc: ProjectDoc
    /// The project after the edits read so far: what has to be measured (beats, loudness) is measured on this.
    private(set) var now: Project
    private(set) var steps: [Step] = []
    /// Names the edits give to what they make themselves ("as": "x").
    private(set) var own: [String: UUID] = [:]

    struct Step {
        /// Which of the edits as written (from 1).
        var edit: Int
        var why: String
        var command: EditCommand
        /// One of many clips the same step is done to: when one can't be done, the others still are.
        var loose = false
    }

    init(_ doc: ProjectDoc) {
        self.doc = doc
        now = doc.project
    }

    /// Reads all of them, or says what is wrong with each. `why`: every edit has to say why (the person decides by it).
    static func read(_ list: [[String: Any]], _ doc: ProjectDoc, why: Bool) async throws -> EditInput {
        var input = EditInput(doc), wrong: [String] = []
        for (k, x) in list.enumerated() {
            do { try await input.add(x, k + 1, why: why) } catch { wrong.append("edit \(k + 1): \((error as? EditError)?.text ?? "\(error)")") }
        }
        guard wrong.isEmpty else { throw EditError(wrong.joined(separator: "; ")) }
        return input
    }

    private mutating func add(_ x: [String: Any], _ k: Int, why: Bool) async throws {
        let commands = try await parse(x)
        let because = (x["why"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !because.isEmpty || !why else { throw EditError("\"why\" is missing, the person decides by it") }
        for c in commands {
            var n = now
            do { try n.apply(c) } catch { if commands.count == 1 { throw error } }
            now = n
            steps.append(Step(edit: k, why: because, command: c, loose: commands.count > 1))
        }
    }

    static let help = """
    Each edit is an object with "do" and, for a proposal, "why" (one short sentence for the person, in their language). \
    Names (c12, t5, l3, A1) come from look and words. Times are seconds in the footage, not on the timeline. \
    {"do":"cut_words","src":"A1","from":12,"to":15} takes these words out and closes the gap; \
    {"do":"cut","src":"A1","from":3.2,"to":4.1} takes a stretch of footage out (best for silence listed by words); \
    {"do":"trim","clip":"c3","side":"start|end","to":7.4}; {"do":"split","clip":"c3","at":7.4,"as":"x"}; \
    {"do":"delete","clip":"c3"}; {"do":"move","clip":"c3","after":"c7"} (after "start": to the very start); \
    {"do":"insert_words","src":"A1","from":3,"to":9,"after":"c2","as":"y"} puts footage from the project in; \
    {"do":"volume","clip":"c3","to":0.5}; {"do":"speed","clip":"c3","to":1.5}; {"do":"off","clip":"c3"}; {"do":"on","clip":"c3"}; \
    {"do":"caption","line":"t5","text":"..."}; {"do":"delete_caption","line":"t5"}; \
    {"do":"text","clip":"c3","at":7.4,"length":2,"text":"..."}; {"do":"delete_layer","layer":"l1"}. \
    "as" names a new clip, so later edits of the same list can use it. "clip" can also be a list ["c3","c5"] or "all" \
    for volume, speed, off and on: the same step on many clips, a clip where it can't be done is left out and named.
    """

    private mutating func parse(_ x: [String: Any]) async throws -> [EditCommand] {
        guard let what = x["do"] as? String else { throw EditError("\"do\" is missing") }
        func text(_ k: String) throws -> String {
            guard let s = x[k] as? String else { throw EditError("\"\(k)\" is missing in \(what)") }
            return s
        }
        func number(_ k: String) throws -> Double {
            // (true and false arrive as numbers too)
            guard let n = x[k] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { throw EditError("\"\(k)\" has to be a number in \(what)") }
            return n.doubleValue
        }
        func whole(_ k: String) throws -> Int {
            let d = try number(k)
            guard d == d.rounded(), abs(d) < 1e9 else { throw EditError("\"\(k)\" has to be a word number in \(what)") }
            return Int(d)
        }
        func thing(_ k: String) throws -> UUID {
            let s = try text(k)
            return try own[s] ?? doc.id(s)
        }
        // one clip, a list of them, or all
        func clips(_ make: (UUID) throws -> EditCommand) throws -> [EditCommand] {
            if x["clip"] as? String == "all" { return try now.clips.map { try make($0.id) } }
            guard let list = x["clip"] as? [String] else { return [try make(try thing("clip"))] }
            guard !list.isEmpty else { throw EditError("\"clip\" is an empty list in \(what)") }
            return try list.map { try make(try own[$0] ?? doc.id($0)) }
        }
        func place() throws -> UUID? { try text("after") == "start" ? nil : thing("after") }
        func words() throws -> (Spoken, Double, Double, Double) {
            let s = try doc.file(try text("src")), length = try length(of: s)
            let r = try s.range(try whole("from"), try whole("to"), length: length)
            return (s, r.from, r.to, length)
        }
        func newID() throws -> UUID {
            let id = UUID()
            if let name = x["as"] as? String {
                guard own[name] == nil, (try? doc.id(name)) == nil else { throw EditError("the name \(name) is taken") }
                own[name] = id
            }
            return id
        }
        let c: EditCommand
        switch what {
        case "cut_words":
            let (s, a, b, _) = try words()
            c = .cut(media: s.media, from: a, to: b)
        case "cut": c = .cut(media: try doc.file(try text("src")).media, from: try number("from"), to: try number("to"))
        case "trim":
            guard let side = EditCommand.Side(rawValue: try text("side")) else { throw EditError("\"side\" is start or end") }
            c = .trim(clip: try thing("clip"), side: side, to: try number("to"))
        case "split": c = .split(clip: try thing("clip"), at: try number("at"), new: try newID())
        case "delete": c = .delete(clip: try thing("clip"))
        case "move": c = .move(clip: try thing("clip"), after: try place())
        case "insert_words":
            let s = try doc.file(try text("src")), length = try length(of: s)
            let (f, t) = (try whole("from"), try whole("to"))
            _ = try s.range(f, t, length: length)
            // a small breath on both sides, never into the word next to it
            let a = s.words[f - 1], b = s.words[t - 1]
            let from = max(f > 1 ? min(s.words[f - 2].to, a.from) : 0, a.from - 0.15), to = min(t < s.words.count ? max(s.words[t].from, b.to) : length, b.to + 0.2)
            c = .insert(media: s.media, from: from, to: to, length: length, after: try place(), new: try newID())
        case "volume":
            let v = try number("to")
            return try clips { .volume(clip: $0, to: v) }
        case "speed":
            let v = try number("to")
            return try clips { .speed(clip: $0, to: v) }
        case "off", "on": return try clips { .off(clip: $0, what == "off") }
        case "caption": c = .caption(line: try thing("line"), text: try text("text"))
        case "delete_caption": c = .deleteCaption(line: try thing("line"))
        case "text": c = .addText(new: try newID(), text: try text("text"), clip: try thing("clip"), at: try number("at"), length: try number("length"))
        case "delete_layer": c = .deleteLayer(try thing("layer"))
        default: throw EditError("there is no edit \"\(what)\". " + Self.help)
        }
        return [c]
    }

    private func length(of s: Spoken) throws -> Double {
        guard let c = now.clips.first(where: { $0.mediaFile == s.media }) ?? doc.project.clips.first(where: { $0.mediaFile == s.media }) else { throw EditError("\(s.name) is not on the timeline any more") }
        return c.sourceDuration
    }
}

/// The project in words: short, exact, the same for every model, readable for a person in a terminal.
struct DocText {
    let doc: ProjectDoc

    func words(_ media: String, _ from: Double, _ to: Double, most: Int = 14) -> String {
        guard let s = doc.spoken.first(where: { $0.media == media }), !s.words.isEmpty else { return "" }
        let w = s.words.enumerated().filter { $0.element.to > from + 0.02 && $0.element.from < to - 0.02 }
        guard let a = w.first, let b = w.last else { return " (no words)" }
        let t = w.map(\.element.text)
        return " w\(a.offset + 1)-\(b.offset + 1) \"" + (t.count > most ? t.prefix(most / 2).joined(separator: " ") + " ... " + t.suffix(most / 2 - 1).joined(separator: " ") : t.joined(separator: " ")) + "\""
    }

    func timeline(_ p: Project, captions: Bool = false) -> String {
        let starts = p.clipStarts
        var out = ["\(p.canvas.label), \(p.duration.short) s, \(p.clips.count) clips. Clip, place on the timeline, footage and the part of it used, words:"]
        for (c, s) in zip(p.clips, starts) {
            let src = doc.spoken.first { $0.media == c.mediaFile }?.name ?? c.mediaFile
            var l = "\(doc.name(c.id)) \(s.short)-\((s + c.duration).short) \(src) \(c.inPoint.short)-\(c.outPoint.short)"
            if c.hasCurve { l += " speed curve" } else if c.speed != 1 { l += " speed \(c.speed.short)" }
            if c.volume != 1 { l += " volume \(c.volume.short)" }
            if c.isOff { l += " OFF" }
            if c.still { l += " picture" }
            if c.cut.map({ $0.kind != .none }) == true { l += " transition in" }
            if c.reversed == nil, c.stack == nil, !c.still { l += words(c.mediaFile, c.inPoint, c.outPoint) }
            out.append(l)
        }
        for o in p.overlays.sorted(by: { $0.start < $1.start }) {
            let what: String
            switch o.kind {
            case let .text(t): what = "text \"\(t.replacingOccurrences(of: "\n", with: " / "))\""
            case .image: what = "picture"
            case .video: what = "video"
            case .adjustment: what = "adjustment"
            case .sticker: what = "sticker"
            }
            out.append("\(doc.name(o.id)) \(o.start.short)-\(o.end.short) \(what)")
        }
        for a in p.audio { out.append("\(doc.name(a.id)) \(a.start.short)-\(a.end.short) sound \"\(a.name)\" volume \(a.volume.short)") }
        for (k, t) in p.captionTracks.enumerated() {
            out.append("caption track \(k + 1): \(t.language), \(t.cues.count) lines")
            if captions { for q in t.cues { out.append("\(doc.name(q.id)) \(q.start.short)-\(q.end.short) \"\(q.text.replacingOccurrences(of: "\n", with: " / "))\"") } }
        }
        return out.joined(separator: "\n")
    }

    func who(_ w: Who) -> String {
        switch w {
        case .person: "the person"
        case let .model(m): m
        case .elsewhere: "another device"
        }
    }

    func touched(_ t: Set<Touch>) -> String {
        let list = t.compactMap { x -> String? in
            switch x {
            case let .clip(id, part): doc.names[id].map { "\($0) \(part.rawValue)" }
            case let .footage(m, a, b): doc.spoken.first { $0.media == m }.map { "\($0.name) \(a.short)-\(b.short)" }
            case let .line(id), let .layer(id), let .sound(id): doc.names[id]
            case .project: "project settings"
            }
        }.sorted()
        return list.prefix(12).joined(separator: ", ") + (list.count > 12 ? " and \(list.count - 12) more" : "")
    }

    func log(since: Int) -> String {
        let l = doc.log.filter { $0.rev > since }
        return l.isEmpty ? "nothing changed" : l.map { "revision \($0.rev), \(who($0.who)): \($0.what)\($0.undone ? " (taken back)" : "") [\(touched($0.touches))]" }.joined(separator: "\n")
    }

    var versions: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return doc.versions.isEmpty ? "no versions yet" : doc.versions.map { "\($0.id)  \(f.string(from: $0.at))  revision \($0.rev)  \($0.name)" }.joined(separator: "\n")
    }

    func edit(_ e: ProjectDoc.Edit) -> String {
        "\(e.id) \(e.state.rawValue): \(describe(e.command)) (\(e.why))" + (e.with.isEmpty ? "" : " with \(e.with.joined(separator: ", "))") + (e.open && e.problem != nil ? " PROBLEM: \(e.problem!)" : "")
    }

    func proposal(_ p: ProjectDoc.Proposal) -> String {
        "\(p.id) \"\(p.title)\" by \(who(p.by)), made at revision \(p.base)\n" + p.edits.map { "  " + edit($0) }.joined(separator: "\n")
    }

    func describe(_ c: EditCommand) -> String {
        func n(_ id: UUID) -> String { doc.name(id) }
        func f(_ m: String) -> String { doc.spoken.first { $0.media == m }?.name ?? m }
        switch c {
        case let .cut(m, a, b): return "cut \(f(m)) \(a.short)-\(b.short)\(words(m, a, b))"
        case let .split(id, at, new): return "split \(n(id)) at \(at.short), the second part is \(n(new))"
        case let .trim(id, side, to): return "\(side.rawValue) of \(n(id)) to \(to.short)"
        case let .delete(id): return "delete \(n(id))"
        case let .move(id, after): return "move \(n(id)) \(after.map { "after \(n($0))" } ?? "to the start")"
        case let .insert(m, a, b, _, after, new): return "insert \(f(m)) \(a.short)-\(b.short)\(words(m, a, b)) \(after.map { "after \(n($0))" } ?? "at the start") as \(n(new))"
        case let .volume(id, v): return "volume of \(n(id)) to \(v.short)"
        case let .speed(id, v): return "speed of \(n(id)) to \(v.short)"
        case let .off(id, v): return "\(n(id)) \(v ? "off" : "on")"
        case let .caption(id, t): return "caption \(n(id)) to \"\(t.replacingOccurrences(of: "\n", with: " / "))\""
        case let .deleteCaption(id): return "delete caption \(n(id))"
        case let .addText(new, t, id, at, l): return "text \(n(new)) \"\(t)\" at \(at.short) of \(n(id)) for \(l.short) s"
        case let .deleteLayer(id): return "delete layer \(n(id))"
        }
    }
}
