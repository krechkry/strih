import Foundation

/// How Find looks for words: háčky, čárky and capitals don't matter, a part of a word is enough.
enum Search {
    static func plain(_ t: String) -> String { t.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil) }
    static func asked(_ t: String) -> [String] { plain(t).split(separator: " ").map(String.init) }

    /// How well a thing fits what was asked (see `asked`), 0 is best. nil: some word isn't in it at all.
    /// `words`: other names of the thing, `note`: what is written under it.
    /// `loose`: a letter that is wrong, missing or in another place doesn't matter (two in a long word).
    static func rank(title: String, words: String, note: String, _ asked: [String], loose: Bool = false) -> Double? {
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
            if loose, w.count > 3 {
                if mine.contains(where: { near(w, $0) }) { return 6 }
                if other.contains(where: { near(w, $0) }) { return 7 }
            }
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

    /// `w` is the beginning of `t`, written with a mistake or two. An i in place of a y is none.
    static func near(_ w: String, _ t: Substring) -> Bool {
        func even(_ t: some StringProtocol) -> [Character] { t.map { $0 == "y" ? "i" : $0 } }
        let a = even(w), b = even(t.prefix(w.count + 1)), most = a.count > 7 ? 2 : 1
        guard b.count >= a.count - most, a.count > 3 else { return false }
        var two: [Int] = [], one = Array(0...b.count)
        for i in 1...a.count {
            var row = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count {
                row[j] = min(one[j] + 1, row[j - 1] + 1, one[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { row[j] = min(row[j], two[j - 2] + 1) }
            }
            (two, one) = (one, row)
        }
        return one.min()! <= most
    }
}
