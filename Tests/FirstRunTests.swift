import XCTest
import SwiftUI
@testable import Bombocut

/// The first minutes after downloading (iOS 1.5.2 46): who sees what and when, what the pages say, and that they fit.
@MainActor
final class FirstRunTests: XCTestCase {
    private func page(onboarded: Bool, seen: Bool, _ access: Purchases.Access, freeForAll: Bool = false, inApp: Bool = false, exportOnly: Bool = false) -> FirstRun {
        FirstRun.page(onboarded: onboarded, introSeen: seen, access: access, freeForAll: freeForAll, inApp: inApp, exportOnly: exportOnly)
    }

    private let running = Purchases.Access.trial(ends: Date().addingTimeInterval(3 * 86400))
    private let app = Bundle(for: EditorModel.self)
    private var suite = ""
    private var defaults = UserDefaults()

    override func setUp() async throws {
        suite = "FirstRunTests." + UUID().uuidString
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    // MARK: who sees what

    /// A hello and the path, nothing to set up. And then the app, without starting anything.
    func testNewPersonGetsTheHelloAndThePathAndThenTheApp() {
        XCTAssertEqual(page(onboarded: false, seen: false, .new), .intro)
        XCTAssertEqual(page(onboarded: false, seen: false, .checking), .intro)
        XCTAssertEqual(FirstRun.steps(.new), [.welcome, .path])
        XCTAssertEqual(FirstRun.steps(.checking), [.welcome, .path])
        FirstRun.finish(defaults)
        let onboarded = defaults.bool(forKey: "onboarded"), seen = defaults.bool(forKey: FirstRun.seenKey)
        XCTAssertEqual(page(onboarded: onboarded, seen: seen, .new), .home(exportOnly: false))
        XCTAssertEqual(page(onboarded: onboarded, seen: seen, .checking), .home(exportOnly: false))
    }

    /// Closed Apple's window in an older version, which had no way in without it: the hello, the path and in.
    func testStuckPersonGetsTheHelloAndThePath() {
        XCTAssertEqual(page(onboarded: true, seen: false, .new), .intro)
        XCTAssertEqual(page(onboarded: true, seen: false, .checking), .intro)
        XCTAssertEqual(page(onboarded: true, seen: true, .new), .home(exportOnly: false))
    }

    func testThoseWhoStartedOrBoughtNeverSeeTheIntro() {
        XCTAssertEqual(page(onboarded: true, seen: false, running), .home(exportOnly: false))
        XCTAssertEqual(page(onboarded: true, seen: false, .owned), .home(exportOnly: false))
        XCTAssertEqual(page(onboarded: true, seen: false, .expired), .expired)
        XCTAssertEqual(page(onboarded: true, seen: false, .expired, exportOnly: true), .home(exportOnly: true))
    }

    /// The app on a new iPhone, bought or tried before: the hello, but no path to something they already had.
    func testReinstalledSkipsThePath() {
        for access in [running, .owned, .expired] {
            XCTAssertEqual(page(onboarded: false, seen: false, access), .intro)
            XCTAssertEqual(FirstRun.steps(access), [.welcome])
            XCTAssertNil(IntroStep.welcome.next(in: FirstRun.steps(access)))
        }
    }

    /// Once in, the app stays open, whatever the App Store says meanwhile. And a run from Xcode sells nothing.
    func testOnceInTheAppStaysOpen() {
        for access in [Purchases.Access.new, .checking, .expired, running, .owned] {
            XCTAssertEqual(page(onboarded: true, seen: false, access, inApp: true), .home(exportOnly: false))
            XCTAssertEqual(page(onboarded: true, seen: false, access, freeForAll: true), .home(exportOnly: false))
        }
    }

    func testPagesFollowEachOtherAndEnd() {
        XCTAssertEqual(IntroStep.welcome.next(in: FirstRun.steps(.new)), .path)
        XCTAssertNil(IntroStep.path.next(in: FirstRun.steps(.new)))
        // the week turned out to be running while the path was up: the intro just ends
        XCTAssertNil(IntroStep.path.next(in: FirstRun.steps(running)))
    }

    func testScreenshotModes() {
        XCTAssertEqual(Demo.introSteps("welcome"), [.welcome, .path])
        XCTAssertEqual(Demo.introSteps("paywall"), [.path])
        for mode in ["expired", "home", "uimode", nil] { XCTAssertNil(Demo.introSteps(mode)) }
        for mode in ["uimode", "firstvideo", "nextvideo", "trialclosed", "trialrunning", "goadvanced"] { XCTAssertNotNil(Demo.ask(mode), mode) }
        XCTAssertNil(Demo.ask("home"))
        XCTAssertNil(Demo.ask(nil))
    }

    // MARK: the 7 free days after the first video

    func testFirstVideoGoesOutWithoutAQuestion() {
        XCTAssertFalse(TrialGate.asks(.new, firstOut: false, freeForAll: false))
        // the first one is out: before every other one, until the week runs
        XCTAssertTrue(TrialGate.asks(.new, firstOut: true, freeForAll: false))
    }

    func testTheWeekIsNeverAskedOfAnyoneElse() {
        for access in [running, .owned, .expired, .checking] {
            XCTAssertFalse(TrialGate.asks(access, firstOut: true, freeForAll: false))
        }
        XCTAssertFalse(TrialGate.asks(.new, firstOut: true, freeForAll: true))
        XCTAssertFalse(TrialGate.asks(.new, firstOut: true, freeForAll: false, practice: true))
    }

    /// Bombo's practice project makes no real video.
    func testPracticeIsNotTheFirstVideo() {
        TrialGate.videoIsOut(practice: true, defaults)
        XCTAssertFalse(defaults.bool(forKey: TrialGate.key))
        TrialGate.videoIsOut(practice: false, defaults)
        XCTAssertTrue(defaults.bool(forKey: TrialGate.key))
    }

    func testAfterApplesWindow() {
        let ends = Date().addingTimeInterval(7 * 86400)
        XCTAssertEqual(TrialNote.after(.trial(ends: ends), error: nil), .running(until: ends))
        XCTAssertNil(TrialNote.after(.owned, error: nil))
        XCTAssertEqual(TrialNote.after(.expired, error: nil), .usedUp)
        XCTAssertEqual(TrialNote.after(.new, error: nil), .closed)
        XCTAssertEqual(TrialNote.after(.new, error: "waiting"), .problem("waiting"))
    }

    /// What Apple's rule 3.1.1 wants before the week starts: how long, the price, what stops, and the end card.
    func testTheOfferSaysEverything() {
        for why in [TrialOffer.first, .next, .settings] {
            let page = TrialNote.offer(why).page(zero: "0 Kč", full: "249 Kč")
            XCTAssertTrue(page.text.contains("0 Kč"))
            XCTAssertTrue((page.accent ?? "").contains("7"))
            XCTAssertNotNil(page.promise)
            XCTAssertEqual(page.notes.count, 3)
            XCTAssertTrue(page.notes[0].text.contains("249 Kč"))
            XCTAssertEqual(page.notes[1], .afterwards)
            XCTAssertEqual(page.notes[2], .endCard)
            XCTAssertEqual(page.second, "Not now")
        }
        // no made up price before the App Store answers
        XCTAssertEqual(TrialNote.offer(.first).page(zero: "x", full: nil).notes.count, 2)
    }

    // MARK: Basic or Advanced

    func testModeIsAskedOnceAndOnlyOfNewPeople() {
        // had the app before: a mode picked, or none at all (an update from a very old version)
        XCTAssertFalse(ModeAsk.due(asked: false, mode: nil))
        FirstRun.finish(defaults)
        XCTAssertTrue(ModeAsk.due(asked: defaults.bool(forKey: ModeAsk.key), mode: defaults.string(forKey: UIMode.key)))
        ModeAsk.answer(.basic, defaults)
        XCTAssertEqual(defaults.string(forKey: UIMode.key), "basic")
        XCTAssertFalse(ModeAsk.due(asked: defaults.bool(forKey: ModeAsk.key), mode: defaults.string(forKey: UIMode.key)))
    }

    func testPickedModeIsNotAskedAbout() {
        defaults.set(UIMode.basic.rawValue, forKey: UIMode.key)
        FirstRun.finish(defaults)
        XCTAssertFalse(defaults.bool(forKey: ModeAsk.key))
        // picked in Settings before the first project
        XCTAssertFalse(ModeAsk.due(asked: true, mode: "pro"))
    }

    func testAdvancedIsOfferedAfterTenProjectsOnce() {
        XCTAssertTrue(ModeNudge.due(mode: "basic", made: 10, offered: false, roll: 0))
        XCTAssertFalse(ModeNudge.due(mode: "basic", made: 9, offered: false, roll: 0))
        XCTAssertFalse(ModeNudge.due(mode: "basic", made: 50, offered: true, roll: 0))
        XCTAssertFalse(ModeNudge.due(mode: "basic", made: 50, offered: false, roll: 0.9))
        XCTAssertFalse(ModeNudge.due(mode: "pro", made: 50, offered: false, roll: 0))
        XCTAssertFalse(ModeNudge.due(mode: nil, made: 50, offered: false, roll: 0))
    }

    func testProjectsAreCountedWithTheDeletedOnes() {
        // made before anything counted them
        ModeNudge.projectMade(onDevice: 6, defaults)
        XCTAssertEqual(defaults.integer(forKey: ModeNudge.madeKey), 6)
        // some deleted, a new one made
        ModeNudge.projectMade(onDevice: 2, defaults)
        XCTAssertEqual(defaults.integer(forKey: ModeNudge.madeKey), 7)
    }

    // MARK: iCloud

    /// Where the sync of presets and settings has been running, the update leaves it on, and touches nothing else.
    func testRunningSyncStaysOn() {
        defaults.set(true, forKey: CloudPrefs.joinedKey)
        defaults.set(true, forKey: "icloud.projects")
        defaults.set("kept", forKey: "somethingElse")
        CloudPrefs.keepRunning(defaults)
        XCTAssertEqual(defaults.object(forKey: CloudPrefs.enabledKey) as? Bool, true)
        XCTAssertTrue(defaults.bool(forKey: CloudPrefs.joinedKey))
        XCTAssertTrue(defaults.bool(forKey: "icloud.projects"))
        XCTAssertEqual(defaults.string(forKey: "somethingElse"), "kept")
    }

    func testChosenSwitchIsKept() {
        for chosen in [true, false] {
            defaults.set(chosen, forKey: CloudPrefs.enabledKey)
            defaults.set(true, forKey: CloudPrefs.joinedKey)
            CloudPrefs.keepRunning(defaults)
            XCTAssertEqual(defaults.object(forKey: CloudPrefs.enabledKey) as? Bool, chosen)
        }
    }

    func testNewInstallStartsWithoutSync() {
        CloudPrefs.keepRunning(defaults)
        XCTAssertNil(defaults.object(forKey: CloudPrefs.enabledKey))
        XCTAssertFalse(defaults.bool(forKey: CloudPrefs.enabledKey))
    }

    /// The same through what the app really does when it starts.
    func testStartingTheAppKeepsRunningSyncOn() {
        let ud = UserDefaults.standard, cloud = NSUbiquitousKeyValueStore.default
        let keys = [CloudPrefs.enabledKey, CloudPrefs.joinedKey], inCloud = "switch." + CloudPrefs.enabledKey
        let was = keys.map { ud.object(forKey: $0) }, cloudWas = cloud.object(forKey: inCloud)
        defer {
            for (key, value) in zip(keys, was) { ud.set(value, forKey: key) }
            cloud.set(cloudWas, forKey: inCloud)
        }
        func start(joined: Bool) -> Bool {
            cloud.removeObject(forKey: inCloud)
            ud.removeObject(forKey: CloudPrefs.enabledKey)
            ud.set(joined, forKey: CloudPrefs.joinedKey)
            CloudSwitches.start()
            return CloudPrefs.enabled
        }
        XCTAssertTrue(start(joined: true))
        XCTAssertFalse(start(joined: false))
    }

    // MARK: captions

    func testLanguagesAreAskedOnce() {
        XCTAssertTrue(LanguageSetupView.due(defaults))
        defaults.set("cs,en", forKey: "captionLanguages")
        XCTAssertFalse(LanguageSetupView.due(defaults))
    }

    // MARK: words

    func testPricesComeFromTheAppStoreOrNotAtAll() {
        let told = PathTexts(zero: "0 Kč", full: "249 Kč").stops
        XCTAssertEqual(told.map(\.paid), [false, false, true])
        XCTAssertEqual(told[0].price, "0 Kč")
        XCTAssertEqual(told[1].price, "0 Kč")
        XCTAssertEqual(told[2].price, "1x 249 Kč")
        XCTAssertTrue(told[2].spoken.contains("249 Kč"))
        // offline: no made up number anywhere
        for stop in PathTexts(zero: nil, full: nil).stops {
            XCTAssertNil(stop.price.rangeOfCharacter(from: .decimalDigits), stop.price)
            XCTAssertFalse(stop.price.isEmpty)
        }
    }

    /// Every text of these pages (its key is the English one).
    private static let keys: [String] = [
        "Hi, welcome to", "Come on, I'll show you how it works.", "Let's go", "App language",
        "Film it.", "Cut it.", "Add effects.", "Done.",
        "No subscription.", "You pay once, or not at all.", "Now", "Edit as long as you like", "After your first video",
        "7 days with everything", "After that", "You pay once and never again", "Free", "Once", "1x %@", "Start editing",
        "Nothing is ever charged by itself.",
        "Not buying? You can't edit any more, but you can still export your projects.",
        "The BOMBOCUT card at the end of a video is turned off in each export.",
        "Your first video is done.", "Now your 7 free days start.", "Another video?", "First start your 7 free days.",
        "Try everything for 7 days.",
        "Apple will show its own window with the price %@. It only confirms that your 7 days start.",
        "Nothing is charged now, or after 7 days.", "After 7 days you pay %@ once, or nothing.", "Start 7 free days", "Not now",
        "Nothing happened.",
        "Nothing was charged and nothing started. You can keep editing, only the next video waits for your 7 days to start.",
        "The App Store isn't answering.",
        "Starting your 7 days needs the internet for a moment. You can keep editing, your project is safe.",
        "That didn't work.", "Try again", "Your 7 days are running.", "Nothing was charged. Everything is yours until %@.",
        "Keep editing", "Your 7 free days are over",
        "They were used up with this Apple Account before. You can still export your projects, or buy BOMBOCUT once.", "OK",
        "How are you with editing?", "I'm just starting", "Only what matters: cutting, text, music and captions.",
        "I've done this before", "All the tools, nothing hidden.", "You can switch any time in Settings.",
        "You're getting good at this.",
        "You've made 10 projects and more. Want to try Advanced, with all the tools? You can switch back any time in Settings.",
        "Switch to Advanced", "Stay in Basic",
        "Your BOMBOCUT", "Bought. Thank you!", "Buy for %@", "Restore purchase", "1 free day left",
        "Edit as long as you like. After your first video you get 7 days with everything for free. Then you pay once, or not at all.",
        "It's not a subscription. You pay %@ once and BOMBOCUT is yours, with all updates. Nothing is ever charged by itself. Not buying? You can always export your projects as they are.",
    ]

    func testEveryTextIsInCzech() throws {
        let cs = try XCTUnwrap(app.path(forResource: "cs", ofType: "lproj").flatMap(Bundle.init(path:)))
        for key in Self.keys {
            let text = cs.localizedString(forKey: key, value: "MISSING", table: nil)
            XCTAssertNotEqual(text, "MISSING", key)
            XCTAssertFalse(text.isEmpty, key)
            for word in ["trial", "zkušební"] { XCTAssertFalse(text.lowercased().contains(word), text) }
            XCTAssertEqual(key.components(separatedBy: "%@").count, text.components(separatedBy: "%@").count, key)
            for dash in ["\u{2014}", "\u{2013}"] {
                XCTAssertFalse(text.contains(dash), text)
                XCTAssertFalse(key.contains(dash), key)
            }
        }
    }

    /// The screens say only what the list above has (a new text without Czech would slip through otherwise).
    func testTheListOfTextsIsComplete() {
        let was = AppLanguage.bundle
        defer { AppLanguage.bundle = was }
        AppLanguage.bundle = app.path(forResource: "en", ofType: "lproj").flatMap(Bundle.init(path:)) ?? app
        let texts = PathTexts(zero: nil, full: nil)
        var said: [String] = WelcomeArt.scenes.map(\.words)
        for stop in texts.stops { said += [stop.when, stop.what, stop.price] }
        said += texts.notes.map(\.text)
        let ends = Date(timeIntervalSince1970: 1_800_000_000)
        let notes: [TrialNote] = [.offer(.first), .offer(.next), .offer(.settings), .closed, .offline, .problem("Try again"), .running(until: ends), .usedUp]
        var pages = notes.map { $0.page(zero: "%@", full: "%@") }
        pages[6].text = "Keep editing"          // has the date in it
        pages.append(ModeNudge.page)
        for page in pages {
            said += [page.title, page.text, page.button] + [page.accent, page.promise, page.second].compactMap { $0 } + page.notes.map(\.text)
        }
        for text in said { XCTAssertTrue(Self.keys.contains(text), text) }
    }

    // MARK: the picture

    func testWelcomePictureGoesRound() {
        let count = WelcomeArt.scenes.count
        XCTAssertGreaterThan(count, 2)
        for i in 0..<count {
            let middle = (Double(i) + 0.5) * WelcomeArt.sceneLength
            XCTAssertEqual(WelcomeArtFrame.place(at: middle).index, i)
            XCTAssertEqual(WelcomeArtFrame.place(at: middle + WelcomeArt.loopLength * 3).index, i)
            XCTAssertEqual(WelcomeArtFrame.place(at: middle).part, 0.5, accuracy: 0.001)
        }
        // Reduce Motion holds the first clip, its caption already there
        XCTAssertEqual(WelcomeArtFrame.place(at: WelcomeArt.stillTime).index, 0)
        XCTAssertGreaterThan(WelcomeArt.stillTime, 0.34)
    }

    // MARK: it fits

    private func height<V: View>(_ view: V, width: CGFloat) -> CGFloat {
        let c = UIHostingController(rootView: view.fontWeight(.medium).frame(width: width))
        return c.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height
    }

    private func use(_ language: String) {
        AppLanguage.bundle = app.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)) ?? app
    }

    /// The path is all there without scrolling at the standard text size, down to the iPhone SE, in both languages.
    func testPathFitsWithoutScrolling() {
        let was = AppLanguage.bundle
        defer { AppLanguage.bundle = was }
        // width, height without the status bar and the home bar, the biggest look that has to fit
        let phones: [(CGFloat, CGFloat, PathLook)] = [(375, 647, .small), (375, 728, .narrow), (393, 759, .narrow), (402, 778, .phone), (440, 860, .phone)]
        for language in ["cs", "en"] {
            use(language)
            let texts = PathTexts(zero: "0,00\u{a0}Kč", full: "249,00\u{a0}Kč")
            for (w, h, look) in phones {
                let content = PathContent(texts: texts, look: look, moving: false).padding(.horizontal, 22).dynamicTypeSize(.large)
                let bar: CGFloat = 14 + 56 + 44 + 10
                XCTAssertLessThanOrEqual(height(content, width: w) + bar, h, "\(language) \(w)x\(h)")
            }
        }
    }

    /// The question over the first project fits the same way, and the offer after the first video on a usual iPhone.
    func testQuestionsFitWithoutScrolling() {
        let was = AppLanguage.bundle
        defer { AppLanguage.bundle = was }
        for language in ["cs", "en"] {
            use(language)
            let ask = ModeAskContent(look: .small, moving: false).padding(.horizontal, 22).dynamicTypeSize(.large)
            XCTAssertLessThanOrEqual(height(ask, width: 375) + 64, 647, language)
            let page = TrialNote.offer(.first).page(zero: "0,00\u{a0}Kč", full: "249,00\u{a0}Kč")
            let offer = VStack(spacing: 0) { AskContent(page: page, moving: false); AskBar(page: page) }.dynamicTypeSize(.large)
            XCTAssertLessThanOrEqual(height(offer, width: 393), 750, language)
        }
    }

    /// Every page lays itself out on the smallest iPhone, a usual one and an iPad, at the standard and the biggest text.
    func testPagesLayOutOnEveryDevice() {
        let sizes = [CGSize(width: 320, height: 568), CGSize(width: 375, height: 667), CGSize(width: 402, height: 874), CGSize(width: 1032, height: 1376), CGSize(width: 1194, height: 834)]
        for size in sizes {
            for text in [DynamicTypeSize.large, .accessibility5] {
                let pages: [AnyView] = [AnyView(WelcomeView {}), AnyView(PathView {}), AnyView(ModeAskView(done: { _ in })),
                                        AnyView(AskSheet(page: TrialNote.offer(.first).page(zero: "0 Kč", full: "249 Kč"), go: {}, back: {}))]
                for page in pages {
                    let c = UIHostingController(rootView: page.dynamicTypeSize(text))
                    c.view.frame = CGRect(origin: .zero, size: size)
                    c.view.layoutIfNeeded()
                    XCTAssertEqual(c.view.bounds.size, size)
                }
            }
        }
    }

    /// Draws the pages into pictures when asked to (`INTRO_SHOTS=folder`), for looking at them without a phone.
    func testDrawThePages() throws {
        guard let folder = ProcessInfo.processInfo.environment["INTRO_SHOTS"], !folder.isEmpty else { throw XCTSkip("INTRO_SHOTS isn't set") }
        let was = AppLanguage.bundle
        defer { AppLanguage.bundle = was }
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        for language in ["cs", "en"] {
            use(language)
            let texts = language == "cs" ? PathTexts(zero: "0 Kč", full: "249 Kč") : PathTexts(zero: "$0", full: "$9.99")
            let words = WelcomeArt.scenes.map { loc($0.words) }
            let welcome = WelcomeContent(art: AnyView(WelcomeArtFrame(t: 1.3, words: words))).frame(width: 393, height: 660)
            try draw(welcome, folder + "/" + language + "-welcome.png")
            let sizes: [(String, DynamicTypeSize)] = [("standard", .large), ("big", .xxxLarge), ("huge", .accessibility3), ("biggest", .accessibility5)]
            for (name, size) in sizes {
                let path = PathContent(texts: texts, look: .small, moving: false).padding(.horizontal, 22).padding(.bottom, 20)
                try draw(path.frame(width: 393).dynamicTypeSize(size), folder + "/" + language + "-path-" + name + ".png")
                let offer = AskContent(page: TrialNote.offer(.first).page(zero: texts.free, full: texts.full), moving: false).frame(width: 393)
                try draw(offer.dynamicTypeSize(size), folder + "/" + language + "-offer-" + name + ".png")
                let ask = ModeAskContent(look: .small, moving: false).padding(.horizontal, 22).frame(width: 393)
                try draw(ask.dynamicTypeSize(size), folder + "/" + language + "-mode-" + name + ".png")
            }
        }
    }

    private func draw<V: View>(_ view: V, _ file: String) throws {
        let page = view.fontWeight(.medium).background(Theme.bg).environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: page)
        renderer.scale = 2
        let png = try XCTUnwrap(renderer.uiImage?.pngData())
        try png.write(to: URL(fileURLWithPath: file))
    }
}
