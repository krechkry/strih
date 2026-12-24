import SwiftUI

/// First launch, the paywall after the trial, or the app (`FirstRun` decides).
struct RootView: View {
    @ObservedObject private var purchases = Purchases.shared
    @AppStorage("onboarded") private var onboarded = false
    @State private var language = AppLanguage.current
    @Environment(\.scenePhase) private var scenePhase
    /// Once the app is open it stays open: the trial is only checked when the app starts,
    /// never when you come back to it (that used to throw you out of your project).
    @State private var inApp = false
    /// The trial is over and they chose "Export my projects": home, read-only (open = export as it is).
    @State private var exportOnly = false

    /// The hello and the path were seen.
    @AppStorage(FirstRun.seenKey) private var introSeen = false

    private var page: FirstRun {
        FirstRun.page(onboarded: onboarded, introSeen: introSeen, access: purchases.access, freeForAll: purchases.isBeta,
                      inApp: inApp, exportOnly: exportOnly)
    }

    /// Home is showing and the App Store has answered (or nothing is sold here): stay in the app from now on.
    private func latch() {
        guard Demo.mode == nil else { inApp = true; return }
        guard page == .home(exportOnly: false), purchases.isBeta || purchases.access != .checking else { return }
        inApp = true
    }

    private func home(exportOnly: Bool) -> some View {
        HomeView(exportOnly: exportOnly).onAppear(perform: latch)
    }

    var body: some View {
        Group {
            if Demo.mode == "memes" {
                MemeGallery()
            } else if let steps = Demo.introSteps(Demo.mode) {
                OnboardingView(steps: steps)
            } else if let ask = Demo.ask(Demo.mode) {
                ask
            } else if Demo.mode == "expired" {
                PaywallView(mode: .expired)
            } else if Demo.mode != nil {
                home(exportOnly: false)
            } else {
                switch page {
                case .intro: OnboardingView()
                case .expired: PaywallView(mode: .expired) { withAnimation(.snappy) { exportOnly = true } }
                case .home(let exportOnly): home(exportOnly: exportOnly)
                }
            }
        }
        .environment(\.locale, Locale(identifier: language))
        .id(language)
        .onReceive(NotificationCenter.default.publisher(for: AppLanguage.changed)) { n in
            if let c = n.object as? String { language = c }
        }
        .onChange(of: scenePhase) { _, p in if p == .active && !inApp { purchases.recheck() } }
        .onChange(of: purchases.access) { latch() }
        .onChange(of: purchases.isBeta) { latch() }
    }
}

extension Demo {
    /// Screens of the intro for the screenshot robot (nil: another mode).
    static func introSteps(_ mode: String?) -> [IntroStep]? {
        switch mode {
        case "welcome": return [.welcome, .path]
        case "paywall": return [.path]
        default: return nil
        }
    }

    /// The questions that come later: over the first project, after the first video, after ten projects.
    @MainActor static func ask(_ mode: String?) -> AnyView? {
        switch mode {
        case "uimode": return AnyView(ModeAskView(done: { _ in }))
        case "firstvideo": return sheet(TrialOfferView(offer: .first) {})
        case "trialclosed": return sheet(TrialOfferView(offer: .first, note: .closed) {})
        case "trialrunning": return sheet(TrialOfferView(offer: .first, note: .running(until: Date().addingTimeInterval(7 * 86400))) {})
        case "goadvanced": return sheet(ModeNudgeView {})
        default: return nil
        }
    }

    @MainActor private static func sheet<V: View>(_ v: V) -> AnyView {
        AnyView(Theme.bg.ignoresSafeArea().sheet(isPresented: .constant(true)) { v })
    }
}

/// The hello and, for those who still have it ahead of them, the path to the free week.
struct OnboardingView: View {
    /// Fixed pages (screenshots). Nil: by what the App Store says, which may come only while the hello shows.
    var steps: [IntroStep]? = nil
    @ObservedObject private var purchases = Purchases.shared
    @State private var step: IntroStep

    init(steps: [IntroStep]? = nil) {
        self.steps = steps
        _step = State(initialValue: steps?.first ?? .welcome)
    }

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            switch step {
            case .welcome:
                WelcomeView { next(after: .welcome) }
                    .transition(.move(edge: .leading).combined(with: .opacity))
            case .path:
                PathView { next(after: .path) }
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
    }

    /// `done`: the page whose button was tapped. A quick second tap on a page that is already leaving does nothing.
    private func next(after done: IntroStep) {
        guard step == done else { return }
        if let to = done.next(in: steps ?? FirstRun.steps(purchases.access)) {
            withAnimation(.snappy) { step = to }
        } else if Demo.mode == nil {
            withAnimation(.snappy) { FirstRun.finish() }
        }
    }
}

/// Buy during the 7 days, or after them to keep using the app. (Starting them: `TrialOfferView`.)
struct PaywallView: View {
    enum Mode { case buy, expired }
    let mode: Mode
    /// After the trial: go to the projects anyway, to export them as they are.
    var exportOnly: (() -> Void)? = nil
    @ObservedObject private var purchases = Purchases.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack {
                    Spacer()
                    if mode == .buy {
                        Button { dismiss() } label: {
                            Image(systemName: "xmark").font(.body.weight(.bold))
                                .frame(width: 36, height: 36)
                                .background(Theme.panel2, in: Circle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(height: 36)

                VStack(alignment: .leading, spacing: 10) {
                    Text(headline).font(.system(size: 32, weight: .heavy)).fixedSize(horizontal: false, vertical: true)
                    Text(subline).font(.headline.weight(.semibold)).foregroundStyle(.white.opacity(0.75))
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(alignment: .leading, spacing: 14) {
                    point("captions.bubble.fill", "Automatic subtitles in 25 languages")
                    point("point.topleft.down.to.point.bottomright.curvepath", "Speed curves, smooth slow motion and motion blur")
                    point("diamond.fill", "Keyframes, transitions, text and overlays")
                    point("person.fill", "Subject masks, stabilization and tracking")
                    point("square.and.arrow.up.fill", "Export from 144p to 4K and 120 fps, at the bitrate you pick")
                    point("wifi.slash", "Everything runs offline, on your iPhone. No cloud, no account, no data collection.")
                    point("creditcard.fill", "No subscription. Pay once, no ads, nothing locked.")
                    point("arrow.triangle.2.circlepath", "All updates included")
                }

                team

                VStack(spacing: 10) {
                    primary(String(format: loc("Buy for %@"), purchases.price)) { await purchases.buyFull() }
                    if mode == .expired, let exportOnly {
                        secondary("Export my projects as they are") { exportOnly() }
                    }
                }
                .disabled(purchases.busy)
                .overlay { if purchases.busy { ProgressView().tint(.white) } }

                Text(disclosure)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)

                HStack {
                    Button("Restore purchase") { Task { await purchases.restore() } }
                    Spacer()
                    #if DEBUG
                    Button("Skip (Xcode build)") { purchases.debugUnlock(); dismiss() }
                    #endif
                }
                .font(.footnote.weight(.bold))
                .foregroundStyle(.white.opacity(0.8))
                .buttonStyle(.plain)
            }
            .padding(22)
            .readableWidth(560)
        }
        .scrollIndicators(.hidden)
        .background(Theme.bg.ignoresSafeArea())
        .onChange(of: purchases.access) { _, a in if mode == .buy && a == .owned { dismiss() } }
        .alert("BOMBOCUT", isPresented: Binding(get: { purchases.error != nil }, set: { if !$0 { purchases.error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(purchases.error ?? "") }
        .task { if purchases.full == nil { await purchases.load() } }
    }

    private var headline: String {
        switch mode {
        case .buy: return loc("Keep BOMBOCUT")
        case .expired: return loc("Your 7 free days are over")
        }
    }

    private var subline: String {
        switch mode {
        case .buy:
            return TrialDays.left(purchases.daysLeft) + "."
        case .expired: return loc("Buy BOMBOCUT once to keep editing. Your projects are safe on your iPhone, and you can still export them as they are.")
        }
    }

    private var disclosure: String {
        String(format: loc("It's not a subscription. You pay %@ once and BOMBOCUT is yours, with all updates. Nothing is ever charged by itself. Not buying? You can always export your projects as they are."), purchases.price)
    }

    private var team: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Made by a filmmaker in Czechia.", systemImage: "heart.fill")
                .font(.subheadline.weight(.heavy))
                .foregroundStyle(Theme.accent)
            Text("BOMBOCUT is made by one filmmaker. Buying it keeps the updates coming, and your feedback actually matters.")
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            if let url = Support.mailURL() {
                Button { openURL(url) } label: {
                    Label("Send feedback", systemImage: "envelope.fill")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14).frame(height: 38)
                        .background(Theme.panel2, in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 16))
    }

    private func point(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.body.weight(.semibold)).foregroundStyle(Theme.accent).frame(width: 24)
            Text(loc(text)).font(.body.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func primary(_ title: String, _ action: @escaping () async -> Void) -> some View {
        Button { Task { await action() } } label: {
            Text(loc(title))
                .font(.headline.weight(.bold))
                .foregroundStyle(.black)
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(Theme.accent, in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }

    private func secondary(_ title: String, _ action: @escaping () async -> Void) -> some View {
        Button { Task { await action() } } label: {
            Text(loc(title))
                .font(.headline.weight(.bold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }
}

/// Home: how much of the free week is left (tap to buy).
struct TrialPill: View {
    @ObservedObject private var purchases = Purchases.shared
    @State private var show = false

    var body: some View {
        if purchases.isBeta || Demo.mode == "beta" {
            BetaCard()
        } else if case .trial = purchases.access, Demo.mode == nil || Demo.mode == "home" {
            Button { show = true } label: {
                TrialPillRow(left: TrialDays.left(purchases.daysLeft), buy: String(format: loc("Buy for %@"), purchases.price))
            }
            .buttonStyle(.plain)
            .sheet(isPresented: $show) { PaywallView(mode: .buy) }
        } else if purchases.access == .expired, Demo.mode == nil {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "hourglass.bottomhalf.filled").foregroundStyle(Theme.accent)
                    Text("Your 7 free days are over").font(.subheadline.weight(.heavy))
                }
                Text("Tap a project to export it as it is. Buy BOMBOCUT once to keep editing.")
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button { Task { await purchases.buyFull() } } label: {
                        Text(String(format: loc("Buy for %@"), purchases.price))
                            .font(.subheadline.weight(.heavy)).foregroundStyle(.black)
                            .padding(.horizontal, 16).frame(height: 38)
                            .background(Theme.accent, in: Capsule())
                    }
                    Button("Restore purchase") { Task { await purchases.restore() } }
                        .font(.footnote.weight(.bold)).foregroundStyle(.white.opacity(0.8))
                }
                .buttonStyle(.plain)
                .disabled(purchases.busy)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
            .alert("BOMBOCUT", isPresented: Binding(get: { purchases.error != nil }, set: { if !$0 { purchases.error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(purchases.error ?? "") }
        }
    }
}

/// The whole price always, the days go on two lines when there isn't room for both ("Buy for 24..." was a lie).
struct TrialPillRow: View {
    let left: String
    let buy: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "hourglass").foregroundStyle(Theme.accent)
            Text(verbatim: left)
                .font(.subheadline.weight(.bold))
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Text(verbatim: buy)
                .font(.subheadline.weight(.heavy))
                .lineLimit(1).minimumScaleFactor(0.6)
                .foregroundStyle(.black)
                .padding(.horizontal, 12).frame(minHeight: 32)
                .background(Theme.accent, in: Capsule())
                .layoutPriority(1)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
    }
}

/// Home during the open beta: it's free, and how to send feedback.
struct BetaCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(verbatim: "BETA")
                    .font(.caption.weight(.heavy))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Theme.accent, in: Capsule())
                Text("Free while in beta").font(.subheadline.weight(.bold))
            }
            Text("Found a bug or want something? Take a screenshot and tap Share Beta Feedback, or open TestFlight and tap Send Beta Feedback. Every message gets read.")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
    }
}
