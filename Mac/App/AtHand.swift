import AppKit
import AVFoundation
import SwiftUI
@testable import Bombocut

// The part of the Media panel that is the same in every project: the app's GIFs and arrows, and the person's own things.

@MainActor @Observable
final class AtHand {
    static let shared = AtHand()

    /// The two folders. They are always there, can't be renamed or moved, and sorting leaves them alone.
    enum Folder: String, CaseIterable {
        case gifs, mine
        /// (so a place in the panel is always said the same way)
        nonisolated var id: UUID { UUID(uuidString: self == .gifs ? "B0B0B0B0-0000-4000-8000-000000000001" : "B0B0B0B0-0000-4000-8000-000000000002")! }
        nonisolated static func of(_ id: UUID?) -> Folder? { allCases.first { $0.id == id } }
        var name: String { self == .gifs ? L("GIFs and arrows", "GIFy a šipky") : L("My things", "Moje věci") }
        var icon: String { self == .gifs ? Tool.gifs.icon : "star" }
        var about: String {
            self == .gifs ? L("Arrows, circles and the green guy, in every project.", "Šipky, kroužky a zelenej týpek, v každém projektu.")
                : L("Your logos, GIFs, pictures and sounds, in every project.", "Tvoje loga, GIFy, obrázky a zvuky, v každém projektu.")
        }
    }

    /// Also what was deleted since the app started: a step back returns it.
    private var all: [OwnThing] = [] { didSet { tell() } }
    private(set) var things: [OwnThing] = []
    /// The same, as the panel and the timeline take them.
    private(set) var shots: [Shot] = []
    @ObservationIgnored private var names: Set<String> = []
    func has(_ file: String) -> Bool { names.contains(file) }
    private func tell() {
        things = all.filter { $0.gone == nil }
        shots = things.map(Shot.init)
        names = Set(things.map(\.file))
    }

    /// Where projects, their steps back and their lists of footage are.
    static var places: [URL] { [Paths.projects, Desk.shared.store.root, ShotList.folder] }

    private static let openKey = "macAtHand", lastKey = "macAtHandLast"
    var open: Set<Folder> { didSet { UserDefaults.standard.set(open.map(\.rawValue), forKey: Self.openKey) } }

    private init() {
        open = Set((UserDefaults.standard.stringArray(forKey: Self.openKey) ?? []).compactMap(Folder.init))
        all = OwnThing.load(gone: true)
        tell()   // (nothing tells about a change made in here)
        let old = Set(all.filter { $0.gone != nil }.map(\.file))
        if !old.isEmpty { Task { await clean(old) } }
    }

    /// What was deleted the last time goes for good. The file stays as long as any project says its name, in a step back too.
    private func clean(_ old: Set<String>) async {
        let places = Self.places, used = await Task.detached(priority: .utility) { OwnThing.used(old, in: places) }.value
        guard (try? keep(all.filter { !old.contains($0.file) })) != nil else { return }
        Files.forget(old.subtracting(used))
    }

    private func keep(_ new: [OwnThing]) throws {
        try OwnThing.save(new)
        all = new
    }

    // MARK: A step back

    /// What was done with the things last, while nothing else was done in the project: a step back takes this first.
    struct Back { let project: UUID, rev: Int, name: String, was: [OwnThing] }
    private var backs: [Back] = []
    func back(in s: Session) -> Back? { backs.last.flatMap { $0.project == s.id && $0.rev == s.doc.rev ? $0 : nil } }
    private func note(_ name: String, _ was: [OwnThing]) {
        guard let s = Desk.shared.session else { return }
        if back(in: s) == nil { backs = [] }
        backs.append(Back(project: s.id, rev: s.doc.rev, name: name, was: was))
    }
    func goBack(in s: Session) -> Bool {
        guard let b = back(in: s) else { return false }
        backs.removeLast()
        let old = Dictionary(uniqueKeysWithValues: b.was.map { ($0.file, $0) }), here = names
        do { try keep(all.map { old[$0.file] ?? $0 }) } catch { Desk.shared.say(inWords(error), bad: true); return true }
        for t in b.was where Files.came(t.file) != t.name { Files.rename(t.file, t.name, made: true) }
        s.shelfPick = s.shelfPick.filter { s.shot($0) != nil || GifItem.of($0) != nil }
        let more = things.filter { !here.contains($0.file) }, less = b.was.filter { here.contains($0.file) && !names.contains($0.file) }
        func what(_ l: [OwnThing]) -> String { l.count == 1 ? l[0].name : Tongue.count(l.count, ("thing", "things"), ("věc", "věci", "věcí")) }
        if !more.isEmpty { Desk.shared.say(L("Back in My things: \(what(more)).", "Zpátky v Mých věcech: \(what(more)).")) }
        else if !less.isEmpty { Desk.shared.say(L("Out of My things again: \(what(less)).", "Z Mých věcí zase pryč: \(what(less)).")) }
        return true
    }

    // MARK: Adding

    /// Footage of a project becomes one of the things: a copy of its own, so nothing happens to it with the project.
    /// `missed`: what can't be copied, with the reason.
    func add(_ some: [Shot], _ how: (Double) -> Void = { _ in }) async throws -> (new: [OwnThing], missed: [(name: String, why: String)]) {
        var new: [OwnThing] = [], missed: [(name: String, why: String)] = []
        for (k, s) in some.enumerated() where !things.contains(where: { $0.origin == s.file }) {
            how(Double(k) / Double(some.count))
            let from = Paths.mediaURL(s.file).resolvingSymlinksInPath()
            let file = (s.isClear ? Clip.clearName : s.clip?.loop != nil ? "gif-" : "") + UUID().uuidString + "." + (from.pathExtension.isEmpty ? "mov" : from.pathExtension), to = Paths.mediaURL(file)
            do {
                let r = Reading.of(s.file)
                guard r == .fine else { missed.append((s.name, r.why)); continue }
                try await Task.detached(priority: .userInitiated) { try FileManager.default.copyItem(at: from, to: to) }.value
                try Task.checkCancellation()
            } catch {
                // (no half of a file stays)
                Files.forget([file])
                if error is CancellationError { Files.forget(Set(new.map(\.file))); throw error }
                missed.append((s.name, inWords(error)))
                continue
            }
            var t = OwnThing(s)
            (t.file, t.origin) = (file, s.file)
            t.clip?.mediaFile = file
            new.append(t)
        }
        return (try take(new), missed)
    }

    /// Files from the Finder. `print`: what says it is the same file.
    func add(_ urls: [URL]) async throws -> [OwnThing] {
        let files = urls.filter { u in !things.contains { $0.origin == Self.print(u) } }
        guard !files.isEmpty else { return [] }
        let made = await Desk.shared.bringOwn(files)
        return try take(made.map { m in
            var t = OwnThing(m.shot)
            t.origin = Self.print(m.from)
            return t
        })
    }
    private static func print(_ u: URL) -> String {
        let v = try? u.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        return "\(u.path) \(v?.fileSize ?? 0) \(v?.contentModificationDate?.timeIntervalSince1970 ?? 0)"
    }

    private func take(_ some: [OwnThing]) throws -> [OwnThing] {
        // (somebody was quicker while it was copied)
        let twice = some.filter { t in t.origin != nil && things.contains { $0.origin == t.origin } }, new = some.filter { !twice.contains($0) }
        if !twice.isEmpty { Files.forget(Set(twice.map(\.file))) }
        guard !new.isEmpty else { return [] }
        // (a number isn't given twice, a model may still remember the one that had it)
        var n = max(UserDefaults.standard.integer(forKey: Self.lastKey), all.map(\.number).max() ?? 0)
        let some = new.map { t in var t = t; n += 1; t.number = n; return t }
        do { try keep(all + some) } catch { Files.forget(Set(some.map(\.file))); throw error }
        UserDefaults.standard.set(n, forKey: Self.lastKey)
        // (they are the app's copies: a project that uses one doesn't get it into its own list)
        for t in some { Files.rename(t.file, t.name, made: true) }
        note(L("Add to My things", "Přidat do Mých věcí"), some.map { t in var t = t; t.gone = Date(); return t })
        return some
    }

    // MARK: Changing

    func change(_ file: String, _ what: String, _ how: (inout OwnThing) -> Void) {
        guard let k = all.firstIndex(where: { $0.file == file }) else { return }
        var new = all
        how(&new[k])
        guard new != all else { return }
        let was = all[k]
        do { try keep(new) } catch { return Desk.shared.say(inWords(error), bad: true) }
        if Files.came(file) != new[k].name { Files.rename(file, new[k].name, made: true) }
        note(what, [was])
    }

    /// Out of the folder. The files go when the app starts again (`clean`).
    func remove(_ files: Set<String>) {
        let was = things.filter { files.contains($0.file) }
        guard !was.isEmpty else { return }
        do { try keep(all.map { t in var t = t; if files.contains(t.file) { t.gone = t.gone ?? Date() }; return t }) } catch { return Desk.shared.say(inWords(error), bad: true) }
        note(L("Delete from My things", "Smazat z Mých věcí"), was)
    }
}

extension OwnThing {
    init(_ s: Shot) {
        self.init(file: s.file, name: s.name, kind: Kind(rawValue: s.kind.rawValue) ?? .video, length: s.length, aspect: s.aspect, hasSound: s.hasSound, from: s.from, to: s.to, clip: s.clip)
    }
}

extension Shot {
    init(_ t: OwnThing) {
        self.init(file: t.file, name: t.name, kind: Kind(rawValue: t.kind.rawValue) ?? .video, length: t.length, aspect: t.aspect, hasSound: t.hasSound, from: t.from, to: t.to, clip: t.clip)
    }
    /// A logo or another picture with see-through parts.
    var isClear: Bool { Clip.isClear(file) }
    /// In a small picture all of it is shown, not only its middle: a logo and a GIF.
    var isWhole: Bool { isClear || clip?.loop != nil }
    /// It goes over the video, not into it. (After the end there is nothing it could lie over.)
    func isMark(_ how: Session.Put) -> Bool { isWhole && how != .end }
    /// What one of the person's own things is looked for by, in both languages.
    var words: String {
        let what = switch kind {
        case .sound: "zvuk sound"
        case .video: "video"
        case .photo: isClear ? "logo obrázek picture" : clip?.loop != nil ? "gif" : "fotka photo obrázek picture"
        }
        return name + " " + what
    }
}

extension GifItem {
    static let mark = "gif."
    /// What the panel and a drag call it, among the names of files.
    var file: String { Self.mark + id }
    /// What it is looked for by, in both languages.
    var words: String {
        let what = call.lowercased(), round = ["circle", "oval"].contains { what.contains($0) }
        return [name, Tongue.other { name }, call, "gif", round ? "kroužek circle" : "", GifItem.bombo.contains(self) ? "bombo" : ""].joined(separator: " ")
    }
    static func of(_ file: String) -> GifItem? { file.hasPrefix(mark) ? app.first { $0.file == file } : nil }
}

// MARK: - In the panel

extension Session {
    enum Area { case project, gifs, mine }
    /// Where in the panel a thing with this name lies.
    func area(_ file: String) -> Area { file.hasPrefix(GifItem.mark) ? .gifs : AtHand.shared.has(file) ? .mine : .project }
    /// What is selected of the project's own footage. (Things of one part are selected at a time.)
    var projectPick: Set<String> { shelfPick.filter { area($0) == .project } }
    private var pickedGif: GifItem? { shelfPick.count == 1 ? shelfPick.first.flatMap(GifItem.of) : nil }

    /// A piece of footage or one of the person's things.
    func shot(_ file: String) -> Shot? { shots.first { $0.file == file } ?? AtHand.shared.shots.first { $0.file == file } }

    /// What the panel shows of each folder: a search and the kind count here too, "unused" is about the project.
    var ownShown: [Shot] {
        guard !filter.unused else { return [] }
        let all = order.sorted(AtHand.shared.shots, back: orderBack).filter { filter.kind == nil || $0.kind == filter.kind }
        return Self.found(all, looked, in: .mine, \.words)
    }
    var gifsShown: [(title: String, some: [GifItem])] {
        guard !filter.unused, filter.kind == nil || filter.kind == .photo else { return [] }
        let there = Set(Self.found(GifItem.app, looked, in: .gifs, \.words).map(\.id)), shelf = looked.isEmpty ? GifShelf.now : LibraryShelf.all
        return Gifs.groups(shelf, liked: GifShelf.shared.liked).compactMap { title, some in
            let l = some.filter { there.contains($0.id) }
            return l.isEmpty ? nil : (title, l)
        }
    }
    /// By their own words first, also in another ending ("šipky"). The name of the folder finds all of it.
    private static func found<T>(_ all: [T], _ looked: String, in f: AtHand.Folder, _ text: (T) -> String) -> [T] {
        let words = Search.asked(looked)
        guard !words.isEmpty else { return all }
        let texts = all.map { Search.plain(text($0)) }
        func with(_ words: [String]) -> [T] { zip(all, texts).filter { x in words.allSatisfy { x.1.contains($0) } }.map(\.0) }
        let l = with(words)
        if !l.isEmpty { return l }
        let stems = with(words.map { $0.count > 3 ? String($0.dropLast()) : $0 })
        if !stems.isEmpty { return stems }
        let name = Search.plain(f.name + " " + Tongue.other { f.name })
        return words.allSatisfy { name.contains($0) } ? all : []
    }
    /// How many things a folder shows now. nil: it isn't there, a search found nothing in it.
    func count(_ f: AtHand.Folder) -> Int? {
        let n = f == .gifs ? looked.isEmpty && (filter.kind == nil || filter.kind == .photo) && !filter.unused ? GifItem.app.count : gifsShown.reduce(0) { $0 + $1.some.count } : ownShown.count
        return n == 0 && isNarrow ? nil : n
    }
    /// A search opens what it found. One closed meanwhile is closed only for now.
    func isOpen(_ f: AtHand.Folder) -> Bool { looked.isEmpty ? AtHand.shared.open.contains(f) : !shutNow.contains(f) }
    func fold(_ f: AtHand.Folder) {
        let was = isOpen(f)
        if was { shelfPick = shelfPick.filter { area($0) != (f == .gifs ? .gifs : .mine) } }
        if looked.isEmpty { if was { AtHand.shared.open.remove(f) } else { AtHand.shared.open.insert(f) } } else { if was { shutNow.insert(f) } else { shutNow.remove(f) } }
        if was { reveal = f }
    }
    /// Opens the panel at this folder.
    func open(_ f: AtHand.Folder) {
        tab = .shots
        if isNarrow { (looked, filter) = ("", ShotFilter()) }
        AtHand.shared.open.insert(f)
        reveal = f
    }
    /// The tool GIFs in the bar: the folder with them opens in the panel.
    func openGifs() {
        open(.gifs)
        point(.gifs)
    }

    // MARK: Into my things

    /// Copies of the project's footage into the person's own things.
    func toMine(_ some: [Shot]) {
        let some = some.filter { area($0.file) == .project }
        guard !some.isEmpty else { return }
        let far = Self.far(some.map { Paths.mediaURL($0.file).resolvingSymlinksInPath() })
        guard Self.meant(far) else { return }
        func go(_ w: Work?) async throws {
            let (new, missed) = try await AtHand.shared.add(some) { w?.part = $0 }
            took(new, of: some.count, missed)
        }
        // (on the same disk it is done at once)
        if far > 50_000_000 { return work(L("Copying to My things", "Kopíruju do Mých věcí")) { try await go($0) } }
        Task { do { try await go(nil) } catch { Desk.shared.say(inWords(error), bad: true) } }
    }
    /// Files from the Finder dropped on the folder.
    func toMine(_ urls: [URL]) {
        let files = Bringing.take(urls)
        guard !files.isEmpty else { return Desk.shared.say(L("There is nothing in it I can put into a video.", "Nic z toho do videa dát nejde."), bad: true) }
        guard Self.meant(Self.far(files)) else { return }
        Task { do { took(try await AtHand.shared.add(files), of: files.count, []) } catch { Desk.shared.say(inWords(error), bad: true) } }
    }
    /// How much of it is on another disk: that is really copied and takes room.
    private static func far(_ files: [URL]) -> Int {
        let here = try? Paths.media.resourceValues(forKeys: [.volumeURLKey]).volume
        return files.reduce(0) { n, u in
            let v = try? u.resourceValues(forKeys: [.volumeURLKey, .fileSizeKey])
            return v?.volume == here ? n : n + (v?.fileSize ?? 0)
        }
    }
    private static func meant(_ far: Int) -> Bool {
        guard far > 1_000_000_000 else { return true }
        let size = ByteCountFormatter.string(fromByteCount: Int64(far), countStyle: .file)
        return sure(L("Copy \(size) to this Mac?", "Zkopírovat na Mac \(size)?"), L("My things are copies of their own, so they work even without the disk they came from.", "Moje věci jsou vlastní kopie, takže fungují i bez disku, ze kterého jsou."), L("Copy", "Zkopírovat"))
    }
    private func took(_ new: [OwnThing], of n: Int, _ missed: [(name: String, why: String)]) {
        if !new.isEmpty { AtHand.shared.open.insert(.mine) }
        if let (name, why) = missed.first {
            let rest = new.isEmpty ? "" : L(" The others are in My things.", " Ostatní jsou v Mých věcech.")
            let who = missed.count == 1 ? name : L("\(name) and \(missed.count - 1) more", "\(name) a další (\(missed.count - 1))")
            return Desk.shared.say(L("Not copied: \(who). \(why).", "Nezkopírováno: \(who). \(why).") + rest, bad: true)
        }
        guard !new.isEmpty else {
            if Desk.shared.says?.bad != true { Desk.shared.say(n == 1 ? L("It is in My things already.", "V Mých věcech už to je.") : L("They are in My things already.", "V Mých věcech už jsou.")) }
            return
        }
        let what = new.count == 1 ? new[0].name : Tongue.count(new.count, ("thing", "things"), ("věc", "věci", "věcí"))
        Desk.shared.say(L("In My things: \(what). You have it in every project now.", "V Mých věcech: \(what). Teď to máš v každém projektu."))
    }

    /// Asks, then takes them out of the folder. Videos that use them stay as they are.
    func forgetMine(_ files: Set<String>) {
        let some = AtHand.shared.shots.filter { files.contains($0.file) }
        guard !some.isEmpty else { return }
        let what = some.count == 1 ? L("Delete \"\(some[0].name)\" from My things?", "Smazat „\(some[0].name)“ z Mých věcí?") : L("Delete \(some.count) things from My things?", "Smazat z Mých věcí vybrané (\(some.count))?")
        guard Self.sure(what, L("It goes away in all projects. Videos where it is already stay as they are.", "Zmizí z nabídky ve všech projektech. Videa, kde už je, zůstanou, jak jsou."), L("Delete", "Smazat"), destroys: true) else { return }
        shelfPick.subtract(files)
        AtHand.shared.remove(files)
    }
    private static func sure(_ what: String, _ more: String, _ yes: String, destroys: Bool = false) -> Bool {
        let a = NSAlert()
        (a.messageText, a.informativeText) = (what, more)
        a.addButton(withTitle: yes).hasDestructiveAction = destroys
        a.addButton(withTitle: L("Cancel", "Zrušit"))
        return SelfDrive.asked(a) ?? (a.runModal() == .alertFirstButtonReturn)
    }

    /// Delete in the panel.
    func removeShelfPick() {
        let mine = shelfPick.filter { area($0) == .mine }
        if !mine.isEmpty { return forgetMine(mine) }
        guard !shelfPick.contains(where: { area($0) == .gifs }) else { return Desk.shared.say(L("GIFs and arrows belong to the app, they stay here.", "GIFy a šipky patří k appce, zůstávají tu.")) }
        forget(shelfPick)
    }

    // MARK: Into the video

    func putPicked(_ how: Put) {
        if let g = pickedGif { return addGif(g) }
        let mine = shelfPick.contains { area($0) == .mine }, some = (mine ? ownShown : laid(true)).filter { shelfPick.contains($0.file) }
        guard !some.isEmpty else { return }
        put(some, at: stage.time, how: how)
    }
}

/// One of the two folders in the panel.
struct AtHandRow: View {
    let s: Session, f: AtHand.Folder, count: Int, open: Bool
    @State private var over = false
    var body: some View {
        let aimed = s.landing == .folder(f.id)
        HStack(spacing: 0) {
            Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(Ink.faint).rotationEffect(.degrees(open ? 90 : 0)).frame(width: 25, height: 30)
            HStack(spacing: 6) {
                Image(systemName: f.icon).font(.system(size: 12)).foregroundStyle(aimed ? Ink.pick : Ink.soft).frame(width: 16)
                Text(f.name).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 4)
                Text("\(count)").font(.system(size: 11).monospacedDigit()).foregroundStyle(Ink.faint)
            }
        }
        .padding(.trailing, 7).frame(maxWidth: .infinity).frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 6).fill(aimed ? Ink.pick.opacity(0.18) : over ? Ink.control : .clear))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(aimed ? Ink.pick : .clear, lineWidth: 1.5))
        .lit(f == .gifs ? [.gifs] : [])
        .contentShape(Rectangle()).onTapGesture(perform: fold)
        .mouseOver { over = $0 }.help(f.about)
        .accessibilityElement(children: .combine).accessibilityLabel(f.name).accessibilityValue("\(count)").accessibilityHint(open ? L("Open", "Otevřená") : L("Closed", "Zavřená"))
        .accessibilityAddTraits(.isButton).accessibilityAction { fold() }
    }
    private func fold() {
        Keys.leaveText()
        withAnimation(.easeOut(duration: 0.15)) { s.fold(f) }
    }
}

/// One of the two in a low window, where the strip has no room.
struct AtHandButton: View {
    let s: Session, f: AtHand.Folder
    var body: some View {
        let aimed = s.landing == .folder(f.id)
        Button { s.open(f) } label: { Image(systemName: f.icon).foregroundStyle(aimed ? Ink.pick : Ink.soft) }.buttonStyle(Plain(bare: true))
            .background(RoundedRectangle(cornerRadius: 6).fill(aimed ? Ink.pick.opacity(0.18) : .clear))
            .onDrop(of: ShelfDrop.types, delegate: ShelfDrop(s: s, into: AtHand.Folder.mine.id, still: true))
            .help(f.name + "\n" + f.about).accessibilityLabel(f.name)
    }
}

/// Folders that are below what can be seen: they are still at hand. `past`: the footage of the project is all above.
struct AtHandStrip: View {
    let s: Session, some: [AtHand.Folder], past: Bool
    var body: some View {
        HStack(spacing: 6) {
            if past { Back(count: s.shown.count) }
            ForEach(some, id: \.self) { f in if let n = s.count(f) { Chip(s: s, f: f, count: n) } }
        }
        .padding(.horizontal, 10).frame(maxWidth: .infinity).frame(height: 38).background(Ink.panel).overlay(alignment: .top) { Rectangle().fill(Ink.line).frame(height: 1) }
        .contentShape(Rectangle())
        .onDrop(of: ShelfDrop.types, delegate: ShelfDrop(s: s, into: AtHand.Folder.mine.id, still: true))
    }
    private struct Back: View {
        let count: Int
        @State private var over = false
        var body: some View {
            Button { ShelfScroll.shared.go(0, slowly: true) } label: {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.up").font(.system(size: 10, weight: .bold)).foregroundStyle(Ink.soft)
                    Text(L("Footage", "Záběry")).font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                    Text("\(count)").font(.system(size: 11).monospacedDigit()).foregroundStyle(Ink.faint)
                }
                .padding(.horizontal, 8).frame(maxWidth: .infinity).frame(height: 26)
                .background(RoundedRectangle(cornerRadius: 6).fill(over ? Ink.raised : Ink.control)).contentShape(Rectangle())
            }.buttonStyle(.plain).onHover { over = $0 }.help(L("Back to the footage of this project", "Zpátky na záběry projektu")).accessibilityLabel(L("Back to the footage of this project", "Zpátky na záběry projektu"))
        }
    }
    private struct Chip: View {
        let s: Session, f: AtHand.Folder, count: Int
        @State private var over = false
        var body: some View {
            let aimed = s.landing == .folder(f.id)
            Button { withAnimation(.easeOut(duration: 0.2)) { AtHand.shared.open.insert(f); s.shutNow.remove(f); s.reveal = f } } label: {
                HStack(spacing: 5) {
                    Image(systemName: f.icon).font(.system(size: 11)).foregroundStyle(aimed ? Ink.pick : Ink.soft)
                    Text(f.name).font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                    Text("\(count)").font(.system(size: 11).monospacedDigit()).foregroundStyle(Ink.faint)
                }
                .padding(.horizontal, 8).frame(maxWidth: .infinity).frame(height: 26)
                .background(RoundedRectangle(cornerRadius: 6).fill(aimed ? Ink.pick.opacity(0.18) : over ? Ink.raised : Ink.control))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(aimed ? Ink.pick : .clear, lineWidth: 1.5)).contentShape(Rectangle())
            }.buttonStyle(.plain).onHover { over = $0 }.help(f.about).accessibilityLabel(f.name + L(", at the end of the list", ", na konci seznamu"))
        }
    }
}

/// A GIF of the app in the panel: it moves under the mouse, is taken and dragged like a shot.
struct GifCell: View {
    let s: Session, g: GifItem
    @State private var over = false
    var body: some View {
        let liked = GifShelf.shared.liked.contains(g.id)
        LookTile(name: g.name, key: g.id, picked: s.shelfPick.contains(g.file), moves: g.moves, still: g.still, high: 62) { Gifs.picture(g, at: $0) }
            .overlay(alignment: .topLeading) {
                if over {
                    Button { s.addGif(g) } label: { Image(systemName: "plus").font(.system(size: 11, weight: .bold)).foregroundStyle(.white).frame(width: 20, height: 20).background(Circle().fill(.black.opacity(0.65))) }
                        .buttonStyle(.plain).padding(4).help(L("Over the video at the playhead", "Do obrazu na playhead")).accessibilityLabel(L("Insert", "Vložit"))
                }
            }
            .modifier(Liked(on: liked, name: g.name) { GifShelf.shared.flip(g.id) })
            .contentShape(Rectangle()).mouseOver { over = $0 }
            .onTapGesture(count: 2) { s.addGif(g) }
            .simultaneousGesture(TapGesture().onEnded { Keys.leaveText(); s.picked = []; s.shelfPick = [g.file] })
            .onDrag { Held.take(.always, [g.file]) } preview: {
                HStack(spacing: 8) {
                    if let i = Gifs.picture(g, at: g.still).flatMap(LookShot.make) { Image(decorative: i, scale: 2).resizable().aspectRatio(contentMode: .fill).frame(width: 64, height: 40).clipShape(RoundedRectangle(cornerRadius: 5)) }
                    Text(g.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.text).lineLimit(1)
                }.padding(6).background(RoundedRectangle(cornerRadius: 8).fill(Ink.raised))
            }
            .contextMenu {
                Button(L("Insert at the playhead", "Vložit na playhead")) { s.addGif(g) }
                Button(liked ? L("Take it out of Favorites", "Vyndat z Oblíbených") : L("Add to Favorites", "Přidat do Oblíbených")) { GifShelf.shared.flip(g.id) }
            }
    }
}

/// A GIF of the person's own moves under the mouse too: its frames are made then and forgotten later.
@MainActor @Observable
final class GifFrames {
    static let shared = GifFrames()
    private var all: [String: [CGImage]] = [:]
    @ObservationIgnored private var asked: Set<String> = []
    func frames(_ s: Shot) -> [CGImage] {
        if let f = all[s.file] { return f }
        guard asked.insert(s.file).inserted, let loop = s.clip?.loop, loop > 0 else { return [] }
        Task {
            let made = await Self.made(s.file, loop)
            if all.count > 12 { all = [:]; asked = [s.file] }
            if made.isEmpty { asked.remove(s.file) } else { all[s.file] = made }
        }
        return []
    }
    private nonisolated static func made(_ file: String, _ loop: Double) async -> [CGImage] {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: Paths.mediaURL(file))), n = max(2, min(48, Int(loop * 15)))
        g.maximumSize = CGSize(width: 320, height: 320)
        (g.requestedTimeToleranceBefore, g.requestedTimeToleranceAfter) = (.zero, .zero)
        var out: [(Double, CGImage)] = []
        for await r in g.images(for: (0..<n).map { CMTime(seconds: loop * (Double($0) + 0.5) / Double(n), preferredTimescale: 600) }) {
            if let i = try? r.image { out.append((r.requestedTime.seconds, i)) }
        }
        return out.sorted { $0.0 < $1.0 }.map(\.1)
    }
}
struct MovingGif: View {
    let shot: Shot, from: Date
    var body: some View {
        let some = GifFrames.shared.frames(shot), loop = max(0.1, shot.clip?.loop ?? 1)
        if !some.isEmpty {
            SwiftUI.TimelineView(.animation(minimumInterval: 1.0 / 15)) { t in
                let at = max(0, t.date.timeIntervalSince(from)).truncatingRemainder(dividingBy: loop) / loop
                Ink.control.overlay { Image(decorative: some[min(some.count - 1, Int(at * Double(some.count)))], scale: 2).resizable().aspectRatio(contentMode: .fit).padding(4) }
            }
        }
    }
}

/// What can be done with one of the person's own things.
struct OwnMenu: View {
    let s: Session, shot: Shot
    var body: some View {
        let all = s.meant(shot), n = all.count
        Button(n > 1 ? L("Insert \(n) at the playhead", "Vložit na playhead (\(n))") : L("Insert at the playhead", "Vložit na playhead")) { s.put(all, at: s.stage.time, how: .insert) }
        if shot.kind != .sound { Button(Act.over.title) { s.put(all, at: s.stage.time, how: .over) } }
        if shot.from != nil || shot.to != nil { Button(L("Use all of it", "Použít celý")) { s.update(shot.file) { $0.from = nil; $0.to = nil } } }
        Divider()
        if n == 1 { Button(L("Rename (Enter)", "Přejmenovat (Enter)")) { s.naming = shot.file } }
        Button(L("Show in Finder", "Ukázat ve Finderu")) { NSWorkspace.shared.activateFileViewerSelecting([Paths.mediaURL(shot.file)]) }
        Divider()
        Button(n > 1 ? L("Delete \(n) from My things…", "Smazat z Mých věcí (\(n))…") : L("Delete from My things…", "Smazat z Mých věcí…")) { s.forgetMine(Set(all.map(\.file))) }
    }
}
