import XCTest
@testable import Bombocut

final class SearchTests: XCTestCase {
    private func best(_ t: String, loose: Bool = false) -> String? {
        let all = [("Oříznout", "crop orez", "Jen část obrazu"), ("Rychlost", "speed zpomalit zrychlit slow motion", "Zpomalit nebo zrychlit"), ("Prolnutí", "transition prechod", "Na střih"),
                   ("Řeč", "sum hlas noise", "Vyčistit hlas od šumu"), ("Zvuk z videa", "detach odpojit", "Zvuk zvlášť"), ("Hlasitost", "volume zvuk", "Jak nahlas")]
        let asked = Search.asked(t)
        return all.enumerated().compactMap { n, x in Search.rank(title: x.0, words: x.1, note: x.2, asked, loose: loose).map { ($0, n) } }.min { $0 < $1 }.map { all[$0.1].0 }
    }
    func testFindsWithoutAccentsAndByOtherWords() {
        XCTAssertEqual(best("oriz"), "Oříznout")
        XCTAssertEqual(best("OŘEZ"), "Oříznout")
        XCTAssertEqual(best("crop"), "Oříznout")
        XCTAssertEqual(best("slow mo"), "Rychlost")
        XCTAssertEqual(best("prol"), "Prolnutí")
        XCTAssertEqual(best("rec"), "Řeč")
        XCTAssertEqual(best("šum"), "Řeč")
        XCTAssertEqual(best("zvuk"), "Zvuk z videa", "what begins with it comes first")
        XCTAssertEqual(best("video zvuk"), "Zvuk z videa", "in any order")
        XCTAssertNil(best("xyz"))
        XCTAssertNil(best("zvuk xyz"), "every word has to be there")
    }
    func testForgivesMistakes() {
        XCTAssertNil(best("rychlsot"), "not as long as it is exact")
        for (t, name) in [("rychlsot", "Rychlost"), ("oriznot", "Oříznout"), ("hlasitots", "Hlasitost"), ("tranzition", "Prolnutí"), ("rihlost", "Rychlost")] { XCTAssertEqual(best(t, loose: true), name, t) }
        for t in ["xyz", "kolo", "zvuk xyzw", "rec"] { XCTAssertEqual(best(t, loose: true), best(t), t) }
        XCTAssertTrue(Search.near("zpomalir", "zpomalit"))
        XCTAssertFalse(Search.near("maska", "barva"))
        XCTAssertFalse(Search.near("titulky", "ti"))
    }
}
