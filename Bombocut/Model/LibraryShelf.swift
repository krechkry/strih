import Foundation

// Categories and favorites for the Effects and Transitions libraries (iOS 1.4 31, Krystof 2026-12-07: "there will
// be more effects and transitions, so people need a way to keep theirs"). Each effect / transition says which
// categories it is in (a new one only needs a line there); the row on top of the library is Favorites, All, then
// the categories that have something in them. Favorites live on the phone (UserDefaults), the same in every project.

/// A category chip in a library.
struct LibraryCategory: Hashable, Identifiable {
    let id: String
    /// English key, translated in Localizable.
    let title: String
}

/// What the library's top row picks and keeps.
enum LibraryShelf {
    static let favorites = "favorites"
    static let all = "all"

    /// Which libraries keep favorites (their own list each).
    enum Library: String {
        case effects = "fx", transitions = "cut", gifs = "gif", audioFX = "audio"
        var favoritesKey: String { "favorites.\(rawValue)" }
        var shelfKey: String { "libraryShelf.\(rawValue)" }
    }

    static func decode(_ raw: String) -> [String] {
        var out: [String] = []
        for id in raw.split(separator: ",").map(String.init) where !id.isEmpty {
            for n in renamed[id] ?? [id] where !out.contains(n) { out.append(n) }
        }
        return out
    }

    /// Favorites that became something else: 1.4's one Subject Slide In is four transitions in 1.4.1 (one per
    /// direction), a heart on it stays on all four.
    static let renamed: [String: [String]] = [
        "style.subjectSlide": [CutStyleKind.subjectSlideUp, .subjectSlideDown, .subjectSlideLeft, .subjectSlideRight]
            .map { "style.\($0.rawValue)" },
    ]

    static func encode(_ ids: [String]) -> String { ids.joined(separator: ",") }

    /// The favorites with `id` added (at the end) or taken out.
    static func toggling(_ id: String, in ids: [String]) -> [String] {
        ids.contains(id) ? ids.filter { $0 != id } : ids + [id]
    }

    /// The categories worth a chip: only the ones something is in, in their own order.
    static func used(_ all: [LibraryCategory], itemCategories: [[String]]) -> [LibraryCategory] {
        let inUse = Set(itemCategories.flatMap { $0 })
        return all.filter { inUse.contains($0.id) }
    }

    /// The shelf to show when the library opens: the one used last; nothing yet (or empty Favorites, or a category
    /// that is gone): Favorites when there are some, else All. A library without All (GIFs, iOS 1.5.2 34) gives its
    /// own `fallback` (a category), which also stands in for All.
    static func opening(last: String, favorites: [String], categories: [String], fallback: String = all) -> String {
        if categories.contains(last) || (last == all && fallback == all) { return last }
        if last == self.favorites, !favorites.isEmpty { return last }
        return favorites.isEmpty ? fallback : self.favorites
    }

    /// The items on a shelf, in library order (Favorites: in library order too, so the tiles don't jump around).
    static func filter<T>(_ items: [T], shelf: String, favorites: [String],
                          id: (T) -> String, categories: (T) -> [String]) -> [T] {
        switch shelf {
        case all: return items
        case self.favorites:
            let fav = Set(favorites)
            return items.filter { fav.contains(id($0)) }
        default: return items.filter { categories($0).contains(shelf) }
        }
    }
}

// MARK: Effects

extension FXKind {
    /// The library's order (All and every category): Dadcam second, among the first ones you see (Krystof 2026-12-07:
    /// "posuň dadcam efekt někam mezi prvních 6 efektů"). The enum's own order stays as it was.
    static let library: [FXKind] = [.cameraShake, .dadcam, .fisheye, .lensDistortion, .lowQuality, .lensBlur, .helios, .gaussianBlur, .invertColor, .wiggle, .paper, .censor, .censorBar, .vhs, .dropShadow, .contactShadow, .stopMotion, .slowShutter]

    static let categories: [LibraryCategory] = [
        LibraryCategory(id: "retro", title: "Retro"),
        LibraryCategory(id: "camera", title: "Camera"),
        LibraryCategory(id: "time", title: "Time"),
        LibraryCategory(id: "stylize", title: "Stylize"),
    ]

    /// Which chips it shows under (one or more ids from `categories`).
    var categories: [String] {
        switch self {
        case .vhs: return ["retro"]
        case .dadcam: return ["retro", "camera"]
        case .lowQuality: return ["retro", "camera"]
        case .cameraShake: return ["camera"]
        case .lensBlur: return ["camera"]
        case .helios: return ["camera", "retro"]
        case .gaussianBlur: return ["camera", "stylize"]
        case .invertColor: return ["stylize"]
        case .wiggle: return ["stylize"]
        case .paper: return ["stylize"]
        case .fisheye: return ["camera", "retro"]
        case .lensDistortion: return ["camera"]
        case .slowShutter: return ["camera", "time"]
        case .stopMotion: return ["time"]
        case .censor, .censorBar: return ["stylize"]
        case .dropShadow, .contactShadow: return ["stylize"]
        }
    }

    /// The id kept in favorites.
    var favoriteID: String { rawValue }
}

// MARK: Transitions

/// A tile in the transitions library: a plain kind (crossfade, slides, zooms...) or a transition look (Flash, Glitch...).
enum TransitionItem: Hashable, Identifiable {
    case anim(MotionAnim)
    case style(CutStyleKind)

    var id: String {
        switch self {
        case .anim(let m): return "anim.\(m.rawValue)"
        case .style(let s): return "style.\(s.rawValue)"
        }
    }

    /// Everything in the library apart from None, in library order.
    static var library: [TransitionItem] {
        MotionAnim.transitions.filter { $0 != .none }.map { .anim($0) } + CutStyleKind.allCases.map { .style($0) }
    }

    static let categories: [LibraryCategory] = [
        LibraryCategory(id: "basic", title: "Basic"),
        LibraryCategory(id: "motion", title: "Motion"),
        LibraryCategory(id: "light", title: "Light & glow"),
        LibraryCategory(id: "stylized", title: "Stylized"),
        LibraryCategory(id: "mask", title: "Mask"),
    ]

    /// Which chips it shows under (one or more ids from `categories`).
    var categories: [String] {
        switch self {
        case .anim(let m):
            switch m {
            case .none, .fade, .smooth: return ["basic"]
            case .zoomIn, .zoomOut, .slideLeft, .slideRight, .slideUp, .slideDown, .pop: return ["motion"]
            }
        case .style(let s):
            switch s {
            case .flash, .lightLeak: return ["light"]
            case .shake: return ["motion", "stylized"]
            case .glitch, .invertFrame: return ["stylized"]
            case .flashMask: return ["mask", "light"]
            case .subjectSlideUp, .subjectSlideDown, .subjectSlideLeft, .subjectSlideRight: return ["mask", "motion"]
            }
        }
    }
}
