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
        var text: String { lock.withLock { [now.part.map { "\(Int($0 * 100)) %" }, now.note].compactMap { $0 }.joined(separator: ", ") } }
    }
    @TaskLocal static var meter: Meter?

    private final class Work { let meter = Meter(); var end: Result<ToolOutput, Error>? }
    private var works: [String: Work] = [:]

    func run(_ tool: String, _ args: [String: Any], _ body: @escaping @MainActor () async throws -> ToolOutput) async throws -> ToolOutput {
        let key = tool + ((try? JSONSerialization.data(withJSONObject: args, options: .sortedKeys)).map { String(decoding: $0, as: UTF8.self) } ?? "")
        let w = works[key] ?? Work()
        if works[key] == nil {
            works[key] = w
            Self.$meter.withValue(w.meter) {
                _ = Task { do { w.end = .success(try await body()) } catch { w.end = .failure(error) } }
            }
        }
        let end = Date(timeIntervalSinceNow: Self.limit)
        while w.end == nil, Date() < end { try? await Task.sleep(for: .milliseconds(15)) }
        guard let r = w.end else {
            let far = w.meter.text
            return .text("still working on it\(far.isEmpty ? "" : ": " + far). It goes on by itself, nothing is lost. Call \(tool) again with exactly the same arguments to get the result")
        }
        works[key] = nil
        return try r.get()
    }
}
