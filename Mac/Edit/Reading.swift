import AVFoundation
import os

/// Whether a file of a project can be read now, and if not, why. Three reasons with three different remedies: the system
/// doesn't let the app in (the person has to pick the folder), its disk isn't connected (it comes back by itself), or it
/// isn't where it was. And a file that is there but nothing plays from it.
///
/// Footage that is only linked lies outside of the app: `FileManager.fileExists` says yes also to a file the app may not
/// open, so the only honest answer is to open it.
enum Reading: Hashable, Sendable {
    case fine, locked, away(disk: String), gone, broken

    /// Asks the disk (quick, but not for free: a long list of files belongs off the main thread).
    static func of(_ file: String) -> Reading {
        guard file != Clip.gapFile else { return .fine }
        return of(Paths.mediaURL(file))
    }
    static func of(_ u: URL) -> Reading {
        let fd = Darwin.open(u.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        if fd >= 0 { close(fd); return .fine }
        switch errno {
        case EPERM, EACCES: return .locked
        case ENOENT, ENOTDIR, ELOOP, ENXIO, EIO, ENODEV: return disk(of: target(u).path).map { .away(disk: $0) } ?? .gone
        default: return .fine   // (too many files open, a signal: that says nothing about the file)
        }
    }

    /// Where the footage itself lies: what the link in Media leads to, or the file in Media.
    static func target(_ file: String) -> URL { target(Paths.mediaURL(file)) }
    static func target(_ u: URL) -> URL {
        guard let to = try? FileManager.default.destinationOfSymbolicLink(atPath: u.path) else { return u }
        return URL(fileURLWithPath: to, relativeTo: u.deletingLastPathComponent()).absoluteURL
    }

    /// The disk a path is on when that isn't connected now.
    static func disk(of path: String) -> String? {
        let p = path.split(separator: "/", maxSplits: 2).map(String.init)
        guard p.count > 1, p[0] == "Volumes" else { return nil }
        // (a folder left behind in /Volumes isn't a disk)
        var all = stat(), one = stat()
        guard stat("/Volumes", &all) == 0, stat("/Volumes/" + p[1], &one) == 0, one.st_dev != all.st_dev else { return p[1] }
        return nil
    }

    /// Those of the files that can't be read.
    static func bad(_ files: some Sequence<String>) -> [String: Reading] {
        files.reduce(into: [:]) { out, f in let r = of(f); if r != .fine { out[f] = r } }
    }

    // MARK: Folders

    /// One place has two names: /private/tmp/x is /tmp/x.
    static func plain(_ path: String) -> String { ["/private/tmp/", "/private/var/"].contains { path.hasPrefix($0) } ? String(path.dropFirst(8)) : path }
    static func isIn(_ path: String, _ folder: String) -> Bool { let f = plain(folder); return plain(path).hasPrefix(f.hasSuffix("/") ? f : f + "/") }

    /// The fewest folders these are all in, and never somebody's whole Desktop or disk when nothing lies right on it.
    /// `one`: just what they have in common.
    static func roots(_ dirs: Set<String>, one: Bool = false) -> [String] {
        func parts(_ d: String) -> [String] { d.split(separator: "/").map(String.init) }
        func common(_ g: [[String]]) -> String { "/" + g.dropFirst().reduce(g.first ?? []) { a, b in zip(a, b).prefix { $0 == $1 }.map(\.0) }.joined(separator: "/") }
        let all = dirs.sorted().map(parts)
        guard !all.isEmpty else { return [] }
        if one { return [common(all)] }
        // /Volumes/Disk/Folder, /Users/name/Desktop/Folder
        let groups = Dictionary(grouping: all) { p in p.prefix(p.first == "Volumes" ? 3 : 4).joined(separator: "/") }
        return groups.values.map(common).sorted()
    }

    // MARK: What is there and doesn't play

    /// There is a picture (`sound`: a sound) in it that opens.
    static func plays(_ a: AVURLAsset, sound: Bool = false) async -> Bool {
        guard let t = try? await a.loadTracks(withMediaType: sound ? .audio : .video).first else { return false }
        if sound { return (try? await t.load(.timeRange)) != nil }
        return (try? await t.load(.preferredTransform, .timeRange, .nominalFrameRate, .formatDescriptions)) != nil
    }

    private static let met = OSAllocatedUnfairLock(initialState: [String: Reading]())
    /// What a video that was put together had to do without: the window looks at those again.
    static var missed: [String: Reading] { met.withLock { $0 } }
    static func miss(_ file: String, _ r: Reading) { met.withLock { $0[file] = r == .fine ? nil : r } }

    /// Before a video is made: also opens what can be read, a damaged file would leave a hole in it.
    static func check(_ p: Project) async -> [String: Reading] {
        let seen = p.shownFiles, heard = Set(p.audio.filter { !$0.isOff }.map(\.file)).subtracting(seen)
        var out = bad(seen.union(heard))
        let open = (seen.map { ($0, false) } + heard.map { ($0, true) }).filter { out[$0.0] == nil && $0.0 != Clip.gapFile }
        // (a few at a time, hundreds of files opened at once are too much for the system)
        await withTaskGroup(of: String?.self) { g in
            var rest = open.makeIterator()
            func next() { if let (f, sound) = rest.next() { g.addTask { await plays(AVURLAsset(url: Paths.mediaURL(f)), sound: sound) ? nil : f } } }
            for _ in 0..<8 { next() }
            for await f in g { if let f { out[f] = .broken }; next() }
        }
        return out
    }

    // MARK: In words

    private static let titles = OSAllocatedUnfairLock(initialState: [String: String]())
    /// Names of files as the person knows them (the window's list, the project's footage).
    static func learn(_ names: [String: String]) { titles.withLock { $0.merge(names) { $1 } } }
    static func learn(_ d: ProjectDoc) { learn(d.spoken.reduce(into: [:]) { if let t = $1.title { $0[$1.media] = t } }) }
    static func name(_ file: String) -> String { titles.withLock { $0[file] } ?? (target(file).lastPathComponent as NSString).deletingPathExtension }

    /// Why, in a few words, in the language of the app.
    var why: String {
        let cs = AppLanguage.current == "cs"
        switch self {
        case .fine: return ""
        case .locked: return cs ? "Chybí povolení ke čtení" : "No permission to read it"
        case .away(let d): return cs ? "Disk „\(d)“ není připojený" : "The disk \"\(d)\" isn't connected"
        case .gone: return cs ? "Soubor není tam, kde byl" : "The file isn't where it was"
        case .broken: return cs ? "Soubor nejde přehrát" : "The file can't be played"
        }
    }

    /// The files by why they can't be read, those a person can do something about first.
    static func groups(_ bad: [String: Reading]) -> [(why: Reading, files: [String])] {
        var by: [Reading: [(file: String, name: String)]] = [:]
        for (f, r) in bad { by[r, default: []].append((f, name(f))) }
        let whys: [Reading] = by.keys.sorted { a, b in a.order == b.order ? a.why < b.why : a.order < b.order }
        return whys.map { r in
            let files = by[r]!.sorted { a, b in a.name == b.name ? a.file < b.file : a.name.localizedStandardCompare(b.name) == .orderedAscending }
            return (r, files.map(\.file))
        }
    }
    private var order: Int {
        switch self { case .locked: 0; case .away: 1; case .gone: 2; case .broken: 3; case .fine: 4 }
    }

    /// For a model: which footage is missing, why, and what the person can do about it (nil: all of it can be read).
    static func note(_ bad: [String: Reading], _ d: ProjectDoc? = nil) -> String? {
        guard !bad.isEmpty else { return nil }
        if let d { learn(d) }
        return groups(bad).map { g in
            let n = g.files.map { f in (d?.spoken.first { $0.media == f }?.name).map { "\($0) \"\(name(f))\"" } ?? "\"\(name(f))\"" }
            let list = n.prefix(12).joined(separator: ", ") + (n.count > 12 ? " and \(n.count - 12) more" : "")
            switch g.why {
            case .locked: return "the app isn't allowed to read \(list). The person opens this project in the Bombocut window and presses \"Allow the folder\" at the top (in Czech: Povolit složku), once for all of them"
            case .away(let disk): return "\(list): the disk \"\(disk)\" they are on isn't connected"
            case .gone: return "\(list): the file isn't where it was. The person can show where it is now in the Bombocut window"
            case .broken: return "\(list): the file is there and can't be played, it is damaged or not a video"
            case .fine: return ""
            }
        }.joined(separator: "; ")
    }
}

extension Project {
    /// The files whose picture is in the video.
    var shownFiles: Set<String> {
        func of(_ c: Clip) -> [String] { c.isGap || c.isOff ? [] : [c.mediaFile] + (c.stack ?? []).flatMap(of) }
        return Set(clips.flatMap(of)).union(overlays.filter { !$0.isOff }.flatMap { o -> [String] in
            if let c = o.clip?.clip { return of(c) }
            if case .video(let f, _, _) = o.kind { return [f] }
            return []
        })
    }
    /// Everything that is seen or heard on any timeline (what a clip was before it was turned backwards isn't).
    var neededFiles: Set<String> { videos.reduce(into: []) { $0.formUnion($1.ownNeeded) } }
    private var ownNeeded: Set<String> { shownFiles.union(audio.filter { !$0.isOff }.map(\.file)).union(overlays.filter { !$0.isOff }.compactMap(\.kind.mediaFile)) }
}
