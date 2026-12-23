import Foundation

/// What the app itself measures after an edit, so nobody has to believe a model that says "done". It finds mistakes,
/// not boredom.
enum Checks {
    static let fillers: Set<String> = ["ehm", "ehmm", "eee", "ee", "eh", "hmm", "hm", "mmm", "uhm", "uh", "um", "erm"]

    /// `name`: how a clip or caption line is called in the message.
    static func run(_ p: Project, spoken: [Spoken], name: (UUID) -> String) -> [String] {
        var out: [String] = []
        var said: [(text: String, at: String)] = []
        for c in p.clips where !c.isOff {
            if c.duration < 0.15 { out.append("\(name(c.id)) is only \(c.duration.short) s long") }
            // (nobody hears a muted clip)
            guard c.volume > 0.02, !c.still, let s = spoken.first(where: { $0.media == c.mediaFile }) else { continue }
            for (k, w) in s.words.enumerated() {
                for (edge, what) in [(c.inPoint, "starts"), (c.outPoint, "ends")] where edge > w.from + 0.02 && edge < w.to - 0.02 {
                    out.append("\(name(c.id)) \(what) inside the word \"\(w.text)\" (\(s.name) word \(k + 1))")
                }
            }
            let inside = s.words.enumerated().filter { $0.element.from >= c.inPoint - 0.02 && $0.element.to <= c.outPoint + 0.02 }
            for (k, w) in inside where fillers.contains(plain(w.text)) { out.append("filler \"\(w.text)\" (\(s.name) word \(k + 1))") }
            for (a, b) in zip(inside, inside.dropFirst()) where b.element.from - a.element.to > 0.8 {
                out.append("\((b.element.from - a.element.to).short) s without a word after \(s.name) word \(a.offset + 1) \"\(a.element.text)\"")
            }
            said += inside.map { (plain($0.element.text), "\(s.name) word \($0.offset + 1)") }
        }
        var seen: [String: String] = [:], k = 0
        while k + 4 <= said.count {
            let g = said[k..<k + 4].map(\.text).joined(separator: " ")
            if let first = seen[g] {
                out.append("said twice: \"\(g)\" at \(first) and \(said[k].at)")
                k += 4
            } else {
                seen[g] = said[k].at
                k += 1
            }
        }
        for t in p.captionTracks where !t.isOff {
            for q in t.cues where q.disabled != true {
                let speed = Double(q.text.count) / max(q.end - q.start, 0.01)
                if speed > 30, q.end - q.start < 1.5 { out.append("caption \(name(q.id)) goes by too fast to read (\(Int(speed)) letters a second)") }
                if q.end > p.duration + 0.05 { out.append("caption \(name(q.id)) runs past the end") }
            }
        }
        return out
    }

    static func plain(_ s: String) -> String { s.lowercased().trimmingCharacters(in: .punctuationCharacters.union(.whitespaces)) }
}

/// Silence measured from the sound, not from word times (those are the least exact right after a silence). Only this
/// may happen by itself, and only when the person allowed it. Fillers wait until word times pass their accuracy test.
@MainActor
enum ClearCuts {
    private static var known: [String: [ClosedRange<Double>]] = [:]

    /// The parts of a file that can go without hurting a word: quiet for 0.4 s or more, less a margin on both sides.
    static func quiet(_ c: Clip) async -> [ClosedRange<Double>] {
        guard c.reversed == nil, c.stack == nil, !c.still else { return [] }
        if let k = known[c.mediaFile] { return k }
        var whole = Clip(mediaFile: c.mediaFile, sourceDuration: c.sourceDuration)
        whole.speech = c.speech
        guard let levels = await Silence.levels(whole) else { return [] }
        var s = Silence.Settings()
        s.minSilence = 0.4
        let t = Silence.autoThreshold(levels)
        // no clear difference between the quiet and the loud parts: music, a noisy street. Then nothing is clear
        let sorted = levels.sorted()
        guard sorted.count > 10, sorted[sorted.count * 9 / 10] - sorted[sorted.count / 10] > 15 else { known[c.mediaFile] = []; return [] }
        let r = Silence.cuts(Silence.quiet(levels, threshold: t, minSilence: s.minSilence), length: Double(levels.count) / Silence.rate, settings: s)
        known[c.mediaFile] = r
        return r
    }

    /// The edits of a proposal that only take out measured silence.
    static func pick(_ pr: ProjectDoc.Proposal, in p: Project) async -> Set<String> {
        var out: Set<String> = []
        for e in pr.edits where e.state == .waiting && e.problem == nil {
            guard case let .cut(m, a, b) = e.command, let c = p.clips.first(where: { $0.mediaFile == m }) else { continue }
            if await quiet(c).contains(where: { a >= $0.lowerBound - 0.02 && b <= $0.upperBound + 0.02 }) { out.insert(e.id) }
        }
        return out
    }
}
