import CoreText
import XCTest
@testable import Bombocut

/// Every ready style has to be able to write Czech: all the letters in its own font, and the big ones with a caron or an
/// acute as tall as the others, not pressed under their height.
final class CzechLettersTests: XCTestCase {
    func testEveryStyleWritesCzech() throws {
        let styles = CaptionTemplate.builtIns.map { ("iPhone", $0) } + MoreStyles.all.map { ("Mac", $0.template) }
        var bad: [String] = []
        for (from, t) in styles {
            let f = CaptionRenderer.uiFont(t.style, size: 200) as CTFont
            func box(_ c: Character) -> CGRect? {
                var u = Array(String(c).utf16), g = [CGGlyph](repeating: 0, count: String(c).utf16.count)
                guard CTFontGetGlyphsForCharacters(f, &u, &g, u.count), g[0] != 0 else { return nil }
                return CTFontGetBoundingRectsForGlyphs(f, .default, &g, nil, 1)
            }
            let missing = "ÁČĎÉĚÍŇÓŘŠŤÚŮÝŽáčďéěíňóřšťúůýž".filter { box($0) == nil }
            // (a letter with something on it is taller than the plain one, or the font made it smaller to fit)
            let pressed = zip("ÁČÉĚÍŇÓŘŠÚŮÝŽ", "ACEEINORSUUYZ").filter { a, b in
                guard let x = box(a), let y = box(b) else { return false }
                return x.height < y.height * 1.08
            }.map(\.0)
            if !missing.isEmpty || !pressed.isEmpty { bad.append("\(from) \(t.name) (\(CTFontCopyPostScriptName(f))): missing \(String(missing)), pressed \(String(pressed))") }
        }
        XCTAssertEqual(bad, [], "\n" + bad.joined(separator: "\n"))
    }
}
