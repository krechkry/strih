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
        XCTAssertEqual(HelperGuides.search("hudba").first?.id, "sound")
        XCTAssertEqual(HelperGuides.search("rozdelit klip").first?.id, "cutting")
        XCTAssertEqual(HelperGuides.search("trimovani").first?.id, "cutting")
        XCTAssertEqual(HelperGuides.search("").count, HelperGuides.all.count)
    }

    func testUnknownSaysNothing() {
        XCTAssertTrue(HelperGuides.search("pizza").isEmpty)
        XCTAssertTrue(HelperKnowledge.search("pizza").isEmpty)
    }

    /// A Stack is called Group since 1.6. People still type the old name.
    func testGroupIsFoundByItsOldNameToo() throws {
        for q in ["stack", "group", "seskupit", "Stacks"] {
            XCTAssertTrue(HelperKnowledge.search(q).contains { $0.id == "tool.Stack" }, q)
        }
        XCTAssertEqual(HelperKnowledge.search("unstack").first?.id, "tool.Unstack")
        XCTAssertTrue(HelperKnowledge.search("skupina").contains { $0.id == "tool.Open stack" })
        let e = try XCTUnwrap(HelperKnowledge.entries.first { $0.id == "tool.Stack" })
        XCTAssertEqual(e.title?.en, "Group")
        XCTAssertEqual(e.title?.cs, "Seskupit")
        XCTAssertEqual(e.anchor, HelperAnchor.tool("Group"), "the button marks itself with the old anchor")
        XCTAssertEqual(e.guide?.steps.last?.arg, "Group", "and the guide says its new name")
        XCTAssertEqual(HelperAnchor.label("tool.Speed"), "Speed")
        // nothing calls it a Stack any more, but effects still stack
        for e in HelperKnowledge.entries where !["tool.Effects", "tool.Stack"].contains(e.id) {
            for t in [e.title?.en, e.title?.cs, e.text.en, e.text.cs, e.where?.en, e.where?.cs].compactMap({ $0 }) {
                XCTAssertFalse(t.localizedCaseInsensitiveContains("stack") && !t.contains("Stacked words"), t)
            }
        }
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
            for s in g.steps where s.anchor?.hasPrefix("tool.") == true && s.taps == nil {
                XCTAssertTrue(s.waits, "\(g.id): tapping \(s.anchor!) should move the guide on")
            }
            // a step that tells the user to tap something waits for that tap: no Next
            for s in g.steps where s.text.hasPrefix("Tap ") || s.text.hasPrefix("Now ") || s.text.contains(". Tap it")
                || s.text.hasSuffix("Tap it.") {
                XCTAssertTrue(s.waits, "\(g.id): \(s.text)")
            }
            // and one with a gesture to do moves on when it's done
            for s in g.steps where s.gesture == .swipe || s.gesture == .pinch || s.gesture == .hold {
                XCTAssertTrue(s.waits, "\(g.id): \(s.text)")
            }
        }
        let tour = guide("tour").steps
        XCTAssertFalse(tour.first { $0.anchor == HelperAnchor.editorPreview }!.waits)
        XCTAssertFalse(tour.first { $0.anchor == HelperAnchor.editorExport }!.waits, "the tour only shows Export")
        XCTAssertTrue(tour.first { $0.anchor == HelperAnchor.editorPlay }!.waits)
        XCTAssertTrue(guide("export").steps.last!.waits)
        // closing a screen is an action too: Done, never Next
        XCTAssertTrue(guide("storage").steps.last!.waits)
        XCTAssertTrue(guide("settings").steps.last!.waits)
    }

    // MARK: The lock and the screens (block 08)

    func testActionStepLetsOnlyItsControlThrough() {
        let play = guide("tour").steps.first { $0.anchor == HelperAnchor.editorPlay }!
        let button = CGRect(x: 180, y: 400, width: 40, height: 40)
        let lock = F.lock(for: play, target: .rect(button), paused: false, canLeadBack: false)
        XCTAssertFalse(F.catches(CGPoint(x: 200, y: 420), lock), "the control itself goes to the app")
        XCTAssertTrue(F.catches(CGPoint(x: 30, y: 700), lock), "anything else is caught")
        XCTAssertTrue(F.catches(CGPoint(x: 20, y: 300), lock), "the swipe back from the edge too")
        // a tap somewhere else changes nothing
        let steps = guide("tour").steps
        let i = steps.firstIndex { $0.anchor == HelperAnchor.editorPlay }!
        XCTAssertEqual(F.check(steps, at: i, sees: { _ in true }, tapped: false, pointable: true), .stay)
        XCTAssertEqual(F.check(steps, at: i, sees: { _ in true }, tapped: true, pointable: true), .done)
    }

    func testInfoStepCatchesEverything() {
        let preview = guide("tour").steps.first { $0.anchor == HelperAnchor.editorPreview }!
        let r = CGRect(x: 0, y: 100, width: 390, height: 400)
        let lock = F.lock(for: preview, target: .rect(r), paused: false, canLeadBack: false)
        XCTAssertTrue(F.catches(CGPoint(x: 200, y: 300), lock), "even the shown control: it's only to look at")
        XCTAssertTrue(F.catches(CGPoint(x: 200, y: 700), lock))
        // the welcome's project list is to look at: tapping a project doesn't open the editor under the tour
        let projects = guide("welcome").steps.first { $0.anchor == HelperAnchor.homeProjects }!
        XCTAssertFalse(projects.waits)
        XCTAssertTrue(F.catches(CGPoint(x: 100, y: 500), F.lock(for: projects, target: .rect(CGRect(x: 0, y: 400, width: 390, height: 300)),
                                                                 paused: false, canLeadBack: false)))
    }

    func testNotOnScreenYetOnlyTheWayThere() {
        // the clip's edge is further along: only the timeline works, to scroll to it
        let trim = guide("cutting").steps.first { $0.anchor == HelperAnchor.editorTrim }!
        let timeline = CGRect(x: 0, y: 560, width: 390, height: 140)
        let lock = F.lock(for: trim, target: .missing, paused: false, canLeadBack: false, seek: timeline)
        XCTAssertFalse(F.catches(CGPoint(x: 100, y: 600), lock))
        XCTAssertTrue(F.catches(CGPoint(x: 100, y: 200), lock))
        // an open panel covers the tools: its check closes it
        let speed = guide("speed").steps.first { $0.anchor == "tool.Speed" }!
        let check = CGRect(x: 330, y: 500, width: 44, height: 44)
        XCTAssertFalse(F.catches(CGPoint(x: 350, y: 520), F.lock(for: speed, target: .covered(check), paused: false, canLeadBack: false)))
        // a step the user does on their own (picking clips) lets everything through
        let pick = guide("newProject").steps[1]
        XCTAssertFalse(F.catches(CGPoint(x: 10, y: 10), F.lock(for: pick, target: .none, paused: false, canLeadBack: false)))
    }

    func testStepBelongsToItsScreen() {
        let welcome = guide("welcome").steps
        XCTAssertEqual(welcome.first { $0.anchor == HelperAnchor.homeProjects }!.place, .home)
        XCTAssertEqual(welcome.first { $0.anchor == HelperAnchor.storageTotal }!.place, .storage)
        XCTAssertEqual(welcome.first { $0.anchor == HelperAnchor.settingsMode }!.place, .settings)
        XCTAssertEqual(guide("export").steps.last!.place, .export)
        XCTAssertEqual(HelperStep.selectClip.place, .editor)
        XCTAssertEqual(guide("newProject").steps[1].place, .anywhere)

        // the home tour, then the user opens a project: the step is done, the next card is the editor's
        let open = welcome.firstIndex { $0.text.hasPrefix("Now open a project") }!
        let editor: Set<String> = [HelperAnchor.editorTimeline, HelperAnchor.editorHelp]
        XCTAssertEqual(F.check(welcome, at: open, sees: editor.contains, tapped: false, pointable: false), .done)
        let next = F.catchUp(welcome, from: open + 1, sees: editor.contains)
        XCTAssertEqual(welcome[next].place, .editor)
        // no project yet: the tour ends on home, the editor step never shows there
        let home: Set<String> = [HelperAnchor.homeNew, HelperAnchor.homeHelp]
        XCTAssertEqual(F.catchUp(welcome, from: open, sees: home.contains), welcome.count)
    }

    func testPausedGuideLeadsBackAndGoesOn() {
        let total = guide("storage").steps[1]
        // the user ended up on home: paused, the card leads back to Storage
        XCTAssertEqual(F.wayBack(to: total, from: .home), .storage)
        XCTAssertEqual(F.wayBack(to: total, from: .storage), nil, "back where it belongs: no pause")
        // a screen over the app that isn't the step's: it closes first
        XCTAssertEqual(F.wayBack(to: HelperStep.selectClip, from: .export), .closeSheet)
        XCTAssertEqual(F.wayBack(to: HelperStep.selectClip, from: .other), .closeSheet)
        // home steps from the editor: home first
        XCTAssertEqual(F.wayBack(to: guide("welcome").steps[0], from: .editor), .home)
        // nothing to lead back with (an editor step from home): the user goes back on their own
        XCTAssertNil(F.wayBack(to: HelperStep.selectClip, from: .home))
        XCTAssertFalse(F.catches(CGPoint(x: 5, y: 5), F.lock(for: HelperStep.selectClip, target: .none, paused: true, canLeadBack: false)))
        XCTAssertTrue(F.catches(CGPoint(x: 5, y: 5), F.lock(for: total, target: .none, paused: true, canLeadBack: true)))
        // an earlier screen's step (Storage, closed long ago) doesn't pull a later screen's step back
        let w = guide("welcome").steps
        let lang = w.firstIndex { $0.anchor == HelperAnchor.settingsLanguage }!
        let inSettings: Set<String> = [HelperAnchor.settingsDone, HelperAnchor.settingsMode]
        XCTAssertEqual(F.check(w, at: lang, sees: inSettings.contains, tapped: false, pointable: false), .stay)
    }

    func testUndoneGoesBackToTheLatestStep() {
        // Captions and text: on "tap Text" the captions got selected, back to "nothing selected" right before,
        // not all the way to the first one (that would make captions again)
        let steps = guide("captions").steps
        let text = steps.firstIndex { $0.anchor == "tool.Text" }!
        let captionsSelected: Set<String> = [HelperAnchor.editorTimeline, "tool.Style"]
        XCTAssertEqual(F.check(steps, at: text, sees: captionsSelected.contains, tapped: false, pointable: false), .back(text - 1))
    }

    func testPanelStepsGoOnWhenThePanelCloses() {
        // the speed guide ends its panel with the check (iOS 1.5, steps inside the panel before it)
        let steps = guide("speed").steps
        let i = steps.firstIndex { $0.untilGone == HelperAnchor.editorPanel }!
        XCTAssertTrue(steps[i].waits)
        let open: Set<String> = [HelperAnchor.editorTimeline, HelperAnchor.editorPanel, "tool.Speed"]
        XCTAssertEqual(F.check(steps, at: i, sees: open.contains, tapped: false, pointable: true), .stay)
        let closed: Set<String> = [HelperAnchor.editorTimeline, "tool.Speed"]
        XCTAssertEqual(F.check(steps, at: i, sees: closed.contains, tapped: false, pointable: false), .done)
    }

    func testBubbleComesOutOfTheBall() {
        let L = HelperBubbleLayout.self
        // iPhone SE and Pro Max, a short and a tall card, controls all over the screen
        let screens: [(CGSize, CGFloat, CGFloat)] = [(CGSize(width: 375, height: 667), 20, 0), (CGSize(width: 440, height: 956), 62, 34)]
        for (size, top, bottom) in screens {
            for card in [CGSize(width: 340, height: 110), CGSize(width: 340, height: 220)] {
                let targets: [CGRect?] = [
                    nil,
                    CGRect(x: size.width - 90, y: top + 4, width: 30, height: 30),       // a button top right
                    CGRect(x: 10, y: size.height - bottom - 70, width: 66, height: 60),  // a tool at the bottom
                    CGRect(x: 0, y: top + 40, width: size.width, height: size.height * 0.75),  // a big list
                    CGRect(x: 16, y: size.height * 0.5, width: size.width - 32, height: 60),
                ]
                for t in targets {
                    let l = L.make(screen: size, safeTop: top, safeBottom: bottom, card: card, target: t)
                    // on screen, whole
                    XCTAssertGreaterThanOrEqual(l.bubble.minY, top, "\(size) \(String(describing: t))")
                    XCTAssertLessThanOrEqual(l.bubble.maxY, size.height - bottom, "\(size) \(String(describing: t))")
                    XCTAssertGreaterThanOrEqual(l.bubble.minX, 0); XCTAssertLessThanOrEqual(l.bubble.maxX, size.width)
                    // right next to the ball, the tail between them (or the ball on its corner, short on room)
                    let edge = l.ballAbove ? l.bubble.minY : l.bubble.maxY
                    XCTAssertEqual(abs(l.ball.y - edge), l.tight ? L.tightLift : L.radius + L.tail, accuracy: 0.5)
                    XCTAssertEqual(l.ball.x, l.bubble.minX + l.tailX, accuracy: 0.5)
                    // small controls stay uncovered
                    if let t, t.height < 100 {
                        XCTAssertFalse(l.bubble.intersects(t), "\(size) \(t)")
                        if !l.tight { XCTAssertLessThan(abs(l.ball.y - (l.ballAbove ? t.maxY : t.minY)), L.radius + L.gap + 1) }
                    }
                }
            }
        }
        // typing: above the keyboard
        let k = L.make(screen: CGSize(width: 390, height: 844), safeTop: 47, safeBottom: 34, card: CGSize(width: 340, height: 120),
                       target: nil, keyboardTop: 500)
        XCTAssertLessThanOrEqual(k.bubble.maxY, 500)
    }

    /// Krystof 2026-12-15: the bubble must never cover what Bombo talks about. Every place a control can be
    /// (a band moved down the screen, thin to half the screen tall), short and tall bubbles, SE to Pro Max:
    /// the bubble stays off it, whenever the control leaves room for it anywhere above or below.
    func testBubbleNeverCoversTheControl() {
        let L = HelperBubbleLayout.self
        let screens: [(CGSize, CGFloat, CGFloat)] = [(CGSize(width: 375, height: 667), 20, 0), (CGSize(width: 393, height: 852), 59, 34),
                                                     (CGSize(width: 440, height: 956), 62, 34)]
        for (size, top, bottom) in screens {
            for h in stride(from: 90, through: 240, by: 30) {
                let card = CGSize(width: 340, height: CGFloat(h))
                for th in stride(from: 24, through: Int(size.height * 0.5), by: 22) {
                    for y in stride(from: Int(top), through: Int(size.height - bottom) - th, by: 17) {
                        for (x, w) in [(CGFloat(16), size.width - 32), (size.width - 80, CGFloat(40)), (CGFloat(10), CGFloat(70))] {
                            let t = CGRect(x: x, y: CGFloat(y), width: w, height: CGFloat(th))
                            let l = L.make(screen: size, safeTop: top, safeBottom: bottom, card: card, target: t)
                            let clear = L.keepClear(t)
                            let roomAbove = clear.minY - (top + 8), roomBelow = size.height - bottom - 8 - clear.maxY
                            let room = max(roomAbove, roomBelow) - L.tightGap + HelperBall.pad - L.radius - L.tightLift
                            if room >= card.height + 1 {
                                XCTAssertEqual(l.covers(t), 0, "\(size) card \(h) target \(t)")
                            }
                            XCTAssertGreaterThanOrEqual(l.bubble.minY, top - 0.5)
                            XCTAssertLessThanOrEqual(l.bubble.maxY, size.height - bottom + 0.5)
                        }
                    }
                }
            }
        }
    }

    /// Hands-on guides run in Bombo's practice project, the ones about home, Settings and Storage stay in the
    /// user's own app; "Show me" guides from the help are never practice.
    func testPracticeGuides() {
        let practice = Set(HelperGuides.all.filter(\.practice).map(\.id))
        XCTAssertEqual(practice, ["tour", "cutting", "transitions", "speed", "captions", "sound", "look", "keyframes", "tracking", "export"])
        for e in HelperKnowledge.entries { XCTAssertFalse(e.guide?.practice ?? false, e.id) }
        // the practice clips never get cleaned up as unused media, the user's own do
        XCTAssertTrue(HelperPractice.clipName(0).hasPrefix(HelperPractice.prefix))
        XCTAssertTrue(HelperPractice.songName.hasPrefix(HelperPractice.prefix))
    }

    /// The practice store keeps its project in memory only: no file, no cleanup of the user's media.
    @MainActor
    func testPracticeStoreWritesNothing() {
        let store = ProjectStore(persist: false)
        XCTAssertTrue(store.projects.isEmpty)
        let p = Project(name: "practice-test-\(UUID().uuidString)")
        store.save(p)
        XCTAssertEqual(store.projects.count, 1)
        let file = Paths.projects.appendingPathComponent(p.id.uuidString + ".json")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        // a user media file nobody in the practice store uses stays
        let media = Paths.mediaURL("practice-test-keep-\(UUID().uuidString).mov")
        FileManager.default.createFile(atPath: media.path, contents: Data([1, 2, 3]))
        try? FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3600)], ofItemAtPath: media.path)
        store.cleanupMedia(keepRecent: false)
        XCTAssertTrue(FileManager.default.fileExists(atPath: media.path))
        try? FileManager.default.removeItem(at: media)
    }

    /// The practice clips and beat are made on the phone and open as a project with three clips and a sound.
    @MainActor
    func testPracticeProject() async {
        let p = await HelperPractice.project()
        XCTAssertEqual(p.clips.count, 3)
        XCTAssertEqual(p.audio.count, 1)
        XCTAssertGreaterThan(p.duration, 10)
        for c in p.clips { XCTAssertTrue(c.mediaFile.hasPrefix(HelperPractice.prefix)) }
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
        let steps = guide("look").steps
        let before: Set<String> = [HelperAnchor.editorTimeline, "tool.Text"]
        XCTAssertEqual(HelperFlow.catchUp(steps, from: 0, sees: before.contains), 1)
        let after: Set<String> = [HelperAnchor.editorTimeline, "tool.Filters"]
        XCTAssertEqual(HelperFlow.check(steps, at: 1, sees: after.contains, tapped: false, pointable: true), .done)
    }

    func testUndoneStepGoesBack() {
        let steps = guide("look").steps
        // on "tap Filters", the user let go of the clip: back to "tap a clip"
        let deselected: Set<String> = [HelperAnchor.editorTimeline, "tool.Text"]
        XCTAssertEqual(HelperFlow.check(steps, at: 2, sees: deselected.contains, tapped: false, pointable: false), .back(1))
        // left the editor altogether: back to opening a project
        XCTAssertEqual(HelperFlow.check(steps, at: 2, sees: { _ in false }, tapped: false, pointable: false), .back(0))
        // a tool still there but scrolled away doesn't undo anything
        let selected: Set<String> = [HelperAnchor.editorTimeline, "tool.Filters"]
        XCTAssertEqual(HelperFlow.check(steps, at: 2, sees: selected.contains, tapped: false, pointable: false), .stay)
    }

    /// A panel the guide closed itself, or the keyframe it moved off, isn't undone: the last step of Transitions went
    /// back to the round button when the half button was out of view (inbox 2026-12-23).
    func testClosingAPanelIsNotUndone() {
        let steps = guide("transitions").steps
        let here: Set<String> = [HelperAnchor.editorTimeline, "tool.Text"]
        XCTAssertEqual(HelperFlow.check(steps, at: steps.count - 1, sees: here.contains, tapped: false, pointable: false), .stay)
        // a control the open panel doesn't have never sends the guide back
        let keys = guide("keyframes").steps
        let diamond = keys.firstIndex { $0.anchor == HelperAnchor.panelKeys }!
        let panel: Set<String> = [HelperAnchor.editorTimeline, HelperAnchor.editorPanel, "tool.Filters"]
        XCTAssertEqual(HelperFlow.check(keys, at: diamond, sees: panel.contains, tapped: false, pointable: false), .stay)
        // the panel closed too early on "Tap a transition": back to the round button
        let pick = steps.firstIndex { $0.until == HelperAnchor.panelTransitionOn }!
        XCTAssertEqual(HelperFlow.check(steps, at: pick, sees: here.contains, tapped: false, pointable: false), .back(pick - 1))
    }

    /// While the clip is being tracked the panel is gone, but the subject was picked: the guide waits.
    func testTrackingWaitsWhileItTracks() {
        let steps = guide("tracking").steps
        let clip: Set<String> = [HelperAnchor.editorTimeline, HelperAnchor.editorPreview, "tool.Filters", "tool.Track"]
        for i in steps.indices where steps[i].anchor == HelperAnchor.panelTrackStart {
            let bar = steps[i].until == HelperAnchor.panelPinFollow ? clip.union(["tool.Composite"]) : clip
            XCTAssertEqual(HelperFlow.check(steps, at: i, sees: bar.union([HelperAnchor.editorWorking]).contains, tapped: false,
                                            pointable: false), .stay, "step \(i)")
            // picking was cancelled: back to drawing the box (on a text to Select point)
            XCTAssertEqual(HelperFlow.check(steps, at: i, sees: bar.contains, tapped: false, pointable: false), .back(i - 2), "step \(i)")
        }
    }

    func testScrolledToolBarDoesNotUndoTheSelection() {
        // Krystof 2026-12-04: in Cutting and trimming the tool bar scrolled to Duplicate (Filters out of view) sent
        // the guide back to "tap a clip" and round and round. A tool only scrolled away still counts.
        let steps = guide("cutting").steps
        let dup = steps.firstIndex { $0.anchor == "tool.Duplicate" }!
        let select = steps.firstIndex { $0.until == "tool.Filters" }!
        let onScreen: Set<String> = [HelperAnchor.editorTimeline, "tool.Duplicate"]
        let inBar: Set<String> = onScreen.union(["tool.Filters"])
        for i in (select + 1)...dup {
            XCTAssertNotEqual(HelperFlow.check(steps, at: i, sees: onScreen.contains, tapped: false, pointable: false,
                                               has: inBar.contains), .back(select), "step \(i)")
        }
        // really let go of the clip (Filters gone from the bar): back to selecting
        XCTAssertEqual(HelperFlow.check(steps, at: dup, sees: onScreen.contains, tapped: false, pointable: false,
                                        has: onScreen.contains), .back(select))
        // a step waiting for a tool that is only scrolled away counts as done
        XCTAssertEqual(HelperFlow.check(steps, at: select, sees: { $0 == HelperAnchor.editorTimeline }, tapped: false,
                                        pointable: true, has: inBar.contains), .done)
    }

    func testTrimTourHasSlide() {
        let slide = guideStep("cutting", "Slide:")
        XCTAssertEqual(slide?.anchor, HelperAnchor.editorTrim)
        XCTAssertEqual(slide?.hint, .hold)
        XCTAssertEqual(slide?.waits, true)
    }

    func testNotesTellTheTruth() {
        typealias F = HelperFlow
        let text = guideStep("captions", "Now a text")!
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

    func testWelcomeIsAGuidedWalkThroughTheMenus() {
        let g = guide("welcome")
        XCTAssertTrue(g.skippable)
        XCTAssertEqual(HelperWelcome.guide, g.id)
        XCTAssertEqual(HelperGuides.search("prohlidka uvodni obrazovky").first?.id, "welcome")
        // the user opens Storage and Settings themselves, looks around inside, and closes them
        let storage = g.steps.firstIndex { $0.anchor == HelperAnchor.homeStorage }!
        XCTAssertTrue(g.steps[storage].waits)
        XCTAssertEqual(g.steps[storage].until, HelperAnchor.storageTotal)
        XCTAssertTrue(g.steps.contains { $0.place == .storage && !$0.waits })
        XCTAssertTrue(g.steps.contains { $0.anchor == HelperAnchor.storageDone && $0.waits })
        let settings = g.steps.firstIndex { $0.anchor == HelperAnchor.homeSettings }!
        XCTAssertTrue(g.steps[settings].waits)
        XCTAssertGreaterThan(g.steps.filter { $0.place == .settings && !$0.waits }.count, 2)
        XCTAssertTrue(g.steps.contains { $0.anchor == HelperAnchor.settingsDone && $0.waits })
        // the Helper never opens them by itself: those steps wait for the user's tap
        XCTAssertEqual(g.steps[settings].tapTargets, [HelperAnchor.homeSettings])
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
        let home: Set<String> = [HelperAnchor.homeHelp, HelperAnchor.homeNew, HelperAnchor.homeStorage, HelperAnchor.homeSettings]
        XCTAssertEqual(F.catchUp(g.steps, from: i, sees: home.contains), i + 1)
        XCTAssertEqual(F.catchUp(g.steps, from: i, sees: home.union([HelperAnchor.homeProjects]).contains), i)
        // a tool further along the bar is there: its step isn't skipped
        let freeze = guide("speed").steps.firstIndex { $0.anchor == "tool.Freeze" }!
        XCTAssertEqual(F.catchUp(guide("speed").steps, from: freeze, sees: { _ in false }, has: { $0 == "tool.Freeze" }), freeze)
        // a normal step whose control isn't here is not skipped (the card says where it is)
        let cutting = guide("cutting").steps
        let split = cutting.firstIndex { $0.anchor == "tool.Split" }!
        XCTAssertEqual(F.catchUp(cutting, from: split, sees: { _ in false }), split)
    }

    func testTakeMeThere() {
        let export = guide("export").steps[1]
        XCTAssertEqual(export.go, .export)
        XCTAssertEqual(F.way(for: export, on: .init(editor: true)), .export)
        // never while typing or with another screen open
        XCTAssertNil(F.way(for: export, on: .init(editor: true, keyboard: true)))
        XCTAssertNil(F.way(for: export, on: .init(editor: true, underAnotherScreen: true)))

        let settings = guide("settings").steps[0]
        XCTAssertEqual(F.way(for: settings, on: .init(editor: false)), .settings)
        // Settings live on the home screen: from the editor the Helper goes home first
        XCTAssertEqual(F.way(for: settings, on: .init(editor: true)), .home)
        XCTAssertEqual(F.way(for: guide("storage").steps[0], on: .init(editor: false)), .storage)

        // home screen steps from the editor: "Take me there" goes home
        XCTAssertEqual(F.way(for: guide("newProject").steps[0], on: .init(editor: true)), .home)
        // editor steps without a screen of their own: nothing to open
        let split = guide("cutting").steps.first { $0.anchor == "tool.Split" }!
        XCTAssertNil(F.way(for: split, on: .init(editor: true)))
        XCTAssertNil(F.way(for: split, on: .init(editor: false)))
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
                case .home, .closeSheet, .closePanel: XCTFail("going home or closing is only a button")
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
        let start = guide("export").steps[3]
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
        XCTAssertEqual(guideStep("cutting", "Swipe the timeline")?.hint, .swipe)
        XCTAssertEqual(guideStep("cutting", "The lime edges")?.hint, .swipe)
        XCTAssertEqual(guideStep("tour", "Your clips")?.hint, .swipe)
        XCTAssertEqual(guideStep("tour", "Pinch")?.hint, .pinch)
        XCTAssertEqual(guideStep("cutting", "To move a clip")?.hint, .hold)
        XCTAssertNil(guideStep("welcome", "Your projects")?.hint, "only to look at")
        // a gesture to do is an action: no Next, doing it moves on
        XCTAssertTrue(guideStep("tour", "Pinch")?.waits ?? false)
        XCTAssertTrue(guideStep("tour", "Pinch")?.gestureAction ?? false)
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

    func testSwipeIsActedOutInRoundsWithARest() {
        let m = HelperMime.self
        XCTAssertNil(m.round(.swipe, since: 0.2), "still flying there")
        XCTAssertNotNil(m.round(.swipe, since: m.lead + 0.5))
        XCTAssertNil(m.round(.swipe, since: m.lead + m.cycle(.swipe) + 0.5), "resting by its bubble")
        XCTAssertNotNil(m.round(.swipe, since: m.lead + m.cycle(.swipe) + m.rest + 0.5), "and again")
    }

    // MARK: Bombo (2026-12-05)

    /// The Helper is called Bombo everywhere the user reads it, in English and Czech.
    func testHelperIsCalledBombo() throws {
        let app = Bundle(for: Helper.self)
        let cs = try XCTUnwrap(app.path(forResource: "cs", ofType: "lproj").flatMap(Bundle.init(path:)))
        func t(_ b: Bundle, _ k: String) -> String { b.localizedString(forKey: k, value: "MISSING", table: nil) }
        // English is the key itself (the source language), Czech comes from the catalog
        XCTAssertEqual(t(cs, "Bombo is here to help!"), "Bombo ti poradí")
        XCTAssertEqual(t(cs, "Bombo"), "Bombo")
        let welcome = try XCTUnwrap(HelperGuides.all.first { $0.id == HelperWelcome.guide })
        let hello = try XCTUnwrap(welcome.steps.first?.text)
        XCTAssertTrue(hello.contains("Bombo"))
        XCTAssertTrue(t(cs, hello).contains("Bombo"), t(cs, hello))
        // no step still talks about "the Helper" or a question mark (the button is Bombo's bubble now)
        for g in HelperGuides.all {
            for st in g.steps {
                for text in [st.text, t(cs, st.text)] {
                    XCTAssertFalse(text.contains("Helper"), text)
                    XCTAssertFalse(text.lowercased().contains("question mark") || text.contains("otazník"), text)
                }
            }
        }
    }

    /// Bombo's bubble fits its square (the tail too), so the button never gets cut off.
    func testBomboBubbleFitsItsBox() {
        let box = CGRect(x: 0, y: 0, width: 24, height: 24)
        let b = BomboIcon.bubble(in: box).boundingRect
        XCTAssertFalse(b.isEmpty)
        XCTAssertTrue(box.insetBy(dx: -0.01, dy: -0.01).contains(b), "\(b)")
        // the tail hangs below the body, on the right
        XCTAssertGreaterThan(b.maxY, 24 * 0.8)
    }

    /// After a right tap the next step comes in under half a second; the happy hop goes on meanwhile.
    func testCheerWaitIsShort() {
        XCTAssertLessThan(HelperFlow.cheerWait, 0.5)
        XCTAssertLessThan(HelperFlow.cheerPause, HelperFlow.stepSlide + 0.01)
        XCTAssertGreaterThanOrEqual(HelperFlow.happyFor, HelperFlow.cheerWait)
    }

    /// Renaming changed only the texts: the old Helper settings still load (welcome seen, voice on or off).
    func testOldHelperSettingsStillLoad() {
        XCTAssertEqual(HelperWelcome.key, "helper.welcomed")
        XCTAssertEqual(HelperVoice.speaksKey, "helperSpeaks")
        let d = UserDefaults.standard
        let was = d.object(forKey: HelperWelcome.key)
        defer { d.set(was, forKey: HelperWelcome.key) }
        d.set(true, forKey: "helper.welcomed")
        XCTAssertFalse(HelperWelcome.due)
    }

    // MARK: Bombo up to date with 1.4.1 (iOS 1.5 03)

    func testKnowledgeKnowsTheNewTools() {
        let tools = HelperKnowledge.entries.filter { $0.kind == "tool" }
        // every tool says what it does, in English and Czech
        XCTAssertTrue(tools.allSatisfy { !$0.text.en.isEmpty && !$0.text.cs.isEmpty })
        // Audio FX and Disable live behind small helper views in the bar, the knowledge still finds them
        XCTAssertTrue(tools.contains { $0.id == "tool.Audio FX" })
        XCTAssertTrue(tools.contains { $0.id == "tool.Disable" })
        // the robo song is off in this build: Bombo never talks about it
        XCTAssertFalse(HelperKnowledge.entries.contains { $0.kind != "effect" && $0.id.contains("robo") })
        // transitions: the round button on a cut is the way in
        XCTAssertTrue(tools.first { $0.id == "tool.Transition" }?.`where`?.en.contains("round button") == true)
    }

    func testTransitionsTour() {
        let steps = guide("transitions").steps
        let cut = steps.firstIndex { $0.anchor == HelperAnchor.editorCut }!
        // tapping the round button is the step
        XCTAssertTrue(steps[cut].waits)
        XCTAssertEqual(steps[cut].tapTargets, [HelperAnchor.editorCut])
        let here: Set<String> = [HelperAnchor.editorTimeline, "tool.Text", HelperAnchor.editorCut]
        XCTAssertEqual(HelperFlow.check(steps, at: cut, sees: here.contains, tapped: true, pointable: true), .done)
        // Basic mode or one clip: the card says why there is no button, never a guess
        XCTAssertTrue(HelperFlow.missingNote(for: steps[cut], on: .init(editor: true, pro: false)).contains("Advanced"))
        // inside the panel: the user puts a transition on (done once one is on), tries more, then closes it
        XCTAssertEqual(steps[cut + 1].until, HelperAnchor.panelTransitionOn)
        XCTAssertTrue(steps[cut + 2].tryIt)
        XCTAssertFalse(steps[cut + 2].waits)
        // the panel leaves a clip selected: nothing selected again before the half buttons show
        let again = steps[(cut + 1)...].firstIndex { $0.until == "tool.Text" }
        XCTAssertNotNil(again)
        XCTAssertEqual(steps[again! - 1].untilGone, HelperAnchor.editorPanel)
        XCTAssertEqual(steps.last?.anchor, HelperAnchor.editorFadeIn)
        XCTAssertTrue(steps.last?.optional == true)
        XCTAssertEqual(HelperGuides.search("prechody").first?.id, "transitions")
    }

    /// Krystof 2026-12-16: guides go inside the features. Steps to try out let their control be touched and keep
    /// Next; steps inside a panel belong to the editor.
    func testTryItStepsLetTheControlThroughAndKeepNext() {
        let s = HelperStep(anchor: HelperAnchor.panelAdjustSlider, text: "x", taps: [], tryIt: true)
        XCTAssertFalse(s.waits)
        XCTAssertTrue(HelperFlow.showsNext(s, target: .rect(.zero)))
        let r = CGRect(x: 10, y: 500, width: 300, height: 40)
        XCTAssertEqual(HelperFlow.lock(for: s, target: .rect(r), paused: false, canLeadBack: false).open, r)
        XCTAssertEqual(s.place, .editor)
        XCTAssertEqual(s.hint, .tap)
    }

    /// Play is the reward (Krystof 2026-12-18): every Play step waits for the tap, then Bombo steps aside instead
    /// of moving on; panel steps let him step aside once the user works there.
    func testPlayIsTheRewardAndPanelsTuck() {
        let plays = HelperGuides.all.flatMap(\.steps).filter { $0.anchor == HelperAnchor.editorPlay }
        XCTAssertFalse(plays.isEmpty)
        XCTAssertTrue(plays.allSatisfy { $0.reward && $0.waits && !$0.inPanel })
        XCTAssertTrue(HelperStep(anchor: HelperAnchor.panelAdjustSlider, text: "").inPanel)
        XCTAssertTrue(HelperStep(anchor: HelperAnchor.editorPanel, text: "").inPanel)
        XCTAssertFalse(HelperStep(anchor: HelperAnchor.editorPreview, text: "").inPanel)
        XCTAssertFalse(HelperStep(anchor: HelperAnchor.tool("Adjust"), text: "").reward)
    }

    /// A control on the timeline (the round transition button): the timeline around it stays open while the
    /// step waits, so a glide that carries the button away can be stopped and swiped back.
    func testSeekStaysOpenOnceTheControlShows() {
        let timeline = CGRect(x: 0, y: 600, width: 390, height: 160)
        let button = CGRect(x: 120, y: 650, width: 40, height: 40)
        let cut = guide("transitions").steps.first { $0.anchor == HelperAnchor.editorCut }!
        let lock = HelperFlow.lock(for: cut, target: .rect(button), paused: false, canLeadBack: false, seek: timeline)
        XCTAssertFalse(HelperFlow.catches(CGPoint(x: 350, y: 700), lock))   // the timeline far from the button
        XCTAssertFalse(HelperFlow.catches(CGPoint(x: 140, y: 670), lock))   // the button
        XCTAssertTrue(HelperFlow.catches(CGPoint(x: 200, y: 300), lock))    // the video still caught
        // without a seek area only the control
        let play = HelperStep(anchor: HelperAnchor.editorPlay, text: "")
        XCTAssertEqual(HelperFlow.lock(for: play, target: .rect(button), paused: false, canLeadBack: false).open, button)
    }

    /// After Play, Bombo's "tap me when you're done" comes after a few seconds, then now and then, never for good.
    func testMurmurComesNowAndThen() {
        XCTAssertEqual(HelperOverlay.murmur(0), 0)
        XCTAssertEqual(HelperOverlay.murmur(3), 0)
        XCTAssertEqual(HelperOverlay.murmur(6.5), 1)
        XCTAssertEqual(HelperOverlay.murmur(12), 0)
        XCTAssertEqual(HelperOverlay.murmur(24.5), 1)
    }

    /// Keyframes: two on a clip and two on a text, made by the user; the panels with the diamond.
    func testKeyframesGuide() {
        let steps = guide("keyframes").steps
        XCTAssertTrue(guide("keyframes").practice)
        // the diamond is tapped twice (clip and text), each done once a keyframe is under the playhead
        let diamonds = steps.filter { $0.anchor == HelperAnchor.editorKey }
        XCTAssertEqual(diamonds.count, 2)
        XCTAssertTrue(diamonds.allSatisfy { $0.until == HelperAnchor.editorKeyHere && $0.waits })
        // moving on is done once the playhead left the keyframe, the second keyframe (made by the change) once there are two
        XCTAssertEqual(steps.filter { $0.untilGone == HelperAnchor.editorKeyHere }.count, 2)
        XCTAssertEqual(steps.filter { $0.anchor == HelperAnchor.editorPreview && $0.until == HelperAnchor.editorKeyTwo }.count, 2)
        // the panel's diamond makes a keyframe of its own, and deleting it
        XCTAssertTrue(steps.contains { $0.anchor == HelperAnchor.panelKeys && $0.until == HelperAnchor.panelKeyHere })
        XCTAssertTrue(steps.contains { $0.anchor == HelperAnchor.panelKeyHere && $0.untilGone == HelperAnchor.panelKeyHere })
        // the text is selected before its keyframes
        XCTAssertTrue(steps.contains { $0.until == HelperAnchor.tool("Composite") })
        XCTAssertEqual(HelperGuides.search("keyframy").first?.id, "keyframes")
    }

    /// Tracking on a clip (pick the ball, start, follow), then a text stuck to the ball.
    func testTrackingGuide() {
        let steps = guide("tracking").steps
        XCTAssertEqual(steps.filter { $0.anchor == HelperAnchor.editorPreview && $0.until == HelperAnchor.panelTrackReady }.count, 2)
        XCTAssertTrue(steps.contains { $0.anchor == HelperAnchor.panelTrackStart && $0.until == HelperAnchor.panelTrackFollow })
        XCTAssertTrue(steps.contains { $0.anchor == HelperAnchor.panelTrackStart && $0.until == HelperAnchor.panelPinFollow })
        XCTAssertTrue(steps.contains { $0.anchor == HelperAnchor.panelPinSelect && $0.tapTargets == [HelperAnchor.panelPinSelect] })
        XCTAssertEqual(HelperGuides.search("sledovani").first?.id, "tracking")
    }

    /// Adjust is walked through: all three tabs, with values to change.
    func testLookWalksThroughAdjust() {
        let steps = guide("look").steps
        for i in 0..<3 { XCTAssertTrue(steps.contains { $0.until == HelperAnchor.panelAdjustIn(i) }, "tab \(i)") }
        XCTAssertGreaterThanOrEqual(steps.filter { $0.anchor?.hasPrefix("panel.adjust") == true && $0.tryIt }.count, 4)
    }

    /// Captions are really made in the practice project (Bombo talks in the first clip).
    func testCaptionsAreMade() {
        let steps = guide("captions").steps
        XCTAssertTrue(steps.contains { $0.anchor == HelperAnchor.panelCaptionsGenerate && $0.until == HelperAnchor.panelCaptionsTabs })
        XCTAssertFalse(HelperPractice.line("en").isEmpty)
        XCTAssertTrue(HelperPractice.talkName("cs").hasPrefix(HelperPractice.prefix))
    }

    func testNoNextWhileSomethingCoversTheStep() {
        // Krystof 2026-12-02: the card said "close this screen first" and still had Next
        let look = HelperStep(anchor: HelperAnchor.storageTotal, text: "x", taps: [])
        XCTAssertTrue(HelperFlow.showsNext(look, target: .rect(.zero)))
        XCTAssertFalse(HelperFlow.showsNext(look, target: .hidden))
        XCTAssertFalse(HelperFlow.showsNext(look, target: .covered(.zero)))
        XCTAssertFalse(HelperFlow.showsNext(HelperStep.selectClip, target: .rect(.zero)))
    }
}
