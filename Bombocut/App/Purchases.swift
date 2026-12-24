import Foundation
import StoreKit
import SwiftUI

/// One price, no subscription, nothing locked: everything works for 7 days, then you buy it once or the app stops.
/// App Store rule 3.1.1: a free trial of a paid unlock is a $0 non-consumable named like "7-day Free Trial".
@MainActor
final class Purchases: ObservableObject {
    static let shared = Purchases()

    static let trialID = "cz.krechler.bombocut.trial"
    static let fullID = "cz.krechler.bombocut.full"
    static let trialDays = 7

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
    @Published private(set) var trial: Product?
    @Published private(set) var full: Product?
    @Published private(set) var busy = false
    @Published var error: String?

    private var updates: Task<Void, Never>?
    private let ownedKey = "ownedFull"
    private let trialKey = "trialStart"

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
        Task { await load(quiet: true) }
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

    /// 9.99 (from the App Store, in the buyer's currency). The fallback shows only when the App Store did not answer.
    var price: String { full?.displayPrice ?? "$9.99" }

    /// `quiet`: nobody asked for the prices (the start of the app), so being offline is no news. Said out loud it
    /// waited and came up as an alert over the export page, with nothing being bought (iOS 1.5.2 46).
    func load(quiet: Bool = false, from store: ([String]) async throws -> [Product] = { try await Product.products(for: $0) }) async {
        do {
            let products = try await store([Self.trialID, Self.fullID])
            trial = products.first { $0.id == Self.trialID }
            full = products.first { $0.id == Self.fullID }
        } catch {
            if !quiet { self.error = Self.noStore }
        }
        await refresh()
    }

    private static var noStore: String { loc("Can't reach the App Store. Check your connection.") }

    /// Why it didn't work. No connection has words of our own: the system's can be just a code
    /// ("NSURLErrorDomain error -1009").
    static func why(_ error: Error) -> String {
        if case StoreKitError.networkError = error { return noStore }
        return error is URLError ? noStore : error.localizedDescription
    }

    func refresh() async {
        var owned = false
        var trialStart: Date?
        for await result in Transaction.currentEntitlements {
            guard case .verified(let t) = result, t.revocationDate == nil else { continue }
            if t.productID == Self.fullID { owned = true }
            if t.productID == Self.trialID { trialStart = t.originalPurchaseDate }
        }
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

    func startTrial() async { await buy { $0.trial } }
    func buyFull() async { await buy { $0.full } }

    private func buy(_ wanted: (Purchases) -> Product?) async {
        busy = true
        defer { busy = false }
        // the products didn't come at the start (offline): fetched now and the same tap goes on (it used to do
        // nothing the first time, audit 1.5.2)
        if wanted(self) == nil { await load(quiet: true) }
        guard let product = wanted(self) else {
            error = Self.noStore
            return
        }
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
            self.error = Self.why(error)
        }
    }

    func restore() async {
        busy = true
        defer { busy = false }
        var answer: String? = loc("No purchase found for this Apple Account.")
        do {
            try await AppStore.sync()
        } catch StoreKitError.userCancelled {
            answer = nil
        } catch {
            // no connection and the like: "no purchase found" sent people who had paid to pay again
            answer = Self.why(error)
        }
        await refresh()
        error = access == .owned ? nil : answer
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

    /// The kind of device, "iPhone17,1".
    static let model: String = {
        var u = utsname()
        uname(&u)
        return withUnsafeBytes(of: &u.machine) { b in String(decoding: b.prefix { $0 != 0 }, as: UTF8.self) }
    }()

    static func mailURL() -> URL? {
        guard !email.isEmpty else { return nil }
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        let subject = "BOMBOCUT \(v) feedback"
        // what helps to find a bug, at the end of the mail where the user sees it (and can delete it): the kind of
        // iPhone, the system, and the numbers of the last preview that stopped by itself. Nothing about the user.
        var facts = ["\(model), iOS \(UIDevice.current.systemVersion)"]
        if let t = PlaybackLog.lastTrouble { facts.append("Preview: \(t)") }
        let body = "\n\n\n---\n" + facts.joined(separator: "\n")
        var c = URLComponents()
        c.scheme = "mailto"
        c.path = email
        c.queryItems = [URLQueryItem(name: "subject", value: subject), URLQueryItem(name: "body", value: body)]
        return c.url
    }
}
