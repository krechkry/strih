import XCTest
@testable import Bombocut

/// The Mac slider row's value field (block 25b): numbers read off a shown value, typed numbers back to the slider.
final class MacTypedTests: XCTestCase {
    func testReadsTheNumberInAShownValue() {
        XCTAssertEqual(MacTyped.number(in: "35 %"), 35)
        XCTAssertEqual(MacTyped.number(in: "+0,3"), 0.3)
        XCTAssertEqual(MacTyped.number(in: "\u{2212}12°"), -12)
        XCTAssertEqual(MacTyped.number(in: "-40 dB"), -40)
        XCTAssertEqual(MacTyped.number(in: "2.5x"), 2.5)
        XCTAssertNil(MacTyped.number(in: "Off"))
    }

    func testPercentDisplayMapsBack() {
        let f = MacTyped.inferred({ "\(Int(($0 * 100).rounded())) %" }, 0...1)
        XCTAssertNotNil(f)
        XCTAssertEqual(f?(35) ?? -1, 0.35, accuracy: 1e-9)
        XCTAssertEqual(f?(100) ?? -1, 1, accuracy: 1e-9)
    }

    func testSignedDisplayMapsBack() {
        let f = MacTyped.inferred({ $0 > 0.005 ? "+\(Int(($0 * 100).rounded()))" : "\(Int(($0 * 100).rounded()))" }, -1...1)
        XCTAssertEqual(f?(-50) ?? 9, -0.5, accuracy: 1e-9)
        XCTAssertEqual(f?(20) ?? 9, 0.2, accuracy: 1e-9)
    }

    func testCurvedOrWordDisplaysAreNotTyped() {
        // a log scale (speed) or "Off" at one end: no straight line from shown number to value
        XCTAssertNil(MacTyped.inferred({ String(format: "%.2fx", pow(10, $0)) }, -1...1))
        XCTAssertNil(MacTyped.inferred({ $0 < 0.05 ? "Off" : String(format: "%.1f s", $0) }, 0...5))
    }

    func testFieldTextUsesFewDecimals() {
        XCTAssertEqual(MacTyped.text(35).filter(\.isNumber), "35")
        XCTAssertEqual(MacTyped.parse(MacTyped.text(0.25)), 0.25)
    }
}
