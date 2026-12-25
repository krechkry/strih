import AppKit
import SwiftUI
@testable import Bombocut

/// What the app keeps on the disk, with a way to delete what it can make again.
struct StoragePage: View {
    let desk: Desk
    @ObservedObject private var speech = SpeechModels.shared
    @ObservedObject private var voices = VoicesModel.shared
    @ObservedObject private var clean = VoiceRestoreModel.shared
    @State private var sizes: [Room: Int64] = [:]

    enum Room: CaseIterable {
        case copies, sounds, pictures, footage, projects
        @MainActor var folders: [URL] {
            let c = { (n: String) in Folders.caches.appendingPathComponent(n, isDirectory: true) }
            return switch self {
            case .copies: [Proxies.folder]
            case .sounds: [SpeechCleanup.folder]
            case .pictures: [c("Thumbs"), c("Waveforms"), c("Beats"), c("posters")]
            case .footage: [Paths.media]
            case .projects: [Paths.projects, Desk.shared.store.root]
            }
        }
        var title: String {
            switch self {
            case .copies: L("Light copies of footage", "Lehké kopie záběrů")
            case .sounds: L("Cleaned sounds and sounds with effects", "Vyčištěné zvuky a zvuky s efekty")
            case .pictures: L("Thumbnails and sound waves", "Náhledy a zvukové vlny")
            case .footage: L("Footage in your projects", "Záběry v projektech")
            case .projects: L("Projects with their steps back", "Projekty i s kroky zpět")
            }
        }
        var note: String {
            switch self {
            case .copies: L("Big footage plays smoothly from them. Without them it is stuttering for a while, then they are made again.", "Velké záběry z nich hrajou plynule. Bez nich to chvíli zaseká, pak se udělají znovu.")
            case .sounds: L("They are made again when a project needs them.", "Udělají se znovu, až je projekt bude potřebovat.")
            case .pictures: L("They draw themselves again.", "Nakreslí se znovu samy.")
            case .footage: L("Copies the app made for itself. They go with their project. Footage that is only linked isn't here.", "Kopie, které si appka udělala. Zmizí se svým projektem. Záběry, které jsou jen propojené, tu nejsou.")
            case .projects: ""
            }
        }
        var goes: Bool { self == .copies || self == .sounds || self == .pictures }
        nonisolated static func size(_ d: URL) -> Int64 {
            guard let e = FileManager.default.enumerator(at: d, includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey]) else { return 0 }
            var sum: Int64 = 0
            for case let u as URL in e {
                let v = try? u.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey])
                if v?.isRegularFile == true { sum += Int64(v?.totalFileAllocatedSize ?? 0) }
            }
            return sum
        }
    }

    private func count() async {
        for r in Room.allCases {
            let folders = r.folders
            sizes[r] = await Task.detached(priority: .utility) { folders.reduce(0) { $0 + Room.size($1) } }.value
        }
    }
    private func said(_ n: Int64?) -> String { n.map { $0 < 100_000 ? L("nothing", "nic") : ExportCard.size(Double($0)) } ?? "…" }

    private func ask(_ what: String, _ note: String) -> Bool {
        let a = NSAlert()
        (a.messageText, a.informativeText) = (L("Delete \(what)?", "Smazat \(what)?"), note)
        a.addButton(withTitle: L("Delete", "Smazat")).hasDestructiveAction = true
        a.addButton(withTitle: L("Cancel", "Zrušit"))
        return SelfDrive.asked(a) ?? (a.runModal() == .alertFirstButtonReturn)
    }
    private func empty(_ r: Room) {
        guard ask(r.title.prefix(1).lowercased() + r.title.dropFirst(), r.note) else { return }
        let folders = r.folders
        Task {
            await Task.detached(priority: .userInitiated) { for d in folders { for u in Folders.children(of: d) { try? FileManager.default.removeItem(at: u) } } }.value
            if let s = desk.session { s.stage.refresh(); s.wantCopies() }
            await count()
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(L("Bombocut takes", "Bombocut zabírá")).font(.body13).foregroundStyle(Ink.soft)
                Text(sizes.count < Room.allCases.count ? "…" : ExportCard.size(Double(sizes.values.reduce(0, +)))).font(.system(size: 20, weight: .bold).monospacedDigit()).foregroundStyle(Ink.text)
                if let free = Exporter.freeSpace() { Text(L("\(ExportCard.size(Double(free))) free on the disk", "na disku je volných \(ExportCard.size(Double(free)))")).font(.small).foregroundStyle(Ink.faint) }
            }.padding(.bottom, 6)
            ForEach(Room.allCases, id: \.self) { r in
                SettingsCard.row(r.title, r.note.isEmpty ? nil : r.note) {
                    Text(said(sizes[r])).font(.body13.monospacedDigit()).foregroundStyle(Ink.soft)
                    if r.goes { Button(L("Delete", "Smazat")) { empty(r) }.buttonStyle(Plain()).disabled((sizes[r] ?? 0) < 100_000) }
                }
            }
            SettingsCard.row(L("What was downloaded", "Stažené modely"), L("Captions from speech, telling voices apart, enhanced voice. They work without the internet.", "Titulky z řeči, kdo mluví a vylepšený hlas. Fungují bez internetu.")) {
                VStack(alignment: .trailing, spacing: 6) {
                    model(L("Captions", "Titulky"), "650 MB", speech.isReady(.parakeet)) { speech.delete(.parakeet) }
                    model(L("Voices", "Hlasy"), VoicesModel.size, voices.state == .ready) { voices.delete() }
                    model(L("Enhanced voice", "Vylepšený hlas"), VoiceRestore.sizeLabel, clean.isReady) { VoiceRestore.remove(); clean.refresh() }
                }
            }
            Text(L("Your original files are never touched.", "Tvoje původní soubory zůstanou vždycky, jak jsou.")).font(.small).foregroundStyle(Ink.faint).padding(.top, 14)
        }.task { await count() }
    }
    @ViewBuilder private func model(_ name: String, _ size: String, _ here: Bool, _ delete: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Text(name).font(.small).foregroundStyle(Ink.soft)
            if here { Button(L("Delete (\(size))", "Smazat (\(size))")) { if ask(name.lowercased(), L("It can be downloaded again.", "Dá se stáhnout znovu.")) { delete() } }.buttonStyle(Plain()) }
            else { Text(L("not downloaded", "není stažený")).font(.small).foregroundStyle(Ink.faint) }
        }
    }
}

/// How new things begin, the same settings as on the iPhone.
struct BeginningsRows: View {
    @State private var photo = Defaults.stillLength
    @State private var text = Defaults.layerLength
    @State private var cut = Defaults.transitionLength
    @State private var pitch = Defaults.keepPitch
    @State private var stick = Defaults.stickSpeedCurve

    var body: some View {
        SettingsCard.row(L("Length of new things", "Délka nových věcí"), L("How long a new transition, a photo and a text or picture last.", "Jak dlouhý je nový přechod, fotka a text nebo obrázek.")) {
            step(L("Transition", "Přechod"), cut, 0.1...2, 0.1) { cut = $0; Defaults.transitionLength = $0 }
            step(L("Photo", "Fotka"), photo, 0.5...10, 0.5) { photo = $0; Defaults.stillLength = $0 }
            step(L("Text", "Text"), text, 0.5...10, 0.5) { text = $0; Defaults.layerLength = $0 }
        }
        SettingsCard.row(L("Speed of new clips", "Rychlost nových klipů")) {
            VStack(alignment: .leading, spacing: 7) {
                Tick(title: L("Voices keep their pitch", "Hlasy si nechají výšku"), on: Binding { pitch } set: { pitch = $0; Defaults.keepPitch = $0 })
                Tick(title: L("A curve stays on its frames when trimmed", "Křivka při zkrácení drží na svých snímcích"), on: Binding { stick } set: { stick = $0; Defaults.stickSpeedCurve = $0 })
            }
        }
    }
    private func step(_ name: String, _ v: Double, _ r: ClosedRange<Double>, _ by: Double, _ set: @escaping (Double) -> Void) -> some View {
        VStack(spacing: 3) {
            Text(name).font(.small).foregroundStyle(Ink.soft)
            HStack(spacing: 2) {
                Button { set(max(r.lowerBound, ((v - by) / by).rounded() * by)) } label: { Image(systemName: "minus").font(.system(size: 10, weight: .bold)).frame(width: 16, height: 20) }.buttonStyle(.plain).disabled(v <= r.lowerBound + 1e-6).accessibilityLabel(name + ", " + L("shorter", "kratší"))
                Text(String(format: "%.1f s", locale: Locale(identifier: Tongue.czech ? "cs" : "en"), v)).font(.system(size: 12).monospacedDigit()).frame(width: 38)
                Button { set(min(r.upperBound, ((v + by) / by).rounded() * by)) } label: { Image(systemName: "plus").font(.system(size: 10, weight: .bold)).frame(width: 16, height: 20) }.buttonStyle(.plain).disabled(v >= r.upperBound - 1e-6).accessibilityLabel(name + ", " + L("longer", "delší"))
            }.padding(.horizontal, 4).background(RoundedRectangle(cornerRadius: 6).fill(Ink.control)).overlay(RoundedRectangle(cornerRadius: 6).stroke(Ink.line))
        }
    }
}

/// Ways to the people who make it.
enum Contact {
    static let privacy = URL(string: "https://krechkry.github.io/strih/privacy.html")!
    /// What helps to find a bug is at the end of the mail, where the person sees it and can delete it.
    @MainActor static func write() {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        var c = URLComponents()
        (c.scheme, c.path) = ("mailto", "bombocut.support@gmail.com")
        c.queryItems = [URLQueryItem(name: "subject", value: "Bombocut Mac"), URLQueryItem(name: "body", value: "\n\n\n---\n\(SettingsCard.version), macOS \(v.majorVersion).\(v.minorVersion).\(v.patchVersion)")]
        if let u = c.url { NSWorkspace.shared.open(u) }
    }
}
