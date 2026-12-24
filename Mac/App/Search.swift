import Foundation

/// How Find looks for words: háčky, čárky and capitals don't matter, a part of a word is enough.
enum Search {
    static func plain(_ t: String) -> String { t.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil) }
    static func asked(_ t: String) -> [String] { plain(t).split(separator: " ").map(String.init) }

    /// How well a thing fits what was asked (see `asked`), 0 is best. nil: some word isn't in it at all.
    /// `words`: other names of the thing, `note`: what is written under it.
    static func rank(title: String, words: String, note: String, _ asked: [String]) -> Double? {
        let name = plain(title), other = plain(words).split(separator: " ")
        func parts(_ t: String) -> [Substring] { t.split { !$0.isLetter && !$0.isNumber } }
        let mine = parts(name), rest = parts(plain(note))
        func one(_ n: Int, _ w: String) -> Double? {
            if n == 0, name == w { return 0 }
            if n == 0, name.hasPrefix(w) { return 0.5 }
            if asked.count == 1, other.contains(where: { $0 == w }) { return 0.8 }
            if mine.contains(where: { $0.hasPrefix(w) }) { return 1 }
            if other.contains(where: { $0.hasPrefix(w) }) { return 2 }
            if w.count > 2, name.contains(w) { return 3 }
            if w.count > 2, rest.contains(where: { $0.hasPrefix(w) }) { return 5 }
            return nil
        }
        var sum = 0.0
        for (n, w) in asked.enumerated() {
            if let x = one(n, w) { sum += x }
            // (another ending: "video" is in "z videa" too)
            else if w.count > 3, "aeiouy".contains(w.last!), let x = one(n, String(w.dropLast())) { sum += x + 2 }
            else { return nil }
        }
        return sum
    }
}
