import AppKit
import AVFoundation
import UniformTypeIdentifiers
@testable import Bombocut

/// One file brought into a project, used in the video or not.
struct Shot: Codable, Hashable, Identifiable {
    enum Kind: String, Codable { case video, photo, sound }
    var file: String              // in the Media folder
    var name: String              // as the person knows it
    var kind: Kind
    var length: Double
    var aspect: Double?
    var taken: Date?
    var hasSound = true
    /// The picked part (I and O on its thumbnail): what goes into the video.
    var from: Double?
    var to: Double?
    /// Turned from a file the Mac can't play, or a held picture: the clip made for it.
    var clip: Clip?
    /// The name it came with, when it was given another one.
    var original: String?
    /// The folders it lay in when a folder was dropped, the outer one first.
    var way: [String]?
    /// The filter that turns its log into normal colors, when the person wanted that (LogQuestion.swift).
    var converted: String?
    var id: String { file }
    var size: CGSize? { aspect.map { CGSize(width: $0 * 1000, height: 1000) } }

    /// What a model is told about it.
    var listed: Listed { Listed(media: file, title: original ?? name, length: length, sound: kind == .sound, still: clip?.still == true, taken: taken) }

    /// A new clip of it (the picked part).
    func made() -> Clip {
        var c = clip ?? Clip(mediaFile: file, sourceDuration: length)
        c.id = UUID()
        if clip == nil {
            c.aspect = aspect
            c.fill = true
            if let converted { c.filter = LookFilter(id: converted) }
            if let from { c.inPoint = max(0, from) }
            if let to, to > c.inPoint + 0.05 { c.outPoint = min(length, to) }
        }
        return c
    }
}

/// In which order the panel shows the footage.
enum ShotOrder: String, CaseIterable {
    case added, taken, name, length
    var title: String {
        switch self {
        case .added: L("As it was added", "Jak byly přidané")
        case .taken: L("When it was shot", "Čas natočení")
        case .name: L("Name", "Název")
        case .length: L("Length", "Délka")
        }
    }
    func sorted(_ all: [Shot], back: Bool) -> [Shot] {
        let n = all.enumerated().map { $0 }
        func by(_ less: (Shot, Shot) -> ComparisonResult) -> [Shot] {
            // (what is the same stays in the order it was added)
            n.sorted { a, b in switch less(a.element, b.element) { case .orderedAscending: !back; case .orderedDescending: back; case .orderedSame: a.offset < b.offset } }.map(\.element)
        }
        func compare<T: Comparable>(_ a: T, _ b: T) -> ComparisonResult { a < b ? .orderedAscending : a > b ? .orderedDescending : .orderedSame }
        switch self {
        case .added: return back ? all.reversed() : all
        case .taken:
            // nobody knows when some were shot: they are always at the end
            return by { a, b in a.taken.flatMap { x in b.taken.map { compare(x, $0) } } ?? .orderedSame }.filter { $0.taken != nil } + all.filter { $0.taken == nil }
        case .name: return by { $0.name.localizedStandardCompare($1.name) }
        case .length: return by { compare($0.kind == .photo ? 0 : $0.length, $1.kind == .photo ? 0 : $1.length) }
        }
    }
}

/// Which footage the panel shows.
struct ShotFilter: Codable, Equatable {
    var kind: Shot.Kind?
    var unused = false
    var isOn: Bool { kind != nil || unused }
}

/// The files of a project: kept next to it, the project's own format only knows what is on the timeline.
struct ShotList: Codable {
    var shots: [Shot] = []
    /// Passages picked from an interview.
    var picks: [Pick]?
    /// It opens on the page with the text.
    var talk: Bool?
    /// What of it the panel shows.
    var filter: ShotFilter?
    /// Its folders that are closed.
    var closed: Set<UUID>?
    /// The stretch of the timeline marked with In and Out, from and to.
    var marked: [Double]?
    /// How high single tracks are, and where the line between pictures and sounds is.
    var heights: [String: Double]?, line: Double?
    /// Stacks that are open.
    var stacks: Set<UUID>?
    /// The timeline that was open, all of the above belongs to it, and how the others were left.
    var on: UUID?, rest: [UUID: Left]?
    struct Left: Codable { var marked: [Double]?, heights: [String: Double]?, line: Double?, picks: [Pick]? }

    static let folder = Folders.support.appendingPathComponent("Shots", isDirectory: true)
    private static func url(_ id: UUID) -> URL { folder.appendingPathComponent(id.uuidString + ".json") }

    static func load(_ id: UUID) -> ShotList {
        var l = (try? JSONDecoder().decode(ShotList.self, from: Data(contentsOf: url(id)))) ?? ShotList()
        l.shots.removeAll { $0.file == Clip.gapFile }   // the first builds took an empty place for a shot
        return l
    }
    func save(_ id: UUID) {
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(self).write(to: Self.url(id), options: .atomic)
    }
    static func remove(_ id: UUID) { try? FileManager.default.removeItem(at: url(id)) }

    /// What is on the timeline and nobody told this list about (a project from the phone, or Claude's import).
    @MainActor
    mutating func add(missing p: Project) {
        let have = Set(shots.map(\.file))
        // (an empty place isn't a shot; clips on the higher tracks are)
        for c in p.footage.map(\.clip) where !have.contains(c.mediaFile) && !shots.contains(where: { $0.file == c.mediaFile }) && c.stack == nil && c.reversed == nil && !Files.isMade(c.mediaFile) {
            shots.append(Shot(file: c.mediaFile, name: Files.came(c.mediaFile), kind: c.still ? .photo : .video, length: c.sourceDuration, aspect: c.aspect, clip: c.still ? c : nil))
        }
    }
}

/// Where the media really is. A file on this disk is a clone in the Media folder and takes no space. One on another disk
/// stays there: the Media folder has a link to it, and a bookmark that lets the app open it again after a restart.
@MainActor
enum Files {
    private struct Known: Codable {
        var name: String
        var bookmark: Data?
        var path: String?
        var volume: String?
        /// The app made it out of a shot (a held picture, a clip turned backwards): it isn't footage of its own.
        var made: Bool?
    }
    static let store = Folders.support.appendingPathComponent("files.json")
    /// Another program over the same projects (the line to Claude): it reads this list and leaves it as it is.
    static var guest = false
    /// What the window wrote since.
    static func again() { if let k = try? JSONDecoder().decode([String: Known].self, from: Data(contentsOf: store)) { known = k; Reading.learn(k.mapValues(\.name)) } }
    private static var known: [String: Known] = (try? JSONDecoder().decode([String: Known].self, from: Data(contentsOf: store))) ?? [:]
    private static var open: [String: URL] = [:]

    private static func keep() {
        Reading.learn(known.mapValues(\.name))
        guard !guest else { return }
        try? FileManager.default.createDirectory(at: Folders.support, withIntermediateDirectories: true)
        try? JSONEncoder().encode(known).write(to: store, options: .atomic)
    }

    /// Names of files Claude took from a folder: the project knows them.
    private static var titles: [String: String] = [:]
    static func learn(_ d: ProjectDoc) { for s in d.spoken { if let t = s.title { titles[s.media] = t } } }

    /// Names given in the open project (see `Shelf`).
    static var given: [String: String] = [:]
    static func name(_ file: String) -> String { given[file] ?? came(file) }
    /// The name the file came with.
    static func came(_ file: String) -> String { known[file]?.name ?? BomboDance.of(file)?.title ?? (file.hasPrefix(OwnGif.madeName) ? "GIF" : nil) ?? (file.hasPrefix(Footage.cardName) ? L("Card", "Karta") : nil) ?? titles[file] ?? (file as NSString).deletingPathExtension }
    static func rename(_ file: String, _ name: String, made: Bool = false) { known[file, default: Known(name: name)].name = name; if made { known[file]?.made = true }; keep() }
    static func isMade(_ file: String) -> Bool { known[file]?.made == true || file.hasPrefix(OwnGif.madeName) || BomboDance.of(file) != nil }

    /// It can be opened now (asks the disk, what is on the screen reads `Grants.bad`).
    static func isHere(_ file: String) -> Bool { Reading.of(file) == .fine }

    /// Lets the app read the linked files of a project (once each while it runs, `afresh`: their disk may have come back).
    static func reach(_ files: Set<String>, afresh: Bool = false) {
        for f in files where afresh || open[f] == nil {
            guard let mark = known[f]?.bookmark else { continue }
            var stale = false
            guard let u = try? URL(resolvingBookmarkData: mark, options: [.withSecurityScope, .withoutUI, .withoutMounting], bookmarkDataIsStale: &stale) else { continue }
            _ = u.startAccessingSecurityScopedResource()
            open[f]?.stopAccessingSecurityScopedResource()
            open[f] = u
            if u.path != known[f]?.path, !guest { link(f, to: u) }
            if stale, !guest, let new = try? u.bookmarkData(options: .withSecurityScope) { known[f]?.bookmark = new; keep() }
        }
    }

    private static func link(_ file: String, to u: URL) {
        let at = Paths.mediaURL(file)
        try? FileManager.default.removeItem(at: at)
        try? FileManager.default.createSymbolicLink(at: at, withDestinationURL: u)
        known[file]?.path = u.path
        known[file]?.volume = (try? u.resourceValues(forKeys: [.volumeNameKey]))?.volumeName
        keep()
    }

    /// Where the links in the Media folder lead.
    static func links() -> [String: String] {
        let fm = FileManager.default
        return ((try? fm.contentsOfDirectory(atPath: Paths.media.path)) ?? []).reduce(into: [:]) { o, f in o[f] = try? fm.destinationOfSymbolicLink(atPath: Paths.mediaURL(f).path) }
    }
    /// A folder is called or lies differently now: what led into it leads there again.
    static func moved(from: String, to: String) {
        for (f, at) in links() where Reading.isIn(at, from) { link(f, to: URL(fileURLWithPath: to + Reading.plain(at).dropFirst(Reading.plain(from).count))) }
    }
    /// The footage was found in a folder the app may read: that is enough, only a file with a mark of its own gets a new one.
    static func lead(_ file: String, to u: URL) {
        if known[file]?.bookmark != nil { known[file]?.bookmark = try? u.bookmarkData(options: .withSecurityScope); open[file] = nil }
        link(file, to: u)
    }

    /// The person showed where a missing file is now.
    static func relink(_ file: String, to u: URL) throws {
        _ = u.startAccessingSecurityScopedResource()
        known[file, default: Known(name: u.deletingPathExtension().lastPathComponent)].bookmark = try? u.bookmarkData(options: .withSecurityScope)
        open[file] = u
        link(file, to: u)
        guard isHere(file) else { throw EditError(L("That file can't be opened.", "Ten soubor nejde otevřít.")) }
    }

    /// Whether the file should stay where it is: another disk, but not a camera card (that goes back into the camera).
    private nonisolated static func stays(_ u: URL) -> Bool {
        let v = try? u.resourceValues(forKeys: [.volumeURLKey, .volumeIsRemovableKey, .volumeIsLocalKey])
        // (in a test a disk image stands for a disk that stays connected)
        let image = SelfDrive.on && ProcessInfo.processInfo.environment["BOMBOCUT_IMAGE"] != nil
        guard let here = try? Paths.media.resourceValues(forKeys: [.volumeURLKey]).volume, let there = v?.volume else { return false }
        return here != there && (v?.volumeIsRemovable != true || image)
    }

    /// Brings a file into the Media folder and gives back its name there. `own`: always a new copy, never a link.
    static func bring(_ u: URL, own: Bool = false) async throws -> String {
        Paths.ensure()
        let name = u.deletingPathExtension().lastPathComponent
        let ext = u.pathExtension.isEmpty ? "mov" : u.pathExtension.lowercased()
        // the same file again: the one that is here already
        if !own, let f = known.first(where: { $0.value.path == u.path && isHere($0.key) })?.key { return f }
        let file = UUID().uuidString + "." + ext
        if !own, stays(u) {
            known[file] = Known(name: name, bookmark: try? u.bookmarkData(options: .withSecurityScope))
            open[file] = u
            link(file, to: u)
            return file
        }
        let to = Paths.mediaURL(file)
        try await Task.detached(priority: .userInitiated) { try FileManager.default.copyItem(at: u, to: to) }.value
        known[file] = Known(name: name)
        keep()
        return file
    }

    /// A file made here (a converted video, a held photo) under the name of what it was made from.
    static func note(_ file: String, name: String) { known[file] = Known(name: name); keep() }

    static func forget(_ files: Set<String>) {
        for f in files {
            try? FileManager.default.removeItem(at: Paths.mediaURL(f))
            known[f] = nil
        }
        keep()
    }
}

/// Bringing files in: what is what, and turning into something playable what isn't.
@MainActor @Observable
final class Bringing {
    var total = 0
    var done = 0
    var note = ""
    var part: Double?
    var problems: [String] = []
    private var stopped = false
    func stop() { stopped = true }
    /// For the person's own things (see `Files.bring`).
    private let own: Bool
    init(own: Bool = false) { self.own = own }

    static let types: [UTType] = [.movie, .video, .image, .audio, .folder]

    /// In which folders the files that were dropped last lay.
    private static var ways: [URL: [String]] = [:]
    /// The files in what was dropped, their folders remembered for `bring`.
    static func take(_ picked: [URL]) -> [URL] {
        let all = found(picked)
        ways = Dictionary(all.filter { !$0.way.isEmpty }) { a, _ in a }
        return all.map(\.file)
    }

    /// Folders cameras make for themselves say nothing.
    private nonisolated static func says(_ folder: String) -> Bool {
        let n = folder.uppercased(), card: Set<String> = ["DCIM", "PRIVATE", "M4ROOT", "CLIP", "XDROOT", "AVCHD", "BDMV", "STREAM", "CONTENTS", "VIDEO", "MP_ROOT", "SUB", "/", ""]
        return !card.contains(n) && n.range(of: "^[0-9]{3}[A-Z0-9_]{5}$", options: .regularExpression) == nil
    }

    /// The files in what was dropped: folders opened, the rest that makes no sense in a video left out.
    nonisolated static func files(_ picked: [URL]) -> [URL] { found(picked).map(\.file) }

    nonisolated static func found(_ picked: [URL]) -> [(file: URL, way: [String])] {
        var out: [(file: URL, way: [String])] = []
        for u in picked {
            var dir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: u.path, isDirectory: &dir) else { continue }
            if dir.boolValue {
                let all = FileManager.default.enumerator(at: u, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants])
                while let f = all?.nextObject() as? URL {
                    guard kind(f) != nil else { continue }
                    let inner = f.deletingLastPathComponent().pathComponents.suffix(max(0, (all?.level ?? 1) - 1))
                    out.append((f, ([u.lastPathComponent] + inner).filter(says)))
                }
            } else if kind(u) != nil { out.append((u, [])) }
        }
        return out
    }

    nonisolated static func kind(_ u: URL) -> Shot.Kind? {
        let old: Set<String> = ["mts", "m2ts", "avi", "mkv", "webm", "mpg", "ts", "mod", "tod"]
        if old.contains(u.pathExtension.lowercased()) { return .video }
        guard let t = UTType(filenameExtension: u.pathExtension) ?? (try? u.resourceValues(forKeys: [.contentTypeKey]))?.contentType else { return nil }
        if t.conforms(to: .movie) || t.conforms(to: .video) { return .video }
        if t.conforms(to: .image) { return .photo }
        return t.conforms(to: .audio) ? .sound : nil
    }

    func bring(_ urls: [URL]) async -> [(shot: Shot, from: URL)] {
        total = urls.count
        var out: [(shot: Shot, from: URL)] = []
        for u in urls {
            if stopped { break }
            let name = u.deletingPathExtension().lastPathComponent
            note = u.lastPathComponent
            part = nil
            let open = u.startAccessingSecurityScopedResource()
            do {
                var s = try await one(u, name)
                s.way = Self.ways[u]
                out.append((s, u))
            } catch {
                problems.append("\(u.lastPathComponent): \(inWords(error))")
            }
            _ = open   // stays open while the app runs: the file may be a link
            done += 1
        }
        return out
    }

    private func one(_ u: URL, _ name: String) async throws -> Shot {
        let cant = EditError(L("it can't be opened", "nejde otevřít"))
        if GifVideo.isAnimated(u) {
            let gif = try await GifVideo.make(from: u), d = try await Media.probe(gif.url).duration
            let c = Media.gifClip(gif, duration: d)
            Files.note(c.mediaFile, name: name)
            return Shot(file: c.mediaFile, name: name, kind: .photo, length: d, aspect: c.aspect, hasSound: false, clip: c)
        }
        switch Self.kind(u) {
        case .photo:
            // a logo stays see-through, so it can lie over the video
            if let i = await Task.detached(operation: { Self.clear(u) }).value,
               let v = try? await StillVideo.make(from: i, to: Paths.mediaURL(Clip.clearName + UUID().uuidString + ".mov"), alpha: true), let info = try? await Media.probe(v) {
                let c = StillVideo.clip(v, size: info.size)
                Files.note(c.mediaFile, name: name)
                return Shot(file: c.mediaFile, name: name, kind: .photo, length: c.sourceDuration, aspect: c.aspect, taken: Self.taken(u), hasSound: false, clip: c)
            }
            let v = try await StillVideo.make(fromImageAt: u), info = try await Media.probe(v)
            var c = StillVideo.clip(v, size: info.size)
            c.fill = true
            Files.note(c.mediaFile, name: name)
            return Shot(file: c.mediaFile, name: name, kind: .photo, length: c.sourceDuration, aspect: c.aspect, taken: Self.taken(u), hasSound: false, clip: c)
        case .sound:
            let f = try await Files.bring(u, own: own), a = AVURLAsset(url: Paths.mediaURL(f))
            guard try await !a.loadTracks(withMediaType: .audio).isEmpty else { throw EditError(L("there is no sound in it", "není v něm zvuk")) }
            return Shot(file: f, name: name, kind: .sound, length: try await a.load(.duration).seconds)
        case .video:
            switch await Task.detached(operation: { LegacyVideo.verdict(u) }).value {
            case .unsupported(let why): throw EditError(why)
            case .convert:
                part = 0
                let r = try await LegacyVideo.convert(u) { p in Task { @MainActor in self.part = p } }
                Files.note(r.url.lastPathComponent, name: name)
                return try await video(r.url.lastPathComponent, name, u)
            case .native: return try await video(try await Files.bring(u, own: own), name, u)
            }
        case nil: throw cant
        }
    }

    /// The picture, when some of it is see-through.
    private nonisolated static func clear(_ u: URL) -> CGImage? {
        guard let i = UIImage(contentsOfFile: u.path).flatMap(StillVideo.upright), ![.none, .noneSkipFirst, .noneSkipLast].contains(i.alphaInfo) else { return nil }
        let n = 96
        var small = [UInt8](repeating: 0, count: n * n)
        let drawn = small.withUnsafeMutableBytes { b -> Bool in
            guard let c = CGContext(data: b.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return false }
            c.draw(i, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        // (a soft edge of a photo isn't a hole in it)
        return drawn && small.filter { $0 < 200 }.count > n * n / 200 ? i : nil
    }

    private func video(_ file: String, _ name: String, _ from: URL) async throws -> Shot {
        let at = Paths.mediaURL(file)
        guard let info = try? await Media.probe(at), info.duration > 0.05 else { throw EditError(L("it can't be opened", "nejde otevřít")) }
        if let why = await CameraVideo.problem(at) { throw EditError(why) }
        let a = AVURLAsset(url: at)
        let sound = (try? await a.loadTracks(withMediaType: .audio))?.isEmpty == false
        var taken: Date?
        if let m = try? await a.load(.creationDate) { taken = try? await m.load(.dateValue) }
        return Shot(file: file, name: name, kind: .video, length: info.duration, aspect: info.size.height > 0 ? info.size.width / info.size.height : nil,
                    taken: taken ?? Self.taken(from), hasSound: sound)
    }

    private static func taken(_ u: URL) -> Date? { (try? u.resourceValues(forKeys: [.creationDateKey]))?.creationDate }
}
