import XCTest
@testable import Bombocut

/// The shared code on its own on the Mac: folders, bundled files, the spell checker.
final class CoreTests: XCTestCase {
    func testFilesNeverGoToTheUsersDocuments() {
        let real = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].path
        for u in [Folders.documents, Folders.support, Folders.caches, Paths.media, Paths.projects] {
            XCTAssertFalse(u.path.hasPrefix(real), u.path)
        }
    }

    func testBundledFilesAreThere() {
        XCTAssertNotNil(Bundle.bombocut.url(forResource: "Anton-400", withExtension: "ttf"))
        XCTAssertNotNil(Bundle.bombocut.url(forResource: "DeepFilterNet3", withExtension: nil))
        XCTAssertNotNil(Bundle.bombocut.url(forResource: "BomboLibrary", withExtension: nil))
        XCTAssertEqual(Bundle.bombocut.path(forResource: "cs", ofType: "lproj") != nil, true)
    }

    @MainActor
    func testCzechSpelling() throws {
        try XCTSkipUnless(UITextChecker.availableLanguages.contains { $0.hasPrefix("cs") }, "no Czech dictionary on this Mac")
        let c = UITextChecker()
        let lang = UITextChecker.availableLanguages.first { $0.hasPrefix("cs") }!
        let r = NSRange(location: 0, length: 6)
        // (macOS lists Czech also before its dictionary is there, then every word is fine)
        try XCTSkipIf(c.rangeOfMisspelledWord(in: "xqzwkj", range: r, startingAt: 0, wrap: false, language: lang).location == NSNotFound, "the Czech dictionary is not on this Mac")
        XCTAssertEqual(c.rangeOfMisspelledWord(in: "najdeš", range: r, startingAt: 0, wrap: false, language: lang).location, NSNotFound)
        XCTAssertEqual(c.rangeOfMisspelledWord(in: "najdqz", range: r, startingAt: 0, wrap: false, language: lang).location, 0)
    }
}
