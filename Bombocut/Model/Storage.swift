import PhotosUI
import Foundation
import AVFoundation
import SwiftUI
import CoreTransferable
import UniformTypeIdentifiers

enum Paths {
    static let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    static let media = docs.appendingPathComponent("Media", isDirectory: true)
    static let projects = docs.appendingPathComponent("Projects", isDirectory: true)

    static func ensure() {
        for d in [media, projects] {
            try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        }
    }

    static func mediaURL(_ name: String) -> URL { media.appendingPathComponent(name) }
}

/// Keeps every project as a JSON file in Documents/Projects.
@MainActor
final class ProjectStore: ObservableObject {
    @Published private(set) var projects: [Project] = []
    /// false: Bombo's practice project (`HelperSandbox`). It lives only in memory: nothing is written, synced
    /// or cleaned up, so practising never touches the user's projects or media.
    let persist: Bool

    init(persist: Bool = true) {
        self.persist = persist
        Paths.ensure()
        if persist { load() }
    }

    func load() {
        let files = (try? FileManager.default.contentsOfDirectory(at: Paths.projects, includingPropertiesForKeys: nil)) ?? []
        let dec = JSONDecoder()
        projects = files.filter { $0.pathExtension == "json" }
            .compactMap { try? dec.decode(Project.self, from: Data(contentsOf: $0)) }
            .sorted { $0.modified > $1.modified }
    }

    func save(_ p: Project) {
        if persist, let data = try? JSONEncoder().encode(p) {
            try? data.write(to: Paths.projects.appendingPathComponent(p.id.uuidString + ".json"), options: .atomic)
        }
        if let i = projects.firstIndex(where: { $0.id == p.id }) { projects[i] = p } else { projects.insert(p, at: 0) }
        projects.sort { $0.modified > $1.modified }
        // synced to the user's other devices a little after the last change (Settings > iCloud)
        if persist { CloudBackup.shared.changed(p.id) }
    }

    func delete(_ p: Project) {
        guard persist else { projects.removeAll { $0.id == p.id }; return }
        try? FileManager.default.removeItem(at: Paths.projects.appendingPathComponent(p.id.uuidString + ".json"))
        projects.removeAll { $0.id == p.id }
        cleanupMedia()
    }

    func rename(_ p: Project, to name: String) {
        var q = p
        q.name = name
        q.modified = Date()
        save(q)
    }

    /// A separate copy of the project with its own id, named "<name> copy". The media files are shared, not
    /// copied: they live in the Media folder and cleanupMedia keeps every file any project still uses, so
    /// deleting the original or the copy never takes the other's clips. The copy starts unsynced (its new id
    /// is not in the sync lists) and sits on top, as the newest project.
    @discardableResult
    func duplicate(_ p: Project) -> Project {
        var c = p
        c.id = UUID()
        c.name = String.localizedStringWithFormat(loc("%@ copy"), p.name)
        c.created = Date()
        c.modified = Date()
        save(c)
        return c
    }

    /// Removes imported media no project uses any more. Files from the last few minutes stay: a project being
    /// added (opened, synced, clips coming from iCloud Photos) has its media in before the project is saved.
    /// Media no project uses goes. `keepRecent`: files from the last 10 minutes stay (an import may still be
    /// putting them in a project); Storage's delete (you asked) takes them too, except the last half minute.
    func cleanupMedia(keepRecent: Bool = true) {
        // the practice store only knows its own project: it would take the user's media
        guard persist else { return }
        let used = Set(projects.flatMap { $0.mediaFiles })
        let files = (try? FileManager.default.contentsOfDirectory(atPath: Paths.media.path)) ?? []
        let recent = Date().addingTimeInterval(keepRecent ? -600 : -30)
        // Bombo's practice clips stay (small, made once, used again next time)
        for f in files where !used.contains(f) && !f.hasPrefix(HelperPractice.prefix) {
            let url = Paths.mediaURL(f)
            let made = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let made, made > recent { continue }
            try? FileManager.default.removeItem(at: url)
        }
    }

    func nextName() -> String {
        let df = DateFormatter()
        df.dateFormat = "d. M. HH:mm"
        return loc("Project") + " " + df.string(from: Date())
    }
}

extension Media {
    /// A video or a photo picked in Photos, copied into the Media folder (photos become clips in makeClips).
    static func load(_ item: PhotosPickerItem) async -> URL? {
        let isMovie = item.supportedContentTypes.contains { $0.conforms(to: .movie) }
        if isMovie { return (try? await item.loadTransferable(type: ImportedMovie.self))?.url }
        guard let data = try? await item.loadTransferable(type: Data.self) else { return nil }
        Paths.ensure()
        let ext = item.supportedContentTypes.first(where: { $0.conforms(to: .image) })?.preferredFilenameExtension ?? "jpg"
        let url = Paths.mediaURL(UUID().uuidString + "." + ext)
        return (try? data.write(to: url)) != nil ? url : nil
    }
}

/// A video picked from Photos or Files, copied into the app's Media folder.
struct ImportedMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            ImportedMovie(url: try Media.copyIn(received.file))
        }
    }
}

enum Media {
    /// Copies a file into Documents/Media under a unique name and returns the new URL.
    static func copyIn(_ src: URL) throws -> URL {
        Paths.ensure()
        let ext = src.pathExtension.isEmpty ? "mov" : src.pathExtension.lowercased()
        let dest = Paths.mediaURL(UUID().uuidString + "." + ext)
        try FileManager.default.copyItem(at: src, to: dest)
        return dest
    }

    /// Duration of the video track and its displayed (rotated) size.
    static func probe(_ url: URL) async throws -> (duration: Double, size: CGSize) {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw NSError(domain: "Bombocut", code: 1, userInfo: [NSLocalizedDescriptionKey: "No video track in this file."])
        }
        let (range, natural, transform) = try await track.load(.timeRange, .naturalSize, .preferredTransform)
        let r = natural.applying(transform)
        return (range.duration.seconds, CGSize(width: abs(r.width), height: abs(r.height)))
    }

    /// Turns imported files into clips. Returns the clips and the shape of the first video.
    /// `work` / `rows`: the checklist row of each url, told when it is read and how it went.
    static func makeClips(from urls: [URL], work: WorkSteps? = nil, rows: [Int]? = nil) async -> (clips: [Clip], firstSize: CGSize?) {
        var clips: [Clip] = []
        var first: CGSize?
        for (n, url) in urls.enumerated() {
            // cancelled: the copies not made into clips yet go
            if let work, await work.cancelled {
                for u in urls[n...] where !PhotosMedia.isShared(u) { try? FileManager.default.removeItem(at: u) }
                break
            }
            let row = rows.map { n < $0.count ? $0[n] : n } ?? n
            // animated GIFs: a movie repeating the GIF, first as long as a photo would be (whole loops)
            if GifVideo.isAnimated(url) {
                defer { try? FileManager.default.removeItem(at: url) }
                await work?.working(row, loc("Turning the GIF into a clip…"))
                guard let gif = try? await GifVideo.make(from: url), let info = try? await probe(gif.url) else {
                    await work?.failed(row, loc("Couldn't open it"))
                    continue
                }
                if first == nil { first = info.size }
                clips.append(gifClip(gif, duration: info.duration))
                await work?.done(row, WorkText.clipInfo(info.size))
                continue
            }
            // photos: held as long as Settings > Defaults says
            if StillVideo.isImage(url) {
                defer { try? FileManager.default.removeItem(at: url) }
                await work?.working(row, loc("Turning the photo into a clip…"))
                guard let video = try? await StillVideo.make(fromImageAt: url),
                      let info = try? await probe(video) else {
                    await work?.failed(row, loc("Couldn't open it"))
                    continue
                }
                if first == nil { first = info.size }
                var still = StillVideo.clip(video, size: info.size)
                still.fill = Defaults.fillNewClips
                clips.append(still)
                await work?.done(row, WorkText.clipInfo(info.size))
                continue
            }
            await work?.working(row, loc("Reading the clip…"))
            let (made, size) = await videoClip(url)
            guard let c = made.first else {
                try? FileManager.default.removeItem(at: url)
                await work?.failed(row, loc("Couldn't open it"))
                continue
            }
            // a camera format this iPhone has no decoder for: said out loud instead of a black clip
            if let why = await CameraVideo.problem(url) {
                if !PhotosMedia.isShared(url) { try? FileManager.default.removeItem(at: url) }
                await work?.failed(row, loc("Couldn't open it"), why: why)
                continue
            }
            if first == nil { first = size }
            clips.append(c)
            await work?.done(row, WorkText.clipInfo(size))
        }
        return (clips, first)
    }

    /// A clip for a GIF's looping movie: whole loops, about as long as a photo starts.
    static func gifClip(_ gif: GifVideo.Made, duration: Double) -> Clip {
        var c = Clip(mediaFile: gif.url.lastPathComponent, sourceDuration: duration)
        c.loop = gif.loop
        c.outPoint = GifLoop.startLength(loop: gif.loop, atLeast: Defaults.stillLength, most: duration)
        if gif.size.height > 0 { c.aspect = gif.size.width / gif.size.height }
        c.fill = Defaults.fillNewClips
        c.volume = 0
        return c
    }

    /// A video already in the Media folder as a clip (nothing removed when it can't be read).
    static func videoClip(_ url: URL) async -> (clips: [Clip], firstSize: CGSize?) {
        guard let info = try? await probe(url), info.duration > 0.05 else { return ([], nil) }
        var c = Clip(mediaFile: url.lastPathComponent, sourceDuration: info.duration)
        if info.size.height > 0 { c.aspect = info.size.width / info.size.height }
        c.fill = Defaults.fillNewClips
        return ([c], info.size)
    }

    static func canvas(for size: CGSize?) -> Canvas {
        guard let s = size, s.width > 0, s.height > 0 else { return Canvas() }
        let g = gcd(Int(s.width), Int(s.height))
        var c = Canvas(ratioW: s.width / Double(g), ratioH: s.height / Double(g))
        // snap near-standard shapes (e.g. 1080x1920 → 9:16)
        for (w, h) in [(9.0, 16.0), (16.0, 9.0), (1.0, 1.0), (4.0, 5.0), (4.0, 3.0), (3.0, 4.0)]
        where abs(w / h - c.aspect) < 0.01 { c = Canvas(ratioW: w, ratioH: h) }
        return c
    }

    private static func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? max(a, 1) : gcd(b, a % b) }
}
