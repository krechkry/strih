import Foundation

/// Captions in another language, made on this Mac with the same engine and the same rules as on the iPhone
/// (`Engine/Translator.swift`): whole sentences are translated and laid over the same lines, so both languages come and
/// go together. Nothing leaves the Mac, only the language is downloaded once.
enum Translating {
    typealias Engine = (_ texts: [String], _ how: @escaping @MainActor (Double) -> Void) async throws -> [String]

    /// Names and words that stay as they are: what the person wrote for listening.
    static var names: String { UserDefaults.standard.string(forKey: "macNames") ?? "" }

    static func captions(_ from: Captions, to target: String, names: String = names, seed: String = "", with engine: Engine, how: @escaping @MainActor (Double) -> Void = { _ in }) async throws -> Captions {
        var c = from
        c.absorbEdits()
        let sentences = CaptionTranslate.sentences(c.words), hints = CaptionTranslate.hints(names)
        guard !sentences.isEmpty else { throw EditError("there is nothing to translate") }
        let safe = sentences.map { CaptionTranslate.protect($0.text, hints: hints) }
        let raw = try await engine(safe.map(\.text), how)
        try Task.checkCancellation()
        guard raw.count == sentences.count else { throw EditError("the translation came back torn") }
        var out: [String] = [], lost: [Int] = []
        for (i, r) in raw.enumerated() {
            if let t = CaptionTranslate.restore(r, safe[i].names) { out.append(t) } else { out.append(r); lost.append(i) }
        }
        // (where a name got lost in it, the sentence is translated once more as it is)
        if !lost.isEmpty {
            let again = try await engine(lost.map { sentences[$0].text }) { _ in }
            for (i, t) in zip(lost, again) { out[i] = t }
        }
        var made = CaptionTranslate.captions(c, sentences: sentences, translated: out, timedBy: true, language: target)
        made.disabled = from.disabled
        // the same lines get the same ids every time
        for k in made.cues.indices { made.cues[k].id = .made(from: from.cues.indices.contains(k) ? from.cues[k].id.uuidString : "", target, seed, String(k)) }
        return made
    }

    /// With the downloaded languages.
    @MainActor static func packs(_ ways: [String]) -> Engine {
        { texts, how in
            var out: [String] = []
            do {
                for a in stride(from: 0, to: texts.count, by: 12) {
                    try Task.checkCancellation()
                    out += try await BergamotEngine.shared.translate(Array(texts[a..<min(a + 12, texts.count)]), via: ways)
                    await how(Double(out.count) / Double(max(1, texts.count)))
                }
            } catch { await BergamotEngine.shared.unload(); throw error }
            await BergamotEngine.shared.unload()
            return out
        }
    }

    /// Two languages on the screen: the translation stands a line above the captions it was made of.
    static func above(_ c: CaptionStyle) -> Double { max(0.08, c.y - max(0.08, c.size * Double(c.lines) * 1.35)) }

    /// The same language, however the two sides write it.
    @MainActor static func isSame(_ a: String, _ b: String) -> Bool { TranslationPacks.code(a) == TranslationPacks.code(b) }
}

extension EditInput {
    /// Captions of the project in another language. The language has to be on this Mac: downloading it is up to the person.
    func translate(_ x: [String: Any], track k: Int, instead: Bool) async throws -> EditCommand {
        guard let to = (x["to"] as? String)?.lowercased(), TranslateLanguage.item(to) != nil else { throw EditError("\"to\" is a language: \(TranslateLanguage.all.map(\.code).joined(separator: ", "))") }
        guard now.captionTracks.indices.contains(k) else { throw EditError(now.captionTracks.isEmpty ? "there are no captions yet, make them first" : "there are caption tracks 1 to \(now.captionTracks.count)") }
        let from = now.captionTracks[k], packs = TranslationPacks.shared
        guard !Translating.isSame(from.language, to) else { throw EditError("these captions are in \(to) already") }
        if packs.catalog == nil { await packs.loadCatalog() }
        guard let ways = packs.directions(from: from.language, to: to) else { throw EditError("I can't translate from \(from.language) to \(to) on this Mac") }
        guard packs.isInstalled(ways) else { throw EditError("the language \(to) isn't on this Mac yet. The person downloads it once in the window: Captions, Translate. Ask them, or translate the lines yourself with caption") }
        var made = try await Translating.captions(from, to: to, seed: UUID().uuidString, with: Translating.packs(ways))
        guard !instead else { return .captionTrack(made, at: k) }
        made.style.y = now.freeHeight(Translating.above(made.style))
        made.templateID = nil
        return .captionTrack(made, at: nil)
    }
}
