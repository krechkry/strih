import AppKit
import SwiftUI
@testable import Bombocut

// Crop, chroma key and mask: what is set partly on the right and partly straight in the picture.

extension Session {
    /// What the mouse does in the picture instead of moving things.
    enum InPicture: Equatable {
        /// The edges of the crop are dragged.
        case crop(UUID)
        /// A color that should go is being clicked.
        case color(UUID)
        var id: UUID { switch self { case .crop(let i), .color(let i): i } }
    }

    /// The shared drawing shows the whole picture around a crop, and no key while its color is picked.
    func tellPicture() {
        let l = LookStore.shared
        var crop: UUID?, bare = false
        switch inPicture { case .crop(let id): crop = id; case .color: bare = true; case nil: break }
        l.cropEditClip = crop
        l.framingClip = crop
        l.bypassKey = bare
        l.keyMatte = inPicture == nil ? matte : nil
        stage.show(played(p))
    }

    /// The playhead comes to a thing that isn't under it.
    func come(to id: UUID) {
        guard let (_, x) = p.picture.find(id), stage.time < x.start - 0.001 || stage.time >= x.end - 0.02 else { return }
        stage.seek(x.start + min(0.5, x.length / 2))
    }

    func start(_ m: InPicture) {
        stage.pause()
        dropPreview()
        picked = [m.id]
        come(to: m.id)
        inPicture = m
    }

    /// The key gets this color, its settings stay. nil: no key.
    func key(_ c: RGBA?, on ids: Set<UUID>) {
        change(Tool.key.name, still: true) { q in
            q.eachLook(ids) { l in
                guard let c else { l.key = nil; return }
                var k = l.key ?? ChromaKey()
                k.color = c
                l.key = k
            }
        }
        if c == nil { matte = nil }
    }
}

/// Says what the mouse does in the picture now, and ends it.
struct InPictureLine: View {
    let s: Session, m: Session.InPicture
    private var crops: Bool { if case .crop = m { true } else { false } }
    var body: some View {
        HStack(spacing: 12) {
            Text(crops ? L("Drag the edges, or the middle to move it.", "Táhni za okraje, uprostřed ho posuneš.") : L("Click the color in the picture that should go.", "Klikni v obraze na barvu, která má zmizet.")).font(.body13).foregroundStyle(Ink.text).lineLimit(1)
            if crops { Button(loc("Done")) { s.inPicture = nil }.buttonStyle(Main()).help("Enter") } else { Button(L("Cancel", "Zrušit")) { s.inPicture = nil }.buttonStyle(Plain()).help("Esc") }
        }
        .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 11).fill(Ink.control)).overlay(RoundedRectangle(cornerRadius: 11).stroke(Ink.line)).onTop("mode")
        .shadow(color: .black.opacity(0.25), radius: 14, y: 6)
    }
}

/// The colors of the paused picture, as the drawing counts with them.
struct Pixels {
    private let data: [UInt8], w: Int, h: Int
    init?(_ i: CGImage) {
        (w, h) = (i.width, i.height)
        var d = [UInt8](repeating: 0, count: w * h * 4)
        let space = i.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        let ok = d.withUnsafeMutableBytes { b -> Bool in
            guard let c = CGContext(data: b.baseAddress, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: i.width * 4, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
            return true
        }
        guard ok else { return nil }
        data = d
    }
    /// The color around a place in the picture (0 to 1, from the top left), over a few pixels because of noise.
    func color(_ x: Double, _ y: Double) -> RGBA {
        let cx = min(w - 1, max(0, Int(x * Double(w)))), cy = min(h - 1, max(0, Int(y * Double(h)))), r = max(1, w / 400)
        var sum = [0.0, 0, 0], n = 0.0
        for b in max(0, cy - r)...min(h - 1, cy + r) { for a in max(0, cx - r)...min(w - 1, cx + r) {
            let k = (b * w + a) * 4
            for c in 0..<3 { sum[c] += Double(data[k + c]) }
            n += 1
        } }
        return RGBA(r: sum[0] / n / 255, g: sum[1] / n / 255, b: sum[2] / n / 255)
    }
}

// MARK: - A crop as a box

/// The box of a crop as it is seen (mirrored with the picture), in parts of the whole picture from its top left.
struct CropBox: Equatable {
    var x0: Double, y0: Double, x1: Double, y1: Double

    init(x0: Double, y0: Double, x1: Double, y1: Double) { (self.x0, self.y0, self.x1, self.y1) = (x0, y0, x1, y1) }
    init(_ c: CropRect, aspect: Double) {
        if c.kind == .ellipse {
            let e = c.ellipse(aspect: aspect)
            (x0, y0, x1, y1) = (e.cx - e.rx, e.cy - e.ry, e.cx + e.rx, e.cy + e.ry)
        } else { (x0, y0, x1, y1) = (c.left, c.top, 1 - c.right, 1 - c.bottom) }
        mirror(c)
    }
    private mutating func mirror(_ c: CropRect) {
        if c.flipX { (x0, x1) = (1 - x1, 1 - x0) }
        if c.flipY { (y0, y1) = (1 - y1, 1 - y0) }
    }
    /// Written into the crop.
    func put(_ c: inout CropRect) {
        var b = self
        b.mirror(c)
        if c.kind == .ellipse {
            c.ellipse = CropEllipse(extra: c.ellipse?.extra ?? Extra(), cx: (b.x0 + b.x1) / 2, cy: (b.y0 + b.y1) / 2, rx: (b.x1 - b.x0) / 2, ry: (b.y1 - b.y0) / 2)
        } else {
            (c.left, c.top, c.right, c.bottom) = (max(0, b.x0), max(0, b.y0), max(0, 1 - b.x1), max(0, 1 - b.y1))
        }
    }

    /// The edges that a grip holds (-1 the first, 0 none, 1 the second) come to a place. Not smaller than a twentieth.
    func pulled(_ ex: Int, _ ey: Int, to x: Double, _ y: Double, free: Bool) -> CropBox {
        var b = self
        let least = 0.05, low = free ? -0.5 : 0, high = free ? 1.5 : 1
        if ex < 0 { b.x0 = min(max(low, x), x1 - least) } else if ex > 0 { b.x1 = max(min(high, x), x0 + least) }
        if ey < 0 { b.y0 = min(max(low, y), y1 - least) } else if ey > 0 { b.y1 = max(min(high, y), y0 + least) }
        return b
    }
    /// Moved whole. A rectangle stays inside the picture, of an ellipse its middle.
    func moved(_ dx: Double, _ dy: Double, free: Bool) -> CropBox {
        let ax = free ? (x1 - x0) / 2 : 0, ay = free ? (y1 - y0) / 2 : 0
        let dx = min(max(dx, -x0 - ax), 1 - x1 + ax), dy = min(max(dy, -y0 - ay), 1 - y1 + ay)
        return CropBox(x0: x0 + dx, y0: y0 + dy, x1: x1 + dx, y1: y1 + dy)
    }
}

// MARK: - Their places on the right

struct CropPart: View {
    let s: Session, one: Looks, ids: Set<UUID>
    let live: (@escaping (inout Looks) -> Void) -> Void, set: (String, @escaping (inout Looks) -> Void) -> Void

    private static func on(_ l: inout Looks, _ body: (inout CropRect) -> Void) { var c = l.crop ?? CropRect(); body(&c); l.crop = c.isEmpty ? nil : c }
    var body: some View {
        let c = one.crop ?? CropRect(), name = Tool.crop.name, here = s.inPicture == .crop(one.id)
        func dial(_ t: String, _ v: Double, _ range: ClosedRange<Double> = 0...0.95, _ put: @escaping (inout CropRect, Double) -> Void) -> some View {
            Dial(title: t, value: v, range: range, zero: 0, unit: "%", live: { n in live { l in Self.on(&l) { put(&$0, n) } } }, done: { s.keepPreview(name, still: true) })
        }
        // an edge stops before the one across from it
        func edge(_ t: String, _ k: WritableKeyPath<CropRect, Double>, _ across: KeyPath<CropRect, Double>) -> some View {
            dial(t, c[keyPath: k]) { $0[keyPath: k] = min($1, 0.95 - $0[keyPath: across]) }
        }
        return Fold(tool: .crop, changed: !c.keepsAll, open: false, reset: { set(name) { l in Self.on(&l) { n in let was = n; n = CropRect(); (n.flipX, n.flipY) = (was.flipX, was.flipY) } } }) {
            if ids.count == 1 {
                Button { if here { s.inPicture = nil } else { s.start(.crop(one.id)) } } label: { Label(here ? loc("Done") : L("Crop in the picture", "Oříznout v obraze"), systemImage: here ? "checkmark" : "crop") }.buttonStyle(Plain())
            }
            Choice(pick: Binding { c.kind } set: { k in set(name) { l in var n = l.crop ?? CropRect(); n.kind = k; l.crop = n.isEmpty ? nil : n } }, all: [(.rect, loc("Rectangle")), (.ellipse, loc("Ellipse"))], wide: true)
            switch c.kind {
            case .rect:
                edge(L("Left", "Zleva"), \.left, \.right)
                edge(L("Right", "Zprava"), \.right, \.left)
                edge(L("Top", "Shora"), \.top, \.bottom)
                edge(L("Bottom", "Zdola"), \.bottom, \.top)
                dial(loc("Softness"), c.softness, 0...1) { $0.softness = $1 }
                dial(L("Round corners", "Kulaté rohy"), c.radius, 0...1) { $0.radius = $1 }
            case .ellipse, .curve:
                if c.kind == .curve { Text(L("A shape drawn on the iPhone. It stays as it is until you pick another one.", "Tvar nakreslený na iPhonu. Zůstane, dokud nevybereš jiný.")).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true) }
                dial(loc("Feather"), c.feather, 0...1) { $0.feather = $1 }
                SwitchRow(title: loc("Invert"), on: c.invert, note: loc("Keep the outside instead.")) { v in set(name) { l in Self.on(&l) { $0.invert = v } } }
            }
        }
    }
}

struct KeyPart: View {
    let s: Session, one: Looks, ids: Set<UUID>
    let live: (@escaping (inout Looks) -> Void) -> Void, set: (String, @escaping (inout Looks) -> Void) -> Void
    var body: some View {
        let k = one.key, name = Tool.key.name, plain = ChromaKey(), picks = s.inPicture == .color(one.id)
        func dial(_ t: String, _ at: WritableKeyPath<ChromaKey, Double>, in r: ClosedRange<Double> = 0...1) -> some View {
            Dial(title: t, value: k?[keyPath: at] ?? 0, range: r, zero: plain[keyPath: at], unit: "%", live: { v in live { $0.key?[keyPath: at] = v } }, done: { s.keepPreview(name, still: true) })
        }
        let screen = k.map { $0.screen == .green ? 1 : $0.screen == .blue ? 2 : 3 } ?? 0
        return Fold(tool: .key, changed: k != nil, open: false) {
            Choice(pick: Binding { screen } set: { v in s.key(v == 0 ? nil : v == 1 ? ChromaKey.green : ChromaKey.blue, on: ids) }, all: [(0, loc("Off")), (1, loc("Green")), (2, loc("Blue"))], wide: true)
            if ids.count == 1 {
                HStack(spacing: 8) {
                    Button { if picks { s.inPicture = nil } else { s.start(.color(one.id)) } } label: { Label(picks ? L("Click in the picture…", "Klikni v obraze…") : L("Pick from the picture", "Vybrat z obrazu"), systemImage: "eyedropper") }.buttonStyle(Plain())
                    if let k { Circle().fill(k.color.color).frame(width: 18, height: 18).overlay(Circle().stroke(Ink.line)).accessibilityHidden(true) }
                }
            }
            if k == nil {
                Text(L("A green or blue screen goes away and what lies under it shows. Put the shot on the track above another one.", "Zelené nebo modré plátno zmizí a je vidět, co leží pod ním. Dej záběr na stopu nad jiný.")).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
            } else {
                dial(loc("Strength"), \.strength)
                dial(loc("Softness"), \.softness)
                dial(L("Spill", "Přesvit"), \.spill)
                dial(L("Edge", "Okraj"), \.edge, in: -1...1)
                dial(loc("Feather"), \.feather)
                dial(loc("Fill holes"), \.fillHoles)
                if ids.count == 1 { SwitchRow(title: loc("Show matte"), on: s.matte == one.id, note: loc("White stays, black goes. Grey is see-through.")) { s.matte = $0 ? one.id : nil } }
            }
        }
    }
}

struct MaskPart: View {
    let s: Session, one: Looks, ids: Set<UUID>
    let live: (@escaping (inout Looks) -> Void) -> Void, set: (String, @escaping (inout Looks) -> Void) -> Void
    /// A picture has no background to change, it is only cut out. Over the video cutting out is what one wants first.
    let clip: Bool, over: Bool
    var body: some View {
        let m = one.mask, name = Tool.mask.name, painted = m?.kind.painted == true
        func dial(_ t: String, _ at: WritableKeyPath<SubjectMask, Double>, in r: ClosedRange<Double> = 0...1) -> some View {
            Dial(title: t, value: m?[keyPath: at] ?? 0, range: r, zero: 0, unit: "%", live: { v in live { $0.mask?[keyPath: at] = v } }, done: { s.keepPreview(name, still: true) })
        }
        return Fold(tool: .mask, changed: m != nil, open: false) {
            Choice(pick: Binding { painted ? 3 : m == nil ? 0 : m!.kind == .person ? 1 : 2 } set: { v in
                set(name) { l in
                    guard v > 0 else { l.mask = nil; return }
                    var n = l.mask ?? { var n = SubjectMask(blur: over ? 0 : 0.5); if clip, over { n.cutOut = true }; return n }()
                    (n.kind, n.picks, n.magic) = (v == 1 ? .person : .subject, nil, nil)
                    l.mask = n
                }
            }, all: [(0, loc("Off")), (1, loc("People")), (2, L("Main thing", "Hlavní věc"))], wide: true)
            if let m {
                if painted { Text(L("A mask painted on the iPhone. It stays as it is until you pick another one.", "Maska namalovaná na iPhonu. Zůstane, dokud nevybereš jinou.")).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true) }
                if clip {
                    SwitchRow(title: L("Hide the background", "Schovat pozadí"), on: m.cutOut == true, note: over ? L("What lies under the clip shows instead.", "Místo něj je vidět, co leží pod klipem.") : L("The color of the background shows instead.", "Místo něj je barva pozadí videa.")) { v in set(name) { $0.mask?.cutOut = v ? true : nil } }
                    if m.cutOut != true {
                        dial(loc("Blur"), \.blur)
                        dial(loc("Darken"), \.dim)
                        dial(L("Black & white", "Černobíle"), \.desaturate)
                    }
                }
                dial(L("Edge", "Okraj"), \.grow, in: -1...1)
                dial(loc("Softness"), \.feather)
                SwitchRow(title: loc("Invert"), on: m.invert, note: L("The other way round: the background stays, the person changes.", "Naopak: zůstane pozadí a změní se člověk.")) { v in set(name) { $0.mask?.invert = v } }
            } else {
                Text(clip ? L("Finds the person in every frame. Then the background can be blurred, darkened or gone.", "Najde člověka v každém obrázku. Pozadí pak jde rozmazat, ztmavit nebo schovat.") : L("Cuts the person or the thing out of the picture.", "Vystřihne z obrázku člověka nebo věc.")).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

typealias Blend = Bombocut.BlendMode
extension Blend {
    /// (the catalog has "Add" for adding a thing)
    var word: String { self == .add ? L("Add", "Sečíst") : loc(title) }
    static var words: [(Blend, String)] { allCases.map { ($0, $0.word) } }
}
