import CoreGraphics
import Foundation
import Vision

/// For names in the picture: where somebody can first be seen well and speaks, and where a name may be said or written.
/// The app doesn't know faces and never says who it is or that it is the same person as elsewhere. That was measured
/// with Apple's tools and it can't be relied on (docs/mac-native.md).
enum Meeting {
    /// The first good moment to put a name to somebody: a big enough face turned to the camera that stays, and if anybody
    /// speaks in the file, then while they speak.
    static func first(_ f: FootageFile, _ words: [Spoken.Word]) -> (at: Double, speaks: Bool, side: String)? {
        let clear = f.moments.map(\.sharp).max() ?? 0
        func good(_ m: FootageFile.Moment) -> Bool { m.face >= 0.1 && m.front && m.sharp > clear * 0.35 }
        let seen = f.moments.indices.filter { k in
            // (someone who only passes by isn't met)
            good(f.moments[k]) && f.moments[(k + 1)...].prefix(3).contains { $0.face >= 0.08 && $0.at - f.moments[k].at < 3 }
        }.map { f.moments[$0] }
        func said(_ m: FootageFile.Moment) -> Bool { words.contains { $0.from < m.at + 0.6 && $0.to > m.at - 0.2 } }
        let speaking = seen.first(where: said)
        guard let m = speaking ?? seen.first else { return nil }
        let x = m.who?.max { $0.size < $1.size }?.x ?? 0.5
        return (m.at, speaking != nil, x < 0.38 ? "on the left" : x > 0.62 ? "on the right" : "in the middle")
    }

    /// "jmenuju se ...", "my name is ..." and the words after it, to the end of the sentence.
    static func introductions(_ words: [Spoken.Word]) -> [ClosedRange<Int>] {
        let plain = words.map { w in w.text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en")).replacingOccurrences(of: "’", with: "'").trimmingCharacters(in: CharacterSet(charactersIn: " .,?!:;\"„“")) }
        func big(_ k: Int) -> Bool { words.indices.contains(k) && words[k].text.trimmingCharacters(in: .punctuationCharacters).first?.isUppercase == true }
        var out: [ClosedRange<Int>] = []
        for k in words.indices where k > (out.last?.upperBound ?? -1) {
            let hit = phrases.first { p in k + p.words.count < plain.count && Array(plain[k..<(k + p.words.count)]) == p.words && (!p.name || big(k + p.words.count)) }
            guard let hit else { continue }
            var end = k + hit.words.count
            while end + 1 < words.count, end - k < 11, words[end].text.last.map({ !".?!".contains($0) }) ?? true { end += 1 }
            out.append(k...end)
        }
        return out
    }

    /// `name`: only when a word with a capital letter follows ("já jsem Petr", not "já jsem unavený").
    private static let phrases: [(words: [String], name: Bool)] = [
        ("jmenuji se", false), ("jmenuju se", false), ("me jmeno je", false), ("moje jmeno je", false), ("rikaji mi", true), ("rikaj mi", true), ("ja jsem", true), ("ja sem", true),
        ("volam sa", false), ("moje meno je", false), ("ja som", true), ("my name is", false), ("my name's", false), ("i am", true), ("i'm", true), ("call me", true),
        ("ich heisse", false), ("ich heiße", false), ("mein name ist", false), ("je m'appelle", false), ("me llamo", false), ("mi nombre es", false), ("mi chiamo", false),
        ("nazywam sie", false), ("mam na imie", false),
    ].map { ($0.0.components(separatedBy: " "), $0.1) }

    /// What is written in a picture big enough to be read there (a name badge, a sign, a title). Nil when nothing.
    static func reads(_ picture: CGImage) -> String? {
        let ask = VNRecognizeTextRequest()
        ask.recognitionLevel = .accurate
        ask.usesLanguageCorrection = true
        ask.minimumTextHeight = 0.02
        let known = (try? ask.supportedRecognitionLanguages()) ?? []
        ask.recognitionLanguages = ["cs-CZ", "en-US"].filter(known.contains)
        try? VNImageRequestHandler(cgImage: picture).perform([ask])
        let rows = (ask.results ?? []).compactMap { r -> String? in
            // (letters seen in a mirror, like on a shirt in a selfie, are never read for sure)
            guard let t = r.topCandidates(1).first, t.confidence > 0.9, t.string.filter(\.isLetter).count >= 3 else { return nil }
            return t.string.replacingOccurrences(of: "\"", with: "'")
        }
        guard !rows.isEmpty else { return nil }
        return Overview.short(rows.joined(separator: " / "), 90)
    }
}
