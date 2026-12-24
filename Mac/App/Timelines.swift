import SwiftUI
@testable import Bombocut

// More timelines in one project: which one is seen, new ones, and their tabs in the top bar. The footage and the folders
// belong to the project, everything on the timeline to one timeline.

/// How a timeline was left: what the person comes back to.
struct Spot {
    var range: ClosedRange<Double>?, heights: [String: Double] = [:], line: Double?
    var picks: [Pick] = [], aside: [Pick] = []
    // (these only while the project is open)
    var time = 0.0, zoom: Double?, picked: Set<UUID> = [], cutAt: UUID?, track = 0, byText = false
    var spans: [[Double]: ClosedRange<Double>?] = [:], pushed: [UUID: Double] = [:]

    init() {}
    init(_ l: ShotList.Left) {
        if let m = l.marked, m.count == 2, m[0] < m[1] { range = m[0]...m[1] }
        (heights, line, picks) = (l.heights ?? [:], l.line, l.picks ?? [])
    }
    var kept: ShotList.Left {
        ShotList.Left(marked: range.map { [$0.lowerBound, $0.upperBound] }, heights: heights.isEmpty ? nil : heights, line: line, picks: picks.isEmpty && aside.isEmpty ? nil : picks + aside)
    }
}

extension Session {
    /// The one that is seen.
    var timeline: UUID { doc.timeline }
    var tabs: [TimelineTab] { doc.project.tabs }

    /// A job has finished for another timeline than the one that is seen: nothing here is picked and the playhead stays.
    var isAway: Bool { Self.home.map { $0 != timeline } ?? false }

    /// A task whose changes belong to the timeline that is seen now, also when the person goes to another one meanwhile.
    @discardableResult
    func job(@_implicitSelfCapture _ go: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        Self.$home.withValue(Self.home ?? timeline) { Task { await go() } }
    }

    /// Another timeline is seen than `old`: what was picked and marked there waits there, and what was left here is back.
    func settle(from old: UUID) {
        var o = Spot()
        (o.range, o.heights, o.line, o.picks, o.aside) = (range, heights, line, picks, aside)
        (o.time, o.picked, o.cutAt, o.track, o.byText) = (stage.time, picked, cutAt, track, byText)
        (o.spans, o.pushed) = (spans, pushed)
        o.zoom = zoom.level > 0.02 ? zoom.px : nil
        spots[old] = o
        let n = spots[timeline] ?? Spot()
        stage.pause()
        hearing?.cancel()
        (inPicture, matte, peek, opened, fresh, newText, newPart, newborn) = (nil, nil, nil, nil, nil, nil, nil, nil)
        (slipping, pickedKeys, added) = (false, [], [:])
        if let c = n.cutAt, p.still(n.picked, cut: c) == n.picked, !n.picked.isEmpty { pickCut(before: c) } else { picked = p.still(n.picked, cut: nil) }
        (heights, line, track, byText) = (n.heights, n.line, min(n.track, max(0, p.captionTracks.count - 1)), n.byText)
        range = p.marked(n.range)
        (spans, pushed, picks, aside) = (n.spans, n.pushed, n.picks, n.aside)
        if !picks.isEmpty || !aside.isEmpty { placePicks() }
        // (the steps of a podcast or a vlog belong to the timeline that is one)
        if tab == .guide, p.rig == nil { tab = .shots }
        stage.show(played(p), at: min(n.time, max(0, p.duration - stage.frame)))
        if let px = n.zoom { Task { try? await Task.sleep(for: .milliseconds(60)); zoom.view?.zoom(to: px, about: nil) } }
        keepShots()
    }

    // MARK: New ones

    /// A copy of a timeline, or of its marked part, at the end of the row, where the plus is. `shape` nil: in the same one.
    /// `again`: one more of the same, right beside it.
    func copyTimeline(_ from: UUID? = nil, part r: ClosedRange<Double>? = nil, shape: Canvas? = nil, again: Bool = false) {
        let from = from ?? timeline, here = timeline
        Keys.keepWriting()
        var d = doc
        guard export?.running != true, d.look(at: from) else { return }
        let to = shape.flatMap { abs($0.aspect - d.project.canvas.aspect) > 0.005 ? $0 : nil }, at = again ? (d.project.timelineIDs.firstIndex(of: from) ?? 0) + 1 : .max
        let name = again ? d.project.timelineName : nil, said = L("New timeline", "Nová timeline")
        func put(_ t: OtherTimeline) {
            // (somebody who went elsewhere meanwhile isn't taken away from there)
            let show = timeline == here
            guard turn(.put(t, at: at, hold: show), said) else { return }
            if !show { Desk.shared.say(L("The timeline “\(t.tab.name)” is ready, it is in the bar at the top.", "Timeline „\(t.tab.name)“ je hotová, najdeš ji nahoře v liště.")) }
        }
        guard let to else {
            Task { do { put(try await NewTimeline.copy(of: d, part: r, name: name)) } catch { Desk.shared.say(inWords(error), bad: true) } }
            return
        }
        stage.pause()
        work(L("Fitting the picture into \(ShapeMenu.name(to))", "Přizpůsobuju obraz: \(ShapeMenu.name(to))")) { w in put(try await NewTimeline.copy(of: d, part: r, shape: to, name: name) { w.part = $0 }) }
    }

    func emptyTimeline() {
        Keys.keepWriting()
        let t = NewTimeline.empty(in: doc)
        turn(.put(t, at: .max, hold: true), L("New timeline", "Nová timeline"))
    }

    func delete(timeline id: UUID) {
        guard tabs.count > 1, let t = doc.project.tab(id) else { return }
        Keys.keepWriting()
        if turn(.drop(id), L("Delete a timeline", "Smazat timeline")) { Desk.shared.say(L("The timeline “\(t.name)” is deleted. \(Act.undo.keyName) takes it back.", "Timeline „\(t.name)“ je smazaná. \(Act.undo.keyName) ji vrátí.")) }
    }

    func rename(timeline id: UUID, _ name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let was = doc.project.tab(id), n != was.name else { return }
        // (an empty name is the one it had by itself)
        guard !n.isEmpty || was.named else { return }
        let c = doc.project.holding(id)?.canvas ?? p.canvas
        turn(n.isEmpty ? .name(id, doc.project.freeName(Project.shapeName(c), but: id), named: false) : .name(id, doc.project.freeName(n, but: id), named: true), L("Rename a timeline", "Přejmenovat timeline"))
    }

    func move(timeline id: UUID, to at: Int) {
        guard doc.project.timelineIDs.firstIndex(of: id) != at else { return }
        let first = tabs.first?.id
        guard turn(.move(id, at), L("Order of timelines", "Pořadí timelin")), let now = tabs.first, now.id != first else { return }
        Desk.shared.say(L("“\(now.name)” is the first one now, that is the one an iPhone shows.", "První je teď „\(now.name)“, tu ukáže i iPhone."))
    }
}
