import Foundation

/// BOMBOCUT without a window: `bombocut-edit`. The person's own commands, and the line a model talks through (`mcp`).
/// It works with the same documents and the same commands as the app's window will.
public enum BombocutTool {
    /// Where progress and errors go.
    @MainActor private static var say = FileHandle.standardError

    @MainActor
    public static func main() async -> Int32 {
        let args = Array(CommandLine.arguments.dropFirst())
        // the speech and picture models write their own diary to the error output, over the answers (BOMBOCUT_LOG=1 shows it)
        if args.first != "mcp", ProcessInfo.processInfo.environment["BOMBOCUT_LOG"] == nil {
            let mine = dup(STDERR_FILENO), nowhere = open("/dev/null", O_WRONLY)
            if mine >= 0, nowhere >= 0 {
                say = FileHandle(fileDescriptor: mine)
                dup2(nowhere, STDERR_FILENO)
            }
        }
        do {
            if args.first == "mcp" {
                await serve(DocStore(), folders: args.indices.filter { args[$0] == "--folder" && $0 + 1 < args.count }.map { URL(fileURLWithPath: args[$0 + 1], isDirectory: true) })
                return 0
            }
            // What only the person may do asks for a real terminal, so a model that runs commands can't quietly say yes in
            // their name. It is a fence, not a lock: a program with the run of this account can get around anything here.
            print(try await run(args, store: DocStore(), person: isatty(STDIN_FILENO) != 0))
            return 0
        } catch {
            say.write(Data(((error as? EditError)?.text ?? error.localizedDescription).utf8 + [0x0A]))
            return 1
        }
    }

    static let help = """
    bombocut-edit, projects without a window. In a terminal window it is the person who edits, a program that runs these
    commands is a model called claude [--as NAME] and does what the project allows it.
      footage FOLDER [--language cs]        what is in a folder of footage: when, how long, what is said, sounds, picture
                                            (each file is measured once, --again measures anew, --json for programs)
      footage PROJECT [A1 A5...]            the same about the footage of a project, wherever it came from
      storyboard PROJECT FILE.jpg [A1...]   footage at a glance: frames where the picture changes and what is said there
                                            [--from 3 --to 9 [--every 0.5]: a part of one file from near] [--page 2]
                                            [--timeline: the edited video] [--save: a PDF next to the finished videos]
      takes PROJECT [A1...]                 the same sentence said more times, all tries next to each other
      voices PROJECT [v1=Host v2=...]       who speaks in the footage and how long, and what they are called
      voices --download                     what it needs for that, once, \(VoicesModel.size)
      start FOLDER NAME [NAME...]           new projects over that footage, one for each video [--canvas 9:16] [--language cs]
                                            [--link: footage stays on its disk, isn't copied] [--to FOLDER: for the results]
      library                               caption presets, LUTs, filters, effects and transitions by name
      take FOLDER                           add the LUTs (.cube) and caption presets (.json) of a folder to the app
      list                                  all projects
      new NAME VIDEO...                     a new project from videos (they are copied, the originals stay as they are)
      open FILE.bbc                         a project from the iPhone or Android
      listen PROJECT [LANGUAGE]             transcribe what is said, on this Mac (default cs)
      look PROJECT                          the timeline as text
      log PROJECT                           who changed what
      words PROJECT A1                      the transcript of one piece of footage
      frames PROJECT FILE.jpg SECONDS...    pictures from the timeline, 20 at most [--proposal p1]
      frames VIDEO.mp4 FILE.jpg SECONDS...  pictures from a finished video as it really is
      raw PROJECT FILE.jpg A1[@SECOND]...   pictures of footage, of its best moment or this second
      check PROJECT [--length 90]           what the app measures, also against the length from the brief
      edit PROJECT 'JSON' or @FILE.json     edits, all or none [--job NAME] [--title TEXT] [--base REVISION]  (base: the revision you looked at, what the person changed since stays)
      help edit                             every edit and how it is written
      export PROJECT [--size 720p|mobile|1080p|full] [--hdr] [--anyway] [--to FOLDER]  (mobile: under 30 MB, to send to a phone;
                                        anyway: also when damaged files will be missing in it)
                                            the finished video, into the folder of its footage (never over another file)
      write PROJECT srt|vtt|text|transcript...  captions and what is said as files next to the video [--to FOLDER]
                                            description TEXT saves a text for the post
      sentences PROJECT A1 [FROM TO]        what is said, by sentences with word numbers
      clips PROJECT A1 'JSON' or @FILE.json passages of a talk worth a video of their own, marked in the window for the person
                                            to choose, the video doesn't change: [{"from": 12, "to": 80, "name": "...", "why": "..."}]
                                            (from and to: numbers of words)
      proposal PROJECT p1                   a proposal and the timeline with it
      accept PROJECT p1 [e1 e3...]          take a proposal, or only some edits of it
      reject PROJECT p1 [e1 e3...]
      organize PROJECT [A1...|@EDITS.json]  the footage in its folders and what is known about it, or changes of that list [--job "..."]
      timelines PROJECT                     its timelines [new copy|part|empty [--of X] [--from 12 --to 40] [--canvas 9:16] [--name N]]
                                            [rename X --name N] [delete X]. The other commands take --timeline X,
                                            export also --timeline all
      undo PROJECT                          one step back (a whole job of a model is one step) [--whole]
      redo PROJECT                          does again what was taken back last
      versions PROJECT                      the versions kept, one before every job of a model
      keep PROJECT NAME                     keep the project as it is now
      back PROJECT v2                       go back to a version
      lock PROJECT A1 FROM TO WHY           this footage stays exactly as it is, whoever edits
      unlock PROJECT k1
      allow PROJECT MODEL|all see=nothing|text|frames edits=direct|version|clear|ask
                                            a new project is open to models (see=frames edits=direct)
      mcp [--folder FOLDER]                 the line for a model (stdin and stdout, no port, nothing leaves this Mac by itself)
    """

    @MainActor
    static func run(_ args: [String], store: DocStore, person: Bool) async throws -> String {
        guard let what = args.first, what != "help", what != "--help" else { return args.dropFirst().first == "edit" ? EditInput.help : help }
        func said(_ o: String) -> String? { args.firstIndex(of: "--" + o).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
        let model = Assistant(store: store, client: said("as") ?? "claude")
        // (a command takes as long as it takes, only a line to a model has to answer soon)
        if what != "mcp" { Patience.limit = 7200 }
        guard !person else { return try await act(what, args, store: store, person: true, model: model) }
        // the window shows what a model is at
        return try await model.working(what, on: args.dropFirst().first.flatMap { try? store.find($0).id }, said("job") ?? said("title")) {
            try await act(what, args, store: store, person: false, model: model)
        }
    }

    @MainActor
    private static func act(_ what: String, _ args: [String], store: DocStore, person: Bool, model: Assistant) async throws -> String {
        var rest = Array(args.dropFirst())
        /// How a long look at a folder goes.
        func tell(_ line: String) {
            say.write(Data((line + "\n").utf8))
            model.files(line)
        }
        func option(_ name: String) -> String? {
            guard let k = rest.firstIndex(of: "--" + name), k + 1 < rest.count else { return nil }
            defer { rest.removeSubrange(k...(k + 1)) }
            return rest[k + 1]
        }
        func flag(_ name: String) -> Bool {
            guard let k = rest.firstIndex(of: "--" + name) else { return false }
            rest.remove(at: k)
            return true
        }
        let proposal = option("proposal")
        _ = option("as")
        func need(_ n: Int) throws { if rest.count < n { throw EditError("something is missing\n\(help)") } }
        func onlyPerson() throws { if !person { throw EditError("only the person can do this, in a terminal window") } }
        func seconds(_ s: String) throws -> Double {
            guard let d = Double(s), d.isFinite else { throw EditError("\"\(s)\" is not a number of seconds") }
            return d
        }
        /// A list written as JSON, or as @FILE.json.
        func objects(_ s: String, _ what: String) throws -> [[String: Any]] {
            let text = s.hasPrefix("@") ? try Data(contentsOf: URL(fileURLWithPath: String(s.dropFirst()))) : Data(s.utf8)
            guard let json = try? JSONSerialization.jsonObject(with: text), let list = json as? [[String: Any]] ?? (json as? [String: Any]).map({ [$0] }) else { throw EditError("the \(what) have to be JSON objects") }
            return list
        }

        switch what {
        case "footage":
            let language = option("language"), again = flag("again"), json = flag("json")
            try need(1)
            if !FileManager.default.fileExists(atPath: rest[0]), let p = try? store.find(rest[0]) {
                return try await model.footage(["project": p.id.uuidString].merging(rest.count > 1 ? ["src": Array(rest.dropFirst())] : [:]) { a, _ in a })
            }
            let found = try await Footage.look(at: URL(fileURLWithPath: rest[0]), language: language, again: again, progress: tell)
            if json {
                let e = JSONEncoder()
                e.dateEncodingStrategy = .iso8601
                return String(decoding: try e.encode(found.map(\.file)), as: UTF8.self)
            }
            return found.isEmpty ? "no video, photo or sound in this folder" : found.map { $0.file.text(cast: Footage.cast(found.map(\.file.key))) }.joined(separator: "\n")

        case "storyboard":
            var ask: [String: Any] = [:]
            for k in ["from", "to", "every"] { if let v = option(k) { ask[k] = try seconds(v) } }
            if let v = option("page").flatMap(Int.init) { ask["page"] = v }
            if flag("timeline") { ask["timeline"] = true }
            if flag("save") { ask["save"] = true }
            let saves = ask["save"] != nil
            try need(saves ? 1 : 2)
            ask["project"] = try store.find(rest[0]).id.uuidString
            let names = Array(rest.dropFirst(saves ? 1 : 2))
            if !names.isEmpty { ask["src"] = names }
            switch try await model.storyboard(ask) {
            case .image(let d, _, let note):
                try d.write(to: URL(fileURLWithPath: rest[1]), options: .atomic)
                return note
            case .text(let t): return t
            case .json: return ""
            }

        case "takes":
            try need(1)
            var ask: [String: Any] = ["project": try store.find(rest[0]).id.uuidString]
            if rest.count > 1 { ask["src"] = Array(rest.dropFirst()) }
            return try await model.takes(ask)

        case "voices":
            // (the app without a window has its own folder, what the window downloaded isn't in it)
            if flag("download") {
                try onlyPerson()
                if !VoicesModel.isHere {
                    tell("downloading \(VoicesModel.size), once")
                    try await ModelDownload.voices.run()
                }
                return "voices can be told apart on this Mac"
            }
            try need(1)
            var ask: [String: Any] = ["project": try store.find(rest[0]).id.uuidString], names: [String: String] = [:]
            for x in rest.dropFirst() {
                let p = x.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
                guard p.count == 2 else { throw EditError("a name is written like v1=Host") }
                names[p[0]] = p[1]
            }
            if !names.isEmpty { ask["names"] = names }
            return try await model.voices(ask, person: person)

        case "library": return EditInput.library()
        case "take":
            try need(1)
            let new = try await Footage.takeLooks(from: URL(fileURLWithPath: rest[0], isDirectory: true))
            return new.isEmpty ? "nothing new in this folder" : "added: " + new.joined(separator: ", ")

        case "start":
            let language = option("language"), canvas = option("canvas"), link = flag("link"), results = option("to").map { URL(fileURLWithPath: $0) }
            try need(2)
            return try await model.start(URL(fileURLWithPath: rest[0]), Array(rest.dropFirst()), canvas: canvas, language: language, link: link, results: results, short: true, progress: tell)

        case "list":
            let all = store.projects()
            return all.isEmpty ? "no projects yet" : all.map { "\($0.id.uuidString.prefix(8))  \($0.duration.short) s  \($0.clips.count) clips  \($0.name)" }.joined(separator: "\n")

        case "new":
            try need(2)
            var copies: [URL] = []
            for f in rest.dropFirst() { copies.append(try Media.copyIn(URL(fileURLWithPath: f))) }
            let made = await Media.makeClips(from: copies)
            guard !made.clips.isEmpty else { throw EditError("none of these files is a video") }
            var p = Project(name: rest[0])
            p.clips = made.clips
            if let s = made.firstSize, s.width > s.height { p.canvas = Canvas(ratioW: 16, ratioH: 9) }
            try store.add(ProjectDoc(p))
            return "\(p.id.uuidString.prefix(8))  \(p.name)"

        case "open":
            try need(1)
            let u = try ProjectFile.unpack(URL(fileURLWithPath: rest[0]), progress: Progress(totalUnitCount: 1))
            var p = u.project
            // an own copy: the project of the same id that may be here already stays
            if store.projects().contains(where: { $0.id == p.id }) { p.id = UUID() }
            try store.add(ProjectDoc(p))
            return "\(p.id.uuidString.prefix(8))  \(p.name)" + { $0.isEmpty ? "" : "  (\($0.count) files can't be read)" }(p.lost)

        default: break
        }

        try need(1)
        // a finished video, looked at as it is
        if what == "frames", rest.count > 2, rest[0].contains("."), FileManager.default.fileExists(atPath: rest[0]) {
            try await FrameMaker.film(URL(fileURLWithPath: rest[0]), at: try rest.dropFirst(2).map(seconds), longSide: 960).write(to: URL(fileURLWithPath: rest[1]))
            return rest[1]
        }
        // (`--timeline Short`: another one than the first, "all" for export)
        let line = option("timeline"), all = what == "export" && line?.lowercased() == "all"
        let p = try store.find(rest.removeFirst())
        func aim(_ d: inout ProjectDoc) throws { if let line, !all { d.look(at: try d.project.timeline(called: line).id) } }
        func work<T>(_ body: (inout ProjectDoc) async throws -> T) async throws -> T { try await store.session(p.id) { d in try aim(&d); return try await body(&d) } }
        func copy() async throws -> ProjectDoc { var d = try await store.copy(p.id); try aim(&d); return d }
        func ask(_ some: [String: Any]) -> [String: Any] { var x = some; x["project"] = p.id.uuidString; x["timeline"] = line; return x }
        switch what {
        case "look": return try await work { doc in
            let t = DocText(doc: doc)
            return (InHand.now(p.id, store).map { $0.text(doc) + "\n" } ?? "") + "\"\(doc.project.name)\" revision \(doc.rev), " + t.row + t.timeline(doc.project, captions: true)
                + doc.locks.map { "\nlocked \($0.id): \($0.from.short)-\($0.to.short), \($0.why)" }.joined()
                + doc.proposals.filter(\.open).map { "\nproposal " + t.proposal($0) }.joined()
        }
        case "log": return try await work { DocText(doc: $0).log(since: 0) }
        case "check":
            let length = try option("length").map(seconds), doc = try await copy()
            return Assistant.list(await Review.timeline(try proposal.map { try doc.result(of: $0).project } ?? doc.project, doc, length: length))
        case "words":
            try need(1)
            let left = await Ready.shared.wait([try await copy().file(rest[0])], Patience.limit, words: true)
            return try await work { doc in
                let s = try doc.file(rest[0])
                if s.words.isEmpty, let n = left ?? Ready.shared.missing([s]) { throw EditError("\(s.name): \(n)") }
                return s.words.enumerated().map { "\($0.offset + 1)  \($0.element.from.short)-\($0.element.to.short)  \($0.element.text)" }.joined(separator: "\n")
            }
        case "listen":
            return try await work { doc in
                var said = 0
                for m in Set(doc.project.clips.filter { !$0.still }.map(\.mediaFile)) {
                    guard let c = doc.project.clips.first(where: { $0.mediaFile == m }) else { continue }
                    // the sound of the whole file, made the way the iPhone makes it for its captions
                    var whole = Project(name: "")
                    whole.clips = [Clip(mediaFile: m, sourceDuration: c.sourceDuration)]
                    let sound = try await Transcriber.exportAudio(whole)
                    defer { try? FileManager.default.removeItem(at: sound) }
                    let words = try await SpeechEngine.shared.transcribe(sound, duration: c.sourceDuration, language: rest.first ?? "cs")
                    try doc.heard(words.map { Spoken.Word(text: $0.text, from: $0.start, to: $0.end) }, in: m)
                    said += words.count
                }
                return "\(said) words"
            }
        case "frames":
            try need(2)
            return try await work { doc in
                let jpg = try await FrameMaker.sheet(try proposal.map { try doc.result(of: $0).project } ?? doc.project, at: try rest.dropFirst().map(seconds), longSide: 960)
                try jpg.write(to: URL(fileURLWithPath: rest[0]))
                return rest[0]
            }
        case "raw":
            try need(2)
            let doc = try await copy()
            var list: [(url: URL, file: FootageFile, name: String, at: Double?)] = []
            for r in rest.dropFirst() {
                let q = r.split(separator: "@").map(String.init), s = try doc.file(q[0])
                let inside = Paths.mediaURL(s.media), u = FileManager.default.fileExists(atPath: inside.path) ? inside : URL(fileURLWithPath: s.path ?? inside.path)
                list.append((u, try await { if let f = Footage.known(s) { f } else { try await Footage.quick(u) } }(), q[0], q.count > 1 ? try seconds(q[1]) : nil))
            }
            try await Footage.frames(list).write(to: URL(fileURLWithPath: rest[0]))
            return rest[0]
        case "export":
            let size = option("size") ?? "720p", to = option("to").map { URL(fileURLWithPath: $0, isDirectory: true) }
            guard let s = Delivery.Size(rawValue: size) else { throw EditError("--size is \(Delivery.Size.names)") }
            var out: [String] = []
            let doc = try await copy(), hdr = flag("hdr"), anyway = flag("anyway")
            for d in all ? doc.whole : [doc] {
                let made = try await model.export(d, s, hdr: hdr, anyway: anyway, to: to, note: { if !$0.isEmpty { tell($0) } })
                out.append("\(made.url.path)\n\(made.text)\n\(Assistant.list(made.wrong))")
            }
            return out.joined(separator: "\n\n")
        case "write":
            let to = option("to").map { URL(fileURLWithPath: $0, isDirectory: true) }
            try need(1)
            let own = rest[0] == "description"
            if own { try need(2) }
            return try Papers.save(try await copy(), own ? ["description"] : rest, text: own ? rest.dropFirst().joined(separator: " ") : nil, to: to).map(\.path).joined(separator: "\n")
        case "sentences":
            try need(1)
            return try Papers.sentences(try await copy(), rest[0], from: rest.count > 1 ? Int(rest[1]) : nil, to: rest.count > 2 ? Int(rest[2]) : nil)
        case "clips":
            try need(2)
            return try await model.clips(["project": p.id.uuidString, "src": rest[0], "clips": try objects(rest[1], "clips")])
        case "organize":
            // footage in folders and under names: the list, or edits of it from a file
            let job = option("job") ?? "Footage in folders"
            if let f = rest.first, f.hasSuffix(".json") || "[{".contains(f.prefix(1)) {
                return try await model.organize(["project": p.id.uuidString, "job": job, "edits": try objects("[{@".contains(f.prefix(1)) ? f : "@" + f, "edits")])
            }
            return try await model.organize(rest.isEmpty ? ["project": p.id.uuidString] : ["project": p.id.uuidString, "src": rest])
        case "proposal":
            try need(1)
            return try await work { doc in
                let t = DocText(doc: doc)
                return t.proposal(try doc.proposal(rest[0])) + "\n" + t.timeline(try doc.result(of: rest[0]).project)
            }
        case "edit":
            let title = option("title"), job = option("job"), base = option("base").flatMap(Int.init)
            if rest.isEmpty { throw EditError("the edits are missing: JSON or @FILE.json. help edit lists them all") }
            let list = try objects(rest[0], "edits")
            if !person {
                var args = ask(["edits": list, "title": title ?? "\(list.count) edits"])
                args["job"] = job
                args["base"] = base
                return try await model.edit(args)
            }
            let now = try await copy(), input = try await EditInput.read(list, now, marked: InHand.now(p.id, store)?.marked(on: now), why: false), steps = input.steps
            guard !steps.isEmpty else { return (["nothing was changed"] + input.notes).joined(separator: "\n") }
            return try await work { doc in
                try doc.perform(steps.map(\.command), what: title ?? (steps.count == 1 ? DocText(doc: doc).describe(steps[0].command) : "\(steps.count) edits"), loose: Set(steps.indices.filter { steps[$0].loose }))
                return "revision \(doc.rev), \(doc.project.duration.short) s" + input.notes.map { "\n\($0)" }.joined()
            }
        case "timelines":
            // timelines PROJECT [new copy|part|empty] [--of X] [--from 12 --to 40] [--canvas 9:16] [--name N] [rename X N] [delete X]
            var x = ask([:])
            for k in ["of", "canvas", "name", "job"] { if let v = option(k) { x[k] = v } }
            for k in ["from", "to"] { if let v = option(k) { x[k] = try seconds(v) } }
            if let verb = rest.first {
                try need(2)
                guard ["new", "rename", "delete"].contains(verb) else { throw EditError("timelines PROJECT [new copy|part|empty] [rename X --name N] [delete X]") }
                x[verb] = rest[1]
            }
            return try await model.timelines(x, person: person)
        case "accept":
            try onlyPerson()
            try need(1)
            return try await work { doc in
                let r = try doc.accept(rest[0], rest.count > 1 ? Set(rest.dropFirst()) : nil)
                return "accepted \(r.done.isEmpty ? "nothing" : r.done.joined(separator: ", ")), revision \(doc.rev), \(doc.project.duration.short) s"
                    + r.problems.sorted { $0.key < $1.key }.map { "\n\($0.key) waits: \($0.value)" }.joined()
            }
        case "reject":
            try onlyPerson()
            try need(1)
            return try await work { doc in
                try doc.reject(rest[0], rest.count > 1 ? Set(rest.dropFirst()) : nil)
                return DocText(doc: doc).proposal(try doc.proposal(rest[0]))
            }
        case "versions": return try await work { DocText(doc: $0).versions }
        case "keep":
            try need(1)
            if !person { return try await model.versions(["project": p.id.uuidString, "keep": rest.joined(separator: " ")]) }
            return try await work { "kept as \($0.keep(rest.joined(separator: " ")).id)" }
        case "back":
            try need(1)
            if !person { return try await model.versions(["project": p.id.uuidString, "back": rest[0]]) }
            return try await work { doc in
                let (v, old) = try store.saved(rest[0], of: doc)
                try doc.goBack(to: v, old)
                return "revision \(doc.rev), \(doc.project.duration.short) s"
            }
        case "undo":
            let whole = flag("whole")
            if !person { return try await model.undo(ask(["whole": whole])) }
            return try await work { doc in "taken back: \(try doc.undo()), revision \(doc.rev)" }
        case "redo":
            try onlyPerson()
            return try await work { doc in "done again: \(try doc.redo()), revision \(doc.rev)" }
        case "lock":
            try onlyPerson()
            try need(4)
            return try await work { doc in
                try doc.lock(try doc.file(rest[0]).media, try seconds(rest[1]), try seconds(rest[2]), why: rest.dropFirst(3).joined(separator: " ")).id
            }
        case "unlock":
            try onlyPerson()
            try need(1)
            return try await work { doc in try doc.unlock(rest[0]); return "unlocked" }
        case "allow":
            try onlyPerson()
            try need(1)
            var a = store.access(p.id, rest[0])
            for o in rest.dropFirst() {
                let kv = o.split(separator: "=", maxSplits: 1).map(String.init)
                switch (kv.first, kv.last) {
                case let ("see"?, v?) where Access.See(rawValue: v) != nil: a.see = Access.See(rawValue: v)!
                case let ("edits"?, v?) where Access.Trust(rawValue: v) != nil: a.trust = Access.Trust(rawValue: v)!
                default: throw EditError("\"\(o)\" is not see=nothing|text|frames or edits=direct|version|clear|ask")
                }
            }
            try store.allow(p.id, rest[0], a)
            a = store.access(p.id, rest[0])
            return "\(rest[0]) sees \(a.see.rawValue), edits: \(a.trust.rawValue)"
        default: throw EditError("there is no \"\(what)\"\n\(help)")
        }
    }

    /// One JSON message a line on stdin, answers on stdout: the program is started by the model's app, so there is no
    /// port to guard and no password. (The window will need both, a second program then talks to a running app.)
    @MainActor
    /// `folders` is worked out anew on every call of a tool.
    static func serve(_ store: DocStore, mayAsk: Bool = false, folders: @autoclosure @escaping () -> [URL] = []) async {
        // stray prints from the engine must not land between the messages
        let out = FileHandle(fileDescriptor: dup(STDOUT_FILENO), closeOnDealloc: false)
        dup2(STDERR_FILENO, STDOUT_FILENO)
        let assistant = Assistant(store: store), server = assistant.server()
        assistant.mayAsk = mayAsk
        assistant.given = { [Footage.briefs] + folders() }
        do {
            for try await line in FileHandle.standardInput.bytes.lines where !line.isEmpty {
                server.take(Data(line.utf8)) { try? out.write(contentsOf: $0 + [0x0A]) }
            }
        } catch {}
        await server.rest()
    }
}
