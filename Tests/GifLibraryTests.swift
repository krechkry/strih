import XCTest
@testable import Bombocut

/// The GIFs library in categories (iOS 1.5.2 34): Mine, Favorites, Bombo, Basic.
final class GifLibraryTests: XCTestCase {

    func testEveryGifHasAKnownCategory() {
        let known = Set(([GifLibrary.mine] + GifLibrary.categories).map(\.id))
        let items = GifLibrary.items(mine: ["gif-a.gif", "made-b.png"])
        XCTAssertEqual(Set(items.map(\.id)).count, items.count, "favorite ids must be unique")
        for item in items {
            XCTAssertFalse(item.categories.isEmpty, "\(item) has no category")
            for c in item.categories { XCTAssertTrue(known.contains(c), "\(item): unknown category \(c)") }
        }
    }

    func testShelves() {
        let items = GifLibrary.items(mine: ["gif-a.gif"])
        let mine = LibraryShelf.filter(items, shelf: GifLibrary.mine.id, favorites: [], id: \.id, categories: \.categories)
        XCTAssertEqual(mine, [.mine("gif-a.gif")])
        let bombo = LibraryShelf.filter(items, shelf: GifLibrary.bombo, favorites: [], id: \.id, categories: \.categories)
        XCTAssertTrue(bombo.contains(.dance(BomboDance.allCases[0])))
        XCTAssertTrue(bombo.contains(.sticker(.bombo)))
        // favorites from every category, in library order
        let fav = LibraryShelf.filter(items, shelf: LibraryShelf.favorites,
                                      favorites: [GifItem.sticker(.cinema).id, "mine.gif-a.gif", "mine.gone.gif"],
                                      id: \.id, categories: \.categories)
        XCTAssertEqual(fav, [.mine("gif-a.gif"), .sticker(.cinema)])
    }

    func testOpensWithoutAll() {
        let cats = ([GifLibrary.mine] + GifLibrary.categories).map(\.id)
        let f = GifLibrary.fallback
        XCTAssertEqual(LibraryShelf.opening(last: "", favorites: [], categories: cats, fallback: f), GifLibrary.bombo)
        XCTAssertEqual(LibraryShelf.opening(last: LibraryShelf.all, favorites: [], categories: cats, fallback: f), GifLibrary.bombo)
        XCTAssertEqual(LibraryShelf.opening(last: "", favorites: ["sticker.bombo"], categories: cats, fallback: f), LibraryShelf.favorites)
        XCTAssertEqual(LibraryShelf.opening(last: "mine", favorites: [], categories: cats, fallback: f), "mine")
        // the Effects library still has All
        XCTAssertEqual(LibraryShelf.opening(last: LibraryShelf.all, favorites: [], categories: ["retro"]), LibraryShelf.all)
    }
}
