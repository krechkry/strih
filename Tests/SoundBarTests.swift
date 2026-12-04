import XCTest
@testable import Bombocut

/// The sound tools (Krystof 2026-12-03): "Add sound" and "Sound library" instead of one "Audio" menu.
final class SoundBarTests: XCTestCase {
    func testBothSoundToolsAreSoundTools() {
        XCTAssertEqual(ToolGroup.of("Add sound"), .sound)
        XCTAssertEqual(ToolGroup.of("Sound library"), .sound)
        XCTAssertEqual(ToolGroup.of("Audio"), .sound)
    }

    func testCzechNames() {
        XCTAssertEqual(Self.cs("Add sound"), "Přidat zvuk")
        XCTAssertEqual(Self.cs("Sound library"), "Knihovna zvuků")
    }

    /// A quick menu saved before (with a name that isn't a tool any more) still opens, the rest kept in order.
    func testSavedQuickMenuStillReads() {
        let d = UserDefaults.standard
        let old = d.string(forKey: "quickActions")
        defer { if let old { d.set(old, forKey: "quickActions") } else { d.removeObject(forKey: "quickActions") } }
        d.set("volume,sound,delete", forKey: "quickActions")
        XCTAssertEqual(Defaults.quickActions, [.volume, .delete])
    }

    private static func cs(_ key: String) -> String? {
        let url = Bundle(for: EditorModel.self).url(forResource: "cs", withExtension: "lproj")
        return url.flatMap(Bundle.init(url:))?.localizedString(forKey: key, value: nil, table: nil)
    }
}
