import AVFoundation
import Foundation
import UIKit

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
    /// Curated library (manifest version 2): the subtype inside the category (e.g. "fast" in Whooshes), the
    /// curator's order (best first), titles in other languages, extra search words.
    var subtype: String?
    var order: Int?
    var titles: [String: String]?
    var tags: [String]?

    /// The title in the app's language when the library has one.
    var displayTitle: String { titles?[AppLanguage.current] ?? title }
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

/// A category of the curated library (manifest version 2), in the order the curator chose. Names come with the
/// library (English and Czech), so a category can be renamed without an app update.
struct SoundCategory: Codable, Hashable, Identifiable {
    struct Subtype: Codable, Hashable, Identifiable {
        var id: String
        var name: [String: String]
        /// An SF Symbol name, so you see at a glance what kind of sound it is.
        var icon: String?
        var displayName: String { name[AppLanguage.current] ?? name["en"] ?? id }
    }

    var id: String
    var kind: LibraryItem.Kind
    var name: [String: String]
    var icon: String?
    var subtypes: [Subtype]?

    var displayName: String { name[AppLanguage.current] ?? name["en"] ?? id }
}

/// The library's manifest file.
struct LibraryManifest: Codable {
    var version: Int
    var generated: String?
    var categories: [SoundCategory]?
    var items: [LibraryItem]

    /// Reads a manifest and keeps only the items with a valid license record. Items the app can't read (a newer
    /// format) are skipped one by one, never the whole list.
    static func read(_ data: Data) throws -> [LibraryItem] { try readAll(data).items }

    /// Items and categories. A category the app can't read is skipped alone.
    static func readAll(_ data: Data) throws -> (items: [LibraryItem], categories: [SoundCategory]) {
        struct Loose: Decodable {
            var version: Int
            var items: [Item]
            var categories: [Cat]?
            struct Item: Decodable {
                var item: LibraryItem?
                init(from decoder: Decoder) throws { item = try? LibraryItem(from: decoder) }
            }
            struct Cat: Decodable {
                var cat: SoundCategory?
                init(from decoder: Decoder) throws { cat = try? SoundCategory(from: decoder) }
            }
        }
        let m = try JSONDecoder().decode(Loose.self, from: data)
        var seen = Set<String>()
        let items = m.items.compactMap(\.item).filter { $0.isValid && seen.insert($0.id).inserted }
        var seenCat = Set<String>()
        let cats = (m.categories ?? []).compactMap(\.cat).filter { seenCat.insert($0.id).inserted }
        return (items, cats)
    }
}

/// The library: the starter set inside the app (works with no internet), the full list from our GitHub Pages
/// (cached for offline), downloaded files (kept for offline) and the hearts. Only plain file requests to our own
/// site: no account, nothing about the user is sent.
@MainActor
final class SoundLibrary: ObservableObject {
    static let shared = SoundLibrary()

    /// Where the full library is published (repo krechkry/bombo-library, built by its GitHub Action). Version 2 is
    /// the curated library (categories, subtypes, curator order) in its own folder; the old list at the site's
    /// root stays for older app builds.
    static let base = URL(string: "https://krechkry.github.io/bombo-library/v2/")!
    static var manifestURL: URL { base.appendingPathComponent("manifest.json") }

    @Published private(set) var items: [LibraryItem] = []
    @Published private(set) var categoryList: [SoundCategory] = []
    @Published private(set) var liked: [String] = []
    /// True once we have the full list (now or from an earlier visit): only then can a liked sound that is not in
    /// the list be called gone.
    @Published private(set) var haveFullList = false
    @Published private(set) var downloading: Set<String> = []
    @Published private(set) var online = false
    @Published private(set) var refreshing = false

    private let defaults: UserDefaults
    private let folder: URL
    private let bundled: URL?
    private static let likedKey = "libraryLiked"
    /// Titles of liked sounds, so a sound that left the library can still be named in Liked.
    private static let likedTitlesKey = "libraryLikedTitles"

    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieAcceptPolicy = .never
        c.httpShouldSetCookies = false
        c.urlCache = nil
        c.timeoutIntervalForRequest = 20
        return URLSession(configuration: c)
    }()

    /// One try at a sound file: the temporary file and the server's answer. `again`: not the first try.
    typealias Download = (_ request: URLRequest, _ again: Bool) async throws -> (URL, URLResponse)
    private let download: Download?
    /// Seconds to wait before each try at a file (their count is how many tries there are).
    private let waits: [Double]

    /// `folder`: downloaded files and the cached manifest. `bundled`: the starter set's folder. `download`: tests
    /// put their own server here (nil: our site).
    init(folder: URL? = nil, bundled: URL? = Bundle.main.url(forResource: "BomboLibrary", withExtension: nil),
         defaults: UserDefaults = .standard, waits: [Double] = [0, 0.3, 0.8, 1.5, 2.5], download: Download? = nil) {
        self.waits = waits
        self.download = download
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        self.folder = folder ?? support.appendingPathComponent("BomboLibrary", isDirectory: true)
        self.bundled = bundled
        self.defaults = defaults
        liked = defaults.stringArray(forKey: Self.likedKey) ?? []
        try? FileManager.default.createDirectory(at: self.folder.appendingPathComponent("audio"), withIntermediateDirectories: true)
        // the list of the first library (before 1.5): not read any more, its sounds are gone or have new ids
        try? FileManager.default.removeItem(at: self.folder.appendingPathComponent("manifest.json"))
        loadLocal()
    }

    // MARK: The list

    private var cachedManifest: URL { folder.appendingPathComponent("manifest-v2.json") }

    /// The starter set plus the last full list we got (offline). The full list's order and categories win.
    func loadLocal() {
        var all: [LibraryItem] = []
        var cats: [SoundCategory] = []
        if let b = bundled, let d = try? Data(contentsOf: b.appendingPathComponent("manifest.json")),
           let list = try? LibraryManifest.readAll(d) { all = list.items; cats = list.categories }
        var full = false
        if let d = try? Data(contentsOf: cachedManifest), let list = try? LibraryManifest.readAll(d) {
            all = Self.merge(list.items, all)
            if !list.categories.isEmpty { cats = list.categories }
            full = true
        }
        items = all
        categoryList = cats
        haveFullList = full
    }

    /// The first list wins, the second adds what the first doesn't have (same id = same file).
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
        var titles = defaults.dictionary(forKey: Self.likedTitlesKey) as? [String: String] ?? [:]
        if let i = liked.firstIndex(of: item.id) {
            liked.remove(at: i)
            titles[item.id] = nil
        } else {
            liked.insert(item.id, at: 0)
            titles[item.id] = item.displayTitle
        }
        defaults.set(liked, forKey: Self.likedKey)
        defaults.set(titles, forKey: Self.likedTitlesKey)
    }

    /// Liked sounds that are no longer in the library (the curated list dropped them): shown in Liked as gone,
    /// never played or added. Empty until we have the full list.
    var goneLiked: [(id: String, title: String?)] {
        guard haveFullList else { return [] }
        let ids = Set(items.map(\.id))
        let titles = defaults.dictionary(forKey: Self.likedTitlesKey) as? [String: String] ?? [:]
        return liked.filter { !ids.contains($0) }.map { ($0, titles[$0]) }
    }

    /// Takes the heart off a sound that left the library.
    func forget(_ id: String) {
        liked.removeAll { $0 == id }
        var titles = defaults.dictionary(forKey: Self.likedTitlesKey) as? [String: String] ?? [:]
        titles[id] = nil
        defaults.set(liked, forKey: Self.likedKey)
        defaults.set(titles, forKey: Self.likedTitlesKey)
    }

    // MARK: Files

    /// The file on this device: in the app (starter set) or downloaded before. Nil: needs a download, also when
    /// what is here is empty or cut short (1.5.1 and older kept such files, see `file`).
    func localFile(_ item: LibraryItem) -> URL? {
        if let b = bundled {
            let u = b.appendingPathComponent(item.file)
            if FileManager.default.fileExists(atPath: u.path) { return u }
        }
        let u = downloaded(item)
        return Self.isWhole(u, bytes: item.bytes) ? u : nil
    }

    /// Is all of the sound in this file? Yes when it has the size the list says. When it doesn't (no size in the
    /// list, or the library has another version of the sound by now), the .m4a itself tells.
    nonisolated static func isWhole(_ url: URL, bytes: Int?) -> Bool {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int, size > 0 else { return false }
        return size == bytes || boxesFit(url, size: size)
    }

    /// An .m4a is a row of boxes, each starting with its length and name. In a whole file the last one ends right
    /// where the file does, and both the index (moov) and the sound (mdat) are there.
    private nonisolated static func boxesFit(_ url: URL, size: Int) -> Bool {
        guard let f = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? f.close() }
        var at = 0
        var names = Set<String>()
        while at < size {
            guard (try? f.seek(toOffset: UInt64(at))) != nil, let head = try? f.read(upToCount: 16), head.count >= 8 else { return false }
            func number(_ r: Range<Int>) -> Int? { Int(exactly: head[r].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }) }
            guard var length = number(0..<4) else { return false }
            if length == 0 { length = size - at }   // "to the end of the file"
            if length == 1 {   // too long for four bytes: the length comes after the name
                guard head.count == 16, let long = number(8..<16) else { return false }
                length = long
            }
            guard length >= 8, length <= size - at else { return false }
            names.insert(String(decoding: head[4..<8], as: UTF8.self))
            at += length
        }
        return names.isSuperset(of: ["moov", "mdat"])
    }

    private func downloaded(_ item: LibraryItem) -> URL {
        folder.appendingPathComponent("audio").appendingPathComponent(item.id + ".m4a")
    }

    /// The file, downloaded once and kept (works offline afterwards). Only a whole file is kept: some of the
    /// servers behind our site can have an empty copy of a sound and send it as if all was well (2026-12-23, about
    /// a third of the sounds). Another try often gets the good copy, see `fetch`.
    func file(_ item: LibraryItem) async throws -> URL {
        if let u = localFile(item) { return u }
        guard let remote = URL(string: item.file, relativeTo: Self.base)?.absoluteURL else { throw LibraryError.notNow }
        downloading.insert(item.id)
        defer { downloading.remove(item.id) }
        let dst = downloaded(item)
        tries: for (n, wait) in waits.enumerated() {
            if wait > 0 { try await Task.sleep(for: .seconds(wait)) }
            var request = URLRequest(url: remote)
            // the site keeps a separate copy for each encoding, so every other try asks for the other one
            if n % 2 == 1 { request.setValue("identity", forHTTPHeaderField: "Accept-Encoding") }
            do {
                let (tmp, r) = try await fetch(request, again: n > 0)
                defer { try? FileManager.default.removeItem(at: tmp) }
                let status = (r as? HTTPURLResponse)?.statusCode ?? 200
                if (400..<500).contains(status) { break tries }   // not there: asking again won't help
                guard status < 400, Self.isWhole(tmp, bytes: item.bytes) else { continue tries }
                try? FileManager.default.removeItem(at: dst)
                try FileManager.default.moveItem(at: tmp, to: dst)
                return dst
            } catch let e as URLError {
                switch e.code {
                case .cancelled: throw CancellationError()
                case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff: throw LibraryError.offline
                case .networkConnectionLost: continue tries
                default: break tries
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                break tries
            }
        }
        throw LibraryError.notNow
    }

    /// One try. Another try goes over a new connection: the old one leads to the same server, which keeps sending
    /// the same empty copy for ten minutes.
    private func fetch(_ request: URLRequest, again: Bool) async throws -> (URL, URLResponse) {
        if let download { return try await download(request, again) }
        guard again else { return try await session.download(for: request) }
        let fresh = URLSession(configuration: session.configuration)
        defer { fresh.finishTasksAndInvalidate() }
        return try await fresh.download(for: request)
    }

    // MARK: Lists for the screen

    enum Tab: String, CaseIterable { case music, sfx, liked }

    /// `likedOnly`: only the hearted ones of that tab (the Liked filter), in the order they were liked.
    func list(_ tab: Tab, category: String?, search: String, likedOnly: Bool = false) -> [LibraryItem] {
        var l: [LibraryItem]
        switch tab {
        case .music: l = sorted(items.filter(\.isMusic))
        case .sfx: l = sorted(items.filter { !$0.isMusic })
        case .liked: l = liked.compactMap { id in items.first { $0.id == id } }
        }
        if likedOnly && tab != .liked {
            let ids = Set(l.map(\.id))
            l = liked.compactMap { id in ids.contains(id) ? items.first { $0.id == id } : nil }
        }
        if let category { l = l.filter { $0.category == category } }
        let q = search.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty {
            l = l.filter { i in
                ([i.title, i.displayTitle, i.category, categoryName(i.category), subtypeName(i) ?? "", i.pack ?? "",
                  i.author] + (i.tags ?? [])).contains {
                    $0.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                }
            }
        }
        return l
    }

    /// The curator's order: categories as the library lists them, inside a category the curator's order (best
    /// first). Items without an order (an older list) keep the list's order, after the ordered ones.
    private func sorted(_ l: [LibraryItem]) -> [LibraryItem] {
        let catIndex = Dictionary(uniqueKeysWithValues: categoryList.enumerated().map { ($1.id, $0) })
        return l.enumerated().sorted { a, b in
            let ca = catIndex[a.element.category] ?? Int.max, cb = catIndex[b.element.category] ?? Int.max
            if ca != cb { return ca < cb }
            let oa = a.element.order ?? Int.max, ob = b.element.order ?? Int.max
            return oa != ob ? oa < ob : a.offset < b.offset
        }.map(\.element)
    }

    /// Categories of a tab: the library's order, then any category it doesn't describe, by name.
    func categories(_ tab: Tab) -> [String] {
        let present = Set(list(tab, category: nil, search: "").map(\.category))
        let known = categoryList.map(\.id).filter(present.contains)
        return known + present.subtracting(known).sorted()
    }

    func category(_ id: String) -> SoundCategory? { categoryList.first { $0.id == id } }

    /// The category's name in the app's language (from the library; an unknown one goes through the app's strings).
    func categoryName(_ id: String) -> String { category(id)?.displayName ?? loc(id) }

    /// The icon of a sound: its subtype's, else its category's, else a note or a wave. Only symbols the system has.
    func icon(_ item: LibraryItem) -> String {
        let c = category(item.category)
        let names = [c?.subtypes?.first { $0.id == item.subtype }?.icon, c?.icon]
        return names.compactMap { $0 }.first(where: Self.symbolExists) ?? (item.isMusic ? "music.note" : "waveform")
    }

    func icon(category id: String) -> String {
        if let i = category(id)?.icon, Self.symbolExists(i) { return i }
        return category(id)?.kind == .music ? "music.note" : "waveform"
    }

    func icon(category id: String, subtype: String) -> String? {
        category(id)?.subtypes?.first { $0.id == subtype }?.icon.flatMap { Self.symbolExists($0) ? $0 : nil }
    }

    nonisolated static func symbolExists(_ name: String) -> Bool { UIImage(systemName: name) != nil }

    func subtypeName(_ item: LibraryItem) -> String? {
        guard let s = item.subtype else { return nil }
        return category(item.category)?.subtypes?.first { $0.id == s }?.displayName
    }

    /// The list cut into sections for the screen: by subtype inside one category, by category otherwise.
    struct Section: Identifiable {
        var id: String
        var title: String?
        var items: [LibraryItem]
    }

    func sections(_ l: [LibraryItem], category: String?) -> [Section] {
        var out: [Section] = []
        for i in l {
            let key = category != nil ? (i.subtype ?? "") : i.category
            if out.last.map({ $0.id.hasSuffix("|" + key) }) != true {
                let title = category != nil ? subtypeName(i) : categoryName(i.category)
                out.append(Section(id: "\(out.count)|" + key, title: title, items: []))
            }
            out[out.count - 1].items.append(i)
        }
        return out
    }
}

enum LibraryError: LocalizedError {
    /// No internet.
    case offline
    /// The internet is there, but the whole file didn't come.
    case notNow

    var errorDescription: String? {
        switch self {
        case .offline: loc("This sound isn't downloaded yet. Connect to the internet and try again.")
        case .notNow: loc("This sound couldn't be downloaded right now. Try again in a moment.")
        }
    }
}
