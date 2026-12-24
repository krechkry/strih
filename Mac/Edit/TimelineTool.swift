import Foundation

/// Timelines for a model: which there are, which one it works on, and a short out of a long cut.
extension Assistant {
    static let which = prop("string", "Which timeline, by its name or number (timelines lists them). Default: the one you worked on last, first the one the person has open.")
    static let rowEdits: Set<String> = ["new", "rename", "delete"]
    static let timelinesHelp = """
    A project can have more timelines over the same footage: the long cut, shorts out of it, the same video in another shape. Each has its \
    own shape, cut, captions, tracks and parts, a change of one never changes another. Without new, rename or delete it lists them. new part \
    makes a short: the stretch from..to of a timeline with everything on it, with canvas 9:16 standing, the picture filled and kept on the \
    face, captions cut into shorter lines. new copy does the same with all of it. You work on the new one from then on, the person stays \
    where they are and sees its tab at the top of the window. Then make it better with edit (cut the start, reframe with frame), look at \
    frames and check it like any video. clips makes only suggestions, start makes projects: when the person wants shorts or another shape \
    of this video, use this. export with timeline all makes a file of each.
    """

    /// The timeline a call works on: the one it names, the one this connection worked on last, or the one the person has
    /// open. (It stays: the person may go to another one while a long task runs.)
    func aim(_ doc: inout ProjectDoc, _ args: [String: Any]) throws {
        let id = doc.project.id
        if let s = args["timeline"] as? String { doc.look(at: try doc.project.timeline(called: s).id) }
        else if let was = on[id], doc.look(at: was) {}
        else if let t = InHand.now(id, store)?.timeline { doc.look(at: t) }
        on[id] = doc.timeline
    }

    func timelines(_ args: [String: Any], person: Bool = false) async throws -> String {
        let (p, a) = person ? (try store.find(args["project"] as? String ?? ""), Access()) : try find(args, see: .text)
        let doc = try await copy(p.id, args), me: Who = person ? .person : self.me
        let name = args["name"] as? String, open = InHand.now(p.id, store)?.timeline
        guard Set(args.keys).intersection(Self.rowEdits).count < 2 else { throw EditError("one thing at a time: new, rename or delete") }

        let turn: TimelineTurn, what: String
        if let kind = args["new"] as? String {
            var from = doc
            if let of = args["of"] as? String { from.look(at: try doc.project.timeline(called: of).id) }
            let shape = try (args["canvas"] as? String).map { s -> Canvas in
                let r = s.split(separator: ":").compactMap { Double($0) }
                guard r.count == 2, r[0] > 0, r[1] > 0 else { throw EditError("the shape has to be like 9:16") }
                return Canvas(ratioW: r[0], ratioH: r[1])
            }
            let new: OtherTimeline, meter = Patience.meter
            switch kind {
            case "empty": new = NewTimeline.empty(in: from, shape: shape, name: name)
            case "copy", "part":
                guard from.project.duration > 0 else { throw EditError("the timeline \"\(from.project.timelineName)\" is empty") }
                var part: ClosedRange<Double>?
                if kind == "part" {
                    let had = InHand.now(p.id, store)?.marked(on: from), x = (args["from"] as? NSNumber)?.doubleValue ?? had?.lowerBound, y = (args["to"] as? NSNumber)?.doubleValue ?? had?.upperBound
                    guard let x, let y else { throw EditError("a part needs \"from\" and \"to\", seconds of the timeline \"\(from.project.timelineName)\" (the person has marked nothing)") }
                    guard y > x + 0.1, x >= -0.01, x < from.project.duration else { throw EditError("the timeline is \(from.project.duration.short) s long, there is no part \(x.short)-\(y.short)") }
                    part = max(0, x)...min(y, from.project.duration)
                }
                new = try await NewTimeline.copy(of: from, part: part, shape: shape, name: name) { meter?.tell($0, "faces in the picture") }
            default: throw EditError("\"new\" is copy, part or empty")
            }
            turn = .put(new, at: (doc.project.timelineIDs.firstIndex(of: from.timeline) ?? 0) + 1, hold: false)
            what = L("New timeline", "Nová timeline") + " \(new.tab.name)"
        } else if let s = args["rename"] as? String {
            guard let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { throw EditError("rename needs \"name\"") }
            let t = try doc.project.timeline(called: s)
            turn = .name(t.id, doc.project.freeName(name, but: t.id), named: true)
            what = L("Rename a timeline", "Přejmenovat timeline")
        } else if let s = args["delete"] as? String {
            turn = .drop(try doc.project.timeline(called: s).id)
            what = L("Delete a timeline", "Smazat timeline")
        } else { return DocText(doc: doc).timelines(open: open) }

        let job = (args["job"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? what
        func go(_ d: inout ProjectDoc) throws -> String {
            let j = person ? nil : d.begin(job, by: me)
            // (it stays on the one it worked on, when that one is still there)
            let was = d.timeline
            try d.turn(turn, what: what, who: me, job: j)
            if case let .put(t, _, _) = turn { d.look(at: t.id) } else { d.look(at: was) }
            on[d.project.id] = d.timeline
            seen[d.project.id] = d.rev
            return "revision \(d.rev)\n" + DocText(doc: d).timelines(open: open)
        }
        if person { return try await store.session(p.id) { try go(&$0) } }
        guard a.trust == .direct || a.trust == .version || doc.versionBy == client else { throw EditError("nothing was done: in this project every change waits for the person, so ask them to make the timeline (the plus at the top of the window)") }
        if a.trust == .version, doc.versionBy != client {
            var mine = doc.version(by: client, name: "\(doc.project.name) (\(client))")
            let said = try go(&mine)
            try store.add(mine)
            return "The original stays as it is. This is in a new version, project \(mine.project.id.uuidString.prefix(8)). Go on there. " + said
        }
        return "done, " + (try await change(p.id, a) { try go(&$0) })
    }
}
