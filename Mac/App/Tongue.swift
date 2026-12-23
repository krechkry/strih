import Foundation
@testable import Bombocut

/// A text of the window in both languages next to each other, so neither can be forgotten.
func L(_ en: String, _ cs: String) -> String { Tongue.czech ? cs : en }

enum Tongue {
    nonisolated(unsafe) static var czech = AppLanguage.current == "cs"
    static func pick(_ code: String) {
        AppLanguage.set(code)
        czech = code == "cs"
    }
    /// "1 clip", "3 clips": Czech has a form for 2 to 4 of its own.
    static func count(_ n: Int, _ en: (String, String), _ cs: (String, String, String)) -> String {
        czech ? "\(n) \(n == 1 ? cs.0 : (2...4).contains(n) ? cs.1 : cs.2)" : "\(n) \(n == 1 ? en.0 : en.1)"
    }
}
