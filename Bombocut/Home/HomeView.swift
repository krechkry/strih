import SwiftUI
import PhotosUI
import Photos
import UniformTypeIdentifiers

struct HomeView: View {
    /// The trial is over: projects only open to be exported as they are, nothing new gets made.
    var exportOnly = false
    @EnvironmentObject private var store: ProjectStore
    @State private var exporting: Project?
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var showFiles = false
    @State private var showGallery = false
    @State private var systemPicker = false
    @State private var importing = false
    @State private var importError: String?
    @State private var confirmConvert: [URL]?     // old camera files picked: waiting for "proceed?"
    /// Picked files imported before: waiting for "skip them / use them again".
    @State private var alreadyPicked: AlreadyPicked?
    @State private var convertStatus: String?
    /// The import checklist while a new project's clips come in (one row per clip).
    @State private var work: WorkSteps?
    @State private var importNote: String?        // files left out of the new project, shown when naming it
    @State private var openProject: Project?
    /// A project being checked against iCloud before it opens (Sync projects).
    @State private var checking: UUID?
    @State private var goneElsewhere = false
    @State private var renaming: Project?
    @State private var deleting: Project?
    @State private var renameText = ""
    @StateObject private var logAsk = LogAsk()   // LOG clips picked: convert them or not
    @State private var naming: Project?        // just created: give it a name or keep the suggested one
    @State private var newName = ""
    @AppStorage("onboarded") private var onboarded = false
    @State private var showSetup = false
    @State private var showSettings = false
    @State private var showStorage = false
    @State private var showAbout = false
    @ObservedObject private var speech = SpeechModels.shared
    @State private var selecting = false
    @State private var selected: Set<UUID> = []
    @State private var confirmDeleteSelected = false
    @StateObject private var transfer = ProjectTransfer()
    @ObservedObject private var sync = CloudBackup.shared
    @AppStorage("projectSort") private var sort = ProjectSort.modified
    /// Why a project's red cloud is red (tapped).
    @State private var syncTrouble: String?
    /// Mac: the Find a feature window is open (block 27).
    @State private var finding = false
    /// Mac: the search field above the projects (block 30), and Cmd+F into it.
    @State private var projectSearch = ""
    @FocusState private var searchFocused: Bool
    /// A Helper guide is running (the project menu stays shut).
    @ObservedObject private var helperLock = HelperLock.shared

    var body: some View {
        deleteDialogs(dialogs(stack))
            .modifier(ProjectTransferLayer(transfer: transfer, store: store) { openProject = $0 })
            // Mac: Find a feature (Shift+Space) on the home screen: the app's own actions (block 27)
            .overlay {
                if finding && openProject == nil {
                    FeatureFinderView(features: FeatureCatalog.home(homeKeys)) { finding = false }
                        .environment(\.mac, MacMetrics.live)   // the View menu's Control size, like the editor
                }
            }
            .focusedSceneValue(\.homeKeys, homeKeys)
            .onAppear { linkForClaude() }
    }

    /// Claude (MCP, Mac): the project list, and opening a project the way a tap on it does.
    private func linkForClaude() {
        BomboLink.store = store
        BomboLink.openProject = { p in fromHome { open(p) } }
    }

    /// The File menu and ⌘, (iPad and Mac menu bar).
    private var homeKeys: HomeKeys {
        let covered = showGallery || systemPicker || showFiles || importing || work != nil || exporting != nil
            || showSettings || showStorage || showAbout || showSetup || naming != nil || renaming != nil
            || confirmConvert != nil || alreadyPicked != nil || finding
        return HomeKeys(enabled: !covered, canCreate: !exportOnly,
                        newProject: { fromHome { showGallery = true } },
                        importFiles: { fromHome { showFiles = true } },
                        settings: { showSettings = true },
                        findFeature: Device.mac ? { finding = true } : nil)
    }

    /// Closes an open editor first (like its back button), then does `action` once home is showing again.
    private func fromHome(_ action: @escaping () -> Void) {
        guard openProject != nil else { action(); return }
        openProject = nil
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            action()
        }
    }

    private var stack: some View {
        NavigationStack {
            homeContent
            .background(Theme.bg)
            .navigationTitle(selecting ? String.localizedStringWithFormat(loc("%lld selected"), selected.count) : "BOMBOCUT")
            .navigationBarTitleDisplayMode(.inline)
            // Mac: the desktop home has its own bar with Storage and Settings in sight (block 30)
            .toolbar(Device.mac ? .hidden : .automatic, for: .navigationBar)
            .overlay(alignment: .bottom) { if selecting { selectionBar } }
            .toolbar {
                // the name in the middle of the bar, bold
                if !selecting {
                    ToolbarItem(placement: .principal) {
                        Text("BOMBOCUT").font(.ms(22, weight: .heavy)).foregroundStyle(.white)
                    }
                }
                if selecting {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(selected.count == store.projects.count ? loc("Select none") : loc("Select all")) {
                            selected = selected.count == store.projects.count ? [] : Set(store.projects.map(\.id))
                        }
                        .font(.pBody.weight(.semibold))
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(loc("Done")) { withAnimation(.snappy) { selecting = false; selected = [] } }.macDefaultAction()
                            .font(.pBody.weight(.bold))
                    }
                } else {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showAbout = true } label: { HomeBarIcon(name: "info.circle") }
                        .tint(.white)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 6) {
                        // Bombo first, before Storage (Krystof 2026-12-05)
                        HelperButton(anchor: HelperAnchor.homeHelp, compact: true)
                        SyncActivity { showSettings = true }
                        // every icon in the same 32 pt box, glyph sizes tuned by eye so they weigh the same (2026-12-15): the wide drive a point smaller
                        Button { showStorage = true } label: { HomeBarIcon(name: "internaldrive", size: HomeBarIcon.glyph - 1) }
                            .helperAnchor(HelperAnchor.homeStorage)
                        Button { showSettings = true } label: { HomeBarIcon(name: "gearshape") }
                            .helperAnchor(HelperAnchor.homeSettings)
                    }
                    .tint(.white)
                }
                }
            }
            .onAppear {
                if Demo.mode == "setup" { showSetup = true }
                if Demo.mode == "settings" { showSettings = true }
                if Demo.mode == "findhome" { finding = true }
                if Demo.mode == "storage" { showStorage = true }
            }
            .navigationDestination(item: $openProject) { p in
                EditorView(project: p, store: store) { openProject = nil }
                    .toolbar(.hidden, for: .navigationBar)
            }
            .task { await runDemoIfRequested() }
            // the first time (and once after the update that brought the Helper): the home screen tour
            .task { if !exportOnly && onboarded { await Helper.shared.welcomeIfDue() } }
            // a guide needs Settings or Storage: the Helper opens them like the buttons do (only on home)
            .onReceive(HelperRouter.shared.requests) { r in
                guard openProject == nil, !HelperAnchors.shared.practice else { return }
                switch r {
                case .settings: showSettings = true
                case .storage: showStorage = true
                default: break
                }
            }
            .onChange(of: pickerItems) { _, items in
                guard !items.isEmpty else { return }
                pickerItems = []
                Task { await importFromPhotos(items) }
            }
            .fullScreenCover(isPresented: $showGallery) {
                MediaPicker(title: "New project") { assets in
                    Task { await importFromAssets(assets) }
                } fallback: { systemPicker = true }
            }
            .photosPicker(isPresented: $systemPicker, selection: $pickerItems, maxSelectionCount: 50, selectionBehavior: .ordered,
                          matching: .any(of: [.videos, .images]), preferredItemEncoding: .current)
            .fileImporter(isPresented: $showFiles, allowedContentTypes: [.movie, .image, .bombocutProject] + LegacyVideo.pickerTypes + (Device.mac ? [.folder] : []), allowsMultipleSelection: true) { result in
                guard case .success(let urls) = result else { return }
                Task { await importFromFiles(FolderFiles.expand(urls)) }
            }
        }
        // Mac and iPad: videos and pictures dragged in from the Finder make a new project, projects are added
        .fileDrop("Drop to make a new project") { urls in
            guard work == nil, !importing else { return }
            Task { await importFromFiles(urls) }
        }
        // over the whole screen, the bar too (the waiting game uses all of it)
        .overlay {
            if let work {
                ImportWaitView(work: work) {
                    // the import stops before its next clip; the card goes now
                    work.cancel()
                    self.work = nil
                    importing = false
                }
                // the Helper steps aside while clips come in
                .helperAnchor(HelperAnchor.homeBusy)
            } else if importing {
                ProgressView { if let convertStatus { Text(convertStatus) } else { Text("Checking the files…") } }
                    .padding(24)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                    .helperAnchor(HelperAnchor.homeBusy)
            }
        }
    }

    /// iPhone and iPad: the list. Mac: the desktop home (block 30, `macHome`).
    @ViewBuilder
    private var homeContent: some View {
        if Device.mac {
            macHome
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    TrialPill()
                    if !exportOnly {
                        downloadBanner
                        newProjectCard
                            .helperAnchor(HelperAnchor.homeNew)
                    }
                    IncomingRows()
                    if !store.projects.isEmpty {
                        projectsHeader
                        LazyVStack(spacing: 10) {
                            ForEach(sort.sorted(store.projects)) { p in
                                ProjectRow(project: p, selecting: selecting, selected: selected.contains(p.id)) {
                                    syncTrouble = sync.failure(p.id) ?? sync.problem
                                }
                                    .opacity(checking == p.id ? 0.5 : 1)
                                    .onTapGesture {
                                        if selecting {
                                            if selected.contains(p.id) { selected.remove(p.id) } else { selected.insert(p.id) }
                                        } else if exportOnly {
                                            exporting = p
                                        } else {
                                            open(p)
                                        }
                                    }
                                    .contextMenu {
                                        // not while a guide runs: the menu would carry the user away from it
                                        if !selecting && !helperLock.on {
                                            Button("Select", systemImage: "checkmark.circle") {
                                                withAnimation(.snappy) { selecting = true; selected = [p.id] }
                                            }
                                            Button("Rename", systemImage: "pencil") { renameText = p.name; renaming = p }
                                            Button("Duplicate", systemImage: "plus.square.on.square") {
                                                withAnimation(.snappy) { _ = store.duplicate(p) }
                                            }
                                            Button("Share project", systemImage: "square.and.arrow.up") { transfer.ask([p]) }
                                            syncButton(p)
                                            Button("Delete", systemImage: "trash", role: .destructive) { deleting = p }
                                        }
                                    }
                            }
                        }
                        .helperAnchor(HelperAnchor.homeProjects)
                    }
                }
                .padding(16)
                .padding(.bottom, selecting ? 80 : 0)
                .readableWidth()
            }
        }
    }

    private func tapped(_ p: Project) {
        if selecting {
            if selected.contains(p.id) { selected.remove(p.id) } else { selected.insert(p.id) }
        } else if exportOnly {
            exporting = p
        } else {
            open(p)
        }
    }

    @ViewBuilder
    private func projectMenu(_ p: Project) -> some View {
        // not while a guide runs: the menu would carry the user away from it
        if !selecting && !helperLock.on {
            Button("Select", systemImage: "checkmark.circle") {
                withAnimation(.snappy) { selecting = true; selected = [p.id] }
            }
            Button("Rename", systemImage: "pencil") { renameText = p.name; renaming = p }
            Button("Duplicate", systemImage: "plus.square.on.square") {
                withAnimation(.snappy) { _ = store.duplicate(p) }
            }
            Button("Share project", systemImage: "square.and.arrow.up") { transfer.ask([p]) }
            syncButton(p)
            Button("Delete", systemImage: "trash", role: .destructive) { deleting = p }
        }
    }

    /// "PROJECTS" with the sort menu on its right.
    private var projectsHeader: some View {
        HStack {
            Text("Projects")
                .font(.pFootnote.weight(.semibold))
                .textCase(.uppercase)
                .foregroundStyle(Theme.muted)
            Spacer()
            Menu {
                Picker(selection: $sort) {
                    ForEach(ProjectSort.allCases) { o in
                        Label(loc(o.title), systemImage: o.icon).tag(o)
                    }
                } label: { EmptyView() }
                .pickerStyle(.inline)
            } label: {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.pFootnote.weight(.bold))
                    .foregroundStyle(Theme.muted)
                    .frame(width: 32, height: 26)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(loc("Sort by"))
        }
        .padding(.top, 6)
    }

    /// With Sync projects off, each project can sync on its own: Sync / Stop syncing.
    @ViewBuilder
    private func syncButton(_ p: Project) -> some View {
        if !CloudBackup.enabled {
            if sync.isSynced(p.id) {
                Button("Stop syncing", systemImage: "icloud.slash") { sync.stopSyncing([p.id]) }
            } else {
                Button("Sync", systemImage: "icloud") { sync.startSyncing([p.id]) }
            }
        }
    }

    /// Selecting projects: delete them together.
    private var selectionBar: some View {
        HStack(spacing: 12) {
            Text(String.localizedStringWithFormat(loc("%lld selected"), selected.count)).font(.pSubheadline.weight(.bold))
            Spacer()
            Button { shareSelected() } label: {
                Label("Share", systemImage: "square.and.arrow.up")
                    .font(.pSubheadline.weight(.bold)).foregroundStyle(.white)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .padding(.horizontal, 16).frame(height: 40)
                    .background(Theme.panel2.opacity(selected.isEmpty ? 0.5 : 1), in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(selected.isEmpty)
            Button(role: .destructive) { confirmDeleteSelected = true } label: {
                Label("Delete", systemImage: "trash")
                    .font(.pSubheadline.weight(.bold)).foregroundStyle(.white)
                    .padding(.horizontal, 16).frame(height: 40)
                    .background(selected.isEmpty ? Color.red.opacity(0.35) : Color.red, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(selected.isEmpty)
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18))
        .padding(.horizontal, 12).padding(.bottom, 8)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    /// The selected projects, one .bbc file each, in one share sheet.
    private func shareSelected() {
        let picked = store.projects.filter { selected.contains($0.id) }
        withAnimation(.snappy) { selecting = false; selected = [] }
        transfer.ask(picked)
    }

    /// Sheets and alerts, kept apart so the compiler can check the body quickly.
    private func dialogs<V: View>(_ v: V) -> some View {
        v
        .alert(String.localizedStringWithFormat(loc("Delete %lld projects?"), selected.count),
               isPresented: Binding(get: { confirmDeleteSelected && !anySelectedSynced }, set: { if !$0 { confirmDeleteSelected = false } })) {
            Button("Delete forever", role: .destructive) {
                for p in store.projects where selected.contains(p.id) { store.delete(p) }
                selected = []
                selecting = false
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("They disappear forever, together with their imported videos. There is no trash bin. Your originals in Photos stay.")
        }
        .sheet(isPresented: $showSetup, onDismiss: { onboarded = true }) {
            LanguageSetupView(firstLaunch: true).presentationDetents([.large])
        }
        .alert("Deleted on another device", isPresented: $goneElsewhere) {
            Button("OK", role: .cancel) {}.macDefaultAction()
        } message: {
            Text("This project was deleted everywhere. You can bring it back for 30 days in Settings > iCloud > Recently deleted.")
        }
        .alert("Sync problem", isPresented: Binding(get: { syncTrouble != nil }, set: { if !$0 { syncTrouble = nil } })) {
            Button("OK", role: .cancel) {}.macDefaultAction()
        } message: { Text(verbatim: syncTrouble ?? "") }
        .alert("Delete this project?", isPresented: Binding(get: { deleting.map { !sync.isSynced($0.id) } ?? false }, set: { if !$0 { deleting = nil } }),
               presenting: deleting) { p in
            Button("Delete forever", role: .destructive) { store.delete(p) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("It disappears forever, together with its imported videos. There is no trash bin. Your originals in Photos stay.")
        }
        .sheet(isPresented: $showAbout) { AboutView() }
        .sheet(item: $exporting) { p in
            ExportSheet(project: p).presentationDetents([.large])
        }
        .sheet(isPresented: $showStorage) {
            StorageView().environmentObject(store)
        }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .logAsk(logAsk)
        .alert("Import failed", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button("OK", role: .cancel) {}.macDefaultAction()
        } message: { Text(importError ?? "") }
        .alert(String(format: loc("%lld of these are already in BOMBOCUT"), alreadyPicked?.already.count ?? 0),
               isPresented: Binding(get: { alreadyPicked != nil }, set: { if !$0 { alreadyPicked = nil } })) {
            Button("Skip them") { continueAfterAlready(skip: true) }.macDefaultAction()
            Button("Use them again") { continueAfterAlready(skip: false) }
            Button("Cancel", role: .cancel) { alreadyPicked = nil }
        } message: {
            Text("You imported them before. Skip them, or use them again: nothing gets converted or copied twice.")
        }
        .alert("BOMBOCUT needs to convert your old ass files to a usable format, proceed?",
               isPresented: Binding(get: { confirmConvert != nil }, set: { if !$0 { confirmConvert = nil } })) {
            Button("Proceed") {
                let files = confirmConvert ?? []
                confirmConvert = nil
                Task { await importPickedFiles(files) }
            }
            .macDefaultAction()
            Button("Cancel", role: .cancel) { confirmConvert = nil }
        } message: {
            Text("It can take a little while. Your original files stay as they are.")
        }
        .alert("Name your project", isPresented: Binding(get: { naming != nil }, set: { if !$0 && naming != nil { openNamed(false) } })) {
            TextField(naming?.name ?? "", text: $newName)
            Button("Save") { openNamed(true) }.macDefaultAction()
            Button("Skip", role: .cancel) { openNamed(false) }
        } message: {
            Text((importNote.map { $0 + "\n\n" } ?? "") + String(format: loc("Leave it empty to keep “%@”. You can rename it after export."), naming?.name ?? ""))
        }
        .alert("Rename project", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $renameText)
            Button("Save") { if let r = renaming { store.rename(r, to: renameText) } }.macDefaultAction()
            Button("Cancel", role: .cancel) {}
        }
    }

    /// With Sync projects on, deleting asks where: this device only, or every device.
    private func deleteDialogs<V: View>(_ v: V) -> some View {
        v
        .confirmationDialog("Delete this project?",
                            isPresented: Binding(get: { deleting.map { sync.isSynced($0.id) } ?? false }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { p in
            Button("Remove from this device") { CloudBackup.shared.removeHere(p, store: store) }
            Button("Delete everywhere", role: .destructive) { CloudBackup.shared.deleteEverywhere(p, store: store) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Remove from this device keeps it in iCloud and on your other devices. Delete everywhere removes it from all your devices; you can still get it back for 30 days in Settings > iCloud > Recently deleted.")
        }
        .confirmationDialog(String.localizedStringWithFormat(loc("Delete %lld projects?"), selected.count),
                            isPresented: Binding(get: { confirmDeleteSelected && anySelectedSynced },
                                                 set: { if !$0 { confirmDeleteSelected = false } }),
                            titleVisibility: .visible) {
            Button("Remove from this device") { deleteSelected(everywhere: false) }
            Button("Delete everywhere", role: .destructive) { deleteSelected(everywhere: true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Remove from this device keeps them in iCloud and on your other devices. Delete everywhere removes them from all your devices; you can still get them back for 30 days in Settings > iCloud > Recently deleted.")
        }
    }

    private var anySelectedSynced: Bool { selected.contains { sync.isSynced($0) } }

    private func deleteSelected(everywhere: Bool) {
        for p in store.projects where selected.contains(p.id) {
            if !sync.isSynced(p.id) {
                store.delete(p)
            } else if everywhere { CloudBackup.shared.deleteEverywhere(p, store: store) } else { CloudBackup.shared.removeHere(p, store: store) }
        }
        selected = []
        selecting = false
    }

    /// The speech model download: progress, and Pause / Resume (it keeps going with the phone locked).
    @ViewBuilder
    private var downloadBanner: some View {
        let m = SpeechModel.parakeet
        let (f, paused, failed): (Double?, Bool, Bool) = {
            switch speech.state(m) {
            case .downloading(let f): return (f, false, false)
            case .paused(let f): return (f, true, false)
            case .failed: return (ModelDownload.shared.fraction, false, true)
            default: return (nil, false, false)
            }
        }()
        if let f, !(failed && f <= 0) {
            HStack(spacing: 12) {
                Image(systemName: "waveform.badge.mic").foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 6) {
                    Text(paused ? String(format: loc("Speech model paused at %lld %%"), Int(f * 100))
                         : failed ? String(format: loc("Speech model stopped at %lld %%"), Int(f * 100))
                         : speech.waitingForNetwork ? String(format: loc("Waiting for the network · %lld %%"), Int(f * 100))
                         : String(format: loc("Downloading speech model %lld %%"), Int(f * 100)))
                        .font(.pSubheadline.weight(.bold))
                    ProgressView(value: f).tint(paused || failed ? Theme.muted : Theme.accent)
                }
                Button {
                    if paused || failed { speech.resume(m) } else { speech.pause(m) }
                } label: {
                    Image(systemName: paused || failed ? "play.fill" : "pause.fill")
                        .font(.pSubheadline.weight(.heavy))
                        .foregroundStyle(paused || failed ? .black : .white)
                        .frame(width: 38, height: 38)
                        .background(paused || failed ? Theme.accent : Theme.panel2, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(loc(paused || failed ? "Resume download" : "Pause download"))
            }
            .padding(14)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
        }
    }

    private var newProjectCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("New project").font(.pTitle3.weight(.semibold))
            HStack(spacing: 10) {
                Button { showGallery = true } label: {
                    Label("Photos", systemImage: "photo.on.rectangle")
                        .font(.pBody.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(Theme.accent, in: RoundedRectangle(cornerRadius: 12))
                        .foregroundStyle(.black)
                }
                .buttonStyle(.plain)
                .helperAnchor(HelperAnchor.homePhotos)
                Button { showFiles = true } label: {
                    Label("Files", systemImage: "folder")
                        .font(.pBody.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .helperAnchor(HelperAnchor.homeFiles)
            }
            Text("Pick clips in the order you want them. Original quality is kept.")
                .font(.pFootnote).foregroundStyle(Theme.muted)
        }
        .padding(16)
        // the same corners as every other card in the column (2026-12-15)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.line))
    }

    private func runDemoIfRequested() async {
        guard let mode = Demo.mode else { return }
        var p = store.projects.first
        if p == nil {
            let names = mode == "longbench" ? ["long.mp4"] : ["demo1.mp4", "demo2.mp4", "demo3.mp4"]
            let urls = names.map { Paths.mediaURL($0) }
                .filter { FileManager.default.fileExists(atPath: $0.path) }
            let (clips, size) = await Media.makeClips(from: urls)
            guard !clips.isEmpty else { return }
            var np = Project(name: "Parta sklepark edit")
            np.clips = clips
            np.canvas = Media.canvas(for: size)
            store.save(np)
            p = np
        }
        if mode != "home", mode != "settings", mode != "storage", mode != "findhome", !mode.hasPrefix("bombo"), let p { openProject = p }
        if mode.hasPrefix("bombo") { await HelperDemo.run(mode) }
    }

    /// The import's card goes once it's over (a cancelled one may finish after a new one started: that one stays).
    private func finished(_ w: WorkSteps) {
        guard work === w || work == nil else { return }
        importing = false
        convertStatus = nil
        work = nil
    }

    private func importFromPhotos(_ items: [PhotosPickerItem]) async {
        importing = true
        let w = WorkSteps(title: "Importing media", steps: items.indices.map { String(format: loc("Item %lld"), $0 + 1) })
        work = w
        defer { finished(w) }
        var urls: [URL] = [], rows: [Int] = []
        for (k, item) in items.enumerated() {
            if w.cancelled { break }
            w.working(k, loc("Copying into BOMBOCUT…"))
            if let url = await Media.load(item) { urls.append(url); rows.append(k) } else { w.failed(k, loc("Couldn't get it from Photos")) }
        }
        await create(from: urls, rows: rows, work: w)
    }

    private func importFromAssets(_ assets: [PHAsset]) async {
        importing = true
        let w = Media.importSteps(assets, title: "Importing media")
        work = w
        defer { finished(w) }
        let (clips, firstSize) = await Media.makeClips(from: assets, work: w)
        await create(clips: clips, firstSize: firstSize, work: w)
    }

    /// Old camera files (AVCHD, AVI, MKV) get converted: ask first.
    private func importFromFiles(_ all: [URL]) async {
        // .bbc files are whole projects: added as they are, the rest makes a new project
        let projects = all.filter(ProjectFile.isProjectFile)
        if !projects.isEmpty { transfer.add(projects, to: store) }
        // a folder's sounds don't make a project of their own (they can be added inside it)
        let picked = all.filter { !ProjectFile.isProjectFile($0) && !(Device.mac && FileDrop.isSound($0)) }
        guard !picked.isEmpty else { return }
        importing = true
        let check = await Media.checkPicked(picked)
        importing = false
        if !check.already.isEmpty {
            alreadyPicked = AlreadyPicked(all: picked, already: check.already, convert: check.convert)
        } else if check.convert > 0 {
            confirmConvert = picked
        } else {
            await importPickedFiles(picked)
        }
    }

    /// Files from the Files app that were imported before: skip them, or use their copies again.
    private func continueAfterAlready(skip: Bool) {
        guard let a = alreadyPicked else { return }
        alreadyPicked = nil
        let known = Set(a.already)
        let files = skip ? a.all.filter { !known.contains($0) } : a.all
        guard !files.isEmpty else { return }
        if a.convert > 0 {
            confirmConvert = files
        } else {
            Task { await importPickedFiles(files) }
        }
    }

    private func importPickedFiles(_ picked: [URL]) async {
        importing = true
        let w = Media.importSteps(picked, title: "Importing media")
        work = w
        defer { finished(w) }
        let r = await Media.importFiles(picked, work: w)
        await create(from: r.urls, problems: r.problems, rows: r.rows, work: w)
    }

    private func create(from urls: [URL], problems: [String] = [], rows: [Int]? = nil, work: WorkSteps) async {
        let (clips, firstSize) = await Media.makeClips(from: urls, work: work, rows: rows)
        var problems = problems
        let unopened = urls.count - clips.count - work.problems.count
        if !problems.isEmpty && unopened > 0 {
            problems.append(String(format: loc("%lld files couldn't be opened."), unopened))
        }
        await create(clips: clips, firstSize: firstSize, problems: problems, work: work)
    }

    private func create(clips: [Clip], firstSize: CGSize?, problems: [String] = [], work: WorkSteps? = nil) async {
        // cancelled: no project, and the copies made for it go
        if work?.cancelled == true {
            for c in clips {
                let u = Paths.mediaURL(c.mediaFile)
                if !PhotosMedia.isShared(u) { try? FileManager.default.removeItem(at: u) }
            }
            return
        }
        let problems = problems + (work?.problems ?? [])
        importNote = problems.isEmpty ? nil : problems.joined(separator: "\n")
        guard !clips.isEmpty else {
            importError = problems.isEmpty ? loc("None of the picked files could be opened as video or picture.") : problems.joined(separator: "\n")
            importNote = nil
            return
        }
        // the waiting game is on: the ball goes into the card first
        await work?.waitForLanding()
        let clips = await logAsk.treat(clips)
        var p = Project(name: store.nextName())
        p.clips = clips
        p.canvas = Media.canvas(for: firstSize)
        store.save(p)
        newName = ""
        naming = p
    }

    /// Opens a project; with Sync projects on, only after a quick look at iCloud (deleted or newer on another
    /// device).
    private func open(_ p: Project) {
        guard sync.isSynced(p.id) else {
            openProject = p
            return
        }
        guard checking == nil else { return }
        checking = p.id
        Task {
            let fresh = await CloudBackup.shared.beforeOpening(p)
            checking = nil
            if let fresh { openProject = fresh } else { goneElsewhere = true }
        }
    }

    private func openNamed(_ custom: Bool) {
        guard var p = naming else { return }
        let n = newName.trimmingCharacters(in: .whitespaces)
        if custom && !n.isEmpty {
            store.rename(p, to: n)
            p.name = n
        }
        naming = nil
        importNote = nil
        openProject = p
    }
}

/// Projects coming down from iCloud (Sync projects): shown until every file is in, then they're real projects.
// MARK: Mac home (block 30)

/// Mac: a desktop home instead of the phone's narrow list (Krystof 2026-12-02: "empty, Storage and Settings
/// hidden"). A bar with the name, Storage, Settings and About as labelled buttons; under it the projects in a grid of
/// big previews, the first tile makes a new project (Files, Photos, or videos dragged in from the Finder). All sizes
/// on the type scale of `MacText.swift`, times View > Control size. iPhone and iPad keep the list.
extension HomeView {
    private var hm: MacMetrics { MacMetrics.live }

    var macHome: some View {
        VStack(spacing: 0) {
            macHomeBar
            Rectangle().fill(Theme.line).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: hm.pt(20)) {
                    // the beta / trial note, the speech model download, projects coming from other devices
                    VStack(alignment: .leading, spacing: hm.pt(10)) {
                        TrialPill()
                        if !exportOnly { downloadBanner }
                        IncomingRows()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    macProjectsHeader
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: hm.pt(320), maximum: hm.pt(480)), spacing: hm.pt(24), alignment: .top)],
                              alignment: .leading, spacing: hm.pt(24)) {
                        if !exportOnly && !selecting { MacNewProjectTile(photos: { showGallery = true }, files: { showFiles = true }) }
                        ForEach(macShownProjects) { p in
                            MacProjectCard(project: p, selecting: selecting, selected: selected.contains(p.id)) {
                                syncTrouble = sync.failure(p.id) ?? sync.problem
                            }
                            .opacity(checking == p.id ? 0.5 : 1)
                            .onTapGesture { tapped(p) }
                            .contextMenu { projectMenu(p) }
                        }
                    }
                    if !store.projects.isEmpty && macShownProjects.isEmpty {
                        Text(String(format: loc("No project is called \u{201E}%@\u{201C}."), projectSearch))
                            .font(.pSubheadline).foregroundStyle(Theme.muted)
                    }
                    if store.projects.isEmpty {
                        Text(loc("Your projects show up here. Drop videos from the Finder anywhere in this window to start one."))
                            .font(.pSubheadline).foregroundStyle(Theme.muted)
                    }
                }
                .padding(.horizontal, hm.pt(24))
                .padding(.top, hm.pt(24))
                .padding(.bottom, hm.pt(selecting ? 96 : 32))
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// Name on the left; Storage, Settings and About as labelled buttons on the right (they were bare icons).
    private var macHomeBar: some View {
        HStack(spacing: hm.pt(8)) {
            Text(verbatim: "BOMBOCUT").font(.pLargeTitle).foregroundStyle(.white)
            Spacer()
            if selecting {
                Button(selected.count == store.projects.count ? loc("Select none") : loc("Select all")) {
                    selected = selected.count == store.projects.count ? [] : Set(store.projects.map(\.id))
                }
                .buttonStyle(MacPill())
                Button(loc("Done")) { withAnimation(.snappy) { selecting = false; selected = [] } }
                    .buttonStyle(MacPill(lime: true))
                    .macDefaultAction()
            } else {
                SyncActivity { showSettings = true }
                macBarButton("Storage", "internaldrive") { showStorage = true }
                macBarButton("Settings", "gearshape") { showSettings = true }
                macBarButton("About", "info.circle") { showAbout = true }
            }
        }
        .padding(.horizontal, hm.pt(24))
        .frame(height: hm.pt(56))
        .background(Theme.bg)
    }

    private func macBarButton(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(loc(title), systemImage: icon) }
            .buttonStyle(MacPill())
            .help(loc(title))
    }

    /// The projects whose name has every typed word (case and accents don't matter), sorted.
    private var macShownProjects: [Project] {
        let words = projectSearch.split(separator: " ").map { $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        let all = sort.sorted(store.projects)
        guard !words.isEmpty else { return all }
        return all.filter { p in
            let name = p.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            return words.allSatisfy { name.contains($0) }
        }
    }

    /// The search field: magnifier, the text, a clear button. Cmd+F jumps in, Esc empties it.
    private var macSearchField: some View {
        HStack(spacing: hm.pt(6)) {
            Image(systemName: "magnifyingglass").font(.system(size: hm.pt(12), weight: .semibold)).foregroundStyle(Theme.muted)
            TextField(loc("Search projects"), text: $projectSearch)
                .textFieldStyle(.plain)
                .font(.pBody)
                .focused($searchFocused)
            if !projectSearch.isEmpty {
                Button { projectSearch = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: hm.pt(12))).foregroundStyle(Theme.muted)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, hm.pt(10))
        .frame(width: hm.pt(220), height: hm.pt(30))
        .background(Theme.panel2, in: Capsule())
        .background {
            Button("") { searchFocused = true }.keyboardShortcut("f", modifiers: .command).opacity(0)
        }
    }

    /// "Projects" and how many, the search and the sort menu on the right.
    private var macProjectsHeader: some View {
        HStack(alignment: .center, spacing: hm.pt(8)) {
            Text(loc("Projects")).font(.pTitle2)
            if !store.projects.isEmpty {
                Text(verbatim: "\(store.projects.count)").font(.pSubheadline).foregroundStyle(Theme.muted)
            }
            Spacer()
            if store.projects.count > 1 { macSearchField }
            if !store.projects.isEmpty {
                Menu {
                    Picker(selection: $sort) {
                        ForEach(ProjectSort.allCases) { o in Label(loc(o.title), systemImage: o.icon).tag(o) }
                    } label: { EmptyView() }
                    .pickerStyle(.inline)
                } label: {
                    Label(loc(sort.title), systemImage: "arrow.up.arrow.down")
                }
                .menuStyle(.button)
                .buttonStyle(MacPill())
                .fixedSize()
                .accessibilityLabel(loc("Sort by"))
            }
        }
    }
}

/// The Mac's one button style (block 30, critic U-3): a capsule 30 points high, 13 semibold, lime with black text for
/// the main action, grey for the others. Home, the control size card and the setup window all use it.
struct MacPill: ButtonStyle {
    var lime = false
    /// A fixed size (the control size card stays at Normal while you pick); else View > Control size.
    var mac: MacMetrics? = nil

    func makeBody(configuration: Configuration) -> some View {
        let m = mac ?? MacMetrics.live
        return configuration.label
            .font(.system(size: m.pt(13), weight: .semibold))
            .foregroundStyle(lime ? .black : .white)
            .labelStyle(.titleAndIcon)
            .padding(.horizontal, m.pt(12))
            .frame(height: m.pt(30))
            .background(lime ? Theme.accent : Theme.panel2, in: Capsule())
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Capsule())
    }
}

/// The first tile of the grid: a new project from Files or Photos, or videos dropped from the Finder.
private struct MacNewProjectTile: View {
    var photos: () -> Void
    var files: () -> Void
    private var m: MacMetrics { MacMetrics.live }

    var body: some View {
        VStack(alignment: .leading, spacing: m.pt(8)) {
            // a 16:9 box like the project previews, the buttons in its middle
            RoundedRectangle(cornerRadius: m.pt(10))
                .fill(Theme.panel)
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay(RoundedRectangle(cornerRadius: m.pt(10))
                    .strokeBorder(Theme.accent.opacity(0.45), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])))
                .overlay {
                    VStack(spacing: m.pt(10)) {
                        HStack(spacing: m.pt(8)) {
                            Button(action: files) { Label(loc("Files"), systemImage: "folder") }
                                .buttonStyle(MacPill(lime: true))
                            Button(action: photos) { Label(loc("Photos"), systemImage: "photo.on.rectangle") }
                                .buttonStyle(MacPill())
                        }
                        Text(loc("or drop videos here"))
                            .font(.pCaption).foregroundStyle(Theme.muted)
                    }
                    .padding(m.pt(8))
                }
            Text(loc("New project")).font(.pHeadline)
        }
    }
}

/// A project in the Mac grid: a big preview of its first clip, the name, length, clips and size, its sync state.
private struct MacProjectCard: View {
    let project: Project
    var selecting = false
    var selected = false
    var trouble: () -> Void = {}
    @ObservedObject private var thumbs = ThumbnailCache.shared
    @State private var hover = false
    private var m: MacMetrics { MacMetrics.live }

    private var detail: String {
        let size = ByteCountFormatter.string(fromByteCount: ProjectSort.bytes(project), countStyle: .file)
        return String(format: loc(project.clips.count == 1 ? "%lld clip" : "%lld clips"), project.clips.count) + " · " + size
    }

    var body: some View {
        VStack(alignment: .leading, spacing: m.pt(8)) {
            ZStack(alignment: .bottomTrailing) {
                // a 16:9 box filled with the first clip (a vertical video is cut to its middle)
                Theme.panel2
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .overlay {
                        if let c = project.clips.first(where: { !$0.isGap }), let img = thumbs.image(file: c.mediaFile, at: c.inPoint + 0.3) {
                            Image(uiImage: img).resizable().scaledToFill()
                        }
                    }
                    .clipped()
                Text(verbatim: Fmt.duration(project.duration))
                    .font(.pCaption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, m.pt(6)).padding(.vertical, m.pt(2))
                    .background(.black.opacity(0.65), in: Capsule())
                    .padding(m.pt(6))
            }
            .clipShape(RoundedRectangle(cornerRadius: m.pt(10)))
            .overlay(RoundedRectangle(cornerRadius: m.pt(10))
                .strokeBorder(selected ? Theme.accent : hover ? Color.white.opacity(0.35) : Theme.line, lineWidth: selected ? 2.5 : 1))
            .overlay(alignment: .topLeading) {
                if selecting {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: m.pt(17), weight: .semibold))
                        .foregroundStyle(selected ? Theme.accent : .white)
                        .shadow(radius: 3)
                        .padding(m.pt(8))
                }
            }
            HStack(alignment: .center, spacing: m.pt(6)) {
                Text(verbatim: project.name).font(.pHeadline).lineLimit(1)
                Spacer(minLength: 0)
                SyncBadge(project: project, trouble: trouble)
                    .help(loc("iCloud: grey dots = not synced, lime = in iCloud, red = a problem (click)"))
            }
            HStack(spacing: m.pt(4)) {
                Text(verbatim: detail).font(.pCaption).foregroundStyle(Theme.muted).lineLimit(1)
                if project.missingFiles > 0 {
                    Text(verbatim: "· " + String(format: loc("Missing: %lld"), project.missingFiles))
                        .font(.pCaption).foregroundStyle(.orange).lineLimit(1)
                }
            }
        }
        .contentShape(Rectangle())
        .onHover { hover = $0 }
    }
}

private struct IncomingRows: View {
    @ObservedObject private var sync = CloudBackup.shared

    var body: some View {
        if !sync.incoming.isEmpty {
            VStack(spacing: 10) {
                ForEach(sync.incoming) { i in
                    HStack(spacing: 14) {
                        ZStack {
                            Theme.panel2
                            Image(systemName: "icloud.and.arrow.down").font(.pTitle3.weight(.bold)).foregroundStyle(Theme.accent)
                        }
                        .frame(width: 56, height: 72)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        VStack(alignment: .leading, spacing: 6) {
                            Text(verbatim: i.name).font(.pBody.weight(.semibold)).lineLimit(1)
                            Text(verbatim: String(format: loc("Downloading %lld of %lld"), i.done, i.total))
                                .font(.pFootnote.weight(.semibold).monospacedDigit()).foregroundStyle(Theme.muted)
                            ProgressView(value: Double(i.done), total: Double(max(1, i.total))).tint(Theme.accent)
                        }
                        Spacer()
                    }
                    .padding(10)
                    .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
                }
            }
        }
    }
}

private struct ProjectRow: View {
    let project: Project
    var selecting = false
    var selected = false
    /// The red cloud was tapped.
    var trouble: () -> Void = {}
    @ObservedObject private var thumbs = ThumbnailCache.shared

    private var size: String {
        ByteCountFormatter.string(fromByteCount: ProjectSort.bytes(project), countStyle: .file)
    }

    /// Clips and size; how many of its videos aren't on this device yet, when some aren't.
    private var detail: Text {
        let base = Text(verbatim: String(format: loc(project.clips.count == 1 ? "%lld clip" : "%lld clips"), project.clips.count) + " · " + size)
            .foregroundStyle(Theme.muted)
        let missing = project.missingFiles
        guard missing > 0 else { return base }
        return base + Text(verbatim: " · " + String(format: loc("Missing: %lld"), missing)).foregroundStyle(.orange)
    }

    var body: some View {
        HStack(spacing: 14) {
            if selecting {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.pTitle2.weight(.semibold))
                    .foregroundStyle(selected ? Theme.accent : Theme.muted)
                    .transition(.scale.combined(with: .opacity))
            }
            Group {
                if let c = project.clips.first(where: { !$0.isGap }), let img = thumbs.image(file: c.mediaFile, at: c.inPoint + 0.3) {
                    Image(uiImage: img).resizable().scaledToFill()
                } else {
                    Theme.panel2
                }
            }
            .frame(width: 56, height: 72)
            .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 4) {
                Text(project.name).font(.pBody.weight(.semibold)).lineLimit(1)
                Text(Fmt.duration(project.duration))
                    .font(.pFootnote.weight(.semibold).monospacedDigit()).foregroundStyle(.white.opacity(0.85))
                HStack(spacing: 7) {
                    detail.font(.pFootnote)
                    SyncBadge(project: project, trouble: trouble)
                }
            }
            Spacer()
            if !selecting { Image(systemName: "chevron.right").foregroundStyle(Theme.muted) }
        }
        .padding(10)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(selected ? Theme.accent : .clear, lineWidth: 2))
        .contentShape(Rectangle())
    }
}

/// How Home lists the projects (the menu next to PROJECTS).
enum ProjectSort: String, CaseIterable, Identifiable {
    case name, size, modified, created

    var id: String { rawValue }

    var title: String {
        switch self {
        case .name: return "Name"
        case .size: return "Size"
        case .modified: return "Last modified"
        case .created: return "Date created"
        }
    }

    var icon: String {
        switch self {
        case .name: return "textformat"
        case .size: return "internaldrive"
        case .modified: return "pencil"
        case .created: return "calendar"
        }
    }

    /// Name A to Z, the biggest first, the newest first.
    func sorted(_ projects: [Project]) -> [Project] {
        switch self {
        case .name:
            return projects.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .size:
            let sizes = Dictionary(uniqueKeysWithValues: projects.map { ($0.id, Self.bytes($0)) })
            return projects.sorted { (sizes[$0.id] ?? 0) > (sizes[$1.id] ?? 0) }
        case .modified:
            return projects.sorted { $0.modified > $1.modified }
        case .created:
            return projects.sorted { $0.created > $1.created }
        }
    }

    /// Space the project's videos take here (a video shared by several clips counts once).
    static func bytes(_ p: Project) -> Int64 {
        p.mediaFiles.reduce(Int64(0)) { sum, f in
            let a = try? FileManager.default.attributesOfItem(atPath: Paths.mediaURL(f).path)
            return sum + ((a?[.size] as? NSNumber)?.int64Value ?? 0)
        }
    }
}

/// A project's sync state on its row: grey dotted cloud (not synced), the top bar's spinning wheel (syncing),
/// lime cloud with a check (in iCloud), red cloud (something's wrong, tap says what).
private struct SyncBadge: View {
    let project: Project
    var trouble: () -> Void
    @ObservedObject private var sync = CloudBackup.shared

    var body: some View {
        Group {
            switch sync.state(of: project) {
            case .off:
                DottedCloud()
                    .stroke(Theme.muted, style: StrokeStyle(lineWidth: 1.3, lineCap: .round, dash: [1.6, 2.2]))
                    .frame(width: 19, height: 13)
                    .accessibilityLabel(loc("Not synced"))
            case .syncing:
                SyncWheel(size: 16)
                    .accessibilityLabel(loc("Syncing…"))
            case .synced:
                Image(systemName: "checkmark.icloud.fill")
                    .font(.ms(15, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .accessibilityLabel(loc("Synced"))
            case .failed:
                Image(systemName: "exclamationmark.icloud.fill")
                    .font(.ms(15, weight: .semibold))
                    .foregroundStyle(.red)
                    .frame(width: 30, height: 24)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: trouble)
                    .padding(.horizontal, -6)
                    .accessibilityLabel(loc("Sync problem"))
            }
        }
        .frame(height: 16)
    }
}

/// A cloud outline (for the dotted "not synced" cloud): three bumps on a flat bottom.
struct DottedCloud: Shape {
    func path(in rect: CGRect) -> Path {
        // drawn in a 24 x 17 box, then fitted
        let box = CGRect(x: 0, y: 0, width: 24, height: 17)
        let parts: [CGPath] = [
            CGPath(ellipseIn: CGRect(x: 2.5, y: 7.5, width: 9, height: 9), transform: nil),
            CGPath(ellipseIn: CGRect(x: 7, y: 2, width: 12, height: 12), transform: nil),
            CGPath(ellipseIn: CGRect(x: 13.5, y: 6.5, width: 10, height: 10), transform: nil),
            CGPath(rect: CGRect(x: 7, y: 11.5, width: 11.5, height: 5), transform: nil),
        ]
        var outline = parts[0]
        for p in parts.dropFirst() { outline = outline.union(p) }
        let k = min(rect.width / box.width, rect.height / box.height)
        let dx = rect.midX - box.midX * k
        let dy = rect.midY - box.midY * k
        let t = CGAffineTransform(a: k, b: 0, c: 0, d: k, tx: dx, ty: dy)
        return Path(outline).applying(t)
    }
}

/// One icon of the home screen's top bar: the same box, weight and size for all of them, so the group
/// sits even (Krystof 2026-12-15: they looked crooked).
struct HomeBarIcon: View {
    static let box: CGFloat = 32
    static let glyph: CGFloat = 18
    static let weight: Font.Weight = .regular
    let name: String
    var size: CGFloat = HomeBarIcon.glyph

    var body: some View {
        Image(systemName: name)
            .font(.system(size: size, weight: HomeBarIcon.weight))
            .frame(width: HomeBarIcon.box, height: HomeBarIcon.box)
            .contentShape(Rectangle())
    }
}
