import XCTest
@testable import Bombocut

/// The search in Fonts (iOS 1.6 18): by name in every font at once, forgiving about how it is written, and it knows
/// the cuts (figtree extrabold).
@MainActor
final class FontSearchTests: XCTestCase {
    private func hits(_ q: String) -> [FontSearch.Hit] { FontSearch.find(q, in: FontCatalog.bundled + [mine]) }
    private func names(_ q: String) -> [String] { hits(q).map(\.title) }

    private let mine = FontFamily(id: "imported.Žluťoučký Kůň", title: "Žluťoučký Kůň", looks: [], defaultWeight: 400,
                                  faces: [FontFace(ps: "ZlutouckyKun-Regular", weight: 400, italic: false)], imported: true)

    private func cut(_ q: String, _ family: String, file: StaticString = #filePath, line: UInt = #line) -> FontSearch.Cut? {
        guard case .family(let f, let c)? = hits(q).first(where: { $0.id == family }) else {
            XCTFail("\(q): \(family) not found, only \(names(q))", file: file, line: line)
            return nil
        }
        XCTAssertEqual(f.id, family, file: file, line: line)
        return c
    }

    func testCaseSpacesAndAccentsDontMatter() {
        for q in ["dmsans", "DM Sans", "dm-sans", "  Dm  sANS "] { XCTAssertEqual(names(q).first, "DM Sans", q) }
        for q in ["zlutoucky", "ŽLUŤ", "kun"] { XCTAssertEqual(names(q), ["Žluťoučký Kůň"], q) }
    }

    func testEveryKindOfFontIsFound() {
        XCTAssertTrue(hits("avenir").contains { $0.id == FontPicking.key(.avenir) })
        XCTAssertTrue(names("figtr").contains("Figtree"))
        // the tile says Bricolage, the font is called Bricolage Grotesque
        XCTAssertEqual(names("bricolage grotesque"), ["Bricolage"])
        // every family is found by its own name, first or among those that start the same
        for f in FontCatalog.bundled { XCTAssertTrue(hits(f.title).contains { $0.id == f.id }, f.title) }
        for b in FontPicking.builtIn { XCTAssertTrue(hits(b.title).contains { $0.id == FontPicking.key(b.font) }, b.title) }
    }

    func testNamesThatStartWithItComeFirst() {
        let got = names("in")
        let starts = got.map { FontSearch.plain($0).hasPrefix("in") }
        XCTAssertEqual(starts.first, true)
        XCTAssertEqual(starts, starts.sorted { $0 && !$1 }, "\(got)")
        XCTAssertGreaterThan(got.count, 2)
    }

    func testCutsByName() {
        for q in ["figtree extrabold", "Figtree ExtraBold", "Figtree-ExtraBold", "figtree extra bold", "figtree ultrabold"] {
            XCTAssertEqual(cut(q, "Figtree"), .init(weight: 800), q)
        }
        XCTAssertEqual(cut("figtree semibold italic", "Figtree"), .init(weight: 600, italic: true))
        XCTAssertEqual(cut("figtree italic", "Figtree"), .init(weight: nil, italic: true))
        XCTAssertEqual(cut("lato black", "Lato"), .init(weight: 900))
        // the family is enough, then the cut stays open
        XCTAssertNil(cut("figtree", "Figtree"))
        // a start of the family's name works with a cut too
        XCTAssertEqual(cut("figt bold", "Figtree"), .init(weight: 700))
        // a font with the cut in its name is that font
        XCTAssertEqual(names("archivo black"), ["Archivo Black"])
    }

    func testNothingBlinksWhileACutIsBeingWritten() {
        let whole = "figtree extrabold italic"
        for n in 1...whole.count {
            let q = String(whole.prefix(n))
            XCTAssertTrue(hits(q).contains { $0.id == "Figtree" }, q)
        }
        XCTAssertEqual(cut("figtree extrab", "Figtree")?.weight, 800)
        XCTAssertNil(cut("figtree extra", "Figtree")?.weight, "Extra Light or Extra Bold")
    }

    func testNothingFound() {
        XCTAssertEqual(names("qqqq"), [])
        XCTAssertEqual(names("figtree qqq"), [])
        XCTAssertEqual(names("  "), [])
        XCTAssertEqual(names("-"), [])
    }

    /// Where the window with the fonts ends up after a pull (iPad; the iPhone's sheet has its own rules).
    func testPullingTheWindow() {
        XCTAssertEqual(MenuPull.end(tall: false, moved: -80, flung: -80), .tall)
        XCTAssertEqual(MenuPull.end(tall: false, moved: -20, flung: -300), .tall)
        XCTAssertEqual(MenuPull.end(tall: false, moved: 10, flung: 20), .small)
        XCTAssertEqual(MenuPull.end(tall: false, moved: 90, flung: 90), .close)
        // from the large one always the small one first, however far
        XCTAssertEqual(MenuPull.end(tall: true, moved: 700, flung: 2000), .small)
        XCTAssertEqual(MenuPull.end(tall: true, moved: 20, flung: 30), .tall)
    }

    func testACutPicksItsWeight() throws {
        guard case .family(let f, let c?)? = hits("figtree extrabold").first else { return XCTFail() }
        let r = f.resolve(weight: try XCTUnwrap(c.weight), italic: c.italic)
        XCTAssertEqual(r.face.ps, "Figtree-Light")
        XCTAssertEqual(r.weight, 800)
    }
}
