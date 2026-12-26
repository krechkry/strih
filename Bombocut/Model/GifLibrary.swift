import Foundation

// The GIFs library in categories (iOS 1.5.2 34, Krystof 2026-12-22: "GIF menu rozdělit do kategorií jako efekty").
// The row on top is Mine, Favorites, then the categories (Bombo, Basic). A new category is one line in
// `categories` and the GIFs saying they are in it (`Sticker.shelf`). Favorites live on the phone (UserDefaults,
// `favorites.gif`), the same in every project, like the Effects and Transitions favorites (LibraryShelf).

/// One tile in the GIFs library.
enum GifItem: Hashable, Identifiable {
    /// One of your own GIFs (MyGifs), by its file name.
    case mine(String)
    /// The green guy dancing on the beat (BomboDance).
    case dance(BomboDance)
    /// One of our own drawings (Stickers.swift).
    case sticker(Sticker)

    /// Kept in favorites.
    var id: String {
        switch self {
        case .mine(let file): return "mine.\(file)"
        case .dance(let d): return "dance.\(d.rawValue)"
        case .sticker(let s): return "sticker.\(s.id)"
        }
    }

    /// The chip it shows under.
    var categories: [String] {
        switch self {
        case .mine: return [GifLibrary.mine.id]
        case .dance: return [GifLibrary.bombo]
        case .sticker(let s): return [s.shelf]
        }
    }
}

enum GifLibrary {
    /// First, before Favorites.
    static let mine = LibraryCategory(id: "mine", title: "Mine")
    static let bombo = "bombo"
    static let basics = "basics"
    /// After Favorites, in this order.
    static let categories: [LibraryCategory] = [
        LibraryCategory(id: bombo, title: "Bombo"),
        LibraryCategory(id: basics, title: "Basic"),
    ]
    /// Where the library opens when nothing was picked before and there are no favorites.
    static let fallback = bombo

    /// Every tile in library order: your own (newest first), the dances, our drawings.
    static func items(mine: [String]) -> [GifItem] {
        mine.map { .mine($0) } + BomboDance.allCases.map { .dance($0) } + Sticker.all.map { .sticker($0) }
    }
}

extension Sticker {
    /// The GIFs library category it is in (GifLibrary.categories).
    var shelf: String {
        switch self {
        case .meme, .bombo, .bomboFilled, .cinema: return GifLibrary.bombo
        case .basic: return GifLibrary.basics
        case .solid: return ""   // not a GIF
        }
    }
}
