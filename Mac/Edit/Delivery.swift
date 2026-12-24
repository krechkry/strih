import AVFoundation
import Foundation

/// Drawing a project (frames, an export) takes turns: the core keeps the looks of one project in shared stores
/// (docs/mac-native.md, 5). Exports also take turns with other running copies of this program, their temporary files lie
/// in one folder.
@MainActor
enum Drawing {
    private static var busy = false

    static func turn<T>(_ body: () async throws -> T) async throws -> T {
        while busy { try await Task.sleep(for: .milliseconds(20)) }
        busy = true
        defer { busy = false }
        return try await body()
    }

    /// Whose turn it is. It is written in the lock, so the others can say what they wait for.
    struct Turn: Codable, Equatable {
        /// The name of the video.
        var video: String
        /// Claude makes it, not the person in the window.
        var claude = false

        var text: String {
            if claude { return L("Waiting until Claude finishes the video “\(video)”", "Čekám, až Claude dodělá video „\(video)“") }
            return L("Waiting for another export, “\(video)”", "Čekám na jiný export, „\(video)“")
        }
        /// When the other one didn't say (an older version).
        static var unknown: String { L("Waiting for another export", "Čekám na jiný export") }
    }
    nonisolated(unsafe) static var lock = FileManager.default.temporaryDirectory.appendingPathComponent("bombocut-export.lock")

    /// `waits`: says what it waits for, and nil once it goes. The wait ends when its task is cancelled.
    static func alone<T>(_ me: Turn, waits: (String?) -> Void = { _ in }, _ body: () async throws -> T) async throws -> T {
        let fd = open(lock.path, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else { throw EditError("the temporary folder can't be written to") }
        defer { close(fd) }
        var said: String?
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            let now = whose(fd)?.text ?? Turn.unknown
            if now != said { said = now; waits(now) }
            try await Task.sleep(for: .milliseconds(300))
        }
        defer { ftruncate(fd, 0); flock(fd, LOCK_UN) }
        if said != nil { waits(nil) }
        if let d = try? JSONEncoder().encode(me) {
            ftruncate(fd, 0)
            _ = d.withUnsafeBytes { pwrite(fd, $0.baseAddress, d.count, 0) }
        }
        try Task.checkCancellation()
        return try await turn(body)
    }
    private static func whose(_ fd: Int32) -> Turn? {
        var b = [UInt8](repeating: 0, count: 4096)
        let n = pread(fd, &b, b.count, 0)
        return n > 0 ? try? JSONDecoder().decode(Turn.self, from: Data(b[0..<n])) : nil
    }
}

/// Finished files. They go into the folder the footage came from, into its own folder `BOMBOCUT`, and never over a file
/// that is there. Nothing is ever sent anywhere.
@MainActor
enum Delivery {
    enum Size: String, CaseIterable {
        /// A small one to look at.
        case preview = "720p"
        /// One that goes through where files are limited to 30 MB (messages, a chat with a model on the phone).
        case mobile
        case hd = "1080p"
        /// As big as the timeline is set to, or as the footage, up to 4K.
        case full

        static var names: String { allCases.map(\.rawValue).joined(separator: ", ") }
        var suffix: String {
            switch self {
            case .preview: " náhled"
            case .mobile: " náhled do mobilu"
            case .hd: " 1080p"
            case .full: ""
            }
        }
    }

    /// What a `mobile` file may have, with something left for the box around the picture and sound.
    nonisolated static let mobileBytes = 29_000_000.0

    /// The biggest picture that still looks decent at the data rate that is left for it: (shorter side, Mbps).
    nonisolated static func fit(_ seconds: Double, bytes: Double = mobileBytes, shape: Canvas, fps: Double) throws -> (side: Int, mbps: Double) {
        let room = bytes * 8 * 0.95 / max(1, seconds) / 1_000_000 - 0.192
        for side in [720, 540, 360] {
            let z = shape.size(shortSide: side), good = Exporter.autoBitrate(width: Int(z.width), height: Int(z.height), fps: fps, hevc: true)
            // (a third of the usual rate is where it begins to fall apart)
            if room >= good / 3 { return (side, min(room, good * 1.5)) }
        }
        throw EditError("\(Int((seconds / 60).rounded())) minutes don't fit into 30 MB, make it in parts")
    }

    nonisolated static let folderName = "BOMBOCUT"

    static func folder(of doc: ProjectDoc) -> URL {
        if let r = doc.results { return URL(fileURLWithPath: r, isDirectory: true) }
        if let f = doc.folder, FileManager.default.fileExists(atPath: f) { return URL(fileURLWithPath: f, isDirectory: true).appendingPathComponent(folderName, isDirectory: true) }
        if let home = ProcessInfo.processInfo.environment["BOMBOCUT_HOME"] { return URL(fileURLWithPath: home, isDirectory: true).appendingPathComponent("Exports", isDirectory: true) }
        // (in the sandbox Movies is a way through to the person's own folder, they get to read the real place)
        let movies = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies", isDirectory: true).resolvingSymlinksInPath()
        return movies.appendingPathComponent(folderName, isDirectory: true)
    }

    /// What a file of it is called: like the project, and like the timeline when there are more.
    static func name(of doc: ProjectDoc) -> String { doc.project.name + (doc.project.hasMoreTimelines ? " " + doc.project.timelineName : "") }

    /// A name nothing has yet: "Klub.mp4", "Klub 2.mp4".
    static func free(_ name: String, _ ext: String, in folder: URL) -> URL {
        var clean = name.components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.newlines).union(.controlCharacters)).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        while clean.hasPrefix(".") { clean.removeFirst() }
        if clean.isEmpty { clean = "Video" }
        var out = folder.appendingPathComponent("\(clean).\(ext)"), k = 2
        while FileManager.default.fileExists(atPath: out.path) { out = folder.appendingPathComponent("\(clean) \(k).\(ext)"); k += 1 }
        return out
    }

    /// Tests put one with an encoder that hangs here.
    static var exporter: () -> Exporter = { Exporter() }

    /// The export got stuck, and once more when it was tried again.
    struct Stuck: LocalizedError {
        /// Where on the timeline, "6:13".
        let at: String
        var errorDescription: String? {
            L("The export got stuck twice, the second time at \(at), so it was stopped. Nothing is lost. Try it again, and if it happens again, restart the Mac.",
              "Export se dvakrát zasekl, podruhé v čase \(at), a tak se zastavil. O nic nepřijdeš. Zkus to znovu, a kdyby se to opakovalo, restartuj Mac.")
        }
    }
    nonisolated static var again: String { L("The export got stuck, trying it once more", "Export se zasekl, zkouším to ještě jednou") }

    /// The video as a temporary file. Sometimes the hardware encoder stops answering, for no reason of the project's, so
    /// one that got stuck is made once more. Cancelling the task stops it at once.
    /// `hdr`: 10-bit HEVC in HLG, like the iPhone films.
    static func film(_ p: Project, _ s: ExportSettings, hdr: Bool = false, range: ExportRange? = nil, stuck: () -> Void = {}, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        var tried = false
        while true {
            try Task.checkCancellation()
            let e = exporter()
            do {
                return try await withTaskCancellationHandler { try await e.export(project: p, settings: s, hdr: hdr, range: range, progress: progress) } onCancel: { e.cancel() }
            } catch let x as Exporter.Stuck {
                // (reading a damaged file can hang, too)
                try await named(p)
                if tried { throw Stuck(at: String(x.at.prefix { $0 != "." && $0 != "," })) }
                tried = true
                stuck()
            } catch where DamagedMedia.isDamage(error) && !Task.isCancelled {
                try await named(p)
                throw error
            }
        }
    }

    /// An export that stopped: when a damaged file did it, it is put out of the way and named, so the next try goes through.
    private static func named(_ p: Project) async throws {
        let found = await DamagedMedia.find(in: p, near: nil, seconds: 30)
        try Task.checkCancellation()
        DamagedMedia.handle(found)
        if let why = DamagedMedia.stopped(at: found) { throw EditError(why) }
    }

    /// `note`: what it waits for or does again, "" when there is nothing to say.
    /// `anyway`: also when damaged files will be missing in it (they are in `wrong` then).
    static func export(_ doc: ProjectDoc, _ size: Size, hdr: Bool = false, anyway: Bool = false, to folder: URL? = nil, note: (String) -> Void = { _ in }, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> (url: URL, text: String, wrong: [String]) {
        var p = doc.project.alone
        guard p.clips.contains(where: { !$0.isOff }) else { throw EditError("the timeline is empty") }
        // (a video with a hole in it is worse than none)
        let bad = await Reading.check(p).filter { !anyway || $0.value != .broken }
        if let why = Reading.note(bad, doc) { throw EditError("the video was not made, some footage can't be read. " + why + (bad.values.allSatisfy { $0 == .broken } ? ". The person can add it again, or \"anyway\":true makes the video without it" : "")) }
        // (files that open and end too soon)
        _ = await DamagedMedia.beforeExport(p)
        let without = Tongue.english { DamagedMedia.missing(in: p) }
        guard anyway || without.isEmpty else { throw EditError("the video was not made, damaged files would be missing in it: " + without.joined(separator: "; ") + ". The person can add them again, or \"anyway\":true makes the video without them") }
        // the person changed something after the mix: the file gets a fresh one, the project stays as they left it
        if p.mixIsOld, let m = p.autoMix {
            try p.apply(.mix(try await Mixing.again(p, m, spoken: doc.spoken)))
        }
        let from = await footage(of: p), fps = p.videoSize?.fps ?? from.fps, big = p.videoSize?.side ?? VideoSize.most(from.short)
        let small = size == .mobile ? try fit(p.duration, shape: p.canvas, fps: fps) : nil
        let side = small?.side ?? (size == .preview ? 720 : size == .hd ? 1080 : big), shape = p.canvas.size(shortSide: side)
        var s = ExportSettings(width: Int(shape.width), height: Int(shape.height), fps: fps, hevc: hdr || small != nil || (size == .full && side > 1080))
        s.bitrateMbps = small?.mbps ?? Exporter.autoBitrate(width: s.width, height: s.height, fps: fps, hevc: s.hevc) * (size == .preview ? 1 : 2)
        let to = folder ?? Self.folder(of: doc)
        try FileManager.default.createDirectory(at: to, withIntermediateDirectories: true)
        let out = try await Drawing.alone(.init(video: name(of: doc), claude: true), waits: { note($0 ?? "") }) {
            func film() async throws -> URL { try await Self.film(p, s, hdr: hdr, stuck: { note(Self.again) }, progress: progress) }
            var made = try await film()
            // (the rate is only a wish to the encoder: grain and trees can take more)
            for _ in 0..<2 where size == .mobile {
                let bytes = Double((try? made.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
                guard bytes > mobileBytes else { break }
                try? FileManager.default.removeItem(at: made)
                s.bitrateMbps *= mobileBytes / bytes * 0.92
                made = try await film()
            }
            let out = free(name(of: doc) + size.suffix, "mp4", in: to)
            try FileManager.default.moveItem(at: made, to: out)
            return out
        }
        let mb = Double((try? out.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) / 1_000_000, seen = await Review.file(out, p)
        let missing = without.isEmpty ? [] : ["missing in the video, the files are damaged: " + without.joined(separator: "; ")]
        return (out, "\(s.width)x\(s.height), \(Int(fps.rounded())) fps\(hdr ? ", HDR (HLG)" : ""), \(p.duration.short) s, \(Int(mb.rounded())) MB\(seen.measured.isEmpty ? "" : ", " + seen.measured)", missing + seen.wrong)
    }

    /// The shorter side of the biggest footage, and the frame rate most of the video was shot in.
    static func footage(of p: Project) async -> Facts { VideoSize.facts(p, await seen(in: p)) }

    /// The same, or nil while some of the footage can't be read: then nobody knows.
    static func known(_ p: Project) async -> Facts? {
        let some = await seen(in: p)
        return VideoSize.files(p).isSubset(of: some.keys) ? VideoSize.facts(p, some) : nil
    }

    /// How big the files of a project are and how fast they run. A file is opened again only when it is another one.
    static func seen(in p: Project) async -> [String: Facts] {
        var out: [String: Facts] = [:]
        for f in VideoSize.files(p) {
            let u = Paths.mediaURL(f).resolvingSymlinksInPath(), now = try? FileManager.default.attributesOfItem(atPath: u.path)
            let mark = "\(u.path) \((now?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0) \(now?[.size] ?? 0)"
            if let k = measured[f], k.mark == mark { out[f] = k.facts; continue }
            measured[f] = nil
            guard let t = try? await AVURLAsset(url: Paths.mediaURL(f)).loadTracks(withMediaType: .video).first, let (s, r) = try? await t.load(.naturalSize, .nominalFrameRate) else { continue }
            let facts: Facts = (Int(min(s.width, s.height)), Double(r))
            measured[f] = (mark, facts)
            out[f] = facts
        }
        return out
    }
    private static var measured: [String: (mark: String, facts: Facts)] = [:]
}
