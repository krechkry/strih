import AVFoundation
import Foundation

/// One sound of the Bombo Library (AUD-04): free music or a sound effect, CC0 or public domain, so it may stay in
/// the export. Read from the library's manifest (https://github.com/krechkry/bombo-library).
struct LibraryItem: Codable, Hashable, Identifiable {
    enum Kind: String, Codable { case music, sfx }

    var id: String
    var title: String
    var kind: Kind
    var category: String
    var pack: String?
    var author: String
    var license: String
    var licenseURL: String?
    var source: String
    var sourceFile: String?
    /// A famous classical piece: public domain, but platform bots sometimes flag it by mistake.
    var flagged: Bool?
    var duration: Double
    var bpm: Double?
    /// Relative to the manifest (e.g. "audio/x.m4a").
    var file: String
    var bytes: Int?
    var checked: String?

    var mayGetFlagged: Bool { flagged == true }
    var isMusic: Bool { kind == .music }

    /// The only licenses that get in. Anything else (CC BY, missing) is left out, so nothing in the library ever
    /// asks for a credit or limits the export.
    static let allowedLicenses: Set<String> = ["CC0-1.0", "Public domain"]

    /// Has the record every file needs: a license we allow, where it came from, who made it.
    var isValid: Bool {
        Self.allowedLicenses.contains(license) && !id.isEmpty && !title.isEmpty && !author.isEmpty
            && URL(string: source)?.scheme?.hasPrefix("http") == true && !file.isEmpty && !file.contains("..")
            && duration > 0
    }

    var licenseName: String { license == "CC0-1.0" ? "CC0" : loc("Public domain") }
}

/// The library's manifest file.
struct LibraryManifest: Codable {
    var version: Int
    var generated: String?
    var items: [LibraryItem]

    /// Reads a manifest and keeps only the items with a valid license record. Items the app can't read (a newer
    /// format) are skipped one by one, never the whole list.
    static func read(_ data: Data) throws -> [LibraryItem] {
        struct Loose: Decodable {
            var version: Int
            var items: [Item]
            struct Item: Decodable {
                var item: LibraryItem?
                init(from decoder: Decoder) throws { item = try? LibraryItem(from: decoder) }
            }
        }
        let m = try JSONDecoder().decode(Loose.self, from: data)
        var seen = Set<String>()
        return m.items.compactMap(\.item).filter { $0.isValid && seen.insert($0.id).inserted }
    }
}

/// The library: the starter set inside the app (works with no internet), the full list from our GitHub Pages
/// (cached for offline), downloaded files (kept for offline) and the hearts. Only plain file requests to our own
/// site: no account, nothing about the user is sent.
@MainActor
final class SoundLibrary: ObservableObject {
    static let shared = SoundLibrary()

    /// Where the full library is published (repo krechkry/bombo-library, built by its GitHub Action).
    static let base = URL(string: "https://krechkry.github.io/bombo-library/")!
    static var manifestURL: URL { base.appendingPathComponent("manifest.json") }

    @Published private(set) var items: [LibraryItem] = []
    @Published private(set) var liked: [String] = []
    @Published private(set) var downloading: Set<String> = []
    @Published private(set) var online = false
    @Published private(set) var refreshing = false

    private let defaults: UserDefaults
    private let folder: URL
    private let bundled: URL?
    private static let likedKey = "libraryLiked"

    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieAcceptPolicy = .never
        c.httpShouldSetCookies = false
        c.urlCache = nil
        c.timeoutIntervalForRequest = 20
        return URLSession(configuration: c)
    }()

    /// `folder`: downloaded files and the cached manifest. `bundled`: the starter set's folder.
    init(folder: URL? = nil, bundled: URL? = Bundle.main.url(forResource: "BomboLibrary", withExtension: nil),
         defaults: UserDefaults = .standard) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        self.folder = folder ?? support.appendingPathComponent("BomboLibrary", isDirectory: true)
        self.bundled = bundled
        self.defaults = defaults
        liked = defaults.stringArray(forKey: Self.likedKey) ?? []
        try? FileManager.default.createDirectory(at: self.folder.appendingPathComponent("audio"), withIntermediateDirectories: true)
        loadLocal()
    }

    // MARK: The list

    private var cachedManifest: URL { folder.appendingPathComponent("manifest.json") }

    /// The starter set plus the last full list we got (offline).
    func loadLocal() {
        var all: [LibraryItem] = []
        if let b = bundled, let d = try? Data(contentsOf: b.appendingPathComponent("manifest.json")),
           let list = try? LibraryManifest.read(d) { all = list }
        if let d = try? Data(contentsOf: cachedManifest), let list = try? LibraryManifest.read(d) {
            all = Self.merge(all, list)
        }
        items = all
    }

    /// Starter items first, the full list adds the rest (same id = same file).
    static func merge(_ a: [LibraryItem], _ b: [LibraryItem]) -> [LibraryItem] {
        var ids = Set(a.map(\.id))
        return a + b.filter { ids.insert($0.id).inserted }
    }

    /// The full list from our site. No internet: the starter set and the last list stay.
    func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        do {
            let (data, r) = try await session.data(from: Self.manifestURL)
            guard (r as? HTTPURLResponse)?.statusCode ?? 200 < 400 else { online = false; return }
            _ = try LibraryManifest.read(data)   // only a good list replaces the cached one
            try data.write(to: cachedManifest, options: .atomic)
            online = true
            loadLocal()
        } catch {
            online = false
        }
    }

    // MARK: Hearts

    func isLiked(_ item: LibraryItem) -> Bool { liked.contains(item.id) }

    func toggleLike(_ item: LibraryItem) {
        if let i = liked.firstIndex(of: item.id) { liked.remove(at: i) } else { liked.insert(item.id, at: 0) }
        defaults.set(liked, forKey: Self.likedKey)
    }

    // MARK: Files

    /// The file on this device: in the app (starter set) or downloaded before. Nil: needs a download.
    func localFile(_ item: LibraryItem) -> URL? {
        if let b = bundled {
            let u = b.appendingPathComponent(item.file)
            if FileManager.default.fileExists(atPath: u.path) { return u }
        }
        let u = downloaded(item)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    private func downloaded(_ item: LibraryItem) -> URL {
        folder.appendingPathComponent("audio").appendingPathComponent(item.id + ".m4a")
    }

    /// The file, downloaded once and kept (works offline afterwards).
    func file(_ item: LibraryItem) async throws -> URL {
        if let u = localFile(item) { return u }
        guard let remote = URL(string: item.file, relativeTo: Self.base)?.absoluteURL else { throw LibraryError.offline }
        downloading.insert(item.id)
        defer { downloading.remove(item.id) }
        do {
            let (tmp, r) = try await session.download(from: remote)
            guard (r as? HTTPURLResponse)?.statusCode ?? 200 < 400 else { throw LibraryError.offline }
            let dst = downloaded(item)
            try? FileManager.default.removeItem(at: dst)
            try FileManager.default.moveItem(at: tmp, to: dst)
            return dst
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw LibraryError.offline
        }
    }

    // MARK: Lists for the screen

    enum Tab: String, CaseIterable { case music, sfx, liked }

    func list(_ tab: Tab, category: String?, search: String) -> [LibraryItem] {
        var l: [LibraryItem]
        switch tab {
        case .music: l = items.filter(\.isMusic)
        case .sfx: l = items.filter { !$0.isMusic }
        case .liked: l = liked.compactMap { id in items.first { $0.id == id } }
        }
        if let category { l = l.filter { $0.category == category } }
        let q = search.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty {
            l = l.filter { i in
                [i.title, i.category, loc(i.category), i.pack ?? "", i.author].contains {
                    $0.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                }
            }
        }
        return l
    }

    /// Categories of a tab, in a fixed order (known ones first, then the rest by name).
    func categories(_ tab: Tab) -> [String] {
        let order = ["Hits", "Whoosh", "UI", "Cinematic", "Funny", "Sci-fi", "Foley", "Jingles",
                     "Lo-fi", "Happy", "Chiptune", "Classical", "Ragtime", "Dark"]
        let present = Set(list(tab, category: nil, search: "").map(\.category))
        return order.filter(present.contains) + present.subtracting(order).sorted()
    }
}

enum LibraryError: LocalizedError {
    case offline
    var errorDescription: String? { loc("This sound isn't downloaded yet. Connect to the internet and try again.") }
}
