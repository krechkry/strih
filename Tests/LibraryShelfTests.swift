import XCTest
@testable import Bombocut

/// Categories and favorites in the Effects and Transitions libraries (iOS 1.4 31).
final class LibraryShelfTests: XCTestCase {

    func testEveryEffectHasAKnownCategory() {
        let known = Set(FXKind.categories.map(\.id))
        for k in FXKind.allCases {
            XCTAssertFalse(k.categories.isEmpty, "\(k) has no category")
            for c in k.categories { XCTAssertTrue(known.contains(c), "\(k): unknown category \(c)") }
        }
    }

    func testEffectsLibraryOrder() {
        XCTAssertEqual(Set(FXKind.library), Set(FXKind.allCases))
        XCTAssertEqual(FXKind.library.count, FXKind.allCases.count)
        XCTAssertLessThan(FXKind.library.firstIndex(of: .dadcam)!, 6)
        let retro = LibraryShelf.filter(FXKind.library, shelf: "retro", favorites: [], id: \.favoriteID, categories: \.categories)
        XCTAssertEqual(retro, [.dadcam, .fisheye, .lowQuality, .helios, .vhs])
    }

    func testEveryTransitionHasAKnownCategory() {
        let known = Set(TransitionItem.categories.map(\.id))
        let items = TransitionItem.library
        XCTAssertEqual(items.count, MotionAnim.transitions.count - 1 + CutStyleKind.allCases.count)
        XCTAssertFalse(items.contains(.anim(.none)))
        XCTAssertEqual(Set(items.map(\.id)).count, items.count)
        for t in items {
            XCTAssertFalse(t.categories.isEmpty, "\(t) has no category")
            for c in t.categories { XCTAssertTrue(known.contains(c), "\(t): unknown category \(c)") }
        }
    }

    func testEveryCategoryChipHasSomething() {
        XCTAssertEqual(LibraryShelf.used(FXKind.categories, itemCategories: FXKind.allCases.map(\.categories)).count,
                       FXKind.categories.count)
        XCTAssertEqual(LibraryShelf.used(TransitionItem.categories, itemCategories: TransitionItem.library.map(\.categories)).count,
                       TransitionItem.categories.count)
        let some = [LibraryCategory(id: "a", title: "A"), LibraryCategory(id: "b", title: "B")]
        XCTAssertEqual(LibraryShelf.used(some, itemCategories: [["b"]]).map(\.id), ["b"])
    }

    func testFavoritesSaveAndLoad() {
        var ids: [String] = []
        ids = LibraryShelf.toggling("vhs", in: ids)
        ids = LibraryShelf.toggling("dadcam", in: ids)
        XCTAssertEqual(LibraryShelf.decode(LibraryShelf.encode(ids)), ["vhs", "dadcam"])
        ids = LibraryShelf.toggling("vhs", in: ids)
        XCTAssertEqual(ids, ["dadcam"])
        XCTAssertEqual(LibraryShelf.decode(""), [])

        // kept on the phone, not in the project
        let key = LibraryShelf.Library.effects.favoritesKey
        let d = UserDefaults.standard
        let before = d.string(forKey: key)
        defer { d.set(before, forKey: key) }
        d.set(LibraryShelf.encode(["mosaic", "vhs"]), forKey: key)
        XCTAssertEqual(LibraryShelf.decode(d.string(forKey: key) ?? ""), ["mosaic", "vhs"])
        XCTAssertNotEqual(LibraryShelf.Library.effects.favoritesKey, LibraryShelf.Library.transitions.favoritesKey)
    }

    func testFilter() {
        let all = FXKind.allCases
        XCTAssertEqual(LibraryShelf.filter(all, shelf: LibraryShelf.all, favorites: [], id: \.favoriteID, categories: \.categories), all)
        // favorites keep library order
        let fav = LibraryShelf.filter(all, shelf: LibraryShelf.favorites, favorites: ["dadcam", "vhs"],
                                      id: \.favoriteID, categories: \.categories)
        XCTAssertEqual(fav, [.vhs, .dadcam])
        let retro = LibraryShelf.filter(all, shelf: "retro", favorites: [], id: \.favoriteID, categories: \.categories)
        XCTAssertEqual(Set(retro), [.vhs, .dadcam, .lowQuality, .helios, .fisheye])
        let glow = LibraryShelf.filter(TransitionItem.library, shelf: "light", favorites: [], id: \.id, categories: \.categories)
        XCTAssertTrue(glow.contains(.style(.flash)))
        XCTAssertFalse(glow.contains(.anim(.fade)))
    }

    func testOpeningShelf() {
        let cats = ["retro", "camera"]
        XCTAssertEqual(LibraryShelf.opening(last: "", favorites: [], categories: cats), LibraryShelf.all)
        XCTAssertEqual(LibraryShelf.opening(last: "", favorites: ["vhs"], categories: cats), LibraryShelf.favorites)
        XCTAssertEqual(LibraryShelf.opening(last: "camera", favorites: ["vhs"], categories: cats), "camera")
        XCTAssertEqual(LibraryShelf.opening(last: LibraryShelf.all, favorites: ["vhs"], categories: cats), LibraryShelf.all)
        XCTAssertEqual(LibraryShelf.opening(last: LibraryShelf.favorites, favorites: [], categories: cats), LibraryShelf.all)
        XCTAssertEqual(LibraryShelf.opening(last: "gone", favorites: [], categories: cats), LibraryShelf.all)
    }
}
