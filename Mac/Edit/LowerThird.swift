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
        // (the lowest fifth of a tall video lies under the buttons of the apps it is made for)
        return Dress(name: n, title: t, anim: anim, edge: 0.065, bottom: canvas.aspect < 0.7 ? 0.78 : 0.9)
    }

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
        case .right: d.edge = 1 - (n.transform.x + 0.5 + rn.w / 2)
        default: break
        }
        (d.edge, d.bottom) = (min(max(d.edge, 0), 0.4), min(max(d.bottom, 0.1), 1))
        return d
    }

    /// Where the names would have to end so they don't lie over the captions (nil: they don't).
    func clearOfCaptions(_ d: LowerThird.Dress) -> Double? {
        guard let t = captionTracks.first, t.disabled != true, !t.cues.isEmpty else { return nil }
        let rows = min(t.style.lines, t.cues.map { $0.text.split(separator: "\n").count }.max() ?? 1), short = min(1, canvas.aspect)
        let half = Double(max(1, rows)) * t.style.size * short * 1.3 / 2
        let h = LowerThird.room("X", d.name, canvas).h + LowerThird.room("X", d.title, canvas).h
        guard d.bottom > t.style.y - half - 0.005, d.bottom - h < t.style.y + half + 0.005 else { return nil }
        let up = t.style.y - half - 0.02
        return up - h > 0.3 ? up : nil
    }

    /// Puts one name (and its title) where the look says.
    mutating func lay(_ i: Int, _ title: Int?, _ d: LowerThird.Dress) {
        var bottom = d.bottom
        func put(_ k: Int, _ s: CaptionStyle) {
            let words = overlays[k].words, side = overlays[k].tag?.side ?? .left
            overlays[k].style = LowerThird.fitted(words, s, canvas, edge: d.edge)
            overlays[k].anim = LowerThird.anim(d.anim, side)
            let r = LowerThird.room(words, overlays[k].style, canvas)
            overlays[k].transform.y = bottom - r.h / 2 - 0.5
            overlays[k].transform.x = switch side {
            case .left: d.edge + r.w / 2 - 0.5
            case .center: 0
            case .right: 0.5 - d.edge - r.w / 2
            }
            bottom -= r.h
        }
        if let title { put(title, d.title) }
        put(i, d.name)
    }

    mutating func add(_ t: LowerThird) throws {
        let name = t.name.trimmingCharacters(in: .whitespacesAndNewlines), title = t.title.trimmingCharacters(in: .whitespacesAndNewlines)
        try apply(.addText(new: t.new, text: name, clip: t.clip, at: t.at, length: t.length))
        guard let i = overlays.firstIndex(where: { $0.id == t.new }) else { return }
        overlays[i].tag = NameTag(group: t.new, title: false, side: t.side)
        guard !title.isEmpty else { return lay(i, nil, t.dress) }
        let under = UUID.made(from: t.new.uuidString, "title")
        try apply(.addText(new: under, text: title, clip: t.clip, at: t.at, length: t.length))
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
