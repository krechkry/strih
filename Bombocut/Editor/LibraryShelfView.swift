import SwiftUI

/// The top of the Effects and Transitions libraries (iOS 1.4 31): a row of chips (Favorites, All, the categories)
/// and the tiles of the chosen one under it. The same look as the Filters tabs. Favorites and the last chip used are
/// kept on the phone, for every project. `content` gets the chosen shelf, the favorites and a way to heart / unheart
/// one, and lays out the tiles (None first, then `LibraryShelf.filter`).
struct LibraryShelfView<Content: View>: View {
    let library: LibraryShelf.Library
    /// The categories with something in them, in order.
    let categories: [LibraryCategory]
    /// Shown under the tiles while Favorites is empty.
    let emptyHint: String
    @ViewBuilder let content: (_ shelf: String, _ favorites: [String], _ toggle: @escaping (String) -> Void) -> Content

    @AppStorage private var favoritesRaw: String
    @AppStorage private var shelfRaw: String
    /// The chip picked while the library is open (set from `shelfRaw` when it opens).
    @State private var shelf: String?

    init(library: LibraryShelf.Library, categories: [LibraryCategory], emptyHint: String,
         @ViewBuilder content: @escaping (_ shelf: String, _ favorites: [String], _ toggle: @escaping (String) -> Void) -> Content) {
        self.library = library
        self.categories = categories
        self.emptyHint = emptyHint
        self.content = content
        _favoritesRaw = AppStorage(wrappedValue: "", library.favoritesKey)
        _shelfRaw = AppStorage(wrappedValue: "", library.shelfKey)
    }

    private var favorites: [String] { LibraryShelf.decode(favoritesRaw) }

    private var current: String {
        shelf ?? LibraryShelf.opening(last: shelfRaw, favorites: favorites, categories: categories.map(\.id))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            chips
            content(current, favorites) { id in
                favoritesRaw = LibraryShelf.encode(LibraryShelf.toggling(id, in: favorites))
            }
            if current == LibraryShelf.favorites, favorites.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "heart").font(.pFootnote.weight(.bold))
                    Text(loc(emptyHint)).font(.pFootnote.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(Theme.muted)
                .padding(.top, 2)
            }
        }
        .onAppear {
            if shelf == nil {
                shelf = LibraryShelf.opening(last: shelfRaw, favorites: favorites, categories: categories.map(\.id))
            }
        }
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                chip(LibraryShelf.favorites, name: loc("Favorites")) {
                    Image(systemName: "heart.fill").font(.system(size: 12, weight: .bold)).frame(width: 16)
                }
                chip(LibraryShelf.all, name: loc("All")) {
                    Text(loc("All")).font(.pFootnote.weight(.bold)).lineLimit(1)
                }
                ForEach(categories) { c in
                    chip(c.id, name: loc(c.title)) {
                        Text(loc(c.title)).font(.pFootnote.weight(.bold)).lineLimit(1)
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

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
                .background(on ? Color.white : Theme.panel2, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
