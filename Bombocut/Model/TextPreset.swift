import Foundation

/// A saved look for text layers: everything in Text, Font and Style (size, spacing, font, colors, outline, shadow,
/// box, capitals). Where the text sits stays its own.
struct TextPreset: Codable, Hashable, Identifiable {
    var extra = Extra()
    var id = UUID()
    var name: String
    var style: CaptionStyle

    /// The look without the placement, so two texts in different places can match.
    static func look(_ s: CaptionStyle) -> CaptionStyle {
        var l = s
        l.x = 0
        l.y = 0
        l.rotation = 0
        l.behindSubject = false
        return l
    }
}

/// Your text presets, shared by all projects.
enum TextPresetStore {
    private static let file = "text-presets.json"

    static func load() -> [TextPreset] { SyncedLists.shared.load(TextPreset.self, file) }

    static func save(_ list: [TextPreset]) {
        SyncedLists.shared.save(list, file)
        CloudPrefs.fileSaved()
    }

    static func delete(_ id: UUID) {
        SyncedLists.shared.delete([id.uuidString], file)
        CloudPrefs.fileSaved()
    }
}
