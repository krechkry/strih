import AVFoundation
import CoreImage
import SwiftUI
import UniformTypeIdentifiers
@testable import Bombocut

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
            Choice(pick: $part, all: [(0, Tool.filters.name), (2, Tool.effects.name), (1, L("Transitions", "Přechody"))], wide: true).padding(.horizontal, 12).padding(.bottom, 8)
            if s.p.footage.isEmpty {
                Spacer()
                Text(L("Put a shot into the video first.", "Nejdřív dej do videa nějaký záběr.")).font(.body13).foregroundStyle(Ink.soft)
                Spacer()
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(hint).font(.small).foregroundStyle(onPart ? Ink.pick : Ink.soft)
                        switch part { case 1: cuts; case 2: effects; default: colors }
                    }.padding(.horizontal, 12).padding(.bottom, 14)
                }.id(part)   // (each starts from its top)
                bottom
            }
        }
        .onAppear { if part > 2 { part = 0 } }   // (GIFs were here once)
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
