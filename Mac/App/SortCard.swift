import SwiftUI
@testable import Bombocut

/// The footage told apart by the app itself, on this Mac and without anybody else: first it shows what would go where and
/// how it would be called, then it does all of it as one step.
@MainActor @Observable
final class Sorter {
    struct Row: Identifiable, Equatable {
        let shot: Shot
        var drawer: Sorting.Drawer?, name: String?, why: Sorting.Both
        /// Only a name is offered: it lies where the person has put it.
        var own = false
        /// Left out by the person, its old name kept, another folder chosen.
        var on = true, named = true, chosen = false
        /// It can't be read.
        var bad = false
        var id: String { shot.file }
    }
    enum Group: Hashable, Identifiable {
        case drawer(Sorting.Drawer), names, rest
        var id: Self { self }
        static let all: [Group] = Sorting.Drawer.allCases.map(Group.drawer) + [.names, .rest]
    }

    let s: Session
    /// Sorts what is inside of this folder, into folders in it.
    let root: UUID?
    private(set) var rows: [Row] = []
    /// Sounds listened to and all of them.
    private(set) var heard = 0
    private(set) var sounds = 0
    /// Folders on the top that the person has filled, or that came from the Finder: what is in them isn't touched, only
    /// when they say so here.
    struct Filled: Identifiable { let id: UUID, name: String, count: Int }
    private(set) var filled: [Filled] = []
    private(set) var taken: Set<UUID> = []
    func take(_ id: UUID) { taken.formSymmetricDifference([id]); build() }
    /// Already where they belong.
    private(set) var settled = 0
    var open: Set<Group> = []
    @ObservationIgnored private var ears: [String: Ear?] = [:]
    @ObservationIgnored private var files: [String]
    @ObservationIgnored private var work: Task<Void, Never>?
    /// Only what was selected is sorted.
    let chose: Bool
    /// How much it was asked to sort.
    var all: Int { files.count }
    var listens: Bool { heard < sounds }

    init(_ s: Session, files some: Set<String> = [], root: UUID? = nil) {
        (self.s, self.root, chose) = (s, root, root == nil && some.count > 1)
        let all = s.laid(true).map(\.file)
        if let root { files = s.doc.shelf.all(all, in: root) } else if some.count > 1 { files = all.filter(some.contains) } else { files = all }
        build()
        listen()
    }

    private func listen() {
        // (paths are read here, the listening itself happens beside)
        let some = files.compactMap { f in s.shots.first { $0.file == f && $0.kind == .sound } }.map { ($0.file, Paths.mediaURL($0.file)) }
        sounds = some.count
        guard !some.isEmpty else { return }
        work = Task { [weak self] in
            await withTaskGroup(of: (String, Ear?).self) { g in
                var left = some[...]
                func next() { if let (f, u) = left.popFirst() { g.addTask(priority: .userInitiated) { (f, try? await Ear.of(u)) } } }
                for _ in 0..<4 { next() }
                for await (f, e) in g {
                    guard let self, !Task.isCancelled else { g.cancelAll(); return }
                    self.ears[f] = .some(e)
                    self.heard += 1
                    if self.heard % 12 == 0 || self.heard == self.sounds { self.build() }
                    next()
                }
            }
        }
    }

    /// Looks at everything again: another sound was heard, or somebody's words were written down meanwhile.
    func build() {
        let shelf = s.doc.shelf, by = Dictionary(s.shots.map { ($0.file, $0) }) { a, _ in a }, was = Dictionary(rows.map { ($0.id, $0) }) { a, _ in a }
        var ours = Set(root != nil || chose ? files : shelf.sortable(files))
        if root == nil, !chose {
            filled = shelf.inside(nil).filter { $0.sort == nil }.compactMap { f in
                let n = shelf.all(files, in: f.id).filter { !ours.contains($0) || taken.contains(f.id) }.count
                return n > 0 ? Filled(id: f.id, name: f.name, count: n) : nil
            }
            for f in taken { ours.formUnion(shelf.all(files, in: f)) }
        }
        let spoken = Dictionary(Preparing.files(files.compactMap { by[$0] }).map { ($0.media, $0) }) { a, _ in a }
        var names = Sorting.Names(s.shots.map(\.name)), out: [Row] = []
        settled = 0
        for f in files {
            guard let shot = by[f] else { continue }
            if shot.kind == .sound, ears[f] == nil { continue }
            let own = !ours.contains(f)
            // (only "Voice 3" is worth another try: its words may be written down by now)
            let called = shelf.called.contains(f) || shelf.names[f].map { !Sorting.isPlain($0) } ?? false
            if own, shot.kind != .sound || called { continue }
            var item = Sorting.Item(file: f, name: shot.original ?? shot.name, way: shot.way ?? [], kind: FootageFile.Kind(rawValue: shot.kind.rawValue) ?? .video, length: shot.length)
            if shot.kind == .sound {
                if let e = ears[f] ?? nil { item.ear = e } else {
                    let r = Grants.shared.bad[f] ?? Reading.of(f), why = (r == .fine ? .broken : r).why
                    item.trouble = Sorting.Both(why, why)
                }
            }
            if shot.kind != .photo, let x = spoken[f], let k = Footage.known(x), Footage.isHeard(x) || k.unheard == true { item.said = Sorting.Said(k) }
            let g = Sorting.guess(item)
            var r = Row(shot: shot, drawer: own ? nil : g.drawer, name: called ? nil : g.name?.said(Tongue.czech), why: g.why, own: own)
            r.bad = item.trouble != nil
            if g.nameless, !called, !own { r.drawer = .unnamed }
            if let n = r.name, n == shot.name || shelf.names[f] != nil && Sorting.isPlain(n) { r.name = nil }
            if let o = was[f], o.own == own {
                (r.on, r.named) = (o.on, o.named)
                if o.chosen { (r.drawer, r.chosen) = (o.drawer, true) }
            } else { r.on = !own || ours.isEmpty }
            if own, r.name == nil { continue }
            // (it lies there already and is called well)
            if let d = r.drawer, let at = shelf.place[f], at == shelf.drawer(d, in: root), r.name == nil { settled += 1; continue }
            r.name = r.name.map { names.free($0) }
            out.append(r)
        }
        // (what can't be read goes first among the rest: something can be done about it)
        rows = out.filter(\.bad) + out.filter { !$0.bad }
        if was.isEmpty, files.count <= 24 { open = Set(Group.all) }
    }

    func rows(_ g: Group) -> [Row] {
        rows.filter { r in
            switch g {
            case .names: r.own
            case .rest: !r.own && r.drawer == nil
            case .drawer(let d): r.drawer == d
            }
        }
    }
    /// What the button would do.
    var count: Int { rows.filter { $0.on && ($0.drawer != nil || $0.name != nil && $0.named) }.count }
    var moves: Int { rows.filter { $0.on && $0.drawer != nil }.count }
    var renames: Int { rows.filter { $0.on && $0.name != nil }.count }

    func set(_ files: [String], _ go: (inout Row) -> Void) { let f = Set(files); for k in rows.indices where f.contains(rows[k].id) { go(&rows[k]) } }

    func close() {
        work?.cancel()
        Listen.shared.stop()
        s.sorter = nil
    }

    func go() {
        let some = rows.filter(\.on).map { Shelf.Sorted(file: $0.id, to: $0.drawer, name: $0.named ? $0.name : nil) }.filter { $0.to != nil || $0.name != nil }
        let czech = Tongue.czech, root = root, taken = taken, was = Set(s.doc.shelf.folders.map(\.id)), moved = some.filter { $0.to != nil }.count, called = some.filter { $0.name != nil }.count
        let nameless = some.filter { $0.to == .unnamed }.count, rest = rows(.rest).count
        close()
        guard !some.isEmpty, s.arrange(L("Sort the footage", "Roztřídit záběry"), { shelf, id in
            shelf.sort(some, in: root, czech: czech, id: id)
            // (a folder that gave everything away would stay there empty)
            for f in shelf.folders.map(\.id) where taken.contains(f) { shelf.clear(f) }
        }) else { return }
        // closed they say at once what came where
        s.closed.formUnion(s.doc.shelf.folders.map(\.id).filter { !was.contains($0) })
        if let root { s.closed.subtract(s.doc.shelf.way(root).map(\.id)) }
        s.unpickShelf()
        var t: [String] = []
        if moved > 0 { t.append(L("Sorted: \(moved)", "Roztříděno: \(moved)")) }
        if called > 0 { t.append(L("new names: \(called)", "nových jmen: \(called)")) }
        if nameless > 0 { t.append(L("without a name: \(nameless)", "bez jména: \(nameless)")) }
        if rest > 0 { t.append(L("not recognized: \(rest)", "nepoznaných: \(rest)")) }
        Desk.shared.say(t.joined(separator: ", ") + ". " + L("\(Act.undo.keyName) takes it back.", "\(Act.undo.keyName) to vrátí."))
    }
}

extension Session {
    func sort(_ files: Set<String> = [], in root: UUID? = nil) {
        guard !shots.isEmpty, !isCovered else { return }
        naming = nil
        sorter = Sorter(self, files: files, root: root)
    }
    /// A card lies over the window: keys belong to it.
    var isCovered: Bool { export != nil || sorter != nil || gif != nil }
}

struct SortCard: View {
    let s: Session, x: Sorter
    private var rename: Binding<Bool> { Binding { x.rows.contains { $0.on && $0.name != nil && $0.named } } set: { v in x.set(x.rows.map(\.id)) { $0.named = v } } }

    var body: some View {
        let groups = Sorter.Group.all.map { ($0, x.rows($0)) }.filter { !$0.1.isEmpty }
        Card(width: 700, close: x.close) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.system(size: 20, weight: .bold)).lineLimit(1)
                Text(L("Files on the disk stay where they are and keep their names. All of it is one step back.", "Soubory na disku zůstanou, kde jsou, a jméno si nechají. Všechno se vrátí jedním krokem zpět."))
                    .font(.body13).foregroundStyle(Ink.soft).padding(.top, 5).padding(.bottom, 14)
                if !x.filled.isEmpty { filled }
                if x.listens {
                    HStack(spacing: 10) {
                        Text(L("Listening to sounds, \(x.heard) of \(x.sounds)", "Poslouchám zvuky, \(x.heard) z \(x.sounds)")).font(.small.monospacedDigit()).foregroundStyle(Ink.soft)
                        Bar(part: Double(x.heard) / Double(max(1, x.sounds)))
                    }.padding(.bottom, 12)
                }
                if groups.isEmpty, !x.listens { nothing } else { list(groups) }
                foot
            }.padding(24)
        }
        // (what is said in the footage may be written down only now)
        .onChange(of: Ready.shared.done) { x.build() }
        .onDisappear { Listen.shared.stop() }
    }

    private var title: String {
        if let f = s.doc.shelf.folder(x.root) { return L("Sort what is in \(f.name)", "Roztřídit, co je v \(f.name)") }
        return x.chose ? L("Sort the selected (\(x.all))", "Roztřídit vybrané (\(x.all))") : L("Sort all the footage", "Roztřídit všechny záběry")
    }

    /// Folders of the person: only what they tick here is sorted too.
    private var filled: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(L("Also from your folders:", "Vzít i z tvých složek:")).font(.body13).foregroundStyle(Ink.text).fixedSize()
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(x.filled) { f in
                            let on = x.taken.contains(f.id)
                            Button { x.take(f.id) } label: {
                                HStack(spacing: 2) {
                                    SortBox(on: on)
                                    Text(f.name).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Ink.text).lineLimit(1).frame(maxWidth: 170, alignment: .leading).fixedSize()
                                    Text("\(f.count)").font(.system(size: 11.5).monospacedDigit()).foregroundStyle(Ink.soft).padding(.leading, 4)
                                }.padding(.leading, 3).padding(.trailing, 10).frame(height: 28).background(RoundedRectangle(cornerRadius: 7).fill(on ? Ink.raised : Ink.control)).contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityLabel(f.name).accessibilityValue("\(f.count)").accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                }
            }
            if !x.taken.isEmpty { Text(L("What is known in them moves to the folders below. A folder that ends up empty goes.", "Co v nich poznám, přejde do složek níž. Složka, která zůstane prázdná, zmizí.")).font(.small).foregroundStyle(Ink.soft) }
        }.padding(.bottom, 12)
    }

    private var nothing: some View {
        VStack(spacing: 8) {
            Image(systemName: "checkmark.circle").font(.system(size: 26)).foregroundStyle(Ink.pick)
            Text(L("Everything has its place.", "Všechno už má svoje místo.")).font(.system(size: 14, weight: .semibold))
            Text(L("What you have put into folders yourself stays there. To sort some of it again, select it first.", "Co máš ve složkách z vlastní ruky, tam zůstane. Když chceš něco z toho roztřídit znovu, nejdřív to vyber.")).font(.body13).foregroundStyle(Ink.soft).multilineTextAlignment(.center)
        }.frame(maxWidth: 420).frame(maxWidth: .infinity).padding(.vertical, 36)
    }

    private func list(_ groups: [(Sorter.Group, [Sorter.Row])]) -> some View {
        let high = groups.reduce(0.0) { $0 + 38 + (x.open.contains($1.0) ? Double($1.1.count) * SortRow.high : 0) }
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
                ForEach(groups, id: \.0) { g, rows in
                    Section { if x.open.contains(g) { ForEach(rows) { SortRow(x: x, r: $0) } } } header: { SortHead(x: x, g: g, rows: rows) }
                }
            }
        }.frame(height: min(430, max(38, high)))
            .background(RoundedRectangle(cornerRadius: 10).fill(Ink.back)).overlay(RoundedRectangle(cornerRadius: 10).stroke(Ink.line)).clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private var foot: some View {
        HStack(spacing: 8) {
            if x.renames > 0 { Tick(title: L("Give sounds names a person understands (\(x.renames))", "Dát zvukům srozumitelná jména (\(x.renames))"), on: rename) }
            else if x.settled > 0 { Text(L("\(x.settled) are where they belong already.", "\(x.settled) už je na svém místě.")).font(.small).foregroundStyle(Ink.soft) }
            Spacer()
            Button(L("Cancel", "Zrušit")) { x.close() }.buttonStyle(Plain(big: true))
            Button(x.count == 0 ? L("Sort", "Roztřídit") : x.moves > 0 ? L("Sort \(x.count)", "Roztřídit \(x.count)") : L("Rename \(x.count)", "Přejmenovat \(x.count)")) { x.go() }.buttonStyle(Main(big: true)).keyboardShortcut(.defaultAction).disabled(x.count == 0 || x.listens)
        }.padding(.top, 18)
    }
}

extension Sorter.Group {
    var name: String {
        switch self {
        case .drawer(let d): (d.inside.map { $0.name.said(Tongue.czech) + " / " } ?? "") + d.name.said(Tongue.czech)
        case .names: L("In your folders: only a new name", "Ve tvých složkách: jen nové jméno")
        case .rest: L("Not recognized, stay where they are", "Nepoznané, zůstanou, kde jsou")
        }
    }
    var icon: String { switch self { case .drawer: "folder.fill"; case .names: "character.cursor.ibeam"; case .rest: "questionmark.folder" } }
}

/// A box to tick: all, a part, nothing.
private struct SortBox: View {
    let on: Bool?
    var body: some View {
        RoundedRectangle(cornerRadius: 4).fill(on == false ? .clear : Ink.lime).overlay(RoundedRectangle(cornerRadius: 4).stroke(on == false ? Ink.faint : .clear, lineWidth: 1.5))
            .overlay { if on != false { Image(systemName: on == nil ? "minus" : "checkmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(Ink.onLime) } }
            .frame(width: 16, height: 16).padding(5).contentShape(Rectangle())
    }
}

private struct SortHead: View {
    let x: Sorter, g: Sorter.Group, rows: [Sorter.Row]
    @State private var over = false
    var body: some View {
        let open = x.open.contains(g), on = rows.filter(\.on).count, all: Bool? = on == rows.count ? true : on == 0 ? false : nil, new = rows.filter { $0.on && $0.named && $0.name != nil }.count
        HStack(spacing: 4) {
            if g == .rest { Color.clear.frame(width: 26, height: 26) } else {
                Button { x.set(rows.map(\.id)) { $0.on = all != true } } label: { SortBox(on: all) }.buttonStyle(.plain).accessibilityLabel(L("Take in: ", "Zahrnout: ") + g.name).accessibilityAddTraits(all == true ? .isSelected : [])
            }
            Button { if open { x.open.remove(g) } else { x.open.insert(g) } } label: {
                HStack(spacing: 7) {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(Ink.soft).rotationEffect(.degrees(open ? 90 : 0)).frame(width: 12)
                    Image(systemName: g.icon).font(.system(size: 13)).foregroundStyle(Ink.soft).frame(width: 18)
                    Text(g.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.text).lineLimit(1)
                    if new > 0, g != .names { Text(L("\(new) with a new name", "\(new) s novým jménem")).font(.small).foregroundStyle(Ink.soft).lineLimit(1) }
                    Spacer(minLength: 8)
                    Text(on == rows.count || g == .rest ? "\(rows.count)" : L("\(on) of \(rows.count)", "\(on) z \(rows.count)")).font(.system(size: 12, weight: .medium).monospacedDigit()).foregroundStyle(Ink.soft)
                }.frame(maxHeight: .infinity).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(g.name).accessibilityValue("\(rows.count)").accessibilityHint(open ? L("Open", "Otevřená") : L("Closed", "Zavřená"))
        }.padding(.leading, 8).padding(.trailing, 14).frame(height: 38).background(over ? Ink.control : Ink.panel)
            .overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1) }.mouseOver { over = $0 }
    }
}

private struct SortRow: View {
    static let high = 44.0
    let x: Sorter, r: Sorter.Row
    @State private var over = false
    var body: some View {
        let new = r.named ? r.name : nil, was = r.shot.name
        HStack(spacing: 8) {
            if r.drawer == nil && !r.own { Color.clear.frame(width: 26, height: 26) } else {
                Button { x.set([r.id]) { $0.on.toggle() } } label: { SortBox(on: r.on) }.buttonStyle(.plain).accessibilityLabel(L("Take in: ", "Zahrnout: ") + (new ?? was)).accessibilityAddTraits(r.on ? .isSelected : [])
            }
            ShotPicture(shot: r.shot, at: r.shot.from ?? min(1, r.shot.length / 2)).frame(width: 46, height: 28)
                .overlay { if r.shot.kind == .sound, Grants.shared.bad[r.id] == nil { PlaySound(file: r.id, over: true) } }.clipShape(RoundedRectangle(cornerRadius: 4))
            VStack(alignment: .leading, spacing: 2) {
                Text(new ?? was).font(.system(size: 12.5, weight: new == nil ? .regular : .semibold)).foregroundStyle(Ink.text).lineLimit(1).truncationMode(.middle)
                if let name = r.name {
                    HStack(spacing: 5) {
                        Text(r.named ? L("was: \(was)", "bylo: \(was)") : L("offered: \(name)", "návrh: \(name)")).font(.system(size: 11)).foregroundStyle(Ink.soft).lineLimit(1).truncationMode(.middle)
                        Button { x.set([r.id]) { $0.named.toggle() } } label: { Image(systemName: r.named ? "arrow.uturn.backward" : "arrow.uturn.forward").font(.system(size: 10, weight: .semibold)).foregroundStyle(over ? Ink.text : Ink.faint).padding(3).contentShape(Rectangle()) }
                            .buttonStyle(.plain).help(r.named ? L("Keep the old name", "Nechat původní jméno") : L("Use the new name", "Použít nové jméno")).accessibilityLabel(r.named ? L("Keep the old name", "Nechat původní jméno") : L("Use the new name", "Použít nové jméno"))
                    }
                }
            }.layoutPriority(1)
            Spacer(minLength: 6)
            if r.bad { Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10)).foregroundStyle(Ink.warn) }
            Text(r.chosen ? L("chosen by you", "vybráno tebou") : r.why.said(Tongue.czech)).font(.system(size: 11)).foregroundStyle(Ink.soft).lineLimit(1).help(r.why.said(Tongue.czech))
            if r.shot.kind != .photo { Text(r.shot.long).font(.system(size: 11).monospacedDigit()).foregroundStyle(Ink.soft).fixedSize().frame(minWidth: 40, alignment: .trailing) }
            if !r.own { place }
        }.padding(.leading, 26).padding(.trailing, 10).frame(height: Self.high).opacity(r.on ? 1 : 0.55).background(over ? Ink.panel : .clear).contentShape(Rectangle()).mouseOver { over = $0 }
    }

    /// Where it goes, when the person knows better.
    private var place: some View {
        Menu {
            ForEach(Sorting.Drawer.allCases, id: \.self) { d in
                Button { x.set([r.id]) { ($0.drawer, $0.chosen, $0.on) = (d, true, true) } } label: { if d == r.drawer { Label(Sorter.Group.drawer(d).name, systemImage: "checkmark") } else { Text(Sorter.Group.drawer(d).name) } }
            }
            if r.drawer != nil { Divider(); Button(L("Leave it where it is", "Nechat, kde je")) { x.set([r.id]) { ($0.drawer, $0.chosen) = (nil, true) } } }
        } label: { Image(systemName: "folder").font(.system(size: 12)).foregroundStyle(over ? Ink.text : Ink.faint) }
            .menuStyle(.button).menuIndicator(.hidden).buttonStyle(Plain(bare: true)).fixedSize().help(L("Another folder", "Jiná složka")).accessibilityLabel(L("Another folder", "Jiná složka"))
    }
}
