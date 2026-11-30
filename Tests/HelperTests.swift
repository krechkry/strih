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
}
