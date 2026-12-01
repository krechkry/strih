import XCTest
@testable import Bombocut

/// Mac block 25a: the tool bar's More menu and the Clip menu list the bar's tools in its groups, and the asset
/// browser leaves out what has its own place (effects, transitions, filters).
final class ToolMenuTests: XCTestCase {
    func testToolsSplitIntoTheBarsGroups() {
        let tools = ["Split", "Speed", "Text", "Transform", "Adjust", "Filters", "Volume"].map {
            ToolItem(label: $0, icon: "circle")
        }
        let groups = ToolMenuSections.split(tools).map { $0.map(\.label) }
        XCTAssertEqual(groups, [["Split", "Speed"], ["Text"], ["Transform"], ["Adjust", "Filters"], ["Volume"]])
        XCTAssertTrue(ToolMenuSections.split([]).isEmpty)
    }

    func testToolItemsCompareWithoutTheirActions() {
        let a = ToolItem(label: "Split", icon: "scissors") {}
        let b = ToolItem(label: "Split", icon: "scissors") {}
        XCTAssertEqual(a, b)
        XCTAssertNotEqual(a, ToolItem(label: "Split", icon: "scissors", enabled: false))
        XCTAssertNotEqual(a, ToolItem(label: "Split", icon: "scissors", on: true))
    }

    func testOwnIconsHaveASymbolInMenus() {
        XCTAssertEqual(ToolItem(label: "Adjustment", icon: ToolLabel.adjustmentLayer).symbol, "slider.horizontal.3")
        XCTAssertEqual(ToolItem(label: "Auto Mix", icon: ToolLabel.autoMix).symbol, "music.note")
        XCTAssertEqual(ToolItem(label: "Split", icon: "scissors").symbol, "scissors")
    }

    @MainActor
    func testAssetBrowserLeavesOutWhatHasItsOwnPlace() {
        let shown = AssetBrowser.shown
        XCTAssertFalse(shown.contains(.effects))
        XCTAssertFalse(shown.contains(.transitions))
        XCTAssertFalse(shown.contains(.filters))
        XCTAssertEqual(shown.first, .texts)
        XCTAssertEqual(shown.count, AssetCategory.allCases.count - 3)
    }
}
