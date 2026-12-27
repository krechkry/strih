import CoreText
import XCTest
@testable import Bombocut

/// Adding your own fonts (iOS 1.6 18): one the app has already is found and not added twice, two different fonts can
/// have the same file name, and what can't be used says why. The fonts are made from the bundled ones (TestFont).
@MainActor
final class FontImportTests: XCTestCase {
    private var temp: URL!
    private var before: Set<String> = []
    private let library = FontLibrary.shared

    override func setUp() async throws {
        temp = FileManager.default.temporaryDirectory.appendingPathComponent("FontImportTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        before = stored
    }

    override func tearDown() async throws {
        // whatever a test added goes away again
        for url in FontLibrary.storedFiles() where !before.contains(url.lastPathComponent) {
            FontCatalog.drop(url)
            try? FileManager.default.removeItem(at: url)
        }
        library.reload()
        try? FileManager.default.removeItem(at: temp)
    }

    private var stored: Set<String> { Set(FontLibrary.storedFiles().map(\.lastPathComponent)) }

    /// A made-up font file. `folder` keeps files with the same name apart.
    private func font(_ family: String, _ style: String = "Bold", weight: Int = 700, italic: Bool = false,
                      from source: String = "Barlow-400", file: String? = nil, folder: String = "a") throws -> URL {
        let src = try XCTUnwrap(Bundle.main.url(forResource: source, withExtension: "ttf"))
        let ps = family.replacingOccurrences(of: " ", with: "") + "-" + style
        let data = TestFont.make(from: try Data(contentsOf: src), family: family, style: style, ps: ps, weight: weight, italic: italic)
        return try write(data, file ?? ps + ".ttf", folder: folder)
    }

    private func write(_ data: Data, _ file: String, folder: String = "a") throws -> URL {
        let dir = temp.appendingPathComponent(folder)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(file)
        try data.write(to: url)
        return url
    }

    private func width(_ f: UIFont) -> CGFloat { ("Hamburgefonts" as NSString).size(withAttributes: [.font: f]).width }

    // MARK: Already in the app

    func testACutOfABundledFontIsFoundNotAdded() throws {
        let got = library.add([try font("Figtree", "ExtraBold", weight: 800, from: "Figtree")])
        XCTAssertEqual(got.added, [])
        XCTAssertEqual(got.failed.count, 0)
        let k = try XCTUnwrap(got.only)
        XCTAssertEqual(k.family.id, "Figtree")
        XCTAssertEqual(k.weight, 800)
        XCTAssertFalse(k.italic)
        let r = k.family.resolve(weight: k.weight, italic: k.italic)
        XCTAssertEqual(r.face.ps, "Figtree-Light")
        XCTAssertEqual(r.weight, 800)
        XCTAssertEqual(stored, before, "nothing is copied in")
        XCTAssertEqual(got.note, String(format: loc("%@ is already here."), "Figtree"))
    }

    func testItalicsPlainFilesAndOldNames() throws {
        let italic = try XCTUnwrap(library.add([try font("Figtree", "SemiBoldItalic", weight: 600, italic: true, from: "Figtree-Italic")]).only)
        XCTAssertEqual(italic.family.id, "Figtree")
        XCTAssertEqual(italic.weight, 600)
        XCTAssertTrue(italic.italic)
        // a family of separate files
        let plain = try XCTUnwrap(library.add([try font("Barlow", "Black", weight: 900)]).only)
        XCTAssertEqual(plain.family.id, "Barlow")
        XCTAssertEqual(plain.weight, 900)
        // a name only the table of old names knows
        let old = try XCTUnwrap(library.add([try font("DMSans", "ExtraBold", weight: 800)]).only)
        XCTAssertEqual(old.family.id, "DMSans")
        XCTAssertEqual(old.weight, 800)
        XCTAssertEqual(stored, before)
    }

    func testTheVeryFileThatIsBundled() throws {
        let src = try XCTUnwrap(Bundle.main.url(forResource: "Figtree", withExtension: "ttf"))
        let k = try XCTUnwrap(library.add([src]).only)
        XCTAssertEqual(k.family.id, "Figtree")
        XCTAssertEqual(stored, before)
    }

    func testTheSameFontAgain() throws {
        let url = try font("Zkouska")
        XCTAssertEqual(library.add([url]).added, ["Zkouska-Bold"])
        XCTAssertNotNil(FontCatalog.font("Zkouska-Bold", size: 20))
        let after = stored
        // the same file, and the same font in a file with another name
        for again in [url, try font("Zkouska", file: "jinak.ttf")] {
            let got = library.add([again])
            XCTAssertEqual(got.added, [])
            XCTAssertEqual(got.only?.family.id, "imported.Zkouska")
            XCTAssertEqual(got.only?.weight, 700)
            XCTAssertEqual(stored, after)
        }
        XCTAssertEqual(library.families.filter { $0.title == "Zkouska" }.first?.faces.count, 1)
    }

    // MARK: More files at once

    func testTwoFilesAtOnce() throws {
        let got = library.add([try font("Figtree", "ExtraBold", weight: 800, from: "Figtree"), try font("Zkouska")])
        XCTAssertEqual(got.added, ["Zkouska-Bold"])
        XCTAssertEqual(got.known.map(\.family.id), ["Figtree"])
        XCTAssertNil(got.only, "with more fonts nothing is picked")
        XCTAssertEqual(got.note, String(format: loc("%@ is already here."), "Figtree"))

        let both = library.add([try font("Figtree", "Bold", weight: 700, from: "Figtree"), try font("Barlow", "Black", weight: 900)])
        XCTAssertNil(both.only)
        XCTAssertEqual(both.note, String(format: loc("Already here: %@."), "Figtree, Barlow"))
    }

    func testOneFontAsTwoFiles() throws {
        // .ttf and .otf of a font the app has: one font was tried, so it gets picked
        let a = try font("Figtree", "ExtraBold", weight: 800, from: "Figtree")
        let b = try font("Figtree", "ExtraBold", weight: 800, from: "Figtree", file: "Figtree-ExtraBold.otf")
        XCTAssertEqual(library.add([a, b]).only?.weight, 800)
        // and of a new one: added once, nothing to say
        let got = library.add([try font("Zkouska"), try font("Zkouska", file: "Zkouska-Bold.otf")])
        XCTAssertEqual(got.added, ["Zkouska-Bold"])
        XCTAssertNil(got.note)
    }

    // MARK: File names

    func testTheSameFileNameWithAnotherFontInside() throws {
        let got = library.add([try font("Zkouska", file: "font.ttf"), try font("Druha", file: "font.ttf", folder: "b")])
        XCTAssertEqual(got.added, ["Zkouska-Bold", "Druha-Bold"])
        XCTAssertEqual(stored.subtracting(before), ["font.ttf", "Druha-Bold.ttf"])
        XCTAssertNotNil(FontCatalog.font("Zkouska-Bold", size: 20))
        XCTAssertNotNil(FontCatalog.font("Druha-Bold", size: 20))
    }

    // MARK: What can't be used

    func testBrokenMissingAndOtherFiles() async throws {
        let src = try XCTUnwrap(Bundle.main.url(forResource: "Figtree", withExtension: "ttf"))
        let cut = try write(Data(contentsOf: src).prefix(3000), "cut.ttf")
        let text = try write(Data("not a font".utf8), "text.otf")
        let web = try write(Data("x".utf8), "web.woff2")
        let gone = temp.appendingPathComponent("gone.ttf")
        let got = await library.bring([cut, text, web, gone])
        XCTAssertEqual(got.added, [])
        XCTAssertNil(got.only)
        func files(_ w: FontImport.Why) -> [String] { got.failed.filter { $0.why == w }.map(\.file) }
        XCTAssertEqual(files(.notFont), ["cut.ttf", "text.otf"])
        XCTAssertEqual(files(.wrongKind), ["web.woff2"])
        XCTAssertEqual(files(.unreadable), ["gone.ttf"])
        XCTAssertEqual(got.note?.split(separator: "\n").count, 3)
        XCTAssertEqual(stored, before)
    }

    func testBringAddsAndCleansUp() async throws {
        let got = await library.bring([try font("Zkouska", file: "font.ttf"), try font("Druha", file: "font.ttf", folder: "b")])
        XCTAssertEqual(got.added, ["Zkouska-Bold", "Druha-Bold"])
        let left = try FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path)
        XCTAssertFalse(left.contains { $0.hasPrefix("Fonts-") })
    }

    // MARK: Names iOS keeps for another font

    func testAFontWithTheNameOfOneInIOS() throws {
        // Futura is in iOS: the file is kept, shows up in Imported and is drawn as it is (it is Barlow inside)
        let got = library.add([try font("Futura")])
        XCTAssertEqual(got.added, ["Futura-Bold"])
        let mine = try XCTUnwrap(FontCatalog.font("Futura-Bold", size: 20))
        XCTAssertEqual(width(mine), width(try XCTUnwrap(FontCatalog.font("Barlow-Regular", size: 20))), accuracy: 0.01)
        XCTAssertNotEqual(width(mine), width(try XCTUnwrap(UIFont(name: "Futura-Bold", size: 20))), accuracy: 0.5)
        XCTAssertEqual(FontCatalog.lookup("Futura-Bold", weight: nil)?.family.id, "imported.Futura")
    }

    /// An update of the app can bring a plain font with the main name of an imported variable font. By that name iOS then
    /// gives the plain one, without weights: projects that use the imported one must still look the same.
    func testAnImportedVariableFontWhoseNameIsTakenAtLaunch() throws {
        let src = try XCTUnwrap(Bundle.main.url(forResource: "Figtree", withExtension: "ttf"))
        // Figtree under other names of the same length, its main name already taken by a plain font
        var data = try Data(contentsOf: src)
        for (a, b) in [("Figtree", "Figtrex")] {
            for enc in [String.Encoding.ascii, .utf16BigEndian] {
                let from = try XCTUnwrap(a.data(using: enc)), to = try XCTUnwrap(b.data(using: enc))
                while let r = data.range(of: from) { data.replaceSubrange(r, with: to) }
            }
        }
        data = TestFont.make(from: data, family: "", style: "", ps: "", weight: 0, variable: true)
        XCTAssertEqual(library.add([try font("Figtrex", "Light", weight: 300)]).added, ["Figtrex-Light"])
        let file = FontLibrary.folder.appendingPathComponent("Figtrex.ttf")
        try data.write(to: file)
        XCTAssertTrue(FontCatalog.take(file))
        let has = try XCTUnwrap(UIFont(name: "Figtrex-Light", size: 40))
        XCTAssertNil(FontCatalog.weightRange(has), "the name leads to the variable font: this test no longer tests anything")
        library.reload()

        let widths = try [300.0, 500, 800].map { width(try XCTUnwrap(FontCatalog.font("Figtrex-Light", weight: $0, size: 40))) }
        let real = try [300.0, 500, 800].map { width(try XCTUnwrap(FontCatalog.font("Figtree-Light", weight: $0, size: 40))) }
        for (w, r) in zip(widths, real) { XCTAssertEqual(w, r, accuracy: 0.5) }
        XCTAssertLessThan(widths[0], widths[2])
        XCTAssertEqual(FontCatalog.lookup("Figtrex-ExtraBold", weight: nil)?.weight, 800)
        // without a weight the name belongs to the plain one
        XCTAssertEqual(width(try XCTUnwrap(FontCatalog.font("Figtrex-Light", size: 40))), width(has), accuracy: 0.01)
    }

    // MARK: Projects

    func testAProjectWithTheNameOfACutShowsItsFont() throws {
        // a project from a time when this font was imported, opened where it comes with the app
        let l = try XCTUnwrap(FontCatalog.lookup("Figtree-ExtraBold", weight: nil))
        XCTAssertEqual(l.family.id, "Figtree")
        XCTAssertEqual(l.weight, 800)
        let named = try XCTUnwrap(FontCatalog.font("Figtree-ExtraBold", size: 40))
        let picked = try XCTUnwrap(FontCatalog.font("Figtree-Light", weight: 800, size: 40))
        XCTAssertEqual(width(named), width(picked), accuracy: 0.01)
        XCTAssertNil(FontCatalog.lookup("Futura-Bold", weight: nil), "a font of iOS is not one of ours")
        XCTAssertNil(FontCatalog.lookup("Nothing-Bold", weight: nil))
    }
}
