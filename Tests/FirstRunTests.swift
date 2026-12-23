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
        for mode in ["uimode", "firstvideo", "pathfirst", "trialclosed", "trialrunning", "goadvanced"] { XCTAssertNotNil(Demo.ask(mode), mode) }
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

    /// Krystof's words, nothing else on the page.
    func testTheOfferIsOneSentence() {
        let was = AppLanguage.bundle
        defer { AppLanguage.bundle = was }
        use("cs")
        let page = TrialNote.offer.page
        XCTAssertEqual(page.title, "Teď se ozve Apple.")
        XCTAssertEqual(page.text, "Teď začne tvých 7 dní zdarma, nic se automaticky nestrhne ani nezaplatí, tohle je jen potvrzení.")
        XCTAssertEqual([loc(page.button), loc(page.second ?? "")], ["Rozumím, spustit", "Teď ne"])
    }

    /// What Apple's rule 3.1.1 wants before the week starts is on the path: how long, the price, and what stops
    /// without it. (The end card is turned off on the export page, it says so there.)
    func testThePathSaysEverything() {
        let was = AppLanguage.bundle
        defer { AppLanguage.bundle = was }
        for (language, days, stops) in [("cs", "7 dní", "Bez koupě půjde jen exportovat."), ("en", "7 days", "Without buying you can only export.")] {
            use(language)
            let path = PathTexts(zero: "0 Kč", full: "249 Kč").stops
            XCTAssertTrue(path[1].what.contains(days), path[1].what)
            XCTAssertTrue(path[2].what.contains(stops), path[2].what)
            XCTAssertEqual(path[2].price, "249 Kč")
            for stop in path { XCTAssertFalse(stop.spoken.contains(".."), stop.spoken) }
        }
    }

    /// Nobody gets to Apple's window without having seen the path with its price.
    func testThePathComesFirstWhenItsPriceWasNotSeen() {
        XCTAssertFalse(PathTold.done(defaults))
        XCTAssertTrue(TrialNote.pathFirst(.offer, told: PathTold.done(defaults)))
        // the intro alone (offline, or hurried through) is not enough
        FirstRun.finish(defaults)
        XCTAssertTrue(TrialNote.pathFirst(.offer, told: PathTold.done(defaults)))
        PathTold.mark(defaults)
        XCTAssertFalse(TrialNote.pathFirst(.offer, told: PathTold.done(defaults)))
        // what came of it is said right away
        for note in [TrialNote.closed, .offline, .problem("x"), .running(until: Date()), .usedUp] {
            XCTAssertFalse(TrialNote.pathFirst(note, told: false))
        }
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
        XCTAssertEqual(told[0].price, "0 Kč")
        XCTAssertEqual(told[1].price, "0 Kč")
        XCTAssertEqual(told[2].price, "249 Kč")
        XCTAssertTrue(told[2].spoken.contains("249 Kč"))
        // offline: no made up number anywhere
        for stop in PathTexts(zero: nil, full: nil).stops {
            XCTAssertNil(stop.price.rangeOfCharacter(from: .decimalDigits), stop.price)
            XCTAssertFalse(stop.price.isEmpty)
        }
    }

    /// Every text of these pages (its key is the English one).
    private static let keys: [String] = [
        "Hi, welcome to", "Let's go", "App language",
        "Film it.", "Cut it.", "Add effects.", "Done.",
        "No subscription.", "You pay once, or not at all.", "Now", "Edit as long as you like", "After your first video",
        "7 days with everything, free", "After that", "Pay once and it's yours forever. Without buying you can only export.", "Free", "Once", "Start editing",
        "Nothing is ever charged by itself.",
        "Apple has a word now.", "Your 7 free days start now. Nothing is charged automatically, this is just a confirmation.",
        "Continue", "Got it, start", "Start 7 free days", "Not now",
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
        var said: [String] = WelcomeArt.words
        for stop in texts.stops { said += [stop.when, stop.what, stop.price] }
        let ends = Date(timeIntervalSince1970: 1_800_000_000)
        let notes: [TrialNote] = [.offer, .closed, .offline, .problem("Try again"), .running(until: ends), .usedUp]
        var pages = notes.map(\.page)
        pages[4].text = "Keep editing"          // has the date in it
        pages.append(ModeNudge.page)
        for page in pages { said += [page.title, page.text, page.button] + [page.second].compactMap { $0 } }
        for text in said { XCTAssertTrue(Self.keys.contains(text), text) }
    }

    // MARK: the hello

    /// The greeting is alone on the page for over two seconds and gone before the timeline comes.
    func testTheGreetingHasTimeToBeRead() {
        XCTAssertEqual(WelcomeStage.hello(at: 0).shown, 0)
        for t in [1.0, 2.0, WelcomeTimes.leave] {
            XCTAssertEqual(WelcomeStage.hello(at: t).shown, 1, accuracy: 0.001)
            XCTAssertEqual(WelcomeStage.hello(at: t).slid, 0, accuracy: 0.001)
        }
        XCTAssertEqual(WelcomeStage.hello(at: WelcomeTimes.gone).shown, 0, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(WelcomeTimes.picture, WelcomeTimes.gone)
    }

    /// Half the width of the screen in the film's points: iPhone SE, a usual iPhone, an iPad both ways.
    private static let edges = [CGSize(width: 375, height: 567), CGSize(width: 402, height: 700), CGSize(width: 1032, height: 1000), CGSize(width: 1194, height: 700)]
        .map { $0.width / 2 / WelcomeArtFrame.scale($0) }

    /// It starts and ends with nobody on the page, so nothing shows where one round turns into the next.
    func testTheFilmGoesRoundWithoutASeam() {
        for edge in Self.edges {
            let film = WelcomeFilm(edge: edge), middle = WelcomeFilm.width / 2
            let first = film.frame(at: 0), last = film.frame(at: WelcomeFilm.Times.end - 1.0 / 120)
            for p in first.pieces { XCTAssertLessThan(p.right, middle - edge) }
            XCTAssertLessThan(first.ball.at.x + WelcomeFilm.radius, middle - edge)
            for p in last.pieces { XCTAssertGreaterThan(p.left - 10, middle + edge) }
            XCTAssertGreaterThan(last.ball.at.x - WelcomeFilm.radius, middle + edge)
        }
        XCTAssertEqual(WelcomeArtFrame.inLoop(WelcomeArt.loopLength * 3 + 1), 1, accuracy: 0.0001)
        XCTAssertTrue((6...7).contains(WelcomeArt.loopLength))
    }

    /// Where he lands, there the clip is cut, at that moment and not before.
    func testHeCutsTheClipWhereHeLands() throws {
        let film = WelcomeFilm(edge: 200)
        func clips(_ t: Double) -> [WelcomeFilm.Piece] { film.frame(at: t).pieces.filter { $0.row == .clip } }
        for (i, t) in WelcomeFilm.Times.landings.enumerated() {
            XCTAssertEqual(clips(t - 0.02).count, i + 1)
            XCTAssertEqual(clips(t + 0.02).count, i + 2)
            let now = film.frame(at: t + 0.02), cut = clips(t + 0.02)[i].right
            XCTAssertEqual(now.ball.at.x, WelcomeFilm.cuts[i], accuracy: 1)
            XCTAssertEqual(cut, now.ball.at.x, accuracy: 12)
            // he stands on it
            XCTAssertEqual(now.ball.at.y + WelcomeFilm.radius * (1 + now.ball.stretch), 0, accuracy: 9)
            // and it stays cut
            for later in stride(from: t + 0.05, to: WelcomeFilm.Times.breath, by: 0.02) {
                let all = clips(later)
                XCTAssertGreaterThan(all[i + 1].left - all[i].right, 1.5, "\(later)")
            }
        }
    }

    /// Lime where he lands on a clip, then sound under the clips and overlays over them, and all of it stands still.
    func testTheTimelineIsBuiltInOrder() {
        let film = WelcomeFilm(edge: 200), color = WelcomeFilm.Times.color
        func rows(_ t: Double) -> [WelcomeFilm.Piece.Row] { film.frame(at: t).pieces.map(\.row) }
        XCTAssertTrue(film.frame(at: color - 0.02).pieces.allSatisfy { $0.lime == 0 })
        let lime = film.frame(at: color + 0.4).pieces.filter { $0.lime > 0.9 }
        XCTAssertEqual(lime.count, 1)
        XCTAssertTrue(lime[0].left < WelcomeFilm.colored && lime[0].right > WelcomeFilm.colored)
        XCTAssertFalse(rows(color + 0.4).contains(.sound))
        XCTAssertFalse(rows(4.2).contains(.over))
        XCTAssertEqual(rows(4.2).filter { $0 == .sound || $0 == .sound2 }.count, 3)
        // half a second of rest with everything there
        let from = film.frame(at: WelcomeFilm.Times.whole), to = film.frame(at: WelcomeFilm.Times.breath)
        XCTAssertEqual(from.pieces.count, 9)
        for t in stride(from: WelcomeFilm.Times.whole, through: WelcomeFilm.Times.breath, by: 0.02) {
            for (a, b) in zip(film.frame(at: t).pieces, to.pieces) {
                XCTAssertEqual(a.left, b.left, accuracy: 2, "\(t)"); XCTAssertEqual(a.right, b.right, accuracy: 2, "\(t)")
            }
        }
    }

    /// Nothing jumps from one place to another, he stays on the screen and off the words, and nothing blows up.
    func testTheFilmMovesSmoothly() {
        for edge in Self.edges {
            let film = WelcomeFilm(edge: edge)
            var was = film.frames[0]
            for (i, now) in film.frames.enumerated().dropFirst() {
                let t = Double(i) / WelcomeFilm.rate
                XCTAssertLessThan(hypot(now.ball.at.x - was.ball.at.x, now.ball.at.y - was.ball.at.y), edge / 7, "\(t)")
                if now.pieces.count == was.pieces.count, t < WelcomeFilm.Times.send {
                    for (a, b) in zip(now.pieces, was.pieces) {
                        XCTAssertLessThan(abs(a.left - b.left), edge / 7, "\(t)"); XCTAssertLessThan(abs(a.right - b.right), edge / 7, "\(t)")
                    }
                }
                for p in now.pieces {
                    XCTAssertTrue(p.right > p.left && p.tall > 0 && p.tall < 90 && abs(p.turn) < 0.25, "\(t)")
                }
                if t > 0.4, t < WelcomeFilm.Times.send {
                    XCTAssertLessThan(abs(now.ball.at.x - WelcomeFilm.width / 2) + 12, 201, "\(t)")
                    XCTAssertGreaterThan(now.ball.at.y - WelcomeFilm.radius, -118, "\(t)")
                }
                was = now
            }
        }
    }

    /// Every word stays long enough to be read, and they follow one another.
    func testEveryWordCanBeRead() {
        XCTAssertEqual(WelcomeFilm.words.count, WelcomeArt.words.count)
        for (i, time) in WelcomeFilm.words.enumerated() {
            XCTAssertGreaterThan(time.to - time.from, 1.2)
            if i > 0 { XCTAssertEqual(time.from, WelcomeFilm.words[i - 1].to) }
        }
    }

    /// Reduce Motion: the same four steps, standing.
    func testStillPicturesHaveTheSameSteps() {
        XCTAssertEqual((0..<4).map { WelcomeFilm.still($0).pieces.count }, [1, 4, 9, 9])
        XCTAssertEqual(WelcomeFilm.still(1).pieces.filter { $0.lime > 0 }.count, 0)
        XCTAssertEqual(WelcomeFilm.still(2).pieces.filter { $0.lime > 0 }.count, 3)
        XCTAssertTrue(WelcomeFilm.still(3).ball.happy)
    }

    /// The guides and the hello page move him by the same rules.
    func testBomboMovesLikeInTheGuides() {
        let ball = HelperBall()
        ball.appear(at: CGPoint(x: 40, y: 300))
        var now = Date(timeIntervalSinceReferenceDate: 0)
        ball.step(now, goal: .ball(CGPoint(x: 340, y: 120)))
        var at = CGPoint(x: 40, y: 300), vel = CGVector.zero, stretch: CGFloat = 0, pull: CGFloat = 0
        for i in 1...60 {
            now = Date(timeIntervalSinceReferenceDate: Double(i) / 60)
            ball.step(now, goal: .ball(CGPoint(x: 340, y: 120)))
            let want = CGPoint(x: 340, y: 120 + CGFloat(sin(Double(i) / 60 * 2.2)) * 3)
            for _ in 0..<3 {
                HelperBall.fly(&at, &vel, to: want, h: 1.0 / 180)
                HelperBall.pull(&stretch, &pull, to: HelperBall.stretch(at: hypot(vel.dx, vel.dy)), h: 1.0 / 180)
            }
            stretch = min(0.7, max(-0.35, stretch))
            XCTAssertEqual(ball.pos.x, at.x, accuracy: 0.01); XCTAssertEqual(ball.pos.y, at.y, accuracy: 0.01)
            XCTAssertEqual(ball.stretch, stretch, accuracy: 0.01)
        }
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
            // as the App Store writes them, a long one, and none at all
            let prices: [(String?, String?)] = [("0,00\u{a0}Kč", "249,00\u{a0}Kč"), ("Rp\u{a0}0", "Rp\u{a0}1.590.000"), (nil, nil)]
            for (zero, full) in prices {
                let texts = PathTexts(zero: zero, full: full)
                for (w, h, look) in phones {
                    let content = PathContent(texts: texts, look: look, moving: false).padding(.horizontal, 22).dynamicTypeSize(.large)
                    let bar: CGFloat = 14 + 56 + 10
                    XCTAssertLessThanOrEqual(height(content, width: w) + bar, h, "\(language) \(full ?? "none") \(w)x\(h)")
                }
                // in the offer it's a sheet: lower by what stays visible above it and by its handle
                let sheet = PathContent(texts: texts, look: .small, moving: false).padding(.horizontal, 22).padding(.top, 14).dynamicTypeSize(.large)
                XCTAssertLessThanOrEqual(height(sheet, width: 375) + 14 + 56 + 10, 630, "\(language) \(full ?? "none") sheet")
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
            let page = TrialNote.offer.page
            let offer = VStack(spacing: 0) { AskContent(page: page, moving: false); AskBar(page: page) }.dynamicTypeSize(.large)
            XCTAssertLessThanOrEqual(height(offer, width: 393), 750, language)
        }
    }

    /// Every page lays itself out on the smallest iPhone, a usual one and an iPad, at the standard and the biggest text.
    func testPagesLayOutOnEveryDevice() {
        let sizes = [CGSize(width: 320, height: 568), CGSize(width: 375, height: 667), CGSize(width: 402, height: 874), CGSize(width: 1032, height: 1376), CGSize(width: 1194, height: 834)]
        for size in sizes {
            for text in [DynamicTypeSize.large, .accessibility5] {
                let pages: [AnyView] = [AnyView(WelcomeView {}), AnyView(WelcomeStage(t: 2)), AnyView(WelcomeStage(t: 9)), AnyView(PathView {}), AnyView(PathSheet {}), AnyView(ModeAskView(done: { _ in })),
                                        AnyView(AskSheet(page: TrialNote.offer.page, go: {}, back: {}))]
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
            for t in [2.0, 4.6, 6.2, 7.4, 9] {
                try draw(WelcomeStage(t: t).frame(width: 393, height: 680), folder + "/" + language + "-welcome-\(t).png")
            }
            let sizes: [(String, DynamicTypeSize)] = [("standard", .large), ("big", .xxxLarge), ("huge", .accessibility3), ("biggest", .accessibility5)]
            for (name, size) in sizes {
                let path = PathContent(texts: texts, look: .small, moving: false).padding(.horizontal, 22).padding(.bottom, 20)
                try draw(path.frame(width: 393).dynamicTypeSize(size), folder + "/" + language + "-path-" + name + ".png")
                let long = PathContent(texts: PathTexts(zero: "Rp 0", full: "Rp 1.590.000"), look: .small, moving: false).padding(.horizontal, 22).padding(.bottom, 20)
                try draw(long.frame(width: 375).dynamicTypeSize(size), folder + "/" + language + "-long-" + name + ".png")
                let words = PathContent(texts: PathTexts(), look: .small, moving: false).padding(.horizontal, 22).padding(.bottom, 20)
                try draw(words.frame(width: 375).dynamicTypeSize(size), folder + "/" + language + "-offline-" + name + ".png")
                let offer = AskContent(page: TrialNote.offer.page, moving: false).frame(width: 393)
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
