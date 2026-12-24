import AppKit
import SwiftUI
@testable import Bombocut

/// The line to Claude. The app itself is the program Claude starts (`Bombocut mcp`): it has the same projects and the
/// same rights as the window, talks through its input and output, opens no port and needs no server.
@MainActor @Observable
final class ClaudeLink {
    static let shared = ClaudeLink()

    /// A line that is or was open: written by the program Claude started.
    struct Line: Codable { var pid: Int32; var since = Date() }
    /// A folder the person let Claude into.
    struct Folder: Codable, Hashable, Identifiable { var path: String; var mark: Data; var id: String { path }; var name: String { (path as NSString).lastPathComponent } }

    /// The lines that are or were open: the Claude app and Claude Code can be here at once.
    private(set) var lines: [Line] = []
    /// Claude has a line open now.
    private(set) var isOn = false
    /// What models did last, the newest first.
    private(set) var acts: [Activity] = []
    private(set) var folders: [Folder] = []
    /// Claude asks to be let into a folder.
    private(set) var asks: [FolderAsk] = []
    @ObservationIgnored private var eyes: [DispatchSourceFileSystemObject] = []
    @ObservationIgnored private var again: Task<Void, Never>?
    @ObservationIgnored private var later: Task<Void, Never>?
    @ObservationIgnored private var inHand: InHand?

    /// It was here at least once, so the window has a place for it.
    var isKnown: Bool { !lines.isEmpty || !acts.isEmpty }

    private static let lineURL = Folders.support.appendingPathComponent("claude.json")
    private static let foldersURL = Folders.support.appendingPathComponent("claude-folders.json")

    // MARK: In the window

    func begin() {
        Preparing.begin()
        refresh()
        folders = Self.saved()
        let acts = Desk.shared.store.root.appendingPathComponent("activity", isDirectory: true)
        for u in [Folders.support, acts, Paths.projects, FolderAsk.folder(Desk.shared.store)] {
            try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
            let fd = Darwin.open(u.path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let e = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
            e.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.soon(projects: u == Paths.projects) } }
            e.setCancelHandler { Darwin.close(fd) }
            e.resume()
            eyes.append(e)
        }
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in MainActor.assumeIsolated { ClaudeLink.shared.tell(); Desk.shared.session?.takeIdeas() } }
    }

    @ObservationIgnored private var projects = false
    private func soon(projects p: Bool) {
        projects = projects || p
        guard again == nil else { return }
        again = Task {
            try? await Task.sleep(for: .milliseconds(200))
            again = nil
            refresh()
            // a project Claude made or changed shows on the home screen by itself
            if projects, Desk.shared.session == nil { Desk.shared.refresh() }
            projects = false
        }
    }

    private func refresh() {
        lines = Self.written()
        look()
        acts = Activity.all(Desk.shared.store)
        hear()
        // between two steps it thinks: it still works, until it is quiet for a while
        // (and it may leave without an answer to its question)
        if later == nil, !asks.isEmpty || acts.contains(where: recent) { later = Task { try? await Task.sleep(for: .seconds(5)); later = nil; refresh() } }
    }

    /// Nobody tells when Claude is closed.
    private func look() {
        let on = lines.contains { Running.is($0.pid) }
        if on != isOn { isOn = on }
    }
    private static func written() -> [Line] { (try? JSONDecoder().decode([Line].self, from: Data(contentsOf: lineURL))) ?? [] }

    private func recent(_ a: Activity) -> Bool { a.isRunning || isOn && (a.ended.map { Date().timeIntervalSince($0) < 12 } ?? false) }

    /// What it does in this project (or with footage, before there is any project).
    func work(_ id: UUID?) -> Activity? { acts.first { recent($0) && $0.project == id && (id == nil || Desk.shared.store.access(id!, $0.who).see != .nothing) } }

    /// What the person has open and picked, so "make it like this one" works.
    private func tell() {
        look()
        let store = Desk.shared.store
        guard let s = Desk.shared.session else {
            if inHand != nil { inHand = nil; try? FileManager.default.removeItem(at: InHand.url(store)) }
            return
        }
        guard !s.stage.playing else { return }
        var h = InHand(project: s.id, playhead: (s.stage.time * 1000).rounded() / 1000, selected: s.picked.sorted { $0.uuidString < $1.uuidString }, range: s.range.map { [$0.lowerBound, $0.upperBound] })
        if let was = inHand { h.at = was.at }
        guard h != inHand else { return }
        h.at = Date()
        inHand = h
        try? h.write(store)
    }

    // MARK: Folders

    static func saved() -> [Folder] { (try? JSONDecoder().decode([Folder].self, from: Data(contentsOf: foldersURL))) ?? [] }
    private func keep() { try? JSONEncoder().encode(folders).write(to: Self.foldersURL, options: .atomic) }

    func addFolder() {
        let o = NSOpenPanel()
        o.canChooseFiles = false
        o.canChooseDirectories = true
        o.message = L("Claude will be able to look into this folder and save finished videos there.", "Claude se bude moct dívat do téhle složky a ukládat do ní hotová videa.")
        o.prompt = L("Let in", "Pustit")
        if o.runModal() == .OK, let u = o.url { letIn(u) }
    }
    func letIn(_ u: URL) {
        guard let m = try? u.bookmarkData(options: .withSecurityScope) else { return }
        folders.removeAll { $0.path == u.path }
        folders.append(Folder(path: u.path, mark: m))
        keep()
        Grants.shared.openFolders()
        Grants.shared.look()
    }
    /// The mark of a folder in the list was made anew (it moved, or the old one is no good any more).
    func renewed(_ f: Folder, _ new: Folder) {
        if folders.isEmpty { folders = Self.saved() }
        guard let k = folders.firstIndex(where: { $0.path == f.path }) else { return }
        folders[k] = new
        keep()
    }

    /// Questions about folders, on the screen as soon as they come.
    private func hear() {
        let store = Desk.shared.store
        var now = FolderAsk.all(store).filter(\.isOpen)
        for k in now.indices where !now[k].shown {
            now[k].shown = true
            try? now[k].write(store)
            if !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }
        }
        if now != asks { withAnimation(.easeOut(duration: 0.2)) { asks = now } }
    }

    /// Only the person answers, here. A folder the app can already read (Movies) is let in at once, for another one the
    /// system wants to see it picked: its own window opens right in that folder.
    func answer(_ a: FolderAsk, _ yes: Bool) {
        var a = a
        if yes {
            let u = URL(fileURLWithPath: a.folder, isDirectory: true)
            if a.isPath, (try? FileManager.default.contentsOfDirectory(atPath: u.path)) != nil, (try? u.bookmarkData(options: .withSecurityScope)) != nil {
                letIn(u)
                a.gave = u.path
            } else {
                let o = NSOpenPanel()
                (o.canChooseFiles, o.canChooseDirectories) = (false, true)
                if a.isPath { o.directoryURL = u }
                o.message = L("Let Claude into \"\(u.lastPathComponent)\"? It will look for footage there and save finished videos there.", "Pustit Claude do složky „\(u.lastPathComponent)“? Bude v ní hledat záběry a ukládat do ní hotová videa.")
                o.prompt = L("Let in", "Pustit")
                guard !SelfDrive.on, o.runModal() == .OK, let picked = o.url else { return }
                letIn(picked)
                a.gave = picked.path
            }
        }
        a.answer = yes ? .yes : .no
        try? a.write(Desk.shared.store)
        withAnimation(.easeOut(duration: 0.2)) { asks.removeAll { $0.id == a.id } }
        if yes { Desk.shared.say(L("Claude can look into \"\((a.gave! as NSString).lastPathComponent)\" now.", "Claude se teď může dívat do složky „\((a.gave! as NSString).lastPathComponent)“.")) }
    }
    func dropFolder(_ f: Folder) { folders.removeAll { $0.path == f.path }; keep(); Grants.shared.dropped(f) }

    // MARK: Connecting

    static var app: String { Bundle.main.executablePath ?? "" }
    /// For Claude Code, in one line.
    static var command: String { "claude mcp add bombocut -- \"\(app)\" mcp" }
    private static let claudeApp = "com.anthropic.claudefordesktop"
    static var hasClaude: Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: claudeApp) != nil }

    /// Makes the extension and opens it: the Claude app asks the person and adds it by itself.
    func connect() {
        do {
            let dir = Folders.caches.appendingPathComponent("claude", isDirectory: true), u = dir.appendingPathComponent("Bombocut.mcpb")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try Self.bundle().write(to: u, options: .atomic)
            guard let claude = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.claudeApp) else { throw EditError(L("The Claude app isn't on this Mac.", "Na tomhle Macu není appka Claude.")) }
            if SelfDrive.on { return }
            NSWorkspace.shared.open([u], withApplicationAt: claude, configuration: .init()) { _, e in
                if let e { Task { @MainActor in Desk.shared.say(inWords(e), bad: true) } }
            }
        } catch { Desk.shared.say(inWords(error), bad: true) }
    }

    /// The extension: what the program is called and how to start it. The program is this app, wherever it lies.
    static func bundle() throws -> Data {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "2.0.0"
        let version = (v.split(separator: ".").map(String.init) + ["0", "0"]).prefix(3).joined(separator: ".")
        let manifest: [String: Any] = [
            "manifest_version": "0.3", "name": "bombocut", "display_name": "Bombocut", "version": version,
            "description": L("Claude edits videos in Bombocut on this Mac.", "Claude stříhá videa v Bombocutu na tomhle Macu."),
            "author": ["name": "Bombocut"],
            "server": ["type": "binary", "entry_point": "server/bombocut", "mcp_config": ["command": "/bin/sh", "args": ["${__dirname}/server/bombocut"], "env": [String: String]()]] as [String: Any],
            "compatibility": ["platforms": ["darwin"]],
        ]
        let script = """
        #!/bin/sh
        # Bombocut itself is the program, this only finds it.
        app='\(app.replacingOccurrences(of: "'", with: "'\\''"))'
        [ -x "$app" ] || app="$(mdfind "kMDItemCFBundleIdentifier == '\(Bundle.main.bundleIdentifier ?? "")'" | head -n 1)/Contents/MacOS/Bombocut"
        exec "$app" mcp

        """
        return Zip.make([("manifest.json", try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])), ("server/bombocut", Data(script.utf8))])
    }

    /// What the person wrote for Claude goes to the clipboard and the Claude app comes forward: nothing is sent by itself.
    func hand(_ text: String, _ project: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(L("In Bombocut, project \"\(project)\": ", "V Bombocutu, projekt \"\(project)\": ") + text, forType: .string)
        guard let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.claudeApp) else { return Desk.shared.say(L("Copied. Paste it to Claude with ⌘V.", "Zkopírováno. V Claude to vlož pomocí ⌘V.")) }
        Desk.shared.say(L("Copied. Paste it in the Claude app with ⌘V.", "Zkopírováno. V appce Claude to vlož pomocí ⌘V."))
        if !SelfDrive.on { NSWorkspace.shared.openApplication(at: u, configuration: .init()) }
    }

    // MARK: On the other end

    /// `Bombocut mcp`: the program Claude starts. No window, no icon in the Dock.
    static func serve() async {
        Files.guest = true
        try? JSONEncoder().encode(written().filter { Running.is($0.pid) } + [Line(pid: getpid())]).write(to: lineURL, options: .atomic)
        let store = DocStore()
        // everything in the window's list counts, also what isn't in the video and what an older version put there
        store.list = { ShotList.load($0).shots.map(\.listed) }
        Footage.language = { WordsJob.language }
        /// The files of all projects can be read here too, also of those that come later.
        let reach = Task {
            var was: Date?, disks: [String] = []
            while !Task.isCancelled {
                let now = [Files.store, ShotList.folder].compactMap { (try? FileManager.default.attributesOfItem(atPath: $0.path))?[.modificationDate] as? Date }.max()
                let there = (try? FileManager.default.contentsOfDirectory(atPath: "/Volumes")) ?? [], other = there != disks && !disks.isEmpty
                Grants.shared.openFolders(afresh: other)
                if now != was || was == nil || other {
                    (was, disks) = (now, there)
                    Files.again()
                    Files.reach(store.projects().reduce(into: []) { $0.formUnion($1.mediaFiles); $0.formUnion(ShotList.load($1.id).shots.map(\.file)) }, afresh: other)
                }
                try? await Task.sleep(for: .seconds(2))
            }
        }
        // looked up on every call, so what the person adds or takes away in Settings counts at once
        await BombocutTool.serve(store, mayAsk: true, folders: {
            Grants.shared.openFolders()
            return saved().compactMap { Grants.shared.url($0) }
        }())
        reach.cancel()
    }
}

/// A zip with a few small files, not packed. (The system can only zip a whole folder, with the folder in it.)
enum Zip {
    static func make(_ files: [(String, Data)]) -> Data {
        var out = Data(), list = Data()
        func put(_ d: inout Data, _ v: Int, _ bytes: Int) { for k in 0..<bytes { d.append(UInt8((v >> (8 * k)) & 0xff)) } }
        for (name, body) in files {
            let at = out.count, crc = Int(crc(body)), n = Data(name.utf8)
            func head(_ d: inout Data) {
                put(&d, 0x0800, 2)   // names in UTF-8
                put(&d, 0, 2)
                put(&d, 0, 2)
                put(&d, 0x5821, 2)   // 1. 1. 2024
                put(&d, crc, 4)
                put(&d, body.count, 4)
                put(&d, body.count, 4)
                put(&d, n.count, 2)
                put(&d, 0, 2)
            }
            put(&out, 0x04034b50, 4); put(&out, 20, 2); head(&out)
            out += n + body
            put(&list, 0x02014b50, 4); put(&list, 0x0314, 2); put(&list, 20, 2); head(&list)
            put(&list, 0, 2); put(&list, 0, 2); put(&list, 0, 2)
            put(&list, 0o100755 << 16, 4)
            put(&list, at, 4)
            list += n
        }
        let start = out.count
        out += list
        put(&out, 0x06054b50, 4); put(&out, 0, 2); put(&out, 0, 2); put(&out, files.count, 2); put(&out, files.count, 2)
        put(&out, list.count, 4); put(&out, start, 4); put(&out, 0, 2)
        return out
    }
    private static func crc(_ d: Data) -> UInt32 {
        var c: UInt32 = 0xffffffff
        for b in d {
            c ^= UInt32(b)
            for _ in 0..<8 { c = (c >> 1) ^ (c & 1 == 1 ? 0xedb88320 : 0) }
        }
        return ~c
    }
}

// MARK: - What it did

extension Session {
    /// One task of Claude in this project.
    struct Done: Identifiable { var id: String; var title: String; var parts: [String]; var at: Date; var version: ProjectDoc.SavedVersion?; var isLast: Bool }

    /// What Claude did here and still holds, the newest first.
    var done: [Done] {
        // what came after a version the person went back to isn't in the video any more
        var log: [ProjectDoc.LogLine] = []
        for l in doc.log where !l.undone {
            if l.what.hasPrefix("back to "), let v = doc.versions.first(where: { l.what.hasPrefix("back to \($0.id),") }) { log.removeAll { $0.rev > v.rev } }
            log.append(l)
        }
        let last = doc.undoStack.last.flatMap { u in doc.log.last { $0.rev == u.rev } }?.job
        return doc.jobs.reversed().compactMap { j in
            let l = log.filter { $0.job == j.id }
            guard let at = l.last?.at else { return nil }
            var parts: [String] = []
            for x in l where x.what != j.title && !parts.contains(x.what) { parts.append(x.what) }
            return Done(id: j.id, title: j.title, parts: parts, at: at, version: doc.versions.first { $0.id == j.version }, isLast: j.id == last)
        }
    }

    /// The person's own last version, when Claude did more than one thing since.
    var mine: ProjectDoc.SavedVersion? {
        var jobs: [String] = []
        for l in doc.log.reversed() where !l.undone && l.undoes == nil {
            guard case .model = l.who else { break }
            if let j = l.job, !jobs.contains(j) { jobs.append(j) }
        }
        guard jobs.count > 1, doc.log.contains(where: { $0.who == .person }), let j = doc.jobs.first(where: { $0.id == jobs.last }) else { return nil }
        return doc.versions.first { $0.id == j.version }
    }

    func goBack(to v: ProjectDoc.SavedVersion) {
        guard let (v, old) = try? store.saved(v.id, of: doc) else { return Desk.shared.say(L("This version isn't here any more.", "Tahle verze už tu není."), bad: true) }
        step { try $0.goBack(to: v, old) }
        Desk.shared.say(L("Back at the version from \(v.at.hour). ⌘Z takes it back.", "Jsi zpátky na verzi z \(v.at.hour). ⌘Z to vrátí."))
    }

    func decide(_ p: ProjectDoc.Proposal, _ yes: Bool) {
        step { d in
            if yes { _ = try d.accept(p.id) } else { try d.reject(p.id) }
        }
        if yes { Desk.shared.say(L("Done. ⌘Z takes it back.", "Použito. ⌘Z to vrátí.")) }
    }

    /// Whether models may see and change this project.
    var claudeMay: Bool { get { _ = allowed; return store.access(id, "claude").see != .nothing } set {
        let a = newValue ? Access() : Access(see: .nothing, trust: .ask)
        for who in Set(["claude", Access.everyone] + ClaudeLink.shared.acts.map(\.who)) { try? store.allow(id, who, a) }
        allowed += 1
    } }
}

extension ProjectDoc.Proposal {
    /// Why it wants it, in its words, or at least how much it is.
    var whys: [String] {
        let w = edits.filter(\.open).compactMap(\.why).filter { !$0.isEmpty }
        return w.isEmpty ? [Tongue.count(edits.filter(\.open).count, ("change", "changes"), ("změna", "změny", "změn"))] : w
    }
}

extension Date {
    /// "9:55", or "22. 12. 9:55" on another day.
    var hour: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: Tongue.czech ? "cs" : "en")
        f.setLocalizedDateFormatFromTemplate(Calendar.current.isDateInToday(self) ? "jmm" : "dMjmm")
        return f.string(from: self)
    }
}

extension Activity {
    /// In the person's words.
    var says: String {
        guard isRunning else { return L("Thinking about what comes next", "Přemýšlí, co dál") }
        return switch tool {
        case "look", "projects", "library": L("Looking at the project", "Dívá se na projekt")
        case "words", "listen": L("Reading what is said", "Čte, co se říká")
        case "frames": L("Looking at the picture", "Prohlíží si obraz")
        case "organize": L("Sorting the footage", "Uklízí záběry")
        case "footage", "storyboard", "takes", "voices": L("Going through the footage", "Prochází záběry")
        case "start": L("Starting projects", "Zakládá projekty")
        case "check": L("Checking the result", "Kontroluje výsledek")
        case "export": L("Making the video file", "Dělá hotové video")
        case "write": L("Saving captions and texts", "Ukládá titulky a texty")
        case "undo": L("Taking its edit back", "Vrací svoji úpravu")
        default: what ?? L("Editing", "Stříhá")
        }
    }
}

// MARK: - In the window

/// In the top bar, once Claude has been connected.
struct ClaudeButton: View {
    let s: Session
    private let link = ClaudeLink.shared
    var body: some View {
        if link.isKnown {
            let w = s.claudeMay ? link.work(s.id) : nil
            Button { withAnimation(.easeOut(duration: 0.14)) { s.showsClaude.toggle() } } label: {
                HStack(spacing: 7) {
                    Circle().fill(w != nil ? Ink.lime : s.claudeMay && link.isOn ? Ink.soft : Ink.faint.opacity(0.5)).frame(width: 7, height: 7)
                    Text(w != nil ? L("Claude is working", "Claude pracuje") : "Claude")
                }
            }.buttonStyle(Plain(on: s.showsClaude)).help(w?.says ?? L("What Claude did here", "Co tu Claude udělal"))
        }
    }
}

struct ClaudePanel: View {
    let s: Session
    private let link = ClaudeLink.shared
    @State private var text = ""
    var body: some View {
        let done = s.done, w = link.work(s.id), open = s.doc.proposals.filter(\.open)
        // (on the page with the text they are right there)
        let clips = s.talk ? 0 : s.picks.filter(\.isIdea).count
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Claude").font(.head).foregroundStyle(Ink.text)
                    Text(!s.claudeMay ? L("Stopped. It doesn't see this project and can't change it.", "Zastaveno. Do tohohle projektu nevidí a nic v něm nezmění.")
                         : link.isOn ? L("Connected. It sees the words and pictures of this project.", "Připojený. Vidí přepis a snímky z tohohle projektu.")
                         : L("Not running now. Open Claude and it connects by itself.", "Teď neběží. Otevři Claude a připojí se sám.")).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                Button(s.claudeMay ? L("Stop", "Zastavit") : L("Let it in", "Pustit zpátky")) { s.claudeMay.toggle() }.buttonStyle(Plain())
                    .help(s.claudeMay ? L("Claude won't see this project and won't change it", "Claude do projektu neuvidí a nic v něm nezmění") : "")
            }.padding(16)
            if let w, s.claudeMay {
                VStack(alignment: .leading, spacing: 7) {
                    Text(w.says).font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.text).lineLimit(2)
                    if let n = w.note, !n.isEmpty { Text(n).font(.small).foregroundStyle(Ink.soft).lineLimit(1).truncationMode(.middle) }
                    Bar(part: w.isRunning ? w.done : nil).frame(height: 4)
                }.padding(12).background(RoundedRectangle(cornerRadius: 10).fill(Ink.control)).padding(.horizontal, 16).padding(.bottom, 14)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if !open.isEmpty || clips > 0 {
                        title(L("It suggests", "Navrhuje"))
                        if clips > 0 {
                            row(L("\(Tongue.count(clips, ("clip", "clips"), ("", "", ""))) from the interview", "\(Tongue.count(clips, ("", ""), ("klip", "klipy", "klipů"))) z rozhovoru"), [], nil) {
                                Button(L("Show", "Ukázat")) { s.showsClaude = false; Desk.shared.talkInstead() }.buttonStyle(Plain())
                            }
                        }
                        ForEach(open, id: \.id) { p in
                            row(p.title, p.whys, nil) {
                                Button(L("No", "Zahodit")) { s.decide(p, false) }.buttonStyle(Plain(bare: true))
                                Button(L("Do it", "Použít")) { s.decide(p, true) }.buttonStyle(Plain())
                            }
                        }
                    }
                    if !done.isEmpty { title(L("Done", "Hotovo")) }
                    ForEach(done) { d in
                        row(d.title, d.parts, d.at) {
                            if d.isLast { Button(L("Undo", "Vrátit")) { s.undo() }.buttonStyle(Plain()) } else if let v = d.version {
                                Button(L("Undo up to here", "Vrátit až sem")) { s.goBack(to: v) }.buttonStyle(Plain()).help(L("The project as it was before this. What came later goes too.", "Projekt, jaký byl předtím. Zmizí i to, co přišlo potom."))
                            }
                        }
                    }
                    if done.isEmpty, open.isEmpty, clips == 0, w == nil {
                        Text(L("Nothing here yet. Tell Claude what the video should be, and it shows here what it did. Everything can be undone.",
                               "Zatím nic. Řekni Claude, jaké má video být, a tady uvidíš, co udělal. Všechno jde vrátit."))
                            .font(.body13).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true).padding(.bottom, 14)
                    }
                }.padding(.horizontal, 16)
            }.frame(maxHeight: 330).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 10) {
                if let v = s.mine { Button(L("Back to my version from \(v.at.hour)", "Zpět na moji verzi z \(v.at.hour)")) { s.goBack(to: v) }.buttonStyle(Plain()) }
                HStack(spacing: 8) {
                    TextField(L("Write what it should do…", "Napiš, co má udělat…"), text: $text, axis: .vertical).textFieldStyle(.plain).font(.body13).lineLimit(1...4).onSubmit { hand() }
                        .padding(.horizontal, 11).padding(.vertical, 9).background(RoundedRectangle(cornerRadius: 9).fill(Ink.control))
                    Button { hand() } label: { Image(systemName: "arrow.up.forward.app") }.buttonStyle(Plain(big: true)).disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                        .help(L("Copies it and opens Claude", "Zkopíruje to a otevře Claude")).accessibilityLabel(L("To Claude", "Do Claude"))
                }
            }.padding(16).padding(.top, -4)
        }
        .frame(width: 380).background(RoundedRectangle(cornerRadius: 14).fill(Ink.panel)).overlay(RoundedRectangle(cornerRadius: 14).stroke(Ink.line))
        .clipShape(RoundedRectangle(cornerRadius: 14)).onTop("claude").shadow(color: .black.opacity(0.3), radius: 24, y: 10)
    }
    private func hand() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        link.hand(t, s.p.name)
        text = ""
    }
    private func title(_ t: String) -> some View { Text(t).font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.soft).padding(.bottom, 4) }
    private func row(_ title: String, _ parts: [String], _ at: Date?, @ViewBuilder _ buttons: () -> some View) -> some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(Ink.text).lineLimit(2)
                if !parts.isEmpty { Text(parts.joined(separator: ", ")).font(.small).foregroundStyle(Ink.soft).lineLimit(2) }
            }
            Spacer(minLength: 4)
            if let at { Text(at.hour).font(.system(size: 11).monospacedDigit()).foregroundStyle(Ink.faint) }
            buttons()
        }.padding(.vertical, 8).overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1) }.padding(.bottom, 2)
    }
}
