import AppKit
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

    private(set) var things: [OwnThing] = [] { didSet { shots = things.map(Shot.init); names = Set(things.map(\.file)) } }
    /// The same, as the panel and the timeline take them.
    private(set) var shots: [Shot] = []
    @ObservationIgnored private var names: Set<String> = []
    func has(_ file: String) -> Bool { names.contains(file) }

    private static let openKey = "macAtHand"
    var open: Set<Folder> { didSet { UserDefaults.standard.set(open.map(\.rawValue), forKey: Self.openKey) } }

    private init() {
        open = Set((UserDefaults.standard.stringArray(forKey: Self.openKey) ?? []).compactMap(Folder.init))
        things = OwnThing.load()
        shots = things.map(Shot.init)   // (nothing tells about a change made in here)
        names = Set(things.map(\.file))
    }

    private func keep(_ all: [OwnThing]) throws {
        try OwnThing.save(all)
        things = all
    }

    // MARK: Adding

    /// Footage of a project becomes one of the things: a copy of its own, so nothing happens to it with the project.
    func add(_ some: [Shot]) async throws -> [OwnThing] {
        var new: [OwnThing] = []
        for s in some where !things.contains(where: { $0.origin == s.file }) {
            let from = Paths.mediaURL(s.file).resolvingSymlinksInPath()
            let file = (s.isClear ? Clip.clearName : s.clip?.loop != nil ? "gif-" : "") + UUID().uuidString + "." + (from.pathExtension.isEmpty ? "mov" : from.pathExtension), to = Paths.mediaURL(file)
            try await Task.detached(priority: .userInitiated) { try FileManager.default.copyItem(at: from, to: to) }.value
            var t = OwnThing(s)
            (t.file, t.origin) = (file, s.file)
            t.clip?.mediaFile = file
            new.append(t)
        }
        return try take(new)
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

    private func take(_ new: [OwnThing]) throws -> [OwnThing] {
        guard !new.isEmpty else { return [] }
        var n = things.map(\.number).max() ?? 0
        let all = new.map { t in var t = t; n += 1; t.number = n; return t }
        do { try keep(things + all) } catch { Files.forget(Set(all.map(\.file))); throw error }
        // (they are the app's copies: a project that uses one doesn't get it into its own list)
        for t in all { Files.rename(t.file, t.name, made: true) }
        return all
    }

    // MARK: Changing

    func change(_ file: String, _ how: (inout OwnThing) -> Void) {
        guard let k = things.firstIndex(where: { $0.file == file }) else { return }
        var all = things
        how(&all[k])
        guard all != things else { return }
        do { try keep(all) } catch { return Desk.shared.say(inWords(error), bad: true) }
        if Files.came(file) != all[k].name { Files.rename(file, all[k].name, made: true) }
    }

    /// Out of the folder. The file stays as long as any project says its name, in a step back too.
    @discardableResult
    func remove(_ files: Set<String>) -> Task<Void, Never>? {
        let gone = files.intersection(names)
        guard !gone.isEmpty else { return nil }
        do { try keep(things.filter { !gone.contains($0.file) }) } catch { Desk.shared.say(inWords(error), bad: true); return nil }
        return Task {
            await Desk.shared.session?.written()
            let places = [Paths.projects, Desk.shared.store.root, ShotList.folder]
            let free = await Task.detached(priority: .utility) { gone.filter { !OwnThing.isUsed($0, in: places) } }.value
            Files.forget(free.filter { !has($0) })
        }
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
    /// It goes over the video, not into it: a see-through picture (after the end there is nothing it could lie over), and
    /// a GIF unless the hand puts it somewhere else.
    func isMark(_ how: Session.Put) -> Bool { isClear && how != .end || clip?.loop != nil && how == .insert }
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
        return Self.found(all, looked, in: .mine) { $0.name }
    }
    var gifsShown: [(title: String, some: [GifItem])] {
        guard !filter.unused, filter.kind == nil || filter.kind == .photo else { return [] }
        let there = Set(Self.found(GifItem.app, looked, in: .gifs, \.words).map(\.id))
        return Gifs.groups.compactMap { title, some in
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
        let n = f == .gifs ? gifsShown.reduce(0) { $0 + $1.some.count } : ownShown.count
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
        // (a file on another disk is really copied then, that one has to be meant)
        let far = some.reduce(0) { n, s in
            let u = Paths.mediaURL(s.file)
            guard (try? FileManager.default.destinationOfSymbolicLink(atPath: u.path)) != nil else { return n }
            return n + ((try? u.resolvingSymlinksInPath().resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
        if far > 1_000_000_000 {
            let size = ByteCountFormatter.string(fromByteCount: Int64(far), countStyle: .file)
            guard Self.sure(L("Copy \(size) to this Mac?", "Zkopírovat na Mac \(size)?"), L("My things are copies of their own, so they work even without the disk they came from.", "Moje věci jsou vlastní kopie, takže fungují i bez disku, ze kterého jsou."), L("Copy", "Zkopírovat")) else { return }
        }
        Task { do { took(try await AtHand.shared.add(some), of: some.count) } catch { Desk.shared.say(inWords(error), bad: true) } }
    }
    /// Files from the Finder dropped on the folder.
    func toMine(_ urls: [URL]) {
        let files = Bringing.take(urls)
        guard !files.isEmpty else { return Desk.shared.say(L("There is nothing in it I can put into a video.", "Nic z toho do videa dát nejde."), bad: true) }
        Task { do { took(try await AtHand.shared.add(files), of: files.count) } catch { Desk.shared.say(inWords(error), bad: true) } }
    }
    private func took(_ new: [OwnThing], of n: Int) {
        guard !new.isEmpty else {
            if Desk.shared.says?.bad != true { Desk.shared.say(n == 1 ? L("It is in My things already.", "V Mých věcech už to je.") : L("They are in My things already.", "V Mých věcech už jsou.")) }
            return
        }
        AtHand.shared.open.insert(.mine)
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

/// Folders that are below what can be seen: they are still at hand.
struct AtHandStrip: View {
    let s: Session, some: [AtHand.Folder]
    var body: some View {
        HStack(spacing: 6) {
            ForEach(some, id: \.self) { f in if let n = s.count(f) { Chip(s: s, f: f, count: n) } }
        }
        .padding(.horizontal, 10).frame(maxWidth: .infinity).frame(height: 38).background(Ink.panel).overlay(alignment: .top) { Rectangle().fill(Ink.line).frame(height: 1) }
        .contentShape(Rectangle())
        .onDrop(of: ShelfDrop.types, delegate: ShelfDrop(s: s, into: AtHand.Folder.mine.id, still: true))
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
        LookTile(name: g.name, key: g.id, picked: s.shelfPick.contains(g.file), moves: g.moves, still: g.still, high: 62) { Gifs.picture(g, at: $0) }
            .overlay(alignment: .topLeading) {
                if over {
                    Button { s.addGif(g) } label: { Image(systemName: "plus").font(.system(size: 11, weight: .bold)).foregroundStyle(.white).frame(width: 20, height: 20).background(Circle().fill(.black.opacity(0.65))) }
                        .buttonStyle(.plain).padding(4).help(L("Over the video at the playhead", "Do obrazu na playhead")).accessibilityLabel(L("Insert", "Vložit"))
                }
            }
            .contentShape(Rectangle()).onHover { over = $0 }
            .onTapGesture(count: 2) { s.addGif(g) }
            .simultaneousGesture(TapGesture().onEnded { Keys.leaveText(); s.picked = []; s.shelfPick = [g.file] })
            .onDrag { Held.take(.always, [g.file]) } preview: {
                HStack(spacing: 8) {
                    if let i = Gifs.picture(g, at: g.still).flatMap(LookShot.make) { Image(decorative: i, scale: 2).resizable().aspectRatio(contentMode: .fill).frame(width: 64, height: 40).clipShape(RoundedRectangle(cornerRadius: 5)) }
                    Text(g.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.text).lineLimit(1)
                }.padding(6).background(RoundedRectangle(cornerRadius: 8).fill(Ink.raised))
            }
            .contextMenu { Button(L("Insert at the playhead", "Vložit na playhead")) { s.addGif(g) } }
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
