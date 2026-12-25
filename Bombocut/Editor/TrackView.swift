import SwiftUI

// MARK: What the tracker really did, to draw (iOS 1.6 06)

/// Every frame the tracker followed, as it saw it: for the points and their paths while it works, and for the
/// Track panel afterwards. Lives while the app runs, never in the project (the project keeps only the path).
@MainActor
final class TrackTrace {
    private(set) var looks: [(t: Double, look: TrackLook)] = []
    /// The way it goes now, so a point's path is drawn from where it came from.
    private(set) var forward = true

    var kind: TrackKind? { looks.first?.look.kind }

    /// About five minutes of footage with its points; past that only the area and how sure it was (memory).
    static let most = 9000

    func add(_ t: Double, _ all: TrackLook) {
        var look = all
        if looks.count >= Self.most {
            look.spots = []
            look.dropped = []
        }
        if let l = looks.last, t > l.t {
            forward = true
            looks.append((t, look))
            return
        }
        let k = place(t)
        forward = k > 0 && k == looks.count
        if k < looks.count, abs(looks[k].t - t) < 1e-4 { looks[k] = (t, look) } else { looks.insert((t, look), at: k) }
    }

    /// Everything known between the two times goes (tracked again, or placed by hand).
    func forget(_ r: ClosedRange<Double>) { looks.removeAll { r.contains($0.t) } }

    /// It is about this very path: after an undo, or on a tracking made before, it may not be.
    func matches(_ path: [(t: Double, at: CGPoint)]) -> Bool {
        let sure = looks.filter(\.look.sure)
        guard !sure.isEmpty, !path.isEmpty else { return false }
        var found = false
        for l in [sure[0], sure[sure.count / 2], sure[sure.count - 1]] {
            guard let p = path.min(by: { abs($0.t - l.t) < abs($1.t - l.t) }), abs(p.t - l.t) < 0.06 else { continue }
            guard hypot(p.at.x - l.look.center.x, p.at.y - l.look.center.y) < 0.03 else { return false }
            found = true
        }
        return found
    }

    /// Where `t` belongs.
    private func place(_ t: Double) -> Int {
        var lo = 0, hi = looks.count
        while lo < hi {
            let m = (lo + hi) / 2
            if looks[m].t < t - 1e-5 { lo = m + 1 } else { hi = m }
        }
        return lo
    }

    func index(at t: Double) -> Int? {
        guard !looks.isEmpty else { return nil }
        let k = place(t)
        let near = [k - 1, k].filter { looks.indices.contains($0) }.min { abs(looks[$0].t - t) < abs(looks[$1].t - t) }
        guard let near, abs(looks[near].t - t) < 0.05 else { return nil }
        return near
    }

    /// The stretches it was not sure of (source seconds), ones a blink apart joined.
    var unsure: [ClosedRange<Double>] {
        var out: [ClosedRange<Double>] = []
        var from: Double?
        for (k, l) in looks.enumerated() {
            if !l.look.sure, from == nil { from = l.t }
            guard let a = from, l.look.sure || k == looks.count - 1 else { continue }
            from = nil
            if let last = out.last, a - last.upperBound < 0.2 { out[out.count - 1] = last.lowerBound...max(l.t, a) } else { out.append(a...max(l.t, a)) }
        }
        return out
    }

    /// Where each point on frame `k` came from over the last moments, oldest first.
    func trails(at k: Int, seconds: Double, backward: Bool) -> [[CGPoint]] {
        guard looks.indices.contains(k) else { return [] }
        let now = looks[k]
        var paths: [Int: [CGPoint]] = [:]
        for s in now.look.spots where s.used { paths[s.id] = [CGPoint(x: s.x, y: s.y)] }
        var i = k
        while true {
            i += backward ? 1 : -1
            guard looks.indices.contains(i), abs(looks[i].t - now.t) <= seconds else { break }
            for s in looks[i].look.spots {
                // a point with a gap in its path was another point
                guard let p = paths[s.id], p.count == abs(i - k) else { continue }
                paths[s.id] = p + [CGPoint(x: s.x, y: s.y)]
            }
        }
        return paths.values.filter { $0.count > 1 }.map { $0.reversed() }
    }
}

/// What to draw over the picture, normalized to it (top-left origin).
struct TrackScene {
    var look: TrackLook
    var trails: [[CGPoint]] = []
    /// The middle of the area over the moments around: stretches it was sure of, and not.
    var path: [(sure: Bool, points: [CGPoint])] = []
    /// Points too weak to rely on (picking).
    var weak: Set<Int> = []
    /// Picking: the box is drawn by its handles.
    var picking = false
}

/// Used points (lime dots) with where they came from, points let go (white crosses), weak ones (empty rings) and
/// the area with its turn. Only what the tracker used: followed by a box alone, there are no points to see.
struct TrackMarks: View {
    let scene: TrackScene
    /// From the picture to the preview.
    let map: CGAffineTransform

    static let unsure = Color(red: 1, green: 0.62, blue: 0.2)

    var body: some View {
        SwiftUI.Canvas { g, _ in draw(g) }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func draw(_ g: GraphicsContext) {
        let q = scene.look.quad.map { $0.applying(map) }
        guard q.count == 4 else { return }
        let w = hypot(q[1].x - q[0].x, q[1].y - q[0].y), h = hypot(q[3].x - q[0].x, q[3].y - q[0].y)
        let small = min(w, h)
        let tint = scene.look.sure ? Theme.accent : Self.unsure
        for p in scene.path {
            line(g, p.points.map { $0.applying(map) }, p.sure ? Theme.accent : Self.unsure, p.sure ? 1.8 : 2.4, dash: p.sure ? [] : [2, 5])
        }
        if !scene.picking { corners(g, q, tint) }
        guard !scene.look.boxOnly else { return }
        // on a small face the dots get smaller and only some are drawn (the numbers count all of them)
        let r = min(max(small / 46, 1.3), 2.3)
        let gap = small < 90 ? r * 3.4 : r * 2.4
        var taken: [CGPoint] = []
        func free(_ p: CGPoint) -> Bool {
            guard !taken.contains(where: { hypot($0.x - p.x, $0.y - p.y) < gap }) else { return false }
            taken.append(p)
            return true
        }
        let used = scene.look.spots.filter(\.used).map { (id: $0.id, p: CGPoint(x: $0.x, y: $0.y).applying(map)) }.filter { free($0.p) }
        for t in scene.trails {
            let pts = t.map { $0.applying(map) }
            guard let end = pts.last, used.contains(where: { hypot($0.p.x - end.x, $0.p.y - end.y) < 0.5 }) else { continue }
            var l = Path()
            l.addLines(pts)
            g.stroke(l, with: .color(.black.opacity(0.35)), lineWidth: r)
            g.stroke(l, with: .color(Theme.accent.opacity(0.75)), lineWidth: r * 0.5)
        }
        for u in used {
            let box = CGRect(x: u.p.x - r, y: u.p.y - r, width: 2 * r, height: 2 * r)
            if scene.weak.contains(u.id) {
                g.stroke(Path(ellipseIn: box), with: .color(.black.opacity(0.6)), lineWidth: r + 0.4)
                g.stroke(Path(ellipseIn: box), with: .color(.white.opacity(0.9)), lineWidth: r * 0.5)
            } else {
                g.fill(Path(ellipseIn: box.insetBy(dx: -1, dy: -1)), with: .color(.black.opacity(0.7)))
                g.fill(Path(ellipseIn: box), with: .color(Theme.accent))
            }
        }
        var x = Path()
        let e = r * 1.15
        for s in scene.look.spots.filter({ !$0.used }) + scene.look.dropped {
            let p = CGPoint(x: s.x, y: s.y).applying(map)
            guard free(p) else { continue }
            x.move(to: CGPoint(x: p.x - e, y: p.y - e))
            x.addLine(to: CGPoint(x: p.x + e, y: p.y + e))
            x.move(to: CGPoint(x: p.x + e, y: p.y - e))
            x.addLine(to: CGPoint(x: p.x - e, y: p.y + e))
        }
        g.stroke(x, with: .color(.black.opacity(0.6)), lineWidth: r)
        g.stroke(x, with: .color(.white), lineWidth: r * 0.5)
    }

    private func line(_ g: GraphicsContext, _ pts: [CGPoint], _ c: Color, _ w: CGFloat, dash: [CGFloat] = []) {
        guard pts.count > 1 else { return }
        var p = Path()
        p.addLines(pts)
        stroke(g, p, c, w, dash)
    }

    private func stroke(_ g: GraphicsContext, _ p: Path, _ c: Color, _ w: CGFloat, _ dash: [CGFloat] = []) {
        g.stroke(p, with: .color(.black.opacity(0.55)), style: StrokeStyle(lineWidth: w + 1.6, lineCap: .round, lineJoin: .round, dash: dash))
        g.stroke(p, with: .color(c), style: StrokeStyle(lineWidth: w, lineCap: .round, lineJoin: .round, dash: dash))
    }

    /// Just the corners, so the picture stays free (the middle has no mark: it isn't something it follows).
    private func corners(_ g: GraphicsContext, _ q: [CGPoint], _ c: Color) {
        var p = Path()
        for i in 0..<4 {
            let a = q[i]
            func toward(_ t: CGPoint) -> CGPoint {
                let l = max(hypot(t.x - a.x, t.y - a.y), 1), u = min(14, l * 0.3)
                return CGPoint(x: a.x + (t.x - a.x) / l * u, y: a.y + (t.y - a.y) / l * u)
            }
            p.move(to: toward(q[(i + 3) % 4]))
            p.addLine(to: a)
            p.addLine(to: toward(q[(i + 1) % 4]))
        }
        stroke(g, p, c, 2)
    }
}

// MARK: In the panels

/// What it follows and what it holds on to.
struct TrackKindRow: View {
    let look: TrackLook
    var probe: TrackProbe?

    private var smooth: Bool { probe?.smooth == true }

    private var icon: String {
        if smooth { return "exclamationmark.triangle.fill" }
        switch look.kind {
        case .face: return "face.smiling"
        case .person: return "figure.walk"
        case .object: return "viewfinder"
        case .surface: return "circle.grid.3x3.fill"
        }
    }

    private var title: String {
        if smooth { return loc("Smooth spot, nothing to hold on to") }
        switch look.kind {
        case .face: return loc("Object: face")
        case .person: return loc("Object: person or animal")
        case .object: return loc("Object: a thing that stands out")
        case .surface: return loc("Points: a spot in the picture")
        }
    }

    private var detail: String {
        if smooth { return String(format: loc("Firm points: %lld. Make the box bigger or pick an edge."), probe?.firm ?? 0) }
        if look.boxOnly {
            return loc(look.kind == .person ? "It bends and walks, so a box follows it, not points"
                       : "Too smooth for points, so a box follows it")
        }
        let parts = (probe?.parts ?? []).prefix(4).map { loc(Self.name($0)) }
        if look.kind == .face, !parts.isEmpty { return String(format: loc("Holds on to: %@"), parts.joined(separator: ", ")) }
        if look.kind == .surface { return loc("No clear object here, so it goes by the points") }
        return loc("The points are only on it, not on the background")
    }

    private static func name(_ p: TrackProbe.Part) -> String {
        switch p {
        case .eyes: return "eyes"
        case .brows: return "eyebrows"
        case .nose: return "nose"
        case .mouth: return "mouth"
        case .beard: return "chin"
        case .hair: return "hairline"
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 18, weight: .bold))
                .foregroundStyle(smooth ? TrackMarks.unsure : Theme.accent)
                .frame(width: 40, height: 40).background(Theme.panel2, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).font(.subheadline.weight(.heavy)).foregroundStyle(.white)
                    .lineLimit(1).minimumScaleFactor(0.7)
                Text(verbatim: detail).font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.65))
                    .lineLimit(2).minimumScaleFactor(0.8)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

/// What the marks on the picture mean.
struct TrackLegend: View {
    let look: TrackLook
    var picking = false

    var body: some View {
        if !look.boxOnly {
            HStack(spacing: 14) {
                item("holds") { Circle().fill(Theme.accent).frame(width: 8, height: 8) }
                if picking {
                    item("weak") { Circle().strokeBorder(.white, lineWidth: 1.3).frame(width: 9, height: 9) }
                } else {
                    item("let go") { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white) }
                    item("where it went") { Capsule().fill(Theme.accent.opacity(0.75)).frame(width: 16, height: 2) }
                }
                Spacer(minLength: 0)
            }
            .accessibilityHidden(true)
        }
    }

    private func item<V: View>(_ name: String, @ViewBuilder _ mark: () -> V) -> some View {
        HStack(spacing: 5) {
            mark()
            Text(loc(name)).font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
        }
    }
}

/// The clip in small, with how sure the tracker was: lime where it held, hatched where not, dark where it hasn't been.
struct TrackSureBar: View {
    let file: String?
    let trace: TrackTrace
    /// The source seconds it stands for.
    let range: ClosedRange<Double>
    /// The frame shown now (source seconds).
    let now: Double
    var tap: ((Double) -> Void)?
    @ObservedObject private var thumbs = ThumbnailCache.shared

    var body: some View {
        GeometryReader { geo in
            SwiftUI.Canvas { g, s in draw(g, s) }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                    guard let tap, geo.size.width > 0 else { return }
                    let len = range.upperBound - range.lowerBound
                    var t = range.lowerBound + len * Double(min(max(v.location.x / geo.size.width, 0), 1))
                    // close to an uncertain place: its start, where to look
                    let reach = len * Double(12 / geo.size.width)
                    if let u = trace.unsure.first(where: { t > $0.lowerBound - reach && t < $0.upperBound + reach }) { t = u.lowerBound }
                    tap(t)
                }, including: tap == nil ? .none : .all)
        }
        .frame(height: 44)
        .accessibilityHidden(true)
    }

    private func draw(_ g: GraphicsContext, _ s: CGSize) {
        let len = max(range.upperBound - range.lowerBound, 0.01)
        func x(_ t: Double) -> CGFloat { CGFloat((t - range.lowerBound) / len) * s.width }
        var c = g
        c.clip(to: Path(roundedRect: CGRect(origin: .zero, size: s), cornerRadius: 8))
        c.fill(Path(CGRect(origin: .zero, size: s)), with: .color(.white.opacity(0.1)))
        if let file {
            let w: CGFloat = 34
            for at in stride(from: CGFloat(0), to: s.width, by: w) {
                guard let im = thumbs.image(file: file, at: range.lowerBound + Double((at + w / 2) / s.width) * len) else { break }
                let h = w * im.size.height / max(im.size.width, 1)
                let k = max(1, s.height / max(h, 1))
                var i = c
                i.clip(to: Path(CGRect(x: at, y: 0, width: w, height: s.height)))
                i.draw(Image(uiImage: im), in: CGRect(x: at + w / 2 - w * k / 2, y: s.height / 2 - h * k / 2, width: w * k, height: h * k))
            }
        }
        guard let first = trace.looks.first?.t, let last = trace.looks.last?.t else { return }
        c.fill(Path(CGRect(x: x(first), y: s.height - 6, width: max(x(last) - x(first), 2), height: 6)), with: .color(Theme.accent))
        for u in trace.unsure {
            let a = x(u.lowerBound), z = CGRect(x: a, y: 0, width: max(x(u.upperBound) - a, 5), height: s.height)
            c.fill(Path(z), with: .color(.black.opacity(0.6)))
            var l = Path()
            for y in stride(from: -z.width, to: s.height + z.width, by: 5) {
                l.move(to: CGPoint(x: z.minX, y: y + z.width))
                l.addLine(to: CGPoint(x: z.maxX, y: y))
            }
            var i = c
            i.clip(to: Path(z))
            i.stroke(l, with: .color(TrackMarks.unsure), lineWidth: 1.8)
        }
        c.fill(Path(CGRect(x: min(max(x(now) - 1, 0), s.width - 2), y: 0, width: 2, height: s.height)), with: .color(.white))
    }
}

/// While it tracks: how sure it has been so far, how many points hold, the turn and the size.
struct TrackLivePanel: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let look = model.trackLiveLook, let live = model.trackLiveTrace {
                TrackSureBar(file: live.file, trace: live.trace, range: live.range, now: live.now)
                HStack(spacing: 0) {
                    if look.boxOnly {
                        number(loc("Box only"), loc("no points here"))
                    } else {
                        number(String(format: loc("%lld of %lld"), look.used, look.all), loc("points hold"))
                        number("\(Int((live.turn * 180 / .pi).rounded()))°", loc("Rotation"))
                    }
                    number("\(Int((live.size * 100).rounded())) %", loc("Scale"))
                }
                TrackLegend(look: look)
            }
        }
        .padding(.horizontal, 20)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func number(_ v: String, _ name: String) -> some View {
        VStack(spacing: 1) {
            Text(verbatim: v).font(.system(size: 17, weight: .heavy).monospacedDigit()).foregroundStyle(.white)
            Text(verbatim: name).font(.caption2.weight(.semibold)).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
    }
}

/// In the Track panel after tracking: what it followed and where it was not sure. Only while the app remembers the
/// tracking (an older project has just its path).
struct TrackResult: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        if let r = model.trackResult, let look = r.trace.looks.first?.look {
            VStack(alignment: .leading, spacing: 10) {
                TrackKindRow(look: look, probe: r.trace.looks.isEmpty ? nil : model.trackProbes[r.id])
                PlayheadReader(clock: model.clock) { _ in
                    TrackSureBar(file: r.file, trace: r.trace, range: r.range, now: model.trackResultNow(r)) { model.trackResultTap(r, $0) }
                }
                let n = r.trace.unsure.filter { $0.upperBound >= r.range.lowerBound && $0.lowerBound <= r.range.upperBound }.count
                HStack(spacing: 6) {
                    Image(systemName: n == 0 ? "checkmark" : "exclamationmark.triangle.fill")
                        .foregroundStyle(n == 0 ? Theme.accent : TrackMarks.unsure)
                    Text(verbatim: n == 0 ? loc("It held all the way") : String(format: loc("Uncertain places: %lld. Tap them to check."), n))
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                .font(.footnote.weight(.semibold))
            }
        }
    }
}

// MARK: The model's side

/// Where the tracking is going on.
enum TrackTarget: Equatable {
    case clip(UUID)
    case stack(UUID)
}

/// The tracking going on now.
struct LiveTrack {
    let target: TrackTarget
    let trace: TrackTrace
    /// Whose tracking it is (a clip, a Stack or an overlay).
    let owner: UUID
    let file: String?
    let range: ClosedRange<Double>
    /// What was known before it started over: back when it's cancelled (the project keeps the old tracking then).
    let before: TrackTrace?
    let fresh: Bool
    /// The picked frame: turn and size are counted from it.
    let anchor: Double
    var now: Double
    var turn = 0.0
    var size = 1.0
}

/// A finished tracking, for its panel.
struct TrackedResult {
    let id: UUID
    let target: TrackTarget
    let trace: TrackTrace
    let file: String?
    let range: ClosedRange<Double>
}

extension EditorModel {
    // MARK: Picking

    /// A picked or moved box: what the tracker would hold on to in it.
    func probePick() {
        probeTask?.cancel()
        trackProbe = nil
        guard trackPick, pickPhase == .adjust, let r = pickRect, pickCanvas.width > 0 else { return }
        let source: Analyzer.Source, t: Double, box: CGRect?
        if pinPickOverlay == nil, let k = selectedStackIndex {
            source = .stack(project, project.stacks[k].id)
            t = stackLocal(k)
            box = canvasToStack(r, k, canvas: pickCanvas)
        } else if let i = pickClipIndex {
            source = .file(project.clips[i].mediaFile)
            t = sourceTime(i)
            box = canvasToSource(r, clip: i, canvas: pickCanvas)
        } else { return }
        guard let box, box.width > 0.01, box.height > 0.01 else { return }
        probeTask = Task {
            let p = try? await Task.detached(priority: .userInitiated) { try await Analyzer.probe(source, at: t, box: box) }.value
            guard !Task.isCancelled, trackPick, pickPhase == .adjust else { return }
            trackProbe = p
        }
    }

    /// The picture the subject is being picked in, to the preview.
    func pickMap(_ canvas: CGSize) -> CGAffineTransform? {
        if pinPickOverlay == nil, let k = selectedStackIndex { return stackToCanvas(k, canvas: canvas) }
        return pickClipIndex.map { sourceToCanvas($0, canvas: canvas) }
    }

    // MARK: While tracking

    func trackMap(_ target: TrackTarget, _ canvas: CGSize) -> CGAffineTransform? {
        switch target {
        case .clip(let id): return project.clips.firstIndex { $0.id == id }.map { sourceToCanvas($0, canvas: canvas) }
        case .stack(let id): return project.stacks.firstIndex { $0.id == id }.map { stackToCanvas($0, canvas: canvas) }
        }
    }

    /// Tracking starts: `fresh` forgets what was known about this owner's last one.
    func beginTrackLive(_ target: TrackTarget, owner: UUID, file: String?, range: ClosedRange<Double>, at t: Double, fresh: Bool) {
        let before = trackTraces[owner]
        let trace = fresh ? TrackTrace() : before ?? TrackTrace()
        trackTraces[owner] = trace
        if fresh { trackProbes[owner] = trackProbe }
        trackProbe = nil
        trackLiveLook = nil
        trackLiveTrace = LiveTrack(target: target, trace: trace, owner: owner, file: file, range: range, before: before, fresh: fresh, anchor: t, now: t)
        trackingLive = true
    }

    /// One followed frame: remembered, and shown a dozen times a second.
    func trackLive(_ t: Double, _ look: TrackLook) {
        guard analysis != nil, var live = trackLiveTrace else { return }
        live.trace.add(t, look)
        guard Date().timeIntervalSince(lastLive) > 0.08 else { return }
        lastLive = Date()
        switch live.target {
        case .clip(let id):
            guard let i = project.clips.firstIndex(where: { $0.id == id }) else { return }
            let c = project.clips[i]
            let local = c.retime.local(atSource: t)
            // an overlay is tracked a little past the clip's ends, there is no frame of it to show there
            guard local >= 0, local < c.duration else { return }
            scrubFrame(to: project.clipStarts[i] + local)
        case .stack(let id):
            guard let st = project.stacks.first(where: { $0.id == id }), let r = project.stackTime(st) else { return }
            scrubFrame(to: r.start + t)
        }
        live.now = t
        if look.quad.count == 4 {
            let q = look.quad, a = trackAspect(live.target)
            let dx: Double = Double(q[1].x - q[0].x) * a, dy: Double = Double(q[1].y - q[0].y)
            live.turn = atan2(dy, dx)
            if let k = live.trace.index(at: live.anchor) {
                let p = live.trace.looks[k].look.quad
                let x: Double = Double(p[1].x - p[0].x) * a, y: Double = Double(p[1].y - p[0].y)
                let was: Double = (x * x + y * y).squareRoot(), now: Double = (dx * dx + dy * dy).squareRoot()
                live.size = was > 1e-6 ? now / was : 1
            }
        }
        trackLiveTrace = live
        trackLiveLook = look
    }

    private func trackAspect(_ target: TrackTarget) -> Double {
        if case .clip(let id) = target, let a = project.clips.first(where: { $0.id == id })?.aspect { return Double(a) }
        return Double(project.canvas.aspect)
    }

    /// Cancelled or failed: the project keeps what it had, so does the panel.
    func trackLiveFailed() {
        if let l = trackLiveTrace, trackTraces[l.owner] === l.trace, l.fresh { trackTraces[l.owner] = l.before }
    }

    func endTrackLive() {
        trackLiveLook = nil
        trackLiveTrace = nil
        trackingLive = false
    }

    /// What to draw while tracking.
    var trackLiveScene: TrackScene? {
        guard let look = trackLiveLook, let live = trackLiveTrace else { return nil }
        let k = live.trace.index(at: live.now)
        return TrackScene(look: look, trails: k.map { live.trace.trails(at: $0, seconds: 0.45, backward: !live.trace.forward) } ?? [])
    }

    // MARK: Afterwards, in its panel

    /// The finished tracking the open panel is about, while the app remembers it.
    var trackResult: TrackedResult? {
        if let i = selectedOverlayIndex, let pin = project.overlays[i].pin, let trace = trackTraces[project.overlays[i].id],
           let j = project.clipIndex(at: currentTime)?.index, project.clips[j].mediaFile == project.pinMedia(pin),
           let a = trace.looks.first?.t, let b = trace.looks.last?.t, b > a,
           trace.matches(pin.samples.map { ($0.t, CGPoint(x: $0.x, y: $0.y)) }) {
            return TrackedResult(id: project.overlays[i].id, target: .clip(project.clips[j].id), trace: trace, file: project.clips[j].mediaFile, range: a...b)
        }
        guard selectedOverlayIndex == nil else { return nil }
        if let k = selectedStackIndex {
            let st = project.stacks[k]
            guard let tr = st.tracking, let trace = trackTraces[st.id], trace.matches(tr.samples.map { ($0.t, CGPoint(x: $0.x, y: $0.y)) }), let r = project.stackTime(st), r.end > r.start else { return nil }
            return TrackedResult(id: st.id, target: .stack(st.id), trace: trace, file: nil, range: 0...(r.end - r.start))
        }
        guard let i = selectedIndex else { return nil }
        let c = project.clips[i]
        guard let tr = c.tracking, let trace = trackTraces[c.id], trace.matches(tr.samples.map { ($0.t, CGPoint(x: $0.x, y: $0.y)) }), c.outPoint > c.inPoint else { return nil }
        return TrackedResult(id: c.id, target: .clip(c.id), trace: trace, file: c.mediaFile, range: c.inPoint...c.outPoint)
    }

    /// The source time under the playhead.
    func trackNow(_ target: TrackTarget) -> Double? {
        switch target {
        case .clip(let id): return project.clips.firstIndex { $0.id == id }.map { sourceTime($0) }
        case .stack(let id): return project.stacks.firstIndex { $0.id == id }.map { stackLocal($0) }
        }
    }

    func trackResultNow(_ r: TrackedResult) -> Double { trackNow(r.target) ?? r.range.lowerBound }

    func trackResultTap(_ r: TrackedResult, _ t: Double) {
        pause()
        switch r.target {
        case .clip(let id):
            guard let i = project.clips.firstIndex(where: { $0.id == id }) else { return }
            let c = project.clips[i]
            scrub(to: frameTime(project.clipStarts[i] + min(max(c.retime.local(atSource: t), 0), c.duration - 0.001)))
        case .stack(let id):
            guard let st = project.stacks.first(where: { $0.id == id }), let s = project.stackTime(st) else { return }
            scrub(to: frameTime(s.start + t))
        }
    }

    /// What to draw with a Track panel open: the path from what the project keeps, the points when the app still
    /// remembers them and they belong to this very path (after an undo they may not).
    func trackPanelScene(_ canvas: CGSize) -> (scene: TrackScene, map: CGAffineTransform)? {
        let reach = 1.1
        var target: TrackTarget?, owner: UUID?
        var path: [(t: Double, at: CGPoint)] = [], here: [CGPoint] = []
        if pinPanelOpen, let i = selectedOverlayIndex, let pin = project.overlays[i].pin {
            guard let j = project.clipIndex(at: currentTime)?.index, project.clips[j].mediaFile == project.pinMedia(pin) else { return nil }
            target = .clip(project.clips[j].id)
            owner = project.overlays[i].id
            let t = sourceTime(j)
            path = pin.samples.filter { abs($0.t - t) < reach }.map { ($0.t, CGPoint(x: $0.x, y: $0.y)) }
            if let s = pin.samples.min(by: { abs($0.t - t) < abs($1.t - t) }), abs(s.t - t) < 0.1 {
                here = Self.turned(s, box: pin.box, aspect: Double(project.clips[j].aspect ?? project.canvas.aspect))
            }
        } else if trackPanelOpen, let tr = editedTracking {
            if let k = selectedStackIndex { target = .stack(project.stacks[k].id); owner = project.stacks[k].id } else if let i = selectedIndex {
                target = .clip(project.clips[i].id)
                owner = project.clips[i].id
            }
            guard let g = target, let t = trackNow(g) else { return nil }
            path = tr.samples.filter { abs($0.t - t) < reach }.map { ($0.t, CGPoint(x: $0.x, y: $0.y)) }
            if let s = tr.samples.min(by: { abs($0.t - t) < abs($1.t - t) }), abs(s.t - t) < 0.1 {
                let r = CGRect(x: s.x - s.w / 2, y: s.y - s.h / 2, width: s.w, height: s.h)
                here = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
            }
        }
        guard let target, let owner, here.count == 4, let t = trackNow(target), let map = trackMap(target, canvas) else { return nil }
        let trace = trackResult?.id == owner ? trackResult?.trace : nil
        let unsure = trace?.unsure ?? []
        var scene = TrackScene(look: TrackLook(kind: .surface, boxOnly: true, quad: here, spots: [], dropped: [],
                                               sure: !unsure.contains { $0.contains(t) }))
        if let trace, let k = trace.index(at: t) {
            let l = trace.looks[k].look
            let c = CGPoint(x: here.map(\.x).reduce(0, +) / 4, y: here.map(\.y).reduce(0, +) / 4)
            if l.quad.count == 4, hypot(l.center.x - c.x, l.center.y - c.y) < 0.02 {
                scene.look = l
                scene.trails = trace.trails(at: k, seconds: 0.45, backward: false)
            }
        }
        for p in path {
            let sure = !unsure.contains { $0.contains(p.t) }
            if let last = scene.path.last, last.sure == sure {
                scene.path[scene.path.count - 1].points.append(p.at)
            } else {
                // the stretches meet
                scene.path.append((sure, (scene.path.last?.points.last).map { [$0, p.at] } ?? [p.at]))
            }
        }
        return (scene, map)
    }

    /// The corners of a pinned area on one frame.
    private static func turned(_ s: PinSample, box: [Double]?, aspect: Double) -> [CGPoint] {
        let k: Double = exp(s.z) / 2
        let w: Double = (box?.first ?? 0.15) * k * aspect, h: Double = (box?.last ?? 0.15) * k
        let c: Double = cos(s.a), n: Double = sin(s.a)
        let around: [(Double, Double)] = [(-w, -h), (w, -h), (w, h), (-w, h)]
        return around.map { p in
            let x: Double = c * p.0 - n * p.1, y: Double = n * p.0 + c * p.1
            return CGPoint(x: s.x + x / aspect, y: s.y + y)
        }
    }
}
