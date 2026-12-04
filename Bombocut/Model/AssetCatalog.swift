import Foundation
import UniformTypeIdentifiers

/// Mac: what the asset browser (docs/mac.md block 17) shows, category by category. Everything here is something
/// the app already has: your text and caption presets, the filters, effects and transitions, the project's Stacks,
/// sounds and pictures, plus your own library (pictures and sounds kept between projects).
enum AssetCategory: String, CaseIterable, Identifiable {
    case texts, captions, filters, effects, transitions, stacks, sounds, pictures

    var id: String { rawValue }

    var title: String {
        switch self {
        case .texts: return "Text styles"
        case .captions: return "Caption styles"
        case .filters: return "Filters"
        case .effects: return "Effects"
        case .transitions: return "Transitions"
        case .stacks: return "Stacks"
        case .sounds: return "Music & sounds"
        case .pictures: return "Pictures & logos"
        }
    }

    /// The name in the category column (short, so it fits).
    var short: String {
        switch self {
        case .texts: return "Text"
        case .captions: return "Captions"
        case .filters: return "Filters"
        case .effects: return "Effects"
        case .transitions: return "Transitions"
        case .stacks: return "Stacks"
        case .sounds: return "Sounds"
        case .pictures: return "Pictures"
        }
    }

    var icon: String {
        switch self {
        case .texts: return "textformat"
        case .captions: return "captions.bubble"
        case .filters: return "camera.filters"
        case .effects: return "sparkles"
        case .transitions: return "square.split.diagonal.2x2"
        case .stacks: return "square.stack.3d.up"
        case .sounds: return "music.note"
        case .pictures: return "photo"
        }
    }

    /// One line on what a click does, shown above the tiles.
    var hint: String {
        switch self {
        case .texts: return "Click a style: the selected text takes it, or a new text comes in at the playhead."
        case .captions: return "Click a style to give it to the captions."
        case .filters: return "Click a filter to put it on the selected clip. Click again to take it off."
        case .effects: return "Click an effect to put it on the selected clip."
        case .transitions: return "Click a transition to put it on the cut nearest the playhead."
        case .stacks: return "Click a Stack to jump to it."
        case .sounds: return "Click a sound to add it at the playhead. Drop files here to keep them in your library."
        case .pictures: return "Click a picture to add it at the playhead. Drop files here to keep them in your library."
        }
    }
}

extension Project {
    /// Pictures the project's layers use (each file once, in timeline order): logos, stickers, photos on top.
    var layerPictures: [String] {
        var seen = Set<String>()
        return overlays.sorted { $0.start < $1.start }.compactMap { o in
            guard case .image(let file) = o.kind, seen.insert(file).inserted else { return nil }
            return file
        }
    }

    /// Sounds the project uses (each file once, in timeline order), with the name of its first use.
    var soundFiles: [(file: String, name: String, length: Double)] {
        var seen = Set<String>()
        return audio.sorted { $0.start < $1.start }.compactMap { a in
            guard seen.insert(a.file).inserted else { return nil }
            return (a.file, a.name, a.sourceDuration)
        }
    }
}

extension TextPreset {
    /// A text takes a preset's look and stays where it is (position, turn, behind the subject).
    static func restyled(_ current: CaptionStyle, with look: CaptionStyle) -> CaptionStyle {
        var st = look
        st.x = current.x
        st.y = current.y
        st.rotation = current.rotation
        st.behindSubject = current.behindSubject
        return st
    }
}

extension Captions {
    /// The captions with a caption preset's look. Text settings (commas, natural breaks) stay yours, and so does
    /// "behind the subject" (a placement, not a look). Lines are cut again when the preset has other line lengths.
    func applying(_ t: CaptionTemplate) -> Captions {
        var c = self
        let st = t.style
        let needsRecut = c.style.lines != st.lines || c.style.maxChars != st.maxChars
        let behind = c.style.behindSubject
        let punctuation = c.style.punctuation, natural = c.style.naturalBreaks
        let applied: (inout CaptionStyle) -> Void = { s in
            s = st
            s.punctuation = punctuation
            s.naturalBreaks = natural
        }
        if needsRecut { c.restyle(applied) } else { applied(&c.style) }
        c.style.behindSubject = behind
        c.templateID = t.id
        return c
    }
}

/// One file in your own library.
struct OwnLibraryItem: Identifiable, Hashable {
    enum Kind { case picture, sound }

    let url: URL
    let kind: Kind

    var id: String { url.lastPathComponent }
    /// The name you see: the file's name without its extension.
    var name: String { url.deletingPathExtension().lastPathComponent }
}

/// Your own library (docs/mac.md block 17, part two): pictures and logos, music and sounds you use again and
/// again, kept between projects in Application Support/Library. Only on this computer, nothing goes anywhere.
/// A project gets its own copy when you use something, so removing it from the library never breaks a project.
/// Saved looks need no folder: your filters, text styles and caption styles are already shared by all projects.
struct AssetLibrary {
    let folder: URL

    static var shared: AssetLibrary {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return AssetLibrary(folder: base.appendingPathComponent("Library", isDirectory: true))
    }

    /// Bumped when the library changed, so views list it again.
    static let changed = Notification.Name("AssetLibrary.changed")

    /// What a file is to the library (nil: it doesn't take it, e.g. a video).
    static func kind(of url: URL) -> OwnLibraryItem.Kind? {
        guard let t = UTType(filenameExtension: url.pathExtension.lowercased()) else { return nil }
        if t.conforms(to: .movie) { return nil }
        if t.conforms(to: .image) { return .picture }
        if t.conforms(to: .audio) { return .sound }
        return nil
    }

    /// Everything of one kind, by name.
    func items(_ kind: OwnLibraryItem.Kind) -> [OwnLibraryItem] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                                                   options: [.skipsHiddenFiles])) ?? []
        return files.compactMap { u in Self.kind(of: u) == kind ? OwnLibraryItem(url: u, kind: kind) : nil }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Keeps a copy of a file. `name` (without extension) is what it is called; the same name twice gets a number.
    @discardableResult
    func add(_ src: URL, name: String? = nil) throws -> OwnLibraryItem {
        guard let kind = Self.kind(of: src) else {
            throw NSError(domain: "Bombocut", code: 2, userInfo: [NSLocalizedDescriptionKey: loc("Only pictures and sounds go into the library.")])
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let ext = src.pathExtension.lowercased()
        let base = Self.clean(name ?? src.deletingPathExtension().lastPathComponent)
        var dest = folder.appendingPathComponent(base).appendingPathExtension(ext)
        var n = 2
        while FileManager.default.fileExists(atPath: dest.path) {
            dest = folder.appendingPathComponent("\(base) \(n)").appendingPathExtension(ext)
            n += 1
        }
        let scoped = src.startAccessingSecurityScopedResource()
        defer { if scoped { src.stopAccessingSecurityScopedResource() } }
        try FileManager.default.copyItem(at: src, to: dest)
        return OwnLibraryItem(url: dest, kind: kind)
    }

    /// Takes a file out of the library (projects that used it keep their own copy).
    func remove(_ item: OwnLibraryItem) {
        guard item.url.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL else { return }
        try? FileManager.default.removeItem(at: item.url)
    }

    /// A name that is safe as a file name.
    static func clean(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "/:\\\0").union(.newlines)
        let t = s.components(separatedBy: bad).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        let short = String(t.prefix(80))
        return short.isEmpty || short.hasPrefix(".") ? "Item" : short
    }
}
