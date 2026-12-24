import SwiftUI
import UniformTypeIdentifiers
@testable import Bombocut

// MARK: What the folders do

extension Session {
    /// Folders and names of the footage: saved at once, one step back. `body` runs again on what is saved, so the folders
    /// it makes take their ids from `id`, the same ones each time.
    @discardableResult
    func arrange(_ what: String, _ body: @escaping (inout Shelf, _ id: (Int) -> UUID) throws -> Void) -> Bool {
        let first = UUID().uuidString.dropLast(4)
        let id: (Int) -> UUID = { UUID(uuidString: first + String(format: "%04X", $0 & 0xFFFF)) ?? UUID() }
        return tidy { d in try d.arrange(what) { try body(&$0, id) } }
    }

    /// What the panel shows, with the folders. Closed ones say how much is in them, a search opens them all.
    var lines: [Shelf.Line] {
        let some = filter.isOn || !looked.isEmpty
        return doc.shelf.lines(asSeen(shown), closed: looked.isEmpty ? closed : [], some: some)
    }
    /// Among pictures the sounds come last: they have none, so they are lines there too.
    private func asSeen(_ some: [Shot]) -> [String] {
        if UserDefaults.standard.bool(forKey: ShotsPanel.asList) { return some.map(\.file) }
        return (some.filter { $0.kind != .sound } + some.filter { $0.kind == .sound }).map(\.file)
    }
    /// Footage in the order it has in the panel, folder after folder. `all`: in the closed ones too.
    func laid(_ all: Bool = false) -> [Shot] {
        let by = Dictionary(shots.map { ($0.file, $0) }) { a, _ in a }
        let l = all ? doc.shelf.lines(asSeen(sorted), closed: []) : lines
        return l.compactMap { if case .file(let f, _) = $0 { by[f] } else { nil } }
    }
    /// What a menu or a drag is about: the one under the mouse, or everything selected when it is a part of it.
    func meant(_ shot: Shot) -> [Shot] { shelfPick.contains(shot.file) && shelfPick.count > 1 ? laid(true).filter { shelfPick.contains($0.file) } : [shot] }

    /// A new folder, with what is selected in it. It waits for its name.
    func newFolder(with files: Set<String> = [], in id: UUID? = nil) {
        tab = .shots
        let places = Set(files.map { doc.shelf.place[$0] }), at = id ?? (places.count == 1 ? places.first! : nil), name = L("New folder", "Nová složka")
        if files.isEmpty { looked = ""; if filter.isOn { filter = ShotFilter() } }   // an empty one wouldn't be seen there
        var made: UUID?
        guard arrange(name, { shelf, new in
            made = shelf.make(name, in: at, id: new(0))
            shelf.put(files, in: made, hand: true)
        }), let made else { return }
        closed.subtract(doc.shelf.way(made).map(\.id))
        naming = made.uuidString
    }

    /// A folder or a file gets a name. No name: a file is called again what it came as, a folder stays.
    func rename(_ what: String, _ name: String) {
        naming = nil
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines), word = L("Rename", "Přejmenovat")
        if let id = UUID(uuidString: what), let f = doc.shelf.folder(id) {
            if f.name != n { arrange(word) { s, _ in s.rename(id, n) } }
            return
        }
        guard let shot = shots.first(where: { $0.file == what }), shot.name != n else { return }
        let came = shot.original ?? shot.name
        arrange(word) { s, _ in s.call(what, n == came ? nil : n, hand: true) }
    }

    func move(_ files: [String], to id: UUID?) {
        guard files.contains(where: { doc.shelf.place[$0] != id }) else { return }
        arrange(id == nil ? L("Out of the folder", "Ven ze složky") : L("Into a folder", "Do složky")) { s, _ in s.put(files, in: id, hand: true) }
        // (what can't be seen any more isn't selected either)
        if let id, !closed.isDisjoint(with: doc.shelf.way(id).map(\.id)) { shelfPick.subtract(files) }
    }
    func move(folder id: UUID, to: UUID?) { arrange(L("Move a folder", "Přesunout složku")) { s, _ in s.move(id, into: to) } }

    /// The folder goes, the footage stays: it is one level up.
    func remove(folder id: UUID) {
        guard let f = doc.shelf.folder(id) else { return }
        let n = doc.shelf.all(shots.map(\.file), in: id).count
        guard arrange(L("Delete a folder", "Smazat složku"), { s, _ in s.remove(id) }) else { return }
        closed.remove(id)
        if n > 0 { Desk.shared.say(L("The folder \(f.name) is gone, what was in it is one level up.", "Složka \(f.name) je pryč, co v ní bylo, je o úroveň výš.")) }
    }

    /// Opens or closes a folder. `deep`: with everything in it.
    func fold(_ id: UUID, deep: Bool = false) {
        let some = deep ? doc.shelf.below(id) : [id]
        if closed.contains(id) { closed.subtract(some) } else {
            closed.formUnion(some)
            shelfPick.subtract(doc.shelf.all(Array(shelfPick), in: id))
        }
    }

    /// Footage from the Finder keeps the folders it lay in. `into`: the folder it was dropped on.
    func lay(_ new: [Shot], into: UUID?) {
        guard into != nil || new.contains(where: { $0.way?.isEmpty == false }) else { return }
        arrange(L("Folders from the Finder", "Složky z Finderu")) { s, id in s.lay(new.map { ($0.file, $0.way ?? []) }, into: into, id: id) }
    }
}

/// What is just carried from the panel. (The text that travels with it is for the timeline.)
@MainActor
enum Held {
    enum What: Equatable { case files([String]), folder(UUID) }
    private(set) static var what: What?
    private(set) static var text = ""
    static func take(_ w: What, _ files: [String]) -> NSItemProvider {
        (what, text) = (w, ShelfDrag.text(files))
        return NSItemProvider(object: text as NSString)
    }
}

/// Where in the panel it would land.
enum Landing: Equatable {
    case top, folder(UUID)
    init(_ id: UUID?) { self = id.map { .folder($0) } ?? .top }
}

extension Session {
    /// Lets go of what is carried in the panel over a folder (nil: outside of all of them).
    func land(_ what: Held.What, in id: UUID?) {
        switch what {
        case .files(let f): move(f, to: id)
        case .folder(let f): if doc.shelf.fits(f, into: id) { move(folder: f, to: id) }
        }
    }
    /// Whether letting go here changes anything.
    func moves(_ what: Held.What, to id: UUID?) -> Bool {
        switch what {
        case .files(let f): f.contains { doc.shelf.place[$0] != id }
        case .folder(let f): doc.shelf.fits(f, into: id) && doc.shelf.folder(f)?.inside != id
        }
    }
}

/// Footage and folders dropped into a folder, from the panel or right from the Finder.
struct ShelfDrop: DropDelegate {
    let s: Session, folder: (CGPoint) -> UUID?
    static let types: [UTType] = [.fileURL, .plainText]
    init(s: Session, into: UUID?) { (self.s, folder) = (s, { _ in into }) }
    /// One for a whole list, that knows what lies where: one of its own on every row makes scrolling three times slower.
    init(s: Session, at folder: @escaping (CGPoint) -> UUID?) { (self.s, self.folder) = (s, folder) }

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [.fileURL]) || info.hasItemsConforming(to: [.plainText]) && Held.what != nil }
    func dropEntered(info: DropInfo) { aim(info) }
    private func aim(_ info: DropInfo) {
        let into = folder(info.location)
        guard info.hasItemsConforming(to: [.fileURL]) || Held.what.map({ s.moves($0, to: into) }) == true else { if s.landing != nil { s.landing = nil }; return }
        guard s.landing != Landing(into) else { return }
        s.landing = Landing(into)
        guard let into, s.closed.contains(into) else { return }
        // a closed folder opens after a moment, the way to one inside it
        Task {
            try? await Task.sleep(for: .seconds(0.9))
            if s.landing == .folder(into) { withAnimation(.easeOut(duration: 0.15)) { _ = s.closed.remove(into) } }
        }
    }
    func dropUpdated(info: DropInfo) -> DropProposal? {
        ShelfScroll.shared.carry()
        aim(info)
        let into = folder(info.location)
        if info.hasItemsConforming(to: [.fileURL]) { return DropProposal(operation: .copy) }
        if case .folder(let f)? = Held.what, f != into, !s.doc.shelf.fits(f, into: into) { return DropProposal(operation: .forbidden) }
        return DropProposal(operation: .move)
    }
    func dropExited(info: DropInfo) { s.landing = nil }
    func performDrop(info: DropInfo) -> Bool {
        s.landing = nil
        let into = folder(info.location)
        // (asked for files it can hand over a text too, so its kind is asked first)
        if info.hasItemsConforming(to: [.fileURL]) {
            let files = info.itemProviders(for: [.fileURL])
            Task { @MainActor in s.bring(await Dropped.urls(files), into: into) }
            return true
        }
        guard let what = Held.what, let p = info.itemProviders(for: [.plainText]).first else { return false }
        let mine = Held.text
        _ = p.loadObject(ofClass: NSString.self) { t, e in
            guard t as? String == mine else { return }   // a text from another app
            Task { @MainActor in s.land(what, in: into) }
        }
        return true
    }
}

/// The list goes on by itself while something is carried to its edge.
@MainActor
final class ShelfScroll {
    static let shared = ShelfScroll()
    weak var view: NSScrollView?
    private var last = Date.distantPast
    private var clock: Timer?

    func carry() {
        last = Date()
        guard clock == nil, speed != 0 else { return }
        clock = Timer.scheduledTimer(withTimeInterval: 1 / 60, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.step() } }
    }
    /// How fast, by how close to the edge the mouse is.
    private var speed: CGFloat {
        guard let v = view, let w = v.window else { return 0 }
        let p = v.convert(w.mouseLocationOutsideOfEventStream, from: nil), h = v.bounds.height, y = v.isFlipped ? p.y : h - p.y, edge = 34.0
        guard p.x > 0, p.x < v.bounds.width, y > -20, y < h + 20 else { return 0 }
        return y < edge ? -(edge - y) / 3 : y > h - edge ? (y - h + edge) / 3 : 0
    }
    private func step() {
        let by = speed
        guard by != 0, Date().timeIntervalSince(last) < 0.6, let v = view, let d = v.documentView else { clock?.invalidate(); clock = nil; return }
        let most = max(0, d.frame.height - v.contentView.bounds.height)
        v.contentView.scroll(to: CGPoint(x: 0, y: min(most, max(0, v.contentView.bounds.minY + by))))
        v.reflectScrolledClipView(v.contentView)
    }

    /// Finds the scroll view it lies in.
    struct Finder: NSViewRepresentable {
        final class V: NSView { override func viewDidMoveToWindow() { if window != nil { ShelfScroll.shared.view = enclosingScrollView } } }
        func makeNSView(context: Context) -> V { V() }
        func updateNSView(_ v: V, context: Context) {}
    }
}

// MARK: How they look

/// The footage with its folders, as a list or as pictures. Every row has a height of its own kind, so a long list is
/// smooth and the folder one is in can stay at the top.
struct ShelfView: View {
    let s: Session, list: Bool, used: Set<String>
    @State private var wide: CGFloat = 320
    /// The folder the rows at the top of the view belong to, once its own row is out of sight.
    @State private var top: UUID?

    enum Row: Identifiable {
        case folder(Shelf.Folder, depth: Int, count: Int, open: Bool)
        case shot(Shot, depth: Int)
        case cells([Shot], depth: Int, columns: Int)
        var id: String {
            switch self { case .folder(let f, _, _, _): f.id.uuidString; case .shot(let s, _): s.file; case .cells(let s, _, _): "row " + s[0].file }
        }
        var height: CGFloat { switch self { case .folder: 32; case .shot: 37; case .cells: 94 } }
        var depth: Int { switch self { case .folder(_, let d, _, _), .shot(_, let d), .cells(_, let d, _): d } }
    }
    static func indent(_ depth: Int) -> CGFloat { CGFloat(min(depth, 6)) * 13 }
    private static let side: CGFloat = 10, gap: CGFloat = 9

    private var rows: [Row] {
        let by = Dictionary(s.shots.map { ($0.file, $0) }) { a, _ in a }
        var out: [Row] = [], cells: [Shot] = [], at = 0
        func flush() {
            guard !cells.isEmpty else { return }
            let free = wide - 2 * Self.side - Self.indent(at), n = max(1, Int((free + Self.gap) / (98 + Self.gap)))
            for k in stride(from: 0, to: cells.count, by: n) { out.append(.cells(Array(cells[k..<min(cells.count, k + n)]), depth: at, columns: n)) }
            cells = []
        }
        for l in s.lines {
            switch l {
            case .folder(let f, let d, let n, let open): flush(); out.append(.folder(f, depth: d, count: n, open: open))
            case .file(let f, let d):
                guard let shot = by[f] else { continue }
                if list || shot.kind == .sound { flush(); out.append(.shot(shot, depth: d)); continue }
                if d != at { flush(); at = d }
                cells.append(shot)
            }
        }
        flush()
        return out
    }

    /// The folder of the row that is at this height, when its own row is above.
    private func folder(at y: CGFloat, _ rows: [Row]) -> UUID? {
        guard y > 4 else { return nil }
        var sum: CGFloat = 0, way: [UUID] = []
        for r in rows {
            way = Array(way.prefix(r.depth))
            if case .folder(let f, _, _, _) = r { way.append(f.id) }
            sum += r.height
            // (the row of a folder itself, just going away)
            if sum > y { if case .folder = r { return way.dropLast().last }; return way.last }
        }
        return nil
    }

    /// Where something let go at this height belongs: to the folder there, or to the one the footage there is in.
    private func under(_ y: CGFloat, _ rows: [Row]) -> UUID? {
        var sum: CGFloat = 0
        for r in rows {
            sum += r.height
            guard y < sum else { continue }
            switch r {
            case .folder(let f, _, _, _): return f.id
            case .shot(let x, _): return s.doc.shelf.place[x.file]
            case .cells(let some, _, _): return some.first.flatMap { s.doc.shelf.place[$0.file] }
            }
        }
        return nil
    }

    var body: some View {
        let rows = rows
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { r in
                        row(r).padding(.leading, Self.indent(r.depth)).frame(height: r.height).background(alignment: .leading) { Guides(depth: r.depth) }
                    }
                }.onDrop(of: ShelfDrop.types, delegate: ShelfDrop(s: s) { under($0.y, rows) })
                    .padding(.horizontal, Self.side).padding(.bottom, 24).background(ShelfScroll.Finder())
                    .frame(maxWidth: .infinity, alignment: .top)
            }
            .onScrollGeometryChange(for: UUID?.self) { g in folder(at: g.contentOffset.y, rows) } action: { _, id in top = id }
            .overlay(alignment: .top) { pinned(rows, reader) }
            .overlay { if s.landing == .top { RoundedRectangle(cornerRadius: 8).stroke(Ink.pick, lineWidth: 2).padding(3).allowsHitTesting(false) } }
            .onChange(of: s.naming) { _, n in if let n, list || UUID(uuidString: n) != nil { withAnimation { reader.scrollTo(n) } } }
            .onDrop(of: ShelfDrop.types, delegate: ShelfDrop(s: s, into: nil))
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { wide = $0 }
    }

    /// A long folder keeps its name in sight. A click goes back to its beginning.
    @ViewBuilder private func pinned(_ rows: [Row], _ reader: ScrollViewProxy) -> some View {
        if let top, let f = s.doc.shelf.folder(top) {
            let n = rows.lazy.compactMap { r in if case .folder(let g, _, let n, _) = r, g.id == top { n } else { nil } }.first ?? 0
            HStack(spacing: 6) {
                Image(systemName: "folder.fill").font(.system(size: 12)).foregroundStyle(s.landing == .folder(top) ? Ink.pick : Ink.soft)
                Text(s.doc.shelf.path(top)).font(.system(size: 12.5, weight: .semibold)).lineLimit(1).truncationMode(.head)
                Spacer(minLength: 4)
                Text("\(n)").font(.system(size: 11).monospacedDigit()).foregroundStyle(Ink.faint)
            }
            .padding(.horizontal, 7 + Self.side).frame(height: 30).background(Ink.panel).overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1) }
            .contentShape(Rectangle()).onTapGesture { withAnimation(.easeOut(duration: 0.2)) { reader.scrollTo(f.id.uuidString, anchor: .top) } }
            .onDrop(of: ShelfDrop.types, delegate: ShelfDrop(s: s, into: top))
            .help(L("To the start of the folder", "Na začátek složky")).accessibilityLabel(f.name).accessibilityAddTraits(.isButton)
        }
    }

    @ViewBuilder private func row(_ r: Row) -> some View {
        switch r {
        case .folder(let f, _, let n, let open): FolderRow(s: s, f: f, count: n, open: open)
        case .shot(let x, _): ShotRow(s: s, shot: x, used: used.contains(x.file)).padding(.bottom, 1)
        case .cells(let some, _, let n):
            HStack(alignment: .top, spacing: Self.gap) {
                ForEach(some) { x in ShotCell(s: s, shot: x, used: used.contains(x.file)).frame(maxWidth: n == 1 ? 190 : .infinity) }
                if n > some.count { ForEach(some.count..<n, id: \.self) { _ in Color.clear.frame(maxWidth: .infinity).frame(height: 1) } }
            }
            .padding(.horizontal, 2).padding(.top, 4).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).contentShape(Rectangle())
        }
    }
}

/// Thin lines down the side: what belongs to which folder.
private struct Guides: View {
    let depth: Int
    var body: some View {
        if depth > 0 {
            HStack(spacing: 0) {
                ForEach(0..<min(depth, 6), id: \.self) { _ in Rectangle().fill(Ink.line).frame(width: 1).frame(width: 13) }
            }
        }
    }
}

struct FolderRow: View {
    let s: Session, f: Shelf.Folder, count: Int, open: Bool
    @State private var over = false
    var body: some View {
        let aimed = s.landing == .folder(f.id), id = f.id.uuidString
        HStack(spacing: 6) {
            Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(Ink.faint).rotationEffect(.degrees(open ? 90 : 0)).frame(width: 11)
            Image(systemName: open ? "folder" : "folder.fill").font(.system(size: 12)).foregroundStyle(aimed ? Ink.pick : Ink.soft).frame(width: 16)
            if s.naming == id { NameField(name: f.name) { s.rename(id, $0) } stop: { s.naming = nil } } else {
                Text(f.name).font(.system(size: 12.5, weight: .semibold)).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 4)
            if over, s.naming != id {
                Menu { FolderMenu(s: s, f: f) } label: { Image(systemName: "ellipsis").font(.system(size: 11, weight: .bold)) }
                    .menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain).fixedSize().foregroundStyle(Ink.soft).accessibilityLabel(L("What to do with the folder", "Co se složkou"))
            }
            Text("\(count)").font(.system(size: 11).monospacedDigit()).foregroundStyle(Ink.faint)
        }
        .padding(.horizontal, 7).frame(maxWidth: .infinity).frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 6).fill(aimed ? Ink.pick.opacity(0.18) : over ? Ink.control : .clear))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(aimed ? Ink.pick : .clear, lineWidth: 1.5))
        .contentShape(Rectangle())
        .onTapGesture { if s.naming != id { withAnimation(.easeOut(duration: 0.15)) { s.fold(f.id, deep: NSEvent.modifierFlags.contains(.option)) } } }
        .onDrag { Held.take(.folder(f.id), s.doc.shelf.all(s.laid(true).map(\.file), in: f.id)) } preview: { Label(f.name, systemImage: "folder.fill").font(.system(size: 13, weight: .medium)).padding(8) }
        .contextMenu { FolderMenu(s: s, f: f) }
        .mouseOver { over = $0 }
        .help(L("Click opens or closes it, with Option everything in it too", "Kliknutím se otevře nebo zavře, s Alt i všechno uvnitř"))
        .accessibilityElement(children: .combine).accessibilityLabel(f.name).accessibilityValue("\(count)").accessibilityHint(open ? L("Open", "Otevřená") : L("Closed", "Zavřená")).accessibilityAddTraits(.isButton)
    }
}

/// A name that is just being written. Enter or a click elsewhere keeps it, Esc doesn't.
struct NameField: View {
    @State var name: String
    let keep: (String) -> Void, stop: () -> Void
    @FocusState private var typing: Bool
    @State private var done = false
    var body: some View {
        TextField("", text: $name).textFieldStyle(.plain).font(.system(size: 12.5, weight: .medium)).focused($typing)
            .padding(.horizontal, 5).frame(height: 22).background(RoundedRectangle(cornerRadius: 5).fill(Ink.back)).overlay(RoundedRectangle(cornerRadius: 5).stroke(Ink.pick))
            .onSubmit { end(true) }.onExitCommand { end(false) }
            .onChange(of: typing) { _, on in if !on { end(true) } }
            .onAppear { DispatchQueue.main.async { typing = true } }
            .accessibilityLabel(L("Name", "Název"))
    }
    private func end(_ ok: Bool) {
        guard !done else { return }
        done = true
        if ok { keep(name) } else { stop() }
    }
}

struct FolderMenu: View {
    let s: Session, f: Shelf.Folder
    var body: some View {
        let inside = s.doc.shelf.all(s.laid(true).map(\.file), in: f.id)
        Button(L("Rename", "Přejmenovat")) { s.naming = f.id.uuidString }
        Button(L("New folder in it", "Nová složka uvnitř")) { s.newFolder(in: f.id) }
        MoveMenu(s: s, now: f.inside, but: f.id) { s.move(folder: f.id, to: $0) }
        if !inside.isEmpty {
            Button(L("Sort what is in it…", "Roztřídit, co je uvnitř…")) { s.sort(in: f.id) }
            Divider()
            Button(L("Select everything in it (\(inside.count))", "Vybrat všechno uvnitř (\(inside.count))")) { s.closed.subtract(s.doc.shelf.below(f.id)); s.picked = []; s.shelfPick = Set(inside) }
            Button(L("Put all of it at the end of the video", "Dát všechno na konec videa")) { s.put(s.laid(true).filter { inside.contains($0.file) }, at: s.stage.time, how: .end) }
        }
        Divider()
        Button(L("Delete the folder, the footage stays", "Smazat složku, záběry zůstanou")) { s.remove(folder: f.id) }
    }
}

/// Every folder as a place to go. `but`: not into this one and what is in it.
struct MoveMenu: View {
    let s: Session, now: UUID?
    var but: UUID?
    var files: Set<String>?
    let go: (UUID?) -> Void
    private var all: [(id: UUID, name: String)] {
        var out: [(UUID, String)] = []
        func add(_ id: UUID?, _ depth: Int) {
            for f in s.doc.shelf.inside(id) where f.id != but && depth < 40 { out.append((f.id, String(repeating: "    ", count: depth) + f.name)); add(f.id, depth + 1) }
        }
        add(nil, 0)
        return out
    }
    var body: some View {
        Menu(L("Move to a folder", "Přesunout do složky")) {
            if let files { Button(L("New folder…", "Nová složka…")) { s.newFolder(with: files) }; Divider() }
            ForEach(all, id: \.id) { f in Button { go(f.id) } label: { if f.id == now { Label(f.name, systemImage: "checkmark") } else { Text(f.name) } }.disabled(f.id == now) }
            if now != nil { Divider(); Button(L("Out of all folders", "Ven ze všech složek")) { go(nil) } }
        }.disabled(files == nil && now == nil && all.isEmpty)
    }
}

/// Looking for footage by name, making a folder, and sorting it all.
struct ShelfTools: View {
    let s: Session
    @FocusState private var writing: Bool
    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Ink.faint)
                TextField("", text: Binding { s.looked } set: { s.looked = $0 }, prompt: Text(L("Search", "Hledat")).foregroundStyle(Ink.soft)).textFieldStyle(.plain).font(.system(size: 12.5)).focused($writing)
                    .onExitCommand { s.looked = ""; App.delegate.window?.makeFirstResponder(nil) }.accessibilityLabel(L("Search the footage", "Hledat v záběrech"))
                if !s.looked.isEmpty { Button { s.looked = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(Ink.faint) }.buttonStyle(.plain).accessibilityLabel(L("Clear", "Smazat hledání")) }
            }.padding(.horizontal, 8).frame(height: 28).background(RoundedRectangle(cornerRadius: 7).fill(Ink.back)).overlay(RoundedRectangle(cornerRadius: 7).stroke(Ink.line))
                .contentShape(Rectangle()).onTapGesture { writing = true }
            Button { s.sort(s.shelfPick) } label: { Text(L("Sort", "Roztřídit")) }.buttonStyle(Plain())
                .help(s.shelfPick.count > 1 ? L("Sorts the selected into folders by what they are. First it shows what goes where.", "Vybrané roztřídí do složek podle toho, co to je. Nejdřív ukáže, co kam půjde.")
                    : L("Sorts video, photos, music, effects and voices into folders and names sounds that are called by numbers. First it shows what goes where.", "Roztřídí video, fotky, hudbu, efekty a hlas do složek a pojmenuje zvuky, které se jmenují jen čísly. Nejdřív ukáže, co kam půjde."))
            Button { s.newFolder(with: s.shelfPick) } label: { Image(systemName: "folder.badge.plus") }.buttonStyle(Plain(bare: true))
                .help(Act.newFolder.hint(s.shelfPick.isEmpty ? L("New folder", "Nová složka") : L("New folder with what is selected", "Nová složka z vybraných"))).accessibilityLabel(Act.newFolder.title)
        }.padding(.horizontal, 12).padding(.bottom, 8)
    }
}
