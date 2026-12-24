import AVFoundation
import Foundation

// What is at hand in every project: the app's own GIFs and arrows, and the person's own things.

/// One of the person's own things: a GIF, a logo, a picture, a short sound or a video. The file in the Media folder is a
/// copy made only for this, so nothing happens to it when the one it came from is deleted or its disk goes away.
struct OwnThing: Codable, Hashable, Identifiable {
    enum Kind: String, Codable { case video, photo, sound }
    var file: String
    var name: String
    /// A model calls it by this: 3 is T3. It stays the same when others go.
    var number = 0
    var kind: Kind
    var length: Double
    var aspect: Double?
    var hasSound = true
    /// The picked part.
    var from: Double?
    var to: Double?
    /// A held picture or a GIF: the clip made for it.
    var clip: Clip?
    /// What it was made from, so the same thing isn't there twice.
    var origin: String?
    var added = Date()
    var id: String { file }

    static var store: URL { Folders.support.appendingPathComponent("things.json") }

    /// (one that can't be read, from a newer version, doesn't take the others with it)
    private struct Maybe: Codable {
        var one: OwnThing?
        init(from d: Decoder) throws { one = try? OwnThing(from: d) }
    }
    static func load(_ at: URL? = nil) -> [OwnThing] {
        guard let d = try? Data(contentsOf: at ?? store) else { return [] }
        return ((try? JSONDecoder().decode([Maybe].self, from: d)) ?? []).compactMap(\.one)
    }
    static func save(_ all: [OwnThing], _ at: URL? = nil) throws {
        let u = at ?? store
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(all).write(to: u, options: .atomic)
    }

    /// The name a model uses.
    var call: String { "T\(number)" }
    static func find(_ name: String, in all: [OwnThing]) -> OwnThing? { all.first { $0.call == name } }

    /// Whether any project says this file's name, also in the steps back on the disk: then the file has to stay.
    static func isUsed(_ file: String, in folders: [URL]) -> Bool {
        let word = Data(file.utf8), fm = FileManager.default
        for f in folders {
            guard let all = fm.enumerator(at: f, includingPropertiesForKeys: [.isRegularFileKey]) else { continue }
            for case let u as URL in all {
                guard (try? u.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true, let d = try? Data(contentsOf: u, options: .alwaysMapped) else { continue }
                if d.range(of: word) != nil { return true }
            }
        }
        return false
    }

    /// A new clip of it (the picked part).
    func made() -> Clip {
        var c = clip ?? Clip(mediaFile: file, sourceDuration: length)
        c.id = UUID()
        if clip == nil {
            c.aspect = aspect
            c.fill = true
            if let from { c.inPoint = max(0, from) }
            if let to, to > c.inPoint + 0.05 { c.outPoint = min(length, to) }
        }
        return c
    }
}

extension OwnThing {
    /// As footage a model puts in by its short name.
    var spoken: Spoken { Spoken(name: call, media: file, words: [], length: length, title: name, still: clip?.still) }
    /// What a model reads about them.
    static func said(_ all: [OwnThing]) -> String {
        all.isEmpty ? "none yet" : all.map { t in
            let what = t.kind == .sound ? "sound \(t.length.short) s" : t.clip?.loop != nil ? "GIF" : t.kind == .photo ? "picture" : "video \(t.length.short) s"
            return "\(t.call) \"\(t.name)\" \(what)\(Clip.isClear(t.file) ? ", see-through" : "")"
        }.joined(separator: "; ")
    }
    /// Over the video: a GIF and a see-through picture as a mark, the rest as any shot.
    var isMark: Bool { Clip.isClear(file) || clip?.loop != nil }
    func layer(on canvas: Double) -> Clip { isMark ? made().asMark(on: canvas) : made() }
}

extension Clip {
    /// A picture with see-through parts is written into a file with this name, so it is known for what it is everywhere.
    static let clearName = "clear-"
    static func isClear(_ file: String) -> Bool { file.hasPrefix(clearName) }

    /// How big a GIF or a logo comes over the video, a part of the frame.
    static let markSize = 0.5
    /// The clip as a mark on the video: whole, not cut, half as big as the frame. A picture made in the shape of the video
    /// (a frame around it) covers all of it.
    func asMark(on canvas: Double) -> Clip {
        var c = self
        c.fill = false
        let whole = aspect.map { abs($0 / canvas - 1) < 0.03 } ?? false
        c.transform.scale = whole && Self.isClear(mediaFile) ? 1 : Self.markSize
        return c
    }
}

extension Overlay {
    /// A layer at scale 1 is this big in the frame.
    static let fresh = 0.7
    /// How big a mark is, a part of the frame.
    var markSize: Double { clip?.clip.transform.scale ?? transform.scale * Self.fresh }
}

// MARK: The app's own GIFs

extension GifItem {
    /// Circles and arrows first: a person comes for them more often than for the dances.
    static let pointing: [GifItem] = BasicGif.allCases.map { .sticker(.basic($0)) }
    static let bombo: [GifItem] = BomboDance.allCases.map { .dance($0) } + Sticker.all.filter { $0.shelf == GifLibrary.bombo }.map { .sticker($0) }
    static let app = pointing + bombo

    /// The name a model uses: "arrow", "squat".
    var call: String {
        switch self {
        case .mine(let f): f
        case .dance(let d): "\(d)"
        case .sticker(let s): s.id.replacingOccurrences(of: "basic.", with: "").replacingOccurrences(of: "meme.", with: "").replacingOccurrences(of: ".filled", with: "Filled")
        }
    }

    /// The drawn ones as a layer. nil: a dance, it is made into a film first.
    func drawn(_ length: Double, color: RGBA = .lime) -> Overlay? {
        guard case .sticker(let s) = self else { return nil }
        var o = Overlay(kind: .sticker(s.id, color: color), start: 0, duration: length)
        o.aspect = 1
        o.transform.scale = Clip.markSize
        return o
    }
}

extension BomboDance {
    /// (it lies in the framework, not in the app)
    var film: URL? { Bundle.bombocut.url(forResource: rawValue, withExtension: "apng") }
    static let filmName = "dance-"
    var fileName: String { Self.filmName + rawValue + ".mov" }
    static func of(_ file: String) -> BomboDance? { allCases.first { $0.fileName == file } }

    /// The dance as a film in the Media folder, one for all projects, and as a layer that lasts whole rounds.
    func danced(_ length: Double? = nil, room: Double, tempo: ProjectTempo?) async throws -> Overlay {
        let to = Paths.mediaURL(fileName), fm = FileManager.default
        if (try? await Media.probe(to)) == nil {
            guard let film else { throw EditError("the dance is missing in the app") }
            let gif = try await GifVideo.make(from: film, exactLoop: loop)
            // (made at the same time by the window and by Claude: the first one stays)
            if (try? await Media.probe(to)) == nil { _ = try? fm.removeItem(at: to); try? fm.moveItem(at: gif.url, to: to) }
            if fm.fileExists(atPath: gif.url.path) { try? fm.removeItem(at: gif.url) }
        }
        let info = try await Media.probe(to), speed = Self.speed(for: tempo), most = info.duration / speed
        let long = length.map { min($0, most) } ?? GifLoop.startLength(loop: loop / speed, atLeast: min(Defaults.layerLength, room), most: min(room, most))
        var o = Overlay(kind: .video(file: fileName, sourceDuration: info.duration, inPoint: 0), start: 0, duration: long)
        (o.loop, o.speed, o.volume) = (loop, speed, 0)
        if info.size.height > 0 { o.aspect = info.size.width / info.size.height }
        return o
    }
}
