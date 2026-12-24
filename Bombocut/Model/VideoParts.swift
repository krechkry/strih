import Foundation

/// A part of the video: the intro, an interview, the end (Mac 2.0). It runs from its start to the start of the next one,
/// the last one to the end. Saved with the project; a version that doesn't know them plays the same video.
struct VideoPart: Codable, Hashable, Identifiable {
    var extra = Extra()
    var id = UUID()
    var name: String
    /// Which of the colors it has (`colors`, a higher number starts again).
    var color = 0
    /// Seconds on the timeline.
    var start: Double

    static let colors = 8
    /// The shortest a part can be, in seconds.
    static let shortest = 0.2

    init(id: UUID = UUID(), name: String, color: Int = 0, start: Double) {
        (self.id, self.name, self.color, self.start) = (id, name, color, start)
    }
    enum CodingKeys: String, CodingKey { case extra, id, name, color, start }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decode(String.self, forKey: .name)
        color = try c.decodeIfPresent(Int.self, forKey: .color) ?? 0
        start = try c.decode(Double.self, forKey: .start)
        extra = try c.decode(Extra.self, forKey: .extra)
    }
}

extension Project {
    /// Every part and where it ends, in the order of time.
    var partSpans: [(part: VideoPart, end: Double)] {
        guard let all = parts, !all.isEmpty else { return [] }
        let long = duration
        return all.indices.compactMap { k in
            let end = k + 1 < all.count ? min(long, all[k + 1].start) : long
            return end > all[k].start ? (all[k], end) : nil
        }
    }

    mutating func setParts(_ new: [VideoPart]) {
        parts = new.isEmpty ? nil : new.sorted { $0.start < $1.start }
    }

    /// A new part from `t` on. The first one that doesn't begin at the start of the video makes two: what is before it
    /// is a part, too. nil: another one begins right there.
    @discardableResult
    mutating func addPart(at t: Double, id: UUID = UUID(), name: (Int) -> String) -> UUID? {
        var all = parts ?? []
        let t = max(0, min(t, duration)), from = t < VideoPart.shortest ? 0 : t
        guard duration - from >= VideoPart.shortest, !all.contains(where: { abs($0.start - from) < VideoPart.shortest }) else { return nil }
        if all.isEmpty, from > 0 { all.append(VideoPart(id: Self.partID(id), name: name(1), color: 0, start: 0)) }
        // the color its neighbours don't have
        let near = Set([all.last { $0.start < from }, all.first { $0.start > from }].compactMap { $0.map { $0.color % VideoPart.colors } })
        let used = Dictionary(grouping: all, by: { $0.color % VideoPart.colors }).mapValues(\.count)
        let color = (0..<VideoPart.colors).filter { !near.contains($0) }.min { (used[$0] ?? 0, $0) < (used[$1] ?? 0, $1) } ?? 0
        all.append(VideoPart(id: id, name: name(all.count + 1), color: color, start: from))
        setParts(all)
        return id
    }
    /// The part made together with this one.
    private static func partID(_ id: UUID) -> UUID {
        var b = id.uuid
        b.0 ^= 0xA5
        return UUID(uuid: b)
    }

    mutating func editPart(_ id: UUID, _ body: (inout VideoPart) -> Void) {
        guard let k = parts?.firstIndex(where: { $0.id == id }) else { return }
        let from = parts![k].start
        body(&parts![k])
        parts![k].start = from
    }

    /// The start of a part goes elsewhere, never over the parts beside it.
    mutating func movePart(_ id: UUID, to t: Double) {
        guard let all = parts, let k = all.firstIndex(where: { $0.id == id }) else { return }
        let low = k > 0 ? all[k - 1].start + VideoPart.shortest : 0, high = (k + 1 < all.count ? all[k + 1].start : duration) - VideoPart.shortest
        guard high >= low else { return }
        parts![k].start = min(high, max(low, t))
    }

    /// What it was belongs to the part before it. When it was the first one, the next one begins where it did.
    mutating func removePart(_ id: UUID) {
        guard var all = parts, let k = all.firstIndex(where: { $0.id == id }) else { return }
        if k == 0, all.count > 1 { all[1].start = all[0].start }
        all.remove(at: k)
        setParts(all)
    }
}
