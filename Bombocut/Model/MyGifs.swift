import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Your own GIFs (iOS 1.5 26, inbox 2026-12-17): the ones you imported (Photos, Files) and the ones you made from a
/// video (Create your own, see GifMaker). They live outside the projects, in Application Support/MyGIFs, so they
/// are there in every project until you delete them. Each is the animated file itself (GIF, animated PNG or WebP;
/// made ones are animated PNG, the only one of them with real see-through edges). Put into a project, a GIF
/// becomes the project's own looping movie (GifVideo), so deleting it here never breaks a project.
@MainActor
final class MyGifs: ObservableObject {
    static let shared = MyGifs()

    struct Item: Identifiable, Equatable {
        var url: URL
        var added: Date
        var id: String { url.lastPathComponent }
        /// Made in Bombocut (Create your own), not imported.
        var made: Bool { url.lastPathComponent.hasPrefix(MyGifs.madePrefix) }
    }

    nonisolated static let madePrefix = "made-"
    /// Its copy in the project's media.
    nonisolated static let layerPrefix = "mygif-"
    /// The kinds of files taken in (animated or still: a still PNG with see-through edges is a fine sticker too).
    nonisolated static let types: [UTType] = [.gif, .png, .webP, UTType(filenameExtension: "apng")].compactMap { $0 }

    @Published private(set) var items: [Item] = []
    let folder: URL

    init(folder: URL? = nil) {
        self.folder = folder ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MyGIFs", isDirectory: true)
        reload()
    }

    func reload() {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        items = files
            // every picture `add` takes in: a photo (JPEG, HEIC) picked from Photos is kept as it is, and was gone
            // from Mine after the app was opened again (inbox 2026-12-23)
            .filter { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true }
            .map { u in Item(url: u, added: (try? u.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast) }
            .sorted { $0.added > $1.added }   // newest first
    }

    /// Keeps a copy of the file at `url` (an import). Returns the kept file, nil when it isn't a picture.
    @discardableResult
    func add(fileAt url: URL) -> Item? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return add(data: data, ext: url.pathExtension)
    }

    /// Keeps `data` (a GIF, PNG or WebP file's bytes). `made`: made in Bombocut. Nil when it isn't a picture.
    @discardableResult
    func add(data: Data, ext: String? = nil, made: Bool = false) -> Item? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(src) > 0,
              CGImageSourceCreateImageAtIndex(src, 0, nil) != nil else { return nil }
        let type = (CGImageSourceGetType(src) as String?).flatMap { UTType($0) }
        let e = type?.preferredFilenameExtension ?? ext?.lowercased() ?? "gif"
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent((made ? Self.madePrefix : "gif-") + UUID().uuidString + "." + e)
        guard (try? data.write(to: url)) != nil else { return nil }
        let item = Item(url: url, added: Date())
        items.insert(item, at: 0)
        return item
    }

    func delete(_ item: Item) {
        try? FileManager.default.removeItem(at: item.url)
        items.removeAll { $0.id == item.id }
    }

    /// A copy in the project media folder (what `EditorModel.addMediaOverlay` puts into the project).
    nonisolated static func copyToMedia(_ item: Item) -> URL? {
        Paths.ensure()
        let dest = Paths.mediaURL(layerPrefix + UUID().uuidString + "." + item.url.pathExtension.lowercased())
        do { try FileManager.default.copyItem(at: item.url, to: dest) } catch { return nil }
        return dest
    }
}

extension EditorModel {
    /// One of your own GIFs at the playhead, as a looping layer (a still one as a picture layer).
    func addMyGif(_ item: MyGifs.Item) async {
        guard let url = MyGifs.copyToMedia(item) else {
            showNote(loc("This picture can't be opened."))
            return
        }
        await addMediaOverlay(url: url, isVideo: false, gif: GifItem.mine(item.id).id)
        // the animated file was turned into a movie: its copy isn't needed any more
        if GifVideo.isAnimated(url) { try? FileManager.default.removeItem(at: url) }
    }
}
