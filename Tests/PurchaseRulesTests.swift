import XCTest
@testable import Bombocut

/// Which purchase unlocks what: iPhone and iPad vs. the Mac (docs/mac.md block 07, 2026-11-30).
final class PurchaseRulesTests: XCTestCase {
    private typealias R = PurchaseRules
    private let day = Date(timeIntervalSince1970: 1_800_000_000)

    func testPhoneUnlocksWithFullOrAnyMacPurchase() {
        XCTAssertTrue(R.decide(.phone, entitlements: [R.fullID: day]).owned)
        XCTAssertTrue(R.decide(.phone, entitlements: [R.macID: day]).owned)
        XCTAssertTrue(R.decide(.phone, entitlements: [R.macUpgradeID: day]).owned)
        XCTAssertFalse(R.decide(.phone, entitlements: [:]).owned)
        XCTAssertFalse(R.decide(.phone, entitlements: [R.trialID: day, R.macTrialID: day]).owned)
    }

    func testMacUnlocksOnlyWithAMacPurchase() {
        XCTAssertTrue(R.decide(.mac, entitlements: [R.macID: day]).owned)
        XCTAssertTrue(R.decide(.mac, entitlements: [R.macUpgradeID: day]).owned)
        // the iPhone version alone doesn't unlock the Mac, it only makes it cheaper
        XCTAssertFalse(R.decide(.mac, entitlements: [R.fullID: day]).owned)
        XCTAssertFalse(R.decide(.mac, entitlements: [R.fullID: day, R.trialID: day]).owned)
    }

    func testEachPlatformHasItsOwnTrial() {
        let phoneTrial = day, macTrial = day.addingTimeInterval(86400 * 30)
        let both = [R.trialID: phoneTrial, R.macTrialID: macTrial]
        XCTAssertEqual(R.decide(.phone, entitlements: both).trialStart, phoneTrial)
        XCTAssertEqual(R.decide(.mac, entitlements: both).trialStart, macTrial)
        // a trial used on the iPhone doesn't use up the Mac one
        XCTAssertNil(R.decide(.mac, entitlements: [R.trialID: phoneTrial]).trialStart)
        XCTAssertNil(R.decide(.phone, entitlements: [R.macTrialID: macTrial]).trialStart)
    }

    func testWhatTheBuyButtonSells() {
        XCTAssertEqual(R.buyID(.phone, owned: []), R.fullID)
        XCTAssertEqual(R.buyID(.phone, owned: [R.macTrialID]), R.fullID)
        XCTAssertEqual(R.buyID(.mac, owned: []), R.macID)
        XCTAssertEqual(R.buyID(.mac, owned: [R.trialID]), R.macID)
        XCTAssertEqual(R.buyID(.mac, owned: [R.fullID]), R.macUpgradeID)
    }

    func testFallbackPricesMatchTheConfirmedPrices() {
        XCTAssertEqual(R.fallbackPrice(R.fullID), "$9.99")
        XCTAssertEqual(R.fallbackPrice(R.macID), "$24.99")
        XCTAssertEqual(R.fallbackPrice(R.macUpgradeID), "$14.99")
    }

    func testStoreKitTestFileHasEveryProduct() throws {
        // Tests/ sits next to Bombocut.storekit in the repo
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Bombocut.storekit")
        guard let data = try? Data(contentsOf: url) else { throw XCTSkip("Bombocut.storekit not reachable from the simulator") }
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let products = try XCTUnwrap(json["products"] as? [[String: Any]])
        var prices: [String: String] = [:]
        for p in products { if let id = p["productID"] as? String { prices[id] = p["displayPrice"] as? String } }
        XCTAssertEqual(Set(prices.keys), Set(R.allIDs))
        XCTAssertEqual(prices[R.fullID], "9.99")
        XCTAssertEqual(prices[R.macID], "24.99")
        XCTAssertEqual(prices[R.macUpgradeID], "14.99")
        XCTAssertEqual(prices[R.macTrialID], "0")
        XCTAssertEqual(prices[R.trialID], "0")
    }
}
