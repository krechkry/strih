import AVFoundation
import CoreImage
import SwiftUI
import UniformTypeIdentifiers
@testable import Bombocut

/// Pictures for the galleries, drawn by the same code as the video.
enum LookShot {
    private static let ctx = CIContext(options: [.cacheIntermediates: false])
    static let size = CGSize(width: 288, height: 176)

    /// A frame of the footage itself, without any look.
    static func raw(_ file: String, _ t: Double) async -> CIImage? {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: Paths.mediaURL(file)))
        g.appliesPreferredTrackTransform = true
        g.maximumSize = CGSize(width: 480, height: 480)
        g.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 2)
        g.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 2)
        guard let i = try? await g.image(at: CMTime(seconds: max(0, t), preferredTimescale: 600)).image else { return nil }
        let c = CIImage(cgImage: i), k = max(size.width / c.extent.width, size.height / c.extent.height)
        let b = c.transformed(by: CGAffineTransform(scaleX: k, y: k)), e = b.extent
        // (made now, so every tile doesn't read the big one again)
        guard let small = ctx.createCGImage(b, from: CGRect(x: e.midX - size.width / 2, y: e.midY - size.height / 2, width: size.width, height: size.height)) else { return nil }
        return CIImage(cgImage: small)
    }
    static func make(_ i: CIImage) -> CGImage? { ctx.createCGImage(i, from: CGRect(origin: .zero, size: size)) }

    static func look(_ base: CIImage, _ id: String?) -> CIImage { id.map { FilterRenderer.apply(base, FilterLibrary.pick($0)) } ?? base }

    static func effect(_ base: CIImage, _ k: FXKind, at t: Double) -> CIImage {
        var f = ClipFX.factory(k)
        switch k {
        case .censor: return FXRenderer.censored(base, { var c = CensorFX(); c.blockSize = 0.35; return c }())
        case .stopMotion, .slowShutter:   // a picture that moves in steps shows best what they do
            let s = (f.steps?.step ?? 0.1), u = (t / s).rounded(.down) * s
            return shifted(base, dx: sin(u * 2) * 0.1)
        case .cameraShake: f.shake?.intensity = 0.7
        default: break
        }
        return FXRenderer.wholeFrame(base, [f], at: t, size: size, preview: true).cropped(to: CGRect(origin: .zero, size: size))
    }
    private static func shifted(_ i: CIImage, dx: Double) -> CIImage {
        i.clampedToExtent().transformed(by: CGAffineTransform(translationX: size.width * dx, y: 0)).cropped(to: CGRect(origin: .zero, size: size))
    }

    /// A transition at `p` (0 to 1) between two pictures.
    static func cut(_ a: CIImage, _ b: CIImage, _ c: CutTransition, _ p: Double) -> CIImage {
        let r = CGRect(origin: .zero, size: size), black = CIImage(color: .black).cropped(to: r)
        if let st = c.style { return CutStyleRenderer.draw(st, out: a, into: b, local: p * c.duration, length: c.duration, size: size, preview: true, background: black) }
        let (o, i) = c.poses(p * c.duration, length: c.duration)
        func put(_ x: CIImage, _ q: CutTransition.Pose) -> CIImage {
            let m = CGAffineTransform(translationX: -size.width / 2, y: -size.height / 2).concatenating(CGAffineTransform(scaleX: q.scale, y: q.scale))
                .concatenating(CGAffineTransform(translationX: size.width * (0.5 + q.dx), y: size.height * (0.5 - q.dy)))
            return x.transformed(by: m).applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: q.opacity)])
        }
        return put(b, i).composited(over: put(a, o)).composited(over: black).cropped(to: r)
    }
}

/// One thing in a gallery. Under the mouse it moves, when it is something that moves.
private struct LookTile: View {
    let name: String, key: String
    var picked = false
    var moves: Double?
    /// The moment the still picture shows.
    var still = 0.0
    let draw: @Sendable (Double) -> CIImage?
    @State private var image: CGImage?
    @State private var from: Date?
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Ink.control.overlay { ZStack {
                if let from, let moves {
                    SwiftUI.TimelineView(.animation(minimumInterval: 1.0 / 30)) { t in
                        if let i = draw(t.date.timeIntervalSince(from).truncatingRemainder(dividingBy: moves)).flatMap(LookShot.make) { Image(decorative: i, scale: 2).resizable().aspectRatio(contentMode: .fill) }
                    }
                } else if let image { Image(decorative: image, scale: 2).resizable().aspectRatio(contentMode: .fill) }
            } }
            .frame(maxWidth: .infinity).frame(height: 76).clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(picked ? Ink.pick : Ink.line, lineWidth: picked ? 2 : 1))
            Text(name).font(.system(size: 12, weight: picked ? .semibold : .regular)).foregroundStyle(picked ? Ink.text : Ink.soft).lineLimit(1)
        }
        .contentShape(Rectangle()).onHover { from = $0 ? Date() : nil }
        .task(id: key) {
            let d = draw, t = still
            image = await Task.detached(priority: .userInitiated) { d(t).flatMap(LookShot.make) }.value
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(name).accessibilityAddTraits(picked ? [.isButton, .isSelected] : .isButton)
    }
}

/// Colors, transitions and effects. A click puts them on what is selected (or on the clip under the playhead), a second
/// click takes them off.
struct EffectsPanel: View {
    enum Part: Hashable { case colors, cuts, effects }
    let s: Session
    @AppStorage("macEffects") private var part = 0
    @State private var bases: [CIImage] = []
    @State private var luts = LUTLibrary.files()
    @State private var mine = MyFilterStore.load()

    private var clip: Clip? { let all = s.p.footage; return (all.first { s.picked.contains($0.clip.id) } ?? s.p.clip(seenAt: s.stage.time) ?? all.first)?.clip }

    var body: some View {
        VStack(spacing: 0) {
            Choice(pick: $part, all: [(0, Tool.filters.name), (2, Tool.effects.name), (1, L("Transitions", "Přechody")), (3, Tool.gifs.name)], wide: true).padding(.horizontal, 12).padding(.bottom, 8)
            if s.p.footage.isEmpty {
                Spacer()
                Text(L("Put a shot into the video first.", "Nejdřív dej do videa nějaký záběr.")).font(.body13).foregroundStyle(Ink.soft)
                Spacer()
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(hint).font(.small).foregroundStyle(onPart ? Ink.pick : Ink.soft)
                        switch part { case 0: colors; case 1: cuts; case 2: effects; default: gifs }
                    }.padding(.horizontal, 12).padding(.bottom, 14)
                }.id(part)   // (each starts from its top)
                bottom
            }
        }
        .onChange(of: s.lutsAdded) { luts = LUTLibrary.files() }
        .task(id: "\(part)\((part == 1 ? s.joint?.id : nil)?.uuidString ?? clip?.id.uuidString ?? "")") { await load() }
    }

    private var hint: String {
        switch part {
        case 3: s.part.map { L("Click to put it in the picture for the whole marked part, \($0.long.length).", "Kliknutí ho dá do obrazu na celý označený úsek, \($0.long.length).") } ?? L("Click to put it in the picture, at the playhead.", "Kliknutí ho dá do obrazu, na playhead.")
        case 1: cutsHint
        default: looksHint
        }
    }
    private var looksHint: String {
        let n = s.aimed.count
        if let r = s.coat { return L("Applies only over the marked part, \(r.long.length).", "Použije se jen přes označený úsek, \(r.long.length).") }
        if n < 2, s.picked.isDisjoint(with: s.aimed) { return L("Applies to the clip under the playhead.", "Použije se na klip pod playheadem.") }
        // (what is selected goes before the marked part: said, so nobody waits for it there)
        if s.picksLayer { return L("Applies to the selected adjustment layer.", "Použije se na vybranou vrstvu úprav.") }
        let past = s.part == nil ? "" : L(" To use the marked part, click beside them.", " Pro označený úsek klikni na timeline vedle.")
        return (n > 1 ? L("Applies to the selected clips (\(n)).", "Použije se na vybrané klipy (\(n)).") : L("Applies to the selected clip.", "Použije se na vybraný klip.")) + past
    }

    /// A click works on the marked part.
    private var onPart: Bool { switch part { case 1: s.cutsInPart != nil; case 3: s.part != nil; default: s.coat != nil } }
    private var cutsHint: String {
        if s.p.joints.isEmpty { return L("Transitions go between two clips.", "Přechody patří mezi dva klipy.") }
        if let some = s.cutsInPart { return inPart(some) }
        if s.pickedCut != nil { return L("Click to put it on the picked cut.", "Kliknutí ho dá na vybraný střih.") }
        // (the cut is named: with a clip selected it is the one at its start, otherwise the nearest one)
        guard let j = s.joint else { return L("Drag it onto a cut.", "Přetáhni ho na střih.") }
        let a = Files.name(j.before.mediaFile), b = Files.name(j.after.mediaFile)
        return L("Click to put it between \(a) and \(b), or drag it onto another cut.", "Kliknutí ho dá mezi \(a) a \(b), nebo ho přetáhni na jiný střih.")
    }
    private func inPart(_ some: [Project.Joint]) -> String {
        switch some.count {
        case 0: L("There is no cut in the marked part.", "V označeném úseku žádný střih není.")
        case 1: L("Click to put it on the cut in the marked part.", "Kliknutí ho dá na střih v označeném úseku.")
        default: L("Click to put it on all \(some.count) cuts in the marked part.", "Kliknutí ho dá na všechny střihy v označeném úseku (\(some.count)).")
        }
    }

    private func load() async {
        guard let c = clip else { bases = []; return }
        // the two pictures that meet where it would go
        if part == 1, let j = s.joint {
            var two: [CIImage] = []
            for x in [j.before, j.after] { if let i = await LookShot.raw(x.mediaFile, (x.inPoint + x.outPoint) / 2) { two.append(i) } }
            if !Task.isCancelled { bases = two }
            return
        }
        let mid = c.inPoint + (c.outPoint - c.inPoint) / 2
        var out = [await LookShot.raw(c.mediaFile, mid)].compactMap { $0 }
        if part == 1 {
            // (no cut yet: another moment of the same shot)
            if let b = await LookShot.raw(c.mediaFile, c.inPoint) { out.append(b) }
        }
        if !Task.isCancelled { bases = out }
    }

    private func grid<V: View>(_ title: String?, @ViewBuilder _ tiles: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title { Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(Ink.faint) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 98, maximum: 170), spacing: 9)], spacing: 12, content: tiles)
        }
    }

    // MARK: Colors

    private var colors: some View {
        VStack(alignment: .leading, spacing: 16) {
            grid(nil) { look(nil, L("No filter", "Bez filtru")) }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(L("My LUTs and filters", "Moje LUTy a filtry")).font(.system(size: 12, weight: .medium)).foregroundStyle(Ink.faint)
                    Spacer()
                    Button { chooseLUT() } label: { Label(L("LUT…", "Nahrát LUT…"), systemImage: "plus") }.buttonStyle(Plain()).help(L("A .cube file", "Soubor .cube"))
                }
                if !luts.isEmpty || !mine.isEmpty {
                    grid(nil) {
                        ForEach(mine) { look($0.id, $0.name) }
                        ForEach(luts, id: \.self) { f in
                            look(FilterLibrary.lutID(f), LUTLibrary.title(f)).contextMenu { Button(L("Delete the LUT", "Smazat LUT")) { LUTLibrary.remove(f); luts = LUTLibrary.files() } }
                        }
                    }
                }
            }
            grid("Bombocut") { ForEach(FilterLibrary.builtIn) { look($0.id, loc($0.name)) } }
            grid(L("For footage shot in LOG", "Pro záběry natočené v LOGu")) { ForEach(FilterLibrary.log) { look($0.id, loc($0.name)) } }
        }
    }
    private func look(_ id: String?, _ name: String) -> some View {
        let base = bases.first, now = s.worn, on = now.first?.filter?.id == id && (id == nil || !now.isEmpty)
        return LookTile(name: name, key: "\(id ?? "")\(base.map { ObjectIdentifier($0).hashValue } ?? 0)", picked: on) { _ in base.map { LookShot.look($0, id) } }
            .onTapGesture { s.look(on && id != nil ? nil : id) }
            .mouseOver { on in if on { s.tryLook(id) } else { s.dropPreview() } }
            .onDrag { NSItemProvider(object: PanelDrag.text(.look, id ?? "none") as NSString) }
    }
    private func chooseLUT() {
        let o = NSOpenPanel()
        o.allowsMultipleSelection = true
        o.allowedContentTypes = [UTType(filenameExtension: "cube")].compactMap { $0 }
        o.prompt = L("Add", "Přidat")
        guard o.runModal() == .OK else { return }
        s.addLUTs(o.urls)
    }

    // MARK: Transitions

    private var cuts: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(CutTransition.groups, id: \.0) { title, list in grid(title) { ForEach(list, id: \.key) { cut($0) } } }
        }
    }
    private func cut(_ c: CutTransition) -> some View {
        let b = bases, some = s.cutsInPart, on = some.map { !$0.isEmpty && $0.allSatisfy { $0.cut?.key == c.key } } ?? (s.joint?.cut?.key == c.key)
        return LookTile(name: c.name, key: "\(c.key)\(b.map { ObjectIdentifier($0).hashValue })", picked: on, moves: c.duration + 0.7, still: c.duration * 0.42) { t in
            b.count < 2 ? b.first : t > c.duration ? b[1] : LookShot.cut(b[0], b[1], c, t / c.duration)
        }
        .onTapGesture { s.transition(on ? nil : c) }
        .onDrag { NSItemProvider(object: PanelDrag.text(.cut, c.key) as NSString) }
    }

    // MARK: Effects

    private var effects: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(FXKind.groups, id: \.0) { title, list in grid(title) { ForEach(list) { effect($0) } } }
        }
    }
    private func effect(_ k: FXKind) -> some View {
        let base = bases.first, on = s.worn.first?.fxs.contains { $0.kind == k } == true
        return LookTile(name: loc(k.name), key: "\(k)\(base.map { ObjectIdentifier($0).hashValue } ?? 0)", picked: on, moves: 4, still: 0.6) { t in base.map { LookShot.effect($0, k, at: t) } }
            .onTapGesture { s.effect(k) }
            .onDrag { NSItemProvider(object: PanelDrag.text(.effect, k.rawValue) as NSString) }
    }

    // MARK: GIFs

    private var gifs: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(Gifs.groups, id: \.0) { title, list in
                grid(title) { ForEach(list) { g in LookTile(name: g.name, key: g.id, moves: g.moves, still: g.still) { Gifs.picture(g, at: $0) }.onTapGesture { s.addGif(g) } } }
            }
            Text(L("Your own GIF? Drop it on the window like any other shot.", "Vlastní GIF? Přetáhni ho do okna jako každý jiný záběr.")).font(.small).foregroundStyle(Ink.soft)
        }
    }

    // MARK: All of it

    @ViewBuilder private var bottom: some View {
        let many = s.p.footage.count > 1, r = s.part
        if many, part == 0, s.coat == nil, !s.picksLayer, let f = s.worn.first?.filter {
            row(r == nil ? L("On the whole video", "Na celé video") : L("On all clips in the marked part", "Na všechny klipy v označeném úseku")) { s.lookEverywhere(f) }
        } else if many, part == 1, s.cutsInPart == nil, let c = s.joint?.cut {
            row(r == nil ? L("On all cuts", "Na všechny střihy") : L("On all cuts in the marked part", "Na všechny střihy v označeném úseku")) { s.transitionEverywhere(c) }
        }
    }
    private func row(_ t: String, _ go: @escaping () -> Void) -> some View {
        HStack { Button(t, action: go).buttonStyle(Plain()); Spacer(minLength: 0) }.padding(10).overlay(alignment: .top) { Rectangle().fill(Ink.line).frame(height: 1) }
    }
}

extension CutTransition {
    /// What it is called in a project file and on the pasteboard.
    var key: String { style.map { "style." + $0.kind.rawValue } ?? kind.rawValue }
    var name: String { style.map { loc($0.kind.title) } ?? Self.names[kind].map { $0() } ?? loc(kind.title) }
    private static var names: [MotionAnim: () -> String] {
        [.fade: { loc("Crossfade") }, .smooth: { L("Smooth cut", "Plynulý střih") }, .zoomIn: { L("Zoom in", "Přiblížení") }, .zoomOut: { L("Zoom out", "Oddálení") },
         .slideLeft: { L("Push left", "Posun doleva") }, .slideRight: { L("Push right", "Posun doprava") }, .slideUp: { L("Push up", "Posun nahoru") }, .slideDown: { L("Push down", "Posun dolů") }]
    }
    init(key: String) {
        self.init()
        if key.hasPrefix("style."), let k = CutStyleKind(rawValue: String(key.dropFirst(6))) {
            style = CutStyle(kind: k)
            duration = switch k { case .flash: 0.4; case .lightLeak: 0.9; case .shake: 0.5; default: k.needsMask ? 1 : 0.6 }
        } else { kind = MotionAnim(rawValue: key) ?? .fade }
    }
    static var groups: [(String, [CutTransition])] {
        [(L("Simple", "Jednoduché"), ["fade", "smooth", "zoomIn", "zoomOut", "slideLeft", "slideRight", "slideUp", "slideDown"].map(CutTransition.init(key:))),
         (L("Bold", "Výrazné"), [CutStyleKind.flash, .lightLeak, .shake, .glitch, .invertFrame].map { CutTransition(key: "style." + $0.rawValue) }),
         (L("Around a person", "Kolem člověka"), [CutStyleKind.flashMask, .subjectSlideUp, .subjectSlideLeft, .subjectSlideRight].map { CutTransition(key: "style." + $0.rawValue) })]
    }
}

extension FXKind {
    static var groups: [(String, [FXKind])] {
        [(L("Old cameras", "Staré kamery"), [.dadcam, .vhs, .lowQuality]), (L("Movement", "Pohyb"), [.cameraShake, .stopMotion, .slowShutter, .wiggle]),
         (L("Lens", "Objektiv"), [.lensBlur, .helios, .gaussianBlur, .invertColor]), (L("Hide a face", "Schovat tvář"), [.censor, .censorBar])]
    }
    /// The app's name for it, in English (the catalog has the Czech one).
    var name: String { title }
}

// MARK: - Putting them on

extension Session {
    /// The cut a transition would go on: at the start of the selected clip, otherwise the nearest one on any track.
    var joint: Project.Joint? { joint(near: stage.time) }
    func joint(near t: Double, on lane: Int? = nil) -> Project.Joint? {
        let shut = Set(p.joints.map(\.lane)).filter { p.lockedLane($0) }, all = p.joints.filter { (lane == nil || $0.lane == lane) && !shut.contains($0.lane) }
        if lane == nil, let id = pickedCut, let j = all.first(where: { $0.id == id }) { return j }
        if lane == nil, picked.count == 1, let j = all.first(where: { picked.contains($0.id) }) { return j }
        // (a cut of the track the selected clip lies on comes before the others)
        let own = lane == nil ? Set(p.overlayLanes.filter { picked.contains($0.key) }.values).union(p.clips.contains { picked.contains($0.id) } ? [1] : []) : []
        let near = all.filter { own.contains($0.lane) }
        return (near.isEmpty ? all : near).min { (abs($0.time - t), -$0.lane) < (abs($1.time - t), -$1.lane) }
    }

    private func with(_ id: String?) -> (LookFilter?) -> LookFilter? {
        { was in id.map { i in var f = FilterLibrary.pick(i); if let k = was?.strength { f.strength = k }; return f } }
    }
    func tryLook(_ id: String?) {
        guard !stage.playing else { return }
        let ids = aimed, f = with(id)
        if let r = coat {
            guard id != nil || coatLayer != nil else { return }
            return tryDress(r) { $0.filter = f($0.filter) }
        }
        preview(still: true) { $0.eachLook(ids) { $0.filter = f($0.filter) } }
    }
    func look(_ id: String?, on: Set<UUID>? = nil) {
        let r = on == nil ? coat : nil, layer = r == nil ? nil : coatLayer
        let ids = on ?? layer.map { [$0.id] } ?? aimed, f = with(id), what = id == nil ? L("Filter off", "Filtr pryč") : "\(Tool.oneFilter) \(FilterLibrary.def(id!).map { loc($0.name) } ?? "")"
        guard id != nil else {
            if r != nil, layer == nil { return sayNoLayer() }
            undress(ids, what) { $0.filter = nil }
            return
        }
        if let r { return dress(r, what) { $0.filter = f($0.filter) } }
        change(what, still: true) { $0.eachLook(ids) { $0.filter = f($0.filter) } }
        if picked.isDisjoint(with: ids) { picked = ids }
    }
    /// Nothing lies over the marked part, so there is nothing to take off: clips are changed when they are picked.
    private func sayNoLayer() {
        Desk.shared.say(L("There is nothing over the marked part. To change the clips themselves, select them.", "Přes označený úsek nic není. Když chceš změnit samotné klipy, vyber je."))
    }
    func lookEverywhere(_ f: LookFilter) {
        let r = part, ids = r.map { Set(pictures(in: $0).map(\.id)) } ?? Set(p.footage.map(\.clip.id))
        change(r == nil ? L("Filter on the whole video", "Filtr na celé video") : L("Filter on the marked part", "Filtr na označený úsek"), still: true) { q in q.eachLook(ids) { $0.filter = f } }
        sayWhole(ids, r)
    }

    func addLUTs(_ urls: [URL]) {
        let n = LUTLibrary.add(urls)
        if n > 0 { UserDefaults.standard.set(0, forKey: "macEffects"); lutsAdded += 1 }
        Desk.shared.say(n == 0 ? L("This LUT can't be read. It has to be a .cube file.", "Tenhle LUT nejde přečíst. Musí to být soubor .cube.") : Tongue.count(n, ("LUT is", "LUTs are"), ("LUT je", "LUTy jsou", "LUTů je")) + L(" in My LUTs and looks.", " v Moje LUTy a looky."), bad: n == 0)
    }

    func transition(_ c: CutTransition?, at id: UUID? = nil) {
        if id == nil, let some = cutsInPart {
            guard !some.isEmpty else { return Desk.shared.say(L("There is no cut in the marked part.", "V označeném úseku žádný střih není."), bad: true) }
            return transitions(c, on: some)
        }
        guard let id = id ?? joint?.id else { return Desk.shared.say(L("A transition needs two clips next to each other.", "Přechod potřebuje dva klipy vedle sebe."), bad: true) }
        let long = trackEnds
        arrange(c == nil ? L("Transition off", "Přechod pryč") : L("Transition \(c!.name)", "Přechod \(c!.name)")) { try $0.setCut(id, c) }
        sayShorter(long)
        if let c { Session.used(c) }
        if let start = p.joints.first(where: { $0.id == id })?.time, c != nil {
            pickCut(before: id)
            // a look at it right away
            let a = max(0, start - (c!.duration / 2 + 0.6))
            Task { await stage.settled(); stage.play(from: a, to: start + c!.duration / 2 + 0.6) }
        }
    }
    /// Where the picture tracks end.
    private var trackEnds: [Int: Double] { p.picture.lanes.compactMapValues { $0.last?.end } }
    /// A transition needs footage behind the cut. Where there is none the clips overlap and what comes after moves up.
    private func sayShorter(_ was: [Int: Double]) { if let t = shorter(was) { Desk.shared.say(t) } }
    private func shorter(_ was: [Int: Double]) -> String? {
        let now = trackEnds, d = was.map { $0.value - (now[$0.key] ?? $0.value) }.max() ?? 0
        guard d > 0.02 else { return nil }
        let n = String(format: "%.1f", d).replacingOccurrences(of: ".", with: L(".", ","))
        return L("There is no spare footage at the cut, so the clips overlap and the rest came \(n) s sooner.", "Záběry nemají za střihem nic navíc, proto se překryjí a zbytek se posunul o \(n) s dřív.")
    }
    /// On all cuts, or on all of them in the marked part.
    func transitionEverywhere(_ c: CutTransition) {
        if let r = part { return transitions(c, on: cuts(in: r)) }
        let long = trackEnds
        defer { sayShorter(long) }
        arrange(L("Transition on all cuts", "Přechod na všechny střihy")) { q in
            for j in q.joints where !q.lockedLane(j.lane) { try q.setCut(j.id, c) }
        }
    }
    /// On these cuts of the marked part at once. nil takes them off.
    private func transitions(_ c: CutTransition?, on some: [Project.Joint]) {
        let long = trackEnds, ids = some.map(\.id), n = some.count, shut = p.locked
        following {
            arrange(c == nil ? L("Transitions off", "Přechody pryč") : L("Transition \(c!.name) in the marked part", "Přechod \(c!.name) v označeném úseku")) { q in
                let there = Set(q.joints.map(\.id)), was = q
                for id in ids where there.contains(id) { try q.setCut(id, c) }
                q.keepLooks(since: was, but: shut)
            }
        }
        guard Desk.shared.says?.bad != true else { return }
        Desk.shared.say((c == nil ? L("Transitions in the marked part are off.", "Přechody v označeném úseku jsou pryč.")
            : L("\(c!.name) is on \(Tongue.count(n, ("cut", "cuts"), ("", "", ""))) in the marked part.", "\(c!.name): \(Tongue.count(n, ("", ""), ("střih", "střihy", "střihů"))) v označeném úseku."))
            + (shorter(long).map { " " + $0 } ?? ""))
        if let c, let t = p.joints.first(where: { $0.id == ids[0] })?.time {
            Task { await stage.settled(); stage.play(from: max(0, t - c.duration / 2 - 0.6), to: t + c.duration / 2 + 0.6) }
        }
    }

    /// On, or off when all of them have it.
    func effect(_ k: FXKind, on: Set<UUID>? = nil) {
        let r = on == nil ? coat : nil, layer = r == nil ? nil : coatLayer
        let ids = on ?? layer.map { [$0.id] } ?? (r == nil ? aimed : [])
        guard !ids.isEmpty || r != nil else { return }
        let has = !ids.isEmpty && p.looks(ids).allSatisfy { $0.fxs.contains { $0.kind == k } }, new = k.isCensorOfFaces(ClipFX.remembered(k))
        if has { return undress(ids, L("Effect off", "Efekt pryč")) { $0.fxs.removeAll { $0.kind == k } } }
        let what = L("Effect \(loc(k.name))", "Efekt \(loc(k.name))"), put: (inout Looks) -> Void = { x in if !x.fxs.contains(where: { $0.kind == k }) { x.fxs.append(new) } }
        if let r { return dress(r, what, put) }
        change(what, still: true) { $0.eachLook(ids, put) }
        if picked.isDisjoint(with: ids) { picked = ids }
        if k == .censor || k == .censorBar { findFaces(ids, k) }
    }

    /// Finds the faces (or the eyes) in the footage, so the squares sit on them.
    func findFaces(_ ids: Set<UUID>, _ k: FXKind) {
        let some = p.footage.map(\.clip).filter { ids.contains($0.id) }
        guard !some.isEmpty else { return }
        hunting = 0
        Task {
            defer { hunting = nil }
            var faces: [UUID: CensorFaceTrack] = [:], eyes: [UUID: CensorEyeTrack] = [:]
            for (n, c) in some.enumerated() {
                let told: @Sendable (Double) -> Void = { f in Task { @MainActor in if self.hunting != nil { self.hunting = (Double(n) + f) / Double(some.count) } } }
                do {
                    if k == .censorBar { eyes[c.id] = try await Task.detached { try await CensorAnalysis.eyes(file: c.mediaFile, from: c.inPoint, to: c.outPoint, progress: told, isCancelled: { false }) }.value }
                    else { faces[c.id] = try await Task.detached { try await CensorAnalysis.faces(file: c.mediaFile, from: c.inPoint, to: c.outPoint, progress: told, isCancelled: { false }) }.value }
                } catch { Desk.shared.say(inWords(error), bad: true) }
            }
            if faces.values.allSatisfy(\.faces.isEmpty) && eyes.values.allSatisfy(\.eyes.isEmpty) { Desk.shared.say(L("I found no face in it.", "Žádnou tvář jsem v tom nenašel."), bad: true) }
            let (f, e) = (faces, eyes)
            change(L("Follow the faces", "Sledovat tváře"), still: true) { q in
                q.editClips(Set(some.map(\.id))) { c in
                    guard let n = c.fxs.firstIndex(where: { $0.kind == k }) else { return }
                    var x = c.fxs[n].censorSettings
                    if let t = f[c.id] { x.faceTrack = t } else if let t = e[c.id] { x.eyeTrack = t } else { return }
                    c.fxs[n].censor = x
                }
            }
        }
    }
}

extension FXKind {
    /// Censoring starts on the faces, not on the whole picture.
    fileprivate func isCensorOfFaces(_ f: ClipFX) -> ClipFX {
        guard self == .censor else { return f }
        var n = f, c = f.censorSettings
        (c.area, c.faces) = (.none, true)
        n.censor = c
        return n
    }
}
