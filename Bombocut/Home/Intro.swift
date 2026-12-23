import SwiftUI
import StoreKit

// The first minutes after downloading (iOS 1.5.2 46): a hello, then a picture of how paying works, then Apple's window.

/// What opening the app shows. The one place that decides it, and with it when Apple's window comes up: today
/// nobody gets in before the free week runs (`.new` goes to the intro).
enum FirstRun: Equatable {
    case intro
    /// The 7 days are over and the app isn't bought.
    case expired
    case home(exportOnly: Bool)

    /// `freeForAll`: runs from Xcode, where nothing is ever sold. `inApp`: already let in since the app was opened.
    static func page(onboarded: Bool, access: Purchases.Access, freeForAll: Bool, inApp: Bool, exportOnly: Bool) -> FirstRun {
        if inApp { return .home(exportOnly: false) }
        if !onboarded { return .intro }
        if freeForAll { return .home(exportOnly: false) }
        switch access {
        case .owned, .trial: return .home(exportOnly: false)
        case .expired: return exportOnly ? .home(exportOnly: true) : .expired
        // `checking`: a trial or a purchase is remembered from last time, so whoever gets here has neither
        case .new, .checking: return .intro
        }
    }

    /// The pages of the intro, in order. Someone who did the setup but never started the free week (closed Apple's
    /// window, or put the app away) gets the hello and the path; the setup isn't asked twice.
    static func steps(onboarded: Bool) -> [IntroStep] {
        onboarded ? [.welcome, .path] : [.welcome, .mode, .cloud, .languages, .path]
    }
}

enum IntroStep: Equatable {
    case welcome, mode, cloud, languages, path

    /// The page after this one (nil: the intro is over).
    func next(in steps: [IntroStep]) -> IntroStep? {
        guard let i = steps.firstIndex(of: self), i + 1 < steps.count else { return nil }
        return steps[i + 1]
    }
}

// MARK: - Hello

/// "Hi, welcome to BOMBOCUT": the living picture, one sentence, one button. Nothing about money.
struct WelcomeView: View {
    let done: () -> Void
    @State private var language = AppLanguage.current

    var body: some View {
        FittingPage(looks: [0], width: .infinity, side: 0) { _ in
            WelcomeContent(art: AnyView(WelcomeArt()))
        } bar: {
            IntroButton(title: "Let's go", action: done)
        }
        .overlay(alignment: .topTrailing) { languagePick.padding(.trailing, 16).padding(.top, 6) }
        .onAppear { if UserDefaults.standard.string(forKey: AppLanguage.key) == nil { AppLanguage.set(language) } }
    }

    /// Small, in the corner: the app already starts in the phone's language.
    private var languagePick: some View {
        HStack(spacing: 0) {
            ForEach(AppLanguage.options, id: \.code) { o in
                let on = language == o.code
                Button {
                    guard language != o.code else { return }
                    language = o.code
                    AppLanguage.set(o.code)
                } label: {
                    Text(verbatim: o.code.uppercased())
                        .font(.system(size: 13)).fontWeight(.heavy)
                        .foregroundStyle(on ? .black : .white.opacity(0.7))
                        .frame(width: 42, height: 30)
                        .background(on ? Theme.accent : .clear, in: Capsule())
                        .frame(height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: o.name))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.horizontal, 3)
        .background { Capsule().fill(Theme.panel2).frame(height: 36) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(loc("App language")))
    }
}

/// The page without its button (`art` comes from outside, so a test can draw one moment of it).
struct WelcomeContent: View {
    let art: AnyView

    var body: some View {
        VStack(spacing: 0) {
            art
                .frame(minHeight: 250, idealHeight: 250, maxHeight: 760)
                .padding(.top, 52)
            VStack(spacing: 4) {
                Text(loc("Hi, welcome to")).font(.title2).fontWeight(.heavy)
                Text(verbatim: "BOMBOCUT").font(.system(size: 52)).fontWeight(.heavy).foregroundStyle(Theme.accent)
                    .lineLimit(1).minimumScaleFactor(0.5)
                Text(loc("Come on, I'll show you how it works.")).font(.title3).fontWeight(.semibold)
                    .foregroundStyle(.white.opacity(0.75))
            }
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            .padding(.top, 22)
            .padding(.horizontal, 22)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
        }
    }
}

// MARK: - The path

/// What the path says, in one place. The prices come from the App Store in the buyer's currency; without an answer
/// there are words instead of made up numbers.
struct PathTexts: Equatable {
    struct Stop: Equatable, Identifiable {
        let id: Int
        let meme: Meme
        let when: String
        let what: String
        let price: String
        /// The one stop where money changes hands.
        let paid: Bool

        /// How VoiceOver reads the stop.
        var spoken: String { when + ". " + what + ". " + price }
    }

    struct Note: Equatable, Identifiable {
        let icon: String
        let text: String
        var id: String { icon }
    }

    /// Zero and the full price as the App Store writes them, nil before it answers.
    var zero: String?
    var full: String?

    var free: String { zero ?? loc("Free") }

    var stops: [Stop] {
        let once = full.map { String(format: loc("1x %@"), $0) } ?? loc("Once")
        return [
            Stop(id: 0, meme: .cameraGrin, when: loc("Today"), what: loc("Everything unlocked"), price: free, paid: false),
            Stop(id: 1, meme: .nerdCat, when: loc("7 days"), what: loc("You edit and export"), price: free, paid: false),
            Stop(id: 2, meme: .thumbsUpCat, when: loc("After that"), what: loc("Pay once and it's yours forever"), price: once, paid: true),
        ]
    }

    /// What Apple's rule 3.1.1 wants said before the free week starts: how long it is and the price are on the path,
    /// what stops afterwards and what is different during it are here.
    var notes: [Note] {
        [
            Note(icon: "hand.raised.fill", text: loc("Nothing is ever charged by itself.")),
            Note(icon: "square.and.arrow.up.fill", text: loc("Not buying? You can't edit any more, but you can still export your projects.")),
            Note(icon: "rectangle.slash.fill", text: loc("The BOMBOCUT card at the end of a video is turned off in each export.")),
        ]
    }
}

/// Sizes of the path's drawing. The page takes the biggest one that fits.
struct PathLook {
    let headline: CGFloat
    let ring: CGFloat
    let row: CGFloat
    let gap: CGFloat
    var when: Font = .title2
    var what: Font = .subheadline
    var price: Font = .headline
    var note: Font = .subheadline

    static let pad = PathLook(headline: 48, ring: 160, row: 196, gap: 30, when: .largeTitle, what: .title3, price: .title2, note: .title3)
    static let phone = PathLook(headline: 34, ring: 100, row: 120, gap: 14)
    /// iPhone mini and the older narrow ones.
    static let narrow = PathLook(headline: 32, ring: 90, row: 106, gap: 12)
    /// iPhone SE.
    static let small = PathLook(headline: 28, ring: 80, row: 94, gap: 9, note: .footnote)
    /// Biggest first.
    @MainActor static var all: [PathLook] { Device.pad ? [pad, phone, narrow, small] : [phone, narrow, small] }
}

/// The path without its button: today, the 7 days, and after that.
struct PathContent: View, Animatable {
    let texts: PathTexts
    var look: PathLook = .phone
    /// 0: an empty page, 1: the road is all there and so are the stops.
    var drawn: Double = 1
    var moving = true
    /// The headline and the icons grow with the text size from Settings like the rest.
    @ScaledMetric(relativeTo: .largeTitle) private var headlineScale = 1.0
    @ScaledMetric(relativeTo: .subheadline) private var iconWidth = 22.0

    // the page is drawn again on every step, so the stops pop in one after another
    var animatableData: Double {
        get { drawn }
        set { drawn = newValue }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text(loc("No subscription.")).foregroundStyle(.white)
                Text(loc("You pay once, or not at all.")).foregroundStyle(Theme.accent)
            }
            .font(.system(size: look.headline * headlineScale)).fontWeight(.heavy)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: look.gap)
            road
            Spacer(minLength: look.gap)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(texts.notes) { n in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: n.icon).foregroundStyle(Theme.accent).frame(width: iconWidth).accessibilityHidden(true)
                        Text(verbatim: n.text).foregroundStyle(.white.opacity(0.8)).fixedSize(horizontal: false, vertical: true)
                    }
                    .font(look.note).fontWeight(.semibold)
                }
            }
        }
        .padding(.top, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var road: some View {
        VStack(spacing: look.row - look.ring) {
            ForEach(texts.stops) { stop in
                HStack(spacing: 14) {
                    // the road winds: the middle stop sits on the other side
                    if stop.id == 1 { words(stop, .trailing) }
                    circle(stop)
                    if stop.id != 1 { words(stop, .leading) }
                }
                .frame(minHeight: look.ring)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: stop.spoken))
            }
        }
        .backgroundPreferenceValue(StopCenters.self) { centers in
            GeometryReader { g in
                let road = RoadShape(stops: centers.map { g[$0] }).trim(from: 0, to: drawn)
                road.stroke(Theme.panel2, style: StrokeStyle(lineWidth: look.ring * 0.19, lineCap: .round))
                road.stroke(Theme.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [9, 9]))
            }
            .accessibilityHidden(true)
        }
    }

    /// Every stop pops in when the road reaches it.
    private func shown(_ stop: PathTexts.Stop) -> Double {
        let reached = Double(stop.id) / 2 * 0.82
        return min(1, max(0, (drawn - reached) / 0.18))
    }

    private func circle(_ stop: PathTexts.Stop) -> some View {
        ZStack {
            Circle().fill(Theme.bg)
            Circle().fill(stop.paid ? Theme.accent.opacity(0.18) : Theme.panel2)
            Circle().strokeBorder(Theme.accent, lineWidth: 3)
            Group {
                if moving { MemeView(meme: stop.meme) } else { MemeFrame(meme: stop.meme, t: 0.3) }
            }
            .frame(width: look.ring * 0.71, height: look.ring * 0.71)
        }
        .frame(width: look.ring, height: look.ring)
        .anchorPreference(key: StopCenters.self, value: .center) { [$0] }
        .scaleEffect(0.6 + 0.4 * shown(stop))
        .opacity(shown(stop))
    }

    private func words(_ stop: PathTexts.Stop, _ side: HorizontalAlignment) -> some View {
        let edge: Alignment = side == .leading ? .leading : .trailing
        let when = Text(verbatim: stop.when).font(look.when).fontWeight(.heavy).foregroundStyle(.white)
        return VStack(alignment: side, spacing: 5) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 9) { when.lineLimit(1); price(stop) }
                VStack(alignment: side, spacing: 4) { when; price(stop) }
            }
            Text(verbatim: stop.what).font(look.what).fontWeight(.semibold).foregroundStyle(.white.opacity(0.8))
                .multilineTextAlignment(side == .leading ? .leading : .trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: edge)
        .opacity(shown(stop))
    }

    private func price(_ stop: PathTexts.Stop) -> some View {
        Text(verbatim: stop.price)
            .font(look.price).fontWeight(.heavy).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.6)
            .foregroundStyle(stop.paid ? .black : Theme.accent)
            .padding(.horizontal, 12).padding(.vertical, 4)
            .background { if stop.paid { Capsule().fill(Theme.accent) } else { Capsule().strokeBorder(Theme.accent.opacity(0.7), lineWidth: 2) } }
    }
}

/// Where the circles really are (rows get taller with a bigger text size).
private struct StopCenters: PreferenceKey {
    static let defaultValue: [Anchor<CGPoint>] = []
    static func reduce(value: inout [Anchor<CGPoint>], nextValue: () -> [Anchor<CGPoint>]) { value += nextValue() }
}

/// The winding line through the middles of the circles.
struct RoadShape: Shape {
    let stops: [CGPoint]

    func path(in r: CGRect) -> Path {
        var p = Path()
        guard var from = stops.first else { return p }
        p.move(to: from)
        for to in stops.dropFirst() {
            let bend = (to.y - from.y) * 0.95
            p.addCurve(to: to, control1: CGPoint(x: from.x, y: from.y + bend), control2: CGPoint(x: to.x, y: to.y - bend))
            from = to
        }
        return p
    }
}

/// The path, and what its button does: a word about Apple's window, the window, and what came of it.
struct PathView: View {
    @ObservedObject private var purchases = Purchases.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var drawn = 0.0
    /// The App Store is being asked. (Quick second taps do nothing.)
    @State private var working = false
    @State private var notice: AppleNotice?
    /// What Buy now or Restore purchase came back with.
    @State private var answer: String?

    private var texts: PathTexts { PathTexts(zero: purchases.zeroTag, full: purchases.fullTag) }

    var body: some View {
        FittingPage(looks: PathLook.all) { look in
            PathContent(texts: texts, look: look, drawn: reduceMotion ? 1 : drawn)
        } bar: {
            VStack(spacing: 0) {
                IntroButton(title: "Start 7 free days", busy: working && notice == nil, action: start)
                HStack {
                    small("Buy now") { await purchases.buyFull() }
                    Spacer(minLength: 12)
                    small("Restore purchase") { await purchases.restore() }
                }
            }
        }
        .onAppear { withAnimation(.easeInOut(duration: 1.5).delay(0.25)) { drawn = 1 } }
        .task { await fetchPrices() }
        .onChange(of: scenePhase) { _, p in if p == .active { Task { await fetchPrices() } } }
        .sheet(item: $notice) { n in
            AppleNoticeView(notice: n, zero: texts.free, busy: working, go: { n.asksApple ? confirm() : start() }, back: { notice = nil })
        }
        .alert("BOMBOCUT", isPresented: Binding(get: { answer != nil }, set: { if !$0 { answer = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(verbatim: answer ?? "") }
        #if DEBUG || STORESHOTS
        .onAppear {
            if Demo.mode == "applewindow" { notice = .before }
            if Demo.mode == "applewindowclosed" { notice = .closed }
        }
        #endif
    }

    private func small(_ title: String, _ action: @escaping () async -> Void) -> some View {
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
            Text(loc(title)).font(.footnote).fontWeight(.bold).foregroundStyle(.white.opacity(0.7))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(working)
    }

    private func fetchPrices() async {
        guard Demo.mode == nil, !purchases.hasPrices else { return }
        await purchases.load()
        // offline is said when they tap, not the moment the page opens
        purchases.error = nil
    }

    /// The page's button: first a word about the window that is about to come. Never without the price on the path.
    private func start() {
        guard !working else { return }
        working = true
        Task {
            await fetchPrices()
            notice = purchases.hasPrices ? .before : .offline
            working = false
        }
    }

    /// "Got it, start": Apple's window. Once the week runs, `FirstRun` lets them in and this page is gone.
    private func confirm() {
        guard !working else { return }
        working = true
        Task {
            purchases.error = nil
            await purchases.startTrial()
            notice = AppleNotice.after(access: purchases.access, error: purchases.error)
            purchases.error = nil
            working = false
        }
    }
}

extension Purchases {
    /// The App Store has said what the free week and the app cost.
    var hasPrices: Bool { trial != nil && full != nil }

    /// Prices for the path. A round one without the ",00", so it reads at a glance.
    var zeroTag: String? { Demo.mode != nil ? "$0" : trial.map(Self.tag) }
    var fullTag: String? { Demo.mode != nil ? price : full.map(Self.tag) }

    private static func tag(_ p: Product) -> String {
        var whole = Decimal()
        var price = p.price
        NSDecimalRound(&whole, &price, 0, .down)
        guard whole == price else { return p.displayPrice }
        return price.formatted(p.priceFormatStyle.precision(.fractionLength(0)))
    }
}

// MARK: - Around Apple's window

/// The sheet around Apple's purchase window: what is about to come, and what came of it.
enum AppleNotice: Equatable, Identifiable {
    /// Right before Apple's window.
    case before
    /// Closed without confirming.
    case closed
    /// No price, no window: the App Store can't be reached.
    case offline
    /// Anything else the App Store said (waiting for a parent, payments turned off...).
    case problem(String)

    // one sheet that changes its words, not four sheets
    var id: String { "apple" }

    /// Its button opens Apple's window straight away. (Offline goes back through fetching the price.)
    var asksApple: Bool { self != .offline }

    /// What to say after Apple's window. Nil: the free week runs (or the app is owned), nothing to say.
    static func after(access: Purchases.Access, error: String?) -> AppleNotice? {
        switch access {
        case .trial, .owned, .expired: return nil
        case .new, .checking: return error.map { .problem($0) } ?? .closed
        }
    }

    var meme: Meme {
        switch self {
        case .before: return .nerdCat
        case .closed: return .deadpan
        case .offline, .problem: return .suspicious
        }
    }

    var title: String {
        switch self {
        case .before: return loc("Apple has a word now.")
        case .closed: return loc("Nothing happened.")
        case .offline: return loc("The App Store isn't answering.")
        case .problem: return loc("That didn't work.")
        }
    }

    func text(zero: String) -> String {
        switch self {
        case .before: return String(format: loc("Its own window comes up, price: %@. Confirming it only starts your 7 days."), zero)
        case .closed: return loc("Nothing was charged and nothing started. Try it again whenever you like.")
        case .offline: return loc("Starting your 7 days needs the internet. Check your connection and try again.")
        case .problem(let why): return why
        }
    }

    /// The line that matters most, in lime.
    var promise: String? { self == .before ? loc("Nothing is charged now, or after 7 days.") : nil }

    var button: String { self == .before ? "Got it, start" : "Try again" }
    var backButton: String { self == .before ? "Back" : "Not now" }
}

struct AppleNoticeView: View {
    let notice: AppleNotice
    let zero: String
    let busy: Bool
    let go: () -> Void
    let back: () -> Void
    @State private var height: CGFloat = 430

    var body: some View {
        ScrollView {
            AppleNoticeContent(notice: notice, zero: zero, busy: busy, go: go, back: back)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
        .presentationDetents([.height(height)])
        .presentationDragIndicator(.visible)
        .presentationBackground(Theme.panel)
        // Apple's window is up: the sheet under it stays
        .interactiveDismissDisabled(busy)
    }
}

struct AppleNoticeContent: View {
    let notice: AppleNotice
    let zero: String
    var busy = false
    var moving = true
    var go: () -> Void = {}
    var back: () -> Void = {}

    var body: some View {
        VStack(spacing: 14) {
            Group {
                if moving { MemeView(meme: notice.meme) } else { MemeFrame(meme: notice.meme, t: 0.3) }
            }
            .frame(width: 96, height: 96)
            .accessibilityHidden(true)
            Text(verbatim: notice.title).font(.title).fontWeight(.heavy).foregroundStyle(.white)
                .accessibilityAddTraits(.isHeader)
            Text(verbatim: notice.text(zero: zero)).font(.title3).fontWeight(.semibold).foregroundStyle(.white.opacity(0.85))
            if let promise = notice.promise {
                Text(verbatim: promise).font(.title3).fontWeight(.semibold).foregroundStyle(Theme.accent)
            }
            IntroButton(title: notice.button, busy: busy, action: go).padding(.top, 8)
            Button(action: back) {
                Text(loc(notice.backButton)).font(.subheadline).fontWeight(.bold).foregroundStyle(.white.opacity(0.7))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(busy)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 22).padding(.top, 28).padding(.bottom, 6)
        .readableWidth(560)
    }
}

// MARK: - Shared

/// The intro's big lime button.
struct IntroButton: View {
    let title: String
    var busy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(loc(title))
                .font(.headline).fontWeight(.bold)
                .foregroundStyle(.black)
                .multilineTextAlignment(.center)
                .opacity(busy ? 0 : 1)
                .overlay { if busy { ProgressView().tint(.black) } }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(Theme.accent, in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .disabled(busy)
    }
}

/// A page with its button always in view: the first look that fits the height, and if none does (huge text on a
/// small iPhone) the last one, scrolling.
struct FittingPage<Look, Content: View, Bar: View>: View {
    let looks: [Look]
    /// The content's width on a wide iPad (the button keeps 600), and its room at the sides.
    var width: CGFloat = 600
    var side: CGFloat = 22
    @ViewBuilder let content: (Look) -> Content
    @ViewBuilder let bar: () -> Bar

    var body: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .vertical) {
                ForEach(looks.indices, id: \.self) { i in page(looks[i]) }
                ScrollView { looks.last.map(page) }.scrollIndicators(.hidden)
            }
            .frame(maxHeight: .infinity)
            bar()
                .padding(.horizontal, 22)
                .padding(.top, 14).padding(.bottom, 10)
                .readableWidth(600)
        }
        // an iPad held upright: the page stays together in the middle
        .frame(maxHeight: 1100)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.bg.ignoresSafeArea())
    }

    private func page(_ look: Look) -> some View {
        content(look)
            .padding(.horizontal, side)
            .readableWidth(width)
    }
}
