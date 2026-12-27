import Foundation

/// One thing the Helper knows: a tool, a tip or a switch. Made by `tools/helper-kb.py` from the app's own code
/// and texts (plus a hand-written line per tool, checked in CI), so the Helper can't say anything that isn't true. English and Czech.
struct HelperEntry: Decodable, Identifiable {
    struct Words: Decodable {
        let en: String
        let cs: String
        var current: String { AppLanguage.current == "cs" ? cs : en }
    }

    let id: String
    /// "tool", "tip", "switch" or "effect" (a tile in the Audio FX panel).
    let kind: String
    let title: Words?
    let text: Words
    /// Where it is, in words ("Select a clip, then find it in the tools at the bottom.").
    let `where`: Words?
    /// What the Helper outlines for "Show me" (a tool, or the Export button).
    let anchor: String?
    /// Which bottom bar the tool is in: "none", "clip", "layer"... ("editor": just the editor open).
    let context: String?
    /// The tool that shows the user got to that bar.
    let until: String?
    let pro: Bool
    /// Another name people know it by (a group was a Stack until 1.6): searched like the title, never shown.
    let also: String?

    var icon: String {
        switch kind {
        case "tool": return "wrench.and.screwdriver"
        case "switch": return "switch.2"
        case "effect": return "waveform.path.ecg"
        default: return "lightbulb"
        }
    }

    /// A guide to it: open a project, select the right thing, then the tool (or the panel the switch is in).
    var guide: HelperGuide? {
        guard let anchor else { return nil }
        var steps: [HelperStep] = [.openProject]
        if let c = context, let s = HelperStep.select(c, until: until) { steps.append(s) }
        let label = HelperAnchor.label(anchor) ?? "Export"
        if kind == "switch" {
            steps.append(HelperStep(anchor: anchor, text: "Tap %@. The switch is in there.", icon: "switch.2", arg: label))
        } else if kind == "effect" {
            steps.append(HelperStep(anchor: anchor, text: "Tap %@. The effect is in there.", icon: icon, arg: label))
        } else {
            steps.append(HelperStep(anchor: anchor, text: "Here it is: %@.", icon: "hand.point.up.left", arg: label))
        }
        return HelperGuide(id: "kb." + id, title: title?.en ?? label, icon: icon, steps: steps)
    }
}

enum HelperKnowledge {
    static let entries: [HelperEntry] = {
        struct File: Decodable { let entries: [HelperEntry] }
        guard let url = Bundle.main.url(forResource: "Knowledge", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(File.self, from: data) else { return [] }
        return file.entries
    }()

    /// What the help knows about these words, best first. Nothing when it doesn't know (no guessing).
    /// `loose`: one matching word is enough (what the model gets to read, it picks what really answers).
    static func search(_ query: String, limit: Int = 8, loose: Bool = false) -> [HelperEntry] {
        let q = HelperSearch.words(query)
        guard !q.isEmpty else { return [] }
        let order = ["tool": 0, "effect": 1, "switch": 2, "tip": 3]
        return entries.compactMap { e -> (HelperEntry, Double)? in
            let title = [e.title?.en, e.title?.cs, e.also].compactMap { $0 }.joined(separator: " ")
            let body = [e.text.en, e.text.cs, e.where?.current ?? ""].joined(separator: " ")
            guard let s = HelperSearch.score(q, title: title, body: body, loose: loose) else { return nil }
            return (e, s)
        }
        .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : (order[$0.0.kind] ?? 9) < (order[$1.0.kind] ?? 9) }
        .prefix(limit)
        .map(\.0)
    }
}

/// Plain word search, the same for guides and the knowledge: no accents, no case, small words left out, and
/// Czech endings forgiven ("zpomalit" finds "zpomalení").
enum HelperSearch {
    // built from a list: a word in both languages ("to", "a") is only kept once
    private static let skip = Set<String>([String]([
        // English
        "a", "an", "the", "how", "do", "does", "i", "to", "can", "you", "my", "in", "on", "of", "for", "with", "is",
        "it", "what", "where", "me", "please", "want", "make", "get", "and", "or", "this", "that", "there",
        // almost every question is about the video
        "video", "videos", "videa", "videu", "videem",
        // Czech (without accents)
        "jak", "se", "si", "to", "je", "na", "v", "ve", "do", "a", "i", "chci", "chtel", "chtela", "muzu", "mohu",
        "kde", "co", "mi", "me", "prosim", "bych", "by", "s", "z", "ze", "u", "o", "k", "jde", "udelat", "nejak",
        "tam", "tady", "nebo", "aby", "jsem", "mam", "ma", "nejde",
    ]))

    static func fold(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
    }

    static func tokens(_ s: String) -> [String] {
        fold(s).split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    }

    /// The words that count in a query.
    static func words(_ s: String) -> [String] {
        tokens(s).filter { $0.count > 1 && !skip.contains($0) }
    }

    /// How well a word matches: 3 the same, 2 one starts the other, 1 the same stem (Czech endings), 0 no.
    static func match(_ w: String, _ h: String) -> Double {
        if w == h { return 3 }
        let shorter = min(w.count, h.count)
        if shorter >= 3, h.hasPrefix(w) || (shorter >= 4 && w.hasPrefix(h)) { return 2 }
        if shorter >= 4 {
            let common = zip(w, h).prefix { $0 == $1 }.count
            if common >= max(4, shorter - 2) { return 1 }
        }
        return 0
    }

    /// nil when not even half of the words are there (`loose`: not even one); title words count double.
    static func score(_ query: [String], title: String, body: String, loose: Bool = false) -> Double? {
        let t = Set(tokens(title)), b = Set(tokens(body))
        var total = 0.0, found = 0
        for w in query {
            let inTitle = t.map { match(w, $0) }.max() ?? 0
            let inBody = b.map { match(w, $0) }.max() ?? 0
            let best = max(inTitle * 2, inBody)
            if best > 0 { found += 1; total += best }
        }
        let needed = loose ? 1 : max(1, Int((Double(query.count) / 2).rounded(.up)))
        return found >= needed ? total + Double(found) * 2 : nil
    }
}
