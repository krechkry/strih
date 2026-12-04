import XCTest
@testable import Bombocut

/// The Mac asset browser (docs/mac.md block 17): what each category lists, how a style is applied, and your own
/// library of pictures and sounds.
@MainActor
final class AssetCatalogTests: XCTestCase {
    private var folder: URL!

    override func setUp() {
        super.setUp()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("AssetLibraryTests-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    private func file(_ name: String) throws -> URL {
        let dir = folder.deletingLastPathComponent().appendingPathComponent("src-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let u = dir.appendingPathComponent(name)
        try Data([1, 2, 3]).write(to: u)
        return u
    }

    func testEveryCategoryHasANameIconAndHint() {
        XCTAssertEqual(AssetCategory.allCases.count, 8)
        for c in AssetCategory.allCases {
            XCTAssertFalse(c.title.isEmpty)
            XCTAssertFalse(c.short.isEmpty)
            XCTAssertFalse(c.icon.isEmpty)
            XCTAssertFalse(c.hint.isEmpty)
            XCTAssertEqual(AssetCategory(rawValue: c.rawValue), c)
        }
    }

    func testLayerPicturesAndSoundsAreListedOnceInTimelineOrder() {
        var p = Project(name: "t")
        p.overlays = [
            Overlay(kind: .image(file: "logo.png"), start: 5, duration: 2),
            Overlay(kind: .text("Hi"), start: 0, duration: 2),
            Overlay(kind: .image(file: "cat.jpg"), start: 1, duration: 2),
            Overlay(kind: .image(file: "logo.png"), start: 8, duration: 2),
        ]
        XCTAssertEqual(p.layerPictures, ["cat.jpg", "logo.png"])

        p.audio = [
            AudioItem(file: "song.m4a", name: "Song", sourceDuration: 60, start: 4, duration: 5),
            AudioItem(file: "boom.wav", name: "Boom", sourceDuration: 1, start: 0, duration: 1),
            AudioItem(file: "song.m4a", name: "Song again", sourceDuration: 60, start: 9, duration: 5),
        ]
        XCTAssertEqual(p.soundFiles.map(\.file), ["boom.wav", "song.m4a"])
        XCTAssertEqual(p.soundFiles.last?.name, "Song")
        XCTAssertEqual(p.soundFiles.last?.length, 60)
    }

    func testTextPresetKeepsWhereTheTextSits() {
        var current = CaptionStyle()
        current.x = 0.2
        current.y = -0.3
        current.rotation = 0.5
        current.behindSubject = true
        var look = CaptionStyle()
        look.caps = true
        look.size = 0.1
        look.x = 0.9
        look.y = 0.9
        let out = TextPreset.restyled(current, with: look)
        XCTAssertTrue(out.caps)
        XCTAssertEqual(out.size, 0.1)
        XCTAssertEqual(out.x, 0.2)
        XCTAssertEqual(out.y, -0.3)
        XCTAssertEqual(out.rotation, 0.5)
        XCTAssertTrue(out.behindSubject)
    }

    func testCaptionStyleKeepsTextSettingsAndLinksThePreset() {
        var style = CaptionStyle()
        style.punctuation = false
        style.naturalBreaks = false
        style.behindSubject = true
        let caps = Captions(language: "cs", words: [], cues: [], style: style, templateID: nil)
        let punch = CaptionTemplate.builtIns[1]
        let out = caps.applying(punch)
        XCTAssertEqual(out.templateID, punch.id)
        XCTAssertEqual(out.style.caps, punch.style.caps)
        XCTAssertEqual(out.style.size, punch.style.size)
        XCTAssertFalse(out.style.punctuation)
        XCTAssertFalse(out.style.naturalBreaks)
        XCTAssertTrue(out.style.behindSubject)
    }

    func testLibraryTakesPicturesAndSoundsOnly() throws {
        XCTAssertEqual(AssetLibrary.kind(of: URL(fileURLWithPath: "/a/logo.PNG")), .picture)
        XCTAssertEqual(AssetLibrary.kind(of: URL(fileURLWithPath: "/a/beat.mp3")), .sound)
        XCTAssertEqual(AssetLibrary.kind(of: URL(fileURLWithPath: "/a/beat.m4a")), .sound)
        XCTAssertNil(AssetLibrary.kind(of: URL(fileURLWithPath: "/a/clip.mov")))
        XCTAssertNil(AssetLibrary.kind(of: URL(fileURLWithPath: "/a/notes.txt")))

        let lib = AssetLibrary(folder: folder)
        XCTAssertThrowsError(try lib.add(try file("clip.mov")))
        XCTAssertTrue(lib.items(.picture).isEmpty, "an empty or missing folder lists nothing")
    }

    func testLibraryKeepsCopiesWithNamesAndRemoves() throws {
        let lib = AssetLibrary(folder: folder)
        let logo = try file("logo.png")
        let a = try lib.add(logo)
        let b = try lib.add(logo)
        let s = try lib.add(try file("x.wav"), name: "Big / boom")
        XCTAssertEqual(a.name, "logo")
        XCTAssertEqual(b.name, "logo 2", "the same name twice gets a number")
        XCTAssertEqual(s.name, "Big   boom")
        XCTAssertTrue(FileManager.default.fileExists(atPath: logo.path), "the original stays where it was")
        XCTAssertEqual(lib.items(.picture).map(\.name), ["logo", "logo 2"])
        XCTAssertEqual(lib.items(.sound).map(\.name), ["Big   boom"])

        lib.remove(a)
        XCTAssertEqual(lib.items(.picture).map(\.name), ["logo 2"])

        // something outside the library is never touched
        let outside = OwnLibraryItem(url: logo, kind: .picture)
        lib.remove(outside)
        XCTAssertTrue(FileManager.default.fileExists(atPath: logo.path))
    }

    func testCleanNames() {
        XCTAssertEqual(AssetLibrary.clean("  "), "Item")
        XCTAssertEqual(AssetLibrary.clean(".hidden"), "Item")
        XCTAssertEqual(AssetLibrary.clean("a:b"), "a b")
        XCTAssertEqual(AssetLibrary.clean(String(repeating: "x", count: 200)).count, 80)
    }
}
