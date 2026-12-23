import CryptoKit
import Foundation

/// What syncing projects decides, apart from iCloud so it can be tested (iOS 1.5.2 41). The one rule over all of
/// them: no version of a project with work of its own is replaced or removed before it is saved as a project next
/// to the one that stays.
enum SyncRules {
    /// The note of a project as far as deciding needs it.
    struct Side: Equatable {
        var modified: Date
        /// In iCloud and not deleted or stopped.
        var live = true
        var deleted = false
        /// The changes this one was made on top of, oldest first (seconds since 1970). Nil or empty: not known
        /// (written by 1.5.1 or older).
        var history: [Double]?
        /// Needs a newer BOMBOCUT: never written from here.
        var foreign = false
    }

    enum Step: Equatable {
        case nothing
        /// Both the same: only remembered as synced.
        case synced
        /// Up it goes (`force`: also over a deleted or stopped note).
        case send(force: Bool)
        /// Not synced any more, the project stays here.
        case forget
        /// Deleted on another device, nothing here it didn't have.
        case delete
        /// The version in iCloud replaces the one here.
        case take
        /// The version here becomes a project of its own first, then iCloud's replaces it.
        case copyMineThenTake
        /// iCloud's version comes as a project of its own, then the one here goes up.
        case copyTheirsThenSend
        /// The version here becomes a project of its own, the original goes (its note can't be written from here).
        case copyMineThenDelete
    }

    static func same(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.001 }

    static func contains(_ history: [Double]?, _ t: Double) -> Bool { (history ?? []).contains { same($0, t) } }

    /// Whether a version with this past was made on top of the change `base` (or can't be told apart from one that
    /// was: the past isn't known, or starts later).
    static func follows(_ n: Side, _ base: Double) -> Bool {
        if same(n.modified.timeIntervalSince1970, base) { return true }
        guard let h = n.history, let first = h.first else { return true }
        return contains(h, base) || base < first
    }

    /// What to do with a project on this device. `base`: its change at the last sync here; `note`: what iCloud has;
    /// `wanted`: it should be syncing.
    static func step(mine: Date, base: Double?, note: Side?, wanted: Bool) -> Step {
        let m = mine.timeIntervalSince1970
        guard let n = note, n.deleted || n.live else {
            return wanted ? .send(force: true) : base != nil ? .forget : .nothing
        }
        let t = n.modified.timeIntervalSince1970
        // this very version is part of what iCloud has now
        let included = same(m, t) || contains(n.history, m)
        let changedHere = !(base.map { same(m, $0) } ?? false) && !included
        // synced from here once, but what iCloud has now was made without it (both sent while offline)
        let lost = !changedHere && !included && !follows(n, m)
        if n.deleted {
            if !changedHere && !lost { return .delete }
            guard wanted || base != nil else { return .nothing }
            return n.foreign ? .copyMineThenDelete : .send(force: true)
        }
        if same(m, t) { return .synced }
        if !changedHere { return lost ? .copyMineThenTake : .take }
        if n.foreign { return .copyMineThenTake }
        let changedThere = base.map { !same(t, $0) } ?? true
        return changedThere ? .copyTheirsThenSend : .send(force: false)
    }

    /// Two devices sent the same project while offline: iCloud kept `winner` and put `other` aside. Whether `other`
    /// has work the winner doesn't.
    static func needsCopy(_ other: Side, winner: Side?) -> Bool {
        guard other.live else { return false }
        guard let w = winner else { return true }
        let t = other.modified.timeIntervalSince1970
        return !same(t, w.modified.timeIntervalSince1970) && !contains(w.history, t)
    }

    /// The past of a change sent on top of `previous` (or, with no note there, on top of this device's last sync).
    static func history(after previous: Side?, base: Double?, now: Date) -> [Double] {
        var h = previous?.history ?? []
        if let p = previous?.modified.timeIntervalSince1970 ?? base, !contains(h, p) { h.append(p) }
        h.removeAll { same($0, now.timeIntervalSince1970) }
        return Array(h.suffix(400))
    }

    /// The id of the copy made from one version of a project: the same on every device, so two devices that both
    /// save it don't make two.
    static func copyID(of id: UUID, modified: Date) -> UUID {
        let ms = Int64((modified.timeIntervalSince1970 * 1000).rounded())
        var b = Array(SHA256.hash(data: Data("\(id.uuidString)|\(ms)".utf8)).prefix(16))
        b[6] = b[6] & 0x0F | 0x50   // a proper (name based) UUID
        b[8] = b[8] & 0x3F | 0x80
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }

    /// "Name (iPad, 17. 11. 10:43)": which device, and when it was changed there.
    static func copyName(_ name: String, device: String, modified: Date) -> String {
        let df = DateFormatter()
        df.dateFormat = "d. M. HH:mm"
        return name + " (" + (device.isEmpty ? "?" : device) + ", " + df.string(from: modified) + ")"
    }
}

/// The versions of a file iCloud put aside when two devices wrote it at once.
struct AsideVersions: Sendable {
    struct Version: @unchecked Sendable {
        /// Nil: not on this device yet.
        var data: Data?
        /// Its work is safe: iCloud may forget it.
        var settle: () -> Void
    }

    var of: @Sendable (URL) -> [Version]

    static let icloud = AsideVersions { url in
        (NSFileVersion.unresolvedConflictVersionsOfItem(at: url) ?? []).map { v in
            var data: Data?
            var err: NSError?
            // (reading through the coordinator downloads it when it isn't here)
            NSFileCoordinator().coordinate(readingItemAt: v.url, options: [], error: &err) { data = try? Data(contentsOf: $0) }
            return Version(data: data) {
                v.isResolved = true
                var err: NSError?
                NSFileCoordinator().coordinate(writingItemAt: url, options: [], error: &err) { _ in try? v.remove() }
            }
        }
    }
}

/// Texts in saved files, to find the media something mentions, also in parts this version doesn't understand.
enum Mentions {
    /// Every text and key in a JSON file. Nil when it can't be read as JSON (then nobody knows what it mentions).
    static func texts(in data: Data) -> Set<String>? {
        guard let top = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) else { return nil }
        var out = Set<String>()
        func walk(_ v: Any) {
            if let s = v as? String { out.insert(s) }
            else if let a = v as? [Any] { a.forEach(walk) }
            else if let o = v as? [String: Any] { for (k, x) in o { out.insert(k); walk(x) } }
        }
        walk(top)
        return out
    }

    /// The `files` those texts name. `loosely`: also when a text only contains the file's name without its
    /// extension (a newer version may name files in a way of its own).
    static func files(_ files: some Sequence<String>, in texts: Set<String>, loosely: Bool) -> Set<String> {
        var out = Set<String>()
        for f in files {
            if texts.contains(f) { out.insert(f); continue }
            guard loosely else { continue }
            let stem = (f as NSString).deletingPathExtension
            if !stem.isEmpty, texts.contains(where: { $0.contains(stem) }) { out.insert(f) }
        }
        return out
    }
}
