import SwiftUI
import StoreKit

// The first minutes after downloading (iOS 1.5.2 46): a hello and a picture of how paying works, nothing to set up and
// nothing to confirm. Apple's window comes only after the first finished video (`TrialGate`).

/// What opening the app shows. The one place that decides it.
enum FirstRun: Equatable {
    case intro
    /// The 7 days are over and the app isn't bought.
    case expired
    case home(exportOnly: Bool)

    /// The hello and the path were seen here.
    static let seenKey = "introSeen"

    /// `freeForAll`: runs from Xcode, where nothing is ever sold. `inApp`: already let in since the app was opened.
    static func page(onboarded: Bool, introSeen: Bool, access: Purchases.Access, freeForAll: Bool, inApp: Bool, exportOnly: Bool) -> FirstRun {
        if inApp { return .home(exportOnly: false) }
        if !onboarded { return .intro }
        if freeForAll { return .home(exportOnly: false) }
        switch access {
        case .owned, .trial: return .home(exportOnly: false)
        case .expired: return exportOnly ? .home(exportOnly: true) : .expired
        // who once stopped at Apple's window (until 1.5.1 there was no way in without it) gets the hello and the path
        // too. `checking`: a trial or a purchase is remembered from last time, so whoever gets here has neither
        case .new, .checking: return introSeen ? .home(exportOnly: false) : .intro
        }
    }

    /// The pages of the intro, in order. The path is only for those who still have it ahead of them.
    static func steps(_ access: Purchases.Access) -> [IntroStep] {
        switch access {
        case .new, .checking: return [.welcome, .path]
        case .trial, .owned, .expired: return [.welcome]
        }
    }

    /// The intro was gone through: next time straight into the app.
    static func finish(_ defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: "onboarded")
        defaults.set(true, forKey: seenKey)
        ModeAsk.afterIntro(defaults)
    }
}

enum IntroStep: Equatable {
    case welcome, path

    /// The page after this one (nil: the intro is over).
    func next(in steps: [IntroStep]) -> IntroStep? {
        guard let i = steps.firstIndex(of: self), i + 1 < steps.count else { return nil }
        return steps[i + 1]
    }
}

// MARK: - Hello

/// "Hi, welcome to BOMBOCUT", then one small timeline and one button (`WelcomeStage` has the drawing and the times).
/// A tap anywhere skips the greeting. Nothing about money.
struct WelcomeView: View {
    let done: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var language = AppLanguage.current
    @State private var start: Date
    /// The greeting is over: the button and the languages are there.
    @State private var arrived: Bool

    /// Picking the other language draws the page anew. The greeting comes only once.
    @MainActor private static var greeted = false

    init(done: @escaping () -> Void) {
        self.done = done
        // VoiceOver reads the greeting right away and doesn't wait for the button
        let there = Self.greeted || UIAccessibility.isVoiceOverRunning
        _arrived = State(initialValue: there)
        _start = State(initialValue: there ? Date().addingTimeInterval(-WelcomeTimes.picture) : Date())
    }

    var body: some View {
        VStack(spacing: 0) {
            SwiftUI.TimelineView(.animation) { time in
                WelcomeStage(t: time.date.timeIntervalSince(start), calm: reduceMotion)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: loc("Hi, welcome to") + " BOMBOCUT"))
            .accessibilityAddTraits(.isHeader)
            IntroButton(title: "Let's go", action: done)
                .padding(.horizontal, 22)
                .padding(.top, 14).padding(.bottom, 10)
                .readableWidth(600)
                .opacity(arrived ? 1 : 0)
                .allowsHitTesting(arrived)
        }
        .frame(maxHeight: 1100)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.bg.ignoresSafeArea())
        .contentShape(Rectangle())
        .onTapGesture(perform: skip)
        .overlay(alignment: .topTrailing) {
            LanguagePick(language: language) { language = $0; AppLanguage.set($0) }
                .padding(.trailing, 12)
                .opacity(arrived ? 1 : 0)
                .allowsHitTesting(arrived)
        }
        .onAppear { if UserDefaults.standard.string(forKey: AppLanguage.key) == nil { AppLanguage.set(language) } }
        .task {
            guard !arrived else { return }
            try? await Task.sleep(for: .seconds(WelcomeTimes.picture))
            if !Task.isCancelled { arrive() }
        }
    }

    private func arrive() {
        Self.greeted = true
        withAnimation(.easeInOut(duration: WelcomeTimes.fade)) { arrived = true }
    }

    private func skip() {
        guard !arrived else { return }
        // it leaves the same way, only sooner
        if Date().timeIntervalSince(start) < WelcomeTimes.leave { start = Date().addingTimeInterval(-WelcomeTimes.leave) }
        arrive()
    }
}

/// EN / CS, quiet in the corner: the app already starts in the phone's language.
struct LanguagePick: View {
    let language: String
    let pick: (String) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(AppLanguage.options, id: \.code) { o in
                let on = language == o.code
                Button { if !on { pick(o.code) } } label: {
                    Text(verbatim: o.code.uppercased())
                        .font(.footnote).fontWeight(.semibold)
                        .foregroundStyle(.white.opacity(on ? 0.9 : 0.4))
                        .frame(minWidth: 40, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: o.name))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(loc("App language")))
    }
}

// MARK: - The path

/// What the path says, in one place. The prices come from the App Store in the buyer's currency; without an answer
/// there are words instead of made up numbers.
struct PathTexts: Equatable {
    struct Stop: Equatable, Identifiable {
        let id: Int
        let when: String
        let what: String
        let price: String

        /// How VoiceOver reads the stop.
        var spoken: String { when + ". " + what + ". " + price }
    }

    /// Zero and the full price as the App Store writes them, nil before it answers.
    var zero: String?
    var full: String?

    var free: String { zero ?? loc("Free") }

    var stops: [Stop] {
        [
            Stop(id: 0, when: loc("Now"), what: loc("Edit as long as you like"), price: free),
            Stop(id: 1, when: loc("After your first video"), what: loc("7 days with everything, free"), price: free),
            Stop(id: 2, when: loc("After that"), what: loc("Pay once and it's yours forever"), price: full ?? loc("Once")),
        ]
    }
}

/// Two drawings of the path, Krystof picks one (2026-12-23). The other one goes away then.
enum PathStyle: CaseIterable {
    /// A thin road winds down the page, from Bombo Jr. to Bombo Deadpan.
    case road
    /// A straight line with three dots, the prices in a column.
    case line

    static let picked = PathStyle.road
}

/// Sizes of the path's drawing. The page takes the biggest one that fits.
struct PathLook {
    let headline: CGFloat
    /// Bombo Deadpan's height, the rest goes by him.
    let mark: CGFloat
    /// Room between two stops.
    let space: CGFloat
    var top: CGFloat = 28
    var when: Font = .title2
    var what: Font = .body
    var price: Font = .subheadline

    static let pad = PathLook(headline: 52, mark: 150, space: 84, top: 60, when: .largeTitle, what: .title2, price: .title3)
    static let phone = PathLook(headline: 34, mark: 104, space: 48)
    /// iPhone mini and the older narrow ones.
    static let narrow = PathLook(headline: 32, mark: 92, space: 34, top: 18)
    /// iPhone SE.
    static let small = PathLook(headline: 28, mark: 78, space: 20, top: 8, when: .title3, what: .subheadline)
    /// Biggest first.
    @MainActor static var all: [PathLook] { Device.pad ? [pad, phone, narrow, small] : [phone, narrow, small] }
}

/// The path without its button: a headline and three stops, nothing else.
struct PathContent: View, Animatable {
    let texts: PathTexts
    var style = PathStyle.picked
    var look: PathLook = .phone
    /// 0: an empty page, 1: the road is all there and so are the stops.
    var drawn: Double = 1
    var moving = true
    /// The headline grows with the text size from Settings like the rest.
    @ScaledMetric(relativeTo: .largeTitle) private var headlineScale = 1.0

    // the page is drawn again on every step, so the stops come in one after another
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
            Spacer(minLength: look.space)
            switch style {
            case .road: road
            case .line: line
            }
            Spacer(minLength: look.space * 0.6)
        }
        .padding(.top, look.top)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: A

    private var road: some View {
        VStack(alignment: .leading, spacing: look.space) {
            ForEach(texts.stops) { stop in
                HStack(spacing: look.mark * 0.24) {
                    mark(stop)
                        .frame(width: look.mark, alignment: stop.id == 1 ? .trailing : .center)
                    VStack(alignment: .leading, spacing: 10) {
                        words(stop)
                        price(stop)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .opacity(shown(stop))
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: stop.spoken))
            }
        }
        .backgroundPreferenceValue(StopCenters.self) { centers in
            GeometryReader { g in
                RoadShape(stops: centers.map { g[$0] }).trim(from: 0, to: drawn)
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
            }
            .accessibilityHidden(true)
        }
    }

    /// Bombo Jr. sets out, a dot on the way, Bombo Deadpan waits at the end.
    private func mark(_ stop: PathTexts.Stop) -> some View {
        // the road ends over Bombo Deadpan's head
        let hold: UnitPoint = stop.id == 2 ? UnitPoint(x: 0.5, y: 0.16) : .center
        return figure(stop.id)
            .anchorPreference(key: StopCenters.self, value: .unitPoint(hold)) { [$0] }
            .scaleEffect(0.6 + 0.4 * shown(stop))
            .opacity(shown(stop))
    }

    @ViewBuilder private func figure(_ stop: Int) -> some View {
        switch stop {
        case 0: BomboJrView(moving: moving).frame(width: look.mark * 0.56, height: look.mark * 0.56)
        case 1: dot(look.mark * 0.17)
        default: deadpan.frame(width: look.mark, height: look.mark)
        }
    }

    @ViewBuilder private var deadpan: some View {
        if moving { MemeView(meme: .deadpan) } else { MemeFrame(meme: .deadpan, t: 0.3) }
    }

    // MARK: B

    private var line: some View {
        VStack(alignment: .leading, spacing: look.space * 1.15) {
            ForEach(texts.stops) { stop in
                HStack(spacing: 18) {
                    Group {
                        if stop.id == 0 { BomboJrView(moving: moving).frame(width: 40, height: 40) } else { dot(16) }
                    }
                    .frame(width: 40)
                    .anchorPreference(key: StopCenters.self, value: .center) { [$0] }
                    .opacity(shown(stop))
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) {
                            words(stop).frame(minWidth: 170, idealWidth: 170, maxWidth: .infinity, alignment: .leading)
                            price(stop)
                        }
                        VStack(alignment: .leading, spacing: 8) { words(stop); price(stop) }
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .opacity(shown(stop))
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: stop.spoken))
            }
        }
        .backgroundPreferenceValue(StopCenters.self) { centers in
            GeometryReader { g in
                RoadShape(stops: centers.map { g[$0] }).trim(from: 0, to: drawn)
                    .stroke(.white.opacity(0.22), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            }
            .accessibilityHidden(true)
        }
    }

    // MARK: both

    /// Every stop comes in when the road reaches it.
    private func shown(_ stop: PathTexts.Stop) -> Double {
        let reached = Double(stop.id) / 2 * 0.82
        return min(1, max(0, (drawn - reached) / 0.18))
    }

    private func dot(_ size: CGFloat) -> some View {
        Circle().fill(Theme.accent).padding(size * 0.18)
            .background { Circle().fill(Theme.bg).padding(-size * 0.2) }
            .frame(width: size, height: size)
    }

    private func words(_ stop: PathTexts.Stop) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: stop.when).font(look.when).fontWeight(.bold).foregroundStyle(.white)
            Text(verbatim: stop.what.numbersKept).font(look.what).foregroundStyle(.white.opacity(0.65))
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// The same for all three.
    private func price(_ stop: PathTexts.Stop) -> some View {
        Text(verbatim: stop.price)
            .font(look.price).fontWeight(.bold).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.6)
            .foregroundStyle(Theme.accent)
            // a tall page with huge text would squeeze it
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12).padding(.vertical, 5)
            .background { Capsule().strokeBorder(Theme.accent.opacity(0.7), lineWidth: 1.5) }
    }
}

/// Where the stops really are (rows get taller with a bigger text size).
private struct StopCenters: PreferenceKey {
    static let defaultValue: [Anchor<CGPoint>] = []
    static func reduce(value: inout [Anchor<CGPoint>], nextValue: () -> [Anchor<CGPoint>]) { value += nextValue() }
}

/// The line through the stops, bending softly when they aren't under each other.
struct RoadShape: Shape {
    let stops: [CGPoint]

    func path(in r: CGRect) -> Path {
        var p = Path()
        guard var from = stops.first else { return p }
        p.move(to: from)
        for to in stops.dropFirst() {
            let bend = (to.y - from.y) * 0.55
            p.addCurve(to: to, control1: CGPoint(x: from.x, y: from.y + bend), control2: CGPoint(x: to.x, y: to.y - bend))
            from = to
        }
        return p
    }
}

/// The path with its button. Nothing starts here and nothing is confirmed: it only says how it will be.
struct PathView: View {
    let done: () -> Void
    @ObservedObject private var purchases = Purchases.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var drawn = 0.0

    var body: some View {
        FittingPage(looks: PathLook.all) { look in
            PathContent(texts: PathTexts(zero: purchases.zeroTag, full: purchases.fullTag), look: look, drawn: reduceMotion ? 1 : drawn)
        } bar: {
            IntroButton(title: "Start editing", action: done)
        }
        .onAppear { withAnimation(.easeInOut(duration: 1.8).delay(0.35)) { drawn = 1 } }
        .task { await purchases.fetchPrices() }
        .onChange(of: scenePhase) { _, p in if p == .active { Task { await purchases.fetchPrices() } } }
    }
}

extension Purchases {
    /// The App Store has said what the free week and the app cost.
    var hasPrices: Bool { trial != nil && full != nil }

    /// The prices, if they aren't here yet. Quietly: offline there are words instead of them.
    func fetchPrices() async {
        guard Demo.mode == nil, !hasPrices else { return }
        await load()
        error = nil
    }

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

// MARK: - Shared

extension String {
    /// A number stays on the line with its word: "7 days", "0 Kč".
    var numbersKept: String { replacingOccurrences(of: "([0-9]) ", with: "$1\u{00A0}", options: .regularExpression) }
}

/// The big lime button of the intro and the sheets that ask something.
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
