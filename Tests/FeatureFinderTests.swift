import XCTest
@testable import Bombocut

/// Mac block 27: Find a feature (Shift+Space). The search ignores case and accents and finds inside words, and the
/// list only offers what works for what is selected; more clips at once are one undo step.
@MainActor
final class FeatureFinderTests: XCTestCase {
    private func feature(_ name: String, _ english: String, _ group: FeatureGroup = .effects) -> Feature {
        Feature(id: english, name: name, english: english, group: group, preview: .symbol("circle")) {}
    }

    // MARK: Search

    func testSearchIgnoresCaseAndAccents() {
        let fade = feature("Prolínačka", "Fade", .transitions)
        XCTAssertGreaterThan(FeatureSearch.score("prolinacka", fade), 0)
        XCTAssertGreaterThan(FeatureSearch.score("PROLÍN", fade), 0)
        XCTAssertGreaterThan(FeatureSearch.score("nač", fade), 0, "inside a word")
        XCTAssertGreaterThan(FeatureSearch.score("fade", fade), 0, "the English name too")
        XCTAssertEqual(FeatureSearch.score("zoom", fade), 0)
        XCTAssertEqual(FeatureSearch.fold("Třesení KAMERY"), "treseni kamery")
    }

    func testEveryWordHasToFit() {
        let slide = feature("Příchod: Posun nahoru", "Animation in: Slide up", .animation)
        XCTAssertGreaterThan(FeatureSearch.score("posun nahoru", slide), 0)
        XCTAssertGreaterThan(FeatureSearch.score("slide up", slide), 0)
        XCTAssertEqual(FeatureSearch.score("posun dolu", slide), 0)
        XCTAssertGreaterThan(FeatureSearch.score("animation posun", slide), 0, "a word may be the group's name")
    }

    func testBestFitFirst() {
        let list = [feature("Blur", "Blur"), feature("Zoom", "Zoom"), feature("Mosaic Blur", "Mosaic Blur"),
                    feature("Zoom in", "Zoom in", .transitions)]
        let all = FeatureSearch.results("", in: list)
        XCTAssertEqual(all.map(\.group), [.effects, .transitions], "no query: the groups in their order")
        XCTAssertEqual(all.first?.items.map(\.name), ["Blur", "Zoom", "Mosaic Blur"], "no query: their own order")
        let zoom = FeatureSearch.results("zoo", in: list)
        XCTAssertEqual(zoom.flatMap(\.items).map(\.name), ["Zoom", "Zoom in"])
        let blur = FeatureSearch.results("blur", in: list).flatMap(\.items).map(\.name)
        XCTAssertEqual(blur, ["Blur", "Mosaic Blur"], "the name starting with it comes first")
        XCTAssertTrue(FeatureSearch.results("nic", in: list).isEmpty)
    }

    // MARK: What it offers for the selection

    private func model(clips: Int = 3) -> EditorModel {
        var p = Project(name: "Finder test")
        p.clips = (0..<clips).map { _ in Clip(mediaFile: "missing-\(UUID().uuidString).mov", sourceDuration: 4) }
        return EditorModel(project: p, store: ProjectStore())
    }

    private func groups(_ m: EditorModel, tools: [ToolItem] = []) -> Set<FeatureGroup> {
        // what works on the selection (block 29: the rest is listed grey while searching)
        Set(FeatureCatalog.editor(m, tools: tools, actions: FinderActions(export: {}, settings: {}))
            .filter { $0.unavailable == nil }.map(\.group))
    }

    private func ids(_ m: EditorModel) -> [String] {
        FeatureCatalog.editor(m, tools: [], actions: FinderActions(export: {}, settings: {}))
            .filter { $0.unavailable == nil }.map(\.id)
    }

    func testNothingSelectedOffersOnlyWhatNeedsNothing() {
        let m = model()
        defer { m.tearDown() }
        XCTAssertEqual(m.finderSelection, .nothing)
        let g = groups(m)
        XCTAssertFalse(g.contains(.effects))
        XCTAssertFalse(g.contains(.filters))
        XCTAssertFalse(g.contains(.animation))
        XCTAssertTrue(g.contains(.transitions), "on the cut nearest the playhead")
        XCTAssertTrue(ids(m).contains("text:new"))
        XCTAssertTrue(ids(m).contains("app:import"))
    }

    func testOneClipGetsEffectsFiltersAnimationsAndItsTools() {
        let m = model()
        defer { m.tearDown() }
        m.selectedClipID = m.project.clips[1].id
        XCTAssertEqual(m.finderSelection, .clip)
        let tools = [ToolItem(label: "Split", icon: "scissors") {}, ToolItem(label: "Volume", icon: "speaker.wave.2") {},
                     ToolItem(label: "Freeze", icon: "pause", enabled: false) {}]
        let list = FeatureCatalog.editor(m, tools: tools, actions: FinderActions(export: {}, settings: {}))
        let g = Set(list.map(\.group))
        for want in [FeatureGroup.effects, .filters, .animation, .transitions, .text, .tools, .sound, .app] {
            XCTAssertTrue(g.contains(want), "\(want)")
        }
        XCTAssertEqual(list.first { $0.id == "tool:Volume" }?.group, .sound)
        XCTAssertNil(list.first { $0.id == "tool:Freeze" }, "a tool that can't be used now isn't offered")
    }

    func testOneTransitionNeedsTwoClips() {
        let m = model(clips: 1)
        defer { m.tearDown() }
        m.selectedClipID = m.project.clips[0].id
        XCTAssertFalse(groups(m).contains(.transitions))
    }

    func testMoreClipsGetOnlyWhatWorksOnAllAndOneUndoStep() {
        let m = model()
        defer { m.tearDown() }
        m.selectedClipID = m.project.clips[0].id
        m.extendSelection(to: m.project.clips[2].id, range: true)
        XCTAssertEqual(m.finderSelection, .clips(3))
        XCTAssertEqual(m.finderClipIDs, m.project.clips.map(\.id))
        let tools = [ToolItem(label: "Split", icon: "scissors") {}]
        let g = groups(m, tools: tools)
        XCTAssertTrue(g.contains(.effects))
        XCTAssertTrue(g.contains(.filters))
        XCTAssertTrue(g.contains(.animation))
        XCTAssertFalse(g.contains(.tools), "the bar's tools work on one clip")
        XCTAssertFalse(ids(m).contains("text:new"))

        let list = FeatureCatalog.editor(m, tools: [], actions: FinderActions(export: {}, settings: {}))
        let undoBefore = m.canUndo
        list.first { $0.id == "fx:\(FXKind.vhs.rawValue)" }?.run()
        XCTAssertTrue(m.project.clips.allSatisfy { $0.fx?.kind == .vhs })
        list.first { $0.id == "filter:bw" }?.run()
        XCTAssertTrue(m.project.clips.allSatisfy { $0.filter?.id == "bw" })
        XCTAssertTrue(m.canUndo)
        m.undo()
        XCTAssertTrue(m.project.clips.allSatisfy { $0.filter == nil }, "the filter on all three is one step")
        XCTAssertTrue(m.project.clips.allSatisfy { $0.fx?.kind == .vhs })
        m.undo()
        XCTAssertTrue(m.project.clips.allSatisfy { $0.fx == nil }, "the effect on all three is one step")
        XCTAssertEqual(m.canUndo, undoBefore)
    }

    func testTransitionOnMoreClipsIsOneUndoStep() {
        let m = model()
        defer { m.tearDown() }
        m.selectedClipID = m.project.clips[1].id
        m.extendSelection(to: m.project.clips[2].id, range: false)
        let list = FeatureCatalog.editor(m, tools: [], actions: FinderActions(export: {}, settings: {}))
        list.first { $0.id == "cut:\(MotionAnim.fade.rawValue)" }?.run()
        XCTAssertEqual(m.project.clips[1].cut?.kind, .fade)
        XCTAssertEqual(m.project.clips[2].cut?.kind, .fade)
        m.undo()
        XCTAssertNil(m.project.clips[1].cut)
        XCTAssertNil(m.project.clips[2].cut)
    }

    func testCmdClickAddsAndTakesOut() {
        let m = model()
        defer { m.tearDown() }
        let c = m.project.clips.map(\.id)
        m.selectedClipID = c[0]
        m.extendSelection(to: c[2], range: false)
        XCTAssertEqual(m.finderClipIDs, [c[0], c[2]])
        m.extendSelection(to: c[2], range: false)
        XCTAssertEqual(m.finderClipIDs, [c[0]])
        m.extendSelection(to: c[1], range: false)
        m.extendSelection(to: c[0], range: false)
        XCTAssertEqual(m.selectedClipID, c[1], "the main one out: the next one leads")
        XCTAssertEqual(m.finderClipIDs, [c[1]])
        m.extendSelection(to: c[2], range: false)
        m.selectedClipID = c[0]
        XCTAssertTrue(m.moreClipIDs.isEmpty, "a plain click on another clip starts over")
    }

    func testTextAndSoundSelections() {
        let m = model()
        defer { m.tearDown() }
        m.addText("Hi")
        XCTAssertEqual(m.finderSelection, .text)
        var g = groups(m)
        XCTAssertTrue(g.contains(.effects), "effects go on texts too (1.4.1)")
        XCTAssertFalse(g.contains(.filters), "a text takes no filter")
        let fx = FeatureCatalog.editor(m, tools: [], actions: FinderActions(export: {}, settings: {}))
        XCTAssertNotNil(fx.first { $0.id == "fx:vhs" }?.unavailable, "a text doesn't take the tape look")
        fx.first { $0.id == "fx:\(FXKind.dropShadow.rawValue)" }?.run()
        XCTAssertEqual(m.project.overlays.first?.fx?.kind, .dropShadow)
        XCTAssertTrue(g.contains(.animation))
        let anim = FeatureCatalog.editor(m, tools: [], actions: FinderActions(export: {}, settings: {}))
        anim.first { $0.id == "anim:In:\(MotionAnim.pop.rawValue)" }?.run()
        XCTAssertEqual(m.project.overlays.first?.anim.inAnim, .pop)

        m.mutate { $0.audio = [AudioItem(file: "x.m4a", name: "Song", sourceDuration: 5, start: 0, duration: 5)] }
        m.selectedAudioID = m.project.audio[0].id
        m.selectedOverlayID = nil
        XCTAssertEqual(m.finderSelection, .sound)
        g = groups(m)
        XCTAssertFalse(g.contains(.effects))
        XCTAssertFalse(g.contains(.animation))
        XCTAssertFalse(g.contains(.filters))
    }

    func testHomeOffersTheAppsActions() {
        let keys = HomeKeys(enabled: true, canCreate: true, newProject: {}, importFiles: {}, settings: {})
        XCTAssertEqual(FeatureCatalog.home(keys).map(\.id), ["home:new", "home:import", "home:settings"])
        let expired = HomeKeys(enabled: true, canCreate: false, newProject: {}, importFiles: {}, settings: {})
        XCTAssertEqual(FeatureCatalog.home(expired).map(\.id), ["home:settings"])
    }

    // MARK: Block 29

    func testWhatDoesntFitIsGreyAndOnlyWhileSearching() {
        let m = model()
        UserDefaults.standard.removeObject(forKey: FinderRecent.key)
        let list = FeatureCatalog.editor(m, tools: [], actions: FinderActions(export: {}, settings: {}))
        let vhs = list.first { $0.id == "fx:vhs" }
        XCTAssertNotNil(vhs?.unavailable, "nothing selected: the effect is there, grey, with the reason")
        XCTAssertFalse(FeatureSearch.results("", in: list).flatMap(\.items).contains { $0.id == "fx:vhs" })
        let found = FeatureSearch.results("vhs", in: list).flatMap(\.items)
        XCTAssertTrue(found.contains { $0.id == "fx:vhs" })
        XCTAssertEqual(found.first { $0.id == "fx:vhs" }?.unavailable, loc("Select a clip or a layer"))
    }

    func testRecentComeFirstWithoutAQuery() {
        let m = model()
        UserDefaults.standard.removeObject(forKey: FinderRecent.key)
        FinderRecent.add("app:import")
        let list = FeatureCatalog.editor(m, tools: [], actions: FinderActions(export: {}, settings: {}))
        XCTAssertEqual(FeatureSearch.results("", in: list).first?.group, .recent)
        XCTAssertFalse(FeatureSearch.results("import", in: list).contains { $0.group == .recent }, "no copies while searching")
        UserDefaults.standard.removeObject(forKey: FinderRecent.key)
    }

    func testRecentKeepsTheNewestSix() {
        UserDefaults.standard.removeObject(forKey: FinderRecent.key)
        for k in 0..<8 { FinderRecent.add("x\(k)") }
        FinderRecent.add("x3")
        XCTAssertEqual(FinderRecent.ids, ["x3", "x7", "x6", "x5", "x4", "x2"])
        UserDefaults.standard.removeObject(forKey: FinderRecent.key)
    }
}
