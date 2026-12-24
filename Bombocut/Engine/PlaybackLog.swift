import Foundation

/// The last few things the preview player did (play, pause and who asked, status changes, rebuilds), to find out
/// why playback stops. Kept in memory only.
enum PlaybackLog {
    nonisolated(unsafe) private static var lines: [String] = []
    private static let lock = NSLock()
    private static let start = Date()

    static func add(_ line: String) {
        lock.lock()
        defer { lock.unlock() }
        lines.append(String(format: "%.2f ", Date().timeIntervalSince(start)) + line)
        if lines.count > 80 { lines.removeFirst(lines.count - 80) }
    }

    /// The last time the preview stopped by itself, in one line: the error's number and how much the preview played.
    /// Kept for a week, so a feedback mail written after starting the app again can carry it (`Support.mailURL`, where
    /// the user sees it). Numbers only: no names, no files.
    static func trouble(_ error: Error?, video: Int, sound: Int, more: String = "") {
        var parts = [error.map(code) ?? "no error", "video \(video)", "sound \(sound)"]
        if !more.isEmpty { parts.append(more) }
        let line = parts.joined(separator: ", ")
        add("trouble: " + line)
        UserDefaults.standard.set([line, String(Int(Date().timeIntervalSince1970))], forKey: troubleKey)
    }

    static let troubleKey = "previewTrouble"

    static var lastTrouble: String? {
        guard let a = UserDefaults.standard.stringArray(forKey: troubleKey), a.count == 2, let t = Double(a[1]),
              Date().timeIntervalSince1970 - t < 7 * 86_400 else { return nil }
        return a[0]
    }

    /// "AVFoundation -11821 / 1650549857": the error's number and the one under it.
    static func code(_ error: Error) -> String {
        let e = error as NSError
        let name = e.domain.replacingOccurrences(of: "ErrorDomain", with: "")
        let under = (e.userInfo[NSUnderlyingErrorKey] as? NSError).map { " / \($0.code)" } ?? ""
        return "\(name) \(e.code)\(under)"
    }

    static var text: String {
        lock.lock()
        defer { lock.unlock() }
        return lines.joined(separator: "\n")
    }
}
