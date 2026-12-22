import SwiftUI

/// The project's media as the Mac's workspace shows it (docs/mac.md block 12): your own folders and a color for
/// each file. The color also shows on that file's clips in the timeline. Saved with the project, so it travels
/// to the iPhone and back (the iPhone keeps it, it just doesn't show it yet).
struct MediaBin: Codable, Hashable {
    var folders: [MediaFolder] = []
    /// Media file -> its color (`MediaColor` raw value).
    var colors: [String: Int] = [:]

    var isEmpty: Bool { folders.isEmpty && colors.isEmpty }

    func color(of file: String) -> MediaColor? { colors[file].flatMap(MediaColor.init(rawValue:)) }

    /// The folder a file is in (nil: loose).
    func folder(of file: String) -> UUID? { folders.first { $0.files.contains(file) }?.id }

    /// Puts a file into a folder (nil: out of every folder).
    mutating func move(_ file: String, to folder: UUID?) {
        for i in folders.indices { folders[i].files.removeAll { $0 == file } }
        if let folder, let i = folders.firstIndex(where: { $0.id == folder }) { folders[i].files.append(file) }
    }
}

struct MediaFolder: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var files: [String] = []
}

/// The colors a file can get (like labels in the Finder).
enum MediaColor: Int, CaseIterable, Identifiable {
    case red = 1, orange, yellow, green, blue, purple, pink

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .red: return "Red"
        case .orange: return "Orange"
        case .yellow: return "Yellow"
        case .green: return "Green"
        case .blue: return "Blue"
        case .purple: return "Purple"
        case .pink: return "Pink"
        }
    }

    var color: Color {
        switch self {
        case .red: return Color(red: 0.96, green: 0.32, blue: 0.30)
        case .orange: return Color(red: 1.0, green: 0.60, blue: 0.20)
        case .yellow: return Color(red: 1.0, green: 0.86, blue: 0.25)
        case .green: return Color(red: 0.35, green: 0.85, blue: 0.45)
        case .blue: return Color(red: 0.30, green: 0.62, blue: 1.0)
        case .purple: return Color(red: 0.70, green: 0.45, blue: 1.0)
        case .pink: return Color(red: 1.0, green: 0.45, blue: 0.75)
        }
    }
}

/// One file the project uses, for the workspace's media list.
struct MediaItem: Identifiable, Hashable {
    enum Kind { case video, picture, sound }

    var file: String
    var kind: Kind
    /// Length of the whole file (seconds; 0 for a picture).
    var length: Double
    /// Where it is first used on the timeline.
    var firstUse: Double
    /// How many clips, layers or sounds use it.
    var uses: Int
    /// A name to show: the sound's own name, or the kind and number ("Video 3").
    var name: String

    var id: String { file }
}

extension Project {
    /// Every file in the project, in timeline order of first use: clips, then layers, then sounds.
    var mediaItems: [MediaItem] {
        var out: [MediaItem] = []
        var at: [String: Int] = [:]
        func add(_ file: String, _ kind: MediaItem.Kind, _ length: Double, _ start: Double, _ name: String?) {
            if let i = at[file] {
                out[i].uses += 1
                out[i].firstUse = min(out[i].firstUse, start)
                return
            }
            at[file] = out.count
            out.append(MediaItem(file: file, kind: kind, length: length, firstUse: start, uses: 1, name: name ?? ""))
        }
        let starts = clipStarts
        for (i, c) in clips.enumerated() where !c.isGap {
            add(c.mediaFile, c.still ? .picture : .video, c.still ? 0 : c.sourceDuration, starts[i], nil)
        }
        for o in overlays {
            switch o.kind {
            case .video(let file, let length, _): add(file, .video, length, o.start, nil)
            case .image(let file): add(file, .picture, 0, o.start, nil)
            default: break
            }
        }
        for a in audio { add(a.file, .sound, a.sourceDuration, a.start, a.name) }
        // names for the ones without: "Video 1", "Picture 2"... in order
        var counts: [MediaItem.Kind: Int] = [:]
        for i in out.indices where out[i].name.isEmpty {
            counts[out[i].kind, default: 0] += 1
            let n = counts[out[i].kind]!
            out[i].name = String(format: loc(out[i].kind == .picture ? "Picture %lld" : "Video %lld"), n)
        }
        return out
    }
}

/// Mac (block 29, Krystof 2026-12-02: "druhy zobrazení v media pool a řazení jako v každém SW"): how the Media tab
/// shows the files and in what order. Both remembered (`macMediaView`, `macMediaSort`, `macMediaAscending`).
enum MediaView: String, CaseIterable {
    case tiles, details, list

    var title: String {
        switch self {
        case .tiles: return "Tiles"
        case .details: return "Rows with details"
        case .list: return "List"
        }
    }

    var icon: String {
        switch self {
        case .tiles: return "square.grid.2x2"
        case .details: return "list.bullet.rectangle"
        case .list: return "list.bullet"
        }
    }
}

enum MediaSort: String, CaseIterable {
    /// Where it is first used on the timeline (how the list was before).
    case timeline, name, date, length, kind, uses

    var title: String {
        switch self {
        case .timeline: return "Timeline order"
        case .name: return "Name"
        case .date: return "Date"
        case .length: return "Length"
        case .kind: return "Kind"
        case .uses: return "Uses"
        }
    }

    /// The files in this order. `dates`: when each file was made (missing ones count as the oldest). Ties keep
    /// the timeline order, so the list never jumps between two equal files.
    func sorted(_ items: [MediaItem], ascending: Bool, dates: [String: Date] = [:]) -> [MediaItem] {
        let base = Dictionary(items.enumerated().map { ($1.file, $0) }, uniquingKeysWith: { a, _ in a })
        func rank(_ k: MediaItem.Kind) -> Int { k == .video ? 0 : k == .picture ? 1 : 2 }
        func before(_ a: MediaItem, _ b: MediaItem) -> Bool? {
            switch self {
            case .timeline: return nil
            case .name:
                let r = a.name.localizedStandardCompare(b.name)
                return r == .orderedSame ? nil : r == .orderedAscending
            case .date:
                let x = dates[a.file] ?? .distantPast, y = dates[b.file] ?? .distantPast
                return x == y ? nil : x < y
            case .length: return a.length == b.length ? nil : a.length < b.length
            case .kind: return rank(a.kind) == rank(b.kind) ? nil : rank(a.kind) < rank(b.kind)
            case .uses: return a.uses == b.uses ? nil : a.uses < b.uses
            }
        }
        return items.sorted { a, b in
            if let r = before(a, b) { return ascending ? r : !r }
            let x = base[a.file] ?? 0, y = base[b.file] ?? 0
            return ascending || self == .timeline ? x < y : x > y
        }
    }
}
