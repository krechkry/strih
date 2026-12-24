import CoreGraphics
import Foundation

/// Somebody's name and under it who they are. Two texts that belong together, come in and go out together and look the
/// same for everybody in the project.
struct LowerThird: Codable, Equatable {
    var new: UUID
    var name: String, title: String
    var clip: UUID, at: Double, length: Double
    var side: NameTag.Side
    var dress: Dress

    /// What all names of a project share. Every one is laid out anew from it, so a longer name still begins at the same edge.
    struct Dress: Codable, Equatable {
        var name: CaptionStyle, title: CaptionStyle
        var anim: AnimPair
        /// From the side of the picture to the letters (or their box), a part of the width.
        var edge: Double
        /// Where the lowest one ends, a part of the height.
        var bottom: Double
    }

    enum Look: String, CaseIterable { case plain, box, color }

    /// The title comes a moment after the name.
    static let late = 0.12

    /// Letters that can be read on this color.
    static func ink(_ c: RGBA) -> RGBA { 0.3 * c.r + 0.59 * c.g + 0.11 * c.b > 0.55 ? .offBlack : .white }

    static func dress(_ look: Look, _ color: RGBA? = nil, for canvas: Canvas) -> Dress {
        var n = Overlay.defaultTextStyle
        n.fontName = "Inter-Regular"
        n.lines = 1
        n.maxChars = 80
        var t = n
        (n.fontWeight, t.fontWeight) = (750, 500)
        (n.size, t.size) = canvas.aspect < 0.9 ? (0.07, 0.042) : (0.06, 0.036)
        switch look {
        case .plain:
            n.shadow = true
            (n.shadowOpacity, n.shadowBlur, n.shadowDistance) = (0.55, 0.3, 0.03)
            (t.shadow, t.shadowOpacity, t.shadowBlur, t.shadowDistance) = (true, 0.6, 0.35, 0.03)
            if let color { t.text = color }
        case .box:
            (n.box, n.boxColor, n.boxOpacity, n.boxRadius, n.text) = (true, color ?? .white, 1, 0, ink(color ?? .white))
            (t.box, t.boxColor, t.boxOpacity, t.boxRadius, t.text) = (true, .offBlack, 0.9, 0, .white)
        case .color:
            (n.box, n.boxColor, n.boxOpacity, n.boxRadius, n.text) = (true, .offBlack, 0.92, 0, .white)
            (t.box, t.boxColor, t.boxOpacity, t.boxRadius, t.text) = (true, color ?? .lime, 1, 0, ink(color ?? .lime))
        }
        var anim = AnimPair()
        (anim.inAnim, anim.outAnim, anim.inDur, anim.outDur) = (.slideRight, .fade, 0.5, 0.35)
        return Dress(name: n, title: t, anim: anim, edge: 0.065, bottom: usual(canvas))
    }

    /// Where names end when nothing is in the way. The lowest quarter of a tall video lies under the texts and buttons
    /// of the apps it is made for (`SafeZone`), and so does its right side.
    static func usual(_ canvas: Canvas) -> Double { canvas.aspect < 0.7 ? 0.75 : 0.9 }
    static func edge(_ d: Dress, _ side: NameTag.Side, _ canvas: Canvas) -> Double { side == .right && canvas.aspect < 0.7 ? max(d.edge, 0.18) : d.edge }

    /// On the right everything comes from the right.
    static func anim(_ a: AnimPair, _ side: NameTag.Side) -> AnimPair {
        guard side == .right else { return a }
        func turned(_ m: MotionAnim) -> MotionAnim { m == .slideRight ? .slideLeft : m == .slideLeft ? .slideRight : m }
        var a = a
        (a.inAnim, a.outAnim) = (turned(a.inAnim), turned(a.outAnim))
        return a
    }

    /// How much of the picture a line of text takes: its letters, or the box around them.
    static func room(_ text: String, _ s: CaptionStyle, _ canvas: Canvas) -> (w: Double, h: Double) {
        let c = canvas.size(shortSide: 1080), size = CGFloat(s.size) * min(c.width, c.height), font = CaptionRenderer.uiFont(s, size: size)
        let row = s.caps ? text.uppercased() : text
        let w = (row as NSString).size(withAttributes: [.font: font, .kern: CGFloat(s.tracking) * size]).width
        let pad: (x: CGFloat, y: CGFloat) = s.box ? (0.35 * size, 0.12 * size) : (0, 0)
        return (Double((w + pad.x * 2) / c.width), Double((font.lineHeight + pad.y * 2) / c.height))
    }

    /// The same look, small enough for a long name.
    static func fitted(_ text: String, _ s: CaptionStyle, _ canvas: Canvas, edge: Double) -> CaptionStyle {
        var s = s
        let w = room(text, s, canvas).w, most = min(0.84, 1 - 2 * edge)
        if w > most { s.size *= most / w }
        return s
    }
}

extension Project {
    /// The names on the picture: places of their layers, and of the title that goes with each.
    var names: [(name: Int, title: Int?)] {
        overlays.indices.filter { overlays[$0].tag?.title == false }.map { i in
            (i, overlays.indices.first { overlays[$0].tag?.title == true && overlays[$0].tag?.group == overlays[i].tag?.group && abs(overlays[$0].start - overlays[i].start) < 1 })
        }
    }

    /// How the names of this project look now, also after the person changed them in the window.
    var nameDress: LowerThird.Dress? {
        let all = names
        guard let one = all.first(where: { $0.title != nil }) ?? all.first else { return nil }
        let n = overlays[one.name], rn = LowerThird.room(n.words, n.style, canvas)
        var d = LowerThird.dress(.plain, for: canvas)
        (d.name, d.anim) = (n.style, LowerThird.anim(n.anim, n.tag?.side ?? .left))
        // (a long name was made smaller, it doesn't make the others small)
        d.name.size = all.map { overlays[$0.name].style.size }.max() ?? n.style.size
        d.bottom = n.transform.y + 0.5 + rn.h / 2
        if let k = one.title {
            let t = overlays[k]
            d.title = t.style
            d.title.size = all.compactMap { $0.title.map { overlays[$0].style.size } }.max() ?? t.style.size
            d.bottom = t.transform.y + 0.5 + LowerThird.room(t.words, t.style, canvas).h / 2
        } else {
            d.title = n.style
            d.title.size *= 0.6
            if n.style.box { (d.title.text, d.title.boxColor) = (n.style.boxColor, n.style.text) }
        }
        switch n.tag?.side {
        case .left: d.edge = n.transform.x + 0.5 - rn.w / 2
        case .right where canvas.aspect >= 0.7: d.edge = 1 - (n.transform.x + 0.5 + rn.w / 2)
        default: break
        }
        (d.edge, d.bottom) = (min(max(d.edge, 0), 0.4), min(max(d.bottom, 0.1), 1))
        return d
    }

    /// Where the captions lie: from and to, parts of the height.
    private var captionBand: (from: Double, to: Double)? {
        guard let t = captionTracks.first, !t.isOff, !t.cues.isEmpty else { return nil }
        let rows = min(t.style.lines, t.cues.map { $0.text.split(separator: "\n").count }.max() ?? 1)
        let half = Double(max(1, rows)) * t.style.size * min(1, canvas.aspect) * 1.3 / 2
        return (t.style.y - half, t.style.y + half)
    }

    /// Lines the app would put the names on by itself, and how much worse than the usual one each is. Not over the
    /// captions, and in a tall video not under the buttons of the apps it is made for.
    func nameSpots(_ d: LowerThird.Dress) -> [(bottom: Double, worse: Double)] {
        let h = LowerThird.room("X", d.name, canvas).h + LowerThird.room("X", d.title, canvas).h
        let tall = canvas.aspect < 0.7, usual = LowerThird.usual(canvas), captions = captionBand
        var out: [(bottom: Double, worse: Double)] = [(usual, 0)]
        if let c = captions { out += [(c.from - 0.02, 0.02), (c.to + 0.015 + h, 0.04)] }
        out.append(((tall ? 0.135 : 0.08) + h, 0.08))
        let good = out.filter { s in
            guard s.bottom <= (tall ? usual : 0.96) + 0.001, s.bottom - h >= 0.05 else { return false }
            guard let c = captions else { return true }
            return s.bottom <= c.from - 0.005 || s.bottom - h >= c.to + 0.005
        }
        return good.isEmpty ? [(usual, 0)] : good
    }

    /// Nobody put the names where they are, so the app may move them.
    func namesAreFree(_ d: LowerThird.Dress) -> Bool { abs(d.bottom - LowerThird.usual(canvas)) < 0.004 || nameSpots(d).contains { abs($0.bottom - d.bottom) < 0.004 } }

    /// The best line for all names: `faces` are the faces while a name is there, places in the picture.
    func bestSpot(_ d: LowerThird.Dress, faces: (Overlay) -> [CGRect]) -> Double {
        var p = self
        let seen = names.map { faces(overlays[$0.name]) }
        let all = nameSpots(d).map { s -> (bottom: Double, score: Double) in
            var d = d
            d.bottom = s.bottom
            p.dressNames(d)
            var most = 0.0
            for (n, f) in zip(p.names, seen) where !f.isEmpty {
                let boxes = [n.name, n.title].compactMap { $0 }.map { k -> CGRect in
                    let o = p.overlays[k], r = LowerThird.room(o.words, o.style, canvas)
                    return CGRect(x: o.transform.x + 0.5 - r.w / 2, y: o.transform.y + 0.5 - r.h / 2, width: r.w, height: r.h)
                }
                let covered = f.reduce(0.0) { sum, face in
                    sum + boxes.reduce(0.0) { let i = $1.intersection(face); return $0 + (i.isNull ? 0 : Double(i.width * i.height)) } / max(0.0001, Double(face.width * face.height))
                }
                most = max(most, covered / Double(f.count))
            }
            return (s.bottom, most * 1.5 + s.worse)
        }
        guard let best = all.min(by: { $0.score < $1.score }) else { return d.bottom }
        // (names don't jump for next to nothing)
        if let now = all.first(where: { abs($0.bottom - d.bottom) < 0.004 }), now.score - best.score < 0.03 { return d.bottom }
        return best.bottom
    }

    /// Faces in the picture while this layer is there. `known`: what was measured about a file.
    func faces(during o: Overlay, _ known: (String) -> FootageFile?) -> [CGRect] {
        var out: [CGRect] = []
        for (c, start) in zip(clips, clipStarts) where start < o.end && start + c.duration > o.start && c.reversed == nil && !c.isGap {
            guard let f = known(c.mediaFile), f.width > 0, f.height > 0 else { continue }
            let own = Double(f.width) / Double(f.height), wide = own > canvas.aspect
            // how big the whole picture of the clip is on the canvas
            let base = wide == c.fill ? (w: own / canvas.aspect, h: 1.0) : (w: 1.0, h: canvas.aspect / own)
            let (w, h) = (base.w * c.transform.scale, base.h * c.transform.scale)
            for m in f.moments where m.at >= c.inPoint && m.at <= c.outPoint {
                let t = start + c.retime.local(atSource: m.at)
                guard t >= o.start, t <= o.end else { continue }
                for a in m.who ?? [] where a.size > 0.04 {
                    // (a face is a little narrower than high)
                    let high = a.size * h, across = a.size * 0.85 / own * w
                    out.append(CGRect(x: 0.5 + c.transform.x + (a.x - 0.5) * w - across / 2, y: 0.5 + c.transform.y + (a.y - 0.5) * h - high / 2, width: across, height: high))
                }
            }
        }
        return out
    }

    /// Puts one name (and its title) where the look says.
    mutating func lay(_ i: Int, _ title: Int?, _ d: LowerThird.Dress) {
        var bottom = d.bottom
        func put(_ k: Int, _ s: CaptionStyle) {
            let words = overlays[k].words, side = overlays[k].tag?.side ?? .left, edge = LowerThird.edge(d, side, canvas)
            overlays[k].style = LowerThird.fitted(words, s, canvas, edge: edge)
            overlays[k].anim = LowerThird.anim(d.anim, side)
            let r = LowerThird.room(words, overlays[k].style, canvas)
            overlays[k].transform.y = bottom - r.h / 2 - 0.5
            overlays[k].transform.x = switch side {
            case .left: edge + r.w / 2 - 0.5
            case .center: 0
            case .right: 0.5 - edge - r.w / 2
            }
            bottom -= r.h
        }
        if let title { put(title, d.title) }
        put(i, d.name)
    }

    mutating func add(_ t: LowerThird) throws {
        let was = self
        let name = t.name.trimmingCharacters(in: .whitespacesAndNewlines), title = t.title.trimmingCharacters(in: .whitespacesAndNewlines)
        try apply(.addText(new: t.new, text: name, clip: t.clip, at: t.at, length: t.length))
        guard let i = overlays.firstIndex(where: { $0.id == t.new }) else { return }
        overlays[i].tag = NameTag(group: t.new, title: false, side: t.side)
        guard !title.isEmpty else { return lay(i, nil, t.dress) }
        let under = UUID.made(from: t.new.uuidString, "title")
        try apply(.addText(new: under, text: title, clip: t.clip, at: t.at, length: t.length))
        closeTracks(since: was)
        // (layers are kept in the order of their rows, the name may have moved)
        guard let k = overlays.firstIndex(where: { $0.id == under }), let i = overlays.firstIndex(where: { $0.id == t.new }) else { return }
        overlays[k].tag = NameTag(group: t.new, title: true, side: t.side)
        if overlays[k].duration > 1 { overlays[k].start += LowerThird.late; overlays[k].duration -= LowerThird.late }
        lay(i, k, t.dress)
    }

    /// All names look like this. `side`: they also go to this side.
    mutating func dressNames(_ d: LowerThird.Dress, side: NameTag.Side? = nil) {
        for (i, k) in names {
            if let side { for q in [i, k].compactMap({ $0 }) { overlays[q].tag?.side = side } }
            lay(i, k, d)
        }
    }
}

extension Overlay {
    var words: String { if case let .text(t) = kind { t } else { "" } }
}
