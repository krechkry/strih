import Foundation
import SonyMotion

/// The recommendation for every clip and how many ended where.
enum Advice {
    static func run(_ files: [URL], focal: Double?) {
        var lines = [String](repeating: "", count: files.count), groups = lines, answers = lines
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: files.count) { i in
            var line = files[i].deletingPathExtension().lastPathComponent, group = "cannot be read", answer = group
            do {
                let a = try GyroAdvice.of(files[i], focal: focal)
                answer = a.answer.rawValue
                group = [a.answer.rawValue, a.reason.rawValue, a.steadyShot.rawValue, a.needsFocal ? "focal has to be typed" : "focal known"].joined(separator: " | ")
                line += " | \(group) | " + (a.shake.map { String(format: "%.1f px of 4K", $0 * 3840) } ?? "") + " | \(a.label(.czech)): \(a.why(.czech)) \(a.next(.czech) ?? "")"
            } catch { line += " | \(error)" }
            lock.lock(); lines[i] = line; groups[i] = group; answers[i] = answer; lock.unlock()
        }
        lines.forEach { print($0) }
        for list in [answers, groups] {
            print("")
            for (what, n) in Dictionary(grouping: list, by: { $0 }).mapValues(\.count).sorted(by: { $0.value > $1.value }) { print(n, what) }
        }
    }
}
