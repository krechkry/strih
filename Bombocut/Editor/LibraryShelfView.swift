import SwiftUI

/// The top of the Effects and Transitions libraries (iOS 1.4 31): a row of chips (Favorites, All, the categories)
/// and the tiles of the chosen one under it. The same look as the Filters tabs. Favorites and the last chip used are
/// kept on the phone, for every project. `content` gets the chosen shelf, the favorites and a way to heart / unheart
/// one, and lays out the tiles (None first, then `LibraryShelf.filter`). GIFs (iOS 1.5.2 34) put a category before
/// Favorites (Mine) and have no All.
struct LibraryShelfView<Content: View>: View {
    let library: LibraryShelf.Library
    /// The categories with something in them, in order.
    let categories: [LibraryCategory]
    /// Shown under the tiles while Favorites is empty.
    let emptyHint: String
    /// Chips before Favorites (GIFs: Mine).
    var leading: [LibraryCategory] = []
    /// Whether there is an All chip.
    var showsAll = true
    /// The shelf when there is nothing to go back to and no favorites (All, or a category when there is no All).
    var fallback = LibraryShelf.all
    /// Favorites has something besides the hearted tiles (the saved effect stacks, iOS 1.5.2 37): it opens there and
    /// shows no "no favorites yet" note.
    var moreFavorites = false
    /// The heart comes last in the row and the chosen chip is lime (Audio FX, as Krystof approved it 2026-12-24).
    var heartLast = false
    /// It opens here whatever was open last (Replace: where the layer's GIF is).
    var opensAt: String?
    /// The chips stay and only the tiles scroll, from this tile's id when it is there (Replace). Nil: all of it is part of
    /// the panel's own scroll view.
    var scrollsFrom: String??
    @ViewBuilder let content: (_ shelf: String, _ favorites: [String], _ toggle: @escaping (String) -> Void) -> Content

    @AppStorage private var favoritesRaw: String
    @AppStorage private var shelfRaw: String
    /// The chip picked while the library is open (set from `shelfRaw` when it opens).
    @State private var shelf: String?
    /// The NEW labels on the chips (GIFs).
    var news = NewLabels()

    init(library: LibraryShelf.Library, categories: [LibraryCategory], emptyHint: String,
         leading: [LibraryCategory] = [], showsAll: Bool = true, fallback: String = LibraryShelf.all,
         moreFavorites: Bool = false, heartLast: Bool = false, opensAt: String? = nil, scrollsFrom: String?? = nil,
         @ViewBuilder content: @escaping (_ shelf: String, _ favorites: [String], _ toggle: @escaping (String) -> Void) -> Content) {
        self.library = library
        self.categories = categories
        self.emptyHint = emptyHint
        self.leading = leading
        self.showsAll = showsAll
        self.fallback = fallback
        self.moreFavorites = moreFavorites
        self.heartLast = heartLast
        self.opensAt = opensAt
        self.scrollsFrom = scrollsFrom
        self.content = content
        _favoritesRaw = AppStorage(wrappedValue: "", library.favoritesKey)
        _shelfRaw = AppStorage(wrappedValue: "", library.shelfKey)
    }

    private var favorites: [String] { LibraryShelf.decode(favoritesRaw) }

    /// What decides where the library opens: the hearted tiles, and the saved stacks counted as one more.
    private var anyFavorites: [String] { moreFavorites ? favorites + ["saved"] : favorites }

    private var current: String {
        shelf ?? opensAt ?? LibraryShelf.opening(last: shelfRaw, favorites: anyFavorites, categories: (leading + categories).map(\.id),
                                       fallback: fallback)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            chips
            if let from = scrollsFrom {
                ScrollViewReader { scroll in
                    ScrollView { tiles.padding(.bottom, 30) }
                        .scrollIndicators(.hidden)
                        .onAppear { if let from { DispatchQueue.main.async { scroll.scrollTo(from, anchor: .center) } } }
                }
            } else {
                tiles
            }
        }
        .onAppear {
            if shelf == nil {
                shelf = opensAt ?? LibraryShelf.opening(last: shelfRaw, favorites: anyFavorites, categories: (leading + categories).map(\.id),
                                       fallback: fallback)
            }
        }
        // tapped, or the library opened right there
        .onChange(of: current, initial: true) { _, id in if library == .gifs { news.tapped(.gifs(id)) } }
    }

    private var tiles: some View {
        VStack(alignment: .leading, spacing: 12) {
            content(current, favorites) { id in
                favoritesRaw = LibraryShelf.encode(LibraryShelf.toggling(id, in: favorites))
            }
            if current == LibraryShelf.favorites, anyFavorites.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "heart").font(.footnote.weight(.bold))
                    Text(loc(emptyHint)).font(.footnote.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(Theme.muted)
                .padding(.top, 2)
            }
        }
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(leading) { c in
                    chip(c.id, name: loc(c.title)) {
                        Text(loc(c.title)).font(.footnote.weight(.bold)).lineLimit(1)
                    }
                }
                if !heartLast { heart }
                if showsAll {
                    chip(LibraryShelf.all, name: loc("All")) {
                        Text(loc("All")).font(.footnote.weight(.bold)).lineLimit(1)
                    }
                }
                ForEach(categories) { c in
                    let new = isNew(c)
                    chip(c.id, name: loc(c.title) + (new ? ", " + loc("NEW").lowercased() : "")) {
                        HStack(spacing: 5) {
                            Text(loc(c.title)).font(.footnote.weight(.bold)).lineLimit(1)
                            if new { NewLabel() }
                        }
                    }
                }
                if heartLast { heart }
            }
            .padding(.vertical, 2)
        }
    }

    private var heart: some View {
        chip(LibraryShelf.favorites, name: loc("Favorites")) {
            Image(systemName: "heart.fill").font(.system(size: 12, weight: .bold)).frame(width: 16)
        }
    }

    /// The category that is open needs no label.
    private func isNew(_ c: LibraryCategory) -> Bool { library == .gifs && c.id != current && news.shows(.gifs(c.id)) }

    private func chip<L: View>(_ id: String, name: String, @ViewBuilder _ label: () -> L) -> some View {
        let on = current == id
        return Button {
            shelf = id
            shelfRaw = id
            UISelectionFeedbackGenerator().selectionChanged()
        } label: {
            label()
                .foregroundStyle(on ? .black : .white.opacity(0.85))
                .padding(.horizontal, 11).frame(height: 26)
                .background(on ? (heartLast ? Theme.accent : Color.white) : Theme.panel2, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
