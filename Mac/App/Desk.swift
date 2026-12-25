import AppKit
import AVFoundation
import SwiftUI
@testable import Bombocut

/// What a project starts from, the most usual first. The same ways are the answers to "What shall we do with it?".
enum Start: String, CaseIterable, Identifiable {
    case captions, reel, vlog, podcast, talk, blank
    var id: String { rawValue }
    var title: String {
        switch self {
        case .captions: L("Captions for a video", "Titulky k videu")
        case .reel: L("Reel from footage", "Reelsko ze záběrů")
        case .vlog: L("Vlog", "Vlog")
        case .podcast: L("Podcast", "Podcast")
        case .talk: L("Clips from an interview", "Klipy z rozhovoru")
        case .blank: L("Empty project", "Prázdný projekt")
        }
    }
    var note: String {
        switch self {
        case .captions: L("Drop a video in, the captions write themselves", "Vložíš video, titulky se napíšou samy")
        case .reel: L("A short vertical video, as long as you say", "Krátké video na výšku, délku si řekneš")
        case .vlog: L("You talk to the camera, your other shots go over it", "Mluvíš na kameru a ostatní záběry jdou přes řeč")
        case .podcast: L("A whole episode. Cross out a sentence and it leaves the video", "Celý díl. Škrtneš větu v textu a zmizí i z videa")
        case .talk: L("Short videos picked out of a long talk", "Z dlouhého povídání vybereš krátká videa")
        case .blank: L("Just the timeline", "Jen timeline")
        }
    }
    var icon: String {
        switch self {
        case .captions: "captions.bubble"
        case .reel: "film.stack"
        case .vlog: "person.crop.rectangle"
        case .podcast: "mic"
        case .talk: "text.quote"
        case .blank: "plus"
        }
    }
    /// More files at once make sense.
    var takesMore: Bool { self == .reel || self == .vlog || self == .podcast }
}

/// The whole app's state: where the person is, the projects, and what is just coming in.
@MainActor @Observable
final class Desk {
    static let shared = Desk()

    enum Place { case home, edit(Session), talk(Session) }
    private(set) var place = Place.home
    private(set) var projects: [Project] = []
    var tab = HomeTab.projects
    enum HomeTab: Hashable { case projects, styles }

    /// Files dropped on the window, waiting for "What shall we do with it?"
    var asked: [URL]?
    /// Footage of a reel, waiting for "How long?"
    var reel: [Shot]?
    /// Footage of a vlog, waiting for "What goes on the timeline?"
    var vlog: [Shot]?
    private(set) var bringing: Bringing?
    /// One sentence at the bottom of the window (what went wrong, what just happened).
    var says: Say?
    /// Find a function, while it is open.
    var finder: Finder?
    var settings: SettingsCard.Page?
    struct Say: Equatable { var text: String; var bad = false; var id = UUID() }

    @ObservationIgnored let store = DocStore()

    var session: Session? {
        switch place { case .home: nil; case .edit(let s), .talk(let s): s }
    }

    func say(_ text: String, bad: Bool = false) {
        let s = Say(text: text, bad: bad)
        withAnimation(.easeOut(duration: 0.2)) { says = s }
        Task {
            // (a longer text needs longer to be read)
            try? await Task.sleep(for: .seconds(bad ? 9 : max(5, Double(text.count) / 14)))
            if says == s { withAnimation(.easeOut(duration: 0.3)) { says = nil } }
        }
    }

    func refresh() {
        projects = store.projects()
        Files.reach(projects.reduce(into: []) { $0.formUnion($1.mediaFiles) })
        Grants.shared.look()
    }

    // MARK: Starting

    /// Files came into the window on the home screen.
    func drop(_ urls: [URL]) {
        if urls.contains(where: ProjectFiles.isOne) { return ProjectFiles.shared.open(urls) }
        let files = Bringing.take(urls)
        guard !files.isEmpty else { return say(L("There is nothing in it I can put into a video.", "Nic z toho do videa dát nejde."), bad: true) }
        withAnimation(.easeOut(duration: 0.18)) { asked = files }
    }

    func choose(for start: Start) {
        guard start != .blank else { return begin(.blank, []) }
        let p = NSOpenPanel()
        p.allowsMultipleSelection = start.takesMore
        p.canChooseDirectories = start.takesMore
        p.allowedContentTypes = start.takesMore ? Bringing.types : [.movie, .video]
        p.message = start.note
        p.prompt = L("Choose", "Vybrat")
        guard p.runModal() == .OK else { return }
        begin(start, Bringing.take(p.urls))
    }

    func chooseAny() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.canChooseDirectories = true
        p.allowedContentTypes = Bringing.types + [ProjectFiles.type]
        p.prompt = L("Choose", "Vybrat")
        if p.runModal() == .OK { drop(p.urls) }
    }

    func begin(_ start: Start, _ urls: [URL]) {
        withAnimation(.easeOut(duration: 0.18)) { asked = nil }
        guard !urls.isEmpty else { return start == .blank ? make(.blank, [], name: nil) : choose(for: start) }
        Task {
            let shots = await bring(urls)
            guard !shots.isEmpty else { return }
            let list = Self.byTime(shots), film = list.contains { $0.kind != .sound }
            if start == .reel, film {
                withAnimation(.easeOut(duration: 0.18)) { reel = list }
            } else if start == .vlog, film {
                withAnimation(.easeOut(duration: 0.18)) { vlog = list }
            } else { make(start, list, name: nil) }
        }
    }

    /// Brings files in with a card that says how far it is.
    func bring(_ urls: [URL]) async -> [Shot] { await LogQuestion.shared.treat(await bring(urls, own: false).map(\.shot)) }
    /// The same for the person's own things: always a real copy, also from another disk, and each with the file it came from.
    func bringOwn(_ urls: [URL]) async -> [(shot: Shot, from: URL)] { await bring(urls, own: true) }
    private func bring(_ urls: [URL], own: Bool) async -> [(shot: Shot, from: URL)] {
        let b = Bringing(own: own)
        let show = Task { try? await Task.sleep(for: .milliseconds(350)); if !Task.isCancelled { withAnimation { bringing = b } } }
        let shots = await b.bring(urls)
        show.cancel()
        withAnimation { bringing = nil }
        if !b.problems.isEmpty { say(b.problems.prefix(3).joined(separator: "\n"), bad: true) }
        return shots
    }

    /// Footage in the order it was shot, sounds last.
    static func byTime(_ s: [Shot]) -> [Shot] {
        s.enumerated().sorted { a, b in
            if (a.element.kind == .sound) != (b.element.kind == .sound) { return b.element.kind == .sound }
            if let x = a.element.taken, let y = b.element.taken, x != y { return x < y }
            return a.element.name == b.element.name ? a.offset < b.offset : a.element.name.localizedStandardCompare(b.element.name) == .orderedAscending
        }.map(\.element)
    }

    /// How long each piece is in a video of `total` seconds: the same for all, a shot shorter than that gives the rest
    /// to the others.
    nonisolated static func share(_ lengths: [Double], total: Double) -> [Double] {
        var out = [Double](repeating: 0, count: lengths.count), left = total, open = Array(lengths.indices)
        while !open.isEmpty {
            let each = left / Double(open.count), short = open.filter { lengths[$0] <= each }
            guard !short.isEmpty else { for i in open { out[i] = each }; break }
            for i in short { out[i] = lengths[i]; left -= lengths[i] }
            open.removeAll { short.contains($0) }
        }
        return out
    }

    /// The shape of a podcast and a vlog: lying, as the first camera that lies. Standing only when everything stands.
    nonisolated static func shape(_ film: [Shot]) -> Canvas {
        let lying = film.first { ($0.aspect ?? 1.78) >= 1 }
        return Media.canvas(for: (lying ?? film.first)?.size)
    }

    /// `length`: a reel's length, nil leaves the shots whole. `talk`: a vlog keeps only what is said once it is known.
    func make(_ start: Start, _ shots: [Shot], name: String?, length: Double? = nil, talk: Bool = false) {
        withAnimation(.easeOut(duration: 0.18)) { reel = nil; vlog = nil }
        let film = shots.filter { $0.kind != .sound }
        var p = Project(name: name ?? fresh(start, shots))
        p.canvas = switch start {
        case .reel: Canvas(ratioW: 9, ratioH: 16)
        case .vlog, .podcast: Self.shape(film)
        // (a logo or a GIF lies in a video, it doesn't give it its shape)
        default: Media.canvas(for: film.first { !$0.isWhole }?.size)
        }
        if start == .vlog { p.rig = Rig(Rig.vlog) }
        if start == .podcast { p.rig = Rig(Rig.podcast) }
        // (more cameras or a sound of its own: they come to the timeline once it is known how they lie on each other)
        if start == .podcast, shots.filter({ $0.kind != .photo }).count > 1 {} else if start != .blank || film.count == 1 {
            p.clips = film.map { $0.made() }
            if p.rig != nil, p.canvas.aspect > 1 {
                // a standing shot in a lying video is seen whole
                for k in p.clips.indices where (p.clips[k].aspect ?? 1.78) < 1 { p.clips[k].fill = false }
            }
            if start == .reel, let length {
                for (k, d) in Self.share(p.clips.map(\.duration), total: length).enumerated() where p.clips[k].duration > d + 0.02 {
                    // from the middle: the start and the end of a shot is the hand on the camera
                    let rest = p.clips[k].duration - d
                    p.clips[k].inPoint += rest / 2
                    p.clips[k].outPoint = p.clips[k].inPoint + d
                }
            }
        }
        if start == .reel, let music = shots.first(where: { $0.kind == .sound }), p.duration > 0 {
            var a = AudioItem(file: music.file, name: music.name, sourceDuration: music.length, start: 0, duration: min(music.length, p.duration))
            a.fadeOut = 1.5
            p.audio = [a]
        }
        do {
            var d = ProjectDoc(p), shelf = Shelf()
            shelf.lay(shots.map { ($0.file, $0.way ?? []) }, into: nil) { _ in UUID() }
            d.take(shelf: shelf)
            try store.add(d)
            var l = ShotList()
            l.shots = shots
            l.save(p.id)
        } catch { return say(inWords(error), bad: true) }
        open(p.id, start: start, talk: talk)
    }

    /// A name nobody has to think about: the file's own, or the day.
    private func fresh(_ start: Start, _ shots: [Shot]) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: Tongue.czech ? "cs" : "en")
        f.setLocalizedDateFormatFromTemplate("d MMMM")
        let kind = switch start { case .reel: "Reel, "; case .vlog: "Vlog, "; case .podcast: "Podcast, "; default: "Video, " }
        let base = shots.filter { $0.kind != .sound }.count == 1 ? shots[0].name : kind + f.string(from: Date())
        let have = Set(store.projects().map(\.name))
        return have.contains(base) ? (2...).lazy.map { "\(base) \($0)" }.first { !have.contains($0) }! : base
    }

    // MARK: Opening and closing

    @ObservationIgnored private var opening: UUID?
    func open(_ id: UUID, start: Start? = nil, talk: Bool = false) {
        // a double click asks twice; two open copies of one project would each show something else
        guard opening != id, session?.id != id else { return }
        opening = id
        Task {
            defer { opening = nil }
            do {
                let s = try await Session.open(id, store: store)
                if start == .talk { s.talk = true }
                withAnimation(.easeOut(duration: 0.2)) { place = s.talk ? .talk(s) : .edit(s) }
                s.began(start)
                if talk { s.waitForTalk() }
            } catch { say(inWords(error), bad: true) }
        }
    }

    func goHome() {
        guard let s = session else { return }
        s.close()
        withAnimation(.easeOut(duration: 0.2)) { place = .home }
        refresh()
    }

    /// Straight from one project to another.
    func swap(to id: UUID) {
        session?.close()
        open(id)
        refresh()
    }

    /// The interview's clips are picked, or the person wants its timeline.
    func editInstead() { if case .talk(let s) = place { s.talk = false; withAnimation { place = .edit(s) } } }
    func talkInstead() { if case .edit(let s) = place { s.stage.pause(); s.talk = true; withAnimation { place = .talk(s) } } }

    // MARK: Projects

    func rename(_ id: UUID, _ name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return }
        Task {
            try? await store.session(id) { d in try d.change(L("Rename", "Přejmenovat")) { $0.name = n } }
            refresh()
        }
    }

    func duplicate(_ p: Project) {
        var q = p
        q.id = UUID()
        q.created = Date()
        q.modified = Date()
        q.name = p.name + L(" copy", " kopie")
        ShotList.load(p.id).save(q.id)
        Task {
            do {
                var d = ProjectDoc(q)
                d.take(shelf: try await store.copy(p.id).shelf)
                try store.add(d)
            } catch { say(inWords(error), bad: true) }
            refresh()
        }
    }

    func delete(_ p: Project) {
        let a = NSAlert()
        a.messageText = L("Delete \"\(p.name)\"?", "Smazat \"\(p.name)\"?")
        a.informativeText = L("Your original files stay where they are.", "Tvoje původní soubory zůstanou, kde jsou.")
        a.addButton(withTitle: L("Delete", "Smazat")).hasDestructiveAction = true
        a.addButton(withTitle: L("Cancel", "Zrušit"))
        guard a.runModal() == .alertFirstButtonReturn else { return }
        remove(p)
    }

    func remove(_ p: Project) {
        // only what no other project uses, its list of files included
        let mine = p.mediaFiles.union(ShotList.load(p.id).shots.map(\.file))
        let others = projects.filter { $0.id != p.id }.reduce(into: Set<String>()) { $0.formUnion($1.mediaFiles); $0.formUnion(ShotList.load($1.id).shots.map(\.file)) }
        try? FileManager.default.removeItem(at: Paths.projects.appendingPathComponent(p.id.uuidString + ".json"))
        try? FileManager.default.removeItem(at: store.root.appendingPathComponent(p.id.uuidString))
        ShotList.remove(p.id)
        Posters.shared.forget(p.id)
        // (the person's own things and the app's dances are for all projects)
        let free = mine.subtracting(others).filter { !AtHand.shared.has($0) && BomboDance.of($0) == nil }, places = AtHand.places
        Task {
            // (another one may still have it in its steps back)
            let used = await Task.detached(priority: .utility) { OwnThing.used(free, in: places) }.value
            Files.forget(free.subtracting(used).filter { !AtHand.shared.has($0) })
        }
        refresh()
    }
}

/// The pictures of projects on the home screen: the last frame seen in the editor, or the first frame of the first clip.
@MainActor @Observable
final class Posters {
    static let shared = Posters()
    private(set) var images: [UUID: NSImage] = [:]
    @ObservationIgnored private var asked: Set<UUID> = []
    private static let folder = Folders.caches.appendingPathComponent("posters", isDirectory: true)
    private static func url(_ id: UUID) -> URL { folder.appendingPathComponent(id.uuidString + ".jpg") }

    func want(_ p: Project) {
        guard images[p.id] == nil, !asked.contains(p.id) else { return }
        if let i = NSImage(contentsOf: Self.url(p.id)) { images[p.id] = i; return }
        guard let c = p.footage.first(where: { !$0.clip.isOff })?.clip else { return }
        asked.insert(p.id)
        Task {
            let g = AVAssetImageGenerator(asset: AVURLAsset(url: Paths.mediaURL(c.mediaFile)))
            g.appliesPreferredTrackTransform = true
            g.maximumSize = CGSize(width: 900, height: 900)
            guard let i = try? await g.image(at: CMTime(seconds: c.inPoint + min(0.5, c.duration / 2), preferredTimescale: 600)).image else { return }
            images[p.id] = NSImage(cgImage: i, size: .zero)
        }
    }

    func put(_ id: UUID, _ i: CGImage) {
        images[id] = NSImage(cgImage: i, size: .zero)
        asked.insert(id)
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        try? NSBitmapImageRep(cgImage: i).representation(using: .jpeg, properties: [.compressionFactor: 0.8])?.write(to: Self.url(id))
    }

    func forget(_ id: UUID) { images[id] = nil; asked.remove(id); try? FileManager.default.removeItem(at: Self.url(id)) }
}
