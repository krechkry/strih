import Foundation

// More timelines in one project (Mac 2.0): the long cut lying, a short out of it standing. The project itself holds one of
// them in its own fields, as it always did, and here are the others whole. In the file that one is the first in the row:
// the one a phone shows and edits. A version that doesn't know this field carries it along (KeepUnknown), and the files the
// other timelines use count as the project's own everywhere (`mediaFiles`).

/// What a timeline is called.
struct TimelineTab: Codable, Hashable, Identifiable {
    var extra = Extra()
    var id: UUID
    var name: String
    /// The person (or Claude) called it so. Otherwise the name says its shape and changes with it.
    var named = false

    init(id: UUID, name: String, named: Bool = false) { (self.id, self.name, self.named) = (id, name, named) }
    enum CodingKeys: String, CodingKey { case extra, id, name, named }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        named = try c.decodeIfPresent(Bool.self, forKey: .named) ?? false
        extra = try c.decode(Extra.self, forKey: .extra)
    }
}

/// What a timeline is made in, when the person picked it: "2160p, 50 fps". What is nil goes by the footage. Only the
/// export asks for it, the edit is the same in any size.
struct VideoSize: Codable, Hashable {
    var extra = Extra()
    /// The shorter side of the picture.
    var side: Int?
    var fps: Double?

    /// nil when nothing is picked, so such a project is saved as it always was.
    init?(side: Int?, fps: Double?) {
        guard side != nil || fps != nil else { return nil }
        (self.side, self.fps) = (side, fps)
    }
    enum CodingKeys: String, CodingKey { case extra, side, fps }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        side = (try? c.decodeIfPresent(Int.self, forKey: .side)).flatMap { (240...4320).contains($0) ? $0 : nil }
        fps = (try? c.decodeIfPresent(Double.self, forKey: .fps)).flatMap { (10...120).contains($0) ? $0 : nil }
        extra = try c.decode(Extra.self, forKey: .extra)
    }
}

/// A timeline that isn't the one the project itself holds.
struct OtherTimeline: Codable, Hashable, Identifiable {
    var extra = Extra()
    var tab: TimelineTab
    /// Its whole edit: shape, clips, captions, tracks, parts, tempo. What belongs to the project (its name, when it was
    /// changed) isn't filled in.
    var video: Project
    var id: UUID { tab.id }

    init(tab: TimelineTab, video: Project) { (self.tab, self.video) = (tab, video.asTimeline(tab.id)) }
    enum CodingKeys: String, CodingKey { case extra, tab, video }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        tab = try c.decode(TimelineTab.self, forKey: .tab)
        video = try c.decode(Project.self, forKey: .video)
        extra = try c.decode(Extra.self, forKey: .extra)
    }
}

/// The row of timelines of a project.
struct Timelines: Codable, Hashable {
    var extra = Extra()
    /// The one the project itself holds, and its place in the row. In a file it is always the first one.
    var here: TimelineTab
    var at = 0
    /// The others, in the order of the row.
    var others: [OtherTimeline]

    init(here: TimelineTab, at: Int = 0, others: [OtherTimeline] = []) { (self.here, self.at, self.others) = (here, at, others) }
    enum CodingKeys: String, CodingKey { case extra, here, at, others }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        here = try c.decode(TimelineTab.self, forKey: .here)
        others = try c.decode([OtherTimeline].self, forKey: .others)
        at = min(max(0, try c.decodeIfPresent(Int.self, forKey: .at) ?? 0), others.count)
        extra = try c.decode(Extra.self, forKey: .extra)
    }

    var row: [TimelineTab] { var r = others.map(\.tab); r.insert(here, at: min(at, r.count)); return r }

    /// Only one, that nobody has named: nothing to write down.
    fileprivate func isPlain(in p: Project) -> Bool { others.isEmpty && here.id == p.id && !here.named }

    /// The same timelines in another order.
    fileprivate mutating func order(_ ids: [UUID]) {
        let all = Dictionary(others.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        at = ids.firstIndex(of: here.id) ?? 0
        others = ids.filter { $0 != here.id }.compactMap { all[$0] }
    }
}

extension Project {
    /// The timeline the project itself holds. One that never had another is called by the project's own id.
    var timelineID: UUID { timelines?.here.id ?? id }
    /// All of them, in the order of the row. A project with one timeline has one, too.
    var timelineIDs: [UUID] { timelines?.row.map(\.id) ?? [id] }
    var hasMoreTimelines: Bool { timelines?.others.isEmpty == false }

    /// Only the timeline it holds: what is played, drawn and exported.
    var alone: Project {
        guard timelines != nil else { return self }
        var p = self
        p.timelines = nil
        return p
    }
    /// The edits of all timelines, the one it holds first.
    var videos: [Project] { timelines.map { [self] + $0.others.map(\.video) } ?? [self] }

    /// Without what belongs to the project as a whole.
    fileprivate func asTimeline(_ id: UUID) -> Project {
        var p = self
        p.timelines = nil
        (p.id, p.name) = (id, "")
        (p.created, p.modified) = (Date(timeIntervalSinceReferenceDate: 0), Date(timeIntervalSinceReferenceDate: 0))
        p.cloudPhotos = nil
        return p
    }
    /// The edit of another timeline in this project's name.
    fileprivate func holding(_ video: Project, _ row: Timelines?) -> Project {
        var p = video
        (p.id, p.name, p.created, p.modified, p.cloudPhotos) = (id, name, created, modified, cloudPhotos)
        p.timelines = row
        return p
    }

    /// The project itself holds this timeline from now on. Nothing in any of them changes. False: it has no such timeline.
    @discardableResult
    mutating func hold(_ id: UUID) -> Bool {
        guard timelineID != id else { return true }
        guard var t = timelines, let new = t.others.first(where: { $0.id == id }) else { return false }
        let ids = t.row.map(\.id)
        t.others.append(OtherTimeline(tab: t.here, video: self))
        t.here = new.tab
        t.order(ids)
        self = holding(new.video, t)
        return true
    }
    func holding(_ id: UUID) -> Project? { var p = self; return p.hold(id) ? p : nil }
    /// The way it lies in a file: the first timeline is the one a phone sees.
    mutating func holdFirst() { if let first = timelines?.row.first { hold(first.id) } }

    /// Another timeline into the row. `mine`: what the first one is called, when there was only one.
    mutating func put(_ t: OtherTimeline, at: Int, mine: String) {
        var r = timelines ?? Timelines(here: TimelineTab(id: id, name: mine))
        var ids = r.row.map(\.id)
        guard !ids.contains(t.id) else { return }
        ids.insert(t.id, at: min(max(0, at), ids.count))
        r.others.append(t)
        r.order(ids)
        timelines = r
    }

    /// One timeline out of the row. The one beside it is held when it was this one. nil: it is the last one.
    mutating func drop(_ id: UUID) -> (timeline: OtherTimeline, at: Int)? {
        let ids = timelineIDs
        guard ids.count > 1, let at = ids.firstIndex(of: id) else { return nil }
        if timelineID == id { hold(ids[at > 0 ? at - 1 : 1]) }
        guard var t = timelines, let k = t.others.firstIndex(where: { $0.id == id }) else { return nil }
        let out = t.others.remove(at: k)
        t.order(ids.filter { $0 != id })
        // (back to a project like any other)
        timelines = t.isPlain(in: self) ? nil : t
        return (out, at)
    }

    mutating func move(timeline id: UUID, to at: Int) {
        guard var t = timelines else { return }
        var ids = t.row.map(\.id).filter { $0 != id }
        guard ids.count < timelineIDs.count else { return }
        ids.insert(id, at: min(max(0, at), ids.count))
        t.order(ids)
        timelines = t
    }

    mutating func call(timeline id: UUID, _ name: String, named: Bool = true) {
        // (also the only one can have a name of its own)
        guard var t = timelines ?? (named && id == self.id ? Timelines(here: TimelineTab(id: id, name: name)) : nil) else { return }
        if t.here.id == id { (t.here.name, t.here.named) = (name, named) } else if let k = t.others.firstIndex(where: { $0.id == id }) { (t.others[k].tab.name, t.others[k].tab.named) = (name, named) }
        timelines = t.isPlain(in: self) ? nil : t
    }

    /// What is done to the edits of the other timelines too (a file that is called something else now).
    mutating func eachOther(_ body: (inout Project) -> Void) {
        guard var t = timelines else { return }
        for k in t.others.indices { body(&t.others[k].video) }
        timelines = t
    }
}
