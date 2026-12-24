import SwiftUI
import Translation
@testable import Bombocut

/// Captions in another language: with the language downloaded once and then without the internet, or with the translator
/// that is a part of the system. The person goes on cutting meanwhile.
@MainActor @Observable
final class TranslateJob {
    enum State: Equatable { case none, downloads, runs(Double), failed(String) }
    private(set) var state = State.none
    var runs: Bool { switch state { case .downloads, .runs: true; default: false } }
    /// Which track it is of, and how it is called in words.
    private(set) var to = ""
    @ObservationIgnored private var task: Task<Void, Never>?
    /// Which run it is: one that was stopped may still finish its last sentences.
    @ObservationIgnored private var run = 0

    static var target: String {
        get { UserDefaults.standard.string(forKey: "macTranslateTo") ?? "en" }
        set { UserDefaults.standard.set(newValue, forKey: "macTranslateTo") }
    }
    /// Both languages on the screen, or the new one instead of the old one.
    static var both: Bool {
        get { UserDefaults.standard.object(forKey: "macTranslateBoth") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "macTranslateBoth") }
    }

    /// The system's translator works only through a view: what it was asked for waits here for the panel.
    var asked: TranslationSession.Configuration?
    @ObservationIgnored private var waits: (from: Captions, at: Int, both: Bool, was: Project, home: UUID)?

    func cancel() {
        run += 1
        task?.cancel()
        (task, waits, asked) = (nil, nil, nil)
        if case .downloads = state { TranslationPacks.shared.cancel() }
        state = .none
    }
    func forget() { if case .failed = state { state = .none } }

    /// `ways`: the downloaded languages it goes through. What is missing of them is downloaded first, the person has
    /// just agreed with it.
    func begin(_ s: Session, to target: String, both: Bool, ways: [String]) {
        guard !runs, let from = s.captions, !from.cues.isEmpty else { return }
        let k = min(s.track, max(0, s.p.captionTracks.count - 1)), was = s.p, packs = TranslationPacks.shared
        s.stage.pause()
        (to, state) = (target, packs.isInstalled(ways) ? .runs(0) : .downloads)
        run += 1
        let mine = run
        task = s.job { [weak s] in
            do {
                if !packs.isInstalled(ways) {
                    packs.download(ways)
                    while packs.progress != nil { try await Task.sleep(for: .milliseconds(150)) }
                    try Task.checkCancellation()
                    guard packs.isInstalled(ways) else { throw EditError(packs.downloadError ?? L("The download didn't finish. Try again.", "Stahování se nedokončilo. Zkus to znovu.")) }
                    state = .runs(0)
                }
                let made = try await Translating.captions(from, to: target, seed: UUID().uuidString, with: Translating.packs(ways)) { [weak self] f in if let self, run == mine { state = .runs(f) } }
                guard run == mine else { return }
                if let s { keep(made, s, k, both, was) }
                state = .none
            } catch is CancellationError {} catch { if run == mine { state = .failed(Self.words(error)) } }
            if run == mine { task = nil }
        }
    }

    /// With the system's translator, see `TranslateHost`.
    func beginApple(_ s: Session, to target: String, both: Bool) {
        guard !runs, let from = s.captions, !from.cues.isEmpty else { return }
        s.stage.pause()
        waits = (from, min(s.track, max(0, s.p.captionTracks.count - 1)), both, s.p, s.timeline)
        run += 1
        (to, state) = (target, .runs(0))
        asked = TranslationSession.Configuration(source: Locale.Language(identifier: from.language), target: Locale.Language(identifier: target))
    }
    fileprivate func apple(_ session: TranslationSession, _ s: Session) async {
        guard let w = waits else { return }
        waits = nil
        let mine = run
        do {
            nonisolated(unsafe) let session = session
            let made = try await Translating.captions(w.from, to: to, seed: UUID().uuidString, with: { texts, _ in
                do { try await session.prepareTranslation() } catch is CancellationError { throw CancellationError() } catch { throw EditError(Self.appleCant) }
                let r = try await session.translations(from: texts.enumerated().map { .init(sourceText: $1, clientIdentifier: String($0)) })
                var out = texts
                for x in r { if let k = x.clientIdentifier.flatMap(Int.init), out.indices.contains(k) { out[k] = x.targetText } }
                return out
            })
            guard run == mine else { return }
            // (it belongs to the timeline it was started on)
            Session.$home.withValue(w.home) { keep(made, s, w.at, w.both, w.was) }
            state = .none
        } catch { if run == mine { state = error is CancellationError ? .none : .failed(Self.words(error)) } }
        if run == mine { asked = nil }
    }
    nonisolated private static var appleCant: String { L("The translator of the system can't do this one. Download the language instead.", "Tohle překladač v systému neumí. Stáhni si jazyk.") }
    private static func words(_ e: Error) -> String {
        if e is EditError { return inWords(e) }
        return L("The translation didn't work out. Try it once more.", "Překlad se nepovedl. Zkus to ještě jednou.")
    }

    private func keep(_ made: Captions, _ s: Session, _ k: Int, _ both: Bool, _ was: Project) {
        let name = L("Translate captions", "Přeložit titulky")
        let ok = s.change(name, still: true) { p in
            var c = made
            // (cut meanwhile: the lines go where their footage is now)
            if was.timingKey != p.timingKey { c = c.remapped(from: was, to: p) }
            guard both else {
                guard let now = p.track(k, of: was) else { throw EditError(L("The captions it was made of are gone.", "Titulky, ze kterých překlad vznikl, už tu nejsou.")) }
                return p.lay(c, at: now)
            }
            c.style.y = p.freeHeight(Translating.above(c.style))
            c.templateID = nil
            p.lay(c, at: nil)
        }
        guard ok, !s.isAway else { return }
        if both { s.track = s.p.captionTracks.count - 1 }
        s.picked = []
        let lang = TranslateLanguage.localName(made.language)
        Desk.shared.say(both ? L("\(lang) has a track of its own, above the original. Both can be edited.", "\(lang) má vlastní stopu nad původní. Upravit jde obojí.") : L("The captions are translated. One step back returns the old ones.", "Titulky jsou přeložené. Krok zpět vrátí ty původní."))
    }
}

/// Lets the system's translator work, whatever panel is open.
struct TranslateHost: ViewModifier {
    let s: Session
    func body(content: Content) -> some View {
        content.translationTask(s.translating.asked) { x in await s.translating.apple(x, s) }
    }
}

/// What it is doing, over the lines.
struct TranslateLine: View {
    let s: Session
    @ObservedObject private var packs = TranslationPacks.shared
    var body: some View {
        switch s.translating.state {
        case .none: EmptyView()
        case .downloads: row(L("Downloading the language, only once", "Stahuju jazyk, jen jednou"), packs.progress)
        case .runs(let f): row(L("Translating…", "Překládám…"), f > 0 ? f : nil)
        case .failed(let why):
            HStack(alignment: .top, spacing: 8) {
                Text(why).font(.small).foregroundStyle(Ink.warn).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button { s.translating.forget() } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }.buttonStyle(Plain(bare: true)).accessibilityLabel(L("Close", "Zavřít"))
            }
        }
    }
    private func row(_ what: String, _ part: Double?) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 4) { Text(what).font(.small).foregroundStyle(Ink.text); Bar(part: part) }
            Button(L("Stop", "Zastavit")) { s.translating.cancel() }.buttonStyle(Plain())
        }
    }
}

/// Into which language, beside the captions or instead of them, and the one download it may need.
struct TranslateCard: View {
    let s: Session, done: () -> Void
    @ObservedObject private var packs = TranslationPacks.shared
    @State private var target = TranslateJob.target
    @State private var both = TranslateJob.both
    @State private var apple: LanguageAvailability.Status?

    private static func sorted(but from: String) -> [TranslateLanguage.Item] {
        let l = Locale(identifier: AppLanguage.current)
        return TranslateLanguage.all.filter { !Translating.isSame($0.code, from) }.sorted { TranslateLanguage.localName($0.code).compare(TranslateLanguage.localName($1.code), locale: l) == .orderedAscending }
    }

    var body: some View {
        let from = s.captions?.language ?? "cs", to = Translating.isSame(target, from) ? (from == "en" ? "cs" : "en") : target
        let ways = packs.directions(from: from, to: to), ready = ways.map(packs.isInstalled) ?? false, can = apple == .installed || apple == .supported
        VStack(alignment: .leading, spacing: 12) {
            Text(L("Translate captions", "Přeložit titulky")).font(.head)
            HStack(spacing: 8) {
                Text(TranslateLanguage.localName(from)).font(.body13).foregroundStyle(Ink.soft).lineLimit(1)
                Image(systemName: "arrow.right").font(.system(size: 10, weight: .bold)).foregroundStyle(Ink.faint)
                Menu {
                    ForEach(Self.sorted(but: from)) { l in Button(TranslateLanguage.localName(l.code)) { target = l.code; TranslateJob.target = l.code } }
                } label: { Pull(text: TranslateLanguage.localName(to)) }.menuStyle(.button).buttonStyle(Plain()).fixedSize().accessibilityLabel(L("Into", "Do jazyka"))
                Spacer(minLength: 0)
            }
            Choice(pick: Binding { both } set: { both = $0; TranslateJob.both = $0 }, all: [(true, L("Both languages", "Oba jazyky")), (false, L("Instead of them", "Místo původních"))], wide: true)
            Text(both ? L("The translation gets a track of its own, a line above these, with its own style.", "Překlad dostane vlastní stopu o řádek výš a vlastní styl.") : L("The same lines, style and times. One step back returns the old ones.", "Stejné řádky, styl i časy. Krok zpět vrátí původní."))
                .font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
            if let ways {
                if !ready {
                    Text(L("This language is downloaded once. Then it translates on your Mac, without the internet.", "Tenhle jazyk se jednou stáhne. Pak překládá tvůj Mac sám, i bez internetu.")).font(.body13).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
                }
                Button(ready ? L("Translate", "Přeložit") : L("Download \(size(ways)) and translate", "Stáhnout \(size(ways)) a přeložit")) { done(); s.translating.begin(s, to: to, both: both, ways: ways) }.buttonStyle(Main(wide: true)).disabled(s.translating.runs)
                if !ready, can { Button(L("Or right now with the translator of the system", "Nebo hned, překladačem v systému")) { byApple(to) }.buttonStyle(.plain).font(.small).foregroundStyle(Ink.soft).underline().disabled(s.translating.runs) }
            } else if can {
                Button(L("Translate", "Přeložit")) { byApple(to) }.buttonStyle(Main(wide: true)).disabled(s.translating.runs)
                Text(L("With the translator of the system. It may ask to download the language.", "Překladačem v systému. Může si říct o stažení jazyka.")).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
            } else if packs.catalog == nil {
                Text(packs.catalogError == nil ? L("Looking at which languages there are…", "Zjišťuju, které jazyky jsou k mání…") : L("I can't reach the list of languages. Check the internet and try again.", "Nedostanu se k seznamu jazyků. Zkontroluj internet a zkus to znovu.")).font(.body13).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
                if packs.catalogError != nil { Button(L("Try again", "Zkusit znovu")) { Task { await packs.loadCatalog() } }.buttonStyle(Plain()) }
            } else {
                Text(L("Between these two languages I can't translate yet.", "Mezi těmihle dvěma jazyky zatím přeložit neumím.")).font(.body13).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16).frame(width: 320)
        .task { await packs.loadCatalog() }
        .task(id: from + to) {
            apple = nil
            apple = await LanguageAvailability().status(from: Locale.Language(identifier: from), to: Locale.Language(identifier: to))
        }
    }
    private func byApple(_ to: String) { done(); s.translating.beginApple(s, to: to, both: both) }
    private func size(_ ways: [String]) -> String { "\(max(1, Int((Double(packs.downloadSize(ways)) / 1_000_000).rounded()))) MB" }
}
