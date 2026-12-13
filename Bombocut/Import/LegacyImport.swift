import Foundation
import UniformTypeIdentifiers

/// Old camera formats (AVCHD .mts/.m2ts, .avi, .mkv/.webm) that iOS can't open by itself.
/// Picked files are checked first; convertible ones are converted after the user agrees.
enum LegacyVideo {
    /// For the Files pickers: iOS doesn't know .mts/.m2ts or .mkv itself (they show greyed out with a "?"),
    /// so the app declares them in Info.plist and asks for them by name.
    static let pickerTypes: [UTType] = [
        UTType("public.avchd-mpeg-2-transport-stream"),
        UTType("public.mpeg-2-transport-stream"),
        UTType("public.avi"),
        UTType("org.matroska.mkv"),
        UTType("org.webmproject.webm"),
    ].compactMap { $0 }

    enum Verdict: Equatable {
        case native                  // mov, mp4, m4v...: the system opens it
        case convert                 // we can turn it into a .mov
        case unsupported(String)     // an old format we can't use, with the reason
    }

    /// The container by its first bytes; nil for files the system opens itself.
    static func container(of url: URL) -> LegacyContainer? {
        guard let s = try? ByteStream(url: url), s.size > 16 else { return nil }
        guard let head = s.peek(Int(min(4096, s.size))).map({ Array($0) }) else { return nil }
        if MatroskaDemuxer.sniff(head) { return .matroska }
        if AVIDemuxer.sniff(head) { return .avi }
        if head.count > 4 && head[0] == 0 && head[1] == 0 && head[2] == 1 && head[3] == 0xBA { return .mpegProgram }
        if TSDemuxer.sniff(head) != nil { return .transportStream }
        return nil
    }

    static func open(_ url: URL) throws -> LegacyDemuxer {
        switch container(of: url) {
        case .transportStream: return try TSDemuxer(url: url)
        case .avi: return try AVIDemuxer(url: url)
        case .matroska: return try MatroskaDemuxer(url: url)
        case .mpegProgram:
            throw LegacyImportError(loc("MPEG-1/MPEG-2 video (DVD and hard disk camcorders) can't be played on iPhone."))
        case nil:
            throw LegacyImportError(loc("This isn't a video file."))
        }
    }

    /// What to do with a picked file (call with access to it).
    static func verdict(_ url: URL) -> Verdict {
        guard container(of: url) != nil else { return .native }
        let name = url.lastPathComponent
        do {
            let d = try open(url)
            guard let v = d.video else { return .unsupported(String(format: loc("%@: no video inside."), name)) }
            if case .unsupported(let codec) = v.codec {
                return .unsupported(String(format: loc("%@: its video (%@) can't be played on iPhone."), name, codec))
            }
            return .convert
        } catch {
            return .unsupported(name + ": " + error.localizedDescription)
        }
    }

    /// Converts into the Media folder.
    static func convert(_ url: URL, progress: @escaping (Double) -> Void) async throws -> LegacyConverter.Result {
        let demuxer = try open(url)
        return try await LegacyConverter(demuxer: demuxer, name: url.lastPathComponent).run(progress: progress)
    }
}

extension Media {
    struct FilesImport {
        var urls: [URL] = []
        /// The checklist row of each url (`work` rows are one per picked file).
        var rows: [Int] = []
        /// Files left out or imported with a catch, one line each.
        var problems: [String] = []
    }

    /// Picked files that need converting, and the ones that can't be used at all.
    /// `already`: the picked files imported before (their copy is still in BOMBOCUT).
    static func checkPicked(_ picked: [URL]) async -> (convert: Int, problems: [String], already: [URL]) {
        await Task.detached(priority: .userInitiated) {
            var convert = 0
            var problems: [String] = []
            var already: [URL] = []
            for u in picked {
                let ok = u.startAccessingSecurityScopedResource()
                defer { if ok { u.stopAccessingSecurityScopedResource() } }
                if let fp = ImportedFiles.fingerprint(u), ImportedFiles.existing(fp) != nil {
                    already.append(u)
                    continue
                }
                switch LegacyVideo.verdict(u) {
                case .convert: convert += 1
                case .unsupported(let why): problems.append(why)
                case .native: break
                }
            }
            return (convert, problems, already)
        }.value
    }

    /// One checklist row per picked file (its name).
    @MainActor
    static func importSteps(_ picked: [URL], title: String = "Importing media") -> WorkSteps {
        WorkSteps(title: title, steps: picked.map { $0.lastPathComponent })
    }

    /// How many old camera files convert at the same time. Mac (1.4.1 02, Krystof 2026-12-13: 62 old .avi files
    /// "got stuck"): several at once, so every core and the media engines work; iPhone and iPad one by one as before
    /// (memory and heat).
    nonisolated static var conversionsAtOnce: Int {
        guard Device.mac else { return 1 }
        return min(4, max(2, ProcessInfo.processInfo.activeProcessorCount / 4))
    }

    /// Brings files picked in Files into the Media folder: copies the ones iOS reads, converts old camera formats.
    /// `work` (rows from `importSteps`) is told what happens to each file. Old camera files convert after the
    /// copies, `conversionsAtOnce` at a time; each row is ticked as soon as its file is ready, so the card always
    /// shows what is going on (a finished row stayed "working · 100 %" until every file was done, and the rows
    /// still being converted were hidden under it).
    @MainActor
    static func importFiles(_ picked: [URL], work: WorkSteps?) async -> FilesImport {
        let verdicts = await Task.detached(priority: .userInitiated) { () -> [LegacyVideo.Verdict] in
            picked.map { u in
                let ok = u.startAccessingSecurityScopedResource()
                defer { if ok { u.stopAccessingSecurityScopedResource() } }
                return LegacyVideo.verdict(u)
            }
        }.value
        // what each picked file became, in the picked order
        var made: [Int: URL] = [:]
        var problems: [Int: [String]] = [:]
        var toConvert: [(k: Int, url: URL, fp: String?)] = []
        for (k, (u, verdict)) in zip(picked, verdicts).enumerated() {
            if let work, await work.cancelled { break }
            // imported before and its copy is still here: use that one, nothing converted or copied twice
            let fp: String? = {
                let ok = u.startAccessingSecurityScopedResource()
                defer { if ok { u.stopAccessingSecurityScopedResource() } }
                return ImportedFiles.fingerprint(u)
            }()
            if let fp, let known = ImportedFiles.existing(fp) {
                work?.update(k, loc("Already in BOMBOCUT"), progress: 1)
                made[k] = known
                continue
            }
            switch verdict {
            case .unsupported(let why):
                problems[k] = [why]
                work?.failed(k, why)
            case .native:
                work?.working(k, loc("Copying into BOMBOCUT…"))
                let copied = await Task.detached(priority: .userInitiated) { () -> URL? in
                    let ok = u.startAccessingSecurityScopedResource()
                    defer { if ok { u.stopAccessingSecurityScopedResource() } }
                    // files from iCloud Drive come down first
                    if (try? u.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]))?.ubiquitousItemDownloadingStatus
                        == .notDownloaded {
                        work?.update(k, loc("Downloading from iCloud Drive…"), progress: nil)
                    }
                    return try? Media.copyIn(u)
                }.value
                if let copied {
                    if let fp { ImportedFiles.remember(fp, media: copied) }
                    made[k] = copied
                } else {
                    work?.failed(k, loc("Couldn't copy it"))
                }
            case .convert:
                toConvert.append((k, u, fp))
            }
        }

        // old camera files: several at once on the Mac
        let limit = conversionsAtOnce
        await withTaskGroup(of: (Int, Result<LegacyConverter.Result, Error>).self) { group in
            var next = 0, running = 0
            while true {
                while next < toConvert.count, running < limit {
                    if let work, work.cancelled { break }
                    let (k, u, _) = toConvert[next]
                    next += 1
                    running += 1
                    work?.working(k, loc("Converting the old camera format…"), progress: 0)
                    group.addTask {
                        do {
                            let r = try await Task.detached(priority: .userInitiated) { () -> LegacyConverter.Result in
                                let ok = u.startAccessingSecurityScopedResource()
                                defer { if ok { u.stopAccessingSecurityScopedResource() } }
                                return try await LegacyVideo.convert(u) { p in
                                    work?.update(k, String(format: loc("Converting the old camera format · %lld %%"), Int(p * 100)),
                                                 progress: p)
                                }
                            }.value
                            return (k, .success(r))
                        } catch {
                            return (k, .failure(error))
                        }
                    }
                }
                guard running > 0, let (k, outcome) = await group.next() else { break }
                running -= 1
                switch outcome {
                case .success(let converted):
                    if let fp = toConvert.first(where: { $0.k == k })?.fp { ImportedFiles.remember(fp, media: converted.url) }
                    made[k] = converted.url
                    if !converted.notes.isEmpty { problems[k, default: []] += converted.notes }
                    // ticked right away (the clip is read from it once every file is here)
                    work?.done(k, loc("Converted"))
                case .failure(let error):
                    problems[k, default: []].append(error.localizedDescription)
                    work?.failed(k, error.localizedDescription)
                }
            }
        }

        var result = FilesImport()
        for k in picked.indices {
            if let u = made[k] {
                result.urls.append(u)
                result.rows.append(k)
            }
            result.problems += problems[k] ?? []
        }
        return result
    }
}

/// Files brought in from the Files app (camera cards, old formats, any video): what each one became in the Media
/// folder, so the same file is never converted or copied twice, and an import can say which picked files are already
/// in BOMBOCUT (a tester kept importing the same camera clips again). A file is known by its name, size and change
/// date: camera cards reuse names like 00001.MTS, so the name alone isn't enough.
enum ImportedFiles {
    struct Entry: Codable {
        var media: String
        var date: Date
    }

    nonisolated private static let key = "importedFiles"
    nonisolated private static let lock = NSLock()

    /// Call with the file's security scope open.
    nonisolated static func fingerprint(_ u: URL) -> String? {
        guard let v = try? u.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
              let size = v.fileSize, size > 0 else { return nil }
        let t = Int((v.contentModificationDate ?? .distantPast).timeIntervalSince1970)
        return "\(u.lastPathComponent.lowercased())|\(size)|\(t)"
    }

    nonisolated private static func load() -> [String: Entry] {
        guard let d = UserDefaults.standard.data(forKey: key),
              let all = try? JSONDecoder().decode([String: Entry].self, from: d) else { return [:] }
        return all
    }

    /// The copy made from this file before, if it's still there.
    nonisolated static func existing(_ fingerprint: String) -> URL? {
        lock.lock(); defer { lock.unlock() }
        guard let e = load()[fingerprint] else { return nil }
        let u = Paths.mediaURL(e.media)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    nonisolated static func remember(_ fingerprint: String, media: URL) {
        lock.lock(); defer { lock.unlock() }
        var all = load()
        all[fingerprint] = Entry(media: media.lastPathComponent, date: Date())
        // the newest 3000 are plenty
        if all.count > 3000 {
            for (k, _) in all.sorted(by: { $0.value.date < $1.value.date }).prefix(all.count - 3000) { all[k] = nil }
        }
        if let d = try? JSONEncoder().encode(all) { UserDefaults.standard.set(d, forKey: key) }
    }

    /// A Media file made from a Files import: other projects may use it, so a cancelled import never deletes it.
    nonisolated static func isKnown(_ media: URL) -> Bool {
        lock.lock(); defer { lock.unlock() }
        let name = media.lastPathComponent
        return load().values.contains { $0.media == name }
    }
}

/// Picked files of which some were imported before (Home and the editor ask what to do with those).
struct AlreadyPicked {
    var all: [URL]
    var already: [URL]
    /// Files among the rest that need converting.
    var convert: Int
}
