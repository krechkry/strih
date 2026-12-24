import Foundation

/// What can be measured about how something is said: louder or faster than this person usually talks here, a long
/// pause, laughter. What it means is for whoever reads it, the app doesn't guess a mood.
struct Sign: Equatable, Sendable {
    enum Kind: String { case louder, quieter, faster, slower, pause, sound }
    var kind: Kind
    var from: Double, to: Double
    /// dB more or less, how many times faster, seconds of the pause.
    var by = 0.0
    /// The sound ("laughter").
    var name: String?

    var text: String {
        switch kind {
        case .louder: "louder +\(Int(by.rounded())) dB"
        case .quieter: "quieter \(Int(by.rounded())) dB"
        case .faster: "faster \(by.short)x"
        case .slower: "slower \(by.short)x"
        case .pause: "pause \(by.short) s"
        case .sound: name ?? "sound"
        }
    }

    /// `levels`: how loud the file is every 10 ms.
    static func of(_ words: [Spoken.Word], levels: [Float], sounds: [FootageFile.Sound]) -> [Sign] {
        var out = sounds.filter { $0.sure > 0.5 }.map { Sign(kind: .sound, from: $0.from, to: $0.to, name: $0.name) }
        for (a, b) in zip(words, words.dropFirst()) {
            let gap = b.from - a.to
            if gap > 1.4, gap < 8 { out.append(Sign(kind: .pause, from: a.to, to: b.from, by: gap)) }
        }
        let said = phrases(words)
        let loud = said.map { p in middle(words[p].compactMap { level($0, levels) }) }
        let fast = said.map { p in rate(words[p]) }
        // (what is usual here needs more than a few sentences)
        let usual = (loud: middle(loud.compactMap { $0 }), fast: middle(fast.compactMap { $0 }))
        if said.count >= 4 {
            for (k, p) in said.enumerated() {
                let (from, to) = (words[p.lowerBound].from, words[p.upperBound - 1].to)
                if let l = loud[k], let u = usual.loud, p.count >= 2 {
                    if l - u > 4.5 { out.append(Sign(kind: .louder, from: from, to: to, by: l - u)) }
                    if l - u < -7 { out.append(Sign(kind: .quieter, from: from, to: to, by: l - u)) }
                }
                if let r = fast[k], let u = usual.fast, u > 0 {
                    if r / u > 1.3 { out.append(Sign(kind: .faster, from: from, to: to, by: r / u)) }
                    if r / u < 0.7 { out.append(Sign(kind: .slower, from: from, to: to, by: r / u)) }
                }
            }
        }
        return out.sorted { ($0.from, $0.to) < ($1.from, $1.to) }
    }

    /// Words said in one breath: up to the end of a sentence or a pause.
    static func phrases(_ words: [Spoken.Word]) -> [Range<Int>] {
        var out: [Range<Int>] = [], a = 0
        for k in words.indices {
            let ended = words[k].text.last.map { ".?!".contains($0) } ?? false
            let gap = k + 1 < words.count ? words[k + 1].from - words[k].to : .infinity
            if (ended && k - a >= 2) || gap > 0.7 || k - a >= 24 { out.append(a..<(k + 1)); a = k + 1 }
        }
        return out
    }

    private static func middle(_ v: [Double]) -> Double? { v.isEmpty ? nil : v.sorted()[v.count / 2] }

    /// How loud a word is: its louder half.
    private static func level(_ w: Spoken.Word, _ levels: [Float]) -> Double? {
        let a = max(0, Int(w.from * 100)), b = min(levels.count, Int(w.to * 100))
        guard b - a > 4 else { return nil }
        let top = levels[a..<b].sorted(by: >).prefix((b - a) / 2)
        return Double(top.reduce(0, +)) / Double(top.count)
    }

    /// Syllables in a second, without the pauses inside.
    private static func rate(_ words: ArraySlice<Spoken.Word>) -> Double? {
        guard words.count >= 5, let first = words.first, let last = words.last else { return nil }
        let rests = zip(words, words.dropFirst()).reduce(0.0) { $0 + max(0, $1.1.from - $1.0.to - 0.15) }
        let time = last.to - first.from - rests
        guard time > 1 else { return nil }
        return Double(words.reduce(0) { $0 + syllables($1.text) }) / time
    }

    static func syllables(_ w: String) -> Int {
        // (a number is read out: about two for every digit)
        let digits = w.filter(\.isNumber).count
        var n = 0, was = false
        for c in w.lowercased().folding(options: .diacriticInsensitive, locale: nil) {
            let vowel = "aeiouy".contains(c)
            if vowel && !was { n += 1 }
            was = vowel
        }
        return max(1, n + digits * 2)
    }
}
