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

/// The basic GIFs (iOS 1.5.2 34): circles and arrows drawn in code, drawn on, then wiggling.
final class BasicGifTests: XCTestCase {

    func testBasicsAreInTheBasicCategoryAndKeepTheirIds() {
        for b in BasicGif.allCases {
            let s = Sticker.basic(b)
            XCTAssertEqual(Sticker(id: s.id), s)
            XCTAssertEqual(s.shelf, GifLibrary.basics)
            XCTAssertTrue(Sticker.all.contains(s))
        }
        XCTAssertNil(Sticker(id: "basic.nope"))
    }

    /// iOS 1.5.2 38: 25 basics (16 new: rays, frame, underlines, marks...), the panel order starts with what goes
    /// around something. Each wiggles its own way, and the first nine kept their wiggle (old projects look the same).
    func testMoreBasicsKeepTheOldWiggle() {
        XCTAssertEqual(BasicGif.allCases.count, 25)
        XCTAssertEqual(Array(BasicGif.allCases.prefix(7)), [.circle, .oval, .scribble, .thinCircle, .box, .rays, .squareRays])
        XCTAssertEqual(Set(BasicGif.allCases.map(\.seed)).count, BasicGif.allCases.count)
        let old: [BasicGif] = [.circle, .oval, .scribble, .thinCircle, .arrow, .thinArrow, .curvedArrow, .handArrow, .blockArrow]
        XCTAssertEqual(old.map(\.seed), Array(0..<9))
        XCTAssertEqual(Set(BasicGif.allCases.map(\.name)).count, BasicGif.allCases.count)
    }

    /// Nothing at the very start (it draws itself on), whole later, the same picture for the same moment
    /// (preview and export match), and the line moves a little between boil frames.
    func testDrawsOnThenWiggles() throws {
        for b in BasicGif.allCases {
            let s = Sticker.basic(b)
            XCTAssertEqual(try ink(s, t: 0), 0, "\(b) at 0")
            let whole = try ink(s, t: BasicGif.still)
            XCTAssertGreaterThan(whole, 200, "\(b) whole")
            XCTAssertLessThan(try ink(s, t: b.drawOn * 0.3), whole, "\(b) part way")
            let a = try XCTUnwrap(StickerRenderer.cgImage(s, color: .lime, t: 1.3, side: 128)?.dataProvider?.data as Data?)
            let again = try XCTUnwrap(StickerRenderer.cgImage(s, color: .lime, t: 1.3, side: 128)?.dataProvider?.data as Data?)
            XCTAssertEqual(a, again, "\(b) same moment")
            let later = try XCTUnwrap(StickerRenderer.cgImage(s, color: .lime, t: 1.3 + 0.125, side: 128)?.dataProvider?.data as Data?)
            XCTAssertNotEqual(a, later, "\(b) wiggles")
        }
    }

    /// Pixels with something drawn.
    private func ink(_ s: Sticker, t: Double) throws -> Int {
        let img = try XCTUnwrap(StickerRenderer.cgImage(s, color: .lime, t: t, side: 128))
        let data = try XCTUnwrap(img.dataProvider?.data as Data?)
        let bpr = img.bytesPerRow
        var n = 0
        for y in 0..<img.height { for x in 0..<img.width where data[y * bpr + x * 4 + 3] > 0 { n += 1 } }
        return n
    }
}
