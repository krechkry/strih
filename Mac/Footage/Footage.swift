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
    nonisolated private static var store: URL { Folders.support.appendingPathComponent("Footage", isDirectory: true) }

    /// Where briefs from the phone wait: a folder in iCloud Drive.
    nonisolated static let briefs = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/Bombocut zadání", isDirectory: true)

    /// Off in tests: the speech model would have to be downloaded.
    static var transcribes = true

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

    /// Measures a folder. `progress`: a line for every file as it is done.
    static func look(at folder: URL, language: String = "cs", again: Bool = false, progress: @escaping (String) -> Void = { _ in }) async throws -> [Found] {
        let urls = try files(in: folder)
        guard !urls.isEmpty else { return [] }
        try await bring(urls, progress: progress)
        var out: [Found] = [], next = 0, done = 0
        try await withThrowingTaskGroup(of: Found.self) { group in
            func add() {
                guard next < urls.count else { return }
                let u = urls[next]
                next += 1
                group.addTask { Found(url: u, file: try await measure(u, language: language, again: again)) }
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

    /// What is known about a file, measured now when it isn't yet.
    static func measure(_ url: URL, language: String = "cs", again: Bool = false) async throws -> FootageFile {
        let key = try key(url), at = store.appendingPathComponent(key + ".json")
        if !again, let d = try? Data(contentsOf: at), let s = try? JSONDecoder().decode(Saved.self, from: d), s.version == version, s.language == language || s.file.words.isEmpty {
            var f = s.file
            f.name = url.lastPathComponent
            return f
        }
        let (f, levels) = try await fresh(url, key: key, language: language)
        try? FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
        try? Data(levels.map { UInt8(min(200, max(0, ($0 + 100) * 2))) }).write(to: store.appendingPathComponent(key + ".levels"), options: .atomic)
        try? JSONEncoder().encode(Saved(version: version, language: language, file: f)).write(to: at, options: .atomic)
        open[key] = f
        heard = [:]
        return f
    }

    /// What was measured before about a file in the Media folder.
    static func known(_ key: String) -> FootageFile? {
        if let f = open[key] { return f }
        let f = (try? Data(contentsOf: store.appendingPathComponent(key + ".json"))).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }?.file
        open[key] = f
        return f
    }

    private static var open: [String: FootageFile] = [:]

    private static var heard: [String: [Float]] = [:]

    /// How loud the sound of a file is every 10 ms, for the edges of words. Of footage that was measured, or of a file
    /// in the Media folder.
    static func levels(_ s: Spoken) async -> [Float] {
        if let l = heard[s.media] { return l }
        var l: [Float] = []
        if let k = s.key, let d = try? Data(contentsOf: store.appendingPathComponent(k + ".levels")) { l = d.map { Float($0) / 2 - 100 } }
        else if FileManager.default.fileExists(atPath: Paths.mediaURL(s.media).path) { l = (await Listening.listen(Paths.mediaURL(s.media)))?.levels ?? [] }
        heard[s.media] = l
        return l
    }

    private static func fresh(_ url: URL, key: String, language: String) async throws -> (FootageFile, [Float]) {
        var f = FootageFile(key: key, name: url.lastPathComponent, kind: kind(url) ?? .video)
        let camera = await Task.detached { RecordedDate.shot(url) ?? MovieDate.of(url) }.value
        f.shot = camera ?? (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate
        f.dated = camera != nil
        if f.kind == .photo {
            if let s = CGImageSourceCreateWithURL(url as CFURL, nil), let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any] {
                let w = p[kCGImagePropertyPixelWidth] as? Int ?? 0, h = p[kCGImagePropertyPixelHeight] as? Int ?? 0
                (f.width, f.height) = (p[kCGImagePropertyOrientation] as? Int ?? 1) > 4 ? (h, w) : (w, h)
            }
            let r = await Task.detached { Watching.watch(photo: url) }.value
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
        let filter = f.filter, video = f.kind == .video
        async let picture = video ? Watching.watch(url, filter: filter) : Watching.Result()
        if let s = await Listening.listen(url) {
            f.hasSound = true
            levels = s.levels
            (f.loudness, f.floor, f.sounds, f.noise) = (s.loudness.map(round1), s.floor.map(round1), s.sounds, s.noise)
            if !video, s.music > 0.3 { f.song = await Listening.song(url) }
            if s.voice, f.song == nil, transcribes { f.words = Edges.settle(try await Listening.words(url, length: f.length, language: language), s.levels) }
        }
        let p = try await picture
        (f.moments, f.tags, f.night) = (p.moments, p.tags, p.night)
        f.passes = Moving.passes(p.steps, length: f.length)
        // (a camera that never holds still, someone running with it: what is sharpest and calmest of that)
        let steady = f.passes.map { x in let b = Moving.best(x); return FootageFile.Good(from: b.from, to: b.to, score: x.score) }.filter { $0.to - $0.from >= 1.2 }
        f.good = steady.isEmpty ? Watching.good(p.moments, length: f.length) : steady
        f.talk = Watching.talk(p.moments, f.words)
        return (f, levels)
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
