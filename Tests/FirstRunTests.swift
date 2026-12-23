import XCTest
import SwiftUI
@testable import Bombocut

/// The first minutes after downloading (iOS 1.5.2 46): who sees what, what the pages say, and that they fit.
@MainActor
final class FirstRunTests: XCTestCase {
    private func page(onboarded: Bool, _ access: Purchases.Access, freeForAll: Bool = false, inApp: Bool = false, exportOnly: Bool = false) -> FirstRun {
        FirstRun.page(onboarded: onboarded, access: access, freeForAll: freeForAll, inApp: inApp, exportOnly: exportOnly)
    }

    private let running = Purchases.Access.trial(ends: Date().addingTimeInterval(3 * 86400))
    private let app = Bundle(for: EditorModel.self)

    // MARK: who sees what

    func testNewPersonGetsTheWholeIntro() {
        XCTAssertEqual(page(onboarded: false, .new), .intro)
        XCTAssertEqual(page(onboarded: false, .checking), .intro)
        XCTAssertEqual(FirstRun.steps(onboarded: false), [.welcome, .mode, .cloud, .languages, .path])
    }

    /// Did the setup, never started the free week (closed Apple's window): the hello and the path, not the setup again.
    func testStuckPersonGetsTheHelloAndThePath() {
        XCTAssertEqual(page(onboarded: true, .new), .intro)
        XCTAssertEqual(FirstRun.steps(onboarded: true), [.welcome, .path])
        // while the App Store is being asked, too: Home used to flash first
        XCTAssertEqual(page(onboarded: true, .checking), .intro)
    }

    func testThoseWhoStartedOrBoughtNeverSeeTheIntro() {
        XCTAssertEqual(page(onboarded: true, running), .home(exportOnly: false))
        XCTAssertEqual(page(onboarded: true, .owned), .home(exportOnly: false))
        XCTAssertEqual(page(onboarded: true, .expired), .expired)
        XCTAssertEqual(page(onboarded: true, .expired, exportOnly: true), .home(exportOnly: true))
    }

    /// Once in, the app stays open, whatever the App Store says meanwhile. And a run from Xcode sells nothing.
    func testOnceInTheAppStaysOpen() {
        for access in [Purchases.Access.new, .checking, .expired, running, .owned] {
            XCTAssertEqual(page(onboarded: true, access, inApp: true), .home(exportOnly: false))
            XCTAssertEqual(page(onboarded: true, access, freeForAll: true), .home(exportOnly: false))
        }
    }

    func testPagesFollowEachOtherAndEnd() {
        let all = FirstRun.steps(onboarded: false)
        XCTAssertEqual(IntroStep.welcome.next(in: all), .mode)
        XCTAssertEqual(IntroStep.languages.next(in: all), .path)
        XCTAssertNil(IntroStep.path.next(in: all))
        XCTAssertEqual(IntroStep.welcome.next(in: FirstRun.steps(onboarded: true)), .path)
        XCTAssertNil(IntroStep.mode.next(in: FirstRun.steps(onboarded: true)))
    }

    func testScreenshotModes() {
        XCTAssertEqual(Demo.introSteps("welcome")?.first, .welcome)
        XCTAssertEqual(Demo.introSteps("uimode"), [.mode])
        XCTAssertEqual(Demo.introSteps("uimodepro"), [.mode])
        XCTAssertEqual(Demo.introSteps("paywall"), [.path])
        XCTAssertEqual(Demo.introSteps("applewindow"), [.path])
        XCTAssertNil(Demo.introSteps("expired"))
        XCTAssertNil(Demo.introSteps("home"))
        XCTAssertNil(Demo.introSteps(nil))
    }

    // MARK: Apple's window

    func testAfterApplesWindow() {
        XCTAssertNil(AppleNotice.after(access: running, error: nil))
        XCTAssertNil(AppleNotice.after(access: .owned, error: nil))
        XCTAssertEqual(AppleNotice.after(access: .new, error: nil), .closed)
        XCTAssertEqual(AppleNotice.after(access: .new, error: "waiting"), .problem("waiting"))
    }

    func testNoticeButtons() {
        XCTAssertTrue(AppleNotice.before.asksApple)
        XCTAssertTrue(AppleNotice.closed.asksApple)
        // offline there is no price yet: that has to come first
        XCTAssertFalse(AppleNotice.offline.asksApple)
        XCTAssertTrue(AppleNotice.before.text(zero: "0 Kč").contains("0 Kč"))
        XCTAssertNotNil(AppleNotice.before.promise)
        XCTAssertNil(AppleNotice.closed.promise)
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

    /// Every text of the intro (its key is the English one).
    private static let keys: [String] = [
        "Hi, welcome to", "Come on, I'll show you how it works.", "Let's go", "App language",
        "Film it.", "Cut it.", "Add effects.", "Done.",
        "No subscription.", "You pay once, or not at all.", "Today", "Everything unlocked", "7 days", "You edit and export",
        "After that", "Pay once and it's yours forever", "Free", "Once", "1x %@",
        "Nothing is ever charged by itself.",
        "Not buying? You can't edit any more, but you can still export your projects.",
        "The BOMBOCUT card at the end of a video is turned off in each export.",
        "Start 7 free days", "Buy now", "Restore purchase",
        "Apple has a word now.", "Its own window comes up, price: %@. Confirming it only starts your 7 days.",
        "Nothing is charged now, or after 7 days.", "Got it, start", "Back",
        "Nothing happened.", "Nothing was charged and nothing started. Try it again whenever you like.", "Try again", "Not now",
        "The App Store isn't answering.", "Starting your 7 days needs the internet. Check your connection and try again.",
        "That didn't work.",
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
        for notice in [AppleNotice.before, .closed, .offline, .problem("x")] {
            said += [notice.title, notice.button, notice.backButton]
            if let promise = notice.promise { said.append(promise) }
        }
        said += [AppleNotice.closed.text(zero: ""), AppleNotice.offline.text(zero: "")]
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

    /// Every page lays itself out on the smallest iPhone, a usual one and an iPad, at the standard and the biggest text.
    func testPagesLayOutOnEveryDevice() {
        let sizes = [CGSize(width: 320, height: 568), CGSize(width: 375, height: 667), CGSize(width: 402, height: 874), CGSize(width: 1032, height: 1376), CGSize(width: 1194, height: 834)]
        for size in sizes {
            for text in [DynamicTypeSize.large, .accessibility5] {
                let pages: [AnyView] = [AnyView(WelcomeView {}), AnyView(PathView()),
                                        AnyView(AppleNoticeView(notice: .before, zero: "0 Kč", busy: false, go: {}, back: {}))]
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
        guard let folder = ProcessInfo.processInfo.environment["INTRO_SHOTS"] else { throw XCTSkip("INTRO_SHOTS isn't set") }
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
                let notice = AppleNoticeContent(notice: .before, zero: texts.free, moving: false).frame(width: 393)
                try draw(notice.dynamicTypeSize(size), folder + "/" + language + "-notice-" + name + ".png")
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
