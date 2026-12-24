import Foundation

// A name on the picture changed by hand in the window: its words, its side, the look all of them share.

extension Project {
    /// The places of a name and of the title under it.
    func name(of id: UUID) -> (name: Int, title: Int?)? {
        guard let g = overlays.first(where: { $0.id == id })?.tag?.group else { return nil }
        return names.first { overlays[$0.name].tag?.group == g }
    }

    /// Other words. An empty title goes away, a new one comes under the name. It stays at its edge.
    /// `keep`: while it is being written an empty title stays there, only it isn't seen.
    mutating func retell(_ id: UUID, name: String, title: String, keep: Bool = false) {
        let was = self
        guard let d = nameDress, let at = self.name(of: id) else { return }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines), title = title.trimmingCharacters(in: .whitespacesAndNewlines), o = overlays[at.name], g = o.tag!.group
        if !name.isEmpty { overlays[at.name].kind = .text(name) }
        if let k = at.title {
            if title.isEmpty, !keep { overlays.remove(at: k) } else { overlays[k].kind = .text(title) }
        } else if !title.isEmpty {
            var t = Overlay(kind: .text(title), start: o.start, duration: o.duration)
            t.id = .made(from: g.uuidString, "title")
            while overlays.contains(where: { $0.id == t.id }) { t.id = .made(from: t.id.uuidString, "again") }
            t.tag = NameTag(group: g, title: true, side: o.tag!.side)
            if t.duration > 1 { t.start += LowerThird.late; t.duration -= LowerThird.late }
            placeNewOverlay(&t)
            overlays.append(t)
            sortIn([t.id])
            closeTracks(since: was)
        }
        if let at = self.name(of: id) ?? names.first(where: { overlays[$0.name].tag?.group == g }) { lay(at.name, at.title, d) }
    }

    /// A title that found its track above the name leaves the one it came on empty: that one goes.
    mutating func closeTracks(since was: Project) {
        guard tracks == nil else { return }
        func empty(_ p: Project) -> [Int] { let used = Set(p.overlayLanes.values), top = used.max() ?? 1; return top > 2 ? (2..<top).filter { !used.contains($0) } : [] }
        let new = Set(empty(self)).subtracting(empty(was))
        guard !new.isEmpty else { return }
        lieOn(overlayLanes.mapValues { l in l - new.filter { $0 < l }.count })
    }

    /// This name to another side of the picture, the others stay.
    mutating func turnName(_ id: UUID, to side: NameTag.Side) {
        guard let d = nameDress, let at = name(of: id) else { return }
        for k in [at.name, at.title].compactMap({ $0 }) { overlays[k].tag?.side = side }
        lay(at.name, at.title, d)
    }

    /// All names in one of the ready looks. Their size, movement and line stay.
    mutating func dressNames(_ look: LowerThird.Look, _ color: RGBA?) {
        guard var d = nameDress else { return }
        let n = LowerThird.dress(look, color, for: canvas), sizes = (d.name.size, d.title.size)
        (d.name, d.title) = (n.name, n.title)
        (d.name.size, d.title.size) = sizes
        dressNames(d)
    }
    /// The look they wear, when it is one of the ready ones, and its color.
    var nameLook: (look: LowerThird.Look, color: RGBA?)? {
        guard let d = nameDress else { return nil }
        if !d.name.box { return (.plain, d.title.text.near(.white) ? nil : d.title.text) }
        return d.name.boxColor.near(.offBlack) ? (.color, d.title.boxColor) : (.box, d.name.boxColor)
    }

    /// The style of one of them set by hand goes on all: on all names, or on all titles.
    mutating func restyleNames(_ id: UUID, _ st: CaptionStyle) {
        guard var d = nameDress, let o = overlays.first(where: { $0.id == id }), let tag = o.tag else { return }
        // (a long one was made smaller to fit, that isn't the size of all)
        let resized = abs(st.size - o.style.size) > 1e-6
        if tag.title { let was = d.title.size; d.title = st; if !resized { d.title.size = was } } else { let was = d.name.size; d.name = st; if !resized { d.name.size = was } }
        // (the largest of them says how big all are)
        if resized { for k in overlays.indices where overlays[k].tag?.title == tag.title { overlays[k].style.size = st.size } }
        dressNames(d)
    }
}
