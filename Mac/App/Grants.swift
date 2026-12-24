import AppKit
import AVFoundation
import SwiftUI
@testable import Bombocut

/// What the app may read outside of its own folder, and what of the footage can't be read now.
///
/// Footage a project only links to lies where the person has it. The system lets the app in there as long as the app
/// opens the mark (a security bookmark) it got when the person picked or dropped it: a file dropped from another disk has
/// one of its own (`Files`), footage Claude took from a folder has the one of the folder. After every start all of them
/// have to be opened again, before any project is, and they stay open.
@MainActor @Observable
final class Grants {
    static let shared = Grants()
    typealias Folder = ClaudeLink.Folder

    /// Files of the open project (on the home screen of all projects) that can't be read now, and why.
    private(set) var bad: [String: Reading] = [:]
    /// The folder is being looked through for footage that moved.
    private(set) var searching = false

    @ObservationIgnored private var open: [Data: URL] = [:]
    @ObservationIgnored private var looked: Set<String> = []
    @ObservationIgnored private var last: Task<Void, Never>?
    @ObservationIgnored private var beat = 0

    // MARK: Folders

    /// Folders with footage the person let the window into. Claude can't look around in them, its list is another one.
    private static let url = Folders.support.appendingPathComponent("footage-folders.json")
    static func own() -> [Folder] { (try? JSONDecoder().decode([Folder].self, from: Data(contentsOf: url))) ?? [] }
    private static func save(_ f: [Folder]) { if !Files.guest { try? JSONEncoder().encode(f).write(to: url, options: .atomic) } }

    /// When the app starts, before anything of a project is read.
    func begin() {
        openFolders()
        let disks = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            disks.addObserver(forName: n, object: nil, queue: .main) { _ in MainActor.assumeIsolated { Grants.shared.again() } }
        }
        // (a file may have been moved or deleted in the Finder meanwhile)
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { Grants.shared.look() } }
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in MainActor.assumeIsolated { Grants.shared.tick() } }
    }

    /// Opens the marks of all folders the person let the app into, those for Claude too. `afresh`: also those that are open
    /// (a disk came back, what was opened before belongs to the time before).
    func openFolders(afresh: Bool = false) {
        let claude = ClaudeLink.saved(), all = claude + Self.own(), was = open
        for f in all where afresh || open[f.mark] == nil {
            var stale = false
            guard let u = try? URL(resolvingBookmarkData: f.mark, options: [.withSecurityScope, .withoutUI, .withoutMounting], bookmarkDataIsStale: &stale), u.startAccessingSecurityScopedResource() else { open[f.mark] = nil; continue }
            open[f.mark] = u
            // the mark follows a folder that was renamed or moved, the links in it have to be told
            if !Files.guest, u.path != f.path || stale { renew(f, u) }
        }
        let marks = Set(all.map(\.mark))
        for (m, u) in was where afresh || !marks.contains(m) { u.stopAccessingSecurityScopedResource() }
        for m in was.keys where !marks.contains(m) { open[m] = nil }
    }
    /// The folder as it can be read now (nil: its disk isn't connected, or the mark is no good any more).
    func url(_ f: Folder) -> URL? { open[f.mark] }

    private func renew(_ f: Folder, _ u: URL) {
        guard let m = try? u.bookmarkData(options: .withSecurityScope) else { return }
        let new = Folder(path: u.path, mark: m)
        open[m] = u
        _ = u.startAccessingSecurityScopedResource()
        if f.path != u.path { Files.moved(from: f.path, to: u.path) }
        ClaudeLink.shared.renewed(f, new)
        Self.save(Self.own().map { $0.mark == f.mark ? new : $0 })
    }

    /// The person picked this folder for the window.
    private func keep(_ u: URL) {
        guard let m = try? u.bookmarkData(options: .withSecurityScope) else { return }
        let f = Folder(path: u.path, mark: m)
        // (one Claude was let into and whose mark is no good any more is mended as well)
        ClaudeLink.shared.renewed(f, f)
        Self.save(Self.own().filter { $0.path != f.path } + [f])
        openFolders()
    }

    /// Claude may not look into this folder any more. The videos made of what is in it still have to play.
    func dropped(_ f: Folder) {
        let left = ClaudeLink.saved() + Self.own()
        if Files.links().values.contains(where: { Reading.isIn($0, f.path) }), !left.contains(where: { $0.path == f.path || Reading.isIn(f.path, $0.path) }) { Self.save(Self.own() + [f]) }
        openFolders()
    }

    /// Folders or disks are others than before.
    func again() {
        openFolders(afresh: true)
        Files.reach(files, afresh: true)
        look()
    }

    // MARK: What can be read

    /// All of the open project's video can be read.
    func isWhole(_ s: Session) -> Bool { bad.isEmpty || !s.p.neededFiles.contains { bad[$0] != nil } }

    /// Everything that is on the screen: the open project with its footage, or the videos of all projects.
    private var files: Set<String> {
        if let s = Desk.shared.session { return s.p.neededFiles.union(s.shots.map(\.file)).union(AtHand.shared.things.map(\.file)) }
        return Desk.shared.projects.reduce(into: []) { $0.formUnion($1.neededFiles) }
    }

    /// Now and then: what is new, and whether what couldn't be read is back.
    private func tick() {
        let all = files, poor = all.filter { bad[$0] != nil }, missed = Reading.missed.filter { all.contains($0.key) && bad[$0.key] == nil }.keys, new = all.subtracting(looked).union(poor).union(missed)
        guard !new.isEmpty, last == nil else { return }
        beat += 1
        if !poor.isEmpty, beat % 5 == 0 { openFolders(); Files.reach(poor, afresh: true) }
        look(new)
    }

    func look(_ some: Set<String>? = nil) { Task { await looks(some) } }

    /// Looks which of these files can be read (nil: all on the screen), one look after another.
    func looks(_ some: Set<String>? = nil) async {
        let before = last
        let t = Task {
            await before?.value
            let all = some ?? files, missed = Reading.missed
            let now = await Task.detached(priority: .userInitiated) {
                var out = Reading.bad(all)
                // there, and it didn't play before: perhaps it was only being copied then
                for f in all where out[f] == nil && missed[f] == .broken {
                    if await Reading.plays(AVURLAsset(url: Paths.mediaURL(f))) { Reading.miss(f, .fine) } else { out[f] = .broken }
                }
                return out
            }.value
            for f in all where now[f] == nil { Reading.miss(f, .fine) }
            looked.formUnion(all)
            took(all, now)
        }
        last = t
        await t.value
        if last == t { last = nil }
    }

    private func took(_ all: Set<String>, _ now: [String: Reading]) {
        let was = bad.filter { all.contains($0.key) }
        guard was != now else { return }
        withAnimation(.easeOut(duration: 0.2)) { bad = bad.filter { !all.contains($0.key) }.merging(now) { $1 } }
        let back = Set(was.keys).subtracting(now.keys), s = Desk.shared.session
        if !back.isEmpty {
            // everything that gave up on them starts over: pictures, sound, light copies, what is measured for Claude
            ThumbnailCache.shared.again(back)
            WaveformCache.shared.again(back)
            BeatCache.shared.again(back)
            Proxies.shared.again(back)
            s?.stage.files.forget(Set(back.map(Paths.mediaURL)))
            if let s { Preparing.again(s.shots.filter { back.contains($0.file) }); s.wantCopies() }
        }
        guard let s else { return }
        let used = s.p.neededFiles
        // the disk was pulled out while it plays: what is on it has nothing to play from
        if s.stage.playing, !used.isDisjoint(with: Set(now.keys).subtracting(was.keys)) { s.stage.pause() }
        if !used.isDisjoint(with: back.union(now.keys)) { s.stage.refresh() }
    }

    // MARK: What to do about it

    /// Footage that can't be read for one reason, put right by one thing the person does.
    struct Trouble: Identifiable, Equatable {
        var why: Reading, files: [String]
        /// The folder they are in (`locked`: the one to pick).
        var folder: String
        var id: String { "\(why)\(folder)" }
        var name: String { FileManager.default.displayName(atPath: folder) }
    }

    static func troubles(_ bad: [String: Reading]) -> [Trouble] {
        Reading.groups(bad).flatMap { g -> [Trouble] in
            let at = g.files.reduce(into: [String: String]()) { $0[$1] = Reading.plain(Reading.target($1).deletingLastPathComponent().path) }
            guard g.why == .locked else { return [Trouble(why: g.why, files: g.files, folder: Reading.roots(Set(at.values), one: true).first ?? "")] }
            let known = (ClaudeLink.shared.folders + own()).map { Reading.plain($0.path) }, dirs = Set(at.values)
            // (a folder the person let the app into once and whose mark is no good any more is the one to pick again)
            let top = dirs.reduce(into: [String: String]()) { o, d in o[d] = known.filter { $0 == d || Reading.isIn(d, $0) }.max { $0.count < $1.count } }
            let rest = Reading.roots(dirs.filter { top[$0] == nil })
            func root(_ d: String) -> String { top[d] ?? rest.filter { $0 == d || Reading.isIn(d, $0) }.max { $0.count < $1.count } ?? d }
            return Dictionary(grouping: g.files) { root(at[$0]!) }.sorted { $0.value.count == $1.value.count ? $0.key < $1.key : $0.value.count > $1.value.count }.map { Trouble(why: .locked, files: $0.value, folder: $0.key) }
        }
    }

    /// The system wants to see the folder picked: its own window opens right in it.
    func allow(_ t: Trouble) {
        let o = NSOpenPanel()
        (o.canChooseFiles, o.canChooseDirectories) = (false, true)
        o.directoryURL = URL(fileURLWithPath: t.folder, isDirectory: true)
        o.message = L("Allow the app to read the footage in \"\(t.name)\". It is enough to do it once.", "Povol appce číst záběry ve složce „\(t.name)“. Stačí to jednou.")
        o.prompt = L("Allow", "Povolit")
        guard o.runModal() == .OK, let u = o.url else { return }
        Task { await give(u, t) }
    }

    /// The footage lies somewhere else now: the folder it is in, or the one file.
    func find(_ t: Trouble) {
        let o = NSOpenPanel(), one = t.files.count == 1
        (o.canChooseFiles, o.canChooseDirectories) = (one, true)
        if one { o.allowedContentTypes = [.movie, .video, .image, .audio, .folder] }
        o.message = one ? L("Where is \"\(Files.name(t.files[0]))\" now? Pick it, or the folder it is in.", "Kde je teď „\(Files.name(t.files[0]))“? Vyber ten soubor, nebo složku, ve které je.")
            : L("In which folder is the footage now? The app finds the files in it by their names.", "Ve které složce jsou teď záběry? Appka si v ní soubory najde podle jména.")
        o.prompt = L("Choose", "Vybrat")
        guard o.runModal() == .OK, let u = o.url else { return }
        Task { await give(u, t) }
    }

    /// The person picked this folder (or the file itself) because of `t`: one pick puts right everything that is in it.
    func give(_ u: URL, _ t: Trouble) async {
        var dir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: u.path, isDirectory: &dir) else { return }
        if !dir.boolValue {
            do { try Files.relink(t.files[0], to: u) } catch { return Desk.shared.say(inWords(error), bad: true) }
            return await looks(Set(t.files))
        }
        keep(u)
        await looks()
        func left() -> [String] { t.files.filter { bad[$0] != nil } }
        if !left().isEmpty {
            searching = true
            let want = left().map { (file: $0, name: Reading.target($0).lastPathComponent, length: length($0)) }
            let found = await Task.detached(priority: .userInitiated) { await Self.search(u, want) }.value
            searching = false
            for (f, to) in found { Files.lead(f, to: to) }
            if !found.isEmpty { await looks() }
        }
        let rest = left()
        guard !rest.isEmpty else { return Desk.shared.say(L("The footage is back.", "Záběry jsou zpátky.")) }
        // (a folder that was of no use isn't kept, unless another video is made of what is in it)
        if rest.count == t.files.count, !Files.links().values.contains(where: { Reading.isIn($0, u.path) }) { Self.save(Self.own().filter { $0.path != u.path }); openFolders() }
        let n = Self.names(rest, 2)
        Desk.shared.say(rest.count == t.files.count ? L("The footage isn't in \"\(u.lastPathComponent)\". I am looking for \(n).", "Ve složce „\(u.lastPathComponent)“ ty záběry nejsou. Hledám \(n).")
            : L("Some of the footage isn't in \"\(u.lastPathComponent)\": \(n).", "Něco ve složce „\(u.lastPathComponent)“ není: \(n)."), bad: true)
    }

    private func length(_ f: String) -> Double? { Desk.shared.session?.shots.first { $0.file == f && $0.kind != .photo }?.length }

    /// The same files in another folder: by their names, and what is in them has to be the same.
    nonisolated private static func search(_ u: URL, _ want: [(file: String, name: String, length: Double?)]) async -> [(String, URL)] {
        let names = Set(want.map { $0.name.lowercased() })
        var there: [String: [URL]] = [:]
        let all = FileManager.default.enumerator(at: u, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants])
        while let f = all?.nextObject() as? URL { let n = f.lastPathComponent.lowercased(); if names.contains(n) { there[n, default: []].append(f) } }
        var out: [(String, URL)] = []
        for w in want {
            for f in there[w.name.lowercased()] ?? [] {
                // (a link Claude made is called after the print of the footage)
                if w.file.hasPrefix("f-") { guard (try? Footage.key(f)) == String((w.file as NSString).deletingPathExtension.dropFirst(2)) else { continue } }
                else if let l = w.length { guard let d = try? await AVURLAsset(url: f).load(.duration).seconds, abs(d - l) < 0.2 else { continue } }
                out.append((w.file, f))
                break
            }
        }
        return out
    }

    // MARK: In words

    static func names(_ files: [String], _ n: Int) -> String {
        let more = files.count - n, list = files.prefix(n).map(Files.name).joined(separator: ", ")
        return more <= 0 ? list : list + L(" and \(more) more", " a \(Tongue.count(more, ("", ""), ("další", "další", "dalších")))")
    }
    /// What is missing and why, for the export that didn't start.
    static func words(_ bad: [String: Reading]) -> String {
        L("The video wasn't made, some footage can't be read.", "Video se neudělalo, některé záběry nejde přečíst.") + Reading.groups(bad).map { "\n\($0.why.why): \(names($0.files, 6))." }.joined()
    }
}

extension Reading {
    var isAway: Bool { if case .away = self { true } else { false } }
    var icon: String {
        switch self {
        case .fine: "checkmark"
        case .locked: "lock.fill"
        case .away: "externaldrive.badge.xmark"
        case .gone: "questionmark.folder.fill"
        case .broken: "exclamationmark.triangle.fill"
        }
    }
}

/// What of the footage can't be read, and one button that puts it right. A strip under the top of the window: it doesn't
/// cover the work, the rest of the video goes on playing.
struct TroubleBar: View {
    let s: Session
    private var all: [Grants.Trouble] {
        let bad = Grants.shared.bad
        guard !bad.isEmpty else { return [] }
        let mine = s.p.neededFiles.union(s.shots.map(\.file))
        return Grants.troubles(bad.filter { mine.contains($0.key) })
    }
    /// Something in the video can still be played.
    private var plays: Bool { s.p.neededFiles.contains { Grants.shared.bad[$0] == nil } }
    var body: some View {
        VStack(spacing: 0) {
            ForEach(all.prefix(3)) { t in
                HStack(spacing: 11) {
                    Image(systemName: t.why.icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(Ink.warn).frame(width: 20)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(Self.what(t)).font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.text).lineLimit(1).truncationMode(.middle)
                        Text(Self.how(t) + (plays && (t.why == .locked || t.why.isAway) ? L(" The rest of the video plays.", " Zbytek videa hraje dál.") : "")).font(.small).foregroundStyle(Ink.soft).lineLimit(1).truncationMode(.tail)
                    }.help(Grants.names(t.files, 30) + "\n" + t.folder)
                    Spacer(minLength: 8)
                    switch t.why {
                    case .locked: Button(L("Allow the folder…", "Povolit složku…")) { Grants.shared.allow(t) }.buttonStyle(Main())
                    case .away: Button(L("Find elsewhere…", "Najít jinde…")) { Grants.shared.find(t) }.buttonStyle(Plain())
                    default: Button(L("Find…", "Najít…")) { Grants.shared.find(t) }.buttonStyle(Plain())
                    }
                }
                .disabled(Grants.shared.searching)
                .padding(.leading, 16).padding(.trailing, 14).frame(height: 46)
                .background(Ink.warn.opacity(0.13))
                .overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1) }
                .accessibilityElement(children: .contain)
            }
        }
    }

    private static func shots(_ n: Int) -> String { Tongue.count(n, ("shot", "shots"), ("záběr", "záběry", "záběrů")) }

    static func what(_ t: Grants.Trouble) -> String {
        let n = t.files.count, one = n == 1 ? Files.name(t.files[0]) : ""
        switch t.why {
        case .locked:
            return n == 1 ? L("The app isn't allowed to read \"\(one)\" in the folder \"\(t.name)\"", "Appka nemá povolené číst záběr „\(one)“ ve složce „\(t.name)“")
                : L("The app isn't allowed to read \(shots(n)) in the folder \"\(t.name)\"", "Appka nemá povolené číst \(shots(n)) ve složce „\(t.name)“")
        case .away(let d):
            return n == 1 ? L("The disk \"\(d)\" isn't connected, \"\(one)\" is on it", "Disk „\(d)“ není připojený, je na něm záběr „\(one)“")
                : L("The disk \"\(d)\" isn't connected, \(shots(n)) are on it", "Disk „\(d)“ není připojený, \((2...4).contains(n) ? "jsou" : "je") na něm \(shots(n))")
        case .gone:
            return n == 1 ? L("\"\(one)\" isn't where it was", "Záběr „\(one)“ není tam, kde byl")
                : L("\(shots(n)) aren't where they were", "\(shots(n)) \((2...4).contains(n) ? "nejsou" : "není") tam, kde \((2...4).contains(n) ? "byly" : "bylo")")
        case .broken:
            return n == 1 ? L("\"\(one)\" can't be played", "Záběr „\(one)“ nejde přehrát") : L("\(shots(n)) can't be played", "\(shots(n)) nejde přehrát")
        case .fine: return ""
        }
    }
    static func how(_ t: Grants.Trouble) -> String {
        switch t.why {
        case .locked: L("Pick the folder once and the app remembers it.", "Vyber tu složku jednou, appka si to zapamatuje.")
        case .away: L("Connect it and the picture comes back by itself.", "Připoj ho a obraz se sám vrátí.")
        case .gone: t.files.count == 1 ? L("It was moved, renamed or deleted. If you still have it, show the app where it is.", "Nejspíš je přesunutý, přejmenovaný nebo smazaný. Jestli ho máš, ukaž appce, kde je.")
            : L("They were moved, renamed or deleted. If you still have them, show the app the folder they are in.", "Nejspíš jsou přesunuté, přejmenované nebo smazané. Jestli je máš, ukaž appce složku, kde jsou.")
        case .broken: L("The file is there, but it is damaged or it isn't a video. You can pick another copy of it.", "Soubor tam je, ale je poškozený nebo to není video. Můžeš vybrat jinou jeho kopii.")
        case .fine: ""
        }
    }
}
