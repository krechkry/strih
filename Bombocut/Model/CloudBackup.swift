import Foundation
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Settings > iCloud > Sync projects (off until the user turns it on): every project on all the user's devices
/// with the same Apple ID, through the app's own iCloud container. It's the user's own iCloud: nothing goes to us.
///
/// In the container (`iCloud.cz.krechler.bombocut`, all outside Documents, so nothing shows in Files):
///   Projects/<id>.json      one note per project (`Note`): the edit itself, which change it is, the device that
///                           made it, the media / fonts / LUTs it needs, or that it was deleted everywhere
///   ProjectMedia/<file>     every clip, picture and sound a synced project uses, ONCE: the key is the file's name
///                           in the app's Media folder (files there never change after they're added, and their
///                           names travel with the project), so the same name is the same file on every device
///   ProjectMedia/Fonts/, ProjectMedia/LUTs/   imported fonts and LUTs projects use, once each
/// Reversed clips never go up: they're remade from their source (`ProjectFile.reversedClips`).
///
/// Up: a changed project goes up 20 s after its last change, right away when the editor closes, when the app goes
/// to the background and after an export. Media it needs that iCloud doesn't have yet goes first (cloned, so no
/// extra space here), then the note. An edit only sends the note (a few KB).
/// Down: at launch, back in the app and whenever iCloud brings something: a project that isn't here or is newer
/// comes down with every file it needs; it shows on Home as "Downloading 3 of 14" (`incoming`) and becomes a
/// project only once it's complete (a replaced one stays as it was until then). A project open in the editor is
/// never swapped. Both devices changed it since the last sync: this device keeps its version, the other one is
/// added next to it as "Name (iPad, 17. 11. 10:43)" (when it was changed there). Nothing is lost.
/// Both sent it while offline: iCloud keeps one version and puts the other aside (`AsideVersions`). The one put
/// aside is saved as a project of its own the same way, and only then may iCloud forget it. A note also says which
/// changes it was made on top of (`history`), so a device whose change isn't among them saves its own version
/// first. The deciding itself is in `SyncRules`.
/// Newer versions: a note says what a device has to know (`format`, `needs`, see ProjectFormat). One this version
/// doesn't understand is never written or removed from here, its project comes down to look at only. Fields of a
/// note it doesn't know go back into it.
/// Clean up: a file in ProjectMedia that no note mentions anywhere (deleted ones count for their 30 days) leaves
/// iCloud once it's been unneeded for a day (`orphans`), and only when every note is on this device and understood.
/// This device remembers each project's `modified` at its last sync (`done`): changed here = it's different now,
/// changed elsewhere = the note says something else.
/// Which projects sync: all of them while Sync projects (`enabled`, "automatic") is on. With it off, only the ones
/// picked one by one (Home, hold a project: Sync), on every device: a project syncs while its note is live.
/// Stop syncing (one project, or all of them when the switch goes off) leaves a small "stopped" note, so every
/// device stops too and keeps its own copy; the clips leave iCloud like any unneeded file.
@MainActor
final class CloudBackup: ObservableObject {
    static let shared = CloudBackup()
    static let enabledKey = "icloud.projects"
    nonisolated static let containerID = "iCloud.cz.krechler.bombocut"
    static var enabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    /// What this device remembers, where its iCloud folder is and which versions iCloud put aside (tests put two
    /// "devices" over one plain folder).
    private let defaults: UserDefaults
    private let findRoot: @Sendable () -> URL?
    private let aside: AsideVersions
    /// "iPhone", "iPad".
    private let device: String
    private var on: Bool { defaults.bool(forKey: Self.enabledKey) }

    init(defaults: UserDefaults = .standard, device: String? = nil, aside: AsideVersions = .icloud,
         root: @escaping @Sendable () -> URL? = { CloudBackup.root() }) {
        self.defaults = defaults
        self.device = device ?? UIDevice.current.model
        self.aside = aside
        findRoot = root
        last = defaults.object(forKey: Self.lastKey) as? Date
    }

    /// Project id → its `modified` (seconds since 1970) at the last sync (up or down).
    private static let doneKey = "icloud.backedUp"
    private static let lastKey = "icloud.lastBackup"
    /// Projects removed from this device only: they stay in iCloud and aren't added here again.
    private static let removedKey = "icloud.removedHere"
    /// Cloud file → when this device first saw no note needing it.
    private static let orphansKey = "icloud.orphans"
    /// Projects picked to sync on this device (switch off) whose note isn't up yet.
    private static let wantedKey = "icloud.wanted"
    /// The container layout this device has moved to (2 = notes + one shared media folder).
    private static let layoutKey = "icloud.layout"
    /// Deleted everywhere: kept this long (Settings > iCloud > Recently deleted).
    nonisolated static let keepDeleted: TimeInterval = 30 * 24 * 3600
    /// An unneeded cloud file waits this long before it goes (a note pointing at it may still be on its way).
    nonisolated static let orphanGrace: TimeInterval = 24 * 3600

    @Published private(set) var working = false
    @Published private(set) var problem: String?
    @Published private(set) var last: Date?
    /// Projects coming down from iCloud right now (Home shows them until they're complete).
    @Published private(set) var incoming: [Incoming] = []
    /// Projects deleted everywhere in the last 30 days (Settings > iCloud > Recently deleted).
    @Published private(set) var recentlyDeleted: [Note] = []
    /// What sync keeps in iCloud, as of the last look (Storage): projects, and the size of their files (each once).
    @Published private(set) var cloudProjects = 0
    @Published private(set) var cloudBytes: Int64?
    /// Projects that sync (a live note in iCloud, as of the last look). With the switch on every project syncs.
    @Published private(set) var synced: Set<UUID> = []
    /// Projects waiting to go up or going up now.
    @Published private(set) var busy: Set<UUID> = []
    /// Projects whose files iCloud is still sending (written here, not in iCloud yet).
    @Published private(set) var inFlight: Set<UUID> = []
    /// Why a project couldn't go up: sending it failed here, or iCloud refused it (full).
    @Published private(set) var pushFailed: [UUID: String] = [:]
    @Published private(set) var cloudFailed: [UUID: String] = [:]
    /// Projects whose note only a newer BOMBOCUT can read: they wait until this one is updated.
    @Published private(set) var tooNew: Set<UUID> = []
    /// iCloud refuses files (full): said in Settings > iCloud.
    @Published private(set) var cloudProblem: String?
    /// No iCloud account / iCloud Drive off while something should sync.
    @Published private(set) var accountMissing = false

    /// A project's sync state, for its row on Home.
    enum State { case off, syncing, synced, failed }

    func state(of p: Project) -> State {
        guard isSynced(p.id) else { return .off }
        if accountMissing || failure(p.id) != nil { return .failed }
        if busy.contains(p.id) || inFlight.contains(p.id) || changedIDs.contains(p.id) || needsUpload(p) { return .syncing }
        return .synced
    }

    /// Why the project's red cloud is red.
    func failure(_ id: UUID) -> String? {
        if accountMissing { return loc("Sign in to iCloud and turn on iCloud Drive to sync projects.") }
        if tooNew.contains(id) {
            return loc("This project was changed in a newer BOMBOCUT. Update the app here and it syncs again. Your version stays on this device.")
        }
        return cloudFailed[id] ?? pushFailed[id]
    }

    /// Whether this project syncs: every one with the switch on, the picked ones with it off (synced before and
    /// not stopped since, or picked here and on its way up).
    func isSynced(_ id: UUID) -> Bool {
        on || synced.contains(id) || done[id.uuidString] != nil || wanted.contains(id.uuidString)
    }

    /// Whether the project as it is now went to iCloud: only then "Remove from this device" can say it stays there and
    /// "Delete everywhere" that it can come back. Signed out, iCloud full or still waiting its turn, this device holds
    /// the only copy, and both used to destroy it (audit 1.5.2).
    func isUp(_ p: Project) -> Bool { isSynced(p.id) && done[p.id.uuidString] != nil && !needsUpload(p) }

    /// "Delete forever": the project goes from this device, and an older version iCloud may have of a synced one with
    /// it (that one can still come back for 30 days).
    func deleteForever(_ p: Project, store: ProjectStore) {
        if isSynced(p.id) { deleteEverywhere(p, store: store) } else { store.delete(p) }
    }

    struct Incoming: Identifiable, Equatable {
        var id: UUID
        var name: String
        var done: Int
        var total: Int
    }

    /// The project open in the editor (never replaced or removed while it's open).
    var editing: UUID? {
        // closed: videos nobody needs that waited for it can go
        didSet { if editing == nil, oldValue != nil { Task { store?.cleanupIfLeft() } } }
    }

    private weak var store: ProjectStore?
    private struct Job: Equatable {
        var id: UUID
        var force = false
    }
    private var queue: [Job] = [] { didSet { refreshBusy() } }
    private var current: UUID? { didSet { refreshBusy() } }
    /// Projects to stop syncing everywhere (a "stopped" note), and all of them (the switch went off).
    private var stops: Set<UUID> = []
    private var stopEverything = false
    private var check: Task<Void, Never>?
    private var wantSync = false
    private var worker: Task<Void, Never>?
    private var soon: Task<Void, Never>?
    @Published private var changedIDs: Set<UUID> = []
    private var background: UIBackgroundTaskIdentifier = .invalid
    private var query: NSMetadataQuery?
    private var observers: [NSObjectProtocol] = []
    private var querySync: Task<Void, Never>?

    /// The note kept in Projects/<id>.json.
    struct Note: Codable, Identifiable {
        /// What a newer version wrote into it that this one doesn't know: goes back with every change.
        var extra = Extra()
        var id: UUID
        var name: String
        var modified: Date
        /// "iPhone", "iPad": names the copy when both devices changed it.
        var device: String
        /// Deleted everywhere (the note and the project stay 30 days for Recently deleted).
        var deleted: Date?
        var project: Project
        /// Files in ProjectMedia it needs, with their sizes (for the free space check; 0 = not known).
        var media: [String: Int64]
        var fonts: [String]
        var luts: [String]
        /// Reversed clips, remade from their source after it's in.
        var reversed: [ProjectFile.ReverseRef]
        /// Not synced any more (every device keeps its own copy). The note keeps nothing else.
        var stopped: Date? = nil
        /// Deleted for good from Recently deleted: the note keeps nothing else, so every device knows.
        var purged: Date? = nil
        /// What a device has to know to write this note and edit its project (missing: format 1, nothing).
        var format: Int? = nil
        var needs: [String]? = nil
        /// The changes this one was made on top of (`SyncRules.history`; missing: written by 1.5.1 or older).
        var history: [Double]? = nil

        var live: Bool { deleted == nil && stopped == nil }

        /// Made by a newer BOMBOCUT with something this one doesn't know: never written from here.
        var foreign: Bool { project.isSealed || !ProjectFormat.fits(format: format ?? 1, needs: needs ?? []) }

        var side: SyncRules.Side {
            .init(modified: modified, live: live, deleted: deleted != nil, history: history, foreign: foreign)
        }

        /// Only what every device needs to know: the files it held can leave iCloud.
        mutating func slim() {
            var empty = Project(name: name)
            empty.id = id
            empty.modified = modified
            project = empty
            media = [:]
            fonts = []
            luts = []
            reversed = []
        }

        /// Stopped, and still holding the project because the device that stopped it didn't have it.
        var holdsProject: Bool { !project.clips.isEmpty || !project.overlays.isEmpty || !project.audio.isEmpty }
    }

    /// A note as it was found.
    enum Found {
        case none
        case note(Note)
        /// It's there, but this version can't read it at all (or it's damaged): hands off.
        case strange

        var note: Note? { if case .note(let n) = self { return n } else { return nil } }
    }

    private func refreshBusy() {
        var b = Set(queue.map(\.id))
        if let current { b.insert(current) }
        if b != busy { busy = b }
    }

    private func findCloud() async -> URL? {
        let find = findRoot
        return await Task.detached(operation: { find() }).value
    }

    // MARK: - Starting, switching

    /// At launch: the store to sync, and a first look at iCloud.
    func start(_ store: ProjectStore) {
        self.store = store
        retryMissing()
        watch()
        sync()
    }

    /// Turned on or off in Settings / the iCloud page. Off here = every project stops syncing (on every device,
    /// each keeps its own copy).
    func setEnabled(_ on: Bool, store: ProjectStore) {
        self.store = store
        let was = self.on
        setEnabled(on)
        if on { stopEverything = false }
        if was && !on {
            defaults.removeObject(forKey: Self.wantedKey)
            queue = []
            changedIDs = []
            soon?.cancel()
            stopEverything = true
            pump()
        }
    }

    /// Turned on or off here or on another device (`CloudSwitches`).
    func setEnabled(_ on: Bool) {
        defaults.set(on, forKey: Self.enabledKey)
        CloudSwitches.chosen(Self.enabledKey, on)
        problem = nil
        watch()
        sync()
    }

    /// The app is in front again: what changed elsewhere comes down.
    func becameActive() {
        retryMissing()
        watch()
        sync()
    }

    // MARK: - One project at a time (switch off)

    /// Hold a project on Home: Sync. It goes up, and shows up on the other devices.
    func startSyncing(_ ids: [UUID]) {
        var w = wanted
        for id in ids { w.insert(id.uuidString) }
        defaults.set(Array(w), forKey: Self.wantedKey)
        stops.subtract(ids)
        objectWillChange.send()
        enqueue(ids.map { Job(id: $0, force: true) })
    }

    /// Hold a project on Home: Stop syncing. It stops on every device first, each keeps its own copy.
    func stopSyncing(_ ids: [UUID]) {
        var w = wanted
        for id in ids { w.remove(id.uuidString) }
        defaults.set(Array(w), forKey: Self.wantedKey)
        queue.removeAll { ids.contains($0.id) }
        changedIDs.subtract(ids)
        for id in ids { forget(id) }
        stops.formUnion(ids)
        pump()
    }

    /// This device stops treating the project as synced (its copy stays as it is).
    private func forget(_ id: UUID) {
        var d = done
        d.removeValue(forKey: id.uuidString)
        defaults.set(d, forKey: Self.doneKey)
        synced.remove(id)
        inFlight.remove(id)
        pushFailed.removeValue(forKey: id)
        cloudFailed.removeValue(forKey: id)
    }

    private var wanted: Set<String> {
        Set(defaults.stringArray(forKey: Self.wantedKey) ?? [])
    }

    /// The app goes to the background: what changed goes up now (iOS gives it a little time).
    func wentToBackground() {
        unwatch()
        check?.cancel()
        guard let store else { return }
        soon?.cancel()
        editingSoon?.cancel()
        editingSoon = nil
        changedIDs = []
        enqueue(store.projects.filter { isSynced($0.id) && needsUpload($0) }.map { Job(id: $0.id) })
        guard worker != nil, background == .invalid else { return }
        background = UIApplication.shared.beginBackgroundTask(withName: "Sync projects") { [weak self] in
            Task { @MainActor in self?.endBackground() }
        }
    }

    private func endBackground() {
        guard background != .invalid else { return }
        UIApplication.shared.endBackgroundTask(background)
        background = .invalid
    }

    // MARK: - Up

    /// A project was saved: it goes up after a little quiet (edits come in bursts). The project open in the editor
    /// goes up at most every 5 minutes while you edit (every upload works the phone and the battery), and right away
    /// when you leave it or the app goes to the background.
    func changed(_ id: UUID) {
        guard isSynced(id) else { return }
        changedIDs.insert(id)
        if id == editing {
            guard editingSoon == nil else { return }
            editingSoon = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 300_000_000_000)
                guard !Task.isCancelled, let self else { return }
                self.editingSoon = nil
                self.flushChanged()
            }
            return
        }
        soon?.cancel()
        soon = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            guard !Task.isCancelled, let self else { return }
            self.flushChanged()
        }
    }

    /// The open project's next timed upload while editing.
    private var editingSoon: Task<Void, Never>?

    private func flushChanged() {
        let ids = changedIDs
        changedIDs = []
        enqueue(ids.map { Job(id: $0) })
    }

    /// Home showed again (the editor closed, an export finished): what changed goes up now, and a look at iCloud.
    func backUpSoon(_ store: ProjectStore) {
        self.store = store
        editingSoon?.cancel()
        editingSoon = nil
        retryMissing()
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            backUp(store.projects)
            sync()
        }
    }

    /// Queues projects changed since their last sync (`force`: all of them, Sync now).
    func backUp(_ projects: [Project], force: Bool = false) {
        enqueue(projects.filter { isSynced($0.id) && (force || needsUpload($0)) }.map { Job(id: $0.id, force: force) })
    }

    /// Something was just exported: whatever changed goes up.
    func exported() {
        guard let store else { return }
        backUp(store.projects)
    }

    private func needsUpload(_ p: Project) -> Bool {
        guard let base = done[p.id.uuidString] else { return true }
        return !Self.same(p.modified.timeIntervalSince1970, base)
    }

    private func enqueue(_ jobs: [Job]) {
        for j in jobs {
            if let i = queue.firstIndex(where: { $0.id == j.id }) {
                queue[i].force = queue[i].force || j.force
            } else {
                queue.append(j)
            }
        }
        pump()
    }

    // MARK: - Down

    /// Compares this device with iCloud (see the type's notes).
    func sync() {
        wantSync = true
        pump()
    }

    /// A project still waiting for clips from iCloud Photos (opened from a light .bbc file) tries again quietly.
    func retryMissing() {
        guard let store else { return }
        let waiting = store.projects.filter { !($0.cloudPhotos ?? []).isEmpty && !$0.isSealed && $0.id != editing }
        guard !waiting.isEmpty else { return }
        Task {
            for p in waiting {
                guard let q = await ProjectFile.retryMissing(p),
                      let now = store.projects.first(where: { $0.id == p.id }), now == p, editing != p.id else { continue }
                store.save(q)
            }
        }
    }

    // MARK: - Opening

    /// Right before a project opens (sync on): a quick look at its note, so a project deleted or changed on another
    /// device isn't opened as it was. Nil = deleted everywhere (removed here too, unless it was changed here since).
    /// Newer on another device with every file already here: that version opens. Waits a few seconds at most
    /// (offline: what's here opens, the sync sorts it out later). What comes back counts as open from now on
    /// (`editing`), so the sync can't swap it before the editor is up.
    func beforeOpening(_ p: Project) async -> Project? {
        guard isSynced(p.id), let store else { return p }
        let aside = aside
        guard let root = await findCloud(),
              let n = await Task.detached(priority: .userInitiated, operation: { Self.quickNote(p.id, root: root, aside: aside) }).value,
              let now = store.projects.first(where: { $0.id == p.id })
        else {
            editing = p.id
            return store.projects.first { $0.id == p.id } ?? p
        }
        switch SyncRules.step(mine: now.modified, base: done[p.id.uuidString], note: n.side, wanted: on || wanted.contains(p.id.uuidString)) {
        case .delete:
            store.delete(now)
            sync()
            return nil
        case .take:
            // newer elsewhere: taken now if nothing has to download, otherwise the sync brings it
            let fm = FileManager.default
            let complete = n.media.keys.allSatisfy { fm.fileExists(atPath: Paths.mediaURL($0).path) }
                && n.reversed.allSatisfy { fm.fileExists(atPath: Paths.mediaURL($0.file).path) }
                && n.fonts.allSatisfy { fm.fileExists(atPath: FontLibrary.folder.appendingPathComponent($0).path) }
                && n.luts.allSatisfy { fm.fileExists(atPath: LUTLibrary.folder.appendingPathComponent($0).path) }
            var q = n.project
            q.cloudPhotos = nil
            editing = p.id
            if complete, store.save(q, orNothing: true) {
                markBackedUp(q)
                return q
            }
            sync()
            return now
        default:
            // anything to sort out (both changed, a version put aside) waits for the sync, nothing is lost by opening
            sync()
            editing = p.id
            return now
        }
    }

    /// The project's note, fresh from iCloud (waits up to 3 s for it). Nil when there's none, it didn't come, this
    /// version can't read it, or iCloud put another version aside (the sync looks at those first).
    nonisolated private static func quickNote(_ id: UUID, root: URL, aside: AsideVersions) -> Note? {
        let dir = notesDir(root)
        let url = dir.appendingPathComponent(id.uuidString + ".json")
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) || fm.fileExists(atPath: dir.appendingPathComponent("." + id.uuidString + ".json.icloud").path)
        else { return nil }
        let start = Date()
        while !isCurrent(url) {
            if Date().timeIntervalSince(start) > 3 { return nil }
            Thread.sleep(forTimeInterval: 0.15)
        }
        guard aside.of(url).isEmpty else { return nil }
        return readNote(url).note
    }

    // MARK: - Deleting

    /// Remove from this device: the project stays in iCloud and on the other devices, and isn't added here again.
    func removeHere(_ p: Project, store: ProjectStore) {
        var r = removed
        r.insert(p.id.uuidString)
        defaults.set(Array(r), forKey: Self.removedKey)
        store.delete(p)
    }

    /// Delete everywhere: gone here, the other devices remove it when they next look, and the note keeps it 30 days
    /// (Settings > iCloud > Recently deleted). Its media leaves iCloud after that.
    func deleteEverywhere(_ p: Project, store: ProjectStore) {
        guard canDeleteEverywhere(p) else {
            removeHere(p, store: store)
            return
        }
        store.delete(p)
        queue.removeAll { $0.id == p.id }
        changedIDs.remove(p.id)
        Task {
            guard let root = await findCloud() else { return }
            await Task.detached(priority: .utility) { Self.mark(p.id, deleted: Date(), root: root) }.value
            sync()
        }
    }

    /// A project only a newer BOMBOCUT understands is deleted everywhere from there: its note is never written here.
    func canDeleteEverywhere(_ p: Project) -> Bool { !p.isSealed && !tooNew.contains(p.id) }

    /// Back from Recently deleted: the note stops saying deleted, and every device takes the project again.
    func bringBack(_ note: Note) {
        var r = removed
        r.remove(note.id.uuidString)
        defaults.set(Array(r), forKey: Self.removedKey)
        recentlyDeleted.removeAll { $0.id == note.id }
        Task {
            guard let root = await findCloud() else { return }
            await Task.detached(priority: .utility) { Self.mark(note.id, deleted: nil, root: root) }.value
            sync()
        }
    }

    /// Deleted for good from Recently deleted: the note stops holding the project (every device knows it's gone)
    /// and its clips leave iCloud with the next clean up.
    func deleteForGood(_ notes: [Note]) {
        let ids = Set(notes.map(\.id))
        var r = removed
        for id in ids { r.remove(id.uuidString) }
        defaults.set(Array(r), forKey: Self.removedKey)
        recentlyDeleted.removeAll { ids.contains($0.id) }
        Task {
            guard let root = await findCloud() else { return }
            await Task.detached(priority: .utility) {
                for id in ids { Self.purge(id, root: root) }
            }.value
            sync()
        }
    }

    /// The project's `modified` at its last sync is this.
    func markBackedUp(_ p: Project) {
        var d = done
        d[p.id.uuidString] = p.modified.timeIntervalSince1970
        defaults.set(d, forKey: Self.doneKey)
    }

    private var done: [String: Double] {
        defaults.dictionary(forKey: Self.doneKey) as? [String: Double] ?? [:]
    }

    private var removed: Set<String> {
        Set(defaults.stringArray(forKey: Self.removedKey) ?? [])
    }

    nonisolated static func same(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.001 }
    nonisolated static func same(_ a: Date, _ b: Date) -> Bool { same(a.timeIntervalSince1970, b.timeIntervalSince1970) }

    // MARK: - The worker (one thing at a time)

    private func pump() {
        guard worker == nil, wantSync || !queue.isEmpty || !stops.isEmpty || stopEverything else {
            if worker == nil { endBackground() }
            return
        }
        worker = Task { [weak self] in
            await self?.work()
            guard let self else { return }
            self.worker = nil
            if self.wantSync || !self.queue.isEmpty { self.pump() } else { self.endBackground() }
        }
    }

    /// Nothing going on or waiting (tests).
    var idle: Bool { worker == nil && !wantSync && queue.isEmpty && stops.isEmpty && !stopEverything }

    private func work() async {
        working = true
        defer { working = false }
        guard let root = await findCloud() else {
            // nothing to sync without iCloud: only a problem when something should
            let should = on || !wanted.isEmpty || !synced.isEmpty
            accountMissing = should
            problem = should ? loc("Sign in to iCloud and turn on iCloud Drive to sync projects.") : nil
            queue = []
            stops = []
            stopEverything = false
            wantSync = false
            return
        }
        accountMissing = false
        problem = nil
        // once: the backups of the first 1.2 test builds (light .bbc files) make way for this layout
        if defaults.integer(forKey: Self.layoutKey) < 2 {
            await Task.detached(priority: .utility) { Self.leaveOldLayout(root) }.value
            defaults.removeObject(forKey: Self.doneKey)
            defaults.set(2, forKey: Self.layoutKey)
            wantSync = true
        }
        while true {
            if stopEverything {
                stopEverything = false
                let here = Set(store?.projects.map(\.id) ?? [])
                await Task.detached(priority: .utility) { Self.stopAll(root, here: here) }.value
                defaults.removeObject(forKey: Self.doneKey)
                synced = []
                inFlight = []
                pushFailed = [:]
                cloudFailed = [:]
                cloudProblem = nil
            } else if !stops.isEmpty {
                let ids = stops
                stops = []
                await Task.detached(priority: .utility) {
                    for id in ids {
                        Self.stop(id, root: root, here: true)
                    }
                }.value
            } else if wantSync {
                wantSync = false
                await reconcile(root)
            } else if !queue.isEmpty {
                await upload(queue.removeFirst(), root: root)
            } else {
                break
            }
        }
    }

    private func upload(_ job: Job, root: URL) async {
        guard let store, let p = store.projects.first(where: { $0.id == job.id }), isSynced(p.id), !tooNew.contains(p.id) else { return }
        guard job.force || needsUpload(p) else { return }
        let base = done[p.id.uuidString]
        let device = device, aside = aside
        // a new note only with the switch on or picked here; otherwise only a live one is updated
        let create = on || wanted.contains(p.id.uuidString), force = job.force
        current = p.id
        defer { current = nil }
        do {
            let result = try await Task.detached(priority: .utility) {
                try Self.push(p, root: root, base: base, device: device, create: create, force: force, aside: aside)
            }.value
            switch result {
            case .done:
                markBackedUp(p)
                synced.insert(p.id)
                inFlight.insert(p.id)
                pushFailed.removeValue(forKey: p.id)
                var w = wanted
                if w.remove(p.id.uuidString) != nil { defaults.set(Array(w), forKey: Self.wantedKey) }
                last = Date()
                defaults.set(last, forKey: Self.lastKey)
                checkSoon(1)
            case .stopped:
                // stopped on another device meanwhile
                forget(p.id)
            case .tooNew:
                tooNew.insert(p.id)
            case .compare:
                // iCloud holds a change this device hasn't seen (or its note isn't here yet): compare first
                Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 5_000_000_000)
                    self?.sync()
                }
            }
        } catch {
            problem = String(format: loc("“%@” couldn't be synced: %@"), p.name, error.localizedDescription)
            pushFailed[p.id] = Self.reason(error)
        }
    }

    /// What the red cloud says.
    nonisolated private static func reason(_ error: Error) -> String {
        let e = error as NSError
        if e.domain == NSCocoaErrorDomain && e.code == CocoaError.Code.ubiquitousFileNotUploadedDueToQuota.rawValue {
            return loc("iCloud is full. Free up iCloud space and syncing goes on by itself.")
        }
        if e.domain == NSCocoaErrorDomain && e.code == CocoaError.Code.fileWriteOutOfSpace.rawValue {
            return loc("Not enough space on this device to sync.")
        }
        return error.localizedDescription
    }

    // MARK: - Is it really in iCloud?

    /// Looks again in a moment whether iCloud has taken the synced projects' files (spinner until then, red cloud
    /// when it refuses them, iCloud full above all).
    private func checkSoon(_ seconds: Double) {
        check?.cancel()
        check = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await self?.checkUploads()
        }
    }

    private func checkUploads() async {
        guard let store, UIApplication.shared.applicationState != .background,
              let root = await findCloud() else { return }
        let items = store.projects.filter { synced.contains($0.id) && !busy.contains($0.id) }
            .map { (id: $0.id, files: Array($0.mediaFiles)) }
        let found = await Task.detached(priority: .utility) {
            items.map { (id: $0.id, status: Self.uploadStatus($0.id, files: $0.files, root: root)) }
        }.value
        var flying = Set<UUID>()
        var refused: [UUID: String] = [:]
        for f in found {
            switch f.status {
            case .uploaded: break
            case .uploading: flying.insert(f.id)
            case .failed(let why): refused[f.id] = why
            }
        }
        inFlight = flying
        cloudFailed = refused
        cloudProblem = refused.values.first
        if !flying.isEmpty || !refused.isEmpty { checkSoon(refused.isEmpty ? 4 : 15) }
    }

    enum Upload { case uploaded, uploading, failed(String) }

    /// The project's note and clips in iCloud: all sent, still going, or refused.
    nonisolated private static func uploadStatus(_ id: UUID, files: [String], root: URL) -> Upload {
        var urls = [notesDir(root).appendingPathComponent(id.uuidString + ".json")]
        urls += files.filter(ProjectFile.safeName).map { mediaDir(root).appendingPathComponent($0) }
        var going = false
        for url in urls {
            var u = url
            u.removeAllCachedResourceValues()
            guard let v = try? u.resourceValues(forKeys: [.ubiquitousItemIsUploadedKey, .ubiquitousItemIsUploadingKey,
                                                          .ubiquitousItemUploadingErrorKey]) else { continue }
            if let e = v.ubiquitousItemUploadingError { return .failed(reason(e)) }
            if v.ubiquitousItemIsUploaded == false { going = true }
        }
        return going ? .uploading : .uploaded
    }

    private func reconcile(_ root: URL) async {
        guard let store else { return }
        let aside = aside
        let read = await Task.detached(priority: .utility) { Self.readNotes(root, aside: aside) }.value
        let notes = read.notes
        recentlyDeleted = notes.values.filter { $0.deleted != nil && $0.purged == nil && !$0.foreign }
            .sorted { ($0.deleted ?? .distantPast) > ($1.deleted ?? .distantPast) }
        var sizes: [String: Int64] = [:]
        for n in notes.values { sizes.merge(n.media) { max($0, $1) } }
        cloudBytes = sizes.values.reduce(0, +)
        let live = Set(notes.values.filter(\.live).map(\.id))
        cloudProjects = live.count
        tooNew = read.strange
        synced = live.union(synced.intersection(read.unknown)).union(read.strange)

        // versions iCloud put aside first: their work is saved before anything else moves
        var held = Set<UUID>()
        for (id, versions) in read.aside where !(await saveAside(id, versions, winner: notes[id], notes: notes, root: root)) {
            held.insert(id)
        }

        // (every project as it is when its turn comes: files coming down take time, and you go on working)
        for id in store.projects.map(\.id) where !read.unknown.contains(id) && !read.strange.contains(id) && !held.contains(id) {
            guard id != editing, let p = store.projects.first(where: { $0.id == id }) else { continue }
            let mine = on || wanted.contains(id.uuidString)
            let n = notes[id]
            switch SyncRules.step(mine: p.modified, base: done[id.uuidString], note: n?.side, wanted: mine) {
            case .nothing: break
            case .synced:
                if needsUpload(p) { markBackedUp(p) }
            case .send(let force): enqueue([Job(id: id, force: force)])
            case .forget: forget(id)
            case .delete: store.delete(p)
            case .take:
                if let n { await bringDown(n, root: root, instead: p) }
            case .copyMineThenTake:
                if let n, saveMine(p) { await bringDown(n, root: root, instead: p) }
            case .copyMineThenDelete:
                if saveMine(p) { store.delete(p) }
            case .copyTheirsThenSend:
                // the other version comes as a copy next to this one, then this one goes up
                if let n, await bringCopy(n, notes: notes, root: root) {
                    var d = done
                    d[id.uuidString] = n.modified.timeIntervalSince1970
                    defaults.set(d, forKey: Self.doneKey)
                    enqueue([Job(id: id, force: true)])
                }
            }
        }

        // only in iCloud: added here (not the ones removed from this device). With the switch on also one whose sync was
        // stopped before it got to any device that has it: its note is the only place that holds it (audit 1.5.2)
        let on = on
        for n in notes.values.sorted(by: { $0.modified < $1.modified })
        where (n.live || on && n.deleted == nil && n.stopped != nil && !n.foreign && n.holdsProject) && !held.contains(n.id) && !removed.contains(n.id.uuidString) && n.id != editing
            && !store.projects.contains(where: { $0.id == n.id }) {
            await bringDown(n, root: root, instead: nil)
        }
        await fetchLate(root, notes: notes)
        checkSoon(0.5)

        // files no note mentions leave iCloud. Only when every note is here and understood: one still on its way, or
        // from a newer version, may need them
        if read.complete, held.isEmpty, !store.projects.contains(where: { $0.isSealed && isSynced($0.id) }) {
            let orphans = defaults.dictionary(forKey: Self.orphansKey) as? [String: Double] ?? [:]
            var needed = read.mentioned
            // (and what a project still on its way up mentions)
            for p in store.projects where isSynced(p.id) && needsUpload(p) {
                needed.formUnion(p.mediaFiles)
                needed.formUnion((try? ProjectCoder.encode(p)).flatMap(Mentions.texts) ?? [])
            }
            let keep = needed
            let next = await Task.detached(priority: .utility) { Self.cleanUp(root, needed: keep, orphans: orphans) }.value
            defaults.set(next, forKey: Self.orphansKey)
        }
    }

    /// Versions of a note iCloud put aside when two devices sent it at once: each with work the one iCloud kept
    /// doesn't have becomes a project of its own, and only then iCloud may forget it. False when one has to wait
    /// (its files are still coming, or this version can't read it): the project is left alone until then.
    private func saveAside(_ id: UUID, _ versions: [AsideVersions.Version], winner: Note?, notes: [UUID: Note], root: URL) async -> Bool {
        var all = true
        for v in versions {
            guard let n = v.data.flatMap({ try? ProjectCoder.decode(Note.self, from: $0) }), n.id == id else {
                if v.data != nil { tooNew.insert(id) }
                all = false
                continue
            }
            var safe = !SyncRules.needsCopy(n.side, winner: winner?.side)
            if !safe { safe = await bringCopy(n, notes: notes, root: root) }
            guard safe else {
                all = false
                continue
            }
            await Task.detached(priority: .utility) { v.settle() }.value
        }
        return all
    }

    /// This device's version of a project becomes a project of its own, before another one replaces it.
    private func saveMine(_ p: Project) -> Bool {
        saveCopy(p, of: p.id, name: p.name, device: device)
    }

    /// The project in a note becomes a project of its own here, with every file it needs. True when it is (or was
    /// already: another device may have been first).
    private func bringCopy(_ n: Note, notes: [UUID: Note], root: URL) async -> Bool {
        guard let store else { return false }
        let id = SyncRules.copyID(of: n.id, modified: n.modified)
        if notes[id] != nil || store.projects.contains(where: { $0.id == id }) { return true }
        guard await bringFiles(n, root: root) else { return false }
        let name = store.projects.first { $0.id == n.id }?.name ?? notes[n.id]?.name ?? n.name
        return saveCopy(n.project, of: n.id, name: name, device: n.device)
    }

    private func saveCopy(_ p: Project, of id: UUID, name: String, device: String) -> Bool {
        guard let store else { return false }
        var c = p
        c.id = SyncRules.copyID(of: id, modified: p.modified)
        if store.projects.contains(where: { $0.id == c.id }) { return true }
        c.name = SyncRules.copyName(name, device: device, modified: p.modified)
        c.cloudPhotos = p.isSealed ? p.cloudPhotos : nil
        guard store.save(c, orNothing: true) else {
            problem = loc("Not enough space on this device to sync.")
            return false
        }
        // it syncs like the project it comes from
        if isSynced(id) {
            if !on {
                var w = wanted
                w.insert(c.id.uuidString)
                defaults.set(Array(w), forKey: Self.wantedKey)
            }
            enqueue([Job(id: c.id, force: true)])
        }
        return true
    }

    /// Brings a project down: every file it needs, then the project (added, or replacing the one here). `instead`:
    /// the version it was decided to replace; when it changed meanwhile, nothing happens and the next look decides
    /// again. False when it couldn't (yet).
    @discardableResult
    private func bringDown(_ n: Note, root: URL, instead old: Project?) async -> Bool {
        guard let store, await bringFiles(n, root: root) else { return false }
        let now = store.projects.first { $0.id == n.id }
        // the editor opened it meanwhile, or it changed here
        guard editing != n.id, now?.modified == old?.modified else {
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                self?.sync()
            }
            return false
        }
        var project = n.project
        if !project.isSealed { project.cloudPhotos = nil }
        guard store.save(project, orNothing: true) else {
            problem = loc("Not enough space on this device to sync.")
            return false
        }
        markBackedUp(project)
        synced.insert(project.id)
        store.cleanupMedia()
        return true
    }

    /// Every file a project in iCloud needs, onto this device. False when one is still on its way.
    private func bringFiles(_ n: Note, root: URL) async -> Bool {
        let files = await Task.detached(priority: .utility) { Self.files(of: n, root: root) }.value
        let need = files.filter {
            ProjectFile.safeName($0.key) && !FileManager.default.fileExists(atPath: Paths.mediaURL($0.key).path)
        }
        let bytes = need.values.reduce(Int64(0), +)
        if bytes > 0, let free = Self.freeSpace(), free < bytes + 300_000_000 {
            problem = String(format: loc("Not enough space for “%@” (%@ needed)."), n.name,
                             ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
            return false
        }
        if !need.isEmpty { show(Incoming(id: n.id, name: n.name, done: 0, total: need.count)) }
        defer { incoming.removeAll { $0.id == n.id } }
        var got = 0
        for name in need.keys.sorted() {
            let ok = await Task.detached(priority: .utility) { Self.fetch(name, root: root) }.value
            if !ok {
                // still on its way (or iCloud had a hiccup): next time. A file iCloud doesn't have at all can't
                // be waited for: the project still comes (it plays that clip as missing, `fetchLate` gets it later)
                let there = await Task.detached(priority: .utility) { Self.exists(name, root: root) }.value
                if there { return false }
            }
            got += 1
            show(Incoming(id: n.id, name: n.name, done: got, total: need.count))
        }
        let fonts = await Task.detached(priority: .utility) { Self.fetchFonts(n.fonts, root: root) }.value
        if !fonts.isEmpty {
            FontLibrary.shared.add(fonts)
            for u in fonts { try? FileManager.default.removeItem(at: u.deletingLastPathComponent()) }
        }
        let luts = n.luts
        await Task.detached(priority: .utility) { Self.fetchLUTs(luts, root: root) }.value
        if !n.reversed.isEmpty { _ = await ProjectFile.remakeReversed(n.reversed, progress: Progress()) }
        return true
    }

    /// Videos of synced projects that weren't in iCloud yet when the project came down: they come once they are.
    private func fetchLate(_ root: URL, notes: [UUID: Note]) async {
        guard let store else { return }
        let missing = Set(store.projects.filter { notes[$0.id]?.live == true && $0.id != editing }.flatMap(\.mediaFiles))
            .filter { ProjectFile.safeName($0) && !FileManager.default.fileExists(atPath: Paths.mediaURL($0).path) }
        guard !missing.isEmpty else { return }
        let got = await Task.detached(priority: .utility) { () -> Int in
            let there = Self.names(Self.mediaDir(root)).intersection(missing)
            return there.sorted().reduce(0) { n, name in
                if let free = Self.freeSpace(), free < ProjectFile.size(Self.mediaDir(root).appendingPathComponent(name)) + 300_000_000 { return n }
                return n + (Self.fetch(name, root: root) ? 1 : 0)
            }
        }.value
        if got > 0 { store.objectWillChange.send() }
    }

    private func show(_ i: Incoming) {
        if let k = incoming.firstIndex(where: { $0.id == i.id }) { incoming[k] = i } else { incoming.append(i) }
    }

    // MARK: - Watching iCloud for changes from other devices

    private func watch() {
        guard query == nil else { return }
        let q = NSMetadataQuery()
        q.searchScopes = [NSMetadataQueryUbiquitousDataScope]
        q.predicate = NSPredicate(format: "%K LIKE '*.json'", NSMetadataItemFSNameKey)
        for name in [NSNotification.Name.NSMetadataQueryDidFinishGathering, .NSMetadataQueryDidUpdate] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: q, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.somethingArrived() }
            })
        }
        query = q
        q.start()
    }

    private func unwatch() {
        query?.stop()
        query = nil
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers = []
        querySync?.cancel()
    }

    /// iCloud changed something: look once things settle.
    private func somethingArrived() {
        querySync?.cancel()
        querySync = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            self?.sync()
        }
    }

    // MARK: - Files (off the main thread)

    enum Wrote { case done, compare, stopped, tooNew }

    /// The app's iCloud container. Nil without iCloud Drive.
    nonisolated static func root() -> URL? {
        FileManager.default.url(forUbiquityContainerIdentifier: containerID)
    }

    nonisolated static func notesDir(_ root: URL) -> URL { root.appendingPathComponent("Projects", isDirectory: true) }
    nonisolated static func mediaDir(_ root: URL) -> URL { root.appendingPathComponent("ProjectMedia", isDirectory: true) }
    nonisolated private static func fontsDir(_ root: URL) -> URL { mediaDir(root).appendingPathComponent("Fonts", isDirectory: true) }
    nonisolated private static func lutsDir(_ root: URL) -> URL { mediaDir(root).appendingPathComponent("LUTs", isDirectory: true) }

    /// Free space on this device for important things (nil when unknown).
    nonisolated static func freeSpace() -> Int64? {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        return (try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage
    }

    /// "Name (1A2B3C).bbc": the tag a project's file name carries (shared files, the old backups).
    nonisolated static func tag(_ id: UUID) -> String { "(\(id.uuidString.prefix(6)))" }

    /// The project name shown for a project file (no tag, no extension).
    nonisolated static func title(_ fileName: String) -> String {
        var n = cleanName(fileName)
        for e in ProjectFile.exts where n.hasSuffix("." + e) { n = String(n.dropLast(e.count + 1)) }
        if n.hasSuffix(")"), let open = n.lastIndex(of: "("), n.distance(from: open, to: n.endIndex) == 8 {
            n = String(n[..<open]).trimmingCharacters(in: .whitespaces)
        }
        return n
    }

    /// A file not downloaded yet can show as ".Name.ext.icloud".
    nonisolated static func cleanName(_ n: String) -> String {
        guard n.hasPrefix("."), n.hasSuffix(".icloud") else { return n }
        return String(n.dropFirst().dropLast(".icloud".count))
    }

    /// The file names in a cloud folder (also the ones not downloaded here; no folders).
    nonisolated static func names(_ dir: URL) -> Set<String> {
        let all = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return Set(all.map(cleanName).filter { ProjectFile.safeName($0) && $0 != "Fonts" && $0 != "LUTs" && !$0.hasPrefix(".") })
    }

    /// Whether iCloud has this media file (downloaded here or not).
    nonisolated private static func exists(_ name: String, root: URL) -> Bool {
        names(mediaDir(root)).contains(name)
    }

    /// Whether this device has the newest version of an iCloud file (asks for it when not).
    nonisolated private static func isCurrent(_ url: URL) -> Bool {
        var u = url
        u.removeAllCachedResourceValues()
        let status = (try? u.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]))?.ubiquitousItemDownloadingStatus
        if status == nil || status == .current { return true }
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        return false
    }

    /// Everything in the notes folder.
    struct Notes {
        var notes: [UUID: Note] = [:]
        /// Not on this device yet: left alone this time.
        var unknown = Set<UUID>()
        /// Here, but only a newer version can read them (or damaged): never touched.
        var strange = Set<UUID>()
        /// Versions iCloud put aside.
        var aside: [UUID: [AsideVersions.Version]] = [:]
        /// Every text in every note: the files they need are among them.
        var mentioned = Set<String>()

        /// Every note is here, understood and the only version: what none of them mentions really isn't needed.
        var complete: Bool { unknown.isEmpty && strange.isEmpty && !notes.values.contains(where: \.foreign) }
    }

    /// Reads the notes. Ones deleted or stopped more than 30 days ago go for good here (not one this version
    /// doesn't understand, nor one that is the last place holding its project).
    nonisolated static func readNotes(_ root: URL, aside: AsideVersions) -> Notes {
        let fm = FileManager.default
        let dir = notesDir(root)
        var out = Notes()
        for n in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] {
            let name = cleanName(n)
            guard name.hasSuffix(".json"), let id = UUID(uuidString: String(name.dropLast(5))) else { continue }
            let url = dir.appendingPathComponent(name)
            guard n == name, isCurrent(url), let data = readData(url) else {
                try? fm.startDownloadingUbiquitousItem(at: url)
                out.unknown.insert(id)
                continue
            }
            let versions = aside.of(url)
            if !versions.isEmpty { out.aside[id] = versions }
            guard let note = try? ProjectCoder.decode(Note.self, from: data), note.id == id, let texts = Mentions.texts(in: data) else {
                out.strange.insert(id)
                continue
            }
            if let d = note.deleted ?? note.stopped, Date().timeIntervalSince(d) > keepDeleted, versions.isEmpty, !note.foreign,
               note.deleted != nil || !note.holdsProject {
                remove(url)
                continue
            }
            out.notes[id] = note
            out.mentioned.formUnion(texts)
        }
        return out
    }

    nonisolated private static func readData(_ url: URL) -> Data? {
        var out: Data?
        var err: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &err) { out = try? Data(contentsOf: $0) }
        return out
    }

    nonisolated static func readNote(_ url: URL) -> Found {
        guard FileManager.default.fileExists(atPath: url.path) else { return .none }
        guard let d = readData(url), let n = try? ProjectCoder.decode(Note.self, from: d) else { return .strange }
        return .note(n)
    }

    /// Changes the project's note in one go: nothing can come from another device between reading and writing it.
    /// `change` gets the note as it is now (nil: there's none) and returns the new one, or nil to leave it.
    nonisolated private static func rewrite(_ id: UUID, root: URL, _ change: (Found) throws -> Note?) throws {
        let dir = notesDir(root)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(id.uuidString + ".json")
        var err: NSError?
        var inner: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forMerging, error: &err) { u in
            do {
                var found = Found.none
                if FileManager.default.fileExists(atPath: u.path) {
                    found = (try? ProjectCoder.decode(Note.self, from: Data(contentsOf: u))).map(Found.note) ?? .strange
                }
                guard let n = try change(found) else { return }
                try ProjectCoder.encode(n).write(to: u, options: .atomic)
            } catch { inner = error }
        }
        if let e = err ?? inner { throw e }
    }

    /// The files a project in iCloud needs: what its note lists, and what anything else in it names.
    nonisolated private static func files(of n: Note, root: URL) -> [String: Int64] {
        guard let data = try? ProjectCoder.encode(n.project), let texts = Mentions.texts(in: data) else { return n.media }
        let remade = Set(n.reversed.map(\.file))
        let named = Mentions.files(names(mediaDir(root)), in: texts, loosely: n.foreign).subtracting(remade)
        return n.media.merging(named.map { ($0, Int64(0)) }) { a, _ in a }
    }

    nonisolated private static func remove(_ url: URL) {
        var err: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forDeleting, error: &err) {
            try? FileManager.default.removeItem(at: $0)
        }
    }

    /// Copies a local file into iCloud (a clone on the same disk: no extra space here, and the file stays).
    nonisolated private static func put(_ src: URL, into dir: URL) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(src.lastPathComponent)
        var err: NSError?
        var inner: Error?
        NSFileCoordinator().coordinate(writingItemAt: dest, options: .forReplacing, error: &err) { d in
            do {
                if FileManager.default.fileExists(atPath: d.path) { return }
                try FileManager.default.copyItem(at: src, to: d)
            } catch { inner = error }
        }
        if let e = err ?? inner { throw e }
    }

    /// Sends the project: the media / fonts / LUTs iCloud doesn't have yet, then its note. Unless iCloud holds a
    /// change this device hasn't seen (`compare`) or a note this version doesn't understand (`tooNew`).
    /// `create`: may start syncing it (switch on, or picked here); otherwise only a live note is updated.
    /// `force`: also over a deleted or stopped note.
    nonisolated static func push(_ p: Project, root: URL, base: Double?, device: String, create: Bool, force: Bool,
                                 aside: AsideVersions) throws -> Wrote {
        let fm = FileManager.default
        let dir = notesDir(root)
        let noteURL = dir.appendingPathComponent(p.id.uuidString + ".json")
        let placeholder = dir.appendingPathComponent("." + p.id.uuidString + ".json.icloud")
        /// What the note there says about sending ours over it. Nil: go.
        func stands(_ found: Found) -> Wrote? {
            switch found {
            case .none: return create ? nil : .stopped
            case .strange: return .tooNew
            case .note(let n):
                if n.foreign { return .compare }
                if n.deleted == nil, n.stopped != nil, !create { return .stopped }
                let seen = SyncRules.same(n.modified.timeIntervalSince1970, p.modified.timeIntervalSince1970)
                    || (base.map { SyncRules.same(n.modified.timeIntervalSince1970, $0) } ?? false)
                if n.live, !seen { return .compare }
                if n.deleted != nil, !force { return .compare }
                return nil
            }
        }
        if fm.fileExists(atPath: noteURL.path) || fm.fileExists(atPath: placeholder.path) {
            guard isCurrent(noteURL), aside.of(noteURL).isEmpty else { return .compare }
        }
        if let no = stands(readNote(noteURL)) { return no }

        let parts = ProjectFile.contents(of: p)
        let remade = Set(parts.reversed.map(\.file))
        // every file it needs is named in the note, also one that is neither here nor there yet (nobody may clean it
        // up when it comes); what iCloud doesn't have yet goes up now, once
        let have = names(mediaDir(root))
        var media: [String: Int64] = [:]
        let named = p.mediaFiles.union(parts.media.map(\.lastPathComponent)).union(have.intersection(parts.mentioned))
        for name in named.subtracting(remade) where ProjectFile.safeName(name) {
            let url = Paths.mediaURL(name)
            let local = fm.fileExists(atPath: url.path)
            if local, !have.contains(name) { try put(url, into: mediaDir(root)) }
            media[name] = local ? ProjectFile.size(url) : 0
        }
        let haveFonts = names(fontsDir(root))
        for f in parts.fonts where !haveFonts.contains(f.lastPathComponent) { try put(f, into: fontsDir(root)) }
        let haveLUTs = names(lutsDir(root))
        for l in parts.luts where !haveLUTs.contains(l.lastPathComponent) { try put(l, into: lutsDir(root)) }
        var project = p
        if !p.isSealed { project.cloudPhotos = nil }
        let need = p.sealed.map { ($0.format, $0.needs) } ?? ProjectFormat.needed(by: p)

        var out = Wrote.done
        // the files took a while: the note is looked at again right as it is written
        guard isCurrent(noteURL) else { return .compare }
        try rewrite(p.id, root: root) { found in
            if let no = stands(found) { out = no; return nil }
            let was = found.note
            var n = Note(id: p.id, name: p.name, modified: p.modified, device: device, deleted: nil, project: project, media: media,
                         fonts: parts.fonts.map(\.lastPathComponent), luts: parts.luts.map(\.lastPathComponent), reversed: parts.reversed)
            n.extra = was?.extra ?? Extra()
            n.format = need.0
            n.needs = need.1
            n.history = SyncRules.history(after: was?.side, base: base, now: p.modified)
            return n
        }
        return out
    }

    /// Deleted everywhere (date) or back (nil): the note says so.
    nonisolated static func mark(_ id: UUID, deleted: Date?, root: URL) {
        edit(id, root: root) { $0.deleted = deleted; return true }
    }

    /// Changes a note in iCloud (waits for it to be here first; never one this version doesn't understand).
    /// `change` says whether it changed anything (nothing is written otherwise).
    nonisolated private static func edit(_ id: UUID, root: URL, _ change: (inout Note) -> Bool) {
        let url = notesDir(root).appendingPathComponent(id.uuidString + ".json")
        guard (try? wait(url)) != nil else { return }
        try? rewrite(id, root: root) { found in
            guard var n = found.note, !n.foreign, change(&n) else { return nil }
            return n
        }
    }

    /// Deleted for good: the note keeps only that.
    nonisolated private static func purge(_ id: UUID, root: URL) {
        edit(id, root: root) { n in
            // another device brought it back meanwhile: it stays (it used to go from every device, audit 1.5.2)
            guard n.deleted != nil else { return false }
            n.purged = Date()
            n.slim()
            return true
        }
    }

    /// Not synced any more. `here`: this device has the project, so the note can let go of it (otherwise the note may
    /// be the only place that still holds it, and keeps it).
    nonisolated private static func stop(_ id: UUID, root: URL, here: Bool) {
        edit(id, root: root) { n in
            guard n.live else { return false }
            n.stopped = Date()
            if here { n.slim() }
            return true
        }
    }

    /// The switch went off: every live note becomes a stopped one.
    nonisolated private static func stopAll(_ root: URL, here: Set<UUID>) {
        let dir = notesDir(root)
        for n in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] {
            let name = cleanName(n)
            guard name.hasSuffix(".json"), let id = UUID(uuidString: String(name.dropLast(5))) else { continue }
            stop(id, root: root, here: here.contains(id))
        }
    }

    /// Takes one media file from iCloud into the app's Media folder.
    nonisolated private static func fetch(_ name: String, root: URL) -> Bool {
        let fm = FileManager.default
        let src = mediaDir(root).appendingPathComponent(name)
        let dest = Paths.mediaURL(name)
        if fm.fileExists(atPath: dest.path) { return true }
        guard (try? wait(src)) != nil else { return false }
        try? fm.createDirectory(at: Paths.media, withIntermediateDirectories: true)
        let part = fm.temporaryDirectory.appendingPathComponent("incoming-" + UUID().uuidString)
        var ok = false
        var err: NSError?
        NSFileCoordinator().coordinate(readingItemAt: src, options: [], error: &err) { s in
            ok = (try? fm.copyItem(at: s, to: part)) != nil
        }
        guard ok else {
            try? fm.removeItem(at: part)
            return false
        }
        do {
            try fm.moveItem(at: part, to: dest)
            // new on this device: clean up leaves it alone until the project is saved
            try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: dest.path)
        } catch {
            try? fm.removeItem(at: part)
            return fm.fileExists(atPath: dest.path)
        }
        return true
    }

    /// Imported fonts a project needs that aren't here: temporary copies for FontLibrary to take in.
    nonisolated private static func fetchFonts(_ names: [String], root: URL) -> [URL] {
        let fm = FileManager.default
        var out: [URL] = []
        for name in names where ProjectFile.safeName(name)
            && !fm.fileExists(atPath: FontLibrary.folder.appendingPathComponent(name).path) {
            let src = fontsDir(root).appendingPathComponent(name)
            guard (try? wait(src)) != nil else { continue }
            let temp = fm.temporaryDirectory.appendingPathComponent("SyncFont-" + UUID().uuidString, isDirectory: true)
            try? fm.createDirectory(at: temp, withIntermediateDirectories: true)
            var err: NSError?
            NSFileCoordinator().coordinate(readingItemAt: src, options: [], error: &err) { s in
                let copy = temp.appendingPathComponent(name)
                if (try? fm.copyItem(at: s, to: copy)) != nil { out.append(copy) }
            }
        }
        return out
    }

    /// Imported LUTs a project needs that aren't here.
    nonisolated private static func fetchLUTs(_ names: [String], root: URL) {
        let fm = FileManager.default
        let folder = LUTLibrary.folder
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in names where ProjectFile.safeName(name) && !fm.fileExists(atPath: folder.appendingPathComponent(name).path) {
            let src = lutsDir(root).appendingPathComponent(name)
            guard (try? wait(src)) != nil else { continue }
            var err: NSError?
            NSFileCoordinator().coordinate(readingItemAt: src, options: [], error: &err) { s in
                try? fm.copyItem(at: s, to: folder.appendingPathComponent(name))
            }
        }
    }

    /// Cloud files no note needs: noted the first time, removed once they've been unneeded for a day.
    nonisolated static func cleanUp(_ root: URL, needed: Set<String>, orphans: [String: Double]) -> [String: Double] {
        let now = Date().timeIntervalSince1970
        var next: [String: Double] = [:]
        let folders: [(dir: URL, kind: String)] = [(mediaDir(root), "m"), (fontsDir(root), "f"), (lutsDir(root), "l")]
        for f in folders {
            for name in names(f.dir) where !needed.contains(name) {
                let key = f.kind + "/" + name
                let since = orphans[key] ?? now
                if now - since > orphanGrace {
                    remove(f.dir.appendingPathComponent(name))
                } else {
                    next[key] = since
                }
            }
        }
        return next
    }

    /// The first 1.2 test builds kept light .bbc backups in Documents, Deleted/ and Sync/: they go.
    nonisolated private static func leaveOldLayout(_ root: URL) {
        let fm = FileManager.default
        let docs = root.appendingPathComponent("Documents", isDirectory: true)
        for n in (try? fm.contentsOfDirectory(atPath: docs.path)) ?? [] {
            let name = cleanName(n)
            if ProjectFile.isProjectFile(URL(fileURLWithPath: name)) { remove(docs.appendingPathComponent(name)) }
        }
        remove(root.appendingPathComponent("Deleted", isDirectory: true))
        remove(root.appendingPathComponent("Sync", isDirectory: true))
    }

    /// Waits until an iCloud file is on this device (gives up after ten minutes).
    nonisolated private static func wait(_ url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path), isCurrent(url) { return }
        try FileManager.default.startDownloadingUbiquitousItem(at: url)
        let start = Date()
        while true {
            if Date().timeIntervalSince(start) > 600 { throw CocoaError(.fileReadUnknown) }
            var u = url
            u.removeAllCachedResourceValues()
            let v = try u.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey, .ubiquitousItemDownloadingErrorKey])
            if v.ubiquitousItemDownloadingStatus == .current { return }
            if let e = v.ubiquitousItemDownloadingError { throw e }
            Thread.sleep(forTimeInterval: 0.3)
        }
    }

    /// Waits until an iCloud Drive file is on this device (opening a shared project file from iCloud Drive).
    nonisolated static func download(_ url: URL, progress: Progress) async throws {
        try FileManager.default.startDownloadingUbiquitousItem(at: url)
        while true {
            if progress.isCancelled { throw CancellationError() }
            var u = url
            u.removeAllCachedResourceValues()
            let v = try u.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey, .ubiquitousItemDownloadingErrorKey])
            if v.ubiquitousItemDownloadingStatus == .current { return }
            if let e = v.ubiquitousItemDownloadingError { throw e }
            try await Task.sleep(nanoseconds: 400_000_000)
        }
    }
}
