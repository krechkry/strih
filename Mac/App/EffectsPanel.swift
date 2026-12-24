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
    /// The category that is open in each of the three, and what is liked (kept as the iPhone keeps it).
    @AppStorage("macShelfFilters") private var filterShelf = LibraryShelf.all
    @AppStorage("macShelfEffects") private var effectShelf = LibraryShelf.all
    @AppStorage("macShelfCuts") private var cutShelf = LibraryShelf.all
    @AppStorage(Likes.filters) private var likedFilters = ""
    @AppStorage(Likes.effects) private var likedEffects = ""
    @AppStorage(Likes.cuts) private var likedCuts = ""
    @AppStorage(FilterFolders.mapKey) private var folders = ""
    @AppStorage(FilterFolders.namesKey) private var folderNames = ""
    @ObservedObject private var saved = FXFavoriteStacks.shared
    /// A category or a saved set of effects that is just getting its name.
    @State private var naming: Naming?
    @State private var typed = ""
    private enum Naming: Identifiable { case folder(String?, filter: String?), set(UUID); var id: String { switch self { case .folder(let a, let b): "f\(a ?? "")\(b ?? "")"; case .set(let i): i.uuidString } } }

    private var clip: Clip? { let all = s.p.footage; return (all.first { s.picked.contains($0.clip.id) } ?? s.p.clip(seenAt: s.stage.time) ?? all.first)?.clip }

    var body: some View {
        VStack(spacing: 0) {
            Choice(pick: $part, all: [(0, Tool.filters.name), (2, Tool.effects.name), (1, L("Transitions", "Přechody"))], wide: true).padding(.horizontal, 12).padding(.bottom, 8)
            if !s.p.footage.isEmpty { ShelfChips(all: chips, pick: part == 1 ? $cutShelf : part == 2 ? $effectShelf : $filterShelf) }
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
        .onChange(of: s.lutsAdded) { luts = LUTLibrary.files(); mine = MyFilterStore.load() }
        .alert(name, isPresented: Binding { naming != nil } set: { if !$0 { naming = nil } }) {
            TextField(loc("Category name"), text: $typed)
            Button(loc("Save")) { keepName() }
            Button(loc("Cancel"), role: .cancel) { naming = nil }
        }
        .task(id: "\(part)\((part == 1 ? s.joint?.id : nil)?.uuidString ?? clip?.id.uuidString ?? "")") { await load() }
    }

    // MARK: Categories

    private static let heart = ShelfChip(id: LibraryShelf.favorites, name: loc("Favorites"), icon: "heart.fill"), every = ShelfChip(id: LibraryShelf.all, name: loc("All"))
    private var chips: [ShelfChip] {
        let start = [Self.heart, Self.every]
        switch part {
        case 1: return start + TransitionItem.categories.map { ShelfChip(id: $0.id, name: loc($0.title)) }
        case 2: return start + FXKind.categories.map { ShelfChip(id: $0.id, name: loc($0.title)) }
        default: return start + [ShelfChip(id: FilterFolders.mine, name: loc("Mine")), ShelfChip(id: FilterFolders.log, name: "LOG")] + own.map { ShelfChip(id: FilterFolders.key($0), name: $0) }
        }
    }
    private var own: [String] { FilterFolders.decodeNames(folderNames) }
    private var name: String { if case .folder(nil, _) = naming { loc("New category") } else { loc("Rename") } }
    private func ask(_ n: Naming, _ was: String = "") { typed = was; naming = n }
    private func keepName() {
        switch naming {
        case .set(let id): saved.rename(id, to: typed)
        case .folder(let was, let filter):
            guard let n = FilterFolders.cleanName(typed, existing: own.filter { $0 != was }) else { break }
            var names = own, map = FilterFolders.decodeMap(folders)
            if let was, let k = names.firstIndex(of: was) {
                names[k] = n
                for (id, f) in map where f == FilterFolders.key(was) { map[id] = FilterFolders.key(n) }
                if filterShelf == FilterFolders.key(was) { filterShelf = FilterFolders.key(n) }
            } else { names.append(n) }
            if let filter { map[filter] = FilterFolders.key(n) }
            (folderNames, folders) = (FilterFolders.encode(names), FilterFolders.encode(map))
        case nil: break
        }
        naming = nil
    }
    private func dropFolder(_ n: String) {
        let key = FilterFolders.key(n)
        folders = FilterFolders.encode(FilterFolders.decodeMap(folders).filter { $0.value != key })
        folderNames = FilterFolders.encode(own.filter { $0 != n })
        if filterShelf == key { filterShelf = LibraryShelf.all }
    }
    private func nothing(_ t: String) -> some View { Text(t).font(.body13).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true).padding(.top, 6) }

    private var hint: String {
        switch part {
        case 3: s.part.map { L("Click to put it in the picture for the whole marked part, \($0.long.length).", "Kliknutí ho dá do obrazu na celý označený úsek, \($0.long.length).") } ?? L("Click to put it in the picture, at the playhead.", "Kliknutí ho dá do obrazu, na playhead.")
        case 1: cutsHint
        default: looksHint
        }
    }
    private var looksHint: String {
        let n = s.aimed.count
        if part == 2, !s.lettered.isEmpty { return L("Applies to what is selected.", "Použije se na to, co je vybrané.") }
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
        let shelf = filterShelf, liked = Likes(key: Likes.filters).all, map = FilterFolders.decodeMap(folders), logs = Set(FilterLibrary.log.map(\.id))
        // (every filter with its name, in the order of the whole gallery)
        let all: [(id: String, name: String)] = mine.map { ($0.id, $0.name) } + luts.map { (FilterLibrary.lutID($0), LUTLibrary.title($0)) } + (FilterLibrary.builtIn + FilterLibrary.log).map { ($0.id, loc($0.name)) }
        return VStack(alignment: .leading, spacing: 16) {
            if shelf == LibraryShelf.all || !chips.contains(where: { $0.id == shelf }) {
                grid(nil) { look(nil, L("No filter", "Bez filtru")) }
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(L("My LUTs and filters", "Moje LUTy a filtry")).font(.system(size: 12, weight: .medium)).foregroundStyle(Ink.faint)
                        Spacer()
                        addLUT
                    }
                    if !luts.isEmpty || !mine.isEmpty { some(all.filter { $0.id.hasPrefix("my:") || $0.id.hasPrefix("lut:") }, liked, map) }
                }
                grid("Bombocut") { ForEach(FilterLibrary.builtIn) { tile($0.id, loc($0.name), liked, map) } }
                grid(L("For footage shot in LOG", "Pro záběry natočené v LOGu")) { ForEach(FilterLibrary.log) { tile($0.id, loc($0.name), liked, map) } }
            } else {
                let here = all.filter { shelf == LibraryShelf.favorites ? liked.contains($0.id) : FilterFolders.folder(of: $0.id, map: map, logIDs: logs) == shelf }
                if let n = FilterFolders.name(shelf) {
                    HStack(spacing: 6) {
                        Button(loc("Rename")) { ask(.folder(n, filter: nil), n) }.buttonStyle(Plain())
                        Button(L("Remove the category", "Zrušit kategorii")) { dropFolder(n) }.buttonStyle(Plain())
                    }
                } else if shelf == FilterFolders.mine { HStack { addLUT; Spacer(minLength: 0) } }
                if here.isEmpty { nothing(shelf == LibraryShelf.favorites ? L("Nothing yet. The heart on a filter puts it here.", "Zatím nic. Srdíčko na filtru ho sem dá.") : L("Nothing yet. A right click on a filter puts it here.", "Zatím nic. Pravým tlačítkem na filtru ho sem přesuneš.")) } else { some(here, liked, map) }
            }
        }
    }
    private var addLUT: some View { Button { chooseLUT() } label: { Label(L("LUT…", "Nahrát LUT…"), systemImage: "plus") }.buttonStyle(Plain()).help(L("A .cube file", "Soubor .cube")) }
    private func some(_ list: [(id: String, name: String)], _ liked: Set<String>, _ map: [String: String]) -> some View { grid(nil) { ForEach(list, id: \.id) { tile($0.id, $0.name, liked, map) } } }
    private func tile(_ id: String, _ name: String, _ liked: Set<String>, _ map: [String: String]) -> some View {
        let logs = Set(FilterLibrary.log.map(\.id)), now = FilterFolders.folder(of: id, map: map, logIDs: logs)
        func put(_ key: String?) { folders = FilterFolders.encode(FilterFolders.moving(id, to: key, map: map, logIDs: logs)) }
        return look(id, name).modifier(Liked(on: liked.contains(id), name: name) { Likes.flip(id, Likes.filters) }).contextMenu {
            Button(liked.contains(id) ? L("Take out of Favorites", "Vyndat z Oblíbených") : L("Add to Favorites", "Přidat do Oblíbených")) { Likes.flip(id, Likes.filters) }
            Menu(L("Move to", "Přesunout do")) {
                Button(loc("Mine")) { put(FilterFolders.mine) }.disabled(now == FilterFolders.mine)
                Button("LOG") { put(FilterFolders.log) }.disabled(now == FilterFolders.log)
                ForEach(own, id: \.self) { n in Button(n) { put(FilterFolders.key(n)) }.disabled(now == FilterFolders.key(n)) }
                Divider()
                Button(loc("New category") + "…") { ask(.folder(nil, filter: id)) }
                if now != nil { Button(L("Out of every category", "Mimo kategorie")) { put(nil) } }
            }
            if id.hasPrefix("lut:") { Divider(); Button(L("Delete the LUT", "Smazat LUT")) { LUTLibrary.remove(String(id.dropFirst(4))); luts = LUTLibrary.files() } }
            // (what already uses it has a copy of its look)
            if id.hasPrefix("my:") { Divider(); Button(loc("Delete filter")) { MyFilterStore.remove(id); mine = MyFilterStore.load() } }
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
        let liked = Likes(key: Likes.cuts).all, all = CutTransition.groups
        return VStack(alignment: .leading, spacing: 16) {
            if cutShelf == LibraryShelf.all { ForEach(all, id: \.0) { title, list in grid(title) { ForEach(list, id: \.key) { liking($0, liked) } } } } else {
                let here = all.flatMap(\.1).filter { cutShelf == LibraryShelf.favorites ? liked.contains($0.likeID) : $0.shelves.contains(cutShelf) }
                if here.isEmpty { nothing(L("Nothing yet. The heart on a transition puts it here.", "Zatím nic. Srdíčko na přechodu ho sem dá.")) } else { grid(nil) { ForEach(here, id: \.key) { liking($0, liked) } } }
            }
        }
    }
    private func liking(_ c: CutTransition, _ liked: Set<String>) -> some View { cut(c).modifier(Liked(on: liked.contains(c.likeID), name: c.name) { Likes.flip(c.likeID, Likes.cuts) }) }
    private func cut(_ c: CutTransition) -> some View {
        let b = bases, some = s.cutsInPart, on = some.map { !$0.isEmpty && $0.allSatisfy { $0.cut?.key == c.key } } ?? (s.joint?.cut?.key == c.key)
        return LookTile(name: c.name, key: "\(c.key)\(b.map { ObjectIdentifier($0).hashValue })", picked: on, moves: c.duration + 0.7, still: c.duration * 0.42) { t in
            b.count < 2 ? b.first : t > c.duration ? b[1] : LookShot.cut(b[0], b[1], c, t / c.duration)
        }
        .onTapGesture { s.transition(on ? nil : c.remembered) }
        .onDrag { NSItemProvider(object: PanelDrag.text(.cut, c.key) as NSString) }
    }

    // MARK: Effects

    private var effects: some View {
        let liked = Likes(key: Likes.effects).all
        return VStack(alignment: .leading, spacing: 16) {
            if effectShelf == LibraryShelf.all { ForEach(FXKind.groups.map { ($0.0, $0.1.filter(s.fits)) }.filter { !$0.1.isEmpty }, id: \.0) { title, list in grid(title) { ForEach(list) { liking($0, liked) } } } } else {
                let love = effectShelf == LibraryShelf.favorites, here = FXKind.library.filter(s.fits).filter { love ? liked.contains($0.favoriteID) : $0.categories.contains(effectShelf) }
                if love, !saved.all.isEmpty { grid(L("Sets", "Sady")) { ForEach(saved.all) { set($0) } } }
                if love, here.isEmpty, saved.all.isEmpty { nothing(L("Nothing yet. The heart on an effect puts it here. More effects on one clip can be saved as a set, on the right in Order.", "Zatím nic. Srdíčko na efektu ho sem dá. Víc efektů na jednom klipu jde uložit jako sadu, vpravo v části Pořadí.")) }
                if !here.isEmpty { grid(love && !saved.all.isEmpty ? Tool.effects.name : nil) { ForEach(here) { liking($0, liked) } } }
            }
        }
    }
    private func liking(_ k: FXKind, _ liked: Set<String>) -> some View { effect(k).modifier(Liked(on: liked.contains(k.favoriteID), name: loc(k.name)) { Likes.flip(k.favoriteID, Likes.effects) }) }
    private func set(_ x: SavedFXStack) -> some View {
        let base = bases.first, on = x.matches(s.wornFX)
        return LookTile(name: x.name, key: "\(x.id)\(base.map { ObjectIdentifier($0).hashValue } ?? 0)", picked: on, moves: 4, still: 0.6) { t in base.map { LookShot.effects($0, x.effects, at: t) } }
            .onTapGesture { s.effects(x) }.help(x.name)
            .contextMenu {
                Button(loc("Rename") + "…") { ask(.set(x.id), x.name) }
                Button(L("Delete the set", "Smazat sadu")) { saved.delete(x.id) }
            }
    }
    private func effect(_ k: FXKind) -> some View {
        let base = bases.first, on = s.wornFX.contains { $0.kind == k }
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
