import XCTest
@testable import Bombocut

/// Mac block 25a and 26: the Clip menu lists the bar's tools in its groups, the bar's categories open and close as
/// they should, and the asset browser leaves out what has its own place (effects, transitions, filters).
final class ToolMenuTests: XCTestCase {
    func testToolsSplitIntoTheBarsGroups() {
        let tools = ["Split", "Speed", "Text", "Transform", "Adjust", "Filters", "Volume"].map {
            ToolItem(label: $0, icon: "circle")
        }
        let groups = ToolMenuSections.split(tools).map { $0.map(\.label) }
        XCTAssertEqual(groups, [["Split", "Speed"], ["Text"], ["Transform"], ["Adjust", "Filters"], ["Volume"]])
        XCTAssertTrue(ToolMenuSections.split([]).isEmpty)
    }

    func testClipMenuListsToolsInTheBarsOrder() {
        let tools = ["Volume", "Split", "Adjust", "Text", "Speed", "Import SRT"].map { ToolItem(label: $0, icon: "circle") }
        XCTAssertEqual(tools.sortedByGroup.map(\.label), ["Split", "Speed", "Text", "Import SRT", "Adjust", "Volume"])
    }

    func testAddSoundIsInTheSoundCategory() {
        XCTAssertEqual(ToolGroup.of("Add sound"), .sound)
        XCTAssertEqual(ToolGroup.of("Audio"), .sound)
    }

    func testEveryCategoryHasANameAndIcon() {
        let all: [ToolGroup] = [.cut, .text, .frame, .look, .sound, .other]
        XCTAssertEqual(Set(all.map(\.title)).count, all.count)
        XCTAssertEqual(Set(all.map(\.key)).count, all.count)
        XCTAssertTrue(all.allSatisfy { !$0.icon.isEmpty })
    }

    @MainActor
    func testCategoryOpensOnClickAndClosesAfterATool() async throws {
        let c = ToolCategories()
        c.open = nil
        c.click(.look)
        XCTAssertEqual(c.open, .look)
        // a menu in the panel keeps it open while the pointer is away in the menu
        c.used(menu: true)
        c.hover(.look, panel: true, false)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(c.open, .look)
        // a plain tool closes it
        c.used(menu: false)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertNil(c.open)
        // a click right after opening keeps it, a later click on the open category closes it
        c.click(.sound)
        c.click(.sound)
        XCTAssertEqual(c.open, .sound)
        try await Task.sleep(for: .milliseconds(700))
        c.click(.sound)
        XCTAssertNil(c.open)
    }

    @MainActor
    func testCategoryClosesAfterThePointerLeaves() async throws {
        let c = ToolCategories()
        c.open = nil
        c.hover(.sound, panel: false, true)
        XCTAssertNil(c.open, "opens after a short wait, not while passing over")
        try await Task.sleep(for: .milliseconds(450))
        XCTAssertEqual(c.open, .sound)
        // another category opens straight away while one is open
        c.hover(.sound, panel: false, false)
        c.hover(.look, panel: false, true)
        XCTAssertEqual(c.open, .look)
        // up into the panel: stays open
        c.hover(.look, panel: false, false)
        c.hover(.look, panel: true, true)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(c.open, .look)
        c.hover(.look, panel: true, false)
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertNil(c.open)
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
