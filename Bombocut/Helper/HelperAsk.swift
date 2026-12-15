import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// How the Helper answers a question typed in its own words.
enum HelperBrain: Equatable {
    /// Apple Intelligence is on and speaks the app's language: answers in its own words, from the help only.
    case model
    /// Apple Intelligence is on, but doesn't speak the app's language (Czech): the best match from the help,
    /// as a ready-made answer.
    case prepared
    /// Older iPhones (or Apple Intelligence off): the field only searches (block 02), no chat.
    case search
}

/// One bit of the help the model may read, with the id it uses to point back at it.
struct HelperSnippet: Equatable {
    let id: String
    let text: String
    /// What the Helper can outline for it (a tool, the Export button), if anything.
    let anchor: String?
}

/// What the model gave back, before it is checked. Plain, so the checking can be tested without the model.
struct HelperReply {
    var found: Bool
    var sources: [String]
    var answer: String
    var show: String
    var anchors: [String]
}

/// One question and its answer in the Helper's chat.
struct HelperAnswer: Identifiable {
    let id = UUID()
    let question: String
    var title: String? = nil
    var text = ""
    var guide: HelperGuide? = nil
    /// false: the help doesn't say (the Helper said it doesn't know).
    var known = true
    var thinking = false
}

@MainActor
enum HelperAsk {
    /// How questions get answered on this iPhone, right now (Apple Intelligence can be switched off any time).
    static var brain: HelperBrain {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), HelperModel.ready {
            return HelperModel.speaks(AppLanguage.current) ? .model : .prepared
        }
        #endif
        return .search
    }

    /// The model is loaded ahead, while the user is still typing.
    static func prewarm() {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), brain == .model { HelperModel.prewarm() }
        #endif
    }

    static let dontKnow = "I don't know that. It isn't in my notes about BOMBOCUT. Try other words, or pick a guide below."

    // MARK: What the model may read

    /// The bits of the help that have something to do with the question: guides first, then tools, switches and
    /// tips. Looser than the search (one word is enough), the model then picks what really answers it.
    static func snippets(_ question: String, limit: Int = 7) -> [HelperSnippet] {
        let guides = HelperGuides.search(question, loose: true).prefix(2).map { g in
            HelperSnippet(id: "guide." + g.id,
                          text: loc(g.title) + ". Steps: " + g.steps.map(\.display).joined(separator: " "),
                          anchor: nil)
        }
        let facts = HelperKnowledge.search(question, limit: limit - guides.count, loose: true).map { e in
            var t = e.title.map { $0.current + ": " } ?? ""
            t += e.text.current
            if let w = e.where { t += " " + w.current }
            if e.pro { t += " " + loc("Only in Advanced mode (Settings).") }
            return HelperSnippet(id: e.id, text: t, anchor: e.anchor)
        }
        return Array(guides) + facts
    }

    // MARK: Checking what the model said

    /// Anchors the Helper can point at: the fixed ones and every tool in the help.
    static var knownAnchors: Set<String> {
        var s: Set<String> = [HelperAnchor.homeNew, HelperAnchor.homePhotos, HelperAnchor.homeFiles,
                              HelperAnchor.homeSettings, HelperAnchor.homeProjects, HelperAnchor.editorBack,
                              HelperAnchor.editorExport, HelperAnchor.editorPreview, HelperAnchor.editorPlay,
                              HelperAnchor.editorUndo, HelperAnchor.editorTimeline, HelperAnchor.editorAdd,
                              HelperAnchor.editorTools]
        for e in HelperKnowledge.entries { if let a = e.anchor { s.insert(a) } }
        return s
    }

    /// Turns the model's reply into an answer. Ids that don't exist are dropped; an answer that doesn't come
    /// from any of the snippets it was given is not an answer ("I don't know").
    static func resolve(_ r: HelperReply, question: String, snippets: [HelperSnippet]) -> HelperAnswer {
        let given = Set(snippets.map(\.id))
        let used = r.sources.filter { given.contains($0) }
        let text = clean(r.answer)
        guard r.found, !used.isEmpty, !text.isEmpty else {
            return HelperAnswer(question: question, text: loc(dontKnow), known: false)
        }
        var guide: HelperGuide?
        if given.contains(r.show) { guide = self.guide(for: r.show) }
        if guide == nil {
            let anchors = r.anchors.filter { knownAnchors.contains($0) }
            guide = self.guide(pointingAt: anchors, title: question)
        }
        if guide == nil, used.count == 1 { guide = self.guide(for: used[0]) }
        return HelperAnswer(question: question, text: text, guide: guide)
    }

    /// A guide made from a snippet id ("guide.speed", "tool.Speed").
    static func guide(for id: String) -> HelperGuide? {
        if id.hasPrefix("guide.") { return HelperGuides.all.first { "guide." + $0.id == id } }
        return HelperKnowledge.entries.first { $0.id == id }?.guide
    }

    /// A guide through the controls the model named, in order. Tools get there the same way as "Show me"
    /// (open a project, select the right thing).
    static func guide(pointingAt anchors: [String], title: String) -> HelperGuide? {
        var seen = Set<String>()
        let list = anchors.filter { seen.insert($0).inserted }.prefix(4)
        guard !list.isEmpty else { return nil }
        var steps: [HelperStep] = []
        if list.contains(where: { $0.hasPrefix("tool.") || $0.hasPrefix("editor.") }) { steps.append(.openProject) }
        for a in list {
            if a.hasPrefix("tool."), let g = HelperKnowledge.entries.first(where: { $0.kind == "tool" && $0.anchor == a })?.guide {
                for s in g.steps.dropFirst() where !steps.contains(where: { $0.anchor == s.anchor && $0.text == s.text }) {
                    steps.append(s)
                }
            } else {
                steps.append(HelperStep(anchor: a, text: "Here it is.", icon: "hand.point.up.left"))
            }
        }
        return HelperGuide(id: "ask." + list.joined(separator: "+"), title: title, icon: "sparkles", steps: steps)
    }

    /// No long dashes in the app's texts.
    static func clean(_ s: String) -> String {
        s.replacingOccurrences(of: "\\s*\u{2014}\\s*", with: ", ", options: .regularExpression)
            .replacingOccurrences(of: "\u{2013}", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Without the model

    /// The ready-made answer: the guide or the bit of help that fits best, in the app's words.
    static func prepared(_ question: String) -> HelperAnswer {
        if let g = HelperGuides.search(question).first, !HelperSearch.words(question).isEmpty {
            return HelperAnswer(question: question, title: loc(g.title), text: loc("I'll show you, step by step."), guide: g)
        }
        if let e = HelperKnowledge.search(question, limit: 1).first {
            var text = e.text.current
            if let w = e.where { text += "\n" + w.current }
            return HelperAnswer(question: question, title: e.title?.current, text: text, guide: e.guide)
        }
        return HelperAnswer(question: question, text: loc(dontKnow), known: false)
    }

    // MARK: Asking

    /// The answer to a question. Only Apple Intelligence's own model on the iPhone, nothing leaves it.
    static func answer(_ question: String) async -> HelperAnswer {
        let found = snippets(question)
        // nothing in the help even comes close: no need to ask
        guard !found.isEmpty else { return HelperAnswer(question: question, text: loc(dontKnow), known: false) }
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            do {
                let reply = try await HelperModel.ask(question, snippets: found, language: AppLanguage.current)
                return resolve(reply, question: question, snippets: found)
            } catch let e as LanguageModelSession.GenerationError {
                switch e {
                case .unsupportedLanguageOrLocale:
                    // asked in a language the model doesn't speak: the ready-made answer instead
                    return prepared(question)
                case .guardrailViolation:
                    return HelperAnswer(question: question, text: loc(dontKnow), known: false)
                default:
                    return prepared(question)
                }
            } catch {
                return prepared(question)
            }
        }
        #endif
        return prepared(question)
    }
}

#if canImport(FoundationModels)
/// The answer as the model writes it (structured output): which bits of the help it used, the answer, and
/// what to show. The code checks every id afterwards (`HelperAsk.resolve`).
@available(iOS 26.0, *)
@Generable
struct HelperModelReply {
    @Guide(description: "true only when the notes answer the question")
    var found: Bool
    @Guide(description: "ids of the notes the answer comes from, copied exactly, for example tool.Speed")
    var sources: [String]
    @Guide(description: "the answer in one to three short, friendly sentences, using only what the notes say")
    var answer: String
    @Guide(description: "id of the one note or guide that shows how to do it, copied exactly, or an empty string")
    var show: String
    @Guide(description: "ids from the notes' 'points at' that the user should tap, in order, or none")
    var anchors: [String]
}

/// Apple Intelligence's on-device model (iPhone 15 Pro and newer, switched on, model downloaded).
@available(iOS 26.0, *)
@MainActor
enum HelperModel {
    static var ready: Bool {
        if case .available = SystemLanguageModel.default.availability { return true }
        return false
    }

    /// The model speaks only some languages (no Czech in 2026), checked on the iPhone so new ones turn on
    /// by themselves.
    static func speaks(_ code: String) -> Bool {
        SystemLanguageModel.default.supportedLanguages.contains { $0.languageCode?.identifier == code }
    }

    private static var warm: LanguageModelSession?

    static func prewarm() {
        let s = session()
        s.prewarm()
        warm = s
    }

    private static func session() -> LanguageModelSession {
        LanguageModelSession(instructions: """
        You are the Helper inside BOMBOCUT, a video editing app for iPhone. You answer questions about using \
        the app. Use ONLY the notes in the prompt: never add features, buttons, menus, settings or steps that \
        the notes don't mention, and never guess. If the notes don't answer the question, or it isn't about \
        the app, set found to false and leave the answer empty. Keep it short and plain. Never use long dashes.
        """)
    }

    static func ask(_ question: String, snippets: [HelperSnippet], language: String) async throws -> HelperReply {
        // each question gets a fresh session: the notes change with every question and the context is small
        let s = warm ?? session()
        warm = nil
        let notes = snippets.map { n in
            "- id: \(n.id)" + (n.anchor.map { " (points at: \($0))" } ?? "") + "\n  \(n.text)"
        }.joined(separator: "\n")
        let prompt = """
        Notes about BOMBOCUT:
        \(notes)

        Question: \(question)

        Answer in \(language == "cs" ? "Czech" : "English").
        """
        let r = try await s.respond(to: prompt, generating: HelperModelReply.self).content
        return HelperReply(found: r.found, sources: r.sources, answer: r.answer, show: r.show, anchors: r.anchors)
    }
}
#endif
