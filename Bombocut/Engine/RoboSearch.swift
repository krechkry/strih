import Foundation

// MARK: Robo songs: finding the song (the only part of BOMBOCUT that goes online)
//
// Robo Proxy Music (phase 1): the user picks any famous song, BOMBOCUT makes its own silly 8-bit robo stand-in
// with the same tempo and key, the user cuts to it, exports without it and adds the real song on Instagram or
// TikTok. What goes out: the search text (to Deezer, or iTunes when Deezer finds nothing) and the picked song's
// ID (and for LRCLIB the picked song's title, artist, album and length). Nothing about the user, their videos or projects. No account, no key, no cookies (ephemeral session).
// Never YouTube. The 30 s preview is only read into a temp file for the tempo and key, then deleted
// (RoboAnalysis); it is never kept, played in the editor or exported.

/// One song in the search results.
struct SongHit: Hashable, Identifiable {
    enum Source: String { case deezer, itunes }
    var source: Source
    /// The service's own ID (a number as text).
    var serviceID: String
    var title: String
    var artist: String
    var album: String?
    /// Seconds (0: unknown).
    var duration: Double
    var cover: URL?
    var preview: URL?
    /// From Deezer's track details (0 or nil: unknown, which is often the case).
    var bpm: Double?

    var id: String { source.rawValue + ":" + serviceID }
}

enum SongSearchError: LocalizedError {
    case offline, nothing
    var errorDescription: String? {
        switch self {
        case .offline: return loc("Song search needs the internet. Check the connection and try again.")
        case .nothing: return loc("No song found. Try the title and the artist.")
        }
    }
}

/// Reading the answers of Deezer and iTunes (pure, so tests run on saved answers without the network).
enum SongParse {
    private static func json(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func number(_ v: Any?) -> Double? {
        if let d = v as? Double { return d }
        if let i = v as? Int { return Double(i) }
        if let s = v as? String { return Double(s) }
        return nil
    }

    private static func idText(_ v: Any?) -> String? {
        if let i = v as? Int { return String(i) }
        if let d = v as? Double { return String(Int(d)) }
        if let s = v as? String, !s.isEmpty { return s }
        return nil
    }

    private static func url(_ v: Any?) -> URL? {
        guard let s = v as? String, !s.isEmpty, let u = URL(string: s), u.scheme == "https" else { return nil }
        return u
    }

    private static func deezerTrack(_ t: [String: Any]) -> SongHit? {
        guard let id = idText(t["id"]), let title = t["title"] as? String else { return nil }
        if (t["readable"] as? Bool) == false { return nil }
        let artist = (t["artist"] as? [String: Any])?["name"] as? String ?? ""
        let album = t["album"] as? [String: Any]
        let bpm = number(t["bpm"]).flatMap { $0 > 0 ? $0 : nil }
        return SongHit(source: .deezer, serviceID: id, title: title, artist: artist, album: album?["title"] as? String,
                       duration: number(t["duration"]) ?? 0,
                       cover: url(album?["cover_medium"]) ?? url(album?["cover"]),
                       preview: url(t["preview"]), bpm: bpm)
    }

    /// `https://api.deezer.com/search?q=...`: the songs found (an error answer: none).
    static func deezerSearch(_ data: Data) -> [SongHit] {
        guard let root = json(data), let list = root["data"] as? [[String: Any]] else { return [] }
        return list.filter { ($0["type"] as? String ?? "track") == "track" }.compactMap(deezerTrack)
    }

    /// `https://api.deezer.com/track/{id}`: the song with its BPM (nil: an error answer).
    static func deezerTrackDetail(_ data: Data) -> SongHit? {
        guard let root = json(data), root["error"] == nil else { return nil }
        return deezerTrack(root)
    }

    /// `https://itunes.apple.com/search?term=...&entity=song`: the songs found.
    static func itunesSearch(_ data: Data) -> [SongHit] {
        guard let root = json(data), let list = root["results"] as? [[String: Any]] else { return [] }
        return list.compactMap { t in
            guard (t["kind"] as? String ?? "song") == "song", let id = idText(t["trackId"]),
                  let title = t["trackName"] as? String else { return nil }
            let cover = (t["artworkUrl100"] as? String).flatMap { URL(string: $0.replacingOccurrences(of: "100x100", with: "250x250")) }
            return SongHit(source: .itunes, serviceID: id, title: title, artist: t["artistName"] as? String ?? "",
                           album: t["collectionName"] as? String,
                           duration: (number(t["trackTimeMillis"]) ?? 0) / 1000,
                           cover: cover?.scheme == "https" ? cover : nil, preview: url(t["previewUrl"]), bpm: nil)
        }
    }
}

/// The online part: search, track details and the 30 s preview (to a temp file). No cookies, no cache, no account.
enum SongSearch {
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieAcceptPolicy = .never
        c.httpShouldSetCookies = false
        c.urlCache = nil
        c.timeoutIntervalForRequest = 15
        // LRCLIB asks every client to say who it is: app name, version and a link
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1"
        c.httpAdditionalHeaders = ["User-Agent": "Bombocut/\(version) (https://github.com/krechkry/strih)"]
        return URLSession(configuration: c)
    }()

    private static func get(_ url: URL) async throws -> Data {
        do {
            let (data, response) = try await session.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode ?? 200 < 400 else { throw SongSearchError.offline }
            return data
        } catch is CancellationError {
            throw CancellationError()
        } catch let e as SongSearchError {
            throw e
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw SongSearchError.offline
        }
    }

    static func deezerSearchURL(_ text: String) -> URL? {
        var c = URLComponents(string: "https://api.deezer.com/search")
        c?.queryItems = [URLQueryItem(name: "q", value: text), URLQueryItem(name: "limit", value: "25")]
        return c?.url
    }

    static func itunesSearchURL(_ text: String) -> URL? {
        var c = URLComponents(string: "https://itunes.apple.com/search")
        c?.queryItems = [URLQueryItem(name: "term", value: text), URLQueryItem(name: "entity", value: "song"),
                         URLQueryItem(name: "limit", value: "25")]
        return c?.url
    }

    /// Deezer first; iTunes when Deezer can't be reached or finds nothing.
    static func search(_ text: String) async throws -> [SongHit] {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        var deezerFailed = false
        if let u = deezerSearchURL(q) {
            do {
                let hits = SongParse.deezerSearch(try await get(u))
                if !hits.isEmpty { return hits }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                deezerFailed = true
            }
        }
        guard let u = itunesSearchURL(q) else { throw SongSearchError.nothing }
        do {
            let hits = SongParse.itunesSearch(try await get(u))
            if hits.isEmpty { throw SongSearchError.nothing }
            return hits
        } catch let e as SongSearchError {
            throw deezerFailed && e == .nothing ? SongSearchError.offline : e
        }
    }

    /// Deezer's track details (BPM and a fresh preview link); the hit as it is for iTunes or when it fails.
    static func details(_ hit: SongHit) async -> SongHit {
        guard hit.source == .deezer, let u = URL(string: "https://api.deezer.com/track/\(hit.serviceID)"),
              let data = try? await get(u), var d = SongParse.deezerTrackDetail(data) else { return hit }
        if d.cover == nil { d.cover = hit.cover }
        if d.preview == nil { d.preview = hit.preview }
        return d
    }

    /// When the lines are sung (LRCLIB): only the times and repeats come back, the words are dropped on the way.
    static func lyricTiming(_ hit: SongHit) async -> LyricTiming.Answer {
        if let u = SongMapSource.lrclibGetURL(title: hit.title, artist: hit.artist, album: hit.album, duration: hit.duration),
           let data = try? await get(u) {
            let a = LyricTiming.parse(data, duration: hit.duration)
            if a != .none { return a }
        }
        guard let u = SongMapSource.lrclibSearchURL(title: hit.title, artist: hit.artist), let data = try? await get(u) else {
            return .none
        }
        return LyricTiming.parse(data, duration: hit.duration)
    }

    /// The preview into a temp file (the caller deletes it right after reading it).
    static func downloadPreview(_ url: URL) async -> URL? {
        guard url.scheme == "https", let (tmp, response) = try? await session.download(from: url),
              (response as? HTTPURLResponse)?.statusCode ?? 200 < 400 else { return nil }
        let ext = url.pathExtension.isEmpty ? "mp3" : url.pathExtension
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent("robo-preview-\(UUID().uuidString).\(ext)")
        do {
            try FileManager.default.moveItem(at: tmp, to: dest)
            return dest
        } catch {
            try? FileManager.default.removeItem(at: tmp)
            return nil
        }
    }
}
