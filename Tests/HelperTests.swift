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
}
