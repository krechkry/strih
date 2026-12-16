import SwiftUI
import UIKit
import AVFoundation
import ImageIO

/// Mac: the workspace left of the video (docs/mac.md block 12). Named buttons in the editor's top bar
/// (`WorkspaceTabs`) switch what it shows: the project's media (with your own folders and colors), effects,
/// transitions, assets (the asset browser, `AssetBrowser`), the Sound library (`MacSoundLibrary`, block 35) and
/// Music (`MacMusicPanel`, block 34, only with `MusicFeature.robo`: off in 1.4, the code stays).
/// Kept simple and playful, the BOMBOCUT way, not a wall of panels.
struct Workspace: View {
    @ObservedObject var model: EditorModel
    /// Mac (block 29): every tool the bar has for the selection (the Clip tab lists them, sorted the bar's way).
    var tools: [ToolItem] = []
    /// The name of the tool whose panel is open on the right (its tile gets a lime frame, critic K-6).
    var openTool: String? = nil

    enum Tab: String, CaseIterable, Identifiable {
        case media, clip, effects, transitions, assets, sounds, music
        var id: String { rawValue }

        /// The tabs in the top bar: Music only while robo songs are on (`MusicFeature.robo`), Sounds only with the
        /// Sound library (`SoundLibraryFeature.on`, comes in 1.5).
        static var shown: [Tab] {
            allCases.filter { ($0 != .music || MusicFeature.robo) && ($0 != .sounds || SoundLibraryFeature.on) }
        }

        /// The remembered tab, or Media when it's gone (Music or Sounds switched off, an old name).
        static func current(_ raw: String) -> Tab {
            guard let t = Tab(rawValue: raw), shown.contains(t) else { return .media }
            return t
        }
        var title: String {
            switch self {
            case .media: return "Media"
            case .clip: return "Clip"
            case .effects: return "Effects"
            case .transitions: return "Transitions"
            case .assets: return "Assets"
            case .sounds: return "Sounds"
            case .music: return "Music"
            }
        }
        var icon: String {
            switch self {
            case .media: return "photo.on.rectangle.angled"
            case .clip: return "slider.horizontal.below.rectangle"
            case .effects: return "sparkles"
            case .transitions: return "square.split.diagonal.2x2"
            case .assets: return "shippingbox"
            case .sounds: return "music.note.list"
            case .music: return "music.quarternote.3"
            }
        }
    }

    @AppStorage("macWorkspaceTab") private var tabRaw = Tab.media.rawValue
    private var tab: Tab { Tab.current(tabRaw) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                switch tab {
                case .media: WorkspaceMedia(model: model)
                case .clip: WorkspaceTools(model: model, tools: tools, openTool: openTool)
                case .effects: effects
                case .transitions: transitions
                case .assets: AssetBrowser(model: model)
                // block 35: the Bombo Library, free music and sound effects
                case .sounds: MacSoundLibrary(model: model)
                // block 34: search a song, its robo version, Listen and files from the Finder
                case .music: MacMusicPanel(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18))
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }

    // MARK: Effects

    /// Mac 1.5: Favorites, All and the categories on top (the same chips and favorites as the Effects panel on the
    /// right, `LibraryShelfView`), every effect playing on a little picture (`FXPreview`). Click puts it on or takes
    /// it off, drag it onto a clip or layer, the heart keeps it in Favorites, right click has the rest. With two or
    /// more on, each shows its number in the order.
    private var effects: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                hint("Click an effect to put it on the selected clip, text, picture or video, or drag it onto one.")
                LibraryShelfView(library: .effects,
                                 categories: LibraryShelf.used(FXKind.categories, itemCategories: FXKind.library.map(\.categories)),
                                 emptyHint: "No favorites yet. Tap the heart on an effect (or hold it) to keep it here, in every project.") { shelf, favorites, toggle in
                    let kinds = LibraryShelf.filter(FXKind.library, shelf: shelf, favorites: favorites,
                                                    id: \.favoriteID, categories: \.categories)
                    let on = model.selectedFXs
                    LazyVGrid(columns: grid, spacing: 8) {
                        // 1.5: several effects stack on one clip or layer, a click adds or takes off just that one
                        ForEach(kinds) { k in
                            let n = on.firstIndex { $0.kind == k }
                            let liked = favorites.contains(k.favoriteID)
                            fxTile(k, on: n != nil, badge: on.count > 1 ? n.map { $0 + 1 } : nil,
                                   liked: liked) { toggle(k.favoriteID) }
                                .contextMenu {
                                    Button { model.putEffect(k) } label: {
                                        Label(loc(model.fxOnLayer ? (n != nil ? "Take off the selected layer" : "Put on the selected layer")
                                                  : (n != nil ? "Take off the selected clip" : "Put on the selected clip")),
                                              systemImage: "sparkles")
                                    }
                                    .disabled(model.fxTarget == nil || !model.fxFits(k))
                                    Button { model.putEffectEverywhere(k) } label: { Label(loc("Put on every clip"), systemImage: "square.stack") }
                                    Divider()
                                    Button { toggle(k.favoriteID) } label: {
                                        Label(loc(liked ? "Remove from Favorites" : "Add to Favorites"),
                                              systemImage: liked ? "heart.slash" : "heart")
                                    }
                                }
                                .draggable(DragItem.effect(k.rawValue).text)
                        }
                    }
                }
                if let w = FXStack.warning(model.selectedFXs) {
                    Label(loc(w), systemImage: "exclamationmark.triangle.fill")
                        .font(.pCaption.weight(.semibold)).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(10)
        }
    }

    /// An effect: its moving picture, the name, lime when it is on, its number in the order, the heart.
    private func fxTile(_ k: FXKind, on: Bool, badge: Int?, liked: Bool, like: @escaping () -> Void) -> some View {
        libraryTile(k.title, on: on, badge: badge, liked: liked, like: like, { model.putEffect(k) }) { FXPreview(kind: k) }
    }

    /// A tile of the Effects and Transitions tabs: the moving picture, the name, lime when it is on, a number in
    /// the order (effects), the heart for Favorites.
    private func libraryTile<P: View>(_ title: String, on: Bool, badge: Int? = nil, liked: Bool, like: @escaping () -> Void,
                                      _ action: @escaping () -> Void, @ViewBuilder picture: () -> P) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                picture()
                    .frame(height: 56)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(on ? Theme.accent : .clear, lineWidth: 2))
                Text(loc(title)).font(.pCaption.weight(.bold)).lineLimit(1).minimumScaleFactor(0.8)
                    .foregroundStyle(on ? Theme.accent : .white)
            }
            .padding(5)
            .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(loc(title))
        .overlay(alignment: .topLeading) {
            if let badge {
                Text(verbatim: "\(badge)")
                    .font(.pCaption2.weight(.heavy).monospacedDigit()).foregroundStyle(.black)
                    .frame(width: 20, height: 20)
                    .background(Theme.accent, in: Circle())
                    .padding(9)
                    .allowsHitTesting(false)
                    .accessibilityLabel(String(format: loc("Number %lld in the order"), badge))
            }
        }
        .overlay(alignment: .topTrailing) {
            Button(action: like) {
                Image(systemName: liked ? "heart.fill" : "heart")
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundStyle(liked ? Theme.accent : .white.opacity(0.85))
                    .frame(width: 20, height: 20)
                    .background(Color.black.opacity(0.45), in: Circle())
                    .padding(8)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(loc(liked ? "Remove from Favorites" : "Add to Favorites"))
            .accessibilityLabel(loc(liked ? "Remove from Favorites" : "Add to Favorites"))
        }
    }

    // MARK: Transitions

    /// Mac 1.5: the same chips, favorites and moving previews as the Transition panel (`LibraryShelfView`). Click
    /// puts it on the cut nearest the playhead, drag it onto a cut, right click has the rest.
    private var transitions: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                hint("Click a transition to put it on the cut nearest the playhead, or drag it onto a cut.")
                LibraryShelfView(library: .transitions,
                                 categories: LibraryShelf.used(TransitionItem.categories, itemCategories: TransitionItem.library.map(\.categories)),
                                 emptyHint: "No favorites yet. Tap the heart on a transition (or hold it) to keep it here, in every project.") { shelf, favorites, toggle in
                    let items = LibraryShelf.filter(TransitionItem.library, shelf: shelf, favorites: favorites,
                                                    id: \.id, categories: \.categories)
                    LazyVGrid(columns: grid, spacing: 8) {
                        ForEach(items) { item in
                            let liked = favorites.contains(item.id)
                            switch item {
                            case .anim(let m):
                                libraryTile(m == .fade ? "Crossfade" : m.title, on: false, liked: liked, like: { toggle(item.id) },
                                            { model.putTransition { model.setCutTransition(m) } }) {
                                    TransitionPreview(kind: m)
                                }
                                .contextMenu { transitionMenu(item, liked: liked, like: { toggle(item.id) }) { model.setCutTransition(m) } }
                                .draggable(DragItem.transition(m.rawValue).text)
                            case .style(let k):
                                libraryTile(k.title, on: false, liked: liked, like: { toggle(item.id) },
                                            { model.putTransition { model.setCutStyle(k) } }) {
                                    TransitionPreview(kind: .fade, style: k)
                                }
                                .contextMenu { transitionMenu(item, liked: liked, like: { toggle(item.id) }) { model.setCutStyle(k) } }
                                .draggable(DragItem.cutStyle(k.rawValue).text)
                            }
                        }
                    }
                }
            }
            .padding(10)
        }
    }

    // MARK: Pieces

    /// Right click on a transition tile.
    @ViewBuilder
    private func transitionMenu(_ item: TransitionItem, liked: Bool, like: @escaping () -> Void,
                                _ apply: @escaping () -> Void) -> some View {
        Button { model.putTransition(apply) } label: { Label(loc("On the cut at the playhead"), systemImage: "scissors") }
        Button { model.macTransitionEverywhere(apply) } label: { Label(loc("On every cut"), systemImage: "square.stack") }
        Divider()
        Button(action: like) {
            Label(loc(liked ? "Remove from Favorites" : "Add to Favorites"), systemImage: liked ? "heart.slash" : "heart")
        }
    }

    private var grid: [GridItem] { [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)] }

    private func hint(_ s: String) -> some View {
        Text(loc(s)).font(.pCaption.weight(.semibold)).foregroundStyle(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Mac (block 29, Krystof 2026-12-02: "ať nástroje nejsou jen v liště dole"): the Clip tab. Every tool the bar has
/// for what is selected (effects, speed and ramps, mask, colors, sound...), in the bar's groups, each a tile with
/// its name. The list comes from the bar itself (`ToolItemsKey`), so the tab, the bar, the Clip menu and the right
/// click always offer the same tools. A tool with a menu (Audio, Import SRT, Export) is a menu tile.
struct WorkspaceTools: View {
    @ObservedObject var model: EditorModel
    let tools: [ToolItem]
    var openTool: String? = nil
    @Environment(\.mac) private var mac

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: mac.pt(10)) {
                Text(loc(subtitle)).font(.system(size: mac.textHelp, weight: .semibold)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                    if let g = group.first?.group, g != .other {
                        HStack(spacing: mac.pt(6)) {
                            Image(systemName: g.icon).font(.system(size: mac.pt(12), weight: .bold))
                            Text(loc(g.title)).font(.system(size: mac.textBody, weight: .heavy))
                        }
                        .foregroundStyle(g.tint ?? .white)
                        .padding(.top, 4)
                    }
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: mac.pt(8)), GridItem(.flexible(), spacing: mac.pt(8))],
                              spacing: mac.pt(8)) {
                        ForEach(Array(group.enumerated()), id: \.offset) { _, t in tile(t) }
                    }
                }
            }
            .padding(.horizontal, mac.pt(12))
            .padding(.vertical, mac.pt(10))
        }
        // the tiles never run under the scroll bar (K-7 of block 29)
        .contentMargins(.trailing, mac.pt(8), for: .scrollContent)
    }

    /// The bar's groups, cutting last: its tools are always in the bar, this tab is for the rest (Look first).
    private var groups: [[ToolItem]] {
        // the bar's order (critic round 2 K-7), cutting last: it is always in the bar
        let order: [ToolGroup] = [.text, .frame, .look, .sound, .other, .cut]
        return ToolMenuSections.split(tools).sorted { a, b in
            (order.firstIndex(of: a.first?.group ?? .other) ?? 9) < (order.firstIndex(of: b.first?.group ?? .other) ?? 9)
        }
    }

    /// What the tools are for.
    private var subtitle: String {
        if model.selectedStackIndex != nil { return "Tools for the selected group." }
        if let o = model.selectedOverlayIndex {
            return model.project.overlays[o].isText ? "Tools for the selected text." : "Tools for the selected layer."
        }
        if model.selectedAudioIndex != nil { return "Tools for the selected sound." }
        if model.selectedIndex != nil { return "Tools for the selected clip. Click one to open it on the right." }
        if model.captionsSelected { return "Tools for the captions." }
        return "Nothing selected: tools for the whole project. Click a clip for its tools."
    }

    @ViewBuilder
    private func tile(_ t: ToolItem) -> some View {
        if t.children.isEmpty {
            Button { t.action?() } label: { face(t) }
                .buttonStyle(.plain)
                .disabled(!t.enabled || t.action == nil)
                .help(loc(t.label))
        } else {
            Menu {
                ForEach(Array(t.children.enumerated()), id: \.offset) { _, c in ToolMenuEntry(item: c) }
            } label: { face(t) }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .disabled(!t.enabled)
        }
    }

    private func face(_ t: ToolItem) -> some View {
        // one size for every name, two lines when needed (no shrinking, critic round 2 K-5); a menu's arrow sits in
        // the corner, not in the name's room
        HStack(spacing: mac.pt(6)) {
            Image(systemName: t.symbol).font(.system(size: mac.pt(14), weight: .bold))
                .foregroundStyle(t.on ? .black : (t.group.tint ?? Theme.accent))
                .frame(width: mac.pt(18))
            Text(loc(t.label)).font(.system(size: mac.textLabel, weight: .semibold)).lineLimit(2)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(t.on ? .black : .white)
            Spacer(minLength: 0)
        }
        .overlay(alignment: .topTrailing) {
            if !t.children.isEmpty {
                Image(systemName: "chevron.down").font(.system(size: mac.pt(8), weight: .heavy))
                    .foregroundStyle(t.on ? .black : .white.opacity(0.6))
                    .offset(x: mac.pt(4), y: -mac.pt(2))
            }
        }
        .padding(.horizontal, mac.pt(8))
        .frame(maxWidth: .infinity, minHeight: mac.pt(40))
        .background(t.on ? Theme.accent : Theme.panel2, in: RoundedRectangle(cornerRadius: mac.pt(10)))
        .overlay {
            // its panel is the one open on the right
            if t.label == openTool && !t.on {
                RoundedRectangle(cornerRadius: mac.pt(10)).strokeBorder(Theme.accent, lineWidth: 1.5)
            }
        }
        .opacity(t.enabled ? 1 : 0.4)
        .contentShape(Rectangle())
    }
}

/// Mac: the workspace's buttons in the editor's top bar, each with its name (Krystof, 2026-11-30: icons alone
/// were too cryptic).
struct WorkspaceTabs: View {
    @AppStorage("macWorkspaceTab") private var tabRaw = Workspace.Tab.media.rawValue
    /// Sizes from `MacMetrics` (View > Control size).
    @Environment(\.mac) private var mac

    var body: some View {
        HStack(spacing: mac.pt(4)) {
            ForEach(Workspace.Tab.shown) { t in
                let on = t == Workspace.Tab.current(tabRaw)
                Button { tabRaw = t.rawValue } label: {
                    HStack(spacing: mac.pt(6)) {
                        Image(systemName: t.icon).font(.system(size: mac.tabIcon, weight: .bold))
                        Text(loc(t.title)).font(.system(size: mac.tabFont, weight: .bold)).lineLimit(1)
                    }
                    .foregroundStyle(on ? .black : .white.opacity(0.85))
                    .padding(.horizontal, mac.pt(12)).frame(height: mac.tabHeight)
                    .background(on ? Theme.accent : Theme.panel2, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// The Media tab: every file the project uses, in your folders, each with a color if you gave it one.
private struct WorkspaceMedia: View {
    @ObservedObject var model: EditorModel
    @Environment(\.mac) private var mac
    @ObservedObject private var thumbs = ThumbnailCache.shared
    @State private var closed: Set<UUID> = []
    @State private var renaming: MediaFolder?
    @State private var newName = ""
    @State private var pictures: [String: UIImage] = [:]
    /// Block 29: how the files are shown and sorted (remembered), and what the detail rows say about each file.
    @AppStorage("macMediaView") private var viewRaw = MediaView.list.rawValue
    @AppStorage("macMediaSort") private var sortRaw = MediaSort.timeline.rawValue
    @AppStorage("macMediaAscending") private var ascending = true
    @State private var meta: [String: MediaMeta] = [:]

    private var bin: MediaBin { model.project.mediaBin ?? MediaBin() }
    private var view: MediaView { MediaView(rawValue: viewRaw) ?? .list }
    private var sort: MediaSort { MediaSort(rawValue: sortRaw) ?? .timeline }

    var body: some View {
        let items = sort.sorted(model.project.mediaItems, ascending: ascending, dates: meta.compactMapValues(\.date))
        let byFile = Dictionary(items.map { ($0.file, $0) }, uniquingKeysWith: { a, _ in a })
        let order = Dictionary(items.enumerated().map { ($1.file, $0) }, uniquingKeysWith: { a, _ in a })
        let inFolders = Set(bin.folders.flatMap(\.files))
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(String(format: loc("%lld files"), items.count))
                        .font(.pCaption.weight(.semibold)).foregroundStyle(Theme.muted)
                    Spacer()
                    Button { newFolder() } label: {
                        Label(loc("New folder"), systemImage: "folder.badge.plus").font(.pCaption.weight(.bold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.accent)
                }
                .padding(.bottom, 2)
                viewBar
                    .padding(.bottom, 4)
                ForEach(bin.folders) { f in
                    folderRow(f)
                    if !closed.contains(f.id) {
                        files(f.files.compactMap { byFile[$0] }.sorted { (order[$0.file] ?? 0) < (order[$1.file] ?? 0) })
                            .padding(.leading, view == .tiles ? 0 : 14)
                    }
                }
                files(items.filter { !inFolders.contains($0.file) })
                // the rest of the column: where new files come in (the whole window takes them from the Finder)
                dropCard(empty: items.isEmpty)
                    .padding(.top, 8)
            }
            .padding(10)
        }
        .task(id: items.map(\.file)) { await loadMeta(items) }
        .alert(loc("Folder name"), isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField(loc("Folder name"), text: $newName)
            Button(loc("Cancel"), role: .cancel) { renaming = nil }
            Button(loc("Rename")) {
                let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                if let f = renaming, !name.isEmpty { edit { b in
                    if let i = b.folders.firstIndex(where: { $0.id == f.id }) { b.folders[i].name = name }
                } }
                renaming = nil
            }
            .macDefaultAction()
        }
    }

    // MARK: Views and sorting (block 29)

    /// The view switch (tiles, rows with details, list) and the sort menu, under the file count.
    private var viewBar: some View {
        HStack(spacing: 4) {
            ForEach(MediaView.allCases, id: \.self) { v in
                Button { viewRaw = v.rawValue } label: {
                    Image(systemName: v.icon).font(.system(size: mac.pt(13), weight: .bold))
                        .foregroundStyle(view == v ? .black : .white.opacity(0.8))
                        .frame(width: mac.pt(32), height: mac.pt(28))
                        .background(view == v ? Theme.accent : Theme.panel2, in: RoundedRectangle(cornerRadius: mac.pt(6)))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(loc(v.title))
                .accessibilityLabel(loc(v.title))
            }
            Spacer(minLength: 4)
            Menu {
                Picker(loc("Sort by"), selection: $sortRaw) {
                    ForEach(MediaSort.allCases, id: \.self) { s in Text(loc(s.title)).tag(s.rawValue) }
                }
                .pickerStyle(.inline)
                Divider()
                Picker(loc("Order"), selection: $ascending) {
                    Text(loc("Ascending")).tag(true)
                    Text(loc("Descending")).tag(false)
                }
                .pickerStyle(.inline)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: ascending ? "arrow.up" : "arrow.down").font(.system(size: 10, weight: .heavy))
                    Text(loc(sort.title)).font(.pCaption.weight(.bold)).lineLimit(1)
                }
                .foregroundStyle(.white.opacity(0.9))
                .padding(.horizontal, mac.pt(8)).frame(height: mac.pt(28))
                .background(Theme.panel2, in: RoundedRectangle(cornerRadius: mac.pt(6)))
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .fixedSize()
            .help(loc("Sort by"))
        }
    }

    /// Files in the chosen view.
    @ViewBuilder
    private func files(_ list: [MediaItem]) -> some View {
        switch view {
        case .list:
            ForEach(list) { item in row(item) }
        case .details:
            ForEach(list) { item in detailRow(item) }
        case .tiles:
            LazyVGrid(columns: [GridItem(.adaptive(minimum: mac.pt(120)), spacing: mac.pt(8))], spacing: mac.pt(8)) {
                ForEach(list) { item in tile(item) }
            }
        }
    }

    /// Tiles: a big picture with the name and length under it.
    private func tile(_ item: MediaItem) -> some View {
        let color = bin.color(of: item.file)
        return Button { show(item) } label: {
            VStack(alignment: .leading, spacing: 4) {
                // a fixed 16:10 frame, the picture fills it (vertical videos too)
                Color.clear
                    .aspectRatio(16 / 10, contentMode: .fit)
                    .overlay { thumb(item) }
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(alignment: .bottomTrailing) {
                        if item.kind != .picture {
                            Text(verbatim: Self.clock(item.length)).font(.pCaption2.weight(.bold).monospacedDigit())
                                .padding(.horizontal, 5).padding(.vertical, 2)
                                .background(.black.opacity(0.65), in: Capsule())
                                .padding(5)
                        }
                    }
                    .overlay(alignment: .bottom) {
                        if let color { Rectangle().fill(color.color).frame(height: 4) }
                    }
                Text(verbatim: item.name).font(.pCaption.weight(.semibold)).lineLimit(1)
            }
            .padding(5)
            .background(isSelected(item) ? Theme.panel2 : .clear, in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .draggable(item.file)
        .contextMenu { menu(item) }
    }

    /// Rows with details: length, size, frame rate, date and how often the project uses it.
    private func detailRow(_ item: MediaItem) -> some View {
        let color = bin.color(of: item.file)
        let m = meta[item.file]
        var first: [String] = []
        if item.kind != .picture { first.append(Self.clock(item.length)) }
        if let s = m?.size { first.append("\(Int(s.width)) × \(Int(s.height))") }
        if let f = m?.fps, f > 0 {
            // 29.97 stays, 30.0001 reads 30
            let r = (f * 100).rounded() / 100
            first.append(String(format: abs(r - r.rounded()) < 0.015 ? "%.0f fps" : "%.2f fps", r))
        }
        var second: [String] = []
        if let d = m?.date { second.append(d.formatted(date: .numeric, time: .shortened)) }
        second.append(String(format: loc("used %lld\u{00D7}"), item.uses))
        return Button { show(item) } label: {
            HStack(spacing: 10) {
                thumb(item)
                    .frame(width: mac.pt(64), height: mac.pt(48))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(alignment: .bottom) {
                        if let color { Rectangle().fill(color.color).frame(height: 4) }
                    }
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: item.name).font(.pSubheadline.weight(.semibold)).lineLimit(1)
                    Text(verbatim: first.joined(separator: " · ")).font(.pCaption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                    Text(verbatim: second.joined(separator: " · ")).font(.pCaption.weight(.semibold))
                        .foregroundStyle(Theme.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: item.kind == .sound ? "waveform" : item.kind == .picture ? "photo" : "film")
                    .font(.pCaption.weight(.bold)).foregroundStyle(Theme.muted)
            }
            .padding(6)
            .background(isSelected(item) ? Theme.panel2 : .clear, in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .draggable(item.file)
        .contextMenu { menu(item) }
    }

    /// Size, frame rate and date of each file, read once in the background.
    private func loadMeta(_ items: [MediaItem]) async {
        for item in items where meta[item.file] == nil {
            let m = await MediaMeta.read(Paths.mediaURL(item.file), kind: item.kind)
            meta[item.file] = m
        }
    }

    private func folderRow(_ f: MediaFolder) -> some View {
        let open = !closed.contains(f.id)
        return Button {
            if open { closed.insert(f.id) } else { closed.remove(f.id) }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Theme.muted).frame(width: 12)
                Image(systemName: "folder.fill").foregroundStyle(Theme.accent)
                Text(verbatim: f.name).font(.pSubheadline.weight(.bold)).lineLimit(1)
                Spacer()
                Text(verbatim: "\(f.files.count)").font(.pCaption.weight(.semibold)).foregroundStyle(Theme.muted)
            }
            .padding(.vertical, 7).padding(.horizontal, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .dropDestination(for: String.self) { files, _ in
            for file in files { edit { $0.move(file, to: f.id) } }
            return !files.isEmpty
        }
        .contextMenu {
            Button(loc("Rename…")) { newName = f.name; renaming = f }
            Button(loc("Delete folder"), role: .destructive) {
                // the files stay in the project, only the folder goes
                edit { b in b.folders.removeAll { $0.id == f.id } }
            }
        }
    }

    /// Under the list: drag files in from the Finder, or click for the import (block 25a, K-12).
    private func dropCard(empty: Bool) -> some View {
        Button { model.requestAddClips() } label: {
            VStack(spacing: 8) {
                Image(systemName: "square.and.arrow.down.on.square").font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                Text(loc(empty ? "Clips, pictures and sounds you add show up here." : "Drag videos, pictures or sounds here from the Finder"))
                    .font(.pSubheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.85))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Text(loc("or click to import (\u{2318}I)"))
                    .font(.pFootnote.weight(.semibold)).foregroundStyle(Theme.muted)
            }
            .padding(.vertical, 22).padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 150)
            .background {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.white.opacity(0.16), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
    }

    private func row(_ item: MediaItem) -> some View {
        let color = bin.color(of: item.file)
        return Button { show(item) } label: {
            HStack(spacing: 10) {
                // R-53: a 44 point row with a 40 x 40 picture (52 in code, the Mac shows the app at 77 %)
                thumb(item)
                    .frame(width: 52, height: 52)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(alignment: .bottom) {
                        if let color { Rectangle().fill(color.color).frame(height: 4) }
                    }
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: item.name).font(.pSubheadline.weight(.semibold)).lineLimit(1)
                    Text(verbatim: detail(item)).font(.pCaption.weight(.semibold)).foregroundStyle(Theme.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
                if let color { Circle().fill(color.color).frame(width: 9, height: 9) }
            }
            .padding(6)
            .background(isSelected(item) ? Theme.panel2 : .clear, in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .draggable(item.file)
        .contextMenu { menu(item) }
    }

    @ViewBuilder
    private func menu(_ item: MediaItem) -> some View {
        Menu(loc("Color")) {
            ForEach(MediaColor.allCases) { c in
                Button(loc(c.title)) { edit { $0.colors[item.file] = c.rawValue } }
            }
            Divider()
            Button(loc("No color")) { edit { $0.colors[item.file] = nil } }
        }
        Menu(loc("Move to folder")) {
            ForEach(bin.folders) { f in
                Button(f.name) { edit { $0.move(item.file, to: f.id) } }
            }
            Button(loc("New folder")) { newFolder(with: item.file) }
            if bin.folder(of: item.file) != nil {
                Divider()
                Button(loc("Out of the folder")) { edit { $0.move(item.file, to: nil) } }
            }
        }
        if item.kind != .sound, let c = model.project.clips.first(where: { $0.mediaFile == item.file }) {
            Button(loc("Add to the end")) { addToEnd(c) }
        }
    }

    @ViewBuilder
    private func thumb(_ item: MediaItem) -> some View {
        switch item.kind {
        case .sound:
            ZStack { Theme.panel2; Image(systemName: "waveform").foregroundStyle(Theme.accent) }
        case .picture where model.project.clips.contains(where: { $0.mediaFile == item.file }) == false:
            ZStack {
                Theme.panel2
                if let img = pictures[item.file] {
                    Image(uiImage: img).resizable().scaledToFill()
                } else {
                    Image(systemName: "photo").foregroundStyle(Theme.muted)
                        .task { loadPicture(item.file) }
                }
            }
        default:
            ZStack {
                ClipTile.tint(item.file)
                if let img = thumbs.image(file: item.file, at: min(1, item.length / 2)) {
                    Image(uiImage: img).resizable().scaledToFill()
                }
            }
        }
    }

    private func detail(_ item: MediaItem) -> String {
        var parts: [String] = []
        if item.kind != .picture { parts.append(Self.clock(item.length)) }
        parts.append(String(format: loc("used %lld\u{00D7}"), item.uses))
        return parts.joined(separator: " · ")
    }

    private static func clock(_ s: Double) -> String {
        let t = Int(s.rounded())
        return String(format: "%d:%02d", t / 60, t % 60)
    }

    private func isSelected(_ item: MediaItem) -> Bool {
        if let c = model.pickedClip { return c.mediaFile == item.file }
        return false
    }

    /// Click: the playhead goes to where it is first used and that clip, layer or sound is selected.
    private func show(_ item: MediaItem) {
        model.pause()
        let p = model.project
        let starts = p.clipStarts
        if let i = p.clips.firstIndex(where: { $0.mediaFile == item.file }) {
            model.scrub(to: starts[i])
            model.selectedClipID = p.clips[i].id
        } else if let o = p.overlays.first(where: { $0.kind.mediaFile == item.file }) {
            model.scrub(to: o.start)
            model.selectOverlay(o.id)
        } else if let a = p.audio.first(where: { $0.file == item.file }) {
            model.scrub(to: a.start)
            model.selectedAudioID = a.id
        }
    }

    private func addToEnd(_ from: Clip) {
        var c = Clip(mediaFile: from.mediaFile, sourceDuration: from.sourceDuration)
        c.aspect = from.aspect
        c.still = from.still
        c.asset = from.asset
        c.desqueeze = from.desqueeze
        model.pause()
        model.mutate { $0.clips.append(c) }
        model.selectedClipID = c.id
        model.scrub(to: model.project.clipStarts.last ?? 0)
    }

    private func newFolder(with file: String? = nil) {
        let n = bin.folders.count + 1
        let f = MediaFolder(name: String(format: loc("Folder %lld"), n), files: [])
        edit { b in
            b.folders.append(f)
            if let file { b.move(file, to: f.id) }
        }
        newName = f.name
        renaming = f
    }

    /// One undo step, saved with the project.
    private func edit(_ change: @escaping (inout MediaBin) -> Void) {
        model.mutateLook { p in
            var b = p.mediaBin ?? MediaBin()
            change(&b)
            // folders and colors of files the project no longer uses go away
            let used = p.mediaFiles.union(p.audio.map(\.file))
            b.colors = b.colors.filter { used.contains($0.key) }
            p.mediaBin = b.isEmpty ? nil : b
        }
    }

    private func loadPicture(_ file: String) {
        let url = Paths.mediaURL(file)
        Task.detached(priority: .utility) {
            let img = UIImage(contentsOfFile: url.path)?.preparingThumbnail(of: CGSize(width: 120, height: 80))
            await MainActor.run { if let img { pictures[file] = img } }
        }
    }
}

extension EditorModel {
    /// The selected clip, if a clip is selected.
    var pickedClip: Clip? { selectedIndex.map { project.clips[$0] } }

    /// Workspace click: the effect goes on the selected clip, text, picture or video (a second click takes it off).
    func putEffect(_ k: FXKind) {
        guard fxTarget != nil else { showToast(loc("Select a clip first")); return }
        guard fxFits(k) else { showToast(loc("This effect doesn't go on texts")); return }
        toggleFX(k)
    }

    /// The selected clip or layer has effect `k` among its effects.
    func hasFX(_ k: FXKind) -> Bool { selectedFXs.contains { $0.kind == k } }

    /// Right click on an effect: the same effect on every clip (photos too), one undo step.
    func putEffectEverywhere(_ k: FXKind) {
        guard !project.clips.isEmpty else { return }
        pause()
        // added on top of what each clip has (1.5: effects stack)
        mutateLook { p in
            for i in p.clips.indices where !p.clips[i].fxs.contains(where: { $0.kind == k }) {
                p.clips[i].fxs.append(ClipFX.remembered(k))
            }
        }
    }

    /// Workspace click: the transition goes on the cut nearest the playhead.
    func putTransition(_ apply: () -> Void) {
        let k = nearestCut(to: currentTime)
        guard k >= 1, k < project.clips.count else { showToast(loc("A transition needs a cut between two clips")); return }
        pause()
        let before = transitionCut
        transitionCut = k - 1
        apply()
        transitionCut = before
    }
}

/// What the Media tab's detail rows say about a file (block 29).
struct MediaMeta {
    var size: CGSize?
    var fps: Double?
    var date: Date?

    static func read(_ url: URL, kind: MediaItem.Kind) async -> MediaMeta {
        var m = MediaMeta()
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        m.date = (attrs?[.creationDate] as? Date) ?? (attrs?[.modificationDate] as? Date)
        switch kind {
        case .video:
            let asset = AVURLAsset(url: url)
            if let track = try? await asset.loadTracks(withMediaType: .video).first,
               let (natural, transform, fps) = try? await track.load(.naturalSize, .preferredTransform, .nominalFrameRate) {
                let r = CGRect(origin: .zero, size: natural).applying(transform)
                m.size = CGSize(width: abs(r.width).rounded(), height: abs(r.height).rounded())
                m.fps = Double(fps)
            }
        case .picture:
            if let src = CGImageSourceCreateWithURL(url as CFURL, nil),
               let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
               let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int {
                m.size = CGSize(width: w, height: h)
            }
        case .sound:
            break
        }
        return m
    }
}
