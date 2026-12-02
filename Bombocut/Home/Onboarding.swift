import SwiftUI

/// First launch, the paywall after the trial, or the app.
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

    /// `-demo` modes that show one first-launch step (for screenshots).
    private static let demoSteps: [String: Int] = ["welcome": 0, "uimode": 1, "uimodepro": 1, "cloudsetup": 2, "langsetup": 3, "paywall": 4]

    private var gate: Bool { !inApp && Demo.mode == nil && !purchases.isBeta }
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

    var body: some View {
        Group {
            if Demo.mode == "memes" {
                MemeGallery()
            } else if let step = Self.demoSteps[Demo.mode ?? ""] {
                OnboardingView(step: step)
            } else if Demo.mode == "expired" {
                PaywallView(mode: .expired).macSetupCard()
            } else if Demo.mode == nil && !inApp && (!onboarded || (gate && purchases.access == .new)) {
                OnboardingView(step: onboarded ? 4 : 0)
            } else if gate && purchases.access == .expired && !exportOnly {
                PaywallView(mode: .expired) { withAnimation(.snappy) { exportOnly = true } }
                    .macSetupCard()
            } else {
                HomeView(exportOnly: gate && purchases.access == .expired)
                    .onAppear {
                        latch()
                        // Mac: the setup window grows to the editor's size
                        MacWindow.setup(false)
                    }
                    // the iCloud page, once, for people who were already using the app before it came
                    .fullScreenCover(isPresented: cloudAsk) { CloudSetupView { cloudAsked = true }.macSetupCard() }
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

/// Welcome + app language → Basic / Pro → caption languages → start the free week.
struct OnboardingView: View {
    @State var step: Int
    @AppStorage("onboarded") private var onboarded = false
    @State private var language = AppLanguage.current

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            switch step {
            case 0: (Device.mac ? AnyView(macWelcome) : AnyView(welcome)).transition(.move(edge: .leading).combined(with: .opacity))
            case 1:
                ModePickerView(back: { go(0) }) { go(2) }
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            case 2:
                CloudSetupView(step: 2, back: { go(1) }) { go(3) }
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            case 3:
                LanguageSetupView(firstLaunch: true, back: { go(2) }) {
                    onboarded = true
                    go(4)
                }
                .transition(.move(edge: .trailing).combined(with: .opacity))
            default: PaywallView(mode: .start).transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        // Mac: a small setup window in the middle of the screen, not the editor's big one
        .onAppear { MacWindow.setup(true) }
    }

    private func go(_ s: Int) { withAnimation(.snappy) { step = s } }

    private func pickLanguage(_ code: String) {
        language = code
        AppLanguage.set(code)
    }

    /// Mac: the header art, the one line that matters, the app language. Nothing about captions here.
    private var macWelcome: some View {
        MacSetupPage(step: 0, primary: MacSetupButton(title: loc("Continue")) { go(1) }) {
            VStack(alignment: .leading, spacing: 0) {
                MacHeaderArt()
                VStack(alignment: .leading, spacing: 10) {
                    Text("Everything runs offline, on your iPhone. No cloud, no account, no data collection.")
                        .font(.pTitle3.weight(.bold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Made by a filmmaker in Czechia.")
                        .font(.pSubheadline.weight(.semibold))
                        .foregroundStyle(Theme.muted)
                    // right under the text, not pushed down to the bar (critic V-10)
                    Color.clear.frame(height: 14)
                    Text("App language").font(.pSubheadline.weight(.semibold)).textCase(Device.mac ? nil : .uppercase).foregroundStyle(Theme.muted)
                    HStack(spacing: 10) {
                        ForEach(AppLanguage.options, id: \.code) { o in
                            let on = language == o.code
                            Button { pickLanguage(o.code) } label: {
                                HStack(spacing: 8) {
                                    Text(o.flag)
                                    Text(verbatim: o.name).font(.pHeadline.weight(.bold))
                                }
                                .foregroundStyle(on ? .black : .white)
                                .padding(.horizontal, 22).frame(minHeight: 40)
                                .background(on ? Theme.accent : Theme.panel2, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(MacSetup.pad)
                .frame(maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .onAppear { if UserDefaults.standard.string(forKey: "appLanguage") == nil { AppLanguage.set(language) } }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 22) {
            Spacer(minLength: 20)
            MemeView(meme: .cameraGrin)
                .frame(width: 84, height: 84)
            VStack(alignment: .leading, spacing: 10) {
                Text("BOMBOCUT").font(.ms(44, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.7)
                VStack(alignment: .leading, spacing: 14) {
                    Text("Automatic subtitles in 25 languages. And all the other features you would expect.")
                    Text("Everything runs offline, on your iPhone. No cloud, no account, no data collection.")
                }
                .font(.pTitle3.weight(.semibold))
                .foregroundStyle(.white.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)
                Text("Made by a filmmaker in Czechia.")
                    .font(.pSubheadline.weight(.semibold))
                    .foregroundStyle(Theme.muted)
                    .padding(.top, 6)
            }
            Spacer(minLength: 10)
            Text("App language").font(.pSubheadline.weight(.semibold)).textCase(Device.mac ? nil : .uppercase).foregroundStyle(Theme.muted)
            HStack(spacing: 10) {
                ForEach(AppLanguage.options, id: \.code) { o in
                    let on = language == o.code
                    Button {
                        language = o.code
                        AppLanguage.set(o.code)
                    } label: {
                        HStack(spacing: 8) {
                            Text(o.flag)
                            Text(verbatim: o.name).font(.pHeadline.weight(.bold))
                        }
                        .foregroundStyle(on ? .black : .white)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(on ? Theme.accent : Theme.panel2, in: RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                }
            }
            Button {
                withAnimation(.snappy) { step = 1 }
            } label: {
                Text("Continue")
                    .font(.pHeadline.weight(.bold))
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(Theme.accent, in: RoundedRectangle(cornerRadius: 16))
            }
            .buttonStyle(.plain)
            .macDefaultAction()
        }
        .padding(22)
        .readableWidth(560)
        .onAppear { if UserDefaults.standard.string(forKey: "appLanguage") == nil { AppLanguage.set(language) } }
    }
}

/// Start the trial, buy, or (after 7 days) buy to keep using the app.
struct PaywallView: View {
    enum Mode { case start, buy, expired }
    let mode: Mode
    /// After the trial: go to the projects anyway, to export them as they are.
    var exportOnly: (() -> Void)? = nil
    @ObservedObject private var purchases = Purchases.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        Group {
            if Device.mac { macBody } else { phoneBody }
        }
        .onChange(of: purchases.access) { _, a in if mode == .buy && a == .owned { dismiss() } }
        .alert("BOMBOCUT", isPresented: Binding(get: { purchases.error != nil }, set: { if !$0 { purchases.error = nil } })) {
            Button("OK", role: .cancel) {}.macDefaultAction()
        } message: { Text(purchases.error ?? "") }
        .task { if !purchases.loaded { await purchases.load() } }
    }

    private var points: [(String, String)] {
        [("captions.bubble.fill", "Automatic subtitles in 25 languages"),
         ("point.topleft.down.to.point.bottomright.curvepath", "Speed curves, smooth slow motion and motion blur"),
         ("diamond.fill", "Keyframes, transitions, text and overlays"),
         ("person.fill", "Subject masks, stabilization and tracking"),
         ("square.and.arrow.up.fill", "Export from 144p to 4K and 120 fps, at the bitrate you pick"),
         ("wifi.slash", "Everything runs offline, on your iPhone. No cloud, no account, no data collection."),
         ("creditcard.fill", "No subscription. Pay once, no ads, nothing locked."),
         ("arrow.triangle.2.circlepath", "All updates included")]
    }

    /// Mac: the setup window's two columns (what you get | who makes it and the deal), the buttons in the bar.
    private var macBody: some View {
        let buy = MacSetupButton(title: String(format: loc(mode == .start ? "Buy once for %@" : "Buy for %@"), purchases.price),
                                 disabled: purchases.busy) { Task { await purchases.buyApp() } }
        let primary: MacSetupButton
        var secondary: MacSetupButton?
        switch mode {
        case .start:
            primary = MacSetupButton(title: loc("Start 7-day free trial"), disabled: purchases.busy) { Task { await purchases.startTrial() } }
            secondary = buy
        case .buy:
            primary = buy
            secondary = MacSetupButton(title: loc("Cancel")) { dismiss() }
        case .expired:
            primary = buy
            if let exportOnly { secondary = MacSetupButton(title: loc("Export my projects as they are")) { exportOnly() } }
        }
        return MacSetupPage(step: mode == .start ? 4 : nil, secondary: secondary, escSecondary: mode == .buy, primary: primary) {
            HStack(spacing: 12) {
                // an ordinary second button, like the others in the bar (block 30, critic W-7)
                Button(loc("Restore purchase")) { Task { await purchases.restore() } }
                    .buttonStyle(MacPill())
                #if DEBUG
                Button("Skip (Xcode build)") { purchases.debugUnlock(); dismiss() }
                    .font(.pFootnote.weight(.bold))
                    .foregroundStyle(.white.opacity(0.6))
                    .buttonStyle(.plain)
                #endif
            }
            .disabled(purchases.busy)
        } content: {
            ScrollView {
                HStack(alignment: .top, spacing: 28) {
                    VStack(alignment: .leading, spacing: 18) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(headline).font(.ms(28, weight: .heavy)).fixedSize(horizontal: false, vertical: true)
                            if mode == .start {
                                // Mac: lime only for the main button (block 30, critic W-6), the deal stays big
                                Text("Then buy it once, or don't.")
                                    .font(.ms(28, weight: .heavy)).foregroundStyle(.white.opacity(0.6))
                                    .fixedSize(horizontal: false, vertical: true)
                            } else {
                                Text(subline).font(.pSubheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.75))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        VStack(alignment: .leading, spacing: 10) {
                            // the offline line is on the Welcome step already (critic V-13)
                            ForEach(points.filter { $0.0 != "wifi.slash" }, id: \.1) { p in point(p.0, p.1, font: .pSubheadline.weight(.semibold), ink: Theme.muted) }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .leading, spacing: 16) {
                        team
                        if purchases.isMacUpgrade {
                            point("iphone", "You own BOMBOCUT on iPhone, so you get the Mac version cheaper.", font: .pSubheadline.weight(.semibold), ink: Theme.muted)
                        }
                        Text(disclosure)
                            .font(.pFootnote.weight(.semibold))
                            .foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(width: 360)
                }
                .padding(MacSetup.pad)
            }
            .scrollIndicators(.hidden)
            .overlay { if purchases.busy { ProgressView().tint(.white) } }
        }
    }

    private var phoneBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack {
                    Spacer()
                    if mode == .buy {
                        Button { dismiss() } label: {
                            Image(systemName: "xmark").font(.pBody.weight(.bold))
                                .frame(width: 36, height: 36)
                                .background(Theme.panel2, in: Circle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(height: 36)

                VStack(alignment: .leading, spacing: 10) {
                    Text(headline).font(.ms(32, weight: .heavy)).fixedSize(horizontal: false, vertical: true)
                    if mode == .start {
                        // the deal in one breath, as big as the offer: nobody reads the small line
                        Text("Then buy it once, or don't.")
                            .font(.ms(32, weight: .heavy)).foregroundStyle(Theme.accent)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text(subline).font(.pHeadline.weight(.semibold)).foregroundStyle(.white.opacity(0.75))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                VStack(alignment: .leading, spacing: 14) {
                    ForEach(points, id: \.1) { p in point(p.0, p.1) }
                }

                team

                if purchases.isMacUpgrade {
                    // Mac only: the Apple Account owns the iPhone version, so the button sells the cheaper upgrade
                    point("iphone", "You own BOMBOCUT on iPhone, so you get the Mac version cheaper.")
                }

                VStack(spacing: 10) {
                    switch mode {
                    case .start:
                        primary("Start 7-day free trial") { await purchases.startTrial() }
                        secondary(String(format: loc("Buy once for %@"), purchases.price)) { await purchases.buyApp() }
                    case .buy, .expired:
                        primary(String(format: loc("Buy for %@"), purchases.price)) { await purchases.buyApp() }
                        if mode == .expired, let exportOnly {
                            secondary("Export my projects as they are") { exportOnly() }
                        }
                    }
                }
                .disabled(purchases.busy)
                .overlay { if purchases.busy { ProgressView().tint(.white) } }

                Text(disclosure)
                    .font(.pFootnote.weight(.semibold))
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)

                HStack {
                    Button("Restore purchase") { Task { await purchases.restore() } }
                    Spacer()
                    #if DEBUG
                    Button("Skip (Xcode build)") { purchases.debugUnlock(); dismiss() }
                    #endif
                }
                .font(.pFootnote.weight(.bold))
                .foregroundStyle(.white.opacity(0.8))
                .buttonStyle(.plain)
            }
            .padding(22)
            .readableWidth(560)
        }
        .scrollIndicators(.hidden)
        .background(Theme.bg.ignoresSafeArea())
    }

    private var headline: String {
        switch mode {
        case .start: return loc("Try everything free for 7 days.")
        case .buy: return loc("Keep BOMBOCUT")
        case .expired: return loc("Your 7 free days are over")
        }
    }

    private var subline: String {
        switch mode {
        case .start: return ""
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
                .font(.pSubheadline.weight(.heavy))
                .foregroundStyle(Device.mac ? Color.white : Theme.accent)
            Text("BOMBOCUT is made by one filmmaker. Buying it keeps the updates coming, and your feedback actually matters.")
                .font(.pSubheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            if let url = Support.mailURL() {
                Button { openURL(url) } label: {
                    Label("Send feedback", systemImage: "envelope.fill")
                        .font(.pSubheadline.weight(.bold))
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

    private func point(_ icon: String, _ text: String, font: Font = .body.weight(.semibold), ink: Color = Theme.accent) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(font).foregroundStyle(ink).frame(width: 24)
            Text(loc(text)).font(font).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func primary(_ title: String, _ action: @escaping () async -> Void) -> some View {
        Button { Task { await action() } } label: {
            Text(loc(title))
                .font(.pHeadline.weight(.bold))
                .foregroundStyle(.black)
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(Theme.accent, in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .macDefaultAction()
    }

    private func secondary(_ title: String, _ action: @escaping () async -> Void) -> some View {
        Button { Task { await action() } } label: {
            Text(loc(title))
                .font(.pHeadline.weight(.bold))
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
                        .font(.pSubheadline.weight(.bold))
                    Spacer()
                    Text(String(format: loc("Buy for %@"), purchases.price))
                        .font(.pSubheadline.weight(.heavy))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 12).frame(height: 32)
                        .background(Theme.accent, in: Capsule())
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain)
            .sheet(isPresented: $show) { PaywallView(mode: .buy).macFittedSheet() }
        } else if purchases.access == .expired, Demo.mode == nil {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "hourglass.bottomhalf.filled").foregroundStyle(Theme.accent)
                    Text("Your 7 free days are over").font(.pSubheadline.weight(.heavy))
                }
                Text("Tap a project to export it as it is. Buy BOMBOCUT once to keep editing.")
                    .font(.pFootnote.weight(.semibold)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button { Task { await purchases.buyApp() } } label: {
                        Text(String(format: loc("Buy for %@"), purchases.price))
                            .font(.pSubheadline.weight(.heavy)).foregroundStyle(.black)
                            .padding(.horizontal, 16).frame(height: 38)
                            .background(Theme.accent, in: Capsule())
                    }
                    Button("Restore purchase") { Task { await purchases.restore() } }
                        .font(.pFootnote.weight(.bold)).foregroundStyle(.white.opacity(0.8))
                }
                .buttonStyle(.plain)
                .disabled(purchases.busy)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
            .alert("BOMBOCUT", isPresented: Binding(get: { purchases.error != nil }, set: { if !$0 { purchases.error = nil } })) {
                Button("OK", role: .cancel) {}.macDefaultAction()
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
                    .font(.pCaption.weight(.heavy))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Theme.accent, in: Capsule())
                Text("Free while in beta").font(.pSubheadline.weight(.bold))
            }
            Text(verbatim: loc(Device.mac ? "Found a bug or want something? Open TestFlight on your Mac and click Send Beta Feedback. Every message gets read." : "Found a bug or want something? Take a screenshot and tap Share Beta Feedback, or open TestFlight and tap Send Beta Feedback. Every message gets read."))
                .font(.pFootnote.weight(.semibold))
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Device.mac ? 16 : 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
    }
}
