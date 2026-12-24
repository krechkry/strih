import Foundation

/// Long work for a program that doesn't wait long. The Claude app gives up on a tool after about a minute, measuring
/// footage or an export takes more. So the work goes on here by itself: the answer says how far it is, and the same call
/// again waits for the rest and gets the result.
@MainActor
final class Patience {
    /// How long one answer may take, in seconds.
    static var limit = 45.0

    /// How far the work is, for the answer and for the window.
    final class Meter: @unchecked Sendable {
        private let lock = NSLock()
        private var now: (part: Double?, note: String?) = (nil, nil)
        private var listener: (@Sendable (Double?, String?) -> Void)?

        func tell(_ part: Double?, _ note: String?) {
            let l = lock.withLock { now = (part ?? now.part, note ?? now.note); return listener }
            l?(part, note)
        }
        func listen(_ l: @escaping @Sendable (Double?, String?) -> Void) { lock.withLock { listener = l } }
        var text: String { lock.withLock { [now.part.map { "\(Int($0 * 100)) %" }, now.note].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ") } }
    }
    @TaskLocal static var meter: Meter?

    private final class Work {
        let meter = Meter()
        var end: Result<ToolOutput, Error>?
        var ended = Date.distantFuture
        /// The project as it was when the work began.
        var stamp: Date?
        /// Calls that wait for it now.
        var waiting = 0
        /// Worth keeping long: something was changed or made, doing it again would do it twice.
        var lasts = false
    }
    /// Work whose result nobody has yet.
    private var works: [String: Work] = [:]
    /// The last change of each project. What is asked for after it waits for it, also when both came at once.
    private var last: [String: Work] = [:]

    /// How long a result waits to be picked up: a picture or a text is soon old.
    static var keeps = (short: 120.0, long: 3600.0)

    /// `changes`: it changes the project. `makes`: it makes a file or a project. `stamp`: when the project was changed last.
    func run(_ tool: String, _ args: [String: Any], changes: Bool = false, makes: Bool = false, stamp: @escaping @MainActor () -> Date? = { nil }, _ body: @escaping @MainActor () async throws -> ToolOutput) async throws -> ToolOutput {
        let key = tool + ((try? JSONSerialization.data(withJSONObject: args, options: .sortedKeys)).map { String(decoding: $0, as: UTF8.self) } ?? ""), project = args["project"] as? String
        works = works.filter { $0.value.end == nil || Date().timeIntervalSince($0.value.ended) < ($0.value.lasts ? Self.keeps.long : Self.keeps.short) }
        last = last.filter { $0.value.end == nil }
        // (two same changes that came together are two changes, a read is the same for both)
        var old = works[key].flatMap { $0.waiting > 0 && changes ? nil : $0 }
        // (looked at before the project was changed: look again)
        if let o = old, o.end != nil, !o.lasts, o.stamp != stamp() { old = nil }
        let w = old ?? Work()
        if old == nil {
            w.lasts = changes || makes
            works[key] = w
            let before = project.flatMap { last[$0] }
            if changes, let project { last[project] = w }
            Self.$meter.withValue(w.meter) {
                _ = Task {
                    while let b = before, b.end == nil { try? await Task.sleep(for: .milliseconds(15)) }
                    w.stamp = stamp()
                    do { w.end = .success(try await body()) } catch { w.end = .failure(error) }
                    w.ended = Date()
                }
            }
        }
        w.waiting += 1
        defer { w.waiting -= 1 }
        let end = Date(timeIntervalSinceNow: Self.limit)
        while w.end == nil, Date() < end, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(15)) }
        // (the other side gave up on this call: what comes out waits for the same call again)
        try Task.checkCancellation()
        guard let r = w.end else {
            let far = w.meter.text
            return .text("still working on it\(far.isEmpty ? "" : ": " + far). It goes on by itself, nothing is lost. Call \(tool) again with exactly the same arguments to get the result")
        }
        if works[key] === w { works[key] = nil }
        let out = try r.get()
        if makes, project != nil, w.stamp != stamp(), case .text(let t) = out { return .text(t + "\nnote: the project was changed after this began, so the change isn't in it. Call it again if you want one with the change") }
        return out
    }
}
