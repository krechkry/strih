import XCTest
@testable import Bombocut

/// The Helper's search and knowledge (made by tools/helper-kb.py; CI also checks it against the code).
@MainActor
final class HelperTests: XCTestCase {
    func testKnowledgeLoads() {
        let e = HelperKnowledge.entries
        XCTAssertGreaterThan(e.count, 50)
        XCTAssertTrue(e.contains { $0.id == "tool.Speed" && $0.context == "clip" })
        XCTAssertTrue(e.allSatisfy { !$0.text.cs.isEmpty || $0.kind == "tool" })
    }

    func testCzechEndingsAndAccents() {
        XCTAssertEqual(HelperSearch.match("zpomalit", "zpomaleni"), 1)
        XCTAssertEqual(HelperSearch.match("titulk", "titulky"), 2)
        XCTAssertEqual(HelperSearch.words("Jak přidám TITULKY?"), ["pridam", "titulky"])
    }

    func testGuidesSearch() {
        XCTAssertEqual(HelperGuides.search("titulky").first?.id, "captions")
        XCTAssertEqual(HelperGuides.search("jak zpomalit video").first?.id, "speed")
        XCTAssertEqual(HelperGuides.search("hudba").first?.id, "music")
        XCTAssertEqual(HelperGuides.search("").count, HelperGuides.all.count)
    }

    func testUnknownSaysNothing() {
        XCTAssertTrue(HelperGuides.search("pizza").isEmpty)
        XCTAssertTrue(HelperKnowledge.search("pizza").isEmpty)
    }

    func testKnowledgeSearchFindsTools() {
        XCTAssertTrue(HelperKnowledge.search("stabilize").contains { $0.id == "tool.Stabilize" })
        XCTAssertTrue(HelperKnowledge.search("stabilizace").contains { $0.id == "tool.Stabilize" })
        XCTAssertTrue(HelperKnowledge.search("chroma key").contains { $0.kind == "tip" })
    }

    func testShowMeGuideGoesThroughTheRightBar() {
        guard let e = HelperKnowledge.entries.first(where: { $0.id == "tool.Fades" }), let g = e.guide else {
            return XCTFail("no Fades")
        }
        XCTAssertEqual(g.steps.first?.until, HelperAnchor.editorTimeline)
        XCTAssertEqual(g.steps[1].until, "tool.Fades")
        XCTAssertEqual(g.steps.last?.anchor, "tool.Fades")
    }

    // MARK: Questions in own words (block 03)

    private let speedNote = HelperSnippet(id: "tool.Speed", text: "Speed", anchor: "tool.Speed")

    func testModelIdsThatDontExistAreDropped() {
        let r = HelperReply(found: true, sources: ["tool.Speed", "tool.Nope"], answer: "Select a clip and tap Speed.",
                            show: "guide.nope", anchors: ["tool.Nope", "tool.Speed"])
        let a = HelperAsk.resolve(r, question: "slow motion?", snippets: [speedNote])
        XCTAssertTrue(a.known)
        XCTAssertEqual(a.guide?.steps.last?.anchor, "tool.Speed")
        XCTAssertFalse(a.guide?.steps.contains { $0.anchor == "tool.Nope" } ?? true)
    }

    func testAnswerNotFromTheNotesIsDontKnow() {
        let made = HelperReply(found: true, sources: ["made.up"], answer: "Tap the magic button.", show: "", anchors: ["tool.Magic"])
        let a = HelperAsk.resolve(made, question: "magic?", snippets: [speedNote])
        XCTAssertFalse(a.known)
        XCTAssertNil(a.guide)
        let none = HelperReply(found: false, sources: ["tool.Speed"], answer: "No idea", show: "tool.Speed", anchors: [])
        XCTAssertFalse(HelperAsk.resolve(none, question: "?", snippets: [speedNote]).known)
    }

    func testModelPicksAGuide() {
        let notes = HelperAsk.snippets("slow motion")
        XCTAssertTrue(notes.contains { $0.id == "guide.speed" })
        let r = HelperReply(found: true, sources: ["guide.speed"], answer: "Use Speed.", show: "guide.speed", anchors: [])
        XCTAssertEqual(HelperAsk.resolve(r, question: "slow motion", snippets: notes).guide?.id, "speed")
    }

    func testSnippetsOnlyFromTheHelp() {
        XCTAssertTrue(HelperAsk.snippets("pizza").isEmpty)
        let ids = Set(HelperKnowledge.entries.map(\.id)).union(HelperGuides.all.map { "guide." + $0.id })
        XCTAssertTrue(HelperAsk.snippets("my clip is shaky, how do I fix it and save the video").allSatisfy { ids.contains($0.id) })
        XCTAssertLessThanOrEqual(HelperAsk.snippets("add music text captions speed export").count, 7)
    }

    func testPreparedAnswers() {
        XCTAssertEqual(HelperAsk.prepared("jak přidám titulky").guide?.id, "captions")
        XCTAssertEqual(HelperAsk.prepared("stabilizace").guide?.steps.last?.anchor, "tool.Stabilize")
        let unknown = HelperAsk.prepared("pizza")
        XCTAssertFalse(unknown.known)
        XCTAssertNil(unknown.guide)
    }

    func testNoLongDashes() {
        XCTAssertEqual(HelperAsk.clean(" Tap Speed \u{2014} then pick one. "), "Tap Speed, then pick one.")
    }

    // MARK: Voice (block 04)

    func testVoiceLocale() {
        XCTAssertEqual(HelperVoiceRules.locale("cs", region: "US").identifier(.bcp47), "cs-CZ")
        XCTAssertEqual(HelperVoiceRules.locale("en", region: "GB").identifier(.bcp47), "en-GB")
        // a Czech phone with the app in English listens as US English
        XCTAssertEqual(HelperVoiceRules.locale("en", region: "CZ").identifier(.bcp47), "en-US")
        XCTAssertEqual(HelperVoiceRules.locale("en", region: nil).identifier(.bcp47), "en-US")
    }

    func testMicShowsOnlyWhenItCanListenOffline() {
        typealias R = HelperVoiceRules
        XCTAssertEqual(R.ear(analyzerInstalled: true, analyzerSupported: true, classicOnDevice: true, voiceoverOpen: false, denied: false), .analyzer)
        XCTAssertEqual(R.ear(analyzerInstalled: false, analyzerSupported: true, classicOnDevice: true, voiceoverOpen: false, denied: false), .classic)
        XCTAssertEqual(R.ear(analyzerInstalled: false, analyzerSupported: true, classicOnDevice: false, voiceoverOpen: false, denied: false), .analyzerAfterDownload)
        // a language without offline recognition: no mic
        XCTAssertEqual(R.ear(analyzerInstalled: false, analyzerSupported: false, classicOnDevice: false, voiceoverOpen: false, denied: false), .none)
        // recording a voiceover owns the mic; no permission: no mic either
        XCTAssertEqual(R.ear(analyzerInstalled: true, analyzerSupported: true, classicOnDevice: true, voiceoverOpen: true, denied: false), .none)
        XCTAssertEqual(R.ear(analyzerInstalled: true, analyzerSupported: true, classicOnDevice: true, voiceoverOpen: false, denied: true), .none)
    }

    func testListeningStopsAfterAPause() {
        typealias R = HelperVoiceRules
        XCTAssertFalse(R.shouldStop(heard: "how do I", sinceChange: 0.5, total: 3))
        XCTAssertTrue(R.shouldStop(heard: "how do I add music", sinceChange: 2, total: 4))
        XCTAssertFalse(R.shouldStop(heard: " ", sinceChange: 5, total: 5))
        XCTAssertTrue(R.shouldStop(heard: "", sinceChange: 9, total: 9))
        XCTAssertTrue(R.shouldStop(heard: "and then", sinceChange: 0.2, total: 31))
    }

    func testWhatGetsReadOut() {
        var a = HelperAnswer(question: "titulky", title: "Přidat titulky", text: "Ukážu ti to \u{2014} krok po kroku.\nTady.")
        XCTAssertEqual(HelperVoiceRules.spoken(a), "Přidat titulky. Ukážu ti to, krok po kroku. Tady.")
        a.thinking = true
        XCTAssertNil(HelperVoiceRules.spoken(a))
        XCTAssertEqual(HelperVoiceRules.spoken(HelperAnswer(question: "?", title: "Speed:", text: "Select a clip.")), "Speed: Select a clip.")
    }

    func testBestVoice() {
        typealias V = HelperVoiceRules.Voice
        let voices = [V(id: "zuzana", language: "cs-CZ", quality: 1), V(id: "zuzana+", language: "cs-CZ", quality: 2),
                      V(id: "daniel", language: "en-GB", quality: 1), V(id: "ava", language: "en-US", quality: 3),
                      V(id: "bells", language: "en-US", quality: 3, novelty: true)]
        XCTAssertEqual(HelperVoiceRules.bestVoice(voices, for: Locale(identifier: "cs-CZ")), "zuzana+")
        XCTAssertEqual(HelperVoiceRules.bestVoice(voices, for: Locale(identifier: "en-GB")), "daniel")
        XCTAssertEqual(HelperVoiceRules.bestVoice(voices, for: Locale(identifier: "en-US")), "ava")
        XCTAssertNil(HelperVoiceRules.bestVoice(voices, for: Locale(identifier: "de-DE")))
    }

    // MARK: Guides that teach and don't break (block 05)

    func testSmallButtonsCountAsOnScreen() {
        let screen = CGRect(x: 0, y: 0, width: 390, height: 844)
        // Export at the top right is only 28 points tall: it's on screen (it used to say "swipe the tools")
        let export = CGRect(x: 320, y: 70, width: 60, height: 28)
        XCTAssertEqual(HelperFlow.visiblePart(of: export, on: screen, tool: false), export)
        // a tool scrolled mostly out of the bar isn't
        XCTAssertNil(HelperFlow.visiblePart(of: CGRect(x: 360, y: 780, width: 66, height: 60), on: screen, tool: true))
        // a long timeline counts where it's on screen
        XCTAssertEqual(HelperFlow.visiblePart(of: CGRect(x: -500, y: 600, width: 2000, height: 60), on: screen, tool: false)?.width, 390)
    }

    private func guide(_ id: String) -> HelperGuide { HelperGuides.all.first { $0.id == id }! }

    func testStepsWithSomethingToDoHaveNoNext() {
        for g in HelperGuides.all {
            for s in g.steps where s.anchor?.hasPrefix("tool.") == true {
                XCTAssertTrue(s.waits, "\(g.id): tapping \(s.anchor!) should move the guide on")
            }
        }
        let tour = guide("tour").steps
        XCTAssertFalse(tour.first { $0.anchor == HelperAnchor.editorPreview }!.waits)
        XCTAssertFalse(tour.first { $0.anchor == HelperAnchor.editorExport }!.waits, "the tour only shows Export")
        XCTAssertTrue(tour.first { $0.anchor == HelperAnchor.editorPlay }!.waits)
        XCTAssertTrue(guide("export").steps.last!.waits)
    }

    func testNewProjectWithPhotosOrFiles() {
        let first = guide("newProject").steps[0]
        XCTAssertEqual(Set(first.tapTargets), [HelperAnchor.homePhotos, HelperAnchor.homeFiles])
        XCTAssertEqual(guide("newProject").steps.last?.until, HelperAnchor.editorTimeline)
        // the project got made another way (a shared project, the editor already open): no getting stuck
        let steps = guide("newProject").steps
        let editor: Set<String> = [HelperAnchor.editorTimeline]
        XCTAssertEqual(HelperFlow.check(steps, at: 0, sees: editor.contains, tapped: false, pointable: false, aheadAtStart: false), .done)
        // started from the editor: it says where to go instead of finishing by itself
        XCTAssertEqual(HelperFlow.check(steps, at: 0, sees: editor.contains, tapped: false, pointable: false, aheadAtStart: true), .stay)
    }

    func testSelectingAClipPointsAtTheClips() {
        XCTAssertEqual(HelperStep.selectClip.anchor, HelperAnchor.editorClips)
        XCTAssertEqual(HelperStep.select("layer", until: "tool.Animation")?.anchor, HelperAnchor.editorLayers)
    }

    func testTappingTheToolMovesOn() {
        let steps = guide("captions").steps
        // in the editor with nothing selected: straight to Captions
        let seen: Set<String> = [HelperAnchor.editorTimeline, "tool.Text", "tool.Captions"]
        let i = HelperFlow.catchUp(steps, from: 0, sees: seen.contains)
        XCTAssertEqual(steps[i].anchor, "tool.Captions")
        XCTAssertEqual(HelperFlow.check(steps, at: i, sees: seen.contains, tapped: false, pointable: true), .stay)
        XCTAssertEqual(HelperFlow.check(steps, at: i, sees: seen.contains, tapped: true, pointable: true), .done)
    }

    func testSelectingMovesOnByItself() {
        let steps = guide("filters").steps
        let before: Set<String> = [HelperAnchor.editorTimeline, "tool.Text"]
        XCTAssertEqual(HelperFlow.catchUp(steps, from: 0, sees: before.contains), 1)
        let after: Set<String> = [HelperAnchor.editorTimeline, "tool.Filters"]
        XCTAssertEqual(HelperFlow.check(steps, at: 1, sees: after.contains, tapped: false, pointable: true), .done)
    }

    func testUndoneStepGoesBack() {
        let steps = guide("filters").steps
        // on "tap Filters", the user let go of the clip: back to "tap a clip"
        let deselected: Set<String> = [HelperAnchor.editorTimeline, "tool.Text"]
        XCTAssertEqual(HelperFlow.check(steps, at: 2, sees: deselected.contains, tapped: false, pointable: false), .back(1))
        // left the editor altogether: back to opening a project
        XCTAssertEqual(HelperFlow.check(steps, at: 2, sees: { _ in false }, tapped: false, pointable: false), .back(0))
        // a tool still there but scrolled away doesn't undo anything
        let selected: Set<String> = [HelperAnchor.editorTimeline, "tool.Filters"]
        XCTAssertEqual(HelperFlow.check(steps, at: 2, sees: selected.contains, tapped: false, pointable: false), .stay)
    }

    func testNotesTellTheTruth() {
        typealias F = HelperFlow
        let text = guide("text").steps.last!
        // typing (a new text, naming a project): wait, don't send the user anywhere
        XCTAssertEqual(F.missingNote(for: text, on: .init(editor: true, keyboard: true)), "Finish typing first, I'll wait right here.")
        // Text isn't an Advanced-only tool: never say it is
        let basic = F.missingNote(for: text, on: .init(editor: true, pro: false))
        XCTAssertFalse(basic.contains("Advanced"))
        XCTAssertEqual(basic, "Tap an empty spot on the timeline first, so nothing is selected.")
        // home screen controls from the editor, editor controls from home
        let photos = guide("newProject").steps[0]
        XCTAssertTrue(F.missingNote(for: photos, on: .init(editor: true)).contains("home screen"))
        XCTAssertEqual(F.missingNote(for: text, on: .init(editor: false)), "That's in the editor: open a project first.")
        XCTAssertEqual(F.missingNote(for: text, on: .init(editor: true, underAnotherScreen: true)), "Close this screen first, then I'll carry on.")
    }

    func testEveryNoteIsTranslated() {
        guard let path = Bundle.main.path(forResource: "cs", ofType: "lproj"), let cs = Bundle(path: path) else {
            return XCTFail("no Czech in the app")
        }
        let screens: [F.Screen] = [.init(editor: true, keyboard: true), .init(editor: true, underAnotherScreen: true),
                                   .init(editor: false), .init(editor: true, pro: false), .init(editor: true)]
        for g in HelperGuides.all {
            for s in g.steps {
                XCTAssertNotEqual(cs.localizedString(forKey: s.text, value: "??", table: nil), "??", s.text)
                for sc in screens {
                    let n = F.missingNote(for: s, on: sc)
                    XCTAssertNotEqual(cs.localizedString(forKey: n, value: "??", table: nil), "??", n)
                }
            }
        }
    }

    // MARK: First launch and opening screens (block 06)

    func testWelcomeTourIsShortAndSkippable() {
        let g = guide("welcome")
        XCTAssertTrue(g.skippable)
        XCTAssertLessThanOrEqual(g.steps.count, 6)
        // only looking: every step has Next, nothing waits for a tap
        XCTAssertTrue(g.steps.allSatisfy { !$0.waits })
        // home screen only, and it points at Storage and Settings
        XCTAssertTrue(g.steps.allSatisfy { $0.anchor?.hasPrefix("home.") == true })
        XCTAssertTrue(g.steps.contains { $0.anchor == HelperAnchor.homeStorage })
        XCTAssertTrue(g.steps.contains { $0.anchor == HelperAnchor.homeSettings })
        XCTAssertEqual(HelperWelcome.guide, g.id)
        XCTAssertEqual(HelperGuides.search("prohlidka domovske obrazovky").first?.id, "welcome")
    }

    func testWelcomeComesOnce() {
        let d = UserDefaults.standard
        let before = d.object(forKey: HelperWelcome.key)
        defer { d.set(before, forKey: HelperWelcome.key) }
        HelperWelcome.reset()
        XCTAssertTrue(HelperWelcome.due)
        HelperWelcome.done()
        XCTAssertFalse(HelperWelcome.due)
    }

    func testOptionalStepWithNothingToShowIsSkipped() {
        let g = guide("welcome")
        // no projects yet: the project list step goes by quietly
        let i = g.steps.firstIndex { $0.anchor == HelperAnchor.homeProjects }!
        XCTAssertEqual(F.catchUp(g.steps, from: i, sees: { $0 != HelperAnchor.homeProjects }), i + 1)
        XCTAssertEqual(F.catchUp(g.steps, from: i, sees: { _ in true }), i)
        // a normal step whose control isn't here is not skipped (the card says where it is)
        let split = guide("split").steps
        XCTAssertEqual(F.catchUp(split, from: 3, sees: { _ in false }), 3)
    }

    func testHelperOpensTheStepsScreen() {
        let export = guide("export").steps[1]
        XCTAssertEqual(export.go, .export)
        XCTAssertEqual(F.way(for: export, on: .init(editor: true)), .export)
        // not before the ball has shown the button for a moment, not twice, not when it isn't there
        XCTAssertFalse(F.opensNow(export, on: .init(editor: true), pointing: true, waited: 0.5, already: false))
        XCTAssertTrue(F.opensNow(export, on: .init(editor: true), pointing: true, waited: 2.1, already: false))
        XCTAssertFalse(F.opensNow(export, on: .init(editor: true), pointing: true, waited: 5, already: true))
        XCTAssertFalse(F.opensNow(export, on: .init(editor: true), pointing: false, waited: 5, already: false))
        // never while typing or with another screen open
        XCTAssertNil(F.way(for: export, on: .init(editor: true, keyboard: true)))
        XCTAssertNil(F.way(for: export, on: .init(editor: true, underAnotherScreen: true)))

        let settings = guide("settings").steps[0]
        XCTAssertEqual(F.way(for: settings, on: .init(editor: false)), .settings)
        // Settings live on the home screen: from the editor the Helper goes home first, by button, not by itself
        XCTAssertEqual(F.way(for: settings, on: .init(editor: true)), .home)
        XCTAssertFalse(F.opensNow(settings, on: .init(editor: true), pointing: true, waited: 5, already: false))
        XCTAssertEqual(F.way(for: guide("storage").steps[0], on: .init(editor: false)), .storage)

        // home screen steps from the editor: "Take me there" goes home
        XCTAssertEqual(F.way(for: guide("newProject").steps[0], on: .init(editor: true)), .home)
        // editor steps without a screen of their own: nothing to open
        XCTAssertNil(F.way(for: guide("split").steps[3], on: .init(editor: true)))
        XCTAssertNil(F.way(for: guide("split").steps[3], on: .init(editor: false)))
    }

    func testOpeningIsNeverAnEdit() {
        // every screen a guide opens is one that its own button opens; panels only from their tool
        for g in HelperGuides.all {
            for s in g.steps {
                guard let go = s.go else { continue }
                switch go {
                case .panel(let name, let tool):
                    XCTAssertNotNil(EditorSheet(rawValue: name), name)
                    XCTAssertEqual(s.anchor, HelperAnchor.tool(tool))
                    XCTAssertNotNil(s.until, "a panel step moves on when the panel is open")
                case .export: XCTAssertEqual(s.anchor, HelperAnchor.editorExport)
                case .settings: XCTAssertEqual(s.anchor, HelperAnchor.homeSettings)
                case .storage: XCTAssertEqual(s.anchor, HelperAnchor.homeStorage)
                case .home: XCTFail("going home is only a button")
                }
                // what it opens shows up: the step is done then
                XCTAssertNotNil(s.until, s.text)
            }
        }
    }

    func testSheetAnchors() {
        XCTAssertTrue(HelperAnchor.onSheet(HelperAnchor.settingsMode))
        XCTAssertTrue(HelperAnchor.onSheet(HelperAnchor.exportStart))
        XCTAssertFalse(HelperAnchor.onSheet(HelperAnchor.homeSettings))
        XCTAssertFalse(HelperAnchor.onSheet(HelperAnchor.editorExport))
        // inside Settings from the editor: home first; inside Export from home: open a project
        let mode = guide("settings").steps[1]
        XCTAssertTrue(F.missingNote(for: mode, on: .init(editor: true)).contains("home screen"))
        let start = guide("export").steps[2]
        XCTAssertEqual(F.missingNote(for: start, on: .init(editor: false)), "That's in the editor: open a project first.")
    }

    private typealias F = HelperFlow
    // MARK: The ball acts out gestures (block 07)

    private func guideStep(_ id: String, _ text: String) -> HelperStep? {
        HelperGuides.all.first { $0.id == id }?.steps.first { $0.text.hasPrefix(text) }
    }

    func testStepsGetTheirGesture() {
        // a step done on its control is a tap by default, a step that only shows has none
        XCTAssertEqual(HelperStep.selectClip.hint, .tap)
        XCTAssertEqual(guideStep("speed", "Tap Speed")?.hint, .tap)
        XCTAssertNil(guideStep("tour", "This is your video")?.hint)
        XCTAssertNil(guideStep("newProject", "Pick your clips")?.hint)   // nothing to point at
        XCTAssertEqual(guideStep("split", "Swipe the timeline")?.hint, .swipe)
        XCTAssertEqual(guideStep("text", "Swipe the timeline")?.hint, .swipe)
        XCTAssertEqual(guideStep("tour", "Your clips")?.hint, .swipe)
        XCTAssertEqual(guideStep("tour", "Pinch")?.hint, .pinch)
        XCTAssertEqual(guideStep("welcome", "Your projects")?.hint, .hold)
        // gesture steps you only look at still have Next
        XCTAssertFalse(guideStep("tour", "Pinch")?.waits ?? true)
    }

    func testWhatTheBallActsOut() {
        let pinch = guideStep("tour", "Pinch")!
        XCTAssertEqual(HelperMime.gesture(for: pinch, offscreen: false, done: false), .pinch)
        XCTAssertNil(HelperMime.gesture(for: pinch, offscreen: false, done: true))   // the user did it
        // a tool further along the bar: a swipe on the tools
        XCTAssertEqual(HelperMime.gesture(for: guideStep("speed", "Tap Speed")!, offscreen: true, done: false), .swipe)
        XCTAssertNil(HelperMime.gesture(for: guideStep("tour", "This is your video")!, offscreen: false, done: false))
    }

    func testSwipeGoesRightToLeftThenLiftsBack() {
        let m = HelperMime.self
        XCTAssertEqual(m.pose(.swipe, at: -0.5), HelperMimePose())   // still flying there
        XCTAssertEqual(m.pose(.swipe, at: 0.1).along, 0)
        let mid = m.pose(.swipe, at: 0.85)
        XCTAssertGreaterThan(mid.along, 0.2); XCTAssertLessThan(mid.along, 0.8); XCTAssertEqual(mid.lift, 0)
        XCTAssertEqual(m.pose(.swipe, at: 1.4).along, 1)
        XCTAssertEqual(m.pose(.swipe, at: 2.0).lift, 1)   // back in the air, not swiping back
        XCTAssertEqual(m.pose(.swipe, at: 2.4).lift, 0)
        // it repeats
        XCTAssertEqual(m.pose(.swipe, at: 0.85 + m.cycle(.swipe)).along, mid.along, accuracy: 0.001)
        // slides smoothly forward, never back while touching
        var last: CGFloat = -1
        for i in 0...27 {
            let p = m.pose(.swipe, at: 0.35 + Double(i) * 0.037)
            XCTAssertGreaterThanOrEqual(p.along, last); last = p.along
        }
    }

    func testPinchSplitsApartAndBack() {
        let m = HelperMime.self
        XCTAssertEqual(m.pose(.pinch, at: 0.2).split, 0)
        XCTAssertGreaterThan(m.pose(.pinch, at: 1.0).split, 0.2)
        XCTAssertEqual(m.pose(.pinch, at: 1.8).split, 1)
        XCTAssertLessThan(m.pose(.pinch, at: 2.5).split, 1)
        XCTAssertEqual(m.pose(.pinch, at: 3.0).split, 0)
    }

    func testHoldPressesLongerThanTap() {
        func pressed(_ g: HelperGesture) -> Double {
            let n = 1000
            let c = HelperMime.cycle(g)
            return (0..<n).reduce(0.0) { $0 + Double(HelperMime.pose(g, at: c * Double($1) / Double(n)).press) * c / Double(n) }
        }
        XCTAssertGreaterThan(pressed(.tap), 0.1); XCTAssertLessThan(pressed(.tap), 0.3)
        XCTAssertGreaterThan(pressed(.hold), 0.9)
    }
}
