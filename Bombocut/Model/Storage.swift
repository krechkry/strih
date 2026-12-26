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

/// Says once that changes can't be saved (and again only when it happens anew).
struct UnsavedAlert: ViewModifier {
    @ObservedObject var store: ProjectStore
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .onChange(of: store.unsaved.isEmpty) { _, fine in shown = !fine }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                store.saveUnsaved()
            }
            .alert("Your last changes aren't saved", isPresented: $shown) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("This device is out of space. Free up some, then come back here without closing BOMBOCUT: it saves them by itself.")
            }
    }
}

/// Keeps every project as a JSON file in Documents/Projects.
@MainActor
final class ProjectStore: ObservableObject {
    @Published private(set) var projects: [Project] = []
    /// false: Bombo's practice project (`HelperSandbox`). It lives only in memory: nothing is written, synced
    /// or cleaned up, so practising never touches the user's projects or media.
    let persist: Bool
    /// Where the projects are, and the sync they go up with (tests have their own).
    let folder: URL
    private let media: URL
    private let cloud: CloudBackup
    /// Undo and redo of projects closed a moment ago.
    let history = ClosedHistory()

    /// A project file this version can't read at all (from a much newer version, or damaged). It used to vanish from
    /// Home without a word, and its videos went with the next clean up. Now Home says so, and the file and
    /// everything it mentions stay until you delete it.
    struct Unreadable: Identifiable, Equatable {
        var url: URL
        /// Its name, when at least that can be read.
        var name: String?
        var id: String { url.lastPathComponent }
    }
    @Published private(set) var unreadable: [Unreadable] = []

    init(persist: Bool = true, folder: URL = Paths.projects, media: URL = Paths.media, cloud: CloudBackup? = nil) {
        self.persist = persist
        self.folder = folder
        self.media = media
        self.cloud = cloud ?? .shared
        Paths.ensure()
        if persist { load() }
        history.freed = { [weak self] in self?.cleanupIfLeft() }
    }

    private func file(_ id: UUID) -> URL { folder.appendingPathComponent(id.uuidString + ".json") }

    private var projectFiles: [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "json" }
    }

    func load() {
        var good: [Project] = [], bad: [Unreadable] = []
        for url in projectFiles {
            let data = try? Data(contentsOf: url)
            if let p = data.flatMap({ try? ProjectCoder.decode(Project.self, from: $0) }) {
                good.append(p)
            } else {
                let name = data.flatMap { try? JSONDecoder().decode(JSONValue.self, from: $0) }?["name"]?.text
                bad.append(Unreadable(url: url, name: name))
            }
        }
        projects = good.sorted { $0.modified > $1.modified }
        unreadable = bad.sorted { $0.id < $1.id }
    }

    /// Projects whose last changes are only in memory: the phone is full. Said out loud (`UnsavedAlert`), they used
    /// to be gone without a word the next time the app started (audit 1.5.2).
    @Published private(set) var unsaved: Set<UUID> = []

    /// Tries them again (the app came back, maybe from making room).
    func saveUnsaved() {
        for p in projects where unsaved.contains(p.id) { save(p) }
    }

    /// False when it couldn't be written (the project is then only in memory; not even there when `orNothing`: the
    /// sync must not take a version for saved that would be gone the next time the app starts).
    @discardableResult
    func save(_ p: Project, orNothing: Bool = false) -> Bool {
        var written = !persist
        if persist, let data = try? ProjectCoder.encode(p) {
            keepUnreadable(p.id)
            written = (try? data.write(to: file(p.id), options: .atomic)) != nil
        }
        if orNothing, !written { return false }
        if written != !unsaved.contains(p.id) {
            if written { unsaved.remove(p.id) } else { unsaved.insert(p.id) }
        }
        if let i = projects.firstIndex(where: { $0.id == p.id }) { projects[i] = p } else { projects.insert(p, at: 0) }
        projects.sort { $0.modified > $1.modified }
        // synced to the user's other devices a little after the last change (Settings > iCloud)
        if persist { cloud.changed(p.id) }
        return written
    }

    /// A project about to be saved where a file this version can't read is (it came down from iCloud again, say):
    /// that file steps aside first, under another name, and stays.
    private func keepUnreadable(_ id: UUID) {
        guard let i = unreadable.firstIndex(where: { $0.url.lastPathComponent == file(id).lastPathComponent }) else { return }
        let aside = folder.appendingPathComponent(id.uuidString + "-" + UUID().uuidString.prefix(8) + ".json")
        guard (try? FileManager.default.moveItem(at: unreadable[i].url, to: aside)) != nil else { return }
        unreadable[i].url = aside
    }

    /// You said it can go.
    func deleteUnreadable(_ u: Unreadable) {
        guard persist else { return }
        try? FileManager.default.removeItem(at: u.url)
        unreadable.removeAll { $0.id == u.id }
        cleanupMedia()
    }

    func delete(_ p: Project) {
        guard persist else { projects.removeAll { $0.id == p.id }; return }
        try? FileManager.default.removeItem(at: file(p.id))
        projects.removeAll { $0.id == p.id }
        unsaved.remove(p.id)
        history.forget(p.id)
        cleanupMedia()
    }

    func rename(_ p: Project, to name: String) {
        // as it is now: iCloud may have brought a newer one while the name was being typed
        let old = projects.first { $0.id == p.id } ?? p
        var q = old
        q.name = name
        q.modified = Date()
        save(q)
        history.renamed(old, to: q)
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
        // a project is open: what it no longer uses can still come back with undo
        guard cloud.editing == nil else {
            cleanLater = true
            return
        }
        cleanLater = false
        let known = Set(projects.flatMap { $0.mediaFiles })
        let files = (try? FileManager.default.contentsOfDirectory(atPath: media.path)) ?? []
        let recent = Date().addingTimeInterval(keepRecent ? -600 : -30)
        // Bombo's practice clips stay (small, made once, used again next time)
        let old = files.filter { f in
            guard !known.contains(f), !f.hasPrefix(HelperPractice.prefix) else { return false }
            let made = (try? media.appendingPathComponent(f).resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            return made.map { $0 <= recent } ?? true
        }
        // needed only by undo of a project closed a moment ago: looked at again when that is gone
        if !history.mediaFiles.isDisjoint(with: old) { cleanLater = true }
        let used = mediaInUse(old)
        for f in old where !used.contains(f) { try? FileManager.default.removeItem(at: media.appendingPathComponent(f)) }
    }

    /// A clean up that waited for the editor to close, or for the undo of a closed project to go.
    private var cleanLater = false

    func cleanupIfLeft() { if cleanLater { cleanupMedia() } }

    /// Which of these media files a project needs: the ones its clips, layers and sounds use, and any its file
    /// mentions in a part this version doesn't know. And the ones undo in a project closed a moment ago can bring back
    /// (`ClosedHistory`). A project file that can't even be read as JSON could need any
    /// of them, so then it's all.
    func mediaInUse(_ files: [String]) -> Set<String> {
        var used = Set(projects.flatMap { $0.mediaFiles }).union(history.mediaFiles).intersection(files)
        guard persist else { return used }
        let loose = Set(projects.filter(\.isSealed).map { file($0.id).lastPathComponent } + unreadable.map(\.id))
        for url in projectFiles {
            let left = files.filter { !used.contains($0) }
            if left.isEmpty { break }
            guard let data = try? Data(contentsOf: url), let texts = Mentions.texts(in: data) else { return Set(files) }
            used.formUnion(Mentions.files(left, in: texts, loosely: loose.contains(url.lastPathComponent)))
        }
        return used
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
        justCame(dest)
        return dest
    }

    /// A copied or unpacked file keeps the date of the original. Dated now, a clean up that runs while a project is
    /// still coming in knows the file is new and leaves it (it used to delete it, audit 1.5.2).
    static func justCame(_ url: URL) {
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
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

    /// Seconds one frame of a video lasts.
    static func frameSeconds(_ url: URL) async -> Double? {
        guard let track = try? await AVURLAsset(url: url).loadTracks(withMediaType: .video).first,
              let rate = try? await track.load(.nominalFrameRate), rate > 1 else { return nil }
        return 1 / Double(rate)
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
                    await work?.failed(row, loc("Couldn't open it"), why: loc("Couldn't open it"))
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
                    await work?.failed(row, loc("Couldn't open it"), why: loc("Couldn't open it"))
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
                // (a file picked before belongs to other projects too: one failed read used to delete it for them)
                if !PhotosMedia.isShared(url) { try? FileManager.default.removeItem(at: url) }
                await work?.failed(row, loc("Couldn't open it"), why: loc("Couldn't open it"))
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
