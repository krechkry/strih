import SwiftUI

// The free week starts after the first video, not before it (Krystof 2026-12-23, iOS 1.5.2 46): Apple's window with
// its zero is the scary part, so it comes when there is already something to be happy about.

/// When the free week has to be started. The one place that decides it.
/// Editing never asks. The first video goes out without a question, every other one needs the week running.
/// A video goes out in two places: the export page (`ExportSheet`, from the editor and from Home, whole or a part)
/// and the cut-out or matte of a clip (`MaskSheet`).
enum TrialGate {
    static let key = "firstVideoOut"

    static func asks(_ access: Purchases.Access, firstOut: Bool, freeForAll: Bool, practice: Bool = false) -> Bool {
        // `checking`: the App Store hasn't answered yet, nobody is stopped for that
        access == .new && firstOut && !freeForAll && !practice
    }

    /// A finished video is in Photos or was shared (a cancelled or failed export never gets here).
    static func videoIsOut(practice: Bool, _ defaults: UserDefaults = .standard) {
        if !practice { defaults.set(true, forKey: key) }
    }

    /// Before a video is made, and once it is out.
    @MainActor static var asksNow: Bool {
        guard Demo.mode == nil else { return false }
        let p = Purchases.shared
        return asks(p.access, firstOut: UserDefaults.standard.bool(forKey: key), freeForAll: p.isBeta,
                    practice: HelperAnchors.shared.practice)
    }

    @MainActor static func videoIsOut() { videoIsOut(practice: HelperAnchors.shared.practice || Demo.mode != nil) }
}

/// Why the offer comes up.
enum TrialOffer: String, Identifiable {
    /// The first video is done.
    case first
    /// Another one is about to be made.
    case next
    /// Asked for in Settings.
    case settings

    var id: String { rawValue }
}

/// What the offer says right now: the offer itself, then what came of Apple's window.
enum TrialNote: Equatable {
    case offer(TrialOffer)
    /// Apple's window was closed without confirming.
    case closed
    /// No price, no window: the App Store can't be reached.
    case offline
    /// Anything else the App Store said (waiting for a parent, payments turned off...).
    case problem(String)
    case running(until: Date)
    /// The week was used up earlier with this Apple Account.
    case usedUp

    /// After Apple's window. Nil: the app is owned, nothing to say.
    static func after(_ access: Purchases.Access, error: String?) -> TrialNote? {
        switch access {
        case .trial(let ends): return .running(until: ends)
        case .owned: return nil
        case .expired: return .usedUp
        case .new, .checking: return error.map { .problem($0) } ?? .closed
        }
    }

    func page(zero: String, full: String?) -> AskPage {
        switch self {
        case .offer(let why):
            let price = full.map { PathTexts.Note(icon: "creditcard.fill", text: String(format: loc("After 7 days you pay %@ once, or nothing."), $0)) }
            return AskPage(meme: why == .first ? .thumbsUpCat : .nerdCat, title: why.title, accent: why.accent,
                           text: String(format: loc("Apple will show its own window with the price %@. It only confirms that your 7 days start."), zero),
                           promise: loc("Nothing is charged now, or after 7 days."),
                           notes: [price, .afterwards, .endCard].compactMap { $0 },
                           button: "Start 7 free days", second: "Not now")
        case .closed:
            return AskPage(meme: .deadpan, title: loc("Nothing happened."),
                           text: loc("Nothing was charged and nothing started. You can keep editing, only the next video waits for your 7 days to start."),
                           button: "Try again", second: "Not now")
        case .offline:
            return AskPage(meme: .suspicious, title: loc("The App Store isn't answering."),
                           text: loc("Starting your 7 days needs the internet for a moment. You can keep editing, your project is safe."),
                           button: "Try again", second: "Not now")
        case .problem(let why):
            return AskPage(meme: .suspicious, title: loc("That didn't work."), text: why, button: "Try again", second: "Not now")
        case .running(let until):
            let day = until.formatted(Date.FormatStyle(date: .long, time: .omitted, locale: Locale(identifier: AppLanguage.current)))
            return AskPage(meme: .absoluteCinema, title: loc("Your 7 days are running."),
                           text: String(format: loc("Nothing was charged. Everything is yours until %@."), day),
                           button: "Keep editing")
        case .usedUp:
            return AskPage(meme: .suspicious, title: loc("Your 7 free days are over"),
                           text: loc("They were used up with this Apple Account before. You can still export your projects, or buy BOMBOCUT once."),
                           button: "OK")
        }
    }
}

private extension TrialOffer {
    var title: String {
        switch self {
        case .first: return loc("Your first video is done.")
        case .next: return loc("Another video?")
        case .settings: return loc("No subscription.")
        }
    }

    var accent: String {
        switch self {
        case .first: return loc("Now your 7 free days start.")
        case .next: return loc("First start your 7 free days.")
        case .settings: return loc("Try everything for 7 days.")
        }
    }
}

/// The sheet with the offer, Apple's window over it, and what came of it.
struct TrialOfferView: View {
    let offer: TrialOffer
    let close: () -> Void
    @ObservedObject private var purchases = Purchases.shared
    @State private var note: TrialNote
    /// The price is on its way: the sheet can still be closed.
    @State private var fetching = false
    /// Apple's window is up. (Quick second taps do nothing.)
    @State private var working = false

    init(offer: TrialOffer, note: TrialNote? = nil, close: @escaping () -> Void) {
        self.offer = offer
        self.close = close
        _note = State(initialValue: note ?? .offer(offer))
    }

    private var zero: String { PathTexts(zero: purchases.zeroTag, full: nil).free }

    var body: some View {
        AskSheet(page: note.page(zero: zero, full: purchases.fullTag), busy: fetching || working, locked: working, go: go, back: close)
            .task { if note == .offer(offer) { await price() } }
            // started or bought meanwhile (a parent said yes, another device)
            .onChange(of: purchases.access) { _, now in
                guard !working else { return }
                switch now {
                case .trial(let ends): note = .running(until: ends)
                case .owned: close()
                default: break
                }
            }
    }

    private func go() {
        guard !working, !fetching else { return }
        switch note {
        case .running, .usedUp: close()
        case .offline: Task { await price() }
        case .offer, .closed, .problem: Task { await askApple() }
        }
    }

    /// The price first: Apple's window never comes up without it on this page.
    private func price() async {
        guard Demo.mode == nil, !purchases.hasPrices, !working, !fetching else { return }
        fetching = true
        await purchases.fetchPrices()
        note = purchases.hasPrices ? .offer(offer) : .offline
        fetching = false
    }

    private func askApple() async {
        guard purchases.hasPrices else { await price(); return }
        working = true
        purchases.error = nil
        await purchases.startTrial()
        let came = TrialNote.after(purchases.access, error: purchases.error)
        purchases.error = nil
        working = false
        // the video they wanted is waiting: straight to it
        if case .running? = came, offer == .next { close(); return }
        if let came { note = came } else { close() }
    }
}

extension View {
    /// The offer as a sheet. `then` runs when it's gone, with whether videos can go out now.
    func trialOffer(_ offer: Binding<TrialOffer?>, then: @escaping (Bool) -> Void) -> some View {
        sheet(item: offer, onDismiss: { then(!TrialGate.asksNow) }) { o in
            TrialOfferView(offer: o) { offer.wrappedValue = nil }
        }
    }
}

// MARK: - A sheet that asks one thing

struct AskPage: Equatable {
    var meme: Meme
    var title: String
    /// The title's second line, in lime.
    var accent: String?
    var text: String
    /// The line that matters most, in lime.
    var promise: String?
    var notes: [PathTexts.Note] = []
    var button: String
    /// The quiet way out.
    var second: String?
}

/// As tall as what it says; with huge text it scrolls and its buttons stay.
struct AskSheet: View {
    let page: AskPage
    /// Its button waits.
    var busy = false
    /// Apple's window is up: the sheet under it stays.
    var locked = false
    let go: () -> Void
    let back: () -> Void
    @State private var content: CGFloat = 480
    @State private var bar: CGFloat = 130

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                AskContent(page: page)
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { content = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
            AskBar(page: page, busy: busy, locked: locked, go: go, back: back)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { bar = $0 }
        }
        .background(Theme.panel.ignoresSafeArea())
        // Bombo steps aside while something is being asked
        .helperAnchor(HelperAnchor.homeBusy)
        .presentationDetents([.height(content + bar)])
        .presentationDragIndicator(.visible)
        .presentationBackground(Theme.panel)
        .interactiveDismissDisabled(locked)
    }
}

struct AskContent: View {
    let page: AskPage
    var moving = true
    @ScaledMetric(relativeTo: .subheadline) private var iconWidth = 22.0

    var body: some View {
        VStack(spacing: 12) {
            Group {
                if moving { MemeView(meme: page.meme) } else { MemeFrame(meme: page.meme, t: 0.3) }
            }
            .frame(width: 92, height: 92)
            .accessibilityHidden(true)
            VStack(spacing: 0) {
                Text(verbatim: page.title.numbersKept).foregroundStyle(.white)
                if let accent = page.accent { Text(verbatim: accent.numbersKept).foregroundStyle(Theme.accent) }
            }
            .font(.title).fontWeight(.heavy)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Text(verbatim: page.text.numbersKept).font(.title3).fontWeight(.semibold).foregroundStyle(.white.opacity(0.85))
            if let promise = page.promise {
                Text(verbatim: promise.numbersKept).font(.title3).fontWeight(.heavy).foregroundStyle(Theme.accent)
            }
            if !page.notes.isEmpty {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(page.notes) { n in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Image(systemName: n.icon).foregroundStyle(Theme.accent).frame(width: iconWidth).accessibilityHidden(true)
                            Text(verbatim: n.text.numbersKept).foregroundStyle(.white.opacity(0.8)).fixedSize(horizontal: false, vertical: true)
                        }
                        .font(.subheadline).fontWeight(.semibold)
                    }
                }
                .multilineTextAlignment(.leading)
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 16))
                .padding(.top, 2)
            }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 22).padding(.top, 26).padding(.bottom, 6)
        .readableWidth(560)
    }
}

struct AskBar: View {
    let page: AskPage
    var busy = false
    var locked = false
    var go: () -> Void = {}
    var back: () -> Void = {}

    var body: some View {
        VStack(spacing: 0) {
            IntroButton(title: page.button, busy: busy, action: go)
            if let second = page.second {
                Button(action: back) {
                    Text(loc(second)).font(.headline).fontWeight(.bold).foregroundStyle(.white.opacity(0.75))
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(locked)
            }
        }
        .padding(.horizontal, 22).padding(.top, 10).padding(.bottom, page.second == nil ? 16 : 4)
        .readableWidth(560)
    }
}

// MARK: - Settings

/// Settings > Your BOMBOCUT: buying and restoring for whoever looks for them, from the first day (App Review too).
/// After the 7 days Home itself has them.
struct PurchaseSettings: View {
    @ObservedObject private var purchases = Purchases.shared
    @State private var offer: TrialOffer?
    @State private var working = false
    @State private var answer: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if purchases.access == .owned {
                Label(loc("Bought. Thank you!"), systemImage: "checkmark.seal.fill")
                    .font(.subheadline).fontWeight(.bold).foregroundStyle(Theme.accent)
            } else {
                Text(verbatim: state).font(.subheadline).fontWeight(.semibold).foregroundStyle(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    button(String(format: loc("Buy for %@"), purchases.price), lime: true) { await purchases.buyFull() }
                    button(loc("Restore purchase"), lime: false) { await purchases.restore() }
                }
                if purchases.access == .new {
                    Button { offer = .settings } label: {
                        Text(loc("Start 7 free days")).font(.subheadline).fontWeight(.bold).foregroundStyle(.white.opacity(0.75))
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
        .task { await purchases.fetchPrices() }
        .trialOffer($offer) { _ in }
        .alert("BOMBOCUT", isPresented: Binding(get: { answer != nil }, set: { if !$0 { answer = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(verbatim: answer ?? "") }
    }

    private var state: String {
        if case .trial = purchases.access { return TrialDays.left(purchases.daysLeft) + ". " + loc("Nothing is ever charged by itself.") }
        return loc("Edit as long as you like. After your first video you get 7 days with everything for free. Then you pay once, or not at all.")
    }

    private func button(_ title: String, lime: Bool, _ action: @escaping () async -> Void) -> some View {
        Button {
            guard !working else { return }
            working = true
            Task {
                purchases.error = nil
                await action()
                answer = purchases.error
                purchases.error = nil
                working = false
            }
        } label: {
            Text(verbatim: title).font(.subheadline).fontWeight(.heavy)
                .lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(lime ? .black : .white)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(lime ? Theme.accent : Theme.panel2, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .disabled(working)
    }
}

/// "5 free days left", for Home, Settings and the page for buying.
enum TrialDays {
    static func left(_ days: Int) -> String {
        days == 1 ? loc("1 free day left") : String.localizedStringWithFormat(loc("%lld free days left"), days)
    }
}
