import AppKit
@testable import Bombocut

// A speed curve drawn on its clip on the timeline, in the time of the video: over the line in the middle it goes faster,
// under it slower. The points of a selected clip can be taken right there.

final class BendLayer: CALayer {
    private let level = CALayer(), fast = CAShapeLayer(), slow = CAShapeLayer(), under = CAShapeLayer(), line = CAShapeLayer(), dots = CAShapeLayer(), lit = CAShapeLayer()
    private var says: [CATextLayer] = []
    private struct Look: Equatable { var c: Clip, head: Double, px: Double, size: CGSize, a: CGFloat, b: CGFloat, name: CGFloat, picked: Bool, over: Int?, ends: Bend.Ends, scale: CGFloat, czech: Bool }
    private var look: Look?
    /// Where its points are seen.
    private(set) var spots: [CGPoint] = []
    static let faster = NSColor(srgbRed: 1, green: 0.62, blue: 0.24, alpha: 1), slower = NSColor(srgbRed: 0.36, green: 0.74, blue: 1, alpha: 1)

    override init() {
        super.init()
        actions = Box.still
        masksToBounds = true
        for l in [fast, slow, level, under, line, dots, lit] as [CALayer] { l.actions = Box.still; addSublayer(l) }
        fast.fillColor = Self.faster.withAlphaComponent(0.5).cgColor
        slow.fillColor = Self.slower.withAlphaComponent(0.5).cgColor
        level.backgroundColor = NSColor.white.withAlphaComponent(0.6).cgColor
        for (l, c, w) in [(under, NSColor.black.withAlphaComponent(0.6), 4.0), (line, NSColor.white, 1.8)] { l.fillColor = nil; l.strokeColor = c.cgColor; l.lineWidth = w; l.lineJoin = .round }
        for (l, c) in [(dots, NSColor.white), (lit, NSColor(srgbRed: 0.894, green: 1, blue: 0.353, alpha: 1))] { l.fillColor = c.cgColor; l.strokeColor = NSColor.black.withAlphaComponent(0.8).cgColor; l.lineWidth = 1.5; l.zPosition = 2 }
    }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }

    /// `seen`: the part in sight. `name`: up to where the name of the clip goes. `over`: the point under the mouse.
    @MainActor func show(_ c: Clip, _ rt: Retime, head: Double, px: Double, _ f: CGRect, seen: ClosedRange<CGFloat>, name: CGFloat, picked: Bool, over: Int?, ends: Bend.Ends, scale: CGFloat) {
        frame = f
        let a = max(0, seen.lowerBound), b = min(f.width, max(a, seen.upperBound))
        let new = Look(c: c, head: head, px: px, size: f.size, a: a, b: b, name: name, picked: picked, over: over, ends: ends, scale: scale, czech: Tongue.czech)
        guard new != look, c.speedCurve != nil else { return }
        look = new
        backgroundColor = NSColor.black.withAlphaComponent(picked ? 0.42 : 0.3).cgColor
        let h = f.height, mid = h / 2
        level.frame = CGRect(x: 0, y: mid - 0.5, width: f.width, height: 1)
        // the curve as it is seen, every two points of the screen
        var all: [(x: CGFloat, v: Double)] = [], x = a
        while true {
            all.append((x, Bend.speed(c, rt, at: Double(x) / px + head)))
            if x >= b { break }
            x = min(b, x + 2)
        }
        let path = CGMutablePath()
        path.addLines(between: all.map { CGPoint(x: $0.x, y: CGFloat(Bend.y($0.v)) * h) })
        line.path = path
        under.path = path
        for (l, up) in [(fast, true), (slow, false)] {
            let q = CGMutablePath()
            q.addLines(between: [CGPoint(x: a, y: mid)] + all.map { CGPoint(x: $0.x, y: up ? min(mid, CGFloat(Bend.y($0.v)) * h) : max(mid, CGFloat(Bend.y($0.v)) * h)) } + [CGPoint(x: b, y: mid)])
            q.closeSubpath()
            l.path = q
        }
        words(all, mid, h, name, max(a, seen.lowerBound + 40), min(b, seen.upperBound - 40))
        spots = picked && (over != nil || Bend.takes(c, f.width)) ? Bend.dots(c, rt, head: head, px: px, f.size, ends: ends) : []
        for (l, some, r) in [(dots, spots.indices.filter { $0 != over }, 3.6), (lit, spots.indices.filter { $0 == over }, 5.5)] {
            let q = CGMutablePath()
            for n in some { q.addEllipse(in: CGRect(x: spots[n].x - r, y: spots[n].y - r, width: 2 * r, height: 2 * r)) }
            l.path = q
        }
    }

    /// Where it is slower and where faster, and how much, on the side of the middle line that is free.
    @MainActor private func words(_ all: [(x: CGFloat, v: Double)], _ mid: CGFloat, _ h: CGFloat, _ name: CGFloat, _ a: CGFloat, _ b: CGFloat) {
        var runs: [(fast: Bool, from: CGFloat, to: CGFloat, v: Double, at: CGFloat)] = []
        for q in all where abs(log10(q.v)) > 0.03 {
            let f = q.v > 1
            if let r = runs.last, r.fast == f, q.x - r.to < 5 {
                runs[runs.count - 1].to = q.x
                if f ? q.v > r.v : q.v < r.v { (runs[runs.count - 1].v, runs[runs.count - 1].at) = (q.v, q.x) }
            } else { runs.append((f, q.x, q.x, q.v, q.x)) }
        }
        let font = NSFont.systemFont(ofSize: 10, weight: .semibold)
        var n = 0
        for r in runs {
            // (as much of it as is in sight)
            let from = max(a, r.fast ? r.from : max(r.from, name + 4)), to = min(b, r.to), short = Bend.name(r.v), long = (r.fast ? L("faster", "zrychleno") : L("slower", "zpomaleno")) + " " + short
            guard let (t, w) = [long, short].lazy.map({ ($0, ceil(($0 as NSString).size(withAttributes: [.font: font]).width)) }).first(where: { $0.1 + 6 <= to - from }) else { continue }
            if says.count <= n { let l = CATextLayer(); l.actions = Box.still; l.font = font; l.fontSize = 10; l.shadowOpacity = 0.9; l.shadowRadius = 1.5; l.shadowOffset = .zero; addSublayer(l); says.append(l) }
            let l = says[n]
            l.isHidden = false
            l.contentsScale = look?.scale ?? 2
            l.string = t
            l.foregroundColor = (r.fast ? Self.faster : Self.slower).blended(withFraction: 0.45, of: .white)?.cgColor
            l.frame = CGRect(x: min(max(r.at - w / 2, from + 3), to - w - 3), y: r.fast ? min(h - 13, mid + 2) : max(0, mid - 15), width: w + 2, height: 13)
            n += 1
        }
        for k in n..<max(n, says.count) { says[k].isHidden = true }
    }
}
