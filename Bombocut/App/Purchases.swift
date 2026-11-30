import Foundation
import StoreKit
import SwiftUI

/// Which purchase unlocks what, on which device. Pure, so it can be tested (Tests/PurchaseRulesTests.swift).
/// iPhone and iPad: `full` (9.99). Mac: its own purchase (24.99), or 14.99 for owners of `full` (decided 2026-11-30,
/// docs/mac.md block 07). A Mac purchase costs more, so it unlocks iPhone and iPad too. Each platform has its own
/// free 7 days: a trial used on the iPhone doesn't use up the Mac one.
enum PurchaseRules {
    enum Platform { case phone, mac }   // phone = iPhone and iPad

    static let trialID = "cz.krechler.bombocut.trial"
    static let fullID = "cz.krechler.bombocut.full"
    static let macID = "cz.krechler.bombocut.mac"
    static let macUpgradeID = "cz.krechler.bombocut.mac.upgrade"
    static let macTrialID = "cz.krechler.bombocut.mac.trial"
    static let allIDs = [trialID, fullID, macID, macUpgradeID, macTrialID]

    /// The app as built: the Mac build (Mac Catalyst) or iPhone and iPad.
    static var current: Platform {
        #if targetEnvironment(macCatalyst)
        return .mac
        #else
        return .phone
        #endif
    }

    /// Purchases that unlock the whole app here.
    static func unlockIDs(_ p: Platform) -> Set<String> {
        switch p {
        case .phone: return [fullID, macID, macUpgradeID]
        case .mac: return [macID, macUpgradeID]
        }
    }

    /// The free 7 days here start with this product.
    static func trialID(_ p: Platform) -> String { p == .mac ? macTrialID : trialID }

    /// What the buy button sells here. On the Mac, owners of the iPhone version get the cheaper upgrade.
    static func buyID(_ p: Platform, owned ids: Set<String>) -> String {
        switch p {
        case .phone: return fullID
        case .mac: return ids.contains(fullID) ? macUpgradeID : macID
        }
    }

    /// From what the App Store says this Apple Account has (product ID: first purchase date):
    /// is the app bought here, and when did this platform's trial start.
    static func decide(_ p: Platform, entitlements: [String: Date]) -> (owned: Bool, trialStart: Date?) {
        let owned = !unlockIDs(p).isDisjoint(with: entitlements.keys)
        return (owned, entitlements[trialID(p)])
    }

    /// Shown only when the App Store did not answer. Matches the confirmed prices (2026-11-30).
    static func fallbackPrice(_ id: String) -> String {
        switch id {
        case macID: return "$24.99"
        case macUpgradeID: return "$14.99"
        default: return "$9.99"
        }
    }
}

/// One price, no subscription, nothing locked: everything works for 7 days, then you buy it once or the app stops.
/// App Store rule 3.1.1: a free trial of a paid unlock is a $0 non-consumable named like "7-day Free Trial".
/// What unlocks what on iPhone, iPad and Mac: `PurchaseRules`.
@MainActor
final class Purchases: ObservableObject {
    static let shared = Purchases()

    static let trialDays = 7
    let platform = PurchaseRules.current

    enum Access: Equatable {
        case checking
        case new                 // never started the trial
        case trial(ends: Date)
        case expired
        case owned
    }

    @Published private(set) var access: Access = .checking
    /// Builds run from Xcode only: everything free, no trial screen, no paywall.
    /// TestFlight and App Store builds always go through the trial and paywall. App Review runs in the
    /// same sandbox as TestFlight, so a sandbox check would hide the purchases from the reviewer
    /// (rejection under 2.1 / 2.2). TestFlight purchases cost nothing, so testers just start the trial or buy.
    @Published private(set) var isBeta: Bool = {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }()
    /// This platform's free trial (iPhone and iPad share one, the Mac has its own).
    @Published private(set) var trial: Product?
    /// Every product the App Store answered with, by ID.
    @Published private(set) var products: [String: Product] = [:]
    /// The Apple Account owns the iPhone version (`full`): on the Mac it buys the cheaper upgrade.
    @Published private(set) var ownsPhoneVersion = false
    @Published private(set) var busy = false
    @Published var error: String?

    private var updates: Task<Void, Never>?
    // the Mac keeps its own memory of what was bought (a different purchase, its own trial)
    private var ownedKey: String { platform == .mac ? "ownedMac" : "ownedFull" }
    private var trialKey: String { platform == .mac ? "trialStartMac" : "trialStart" }

    init() {
        // older TestFlight builds stored a beta flag here; it means nothing any more
        UserDefaults.standard.removeObject(forKey: "isBeta")
        // offline start: remember what the App Store said last time
        if UserDefaults.standard.bool(forKey: ownedKey) {
            access = .owned
        } else if let start = UserDefaults.standard.object(forKey: trialKey) as? Date {
            access = Self.trialAccess(start)
        }
        updates = Task { [weak self] in
            for await result in Transaction.updates {
                if case .verified(let t) = result { await t.finish() }
                await self?.refresh()
            }
        }
        Task { await load() }
    }

    /// Everything works (trial running or bought).
    var unlocked: Bool {
        if isBeta { return true }
        #if DEBUG || STORESHOTS
        if Demo.mode != nil { return true }
        #endif
        switch access {
        case .owned, .trial, .checking: return true
        case .new, .expired: return false
        }
    }

    /// Bought (or an Xcode run). The trial has every tool, but its exports always carry the end card.
    var fullVersion: Bool { isBeta || access == .owned }

    var daysLeft: Int {
        guard case .trial(let ends) = access else { return 0 }
        return max(0, Int(ceil(ends.timeIntervalSinceNow / 86400)))
    }

    /// The product the buy button sells here: `full` on iPhone and iPad, `mac` or `mac.upgrade` on the Mac.
    var buyID: String { PurchaseRules.buyID(platform, owned: ownsPhoneVersion ? [PurchaseRules.fullID] : []) }

    /// On the Mac, for an owner of the iPhone version: the price is the cheaper upgrade.
    var isMacUpgrade: Bool { buyID == PurchaseRules.macUpgradeID }

    /// 9.99, 24.99 or 14.99 (from the App Store, in the buyer's currency). The fallback shows only when the App Store did not answer.
    var price: String { products[buyID]?.displayPrice ?? PurchaseRules.fallbackPrice(buyID) }

    /// The App Store has answered with this device's products.
    var loaded: Bool { products[buyID] != nil }

    func load() async {
        do {
            let list = try await Product.products(for: PurchaseRules.allIDs)
            products = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            trial = products[PurchaseRules.trialID(platform)]
        } catch {
            self.error = loc("Can't reach the App Store. Check your connection.")
        }
        await refresh()
    }

    func refresh() async {
        var entitlements: [String: Date] = [:]
        for await result in Transaction.currentEntitlements {
            guard case .verified(let t) = result, t.revocationDate == nil else { continue }
            entitlements[t.productID] = t.originalPurchaseDate
        }
        ownsPhoneVersion = entitlements[PurchaseRules.fullID] != nil
        let decision = PurchaseRules.decide(platform, entitlements: entitlements)
        let owned = decision.owned
        var trialStart = decision.trialStart
        #if DEBUG
        if let shift = UserDefaults.standard.object(forKey: "debugTrialShift") as? Double, let s = trialStart {
            trialStart = s.addingTimeInterval(-shift)
        }
        #endif
        if owned {
            UserDefaults.standard.set(true, forKey: ownedKey)
            access = .owned
        } else if let s = trialStart {
            UserDefaults.standard.set(false, forKey: ownedKey)
            UserDefaults.standard.set(s, forKey: trialKey)
            access = Self.trialAccess(s)
        } else {
            UserDefaults.standard.set(false, forKey: ownedKey)
            // the App Store answered and knows of no trial: a new user (or the trial was refunded)
            access = .new
        }
    }

    private static func trialAccess(_ start: Date) -> Access {
        let ends = start.addingTimeInterval(Double(trialDays) * 86400)
        return ends > Date() ? .trial(ends: ends) : .expired
    }

    func startTrial() async { await buy(trial) }
    /// Buy the app: `full` on iPhone and iPad, the Mac purchase (or the upgrade) on the Mac.
    func buyApp() async { await buy(products[buyID]) }

    private func buy(_ product: Product?) async {
        guard let product else {
            await load()
            if trial == nil || !loaded { error = loc("Can't reach the App Store. Check your connection.") }
            return
        }
        busy = true
        defer { busy = false }
        do {
            switch try await product.purchase() {
            case .success(let result):
                if case .verified(let t) = result { await t.finish() }
                await refresh()
            case .pending:
                error = loc("The purchase is waiting for approval.")
            case .userCancelled:
                break
            @unknown default:
                break
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    func restore() async {
        busy = true
        defer { busy = false }
        do {
            try await AppStore.sync()
        } catch {
            self.error = error.localizedDescription
        }
        await refresh()
        if access != .owned { error = loc("No purchase found for this Apple Account.") }
    }

    /// The trial is ticking: check again when the app comes back.
    func recheck() {
        if case .trial(let ends) = access, ends <= Date() { access = .expired }
        Task { await refresh() }
    }

    #if DEBUG
    /// Test helper (Xcode runs only): pretend the trial started 8 days ago, or undo that.
    func debugExpireTrial(_ on: Bool) {
        if on { UserDefaults.standard.set(8 * 86400.0, forKey: "debugTrialShift") }
        else { UserDefaults.standard.removeObject(forKey: "debugTrialShift") }
        Task { await refresh() }
    }

    /// Xcode runs without the App Store products: skip the paywall.
    func debugUnlock() { access = .owned }
    #endif
}

/// Where feedback and support mail goes.
enum Support {
    /// Fill in the address that should receive feedback (empty hides the button).
    static let email = "bombocut.support@gmail.com"

    /// The privacy policy (GitHub Pages, from docs/privacy.html in the repo). Also goes into App Store Connect.
    static let privacyURL = URL(string: "https://krechkry.github.io/strih/privacy.html")!

    static func mailURL() -> URL? {
        guard !email.isEmpty else { return nil }
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        let subject = "BOMBOCUT \(v) feedback"
        let body = "\n\n\n---\niOS \(UIDevice.current.systemVersion)"
        var c = URLComponents()
        c.scheme = "mailto"
        c.path = email
        c.queryItems = [URLQueryItem(name: "subject", value: subject), URLQueryItem(name: "body", value: body)]
        return c.url
    }
}
