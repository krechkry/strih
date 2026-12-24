import AppKit
import AVFoundation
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
        /// Something is marked that should be followed (Following.swift).
        case track(UUID)
        /// A crop is drawn by hand.
        case curve(UUID)
        /// The first or the last frame of an AutoZoom is set.
        case zoom(UUID, end: Bool)
        var id: UUID { switch self { case .crop(let i), .color(let i), .track(let i), .curve(let i), .zoom(let i, _): i } }
    }

    /// The shared drawing shows the whole picture around a crop, and no key while its color is picked.
    func tellPicture() {
        let l = LookStore.shared
        var crop: UUID?, bare = false, whole: UUID?
        switch inPicture { case .crop(let id), .curve(let id): crop = id; case .color: bare = true; case .zoom(let id, _): whole = id; case .track, nil: break }
        if case .track = inPicture {} else { endFollow() }
        l.cropEditClip = crop
        l.framingClip = crop ?? whole
        l.bypassKey = bare
        l.keyMatte = inPicture == nil ? matte : nil
        stage.show(played(p))
    }

    /// The playhead comes to a thing that isn't under it.
    func come(to id: UUID) {
        if p.stack(named: id) != nil { return show([id]) }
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

/// What the mouse does in the picture now, under it.
struct PictureLine: View {
    let s: Session
    var body: some View {
        switch s.inPicture {
        case .crop, .curve, .zoom: CropLine(s: s)
        case .track: if let f = s.follow { FollowLine(s: s, f: f) }
        default: EmptyView()
        }
    }
}

/// Says that the edges can be dragged now, and ends it.
struct CropLine: View {
    let s: Session
    private var hint: String {
        if case .zoom(_, let end) = s.inPicture { return end ? L("This part shows at the end. Move it, a corner makes it closer.", "Tohle bude vidět na konci. Posuň to, rohem přiblížíš.") : L("This part shows at the start. Move it, a corner makes it closer.", "Tohle bude vidět na začátku. Posuň to, rohem přiblížíš.") }
        guard case .curve(let id) = s.inPicture else { return L("Drag the edges. Grab the middle to move the crop.", "Táhni za okraje. Chytni výřez uprostřed a posuň ho.") }
        let c = s.p.looks([id], at: s.keyTime).first?.crop, n = c?.points.count ?? 0
        if c?.closed == true, n >= 3 { return L("Drag a point, click the line to add one, double-click to remove it.", "Táhni za bod, klik na čáru ho přidá, dvojklik smaže.") }
        return n >= 3 ? L("Click the next point. The first one closes the shape.", "Klikni na další bod. Klik na první tvar uzavře.") : L("Draw around what should stay, or click point by point.", "Obkresli, co má zůstat, nebo klikej bod po bodu.")
    }
    var body: some View {
        HStack(spacing: 12) {
            Text(hint).font(.body13).lineLimit(1).fixedSize()
            Button(loc("Done")) { s.inPicture = nil }.buttonStyle(Main()).help("Enter")
        }
        .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 11).fill(Ink.control)).overlay(RoundedRectangle(cornerRadius: 11).stroke(Ink.line)).onTop("mode")
        .shadow(color: .black.opacity(0.25), radius: 14, y: 6)
        .opacity(s.draft == nil ? 1 : 0).animation(.easeOut(duration: 0.12), value: s.draft == nil)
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

// MARK: - Their places on the right

struct CropPart: View {
    let s: Session, one: Looks, ids: Set<UUID>
    let live: (@escaping (inout Looks) -> Void) -> Void, set: (String, @escaping (inout Looks) -> Void) -> Void

    private static func on(_ l: inout Looks, keep: Bool = false, _ body: (inout CropRect) -> Void) { var c = l.crop ?? CropRect(); body(&c); l.crop = c.isEmpty && !keep ? nil : c }
    /// Another shape is set in the picture right away.
    private func reach(_ k: CropKind) { if s.inPicture != nil || k == .curve, ids.count == 1 { s.start(k == .curve ? .curve(one.id) : .crop(one.id)) } }
    var body: some View {
        let c = one.crop ?? CropRect(), name = Tool.crop.name, here = s.inPicture == .crop(one.id) || s.inPicture == .curve(one.id)
        func dial(_ t: String, _ v: Double, _ range: ClosedRange<Double> = 0...0.95, _ put: @escaping (inout CropRect, Double) -> Void) -> some View {
            Dial(title: t, value: v, range: range, zero: 0, unit: "%", live: { n in live { l in Self.on(&l) { put(&$0, n) } } }, done: { s.keepPreview(name, still: true) })
        }
        // an edge stops before the one across from it
        func edge(_ t: String, _ k: WritableKeyPath<CropRect, Double>, _ across: KeyPath<CropRect, Double>) -> some View {
            dial(t, c[keyPath: k]) { $0[keyPath: k] = min($1, 0.95 - $0[keyPath: across]) }
        }
        return Fold(tool: .crop, changed: !c.keepsAll, open: false, reset: { set(name) { l in Self.on(&l) { n in let was = n; n = CropRect(); (n.flipX, n.flipY) = (was.flipX, was.flipY) } } }) {
            if ids.count == 1 {
                // (Done is by the picture, only there)
                Button { s.start(c.kind == .curve ? .curve(one.id) : .crop(one.id)) } label: { Label(c.kind == .curve ? c.points.count < 3 ? L("Draw in the picture", "Nakreslit v obraze") : L("Change it in the picture", "Upravit v obraze") : L("Crop in the picture", "Oříznout v obraze"), systemImage: c.kind == .curve ? "scribble" : "crop") }.buttonStyle(Plain()).disabled(here)
            }
            Choice(pick: Binding { c.kind } set: { k in set(name) { l in var n = l.crop ?? CropRect(); n.kind = k; l.crop = n.isEmpty && k != .curve ? nil : n }; reach(k) }, all: [(.rect, loc("Rectangle")), (.ellipse, loc("Ellipse"))] + (ids.count == 1 || c.kind == .curve ? [(.curve, loc("Curve"))] : []), wide: true)
            switch c.kind {
            case .rect:
                edge(L("Left", "Zleva"), \.left, \.right)
                edge(L("Right", "Zprava"), \.right, \.left)
                edge(L("Top", "Shora"), \.top, \.bottom)
                edge(L("Bottom", "Zdola"), \.bottom, \.top)
                dial(loc("Softness"), c.softness, 0...1) { $0.softness = $1 }
                dial(L("Round corners", "Kulaté rohy"), c.radius, 0...1) { $0.radius = $1 }
            case .ellipse, .curve:
                if c.kind == .curve {
                    Choice(pick: Binding { c.choppy } set: { v in set(name) { l in Self.on(&l, keep: true) { $0.choppy = v } } }, all: [(true, loc("Choppy")), (false, loc("Smooth"))], wide: true)
                    if !c.points.isEmpty { Button(L("Draw it again", "Nakreslit znovu")) { set(name) { l in Self.on(&l, keep: true) { ($0.points, $0.closed) = ([], false) } }; s.start(.curve(one.id)) }.buttonStyle(Plain()) }
                }
                dial(loc("Feather"), c.feather, 0...1) { $0.feather = $1 }
                SwitchRow(title: loc("Invert"), on: c.invert, note: loc("Keep the outside instead.")) { v in set(name) { l in Self.on(&l) { $0.invert = v } } }
            }
        }
    }
}

struct KeyPart: View {
    let s: Session, one: Looks, ids: Set<UUID>, some: String?, over: Bool
    let live: (@escaping (inout Looks) -> Void) -> Void, set: (String, @escaping (inout Looks) -> Void) -> Void
    var body: some View {
        let k = one.key, name = Tool.key.name, plain = ChromaKey(), picks = s.inPicture == .color(one.id)
        func dial(_ t: String, _ at: WritableKeyPath<ChromaKey, Double>, in r: ClosedRange<Double> = 0...1) -> some View {
            Dial(title: t, value: k?[keyPath: at] ?? 0, range: r, zero: plain[keyPath: at], unit: "%", live: { v in live { $0.key?[keyPath: at] = v } }, done: { s.keepPreview(name, still: true) })
        }
        let screen = k.map { $0.screen == .green ? 1 : $0.screen == .blue ? 2 : 3 } ?? 0
        return Fold(tool: .key, remove: { s.drop(.key) { [ids] in $0.eachLook(ids) { $0.key = nil } } }, some: some) {
            Choice(pick: Binding { screen } set: { v in s.key(v == 1 ? ChromaKey.green : ChromaKey.blue, on: ids) }, all: [(1, loc("Green")), (2, loc("Blue"))], wide: true)
            if ids.count == 1 {
                HStack(spacing: 8) {
                    Button { if picks { s.inPicture = nil } else { s.start(.color(one.id)) } } label: { Label(picks ? L("Click in the picture…", "Klikni v obraze…") : L("Pick from the picture", "Vybrat z obrazu"), systemImage: "eyedropper") }.buttonStyle(Plain())
                    if let k { Circle().fill(k.color.color).frame(width: 18, height: 18).overlay(Circle().stroke(Ink.line)).accessibilityHidden(true) }
                }
                if picks { Text(L("On the color that should go. Esc leaves it as it was.", "Na barvu, která má zmizet. Esc to nechá, jak to bylo.")).font(.small).foregroundStyle(Ink.pick).fixedSize(horizontal: false, vertical: true) }
            }
            if k != nil {
                if !over { Text(L("What lies under it shows instead. Put the shot on the track above another one.", "Místo plátna je vidět, co leží pod ním. Dej záběr na stopu nad jiný.")).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true) }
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

/// Whether there is anybody (or anything that stands out) in a picture of some footage.
private enum Somebody {
    static func isIn(_ file: String, _ t: Double, _ kind: SubjectMask.Kind) async -> Bool? {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: Paths.mediaURL(file)))
        g.appliesPreferredTrackTransform = true
        g.maximumSize = CGSize(width: 512, height: 512)
        (g.requestedTimeToleranceBefore, g.requestedTimeToleranceAfter) = (CMTime(value: 1, timescale: 5), CMTime(value: 1, timescale: 5))
        guard let i = try? await g.image(at: CMTime(seconds: max(0, t), preferredTimescale: 600)).image else { return nil }
        return await Task.detached(priority: .utility) {
            let c = CIImage(cgImage: i)
            guard let m = SubjectMasker.shared.mask(for: c, frame: c.extent, kind: kind) else { return false }
            // (small on purpose: a few bright points are noise, a person is an area)
            let k = 64 / max(c.extent.width, c.extent.height), small = m.transformed(by: CGAffineTransform(scaleX: k, y: k)), w = 64
            var d = [UInt8](repeating: 0, count: w * w * 4)
            CIContext(options: [.cacheIntermediates: false]).render(small, toBitmap: &d, rowBytes: w * 4, bounds: CGRect(x: 0, y: 0, width: w, height: w), format: .RGBA8, colorSpace: nil)
            return stride(from: 0, to: d.count, by: 4).filter { d[$0] > 110 }.count >= 4
        }.value
    }
}
/// Under the choice of a mask: that there is nobody to be found where the playhead stands. Otherwise the whole picture
/// goes blurred or black and nobody knows why.
private struct NobodyHere: View {
    let s: Session, id: UUID, kind: SubjectMask.Kind
    @State private var none = false
    private struct Place: Equatable { let file: String, t: Double, kind: SubjectMask.Kind }
    private var place: Place? {
        guard !s.stage.playing, let c = s.p.clipAnywhere(id), let from = s.p.clipStart(id) else { return nil }
        return Place(file: c.mediaFile, t: (c.retime.source(atLocal: min(max(0, s.stage.time - from), max(0, c.duration - 0.05))) * 4).rounded() / 4, kind: kind)
    }
    var body: some View {
        VStack(spacing: 0) {   // (there also when empty, or nobody would look)
            if none {
                Label(kind == .person ? L("I don't see anybody in this picture. Try the main thing.", "V tomhle obraze nikoho nevidím. Zkus Hlavní věc.") : L("Nothing stands out in this picture.", "V tomhle obraze nic nevyčnívá."), systemImage: "person.fill.questionmark")
                    .font(.small).foregroundStyle(Ink.warn).fixedSize(horizontal: false, vertical: true)
            }
        }
        .task(id: place) {
            guard let x = place else { return }
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            let found = await Somebody.isIn(x.file, x.t, x.kind)
            if !Task.isCancelled { none = found == false }
        }
    }
}

struct MaskPart: View {
    let s: Session, one: Looks, ids: Set<UUID>, some: String?
    let live: (@escaping (inout Looks) -> Void) -> Void, set: (String, @escaping (inout Looks) -> Void) -> Void
    /// A picture has no background to change, it is only cut out. Over the video cutting out is what one wants first.
    let clip: Bool, over: Bool
    var body: some View {
        let m = one.mask, name = Tool.mask.name, painted = m?.kind.painted == true
        func dial(_ t: String, _ at: WritableKeyPath<SubjectMask, Double>, in r: ClosedRange<Double> = 0...1) -> some View {
            Dial(title: t, value: m?[keyPath: at] ?? 0, range: r, zero: 0, unit: "%", live: { v in live { $0.mask?[keyPath: at] = v } }, done: { s.keepPreview(name, still: true) })
        }
        return Fold(tool: .mask, remove: { s.drop(.mask) { [ids] in $0.eachLook(ids) { $0.mask = nil } } }, some: some) {
            Choice(pick: Binding { painted ? 3 : m == nil ? 0 : m!.kind == .person ? 1 : 2 } set: { v in
                set(name) { l in
                    var n = l.mask ?? { var n = SubjectMask(blur: over ? 0 : 0.5); if clip, over { n.cutOut = true }; return n }()
                    (n.kind, n.picks, n.magic) = (v == 1 ? .person : .subject, nil, nil)
                    l.mask = n
                }
            }, all: [(1, loc("People")), (2, L("Main thing", "Hlavní věc"))], wide: true)
            if let m, ids.count == 1, m.kind == .person || m.kind == .subject { NobodyHere(s: s, id: one.id, kind: m.kind) }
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
                if clip, ids.count == 1, s.p.clipAnywhere(one.id)?.still == false { CutoutButton(s: s, id: one.id) }
            }
        }
    }
}

extension Blend {
    /// (the catalog has "Add" for adding a thing)
    var word: String { self == .add ? L("Add", "Sečíst") : loc(title) }
    static var words: [(Blend, String)] { allCases.map { ($0, $0.word) } }
}
