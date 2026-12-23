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

        // What Apple's rule 3.1.1 wants said before the free week starts, besides how long it is and the price.
        static var nothingByItself: Note { Note(icon: "hand.raised.fill", text: loc("Nothing is ever charged by itself.")) }
        static var afterwards: Note { Note(icon: "square.and.arrow.up.fill", text: loc("Not buying? You can't edit any more, but you can still export your projects.")) }
        static var endCard: Note { Note(icon: "rectangle.slash.fill", text: loc("The BOMBOCUT card at the end of a video is turned off in each export.")) }
    }

    /// Zero and the full price as the App Store writes them, nil before it answers.
    var zero: String?
    var full: String?

    var free: String { zero ?? loc("Free") }

    var stops: [Stop] {
        let once = full.map { String(format: loc("1x %@"), $0) } ?? loc("Once")
        return [
            Stop(id: 0, meme: .cameraGrin, when: loc("Now"), what: loc("Edit as long as you like"), price: free, paid: false),
            Stop(id: 1, meme: .nerdCat, when: loc("After your first video"), what: loc("7 days with everything"), price: free, paid: false),
            Stop(id: 2, meme: .thumbsUpCat, when: loc("After that"), what: loc("You pay once and never again"), price: once, paid: true),
        ]
    }

    var notes: [Note] { [.nothingByItself, .afterwards] }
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

/// The path without its button: now, the 7 days, and after that.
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
                        Text(verbatim: n.text.numbersKept).foregroundStyle(.white.opacity(0.8)).fixedSize(horizontal: false, vertical: true)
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
        .onAppear { withAnimation(.easeInOut(duration: 1.5).delay(0.25)) { drawn = 1 } }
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
