import Foundation

/// A change of the row of timelines itself. Doing one gives the change that takes it back, so a step back and forward
/// need nothing else.
enum TimelineTurn: Codable {
    /// `hold`: the project holds it then (the window shows it).
    case put(OtherTimeline, at: Int, hold: Bool)
    case drop(UUID)
    case name(UUID, String, named: Bool)
    case move(UUID, Int)

    var about: UUID {
        switch self { case let .put(t, _, _): t.id; case let .drop(id), let .name(id, _, _), let .move(id, _): id }
    }
    var drops: Bool { if case .drop = self { true } else { false } }
    var puts: Bool { if case .put = self { true } else { false } }
}

extension Project {
    /// Throws without changing anything.
    mutating func turn(_ t: TimelineTurn) throws -> TimelineTurn {
        let gone = EditError(L("This timeline isn't here any more.", "Tahle timeline už tu není."))
        switch t {
        case let .put(new, at, show):
            guard !timelineIDs.contains(new.id) else { throw EditError(L("This timeline is here already.", "Tahle timeline už tu je.")) }
            put(new, at: at, mine: Self.shapeName(canvas))
            if show { hold(new.id) }
            return .drop(new.id)
        case let .drop(id):
            guard timelineIDs.contains(id) else { throw gone }
            let shown = timelineID == id
            guard let (old, at) = drop(id) else { throw EditError(L("A project needs at least one timeline.", "Projekt musí mít aspoň jednu timeline.")) }
            return .put(old, at: at, hold: shown)
        case let .name(id, name, named):
            guard let was = tab(id) else { throw gone }
            call(timeline: id, name, named: named)
            return .name(id, was.name, named: was.named)
        case let .move(id, to):
            guard let was = timelineIDs.firstIndex(of: id) else { throw gone }
            move(timeline: id, to: to)
            return .move(id, was)
        }
    }

    /// The timelines as they are called in the window. One alone is called by its shape.
    var tabs: [TimelineTab] { timelines?.row ?? [TimelineTab(id: id, name: Self.shapeName(canvas))] }
    func tab(_ id: UUID) -> TimelineTab? { tabs.first { $0.id == id } }
    /// The name of the one it holds.
    var timelineName: String { tab(timelineID)?.name ?? "" }

    /// What a timeline is called until somebody names it.
    static func shapeName(_ c: Canvas) -> String {
        switch c.label {
        case "9:16": L("Vertical", "Na výšku")
        case "16:9": L("Horizontal", "Na šířku")
        case "1:1": L("Square", "Čtverec")
        default: c.label
        }
    }
    /// A name no other timeline has: "Short", "Short 2".
    func freeName(_ base: String, but id: UUID? = nil) -> String {
        let have = Set(tabs.filter { $0.id != id }.map { $0.name.lowercased() })
        return have.contains(base.lowercased()) ? (2...).lazy.map { "\(base) \($0)" }.first { !have.contains($0.lowercased()) }! : base
    }
    /// A name made from the shape changes with the shape.
    mutating func nameByShape(since old: Canvas) {
        guard let t = timelines?.here, !t.named, Self.shapeName(old) != Self.shapeName(canvas) else { return }
        call(timeline: t.id, freeName(Self.shapeName(canvas), but: t.id), named: false)
    }

    /// A timeline by its name, its number in the row ("2") or the start of its id.
    func timeline(called s: String) throws -> TimelineTab {
        let all = tabs, word = s.trimmingCharacters(in: .whitespaces).lowercased()
        if let t = all.first(where: { $0.name.lowercased() == word }) { return t }
        if let n = Int(word), all.indices.contains(n - 1) { return all[n - 1] }
        if word.count >= 4, let t = all.first(where: { $0.id.uuidString.lowercased().hasPrefix(word) }) { return t }
        throw EditError("there is no timeline \"\(s)\", only \(all.map { "\"\($0.name)\"" }.joined(separator: ", "))")
    }
}
