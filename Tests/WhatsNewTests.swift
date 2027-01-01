import XCTest
import SwiftUI
@testable import Bombocut

/// The NEW labels in the editor (iOS 1.5.2 48): who sees which, when they go away, and where the arrow points.
@MainActor
final class WhatsNewTests: XCTestCase {
    private var suite = ""
    private var defaults = UserDefaults()

    private let releases = [
        WhatsNew.Release(version: "3", things: [.tool("Speed")]),
        WhatsNew.Release(version: "2", things: [.tool("Effects"), .effect(.wiggle)]),
        WhatsNew.Release(version: "1", things: [.tool("Sound library")]),
    ]

    override func setUp() async throws {
        suite = "WhatsNewTests." + UUID().uuidString
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    /// One launch of the app that gets to the editor.
    @discardableResult
    private func launch(_ version: String, on: Bool = true) -> WhatsNew {
        let w = WhatsNew(version: version, releases: releases, on: on, defaults: defaults)
        w.editorOpened()
        return w
    }

    // MARK: who sees what

    func testAnUpdateShowsOnlyItsOwnNews() {
        defaults.set(true, forKey: "onboarded")
        XCTAssertEqual(launch("2").showing, [.tool("Effects"), .effect(.wiggle)])
    }

    /// Told apart by the hello of the first launch, the same as everywhere else.
    func testANewcomerAlsoGetsTheUpdateBefore() {
        FirstRun.finish(defaults)
        for _ in 1...3 {
            XCTAssertEqual(launch("2").showing, [.tool("Effects"), .effect(.wiggle), .tool("Sound library")])
        }
        XCTAssertEqual(launch("2").showing, [])
    }

    /// The oldest version in the list has nothing before it.
    func testANewcomerInTheOldestVersion() {
        FirstRun.finish(defaults)
        XCTAssertEqual(launch("1").showing, [.tool("Sound library")])
    }

    func testNothingBeforeTheEditorOpens() {
        XCTAssertEqual(WhatsNew(version: "2", releases: releases, defaults: defaults).showing, [])
        XCTAssertNil(defaults.string(forKey: WhatsNew.versionKey))
    }

    // MARK: going away

    func testATapTakesAwayOnlyThatLabelForGood() {
        let first = launch("2")
        first.tapped(.tool("Effects"))
        XCTAssertEqual(first.showing, [.effect(.wiggle)])
        XCTAssertEqual(launch("2").showing, [.effect(.wiggle)])
        // something without a label changes nothing
        first.tapped(.tool("Split"))
        XCTAssertEqual(defaults.stringArray(forKey: WhatsNew.tappedKey), ["tool.Effects"])
    }

    func testTheFourthLaunchShowsNothing() {
        for _ in 1...3 { XCTAssertFalse(launch("2").showing.isEmpty) }
        for _ in 4...6 { XCTAssertTrue(launch("2").showing.isEmpty) }
    }

    /// Going in and out of projects is still one launch.
    func testOneLaunchCountsOnce() {
        let w = launch("2")
        for _ in 1...10 { w.editorOpened() }
        XCTAssertFalse(w.showing.isEmpty)
        XCTAssertEqual(defaults.integer(forKey: WhatsNew.launchesKey), 1)
    }

    // MARK: the next version

    func testTheNextVersionStartsOver() {
        FirstRun.finish(defaults)
        for _ in 1...4 { launch("2").tapped(.effect(.wiggle)) }
        // no newcomer any more: only what the update brought
        for _ in 1...3 { XCTAssertEqual(launch("3").showing, [.tool("Speed")]) }
        XCTAssertEqual(launch("3").showing, [])
    }

    /// The same feature in the news again gets its label again.
    func testATapDoesNotCountForTheNextVersion() {
        launch("2").tapped(.tool("Effects"))
        let next = [WhatsNew.Release(version: "3", things: [.tool("Effects")])] + releases.dropFirst()
        let w = WhatsNew(version: "3", releases: next, defaults: defaults)
        w.editorOpened()
        XCTAssertEqual(w.showing, [.tool("Effects")])
    }

    func testAVersionWithoutNewsShowsNothing() {
        FirstRun.finish(defaults)
        XCTAssertEqual(launch("2.1").showing, [])
        XCTAssertEqual(launch("3").showing, [.tool("Speed")])
    }

    func testTurnedOff() {
        XCTAssertEqual(launch("2", on: false).showing, [])
        XCTAssertNil(defaults.string(forKey: WhatsNew.versionKey))
    }

    // MARK: Bombo

    func testNoLabelsInThePracticeProjectOrInAGuide() {
        let showing: Set<NewThing> = [.tool("Effects")]
        XCTAssertTrue(NewLabels.shows(.tool("Effects"), showing: showing, practice: false, guide: false))
        XCTAssertFalse(NewLabels.shows(.tool("Effects"), showing: showing, practice: true, guide: false))
        XCTAssertFalse(NewLabels.shows(.tool("Effects"), showing: showing, practice: false, guide: true))
        XCTAssertFalse(NewLabels.shows(.tool("GIFs"), showing: showing, practice: false, guide: false))
    }

    // MARK: the arrow

    func testTheArrowGoesToTheNearestNewToolFurtherRight() {
        let gifs = { NewToolSpot(tool: "GIFs", side: $0) }, sounds = { NewToolSpot(tool: "Sound library", side: $0) }
        XCTAssertEqual(NewToolSpot.arrow([gifs(.right), sounds(.right)]), "GIFs")
        XCTAssertEqual(NewToolSpot.arrow([gifs(.left), sounds(.right)]), "Sound library")
        XCTAssertNil(NewToolSpot.arrow([gifs(.inView), sounds(.right)]))
        XCTAssertNil(NewToolSpot.arrow([gifs(.left), sounds(.left)]))
        XCTAssertNil(NewToolSpot.arrow([]))
    }

    func testWhereAToolIs() {
        XCTAssertEqual(NewToolSpot.side(width: 66, seen: -200...150), .inView)
        XCTAssertEqual(NewToolSpot.side(width: 66, seen: -300...30), .right)
        XCTAssertEqual(NewToolSpot.side(width: 66, seen: -300 ... -80), .right)
        XCTAssertEqual(NewToolSpot.side(width: 66, seen: 60...400), .left)
        // the last tool of the bar can be reached: there are 10 points after it
        XCTAssertEqual(NewToolSpot.side(width: 66, seen: -300...76), .inView)
    }

    // MARK: the real list

    func testTheListPointsAtRealFeatures() {
        let bar: Set = ["Split", "Adjustment", "Text", "Group", "Overlay", "GIFs", "Add sound", "Sound library", "Voiceover",
                        "Auto Mix", "BPM", "Captions", "Remove silence", "Aspect", "Background", "Effects",
                        // of a selected clip
                        "Stabilize", "Audio FX", "Adjust"]
        XCTAssertEqual(Set(WhatsNew.releases.map(\.version)).count, WhatsNew.releases.count)
        for r in WhatsNew.releases {
            XCTAssertFalse(r.things.isEmpty, r.version)
            XCTAssertLessThanOrEqual(r.things.count, 11, "\(r.version): too much news at once")
            XCTAssertEqual(Set(r.things.map(\.id)).count, r.things.count, r.version)
            for t in r.things {
                switch t {
                case .tool(let label): XCTAssertTrue(bar.contains(label), label)
                case .effect(let kind): XCTAssertTrue(FXKind.library.contains(kind), kind.rawValue)
                case .gifs(let shelf): XCTAssertTrue(GifLibrary.categories.contains { $0.id == shelf }, shelf)
                // these are inside the panel, so the tool that opens it needs the label too
                case .adjust(let name):
                    XCTAssertTrue(["Basic", "Advanced", "Effects", "Curves", "HSL", "Wheels"].contains(name), name)
                    XCTAssertTrue(r.things.contains(.tool("Adjust")), r.version)
                case .background(let kind):
                    XCTAssertNotEqual(kind, .color, "a plain color has always been there")
                    XCTAssertTrue(r.things.contains(.tool("Background")), r.version)
                }
            }
        }
        XCTAssertEqual(WhatsNew.things("1.5.2", newcomer: false, in: WhatsNew.releases).count, 7)
        XCTAssertEqual(WhatsNew.things("1.5.2", newcomer: true, in: WhatsNew.releases).count, 12)
        XCTAssertEqual(WhatsNew.things("1.6", newcomer: false, in: WhatsNew.releases), [
            .tool("Stabilize"), .tool("Audio FX"),
            .tool("Adjust"), .adjust("Advanced"), .adjust("Wheels"),
            .tool("Effects"), .effect(.fisheye), .effect(.lensDistortion),
            .tool("Background"), .background(.blur), .background(.glow),
        ])
        XCTAssertEqual(WhatsNew.things("1.6", newcomer: true, in: WhatsNew.releases).count, 18)
        XCTAssertTrue(WhatsNew.things("1.5.1", newcomer: true, in: WhatsNew.releases).isEmpty)
    }

    /// The color wheels are two taps deep: each step has a label of its own and loses it with its own tap.
    func testTheWayToTheColorWheels() {
        let w = WhatsNew(version: "1.6", defaults: defaults)
        w.editorOpened()
        let way: [NewThing] = [.tool("Adjust"), .adjust("Advanced"), .adjust("Wheels")]
        for (i, step) in way.enumerated() {
            XCTAssertEqual(way.filter { w.showing.contains($0) }, Array(way[i...]))
            w.tapped(step)
        }
        XCTAssertTrue(w.showing.contains(.tool("Stabilize")))
        // the tab in Adjust is not the tool of the same name
        XCTAssertNotEqual(NewThing.adjust("Effects").id, NewThing.tool("Effects").id)
        XCTAssertEqual(Set(defaults.stringArray(forKey: WhatsNew.tappedKey) ?? []), ["tool.Adjust", "adjust.Advanced", "adjust.Wheels"])
    }

    /// Background: each of the two new kinds loses its label on its own, a plain color has none.
    func testTheNewBackgrounds() {
        let w = WhatsNew(version: "1.6", defaults: defaults)
        w.editorOpened()
        w.tapped(.tool("Background"))
        w.tapped(.background(.color))
        XCTAssertTrue(w.showing.isSuperset(of: [.background(.blur), .background(.glow)]))
        w.tapped(.background(.glow))
        XCTAssertTrue(w.showing.contains(.background(.blur)))
        XCTAssertFalse(w.showing.contains(.background(.glow)))
        XCTAssertEqual(defaults.stringArray(forKey: WhatsNew.tappedKey), ["tool.Background", "background.glow"])
    }

    func testWhatVoiceOverSays() {
        XCTAssertEqual(NewLabel.spoken("Wheels", new: false), loc("Wheels"))
        XCTAssertEqual(NewLabel.spoken("Wheels", new: true), loc("Wheels") + ", " + loc("NEW").lowercased())
    }

    /// The label fits next to the icon and in a tile, in both languages.
    func testTheLabelIsSmall() throws {
        let size = UIHostingController(rootView: NewLabel()).sizeThatFits(in: CGSize(width: 300, height: 300))
        XCTAssertLessThan(size.width, 40)
        XCTAssertLessThan(size.height, 16)
        let app = Bundle(for: EditorModel.self)
        let cs = try XCTUnwrap(Bundle(path: try XCTUnwrap(app.path(forResource: "cs", ofType: "lproj"))))
        XCTAssertEqual(cs.localizedString(forKey: "NEW", value: nil, table: nil), "NOVÉ")
        XCTAssertEqual(cs.localizedString(forKey: "Show what's new", value: nil, table: nil), "Ukázat novinku")
    }
}
