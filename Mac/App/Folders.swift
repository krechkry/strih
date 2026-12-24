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

    /// What the panel shows, with the folders. Closed ones say how much is in them, a search or a filter opens them all.
    var lines: [Shelf.Line] { doc.shelf.lines(asSeen(shown), closed: shut, some: isNarrow) }
    /// Among pictures the sounds come last: they have none, so they are lines there too. Folders of sounds that sorting
    /// has made go by name, as long as nobody asked for another order.
    private func asSeen(_ some: [Shot]) -> [String] {
        var l = some
        if !UserDefaults.standard.bool(forKey: ShotsPanel.asList) { l = l.filter { $0.kind != .sound } + l.filter { $0.kind == .sound } }
        guard order == .added, !orderBack else { return l.map(\.file) }
        let named = Set(doc.shelf.folders.filter { $0.sort.flatMap(Sorting.Drawer.init)?.byName == true }.map(\.id)), place = doc.shelf.place
        guard !named.isEmpty else { return l.map(\.file) }
        let inNamed = { (x: Shot) in place[x.file].map(named.contains) ?? false }
        return (l.filter { !inNamed($0) } + ShotOrder.name.sorted(l.filter(inNamed), back: false)).map(\.file)
    }
    /// Footage in the order it has in the panel, folder after folder. `all`: in the closed ones too.
    func laid(_ all: Bool = false) -> [Shot] {
        let by = Dictionary(shots.map { ($0.file, $0) }) { a, _ in a }
        let l = all ? doc.shelf.lines(asSeen(sorted), closed: []) : lines
        return l.compactMap { if case .file(let f, _) = $0 { by[f] } else { nil } }
    }
    /// What a menu or a drag is about: the one under the mouse, or everything selected when it is a part of it.
    func meant(_ shot: Shot) -> [Shot] {
        guard shelfPick.contains(shot.file), shelfPick.count > 1 else { return [shot] }
        return (area(shot.file) == .mine ? ownShown : laid(true)).filter { shelfPick.contains($0.file) }
    }

    /// Select all in the panel: everything that can be seen there, or everything in the selected folders.
    func pickShelf() {
        if let f = shelfPick.first, area(f) != .project { if area(f) == .mine { shelfPick = Set(ownShown.map(\.file)) }; return }
        guard !folderPick.isEmpty else { shelfPick = Set(laid().map(\.file)); return }
        let all = isNarrow ? shown.map(\.file) : shots.map(\.file), files = Set(folderPick.flatMap { doc.shelf.all(all, in: $0) })
        guard !files.isEmpty else { return }
        shut.subtract(folderPick.reduce(into: Set<UUID>()) { $0.formUnion(doc.shelf.below($1)) })
        shelfPick = files
    }

    /// A new folder, with what is selected in it. It waits for its name and is selected then, not what is in it.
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
        justMade = (made, doc.rev, at, files)
        folderPick = [made]
        naming = made.uuidString
    }

    /// A folder or a file gets a name. No name: a file is called again what it came as, a folder stays.
    func rename(_ what: String, _ name: String) {
        naming = nil
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines), word = L("Rename", "Přejmenovat")
        if let id = UUID(uuidString: what), let f = doc.shelf.folder(id) {
            guard f.name != n, !n.isEmpty else { return }
            if let m = justMade, m.id == id, m.rev == doc.rev {
                // made and named is one step back, not two. (Unless somebody did something in between.)
                justMade = nil
                let made = doc.undoWhat ?? word
                tidy { d in
                    guard d.rev == m.rev else { d.arrange(word) { $0.rename(id, n) }; return }
                    _ = try d.undo()
                    d.arrange(made) { s in s.make(n, in: m.at, id: id); s.put(m.files, in: id, hand: true) }
                }
            } else { arrange(word) { s, _ in s.rename(id, n) } }
            return
        }
        if area(what) == .mine { if !n.isEmpty { AtHand.shared.change(what, L("Rename", "Přejmenovat")) { $0.name = n } }; return }
        guard let shot = shots.first(where: { $0.file == what }), shot.name != n else { return }
        let came = shot.original ?? shot.name
        arrange(word) { s, _ in s.call(what, n == came ? nil : n, hand: true) }
    }

    func move(_ files: [String], to id: UUID?) {
        guard files.contains(where: { doc.shelf.place[$0] != id }) else { return }
        arrange(id == nil ? L("Out of the folder", "Ven ze složky") : L("Into a folder", "Do složky")) { s, _ in s.put(files, in: id, hand: true) }
        // (what can't be seen any more isn't selected either)
        if let id, !shut.isDisjoint(with: doc.shelf.way(id).map(\.id)) { shelfPick.subtract(files) }
    }
    func move(folders some: [UUID], to: UUID?) {
        arrange(some.count > 1 ? L("Move folders", "Přesunout složky") : L("Move a folder", "Přesunout složku")) { s, _ in for f in some { s.move(f, into: to) } }
    }
    /// What a menu or a drag of a folder is about: that one, or all the selected when it is one of them. A folder inside
    /// another one goes with it.
    func meant(_ f: Shelf.Folder) -> [UUID] {
        guard folderPick.contains(f.id), folderPick.count > 1 else { return [f.id] }
        return doc.shelf.folders.map(\.id).filter { i in folderPick.contains(i) && !doc.shelf.way(i).dropLast().contains { folderPick.contains($0.id) } }
    }

    /// The folders go, the footage stays: it is one level up.
    func remove(folders some: Set<UUID>) {
        let gone = doc.shelf.folders.filter { some.contains($0.id) }, files = shots.map(\.file), one = gone.count == 1
        guard !gone.isEmpty else { return }
        let full = gone.contains { !doc.shelf.all(files, in: $0.id).isEmpty }
        guard arrange(one ? L("Delete a folder", "Smazat složku") : L("Delete folders", "Smazat složky"), { s, _ in for f in gone { s.remove(f.id) } }) else { return }
        closed.subtract(some)
        folderPick = []
        guard full else { return }
        let back = L("\(Act.undo.keyName) takes it back.", "\(Act.undo.keyName) to vrátí.")
        Desk.shared.say((one ? L("The folder \(gone[0].name) is gone, what was in it is one level up. ", "Složka \(gone[0].name) je pryč, co v ní bylo, je o úroveň výš. ")
            : L("The folders are gone, what was in them is one level up. ", "Složky jsou pryč, co v nich bylo, je o úroveň výš. ")) + back)
    }

    /// Opens or closes a folder. `deep`: with everything in it.
    func fold(_ id: UUID, deep: Bool = false) {
        let some = deep ? doc.shelf.below(id) : [id]
        if shut.contains(id) { shut.subtract(some) } else {
            shut.formUnion(some)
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
    /// `always`: a GIF or a thing of the person, those only go to the timeline.
    enum What: Equatable { case files([String]), folders([UUID]), always }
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
        if AtHand.Folder.of(id) != nil {
            let all = laid(true)
            switch what {
            case .files(let f): toMine(all.filter { f.contains($0.file) })
            case .folders(let f): let inside = f.reduce(into: Set<String>()) { $0.formUnion(doc.shelf.all(all.map(\.file), in: $1)) }; toMine(all.filter { inside.contains($0.file) })
            case .always: break
            }
            return
        }
        switch what {
        case .always: break
        case .files(let f): move(f, to: id)
        case .folders(let f): move(folders: f.filter { doc.shelf.fits($0, into: id) }, to: id)
        }
    }
    /// Whether letting go here changes anything.
    func moves(_ what: Held.What, to id: UUID?) -> Bool {
        switch what {
        case .always: false
        case _ where AtHand.Folder.of(id) != nil: true
        case .files(let f): f.contains { doc.shelf.place[$0] != id }
        case .folders(let f): f.contains { doc.shelf.fits($0, into: id) && doc.shelf.folder($0)?.inside != id }
        }
    }
}

/// Footage and folders dropped into a folder, from the panel or right from the Finder.
struct ShelfDrop: DropDelegate {
    let s: Session, folder: (CGPoint) -> UUID?
    /// The list doesn't go on by itself while something is over it.
    var still = false
    static let types: [UTType] = [.fileURL, .plainText]
    /// When something was let go here last: what the system still asks right after it isn't a new drag.
    @MainActor private static var landed = Date.distantPast
    init(s: Session, into: UUID?, still: Bool = false) { (self.s, folder, self.still) = (s, { _ in into }, still) }
    /// One for a whole list, that knows what lies where: one of its own on every row makes scrolling three times slower.
    init(s: Session, at folder: @escaping (CGPoint) -> UUID?) { (self.s, self.folder) = (s, folder) }

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [.fileURL]) || info.hasItemsConforming(to: [.plainText]) && Held.what != nil }
    func dropEntered(info: DropInfo) { aim(info) }
    private func aim(_ info: DropInfo) {
        guard Date().timeIntervalSince(Self.landed) > 0.4 else { return }
        let into = folder(info.location)
        guard info.hasItemsConforming(to: [.fileURL]) || Held.what.map({ s.moves($0, to: into) }) == true else { if s.landing != nil { s.landing = nil }; return }
        guard s.landing != Landing(into) else { return }
        s.landing = Landing(into)
        guard let into, s.shut.contains(into) else { return }
        // a closed folder opens after a moment, the way to one inside it
        Task {
            try? await Task.sleep(for: .seconds(0.9))
            if s.landing == .folder(into) { withAnimation(.easeOut(duration: 0.15)) { _ = s.shut.remove(into) } }
        }
    }
    func dropUpdated(info: DropInfo) -> DropProposal? {
        if !still { ShelfScroll.shared.carry() }
        aim(info)
        let into = folder(info.location)
        if info.hasItemsConforming(to: [.fileURL]) { return DropProposal(operation: .copy) }
        if Held.what == .always { return DropProposal(operation: .forbidden) }
        if AtHand.Folder.of(into) != nil { return DropProposal(operation: .copy) }
        if case .folders(let f)? = Held.what, !f.contains(where: { $0 == into || s.doc.shelf.fits($0, into: into) }) { return DropProposal(operation: .forbidden) }
        return DropProposal(operation: .move)
    }
    func dropExited(info: DropInfo) { s.landing = nil }
    func performDrop(info: DropInfo) -> Bool {
        s.landing = nil
        Self.landed = Date()
        let into = folder(info.location)
        // (asked for files it can hand over a text too, so its kind is asked first)
        if info.hasItemsConforming(to: [.fileURL]) {
            let files = info.itemProviders(for: [.fileURL])
            Task { @MainActor in s.bring(await Dropped.urls(files), into: into) }
            return true
        }
        guard let what = Held.what, what != .always, let p = info.itemProviders(for: [.plainText]).first else { return false }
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

    /// To this height in the list. (Not through SwiftUI: it would hold the list there against `carry`.)
    func go(_ y: CGFloat, slowly: Bool = false) {
        guard let v = view else { return }
        let to = CGPoint(x: 0, y: y)
        guard slowly else { v.contentView.scroll(to: to); return v.reflectScrolledClipView(v.contentView) }
        NSAnimationContext.runAnimationGroup { c in
            c.duration = 0.22
            c.timingFunction = CAMediaTimingFunction(name: .easeOut)
            v.contentView.animator().setBoundsOrigin(to)
        } completionHandler: { MainActor.assumeIsolated { v.reflectScrolledClipView(v.contentView) } }
    }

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
    /// Folders of every project that are lower than what is seen.
    @State private var below: [AtHand.Folder] = []
    @State private var past = false
    @State private var seen = Seen()
    /// Where in the list one is. Only `step` draws anything again, when the rows made around the view run out.
    @Observable final class Seen {
        @ObservationIgnored var y = 0.0
        @ObservationIgnored var high = 0.0
        static let long = 80.0
        var step = 0
        var steps = 6
        func at(_ y: Double, _ high: Double) {
            (self.y, self.high) = (y, high)
            let n = Int(max(0, y) / Self.long), m = Int((high / Self.long).rounded(.up)) + 1
            if n != step { step = n }
            if m != steps { steps = m }
        }
    }
    /// The rows that are seen and some around them. (A lazy stack only guesses how long the rows are it hasn't made yet, and
    /// after a jump down the list one was somewhere else than it said.)
    struct Near<Content: View>: View {
        let rows: [Row], seen: Seen
        @ViewBuilder let content: (Row) -> Content
        var body: some View {
            let from = Double(seen.step - 2) * Seen.long, to = Double(seen.step + seen.steps + 2) * Seen.long
            var y = 0.0, above = 0.0, some: [Row] = []
            for r in rows {
                if y + r.height <= from { above += r.height } else if y < to { some.append(r) }
                y += r.height
            }
            return VStack(alignment: .leading, spacing: 0) {
                Color.clear.frame(height: above)
                ForEach(some) { content($0) }
            }.frame(height: y, alignment: .top)
        }
    }

    enum Row: Identifiable {
        case folder(Shelf.Folder, depth: Int, count: Int, open: Bool)
        case shot(Shot, depth: Int)
        case cells([Shot], depth: Int, columns: Int)
        // what is the same in every project (see `AtHand`)
        case always
        case own(AtHand.Folder, count: Int, open: Bool)
        case title(String)
        case gifs([GifItem], columns: Int)
        /// The kinds of GIFs, a row of buttons.
        case kinds
        /// The way to a GIF of one's own.
        case make
        /// A sentence where there is nothing yet.
        case none, noneOwn
        var id: String {
            switch self {
            case .folder(let f, _, _, _): f.id.uuidString
            case .shot(let s, _): s.file
            case .cells(let s, _, _): "row " + s[0].file
            case .always: "always"
            case .own(let f, _, _): f.id.uuidString
            case .title(let t): "title " + t
            case .gifs(let g, _): "row " + g[0].file
            case .kinds: "kinds"
            case .make: "make"
            case .none: "none"
            case .noneOwn: "none own"
            }
        }
        var height: CGFloat { switch self { case .folder, .own: 32; case .shot: 37; case .cells, .gifs: 94; case .always: 44; case .title: 24; case .kinds, .make: 36; case .none: 150; case .noneOwn: 62 } }
        var depth: Int {
            switch self {
            case .folder(_, let d, _, _), .shot(_, let d), .cells(_, let d, _): d
            case .title, .kinds, .make, .gifs, .noneOwn: 1
            case .always, .own, .none: 0
            }
        }
        /// The folder this row is, if it is one.
        var folder: UUID? { switch self { case .folder(let f, _, _, _): f.id; case .own(let f, _, _): f.id; default: nil } }
    }
    static func indent(_ depth: Int) -> CGFloat { CGFloat(min(depth, 6)) * 13 }
    private static let side: CGFloat = 10, gap: CGFloat = 9
    /// Room under the last row, so the strip doesn't cover it.
    private static let foot: CGFloat = 46

    private var rows: [Row] {
        let by = Dictionary(s.shots.map { ($0.file, $0) }) { a, _ in a }
        var out: [Row] = [], cells: [Shot] = [], at = 0
        func columns(_ depth: Int) -> Int { max(1, Int((wide - 2 * Self.side - Self.indent(depth) + Self.gap) / (98 + Self.gap))) }
        func flush() {
            guard !cells.isEmpty else { return }
            let n = columns(at)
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
        if s.shots.isEmpty { out.append(.none) }
        let ours = AtHand.Folder.allCases.compactMap { f in s.count(f).map { (f, $0) } }
        guard !ours.isEmpty else { return out }
        out.append(.always)
        for (f, count) in ours {
            let open = s.isOpen(f), n = columns(1)
            out.append(.own(f, count: count, open: open))
            guard open else { continue }
            if f == .gifs {
                if s.looked.isEmpty { out.append(.kinds) }
                let love = s.looked.isEmpty && GifShelf.now == LibraryShelf.favorites
                if love, s.gifsShown.isEmpty { out.append(.title(L("Nothing yet. The heart on a GIF puts it here.", "Zatím nic. Srdíčko na GIFu ho sem dá."))) }
                for (title, some) in s.gifsShown {
                    if !love { out.append(.title(title)) }
                    for k in stride(from: 0, to: some.count, by: n) { out.append(.gifs(Array(some[k..<min(some.count, k + n)]), columns: n)) }
                }
            } else if count == 0 { out += [.noneOwn, .make] } else {
                if s.looked.isEmpty { out.append(.make) }
                let own = s.ownShown, seen = list ? [] : own.filter { $0.kind != .sound }
                for k in stride(from: 0, to: seen.count, by: n) { out.append(.cells(Array(seen[k..<min(seen.count, k + n)]), depth: 1, columns: n)) }
                for x in own where list || x.kind == .sound { out.append(.shot(x, depth: 1)) }
            }
        }
        return out
    }

    /// What of the footage is looked for.
    private struct Narrow: Equatable {
        let kind: Shot.Kind?, unused: Bool, looked: String
        @MainActor init(_ s: Session) { (kind, unused, looked) = (s.filter.kind, s.filter.unused, s.looked) }
        var all: Bool { kind == nil && !unused && looked.isEmpty }
    }
    /// The row a file is on.
    private func place(_ file: String) -> String {
        rows.first { r in
            switch r { case .shot(let x, _): x.file == file; case .cells(let some, _, _): some.contains { $0.file == file }; default: false }
        }?.id ?? file
    }

    /// The folder of the row that is at this height, when its own row is above.
    private func folder(at y: CGFloat, _ rows: [Row]) -> UUID? {
        guard y > 4 else { return nil }
        var sum: CGFloat = 0, way: [UUID] = []
        for r in rows {
            way = Array(way.prefix(r.depth))
            if let f = r.folder { way.append(f) }
            sum += r.height
            // (the row of a folder itself, just going away)
            if sum > y { return r.folder == nil ? way.last : way.dropLast().last }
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
            case .shot(let x, _): return belongs(x.file)
            case .cells(let some, _, _): return some.first.flatMap { belongs($0.file) }
            case .none: return nil
            // (a GIF of one's own dropped among the app's ones belongs to one's own things)
            case .always, .own, .title, .kinds, .make, .gifs, .noneOwn: return AtHand.Folder.mine.id
            }
        }
        return nil
    }

    private func belongs(_ file: String) -> UUID? { s.area(file) == .mine ? AtHand.Folder.mine.id : s.doc.shelf.place[file] }

    /// Where the part begins that is in every project.
    private func start(_ rows: [Row]) -> CGFloat {
        guard !s.shown.isEmpty else { return .infinity }
        var y: CGFloat = 0
        for r in rows { if case .always = r { return y }; y += r.height }
        return .infinity
    }

    /// What of the list is seen.
    private struct Now: Equatable {
        var top: UUID?, below: [AtHand.Folder] = []
        /// The project's own footage is all above what is seen. The list is too low for the strip.
        var past = false, low = false
    }

    var body: some View {
        let rows = rows
        // where the folders end that are in every project
        var y: CGFloat = 0
        let ends = rows.compactMap { r in y += r.height; return AtHand.Folder.of(r.folder).map { ($0, y) } }
        let start = self.start(rows)
        ScrollView {
            Near(rows: rows, seen: seen) { r in
                row(r).padding(.leading, Self.indent(r.depth)).frame(height: r.height).background(alignment: .leading) { Guides(depth: r.depth) }
            }
            .contentShape(Rectangle()).onDrop(of: ShelfDrop.types, delegate: ShelfDrop(s: s) { under($0.y, rows) })
            .padding(.horizontal, Self.side).padding(.bottom, Self.foot).background(ShelfScroll.Finder())
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .onScrollGeometryChange(for: Now.self) { g in
            let y = g.contentOffset.y, high = g.containerSize.height
            seen.at(y, high)
            var now = Now(top: folder(at: y > 4 ? y + 16 : 0, rows))
            now.below = ends.filter { $0.1 > y + high }.map(\.0)
            now.past = start > 0 && y > start - 20
            now.low = high < 170
            return now
        } action: { _, now in
            (top, below, past) = (now.top, now.below, now.past)
            if s.isLow != now.low { s.isLow = now.low }
        }
        // what was found is seen from its first piece
        .onChange(of: Narrow(s)) { was, now in
            ShelfScroll.shared.go(0)
            guard now.all, !was.all, let f = s.shelfPick.first, s.shelfPick.count == 1 else { return }
            // (a thing that was found and picked stays in sight)
            if s.area(f) != .project { AtHand.shared.open.insert(s.area(f) == .gifs ? .gifs : .mine) }
            DispatchQueue.main.async { go(place(f), .center, slowly: false) }
        }
        .onChange(of: s.reveal, initial: true) { _, f in
            guard let f else { return }
            s.reveal = nil
            // (after the list is as long as it will be)
            Task {
                try? await Task.sleep(for: .milliseconds(30))
                // (a low list shows the first pictures at once, the name of the folder is over them)
                let all = rows, k = all.firstIndex { $0.folder == f.id } ?? 0
                let first = all[k...].first { r in switch r { case .gifs, .cells, .shot: true; default: false } }
                if s.isLow, s.isOpen(f), let first { go(first.id, .top, over: 30) } else { go(f.id.uuidString, s.isOpen(f) ? .top : .bottom) }
            }
        }
        .overlay(alignment: .top) { pinned(rows) }
        .overlay(alignment: .bottom) { if !s.isLow, !below.isEmpty || past { AtHandStrip(s: s, some: below, past: past) } }
        .overlay { if s.landing == .top { RoundedRectangle(cornerRadius: 8).stroke(Ink.pick, lineWidth: 2).padding(3).allowsHitTesting(false) } }
        .onChange(of: s.naming) { _, n in if let n, list || UUID(uuidString: n) != nil { go(n, nil) } }
        .onDrop(of: ShelfDrop.types, delegate: ShelfDrop(s: s, into: nil))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { wide = $0 }
    }

    /// Scrolls to a row. Without a place only when it isn't seen.
    private func go(_ id: String, _ at: UnitPoint?, over: CGFloat = 0, slowly: Bool = true) {
        var y = 0.0
        let all = rows
        for r in all {
            defer { y += r.height }
            guard r.id == id else { continue }
            if at == nil, y >= seen.y + 30, y + r.height <= seen.y + seen.high { return }
            let to = y - over - (seen.high - r.height) * (at ?? .center).y, most = all.reduce(Self.foot) { $0 + $1.height } - seen.high
            return ShelfScroll.shared.go(max(0, min(most, to)), slowly: slowly)
        }
    }

    /// A long folder keeps its name in sight. A click goes back to its beginning.
    @ViewBuilder private func pinned(_ rows: [Row]) -> some View {
        let own = AtHand.Folder.of(top)
        if let top, let name = own?.name ?? s.doc.shelf.folder(top)?.name {
            let n = rows.lazy.compactMap { r in switch r { case .folder(let g, _, let n, _) where g.id == top: n; case .own(let g, let n, _) where g.id == top: n; default: nil } }.first ?? 0
            HStack(spacing: 6) {
                Image(systemName: own?.icon ?? "folder.fill").font(.system(size: 12)).foregroundStyle(s.landing == .folder(top) ? Ink.pick : Ink.soft)
                Text(own?.name ?? s.doc.shelf.path(top)).font(.system(size: 12.5, weight: .semibold)).lineLimit(1).truncationMode(.head)
                Spacer(minLength: 4)
                Text("\(n)").font(.system(size: 11).monospacedDigit()).foregroundStyle(Ink.faint)
            }
            .padding(.horizontal, 7 + Self.side).frame(height: 30).background(Ink.panel).overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1) }
            .contentShape(Rectangle()).onTapGesture { go(top.uuidString, .top) }
            .onDrop(of: ShelfDrop.types, delegate: ShelfDrop(s: s, into: own == nil ? top : AtHand.Folder.mine.id))
            .help(L("To the start of the folder", "Na začátek složky")).accessibilityLabel(name).accessibilityAddTraits(.isButton)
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
        case .always:
            Text(L("In every project", "Ve všech projektech")).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Ink.soft).padding(.leading, 7)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading).padding(.bottom, 6)
                .overlay(alignment: .top) { Rectangle().fill(Ink.line).frame(height: 1).padding(.horizontal, -Self.side).offset(y: 10) }.accessibilityAddTraits(.isHeader)
        case .own(let f, let n, let open): AtHandRow(s: s, f: f, count: n, open: open)
        case .make:
            Button { s.makeGif() } label: { Label(L("Make a GIF…", "Vytvořit GIF…"), systemImage: "wand.and.stars") }.buttonStyle(Plain()).help(L("Of a part of a video or of pictures, also with a person cut out", "Z kousku videa nebo z obrázků, třeba i s vystřiženou postavou"))
                .padding(.leading, 4).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        case .kinds: GifKinds().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        case .title(let t): Text(t).font(.system(size: 11.5)).foregroundStyle(Ink.soft).padding(.leading, 4).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        case .gifs(let some, let n):
            HStack(alignment: .top, spacing: Self.gap) {
                ForEach(some) { g in GifCell(s: s, g: g).frame(maxWidth: n == 1 ? 190 : .infinity) }
                if n > some.count { ForEach(some.count..<n, id: \.self) { _ in Color.clear.frame(maxWidth: .infinity).frame(height: 1) } }
            }
            .padding(.horizontal, 2).padding(.top, 4).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).contentShape(Rectangle())
        case .none:
            VStack(spacing: 10) {
                Image(systemName: "film.stack").font(.system(size: 26)).foregroundStyle(Ink.faint)
                Text(L("Drop videos, photos or music anywhere in the window.", "Přetáhni videa, fotky nebo hudbu kamkoliv do okna.")).font(.body13).foregroundStyle(Ink.soft).multilineTextAlignment(.center)
            }.padding(.horizontal, 30).frame(maxWidth: .infinity, maxHeight: .infinity)
        case .noneOwn:
            Text(L("Drop logos, GIFs, pictures and sounds here that you want at hand in every project.", "Sem přetáhni loga, GIFy, obrázky a zvuky, které chceš mít po ruce v každém projektu.")).font(.small).foregroundStyle(Ink.soft)
                .padding(.horizontal, 8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(Ink.line, style: StrokeStyle(lineWidth: 1, dash: [4, 3])) }.padding(.leading, 4).padding(.vertical, 4)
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
        let aimed = s.landing == .folder(f.id), id = f.id.uuidString, picked = s.folderPick.contains(f.id)
        HStack(spacing: 0) {
            // (the arrow only opens it: what is selected stays selected)
            Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(Ink.faint).rotationEffect(.degrees(open ? 90 : 0))
                .frame(width: 25, height: 30).contentShape(Rectangle()).onTapGesture(perform: fold)
            name(id, aimed: aimed)
        }
        .padding(.trailing, 7).frame(maxWidth: .infinity).frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 6).fill(aimed ? Ink.pick.opacity(0.18) : picked ? Ink.raised : over ? Ink.control : .clear))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(aimed ? Ink.pick : .clear, lineWidth: 1.5))
        .onDrag {
            let some = s.meant(f), files = s.laid(true).map(\.file)
            return Held.take(.folders(some), some.flatMap { s.doc.shelf.all(files, in: $0) })
        } preview: { Label(s.meant(f).count > 1 ? L("Folders: \(s.meant(f).count)", "Složky: \(s.meant(f).count)") : f.name, systemImage: "folder.fill").font(.system(size: 13, weight: .medium)).padding(8) }
        .contextMenu { FolderMenu(s: s, f: f) }
        .mouseOver { over = $0 }
        .help(L("Click opens or closes it, with Option everything in it too. Enter gives it another name.", "Kliknutím se otevře nebo zavře, s Alt i všechno uvnitř. Enter ji přejmenuje."))
        .accessibilityElement(children: .combine).accessibilityLabel(f.name).accessibilityValue("\(count)").accessibilityHint(open ? L("Open", "Otevřená") : L("Closed", "Zavřená"))
        .accessibilityAddTraits(picked ? [.isButton, .isSelected] : .isButton).accessibilityAction { fold() }
    }

    private func fold() {
        withAnimation(.easeOut(duration: 0.15)) { s.fold(f.id, deep: NSEvent.modifierFlags.contains(.option)) }
    }
    /// It is selected and opens or closes. With Cmd more of them are selected and nothing opens.
    private func click() {
        guard s.naming != f.id.uuidString else { return }
        Keys.leaveText()
        s.picked = []
        if NSEvent.modifierFlags.union(NSApp.currentEvent?.modifierFlags ?? []).isDisjoint(with: [.command, .shift]) {
            s.folderPick = [f.id]
            fold()
        } else if s.folderPick.contains(f.id) { s.folderPick.remove(f.id) } else { s.folderPick.insert(f.id) }
    }

    private func name(_ id: String, aimed: Bool) -> some View {
        HStack(spacing: 6) {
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
        .frame(maxHeight: .infinity).contentShape(Rectangle()).onTapGesture(perform: click)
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
        let inside = s.doc.shelf.all(s.laid(true).map(\.file), in: f.id), some = s.meant(f), one = some.count == 1
        if one {
            Button(L("Rename (Enter)", "Přejmenovat (Enter)")) { s.naming = f.id.uuidString }
            Button(L("New folder in it", "Nová složka uvnitř")) { s.newFolder(in: f.id) }
        }
        MoveMenu(s: s, now: f.inside, but: Set(some)) { s.move(folders: some, to: $0) }
        if one, !inside.isEmpty {
            Button(L("Sort what is in it…", "Roztřídit, co je uvnitř…")) { s.sort(in: f.id) }
            Divider()
            Button(L("Select everything in it (\(inside.count))", "Vybrat všechno uvnitř (\(inside.count))")) { s.shut.subtract(s.doc.shelf.below(f.id)); s.picked = []; s.shelfPick = Set(inside) }
            Button(L("Put all of it at the end of the video", "Dát všechno na konec videa")) { s.put(s.laid(true).filter { inside.contains($0.file) }, at: s.stage.time, how: .end) }
        }
        Divider()
        Button(one ? L("Delete the folder, the footage stays", "Smazat složku, záběry zůstanou") : L("Delete the folders (\(some.count)), the footage stays", "Smazat složky (\(some.count)), záběry zůstanou")) { s.remove(folders: Set(some)) }
    }
}

/// Every folder as a place to go. `but`: not into this one and what is in it.
struct MoveMenu: View {
    let s: Session, now: UUID?
    var but: Set<UUID> = []
    var files: Set<String>?
    let go: (UUID?) -> Void
    private var all: [(id: UUID, name: String)] {
        var out: [(UUID, String)] = []
        func add(_ id: UUID?, _ depth: Int) {
            for f in s.doc.shelf.inside(id) where !but.contains(f.id) && depth < 40 { out.append((f.id, String(repeating: "    ", count: depth) + f.name)); add(f.id, depth + 1) }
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
                    .onExitCommand { s.looked = ""; App.delegate.window?.makeFirstResponder(nil) }.accessibilityLabel(L("Search the media", "Hledat v Médiích"))
                if !s.looked.isEmpty { Button { s.looked = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(Ink.faint) }.buttonStyle(.plain).accessibilityLabel(L("Clear", "Smazat hledání")) }
            }.padding(.horizontal, 8).frame(height: 28).background(RoundedRectangle(cornerRadius: 7).fill(Ink.back)).overlay(RoundedRectangle(cornerRadius: 7).stroke(Ink.line))
                .contentShape(Rectangle()).onTapGesture { writing = true }
            // (there is no room for the strip under a low list)
            if s.isLow { ForEach(AtHand.Folder.allCases, id: \.self) { AtHandButton(s: s, f: $0) } }
            Button { s.sort(s.projectPick) } label: { Text(L("Sort", "Roztřídit")) }.buttonStyle(Plain()).disabled(s.shots.isEmpty)
                .help(s.projectPick.count > 1 ? L("Sorts the selected into folders by what they are. First it shows what goes where.", "Vybrané roztřídí do složek podle toho, co to je. Nejdřív ukáže, co kam půjde.")
                    : L("Sorts video, photos, music, effects and voices into folders and names sounds that are called by numbers. First it shows what goes where.", "Roztřídí video, fotky, hudbu, efekty a hlas do složek a pojmenuje zvuky, které se jmenují jen čísly. Nejdřív ukáže, co kam půjde."))
            Button { s.newFolder(with: s.projectPick) } label: { Image(systemName: "folder.badge.plus") }.buttonStyle(Plain(bare: true))
                .help(Act.newFolder.hint(s.projectPick.isEmpty ? L("New folder", "Nová složka") : L("New folder with what is selected", "Nová složka z vybraných"))).accessibilityLabel(Act.newFolder.title)
        }.padding(.horizontal, 12).padding(.bottom, 8)
    }
}
