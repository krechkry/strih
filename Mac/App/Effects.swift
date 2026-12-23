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

    private var clip: Clip? { s.p.clips.first { s.picked.contains($0.id) && !$0.isGap } ?? s.p.clip(at: s.stage.time).flatMap { $0.clip.isGap ? nil : $0.clip } ?? s.p.clips.first { !$0.isGap } }

    var body: some View {
        VStack(spacing: 0) {
            Choice(pick: $part, all: [(0, L("Colors", "Barvy")), (1, L("Transitions", "Přechody")), (2, L("Effects", "Efekty"))], wide: true).padding(.horizontal, 12).padding(.bottom, 8)
            if s.p.clips.allSatisfy(\.isGap) {
                Spacer()
                Text(L("Put a shot into the video first.", "Nejdřív dej do videa nějaký záběr.")).font(.body13).foregroundStyle(Ink.soft)
                Spacer()
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(hint).font(.small).foregroundStyle(Ink.soft)
                        switch part { case 0: colors; case 1: cuts; default: effects }
                    }.padding(.horizontal, 12).padding(.bottom, 14)
                }
                bottom
            }
        }
        .onChange(of: s.lutsAdded) { luts = LUTLibrary.files() }
        .task(id: "\(part)\(clip?.id.uuidString ?? "")") { await load() }
    }

    private var hint: String {
        let n = s.aimed.count
        return switch part {
        case 1: s.p.clips.filter { !$0.isGap }.count < 2 ? L("Transitions go between two clips.", "Přechody patří mezi dva klipy.") : L("Click to put it on the cut nearest the playhead, or drag it onto a cut.", "Kliknutí ho dá na střih nejblíž playheadu, nebo ho na střih přetáhni.")
        default: n > 1 ? L("Applies to what is selected (\(n)).", "Použije se na označené (\(n)).") : s.picked.isDisjoint(with: s.aimed) ? L("Applies to the clip under the playhead.", "Použije se na klip pod playheadem.") : L("Applies to the selected clip.", "Použije se na označený klip.")
        }
    }

    private func load() async {
        guard let c = clip else { bases = []; return }
        let mid = c.inPoint + (c.outPoint - c.inPoint) / 2
        var out = [await LookShot.raw(c.mediaFile, mid)].compactMap { $0 }
        if part == 1 {
            // the two pictures that meet, or another moment of the same shot
            let all = s.p.clips.filter { !$0.isGap }, k = all.firstIndex { $0.id == c.id } ?? 0, other = all.count > 1 ? all[k + 1 < all.count ? k + 1 : k - 1] : c
            if let b = await LookShot.raw(other.mediaFile, other.id == c.id ? c.inPoint : (other.inPoint + other.outPoint) / 2) { out.append(b) }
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
            grid(nil) { look(nil, L("None", "Bez úprav")) }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(L("My LUTs and looks", "Moje LUTy a looky")).font(.system(size: 12, weight: .medium)).foregroundStyle(Ink.faint)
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
        let base = bases.first, on = clip?.filter?.id == id
        return LookTile(name: name, key: "\(id ?? "")\(base.map { ObjectIdentifier($0).hashValue } ?? 0)", picked: on) { _ in base.map { LookShot.look($0, id) } }
            .onTapGesture { s.look(on && id != nil ? nil : id) }
            .onHover { on in if on { s.tryLook(id) } else { s.dropPreview() } }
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
        let b = bases, on = s.nearCut.flatMap { id in s.p.clips.first { $0.id == id }?.cut }?.key == c.key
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
        let base = bases.first, on = clip?.fxs.contains { $0.kind == k } == true
        return LookTile(name: loc(k.name), key: "\(k)\(base.map { ObjectIdentifier($0).hashValue } ?? 0)", picked: on, moves: 4, still: 0.6) { t in base.map { LookShot.effect($0, k, at: t) } }
            .onTapGesture { s.effect(k) }
            .onDrag { NSItemProvider(object: PanelDrag.text(.effect, k.rawValue) as NSString) }
    }

    // MARK: All of it

    @ViewBuilder private var bottom: some View {
        let many = s.p.clips.filter { !$0.isGap }.count > 1
        if many, part == 0, let f = clip?.filter {
            row(L("On the whole video", "Na celé video")) { s.lookEverywhere(f) }
        } else if many, part == 1, let id = s.nearCut, let c = s.p.clips.first(where: { $0.id == id })?.cut {
            row(L("On all cuts", "Na všechny střihy")) { s.transitionEverywhere(c) }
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
        [.fade: { L("Dissolve", "Prolnutí") }, .smooth: { L("Smooth cut", "Plynulý střih") }, .zoomIn: { L("Zoom in", "Přiblížení") }, .zoomOut: { L("Zoom out", "Oddálení") },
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
    /// What a look, an effect or a slider is for: the selected clips and pictures, or the clip under the playhead.
    var aimed: Set<UUID> {
        let some = Set(p.clips.filter { picked.contains($0.id) && !$0.isGap }.map(\.id) + p.overlays.filter { picked.contains($0.id) && $0.isMedia }.map(\.id))
        if !some.isEmpty { return some }
        return Set([p.clip(at: stage.time)?.clip].compactMap { $0 }.filter { !$0.isGap }.map(\.id))
    }
    /// The clip that comes after the cut a transition would go on: of the selected clip, otherwise the nearest one.
    var nearCut: UUID? { nearCut(to: stage.time) }
    func nearCut(to t: Double) -> UUID? {
        let all = p.starts.enumerated().filter { k, c in k > 0 && !c.clip.isGap && !p.clips[k - 1].isGap }.map(\.element)
        if picked.count == 1, let c = all.first(where: { picked.contains($0.clip.id) }) { return c.clip.id }
        return all.min { abs($0.start - t) < abs($1.start - t) }?.clip.id
    }

    private func with(_ id: String?) -> (LookFilter?) -> LookFilter? {
        { was in id.map { i in var f = FilterLibrary.pick(i); if let k = was?.strength { f.strength = k }; return f } }
    }
    func tryLook(_ id: String?) {
        guard !stage.playing else { return }
        let ids = aimed, f = with(id)
        preview(still: true) { $0.eachLook(ids) { $0.filter = f($0.filter) } }
    }
    func look(_ id: String?, on: Set<UUID>? = nil) {
        let ids = on ?? aimed, f = with(id)
        change(id == nil ? L("Look off", "Look pryč") : "Look \(FilterLibrary.def(id!).map { loc($0.name) } ?? "")", still: true) { $0.eachLook(ids) { $0.filter = f($0.filter) } }
        if picked.isDisjoint(with: ids) { picked = ids }
    }
    func lookEverywhere(_ f: LookFilter) { change(L("Look on the whole video", "Look na celé video"), still: true) { q in q.eachLook(Set(q.clips.map(\.id))) { $0.filter = f } } }

    func addLUTs(_ urls: [URL]) {
        let n = LUTLibrary.add(urls)
        if n > 0 { UserDefaults.standard.set(0, forKey: "macEffects"); lutsAdded += 1 }
        Desk.shared.say(n == 0 ? L("This LUT can't be read. It has to be a .cube file.", "Tenhle LUT nejde přečíst. Musí to být soubor .cube.") : Tongue.count(n, ("LUT is", "LUTs are"), ("LUT je", "LUTy jsou", "LUTů je")) + L(" in My LUTs and looks.", " v Moje LUTy a looky."), bad: n == 0)
    }

    func transition(_ c: CutTransition?, at id: UUID? = nil) {
        guard let id = id ?? nearCut else { return Desk.shared.say(L("A transition needs two clips next to each other.", "Přechod potřebuje dva klipy vedle sebe."), bad: true) }
        change(c == nil ? L("Transition off", "Přechod pryč") : L("Transition \(c!.name)", "Přechod \(c!.name)")) { try $0.apply(.transition(clip: id, c)) }
        if let start = p.starts.first(where: { $0.clip.id == id })?.start, c != nil {
            picked = [id]
            // a look at it right away
            let a = max(0, start - (c!.duration / 2 + 0.6))
            Task { await stage.settled(); stage.play(from: a, to: start + c!.duration / 2 + 0.6) }
        }
    }
    func transitionEverywhere(_ c: CutTransition) {
        change(L("Transition on all cuts", "Přechod na všechny střihy")) { q in
            for k in q.clips.indices.dropFirst() where !q.clips[k].isGap && !q.clips[k - 1].isGap { q.clips[k].cut = c }
        }
    }

    /// On, or off when all of them have it.
    func effect(_ k: FXKind, on: Set<UUID>? = nil) {
        let ids = on ?? aimed
        guard !ids.isEmpty else { return }
        let has = p.looks(ids).allSatisfy { $0.fxs.contains { $0.kind == k } }, new = k.isCensorOfFaces(ClipFX.remembered(k))
        change(has ? L("Effect off", "Efekt pryč") : L("Effect \(loc(k.name))", "Efekt \(loc(k.name))"), still: true) { q in
            q.eachLook(ids) { x in if has { x.fxs.removeAll { $0.kind == k } } else if !x.fxs.contains(where: { $0.kind == k }) { x.fxs.append(new) } }
        }
        if !has {
            if picked.isDisjoint(with: ids) { picked = ids }
            if k == .censor || k == .censorBar { findFaces(ids, k) }
        }
    }

    /// Finds the faces (or the eyes) in the footage, so the squares sit on them.
    func findFaces(_ ids: Set<UUID>, _ k: FXKind) {
        let some = p.clips.filter { ids.contains($0.id) && !$0.isGap }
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
                } catch { Desk.shared.say(error.localizedDescription, bad: true) }
            }
            if faces.values.allSatisfy(\.faces.isEmpty) && eyes.values.allSatisfy(\.eyes.isEmpty) { Desk.shared.say(L("I found no face in it.", "Žádnou tvář jsem v tom nenašel."), bad: true) }
            let (f, e) = (faces, eyes)
            change(L("Follow the faces", "Sledovat tváře"), still: true) { q in
                for i in q.clips.indices {
                    guard let n = q.clips[i].fxs.firstIndex(where: { $0.kind == k }) else { continue }
                    var x = q.clips[i].fxs[n].censorSettings
                    if let t = f[q.clips[i].id] { x.faceTrack = t } else if let t = e[q.clips[i].id] { x.eyeTrack = t } else { continue }
                    q.clips[i].fxs[n].censor = x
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

/// What clips and pictures over the video have in common.
struct Looks {
    var id: UUID
    var filter: LookFilter?
    var fxs: [ClipFX]
    var effects: Effects
    var transform: ClipTransform
    var opacity: Double
    var volume: Double
    var speech: SpeechFX?
    var fill: Bool?
    var anim: AnimPair
    var autoZoom: AutoZoom?
}
extension Project {
    func looks(_ ids: Set<UUID>) -> [Looks] {
        clips.filter { ids.contains($0.id) && !$0.isGap }.map { c in
            let l = c.staticLook
            return Looks(id: c.id, filter: c.filter, fxs: c.fxs, effects: c.keyframes.first?.look.effects ?? l.effects, transform: c.keyframes.first?.look.transform ?? l.transform, opacity: c.opacity, volume: c.volume, speech: c.speech, fill: c.fill, anim: c.anim, autoZoom: c.autoZoom)
        } + overlays.filter { ids.contains($0.id) }.map {
            Looks(id: $0.id, filter: $0.filter, fxs: $0.fxs, effects: $0.effects, transform: $0.transform, opacity: $0.opacity, volume: $0.volume, speech: nil, fill: nil, anim: $0.anim, autoZoom: $0.autoZoom)
        }
    }
    /// Changes them. A clip that moves by keyframes keeps its movement, all its keys change by the same.
    mutating func eachLook(_ ids: Set<UUID>, _ body: (inout Looks) -> Void) {
        for i in clips.indices where ids.contains(clips[i].id) && !clips[i].isGap {
            guard let was = looks([clips[i].id]).first else { continue }
            var n = was
            body(&n)
            var c = clips[i]
            (c.filter, c.fxs, c.volume, c.speech, c.anim, c.autoZoom) = (n.filter, n.fxs, n.volume, n.speech, n.anim, n.autoZoom)
            if let f = n.fill { c.fill = f }
            if n.effects != was.effects { c.effects = n.effects; for k in c.keyframes.indices { c.keyframes[k].look.effects = n.effects } }
            if n.opacity != was.opacity { c.opacity = n.opacity; for k in c.keyframes.indices { c.keyframes[k].look.opacity = n.opacity } }
            if n.transform != was.transform {
                c.transform = c.transform.moved(from: was.transform, to: n.transform)
                for k in c.keyframes.indices { c.keyframes[k].look.transform = c.keyframes[k].look.transform.moved(from: was.transform, to: n.transform) }
            }
            clips[i] = c
        }
        for i in overlays.indices where ids.contains(overlays[i].id) {
            guard let was = looks([overlays[i].id]).first else { continue }
            var n = was
            body(&n)
            var o = overlays[i]
            (o.filter, o.fxs, o.volume, o.effects, o.anim, o.autoZoom) = (n.filter, n.fxs, n.volume, n.effects, n.anim, n.autoZoom)
            if n.opacity != was.opacity { o.opacity = n.opacity; for k in o.keys.indices { o.keys[k].opacity = n.opacity } }
            if n.transform != was.transform {
                o.transform = o.transform.moved(from: was.transform, to: n.transform)
                for k in o.keys.indices { o.keys[k].transform = o.keys[k].transform.moved(from: was.transform, to: n.transform) }
            }
            overlays[i] = o
        }
    }
}
extension ClipTransform {
    func moved(from a: ClipTransform, to b: ClipTransform) -> ClipTransform {
        var n = self
        (n.x, n.y, n.rotation) = (x + b.x - a.x, y + b.y - a.y, rotation + b.rotation - a.rotation)
        n.scale = scale * b.scale / max(0.001, a.scale)
        return n
    }
}
