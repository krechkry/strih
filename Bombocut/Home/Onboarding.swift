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

    private var page: FirstRun {
        FirstRun.page(onboarded: onboarded, access: purchases.access, freeForAll: purchases.isBeta, inApp: inApp, exportOnly: exportOnly)
    }
    @AppStorage("icloudAsked") private var cloudAsked = false

    private var cloudAsk: Binding<Bool> {
        Binding(get: { onboarded && !cloudAsked && Demo.mode == nil }, set: { if !$0 { cloudAsked = true } })
    }

    /// Home is showing and the App Store has answered (or this is a beta): stay in the app from now on.
    private func latch() {
        guard onboarded || Demo.mode != nil else { return }
        switch purchases.access {
        case .owned, .trial: inApp = true
        default: if purchases.isBeta || Demo.mode != nil { inApp = true }
        }
    }

    private func home(exportOnly: Bool) -> some View {
        HomeView(exportOnly: exportOnly).onAppear(perform: latch)
            // the iCloud page, once, for people who were already using the app before it came
            .fullScreenCover(isPresented: cloudAsk) { CloudSetupView { cloudAsked = true } }
    }

    var body: some View {
        Group {
            if Demo.mode == "memes" {
                MemeGallery()
            } else if let steps = Demo.introSteps(Demo.mode) {
                OnboardingView(steps: steps)
            } else if Demo.mode == "expired" {
                PaywallView(mode: .expired)
            } else if Demo.mode != nil {
                home(exportOnly: false)
            } else {
                switch page {
                case .intro: OnboardingView(steps: FirstRun.steps(onboarded: onboarded))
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
        case "welcome": return FirstRun.steps(onboarded: false)
        case "uimode", "uimodepro": return [.mode]
        case "paywall", "applewindow", "applewindowclosed": return [.path]
        default: return nil
        }
    }
}

/// The hello, the setup and the path to the free week, one page after another.
struct OnboardingView: View {
    /// As they were when it opened: `onboarded` flips on the way and must not change them.
    @State private var steps: [IntroStep]
    @State private var step: IntroStep
    @AppStorage("onboarded") private var onboarded = false

    init(steps: [IntroStep]) {
        _steps = State(initialValue: steps)
        _step = State(initialValue: steps.first ?? .path)
    }

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            switch step {
            case .welcome:
                WelcomeView { next(after: .welcome) }
                    .transition(.move(edge: .leading).combined(with: .opacity))
            case .mode:
                ModePickerView { next(after: .mode) }
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            case .cloud:
                CloudSetupView { next(after: .cloud) }
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            case .languages:
                LanguageSetupView(firstLaunch: true) { next(after: .languages) }
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            case .path:
                PathView().transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
    }

    /// `done`: the page whose button was tapped. A quick second tap on a page that is already leaving does nothing.
    private func next(after done: IntroStep) {
        guard step == done else { return }
        let to = done.next(in: steps)
        // everything there was to set up is set up: next time only the hello and the path
        if Demo.mode == nil, to == nil || to == .path { onboarded = true }
        guard let to else { return }
        withAnimation(.snappy) { step = to }
    }
}

/// Buy during the 7 days, or after them to keep using the app. (Starting them: `PathView`.)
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
            let d = purchases.daysLeft
            return d == 1 ? loc("1 day of your trial left.") : String.localizedStringWithFormat(loc("%lld days of your trial left."), d)
        case .expired: return loc("Buy BOMBOCUT once to keep editing. Your projects are safe on your iPhone, and you can still export them as they are.")
        }
    }

    private var disclosure: String {
        String(format: loc("Not a subscription. After 7 days nothing is bought or charged by itself. The trial has every tool, only the BOMBOCUT end card has to be turned off for each export. Then you buy BOMBOCUT once for %@, or you don't. You can always export your projects as they are. The App Store shows the trial as a free purchase: that only starts it."), purchases.price)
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
                HStack(spacing: 10) {
                    Image(systemName: "hourglass").foregroundStyle(Theme.accent)
                    Text(purchases.daysLeft == 1 ? loc("Free trial: 1 day left") : String.localizedStringWithFormat(loc("Free trial: %lld days left"), purchases.daysLeft))
                        .font(.subheadline.weight(.bold))
                    Spacer()
                    Text(String(format: loc("Buy for %@"), purchases.price))
                        .font(.subheadline.weight(.heavy))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 12).frame(height: 32)
                        .background(Theme.accent, in: Capsule())
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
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
