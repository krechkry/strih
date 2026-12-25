import AppKit
import SwiftUI
import UniformTypeIdentifiers
@testable import Bombocut

/// A project as one file (.bbc), the same one the iPhone and Android make and open: the edit with all its footage,
/// fonts and LUTs.
@MainActor @Observable
final class ProjectFiles {
    static let shared = ProjectFiles()
    enum Work: Equatable { case opening, saving(Int) }
    private(set) var work: Work?
    private(set) var part = 0.0
    @ObservationIgnored private var progress = Progress()

    var title: String {
        switch work {
        case .saving(let n) where n > 1: L("Saving \(n) projects as files", "Ukládám \(n) projekty jako soubory")
        case .saving: L("Saving the project as a file", "Ukládám projekt jako soubor")
        default: L("Opening the project", "Otevírám projekt")
        }
    }
    func stop() { progress.cancel() }

    static let type = UTType(filenameExtension: ProjectFile.ext) ?? .data
    nonisolated static func isOne(_ u: URL) -> Bool { ProjectFile.isProjectFile(u) }

    private func run(_ w: Work, _ go: @escaping (Progress) async throws -> Void) {
        guard work == nil else { return Desk.shared.say(L("Another project is just being opened or saved.", "Zrovna se otevírá nebo ukládá jiný projekt."), bad: true) }
        let p = Progress(totalUnitCount: 1000)
        (work, part, progress) = (w, 0, p)
        let look = Task { while !Task.isCancelled { part = p.fractionCompleted; try? await Task.sleep(for: .milliseconds(120)) } }
        Task {
            defer { look.cancel(); work = nil }
            do { try await go(p) } catch { if !p.isCancelled { Desk.shared.say(inWords(error), bad: true) } }
        }
    }

    // MARK: Out

    /// One asks for its name and place, more of them for a folder.
    func save(_ some: [Project]) {
        guard let first = some.first, whole(some) else { return }
        if some.count == 1 {
            let o = NSSavePanel()
            o.allowedContentTypes = [Self.type]
            o.nameFieldStringValue = ProjectFile.fileName(first.name) + "." + ProjectFile.ext
            o.message = L("The edit with all its footage in one file, \(Self.said(some)). The iPhone and another Mac open it.", "Střih se všemi záběry v jednom souboru, \(Self.said(some)). Otevře ho iPhone i jiný Mac.")
            o.prompt = L("Save", "Uložit")
            guard o.runModal() == .OK, let u = o.url else { return }
            save(first, to: u)
        } else {
            let o = NSOpenPanel()
            (o.canChooseFiles, o.canChooseDirectories, o.canCreateDirectories) = (false, true, true)
            o.message = L("Each project as one file with all its footage, \(Self.said(some)) together.", "Každý projekt jako jeden soubor se všemi záběry, dohromady \(Self.said(some)).")
            o.prompt = L("Save here", "Ukládat sem")
            guard o.runModal() == .OK, let u = o.url else { return }
            run(.saving(some.count)) { p in
                var made: [URL] = []
                for (k, x) in some.enumerated() {
                    let step = Progress(totalUnitCount: 1, parent: p, pendingUnitCount: Int64(1000 / some.count))
                    if case .saving = self.work { self.work = .saving(some.count - k) }
                    made.append(try await Task.detached(priority: .userInitiated) { try ProjectFile.pack(x, into: u, progress: step) }.value)
                }
                NSWorkspace.shared.activateFileViewerSelecting(made)
            }
        }
    }
    func save(_ x: Project, to u: URL) {
        run(.saving(1)) { p in
            try await Task.detached(priority: .userInitiated) {
                let fm = FileManager.default
                // (written beside its place and moved there whole)
                let room = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: u, create: true)
                defer { try? fm.removeItem(at: room) }
                let made = try ProjectFile.pack(x, into: room, name: "project", progress: p)
                if fm.fileExists(atPath: u.path) { _ = try fm.replaceItemAt(u, withItemAt: made) } else { try fm.moveItem(at: made, to: u) }
            }.value
            Desk.shared.say(L("Saved: \(u.lastPathComponent)", "Uloženo: \(u.lastPathComponent)"))
        }
    }
    /// Footage that can't be read now wouldn't be in the file: the person says whether to save it all the same.
    private func whole(_ some: [Project]) -> Bool {
        let bad = Reading.bad(some.reduce(into: Set<String>()) { $0.formUnion($1.neededFiles) })
        guard !bad.isEmpty else { return true }
        let a = NSAlert()
        a.messageText = L("Some footage won't be in the file", "Některé záběry v souboru nebudou")
        a.informativeText = Reading.groups(bad).map { "\($0.why.why): \(Grants.names($0.files, 6))." }.joined(separator: "\n")
        a.addButton(withTitle: L("Cancel", "Zrušit"))
        a.addButton(withTitle: L("Save without it", "Uložit bez nich"))
        return SelfDrive.asked(a) ?? (a.runModal() == .alertSecondButtonReturn)
    }
    private static func said(_ some: [Project]) -> String { ExportCard.size(some.reduce(0.0) { $0 + Double(ProjectFile.contents(of: $1).bytes) }) }

    // MARK: In

    func choose() {
        let o = NSOpenPanel()
        o.allowsMultipleSelection = true
        o.allowedContentTypes = [Self.type, UTType(filenameExtension: "bombocut") ?? Self.type]
        o.message = L("A project saved as a file (.bbc) on the iPhone, Android or a Mac.", "Projekt uložený jako soubor (.bbc) z iPhonu, Androidu nebo Macu.")
        o.prompt = L("Open", "Otevřít")
        if o.runModal() == .OK { open(o.urls) }
    }

    /// Each becomes a project of its own here. A single one is opened right away.
    func open(_ urls: [URL]) {
        let urls = urls.filter(Self.isOne)
        guard !urls.isEmpty else { return }
        // (the drawing reads one project at a time: another one now would get into the video that is being made)
        if Desk.shared.session?.export?.running == true { return Desk.shared.say(L("Wait until the video is finished, then open the project.", "Počkej, až se video dodělá, a pak projekt otevři."), bad: true) }
        run(.opening) { p in
            var last: Project?, notes: [String] = []
            for u in urls {
                let step = Progress(totalUnitCount: 1, parent: p, pendingUnitCount: Int64(1000 / urls.count))
                let (x, note) = try await self.take(u, step)
                last = x
                if let note { notes.append(note) }
            }
            let desk = Desk.shared
            if !notes.isEmpty { desk.say(notes.joined(separator: "\n"), bad: true) }
            if urls.count == 1, let last { desk.session == nil ? desk.open(last.id) : desk.swap(to: last.id) } else {
                if desk.session != nil { desk.goHome() }
                desk.refresh()
            }
        }
    }

    private func take(_ u: URL, _ p: Progress) async throws -> (Project, String?) {
        let scoped = u.startAccessingSecurityScopedResource()
        defer { if scoped { u.stopAccessingSecurityScopedResource() } }
        let got = try await Task.detached(priority: .userInitiated) { try ProjectFile.unpack(u, progress: p) }.value
        defer { try? FileManager.default.removeItem(at: got.temp) }
        if !got.fonts.isEmpty { FontLibrary.shared.add(got.fonts) }
        var x = got.project
        var note: String?
        if !got.reversed.isEmpty {
            let failed = await ProjectFile.remakeReversed(got.reversed, progress: Progress())
            if failed > 0 { note = L("\(x.name): \(failed) reversed clips couldn't be made again.", "\(x.name): \(failed) klipů pozpátku se nepodařilo udělat znovu.") }
        }
        // a light file: its videos stayed in the iCloud Photos of the phone
        let away = got.photos.filter { !FileManager.default.fileExists(atPath: Paths.mediaURL($0.file).path) }
        if !away.isEmpty {
            // (it still says which they are, so a phone gets them when the project goes back)
            ProjectFile.settle(&x, refs: got.photos, back: ProjectFile.PhotosBack())
            note = L("\(x.name) came without \(away.count) videos, they are only in Photos on the iPhone. Share it from there again and pick Everything.", "\(x.name) přišel bez \(away.count) videí, jsou jen ve Fotkách v iPhonu. Sdílej ho odtamtud znovu a vyber Všechno.")
        }
        if got.fromAndroid, !x.isSealed { x = await AndroidGifs.moving(x) }
        let desk = Desk.shared
        // already here: a copy, a project of its own
        if desk.store.projects().contains(where: { $0.id == x.id }) { x.id = UUID() }
        x.modified = Date()
        try desk.store.add(ProjectDoc(x))
        return (x, note)
    }
}

struct ProjectFilesCard: View {
    let f = ProjectFiles.shared
    var body: some View {
        Card(width: 380) {
            VStack(alignment: .leading, spacing: 12) {
                Text(f.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Ink.text)
                Bar(part: f.part)
                HStack {
                    Text("\(Int(f.part * 100)) %").font(.small.monospacedDigit()).foregroundStyle(Ink.soft)
                    Spacer()
                    Button(L("Stop", "Zastavit")) { f.stop() }.buttonStyle(Plain())
                }
            }.padding(24)
        }
    }
}
