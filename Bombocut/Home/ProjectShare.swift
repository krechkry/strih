import SwiftUI
import UIKit
import Photos

/// .bbc files opened from outside (Files, AirDrop, Mail…), waiting for Home to add them.
/// Kept here so a file opened while onboarding or the paywall shows isn't lost.
@MainActor
final class ProjectInbox: ObservableObject {
    static let shared = ProjectInbox()
    @Published var pending: [URL] = []

    func receive(_ url: URL) {
        guard ProjectFile.isProjectFile(url) else { return }
        pending.append(url)
    }
}

/// Packing projects to share them and adding the ones opened, with the progress card on Home.
@MainActor
final class ProjectTransfer: ObservableObject {
    enum Job { case packing(Int), downloading, adding, photos, reversing }

    @Published private(set) var job: Job?
    @Published private(set) var fraction: Double = 0
    @Published var error: (title: String, message: String)?
    /// The last project added: offered to open.
    @Published var added: Project?
    /// Projects waiting for the Everything / Light choice before they're packed.
    @Published var asking: [Project]?
    /// Said with it: clips that didn't come back from iCloud Photos.
    @Published private(set) var addedNote: String?
    /// Cancel goes here; `shown` is what the bar follows (a phase can have its own).
    private var progress: Progress?
    private var shown: Progress?

    /// Shared files live here until the share sheet closes (and anything left goes on the next share).
    private static var outbox: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("Shared projects", isDirectory: true)
    }

    func cancel() { progress?.cancel() }

    /// Share: asks Everything or Light first.
    func ask(_ projects: [Project]) {
        guard job == nil, !projects.isEmpty else { return }
        asking = projects
    }

    /// Packs the projects, one file each, then opens the share sheet with all of them.
    /// Light: videos that are in iCloud Photos stay out (only for the same Apple ID).
    func share(_ projects: [Project], light: Bool = false) {
        guard job == nil, !projects.isEmpty else { return }
        let folder = Self.outbox
        try? FileManager.default.removeItem(at: folder)
        let p = Progress(totalUnitCount: Int64(projects.count) * 1000)
        start(.packing(projects.count), p)
        Task {
            do {
                var urls: [URL] = []
                for project in projects {
                    let step = Progress(totalUnitCount: 1, parent: p, pendingUnitCount: 1000)
                    let url = try await Task.detached(priority: .userInitiated) {
                        try ProjectFile.pack(project, into: folder, light: light, progress: step)
                    }.value
                    urls.append(url)
                }
                finish()
                ShareSheet.present(urls) { try? FileManager.default.removeItem(at: folder) }
            } catch {
                finish()
                try? FileManager.default.removeItem(at: folder)
                if !p.isCancelled { self.error = (loc("Sharing failed"), error.localizedDescription) }
            }
        }
    }

    /// Adds .bbc files as projects (each one a new project, a copy if it's already there).
    func add(_ urls: [URL], to store: ProjectStore) {
        guard !urls.isEmpty else { return }
        // another one is still being added or packed: these come right after it (they used to be forgotten)
        guard job == nil else { waiting.append((urls, store)); return }
        let p = Progress(totalUnitCount: Int64(urls.count) * 1000)
        start(.adding, p)
        Task {
            var last: Project?
            var notes: [String] = []
            var failures: [String] = []
            for url in urls {
                let step = Progress(totalUnitCount: 1, parent: p, pendingUnitCount: 1000)
                do {
                    let (project, note) = try await addOne(url, store, step)
                    last = project
                    if let note { notes.append(note) }
                } catch {
                    if p.isCancelled { break }
                    failures.append(url.deletingPathExtension().lastPathComponent + ": " + error.localizedDescription)
                }
            }
            finish()
            if !failures.isEmpty {
                self.error = (loc("Couldn't add the project"), failures.joined(separator: "\n"))
            } else if let last, !p.isCancelled {
                addedNote = notes.isEmpty ? nil : notes.joined(separator: "\n")
                added = last
            }
        }
    }

    private func addOne(_ url: URL, _ store: ProjectStore, _ step: Progress) async throws -> (Project, String?) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
            // a copy iOS put in Documents/Inbox for us: it's in the project now
            if url.path.contains("/Documents/Inbox/") { try? FileManager.default.removeItem(at: url) }
        }
        // a backup in iCloud Drive that isn't on this device yet
        if FileManager.default.isUbiquitousItem(at: url) {
            job = .downloading
            try await CloudBackup.download(url, progress: step)
            job = .adding
        }
        let got = try await Task.detached(priority: .userInitiated) {
            try ProjectFile.unpack(url, progress: step)
        }.value
        defer { try? FileManager.default.removeItem(at: got.temp) }
        if !got.fonts.isEmpty { FontLibrary.shared.add(got.fonts) }
        var project = got.project

        // a light file: its videos come back from iCloud Photos (what doesn't come yet is tried again later)
        var note: String?
        if !got.photos.isEmpty {
            let phase = Progress(totalUnitCount: 1, parent: step, pendingUnitCount: 0)
            job = .photos
            shown = phase
            let back = await ProjectFile.restorePhotos(got.photos, progress: phase)
            ProjectFile.settle(&project, refs: [], back: back)
            shown = progress
            job = .adding
            var lines: [String] = []
            if !back.missing.isEmpty {
                lines.append(String(format: loc("Clips that aren't in iCloud Photos on this device yet: %lld."), back.missing.count))
                lines.append(Self.missingHint(back.access))
            }
            if back.changed > 0 { lines.append(String(format: loc("Clips edited in Photos since, check them: %lld."), back.changed)) }
            if !lines.isEmpty { note = project.name + ": " + lines.joined(separator: " ") }
        }

        // reversed clips travel as a recipe: made again from their original, now that it's here
        if !got.reversed.isEmpty {
            let phase = Progress(totalUnitCount: 1, parent: step, pendingUnitCount: 0)
            job = .reversing
            shown = phase
            let failed = await ProjectFile.remakeReversed(got.reversed, progress: phase)
            shown = progress
            job = .adding
            if failed > 0 {
                let line = String(format: loc("Reversed clips that couldn't be made again: %lld."), failed)
                note = (note.map { $0 + " " } ?? project.name + ": ") + line
            }
        }

        // stickers and GIFs that move on Android are pictures there: made into this app's looping GIF layers
        // (one that only opens to look at stays as it came)
        if got.fromAndroid, !project.isSealed { project = await AndroidGifs.moving(project) }

        if store.projects.contains(where: { $0.id == project.id }) {
            // already here: added as a copy, a project of its own
            project.id = UUID()
            project.modified = Date()
        } else {
            project.modified = Date()
        }
        // (said "in your projects now" also when there was no room to write it)
        guard store.save(project, orNothing: true) else { throw ProjectFile.Failure.noSpace(50_000_000) }
        return (project, note)
    }

    /// What to do about clips that didn't come from iCloud Photos, by the Photos access BOMBOCUT has.
    static func missingHint(_ access: PHAuthorizationStatus) -> String {
        switch access {
        case .limited:
            return loc("BOMBOCUT sees only some of your photos: allow full access in Settings > BOMBOCUT > Photos.")
        case .denied, .restricted, .notDetermined:
            return loc("Allow BOMBOCUT to use your photos in Settings > BOMBOCUT > Photos.")
        default:
            return loc("They come back by themselves once iCloud Photos has them on this device (Settings > Photos > iCloud Photos). Until then the project plays without them.")
        }
    }

    private func start(_ j: Job, _ p: Progress) {
        progress = p
        shown = p
        fraction = 0
        job = j
        Task { [weak self] in
            while let self, self.job != nil, let p = self.shown {
                self.fraction = p.fractionCompleted
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
        }
    }

    private var waiting: [(urls: [URL], store: ProjectStore)] = []

    private func finish() {
        job = nil
        progress = nil
        shown = nil
        guard !waiting.isEmpty else { return }
        let next = waiting.removeFirst()
        add(next.urls, to: next.store)
    }

    var title: String {
        switch job {
        case .packing(let n): return loc(n == 1 ? "Packing your project…" : "Packing your projects…")
        case .downloading: return loc("Downloading from iCloud…")
        case .adding: return loc("Adding the project…")
        case .photos: return loc("Getting clips from iCloud Photos…")
        case .reversing: return loc("Reversing clips again…")
        case nil: return ""
        }
    }
}

/// The system share sheet, put up over whatever shows (on iPad it floats in the middle).
@MainActor
enum ShareSheet {
    static func present(_ urls: [URL], done: @escaping () -> Void) {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        guard var top = scene?.keyWindow?.rootViewController else { done(); return }
        while let next = top.presentedViewController { top = next }
        let vc = UIActivityViewController(activityItems: urls, applicationActivities: nil)
        vc.completionWithItemsHandler = { _, _, _, _ in done() }
        if let pop = vc.popoverPresentationController {
            pop.sourceView = top.view
            pop.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
            pop.permittedArrowDirections = []
        }
        top.present(vc, animated: true)
    }
}

/// The progress card, the alerts, and files arriving from outside.
struct ProjectTransferLayer: ViewModifier {
    @ObservedObject var transfer: ProjectTransfer
    @ObservedObject private var inbox = ProjectInbox.shared
    let store: ProjectStore
    let open: (Project) -> Void

    init(transfer: ProjectTransfer, store: ProjectStore, open: @escaping (Project) -> Void) {
        self.transfer = transfer
        self.store = store
        self.open = open
    }

    func body(content: Content) -> some View {
        content
            .overlay { if transfer.job != nil { card } }
            .onAppear {
                takeInbox()
                // projects changed since their last iCloud backup (also right after the editor closes)
                CloudBackup.shared.backUpSoon(store)
            }
            .confirmationDialog("Share project", isPresented: askShown, titleVisibility: .visible, presenting: transfer.asking) { ps in
                Button("Everything") { transfer.share(ps) }
                Button("Light, for your Apple ID") { transfer.share(ps, light: true) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("Everything packs all the clips, so the file opens anywhere. Light leaves out the videos that are in your iCloud Photos: they come back from there, so it only opens fully with your Apple ID.")
            }
            .onChange(of: inbox.pending) { _, _ in takeInbox() }
            .alert(transfer.error?.title ?? "", isPresented: errorShown) {
                Button("OK", role: .cancel) {}
            } message: { Text(verbatim: transfer.error?.message ?? "") }
            .alert("Project added", isPresented: addedShown, presenting: transfer.added) { p in
                Button("Open") { open(p) }
                Button("OK", role: .cancel) {}
            } message: { p in
                if let note = transfer.addedNote {
                    Text(verbatim: String(format: loc("“%@” is in your projects now."), p.name) + "\n\n" + note)
                } else if p.missingFiles > 0 {
                    Text(verbatim: String(format: loc("“%@” is in your projects now."), p.name))
                } else {
                    Text(verbatim: String(format: loc("“%@” is in your projects now, with all its clips."), p.name))
                }
            }
    }

    private var errorShown: Binding<Bool> {
        Binding(get: { transfer.error != nil }, set: { if !$0 { transfer.error = nil } })
    }

    private var askShown: Binding<Bool> {
        Binding(get: { transfer.asking != nil }, set: { if !$0 { transfer.asking = nil } })
    }

    private var addedShown: Binding<Bool> {
        Binding(get: { transfer.added != nil }, set: { if !$0 { transfer.added = nil } })
    }

    private func takeInbox() {
        guard !inbox.pending.isEmpty else { return }
        let urls = inbox.pending
        inbox.pending = []
        transfer.add(urls, to: store)
    }

    private var card: some View {
        ZStack {
            Color.black.opacity(0.45).ignoresSafeArea()
            VStack(spacing: 14) {
                Text(verbatim: transfer.title).font(.headline)
                ProgressView(value: transfer.fraction).tint(Theme.accent)
                Text(verbatim: "\(Int(transfer.fraction * 100)) %")
                    .font(.footnote.weight(.semibold).monospacedDigit()).foregroundStyle(Theme.muted)
                Button { transfer.cancel() } label: {
                    Text("Cancel")
                        .font(.subheadline.weight(.bold)).foregroundStyle(.white)
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .padding(.horizontal, 18).frame(height: 40)
                        .background(Theme.panel2, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(22)
            .frame(maxWidth: 320)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18))
            .padding(24)
        }
    }
}
