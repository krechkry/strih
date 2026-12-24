import AVFoundation
import AppKit
import CoreImage
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A folder of footage, on the disk or in iCloud Drive: what is in it, measured. Every file is measured once, the
/// results lie in `Footage/` next to the projects. The files themselves are only read.
@MainActor
enum Footage {
    /// Goes up when the measuring changes, older results are measured again.
    nonisolated static let version = 8
    nonisolated static var store: URL { Folders.support.appendingPathComponent("Footage", isDirectory: true) }

    /// Where briefs from the phone wait: a folder in iCloud Drive.
    nonisolated static let briefs = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/Bombocut zadání", isDirectory: true)

    /// Off in tests: the speech model would have to be downloaded.
    static var transcribes = true
    /// The model that turns speech into words is on this Mac. It is never downloaded from here: only the person does that.
    static var hears: () -> Bool = { transcribes && SpeechModels.complete(.parakeet) }
    static var ears: (URL, Double, String) async throws -> [Spoken.Word] = { try await Listening.words($0, length: $1, language: $2) }
    /// How the picture is measured. Tests hold it here.
    static var eyes: @Sendable (URL, String?, URL, @escaping @Sendable (Double) -> Void) async throws -> Watching.Result = { try await Watching.watch($0, filter: $1, kept: $2, progress: $3) }
    /// What is spoken in footage nobody said it about.
    static var language: () -> String = { "cs" }
    /// How much of the Mac the measuring may take: less when nobody waits for it.
    @TaskLocal nonisolated static var pace = TaskPriority.userInitiated

    struct Found {
        var url: URL
        var file: FootageFile
    }

    /// Every video, photo and sound of a folder and the folders in it, in the order it was shot (sounds last).
    static func files(in folder: URL) throws -> [URL] {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDir) else { throw EditError("there is no folder \(folder.path)") }
        guard isDir.boolValue else { return kind(folder) == nil ? [] : [folder] }
        let walk = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsPackageDescendants])
        var out: [URL] = []
        while let u = walk?.nextObject() as? URL {
            var url = u
            // (what was made from the footage is not footage)
            if u.lastPathComponent == Delivery.folderName { walk?.skipDescendants(); continue }
            let name = u.lastPathComponent
            // (an older system shows a file that is only in iCloud as ".name.icloud")
            if name.hasPrefix("."), name.hasSuffix(".icloud") { url = u.deletingLastPathComponent().appendingPathComponent(String(name.dropFirst().dropLast(7))) } else if name.hasPrefix(".") { continue }
            // (a folder of links is a choice of footage that lies elsewhere)
            if kind(url) != nil { out.append((try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true ? url.resolvingSymlinksInPath() : url) }
        }
        return Array(Set(out.map(\.standardizedFileURL))).sorted { $0.path < $1.path }
    }

    nonisolated static func kind(_ url: URL) -> FootageFile.Kind? {
        guard let t = UTType(filenameExtension: url.pathExtension.lowercased()) else { return nil }
        if t.conforms(to: .audio) { return .sound }
        if t.conforms(to: .image) { return .photo }
        return t.conforms(to: .movie) || t.conforms(to: .video) ? .video : ["mts", "m2ts", "mkv"].contains(url.pathExtension.lowercased()) ? .video : nil
    }

    /// Measures a folder. `progress`: a line for every file as it is done. `words`: without the picture.
    static func look(at folder: URL, language: String? = nil, again: Bool = false, words: Bool = false, progress: @escaping (String) -> Void = { _ in }) async throws -> [Found] {
        let urls = try files(in: folder)
        guard !urls.isEmpty else { return [] }
        try await bring(urls, progress: progress)
        var out: [Found] = [], next = 0, done = 0
        try await withThrowingTaskGroup(of: Found.self) { group in
            func add() {
                guard next < urls.count else { return }
                let u = urls[next]
                next += 1
                group.addTask { Found(url: u, file: try await measure(u, language: language, again: again, words: words)) }
            }
            // two at once: one listens while the other looks
            for _ in 0..<2 { add() }
            while let f = try await group.next() {
                done += 1
                progress("\(done)/\(urls.count) \(f.file.name)")
                out.append(f)
                add()
            }
        }
        return out.sorted(by: before)
    }

    nonisolated static func before(_ a: Found, _ b: Found) -> Bool {
        if (a.file.kind == .sound) != (b.file.kind == .sound) { return b.file.kind == .sound }
        let (x, y) = (a.file.shot ?? .distantFuture, b.file.shot ?? .distantFuture)
        return x == y ? a.file.name.localizedStandardCompare(b.file.name) == .orderedAscending : x < y
    }

    /// The same file has the same key wherever it lies: its size and a print of its beginning and end.
    nonisolated static func key(_ url: URL) throws -> String {
        let f = try FileHandle(forReadingFrom: url)
        defer { try? f.close() }
        let size = try f.seekToEnd(), part = min(size, 1 << 18)
        var h = SHA256()
        h.update(data: Data("\(size)".utf8))
        try f.seek(toOffset: 0)
        h.update(data: try f.read(upToCount: Int(part)) ?? Data())
        try f.seek(toOffset: size - part)
        h.update(data: try f.read(upToCount: Int(part)) ?? Data())
        return h.finalize().prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    private struct Saved: Codable { var version: Int, language: String, file: FootageFile }

    nonisolated private static func at(_ key: String, _ ext: String) -> URL { store.appendingPathComponent(key + "." + ext) }

    /// What was measured before, when it is still good. `heard`: its sound and words, `whole`: its picture too.
    /// `language`: nil takes the words in whatever language they are.
    private static func saved(_ key: String, _ language: String?) -> (saved: Saved, heard: Bool, whole: Bool)? {
        guard let d = try? Data(contentsOf: at(key, "json")), let s = try? JSONDecoder().decode(Saved.self, from: d), s.version == version else { return nil }
        let other = language != nil && s.language != language && !s.file.words.isEmpty
        let heard = !(other || s.file.unheard == true) || !hears()
        return (s, heard, heard && s.file.unseen != true)
    }

    /// What is known about a file, measured now when it isn't yet. The window and the line to a model are two programs:
    /// whoever comes second waits for the first one and takes what it found. `words`: only its sound and what is said,
    /// that is a minute for an hour of talk, the picture takes many times longer.
    static func measure(_ url: URL, language: String? = nil, again: Bool = false, words: Bool = false, step: (FootageFile) -> Void = { _ in }) async throws -> FootageFile {
        let key = try key(url)
        func named(_ f: FootageFile) -> FootageFile { var f = f; f.name = url.lastPathComponent; return f }
        if !again, let s = saved(key, language), words ? s.heard : s.whole, isTold(key, words: s.saved.file.words.count) { return named(s.saved.file) }
        return try await InWork.alone(key, url.lastPathComponent) { meter in
            let was = again ? nil : saved(key, language), spoken = language ?? was?.saved.language ?? Self.language()
            if let was, words ? was.heard : was.whole, isTold(key, words: was.saved.file.words.count) { return named(was.saved.file) }
            if again { forgetVoices(key) }
            var f: FootageFile, levels: [Float]
            // (every part is kept as soon as it is known: the next one takes long, or it fails)
            @MainActor func keep() {
                try? JSONEncoder().encode(Saved(version: version, language: spoken, file: f)).write(to: at(key, "json"), options: .atomic)
                (open[key], mutes[key]) = (f.unheard == true || f.unseen == true ? nil : f, nil)
                step(f)
            }
            try? FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
            if let was {
                (f, levels) = (was.saved.file, Self.levels(of: key) ?? [])
                // (or they were written down in another language)
                if was.saved.language != spoken, !f.words.isEmpty { f.unheard = true }
            } else {
                if again { try? FileManager.default.removeItem(at: at(key, "part")) }
                (f, levels) = try await fresh(url, key: key)
                try? Data(levels.map { UInt8(min(200, max(0, ($0 + 100) * 2))) }).write(to: at(key, "levels"), options: .atomic)
                keep()
            }
            heard = [:]
            meter.sound = 0.5
            var failed: Error?
            if f.unheard == true, hears() {
                do {
                    f.words = Edges.settle(try await ears(url, f.length, spoken), levels)
                    f.unheard = nil
                    f.talk = Watching.talk(f.moments, f.words)
                    keep()
                } catch { failed = error }
            }
            if !isTold(key, words: f.words.count) {
                meter.sound = 0.85
                try await tell(url, f)
                step(f)
            }
            meter.sound = 1
            if !words, f.unseen == true {
                try Task.checkCancellation()
                f = try await look(url, f, meter)
                keep()
            }
            if let failed { throw failed }
            return f
        }
    }

    /// Measures a file of the Media folder, and remembers which one it is: the window gives files names of its own.
    @discardableResult
    static func measure(media: String, at url: URL? = nil, language: String? = nil, words: Bool = false) async throws -> FootageFile {
        let url = url ?? Paths.mediaURL(media)
        func remember(_ f: FootageFile) {
            try? FileManager.default.createDirectory(at: names, withIntermediateDirectories: true)
            let n = Note(key: f.key, version: version, mute: f.unheard == true, words: f.words.count, blind: f.unseen)
            try? JSONEncoder().encode(n).write(to: names.appendingPathComponent(media), options: .atomic)
            notes[media] = n.mute || n.blind == true ? nil : n
        }
        do {
            let f = try await measure(url, language: language, words: words, step: remember)
            remember(f)
            return f
        } catch {
            // (only its words couldn't be written down)
            if let k = try? key(url), let f = known(k) { remember(f) }
            throw error
        }
    }

    /// The little that has to be known about many files at once, without reading all that was measured.
    private struct Note: Codable { var key: String, version: Int, mute: Bool, words: Int, blind: Bool? }
    nonisolated private static var names: URL { store.appendingPathComponent("names", isDirectory: true) }
    private static var notes: [String: Note] = [:]

    private static func note(_ media: String) -> Note? {
        if let n = notes[media] { return n }
        let n = (try? Data(contentsOf: names.appendingPathComponent(media))).flatMap { try? JSONDecoder().decode(Note.self, from: $0) }
        // (its words and picture may still come, from another program too)
        notes[media] = n?.mute == true || n?.blind == true ? nil : n
        return n
    }

    /// The print of a file, once it was measured.
    static func key(_ s: Spoken) -> String? {
        s.key ?? note(s.media)?.key ?? (s.media.hasPrefix("f-") ? String((s.media as NSString).deletingPathExtension.dropFirst(2)) : nil)
    }

    /// Someone speaks in it and nobody could write it down yet.
    static func isMute(_ s: Spoken) -> Bool { note(s.media)?.mute ?? (known(s)?.unheard == true) }
    /// What is said and heard in a file and by which voice is known, or as much of it as this Mac can tell.
    static func isHeard(_ s: Spoken) -> Bool {
        guard let n = note(s.media), n.version == version else { return known(s).map { ($0.unheard != true || !hears()) && isTold($0.key, words: $0.words.count) } ?? false }
        return (!n.mute || !hears()) && isTold(n.key, words: n.words)
    }
    /// The picture isn't measured, only the sound.
    static func isBlind(_ s: Spoken) -> Bool { note(s.media).map { $0.blind == true } ?? (known(s)?.unseen == true) }
    /// Everything is known about a file.
    static func isDone(_ s: Spoken) -> Bool { isHeard(s) && !isBlind(s) }
    static func isSilent(_ s: Spoken) -> Bool { note(s.media).map { !$0.mute && $0.words == 0 } ?? false }

    /// Who is in the parts that were needed before the picture of the file was measured.
    private static var glimpses: [String: (parts: [FootageFile.Span], moments: [FootageFile.Moment])] = [:]

    /// The picture of long footage takes minutes, an edit needs to know only where faces are in the seconds it uses.
    static func glimpse(_ s: Spoken, _ from: Double, _ to: Double) async {
        guard let f = known(s), f.unseen == true, f.problem == nil, to > from else { return }
        let was = glimpses[f.key] ?? ([], [])
        guard !was.parts.contains(where: { $0.from <= from + 0.1 && $0.to >= to - 0.1 }) else { return }
        let inside = Paths.mediaURL(s.media), url = FileManager.default.fileExists(atPath: inside.path) ? inside : s.path.map { URL(fileURLWithPath: $0) } ?? inside
        let m = await Watching.faces(url, filter: f.filter, from, to)
        let now = glimpses[f.key] ?? ([], [])
        glimpses[f.key] = (now.parts + [.init(from: from, to: to)], (now.moments.filter { $0.at < from || $0.at > to } + m).sorted { $0.at < $1.at })
    }

    /// What was measured before about a file.
    static func known(_ key: String) -> FootageFile? {
        guard var f = kept(key) else { return nil }
        if f.unseen == true, let g = glimpses[key] { f.moments = g.moments } else if f.unseen != true { glimpses[key] = nil }
        return f
    }

    private static func kept(_ key: String) -> FootageFile? {
        if let f = open[key] { return f }
        // (one that waits for its words is asked for at every edit)
        let written = (try? FileManager.default.attributesOfItem(atPath: at(key, "json").path))?[.modificationDate] as? Date
        if let m = mutes[key], m.at == written { return m.file }
        let f = (try? Data(contentsOf: at(key, "json"))).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
        // (its words and picture may still come, from another program too)
        guard f?.version == version else { return nil }
        if f?.file.unheard != true, f?.file.unseen != true { (open[key], mutes[key]) = (f?.file, nil) } else if let w = written, let f { mutes[key] = (w, f.file) }
        return f?.file
    }

    static func known(_ s: Spoken) -> FootageFile? {
        guard let k = key(s), var f = known(k) else { return nil }
        if s.still == true { (f.kind, f.dated, f.good, f.passes) = (.photo, s.taken != nil, [], []) }
        // (the same bytes may have been measured under another name)
        if let p = s.path { f.name = (p as NSString).lastPathComponent } else if let t = s.title { f.name = t }
        // (a file made into another one lost its date, the window kept it)
        if let t = s.taken, s.still == true || !f.dated { f.shot = t }
        return f
    }

    /// The little an edit can't do without, read in a moment: how big the picture is and whether it is log.
    static func quick(_ url: URL) async throws -> FootageFile {
        var f = FootageFile(key: "", name: url.lastPathComponent, kind: kind(url) ?? .video)
        guard f.kind == .video else { return f }
        let info = try await Media.probe(url)
        (f.length, f.width, f.height) = (info.duration, Int(info.size.width.rounded()), Int(info.size.height.rounded()))
        f.problem = await CameraVideo.problem(url)
        f.filter = await LogFootage.kind(url)?.filter
        return f
    }

    private static var open: [String: FootageFile] = [:]
    private static var mutes: [String: (at: Date, file: FootageFile)] = [:]

    private static var heard: [String: [Float]] = [:]

    private static func levels(of key: String) -> [Float]? { (try? Data(contentsOf: at(key, "levels")))?.map { Float($0) / 2 - 100 } }

    /// How loud the sound of a file is every 10 ms, for the edges of words. Of footage that was measured, or of a file
    /// in the Media folder.
    static func levels(_ s: Spoken) async -> [Float] {
        // (files of a folder have no name in the Media folder yet)
        let name = key(s) ?? s.media
        if let l = heard[name] { return l }
        var l: [Float] = []
        if let k = key(s), let d = levels(of: k) { l = d }
        else if FileManager.default.fileExists(atPath: Paths.mediaURL(s.media).path) { l = (await Listening.listen(Paths.mediaURL(s.media)))?.levels ?? [] }
        heard[name] = l
        return l
    }

    /// What the file is and how it sounds. The words come after it (`unheard`: someone speaks in it), then the picture
    /// (`unseen`).
    private static func fresh(_ url: URL, key: String) async throws -> (FootageFile, [Float]) {
        var f = FootageFile(key: key, name: url.lastPathComponent, kind: kind(url) ?? .video)
        let camera = await Task.detached(priority: pace) { RecordedDate.shot(url) ?? MovieDate.of(url) }.value
        f.shot = camera ?? (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.creationDateKey]))?.creationDate
        f.dated = camera != nil
        if f.kind == .photo {
            if let s = CGImageSourceCreateWithURL(url as CFURL, nil), let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any] {
                let w = p[kCGImagePropertyPixelWidth] as? Int ?? 0, h = p[kCGImagePropertyPixelHeight] as? Int ?? 0
                (f.width, f.height) = (p[kCGImagePropertyOrientation] as? Int ?? 1) > 4 ? (h, w) : (w, h)
            }
            let r = await Task.detached(priority: pace) { Watching.watch(photo: url) }.value
            (f.moments, f.tags, f.night) = (r.moments, r.tags, r.night)
            return (f, [])
        }
        let asset = AVURLAsset(url: url)
        if f.kind == .video {
            guard let info = try? await Media.probe(url), let track = try? await asset.loadTracks(withMediaType: .video).first else {
                f.problem = "it doesn't open as a video"
                return (f, [])
            }
            (f.length, f.width, f.height) = (info.duration, Int(info.size.width.rounded()), Int(info.size.height.rounded()))
            f.fps = Double((try? await track.load(.nominalFrameRate)) ?? 0)
            f.problem = await CameraVideo.problem(url)
            if f.problem != nil { return (f, []) }
            if let log = await LogFootage.kind(url) {
                f.filter = log.filter
                switch log {
                case .appleLog: f.log = "Apple Log"
                case .sLog3(.cine): f.log = "S-Log3 S-Gamut3.Cine"
                case .sLog3(.full): f.log = "S-Log3 S-Gamut3"
                }
            } else if (try? await track.load(.mediaCharacteristics))?.contains(.containsHDRVideo) == true { f.log = "HDR" }
        } else {
            f.length = ((try? await asset.load(.duration))?.seconds) ?? 0
            guard f.length > 0 else { f.problem = "it doesn't open as a sound"; return (f, []) }
        }

        var levels: [Float] = []
        if let s = await Listening.listen(url) {
            f.hasSound = true
            levels = s.levels
            (f.loudness, f.floor, f.sounds, f.noise) = (s.loudness.map(round1), s.floor.map(round1), s.sounds, s.noise)
            if f.kind != .video, s.music > 0.3 { f.song = await Listening.song(url) }
            if s.voice, f.song == nil { f.unheard = true }
        }
        if f.kind == .video { f.unseen = true }
        return (f, levels)
    }

    /// How the picture looks and moves.
    private static func look(_ url: URL, _ file: FootageFile, _ meter: InWork.Meter) async throws -> FootageFile {
        var f = file
        let part = at(f.key, "part"), p = try await eyes(url, f.filter, part) { meter.picture = $0 }
        try? FileManager.default.removeItem(at: part)
        meter.picture = 1
        (f.moments, f.tags, f.night) = (p.moments, p.tags, p.night)
        f.passes = Moving.passes(p.steps, length: f.length)
        // (a camera that never holds still, someone running with it: what is sharpest and calmest of that)
        let steady = f.passes.map { x in let b = Moving.best(x); return FootageFile.Good(from: b.from, to: b.to, score: x.score) }.filter { $0.to - $0.from >= 1.2 }
        f.good = steady.isEmpty ? Watching.good(p.moments, length: f.length) : steady
        f.talk = Watching.talk(f.moments, f.words)
        f.unseen = nil
        return f
    }

    nonisolated private static func round1(_ v: Double) -> Double { (v * 10).rounded() / 10 }

    // MARK: iCloud Drive

    nonisolated private static let cloudKeys: Set<URLResourceKey> = [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey, .fileSizeKey]

    /// The file lies whole on this Mac.
    nonisolated static func isHere(_ url: URL) -> Bool {
        var u = url
        u.removeAllCachedResourceValues()
        guard let v = try? u.resourceValues(forKeys: cloudKeys) else { return FileManager.default.fileExists(atPath: url.path) }
        guard v.isUbiquitousItem == true else { return true }
        return v.ubiquitousItemDownloadingStatus == .current || v.ubiquitousItemDownloadingStatus == .downloaded
    }

    /// Downloads what is only in iCloud, and waits for it.
    static func bring(_ urls: [URL], progress: (String) -> Void = { _ in }) async throws {
        let missing = urls.filter { !isHere($0) }
        guard !missing.isEmpty else { return }
        let size = missing.reduce(Int64(0)) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
        let free = (try? missing[0].deletingLastPathComponent().resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? .max
        guard size < free - 5_000_000_000 else { throw EditError("there isn't room on this Mac to download the footage from iCloud: it has \(size / 1_000_000_000) GB, free are \(free / 1_000_000_000) GB") }
        progress("downloading \(missing.count) files from iCloud (\(size / 1_000_000) MB)")
        for u in missing { try FileManager.default.startDownloadingUbiquitousItem(at: u) }
        var left = missing, quiet = Date()
        while !left.isEmpty {
            try await Task.sleep(for: .seconds(1))
            let still = left.filter { !isHere($0) }
            if still.count < left.count { quiet = Date(); progress("\(still.count) files still in iCloud") }
            left = still
            // (a big file can take long, but an hour without one done means there is no connection)
            if Date().timeIntervalSince(quiet) > 3600 { throw EditError("iCloud isn't sending \(left[0].lastPathComponent), check the connection") }
        }
    }

    // MARK: What else lies in the folder

    /// Notes (the brief), LUTs and caption presets (also inside a project shared from the iPhone).
    static func others(in folder: URL) -> (notes: [(name: String, text: String)], luts: [URL], presets: [URL]) {
        let all = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).sorted { $0.path < $1.path }
        func some(_ ext: Set<String>) -> [URL] { all.filter { ext.contains($0.pathExtension.lowercased()) && !$0.lastPathComponent.hasPrefix(".") } }
        let notes = some(["txt", "md", "rtf"]).compactMap { u -> (String, String)? in
            let text = u.pathExtension.lowercased() == "rtf" ? try? NSAttributedString(url: u, options: [:], documentAttributes: nil).string : try? String(contentsOf: u, encoding: .utf8)
            return text.map { (u.lastPathComponent, String($0.prefix(6000))) }
        }
        return (notes, some(["cube"]), some(["json"]) + all.filter(ProjectFile.isProjectFile))
    }

    /// LUTs and caption presets from the folder go among the app's own, each once. What was added.
    @discardableResult
    static func takeLooks(from folder: URL) async throws -> [String] {
        let o = others(in: folder)
        try await bring(o.luts + o.presets)
        var out: [String] = []
        for u in o.luts {
            let there = LUTLibrary.folder.appendingPathComponent(u.lastPathComponent)
            if FileManager.default.fileExists(atPath: there.path) { continue }
            if LUTLibrary.add([u]) == 1 { out.append("LUT \(LUTLibrary.title(u.lastPathComponent))") }
        }
        var mine = TemplateStore.load()
        for u in o.presets {
            if ProjectFile.isProjectFile(u) {
                // a project shared from the iPhone brings its LUTs and fonts, and the look of its captions becomes a
                // preset called like the file ("Sketchers.bbc")
                let name = u.deletingPathExtension().lastPathComponent, had = LUTLibrary.files()
                guard !mine.contains(where: { $0.name == name }), let p = try? ProjectFile.unpack(u, progress: Progress(totalUnitCount: 1)).project else { continue }
                out += LUTLibrary.files().filter { !had.contains($0) }.map { "LUT \(LUTLibrary.title($0))" }
                if let c = p.captionTracks.first {
                    mine.append(CaptionTemplate(name: name, style: c.style))
                    out.append("caption preset \(name)")
                }
                continue
            }
            guard let d = try? Data(contentsOf: u) else { continue }
            for t in (try? JSONDecoder().decode([CaptionTemplate].self, from: d)) ?? (try? JSONDecoder().decode(CaptionTemplate.self, from: d)).map({ [$0] }) ?? [] where !mine.contains(where: { $0.name == t.name || $0.id == t.id }) {
                mine.append(t)
                out.append("caption preset \(t.name)")
            }
        }
        if out.contains(where: { $0.hasPrefix("caption") }) { TemplateStore.save(mine) }
        return out
    }

    /// New projects over the same footage. All of it has a name in each (A1, M1), nothing is on the timeline yet.
    static func start(_ names: [String], from folder: URL, _ found: [Found], canvas: Canvas, link: Bool = false, results: URL? = nil, in store: DocStore) throws -> [ProjectDoc] {
        try names.map { n in
            var p = Project(name: n)
            p.canvas = canvas
            var d = ProjectDoc(p)
            d.folder = folder.standardizedFileURL.path
            d.linked = link
            d.results = results?.standardizedFileURL.path
            d.know(found)
            try store.add(d)
            return d
        }
    }

    /// The shape most of the footage has.
    static func canvas(_ found: [Found]) -> Canvas {
        let v = found.map(\.file).filter { $0.kind == .video && $0.width > 0 }
        let wide = v.filter { $0.width > $0.height }.reduce(0) { $0 + $1.length }, tall = v.filter { $0.width <= $0.height }.reduce(0) { $0 + $1.length }
        return wide > tall ? Canvas(ratioW: 16, ratioH: 9) : Canvas()
    }

    // MARK: Into a project

    /// The file's own copy in the Media folder, the same one for every project (on the same disk it takes no room). The
    /// original stays as it is. `link`: only a link to it.
    @discardableResult
    static func copyIn(_ url: URL, key: String, link: Bool = false) async throws -> String {
        let name = media(url, key: key), to = Paths.mediaURL(name)
        guard !FileManager.default.fileExists(atPath: to.path) else { return name }
        Paths.ensure()
        // (a photo plays as a short film of it, like everywhere in the app)
        let part = to.deletingLastPathComponent().appendingPathComponent("part-\(UUID().uuidString.prefix(8)).\(to.pathExtension)")
        if kind(url) == .photo {
            let made = try await StillVideo.make(fromImageAt: url)
            try FileManager.default.moveItem(at: made, to: part)
        } else if link {
            // (a link that leads nowhere is in the way of a new one)
            if (try? FileManager.default.attributesOfItem(atPath: to.path))?[.type] as? FileAttributeType == .typeSymbolicLink { try FileManager.default.removeItem(at: to) }
            try FileManager.default.createSymbolicLink(at: part, withDestinationURL: url.resolvingSymlinksInPath())
        } else { try FileManager.default.copyItem(at: url, to: part) }
        // (another program may have been quicker)
        if (try? FileManager.default.moveItem(at: part, to: to)) == nil { try? FileManager.default.removeItem(at: part) }
        return name
    }

    nonisolated static let cardName = "card-"

    /// A picture of one color, as a short film like every photo. The same color and shape is made once.
    static func card(_ color: String, shape: Canvas) async throws -> String {
        let hex = color.hasPrefix("#") ? String(color.dropFirst()) : color
        guard hex.count == 6, let v = Int(hex, radix: 16) else { throw EditError("\"color\" is like #222222") }
        let size = shape.size(shortSide: 1080), name = "\(cardName)2-\(hex.lowercased())-\(Int(size.width))x\(Int(size.height)).mov", to = Paths.mediaURL(name)
        guard !FileManager.default.fileExists(atPath: to.path) else { return name }
        Paths.ensure()
        // (sRGB like any picture, `StillVideo` takes care that a player shows the same color; the 2 in the name: cards made
        // before that were drawn differently and may still lie in Media)
        guard let srgb = CGColorSpace(name: CGColorSpace.sRGB), let c = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: srgb, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let ink = CGColor(colorSpace: srgb, components: [CGFloat(v >> 16) / 255, CGFloat(v >> 8 & 255) / 255, CGFloat(v & 255) / 255, 1]) else { throw EditError("the card can't be made") }
        c.setFillColor(ink)
        c.fill(CGRect(origin: .zero, size: size))
        guard let picture = c.makeImage() else { throw EditError("the card can't be made") }
        let part = to.deletingLastPathComponent().appendingPathComponent("part-\(UUID().uuidString.prefix(8)).mov")
        _ = try await StillVideo.make(from: picture, to: part)
        if (try? FileManager.default.moveItem(at: part, to: to)) == nil { try? FileManager.default.removeItem(at: part) }
        return name
    }

    nonisolated static func media(_ url: URL, key: String) -> String { "f-\(key).\(kind(url) == .photo ? "mov" : url.pathExtension.lowercased())" }
}

extension Footage {
    /// Pictures of raw footage, log footage in normal colors. `at`: file and second (nil: the best moment of it).
    static func frames(_ at: [(url: URL, file: FootageFile, name: String, at: Double?)], longSide: Int = 480) async throws -> Data {
        guard !at.isEmpty, at.count <= 24 else { throw EditError("1 to 24 pictures at a time") }
        var out: [(image: CGImage, text: String)] = []
        for x in at where x.file.kind != .sound {
            if x.file.kind == .photo {
                guard let s = CGImageSourceCreateWithURL(x.url as CFURL, nil), let i = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: longSide] as CFDictionary) else { continue }
                out.append((i, x.name))
                continue
            }
            let gen = AVAssetImageGenerator(asset: AVURLAsset(url: x.url))
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: longSide, height: longSide)
            (gen.requestedTimeToleranceBefore, gen.requestedTimeToleranceAfter) = (.zero, .zero)
            let best = x.file.good.max { $0.score < $1.score }.map { ($0.from + $0.to) / 2 }
            let t = min(max(0, x.at ?? best ?? x.file.length / 2), max(0, x.file.length - 0.05))
            var i = try await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)).image
            if let f = x.file.filter {
                let p = FilterRenderer.apply(CIImage(cgImage: i), LookFilter(id: f))
                i = CIContext().createCGImage(p, from: p.extent) ?? i
            }
            out.append((i, "\(x.name) \(t.short)"))
        }
        guard !out.isEmpty else { throw EditError("there is nothing to see in these files") }
        let tall = out.filter { $0.image.height > $0.image.width }.count * 2 >= out.count, short = Double(longSide) * 9 / 16
        return try FrameMaker.lay(out, tall ? CGSize(width: short, height: Double(longSide)) : CGSize(width: Double(longSide), height: short))
    }
}

/// When a movie was made, from its header (`mvhd`): Sony and most other cameras write only that.
enum MovieDate {
    static func of(_ url: URL) -> Date? {
        guard let f = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? f.close() }
        guard let end = try? f.seekToEnd(), let moov = find("moov", f, 0, end), let head = find("mvhd", f, moov.from, moov.to) else { return nil }
        guard (try? f.seek(toOffset: head.from)) != nil, let d = try? f.read(upToCount: 12), d.count == 12 else { return nil }
        let b = [UInt8](d)
        let seconds = (b[0] == 1 ? b[4..<12] : b[4..<8]).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        // seconds since 1904, 0 when the camera didn't know
        let t = Double(seconds) - 2_082_844_800
        return t > 946_684_800 && t < Date().timeIntervalSince1970 + 86_400 ? Date(timeIntervalSince1970: t) : nil
    }

    private static func find(_ name: String, _ f: FileHandle, _ from: UInt64, _ to: UInt64) -> (from: UInt64, to: UInt64)? {
        var at = from, seen = 0
        while at + 8 <= to, seen < 2000 {
            seen += 1
            guard (try? f.seek(toOffset: at)) != nil, let d = try? f.read(upToCount: 16), d.count >= 8 else { return nil }
            let b = [UInt8](d)
            var size = b[0..<4].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }, head: UInt64 = 8
            if size == 1, b.count == 16 { size = b[8..<16].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }; head = 16 } else if size == 0 { size = to - at }
            guard size >= head, size <= to - at else { return nil }
            if String(decoding: b[4..<8], as: UTF8.self) == name { return (at + head, at + size) }
            at += size
        }
        return nil
    }
}
