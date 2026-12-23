import SwiftUI

/// Filters for the selected clip, Stack or picture / video layer: tiles showing the frame at the playhead with
/// each look. Tap applies a filter (tap the one you have to take it off), the sliders icon on the one you have opens
/// its Adjust menu (strength and its film effects), double tap the one you have to like it (Liked tab).
/// Top row: Mine, Liked, All, LOG, your own categories, then Import (.cube LUTs; a new one asks which
/// category it goes in, or a new one). Hold a filter and drag it onto a category to move it there.
/// With a filter on (or off while others have one), "Apply to" floats at the bottom.
struct FiltersSheet: View {
    @ObservedObject var model: EditorModel

    @AppStorage("likedFilters") private var likedRaw = ""
    @AppStorage("filterTab") private var tabRaw = "all"
    @AppStorage(FilterFolders.mapKey) private var foldersRaw = ""
    @AppStorage(FilterFolders.namesKey) private var namesRaw = ""
    /// A category tab a dragged filter is over.
    @State private var dropTarget: String?
    /// Import was tapped: the LUTs that arrive next ask which category they go in.
    @State private var importing = false
    /// Just imported, waiting for a category.
    @State private var placing: [String] = []
    @State private var askName = false
    @State private var typedName = ""
    /// Renaming this category (nil: making a new one).
    @State private var renaming: String?
    @Environment(\.panelHeight) private var panelHeight
    @State private var thumbs: [String: UIImage] = [:]
    @State private var luts: [String] = []
    @State private var mine: [MyFilter] = []
    /// The Adjust menu of the filter you have (strength, film effects).
    @State private var adjusting = false
    @State private var lastTap: (id: String, time: Date)?
    @State private var pendingRemove: Task<Void, Never>?
    @State private var source: CIImage?
    /// Mac: the tall panel beside the video (every category in view, three tiles across).
    @Environment(\.panelSide) private var side

    /// The tab shown: mine, liked, all, log or one of your categories ("imported" from before is Mine now).
    private var tab: String {
        if tabRaw == "imported" { return FilterFolders.mine }
        if let n = FilterFolders.name(tabRaw), !categories.contains(n) { return FilterFolders.all }
        return tabRaw
    }
    private var folderMap: [String: String] { FilterFolders.decodeMap(foldersRaw) }
    private var categories: [String] { FilterFolders.decodeNames(namesRaw) }
    private var logIDs: Set<String> { Set(FilterLibrary.log.map(\.id)) }
    private var liked: [String] { likedRaw.split(separator: ",").map(String.init) }
    private var active: LookFilter? { model.editedFilter }

    /// "Apply to" floats over the tiles: a filter is on and there is something else to give it to, or no filter is
    /// on and something else has one (Apply to takes it off there, iOS 1.4.1).
    private var applyKind: EditorModel.ApplyKind? {
        guard let k = model.filterApplyKind else { return nil }
        return active != nil || model.othersHaveFilter(k) ? k : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header.padding(.horizontal, 20)
            if model.filterTarget {
                tabs.padding(.horizontal, 20)
                ScrollViewReader { proxy in
                    ScrollView {
                        content
                            .padding(.horizontal, 20)
                            .padding(.bottom, applyKind == nil ? 30 : 110)
                    }
                    .scrollIndicators(.hidden)
                    .onAppear { jumpToActive(proxy) }
                }
            } else {
                Text("Select a clip first.").foregroundStyle(Theme.muted).padding(.horizontal, 20)
            }
        }
        .padding(.top, 18)
        .frame(maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .bottom) { floatingApply }
        .task(id: model.selectedClipID ?? model.selectedStackID ?? model.selectedOverlayID) { await loadSource() }
        .onAppear { luts = LUTLibrary.files(); mine = MyFilterStore.load() }
        .onChange(of: model.lutsVersion) { reloadLibrary(asking: true) }
        .onReceive(NotificationCenter.default.publisher(for: CloudPrefs.presetsChanged)) { _ in reloadLibrary() }
        .onChange(of: active?.id) { _, id in if id == nil { adjusting = false } }
        .panelMenu(isPresented: $adjusting, height: panelHeight) {
            FilterAdjustMenu(model: model)
        }
        // a new LUT: which category it goes in
        .confirmationDialog(loc("Put it in"), isPresented: Binding(get: { !placing.isEmpty && !askName },
                                                              set: { if !$0 && !askName { placing = [] } }),
                            titleVisibility: .visible) {
            Button(loc("Mine")) { place(FilterFolders.mine) }
            Button(String("LOG")) { place(FilterFolders.log) }
            ForEach(categories, id: \.self) { n in Button(n) { place(FilterFolders.key(n)) } }
            Button(loc("New category")) { renaming = nil; typedName = ""; askName = true }
            Button("Cancel", role: .cancel) { place(FilterFolders.mine) }
        }
        .alert(loc(renaming == nil ? "New category" : "Rename"), isPresented: $askName) {
            TextField("Category name", text: $typedName)
            Button("OK") { nameTyped() }.macDefaultAction()
            Button("Cancel", role: .cancel) { if renaming == nil { place(FilterFolders.mine) }; renaming = nil }
        }
    }

    /// "Filters", and Reset (takes the filter off) where the filter's name used to be.
    private var header: some View {
        HStack(spacing: 10) {
            if Device.mac {
                // the Mac's section heading, not a second panel title (Q-5)
                Text(loc("Filters & LUTs")).font(.system(size: MacMetrics.live.textBody, weight: .bold)).fontWeight(.bold)
            } else {
                Text("Filters & LUTs").font(.pTitle3.weight(.heavy))
            }
            Spacer()
            if Device.mac {
                // Mac: the same quiet Reset as every panel's section heading (K-18)
                MacResetButton(enabled: active != nil) {
                    model.setFilter(nil)
                }
            } else {
            Button {
                model.setFilter(nil)
                UISelectionFeedbackGenerator().selectionChanged()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.counterclockwise").font(.ms(12, weight: .heavy))
                    Text("Reset").font(.pFootnote.weight(.heavy)).textCase(.uppercase)
                        .lineLimit(1).minimumScaleFactor(Device.mac ? max(0.7, 0.9) : 0.7)
                }
                .foregroundStyle(.white.opacity(0.85))
                .padding(.horizontal, 12).frame(height: 30)
                .background(Theme.panel2, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(active == nil)
            .opacity(active == nil ? 0.35 : 1)
            .accessibilityLabel(loc("Reset"))
            }
        }
    }

    /// All clips / Pick clips (or overlays), floating at the bottom while a filter is on.
    @ViewBuilder
    private var floatingApply: some View {
        if let kind = applyKind {
            ApplyRow(model: model, kind: kind, title: false)
                .padding(.horizontal, 20)
                .padding(.top, 26)
                .padding(.bottom, 8)
                // the fade runs down to the screen's edge: tiles used to show through the home indicator's strip
                // under the buttons (user, 2026-11-21: "weird gap at the bottom")
                .background(
                    LinearGradient(stops: [.init(color: Theme.panel.opacity(0), location: 0),
                                           .init(color: Theme.panel, location: 0.4)],
                                   startPoint: .top, endPoint: .bottom)
                        .ignoresSafeArea(edges: .bottom)
                        .allowsHitTesting(false)
                )
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    // MARK: Tabs

    /// Mine, Liked, All, LOG (Apple Log and Sony S-Log3), your categories, Import. Each category takes a filter dropped on it.
    private var tabs: some View {
        // Mac: the categories wrap onto more lines, all in view (and all there to drop a filter on)
        PillRow(spacing: 6, inset: 2) {
            tabButton(FilterFolders.mine, label: loc("Mine")) {
                Image(systemName: "person.fill").font(.ms(12, weight: .bold)).frame(width: 16)
            }
            tabButton(FilterFolders.liked, label: loc("Liked")) {
                Image(systemName: "heart.fill").font(.ms(12, weight: .bold)).frame(width: 16)
            }
            tabButton(FilterFolders.all, label: loc("All")) { Text("All").font(.pFootnote.weight(.bold)).lineLimit(1) }
            tabButton(FilterFolders.log, label: "LOG") {
                Text(verbatim: "LOG").font(.pFootnote.weight(.bold)).lineLimit(1)
            }
            ForEach(categories, id: \.self) { n in
                tabButton(FilterFolders.key(n), label: n) { Text(verbatim: n).font(.pFootnote.weight(.bold)).lineLimit(1) }
                    .contextMenu {
                        Button { renaming = n; typedName = n; askName = true } label: {
                            Label(loc("Rename"), systemImage: "pencil")
                        }
                        Button(role: .destructive) { deleteCategory(n) } label: {
                            Label(loc("Delete"), systemImage: "trash")
                        }
                    }
            }
            Button { importing = true; model.requestLUTImport = true } label: {
                Label(loc("Import"), systemImage: "plus")
                    .font(.pFootnote.weight(.bold)).lineLimit(1)
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(.horizontal, 11).frame(height: 26)
                    .background(Theme.panel2, in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    private func tabButton<L: View>(_ key: String, label name: String, @ViewBuilder _ label: () -> L) -> some View {
        let on = tab == key
        let over = dropTarget == key
        return Button { tabRaw = key } label: {
            label()
                .foregroundStyle(on || over ? .black : .white.opacity(0.85))
                .padding(.horizontal, 11).frame(height: 26)
                .background(over ? Theme.accent : on ? Color.white : Theme.panel2, in: Capsule())
                .scaleEffect(over ? 1.12 : 1)
                .animation(.easeOut(duration: 0.12), value: over)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        // hold a filter and drop it here: it moves to this category (All: out of every category, Liked: liked)
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first else { return false }
            dropped(id, on: key)
            return true
        } isTargeted: { t in
            if t { dropTarget = key } else if dropTarget == key { dropTarget = nil }
        }
    }

    // MARK: Tiles

    /// Every filter, your own first: your looks, your LUTs, the built-in ones, the log ones.
    private var allDefs: [FilterDef] {
        mine.map(FilterLibrary.def)
            + luts.compactMap { FilterLibrary.def(FilterLibrary.lutID($0)) }
            + FilterLibrary.builtIn + FilterLibrary.log
    }

    private func inFolder(_ key: String) -> [FilterDef] {
        let map = folderMap, logs = logIDs
        return allDefs.filter { FilterFolders.folder(of: $0.id, map: map, logIDs: logs) == key }
    }

    @ViewBuilder
    private var content: some View {
        switch tab {
        case FilterFolders.liked:
            let defs = liked.compactMap(def)
            if defs.isEmpty {
                note("Double tap the filter you have picked: it shows up here for quick access.")
            } else {
                grid { ForEach(defs) { tile($0) } }
            }
        case FilterFolders.all:
            // everything except the log looks (they only suit log footage): your own first
            let logs = logIDs
            grid { ForEach(allDefs.filter { !logs.contains($0.id) }) { tile($0) } }
        case FilterFolders.log:
            VStack(alignment: .leading, spacing: 12) {
                grid { ForEach(inFolder(FilterFolders.log)) { tile($0) } }
                note("Log filters are for iPhone clips shot in ProRes Log (Apple Log). S-Log3 filters are for Sony cameras: the first three for S-Log3 with S-Gamut3.Cine, S-Gamut3 Neutral for S-Log3 with S-Gamut3. They turn the flat log picture into a finished one, on other clips they look too dark and contrasty.")
            }
        case FilterFolders.mine:
            let defs = inFolder(FilterFolders.mine)
            if defs.isEmpty {
                note("Save a look in Adjust with Save as filter, or Import a .cube LUT: they show up here.")
            } else {
                grid { ForEach(defs) { tile($0) } }
            }
        default:
            let defs = inFolder(tab)
            if defs.isEmpty {
                note("Hold a filter and drag it onto this category up top.")
            } else {
                grid { ForEach(defs) { tile($0) } }
            }
        }
    }

    private func grid<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        LazyVGrid(columns: Device.panelGrid(3, spacing: 8, padMin: 150, side: side, sideCount: 3), spacing: 8) { content() }
    }

    private func note(_ text: String) -> some View {
        Text(loc(text)).font(.pFootnote.weight(.semibold)).foregroundStyle(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func tile(_ d: FilterDef) -> some View {
        let on = active?.id == d.id
        let isLiked = liked.contains(d.id)
        return VStack(spacing: 5) {
            picture(d)
                .clipShape(RoundedRectangle(cornerRadius: 9))
            Text(verbatim: loc(d.name)).font(.pCaption2.weight(.bold)).lineLimit(1).minimumScaleFactor(Device.mac ? max(0.7, 0.9) : 0.7)
        }
        .foregroundStyle(on ? .black : .white)
        .padding(5)
        .background(on ? Theme.accent : Theme.panel2, in: RoundedRectangle(cornerRadius: 12))
        .overlay(alignment: .topTrailing) {
            if isLiked {
                Image(systemName: "heart.fill").font(.ms(9, weight: .bold))
                    .foregroundStyle(Theme.accent)
                    .padding(4)
                    .background(.black.opacity(0.55), in: Circle())
                    .padding(8)
            }
        }
        .overlay {
            // the one you have: its Adjust menu (strength, film effects)
            if on { adjustButton.padding(.bottom, 20) }
        }
        .contentShape(RoundedRectangle(cornerRadius: 12))
        .onTapGesture { tapped(d.id) }
        // hold and drag onto a category in the top row
        .draggable(d.id) {
            picture(d).frame(width: 64, height: 64).clipShape(RoundedRectangle(cornerRadius: 9))
        }
        .id(d.id)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(loc(d.name))
    }

    @ViewBuilder
    private func picture(_ d: FilterDef) -> some View {
        Color.black
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let img = thumbs[d.id] {
                    Image(uiImage: img).resizable().scaledToFill()
                } else {
                    Theme.panel
                }
            }
            .clipped()
    }

    // MARK: Adjust

    private var adjustButton: some View {
        Button {
            pendingRemove?.cancel()
            pendingRemove = nil
            adjusting = true
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } label: {
            Image(systemName: "slider.horizontal.3")
                .font(.ms(15, weight: .bold))
                .foregroundStyle(.black)
                .frame(width: 38, height: 38)
                .background(Theme.accent, in: Circle())
                .overlay(Circle().strokeBorder(.black.opacity(0.25), lineWidth: 1))
                .shadow(color: .black.opacity(0.45), radius: 4, y: 1)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(loc("Adjust"))
    }

    // MARK: Actions

    /// Tap: picks it. The one you have: a second tap right after likes it, a single tap takes it off.
    private func tapped(_ id: String) {
        let now = Date()
        let on = active?.id == id
        if on, let l = lastTap, l.id == id, now.timeIntervalSince(l.time) < 0.4 {
            pendingRemove?.cancel()
            pendingRemove = nil
            lastTap = nil
            toggleLike(id)
            return
        }
        lastTap = (id, now)
        pendingRemove?.cancel()
        if on {
            pendingRemove = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else { return }
                model.setFilter(nil)
            }
        } else {
            model.setFilter(pick(id))
            UISelectionFeedbackGenerator().selectionChanged()
        }
    }

    private func toggleLike(_ id: String) {
        var l = liked
        if let i = l.firstIndex(of: id) { l.remove(at: i) } else { l.append(id) }
        likedRaw = l.joined(separator: ",")
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    /// Opening the panel on a clip with a filter: its category (or All), scrolled to it.
    private func jumpToActive(_ proxy: ScrollViewProxy) {
        guard let a = active else { return }
        if !(tab == FilterFolders.liked && liked.contains(a.id)) {
            tabRaw = FilterFolders.folder(of: a.id, map: folderMap, logIDs: logIDs) ?? FilterFolders.all
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(80))
            proxy.scrollTo(a.id, anchor: .center)
        }
    }

    // MARK: Thumbnails

    private func loadSource() async {
        guard let cg = await model.filterSourceFrame() else { source = nil; thumbs = [:]; return }
        // square, from the middle, so every tile shows the same crop
        let img = CIImage(cgImage: cg)
        let e = img.extent
        let side = min(e.width, e.height)
        let sq = img.cropped(to: CGRect(x: e.midX - side / 2, y: e.midY - side / 2, width: side, height: side))
        source = sq.transformed(by: CGAffineTransform(translationX: -sq.extent.minX, y: -sq.extent.minY))
        await renderThumbs()
    }

    private func renderThumbs() async {
        guard let src = source else { return }
        let ids = (FilterLibrary.builtIn + FilterLibrary.log).map(\.id) + LUTLibrary.files().map(FilterLibrary.lutID)
        let filters = ids.map { LookFilter(id: $0) } + MyFilterStore.load().map { LookFilter(id: $0.id, own: $0) }
        let made: [String: UIImage] = await Task.detached(priority: .userInitiated) {
            FilterThumbs.render(src, filters)
        }.value
        thumbs = made
    }

    private func reloadLibrary(asking: Bool = false) {
        let before = Set(luts)
        luts = LUTLibrary.files()
        mine = MyFilterStore.load()
        // LUTs that just came in through Import: ask which category they go in
        if asking && importing {
            importing = false
            let new = luts.filter { !before.contains($0) }.map(FilterLibrary.lutID)
            if !new.isEmpty { placing = new }
        }
        Task { await renderThumbs() }
    }

    // MARK: Categories

    /// A filter dropped on a tab: Liked likes it, All takes it out of its category, the others move it there.
    private func dropped(_ id: String, on key: String) {
        dropTarget = nil
        switch key {
        case FilterFolders.liked:
            if !liked.contains(id) { toggleLike(id) }
            return
        case FilterFolders.all:
            foldersRaw = FilterFolders.encode(FilterFolders.moving(id, to: nil, map: folderMap, logIDs: logIDs))
        default:
            foldersRaw = FilterFolders.encode(FilterFolders.moving(id, to: key, map: folderMap, logIDs: logIDs))
        }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    /// The new LUTs go into this category, and its tab opens.
    private func place(_ key: String) {
        var m = folderMap
        for id in placing { m = FilterFolders.moving(id, to: key, map: m, logIDs: logIDs) }
        foldersRaw = FilterFolders.encode(m)
        placing = []
        tabRaw = key
    }

    /// The name typed for a new category (the LUTs waiting go in it) or a renamed one.
    private func nameTyped() {
        var names = categories
        if let old = renaming {
            renaming = nil
            guard let n = FilterFolders.cleanName(typedName, existing: names.filter { $0 != old }),
                  let i = names.firstIndex(of: old) else { return }
            names[i] = n
            namesRaw = FilterFolders.encode(names)
            let from = FilterFolders.key(old), to = FilterFolders.key(n)
            foldersRaw = FilterFolders.encode(folderMap.mapValues { $0 == from ? to : $0 })
            if tabRaw == from { tabRaw = to }
            return
        }
        guard let n = FilterFolders.cleanName(typedName, existing: names) else {
            // empty or already there: an existing one with that name, else Mine
            let t = typedName.trimmingCharacters(in: .whitespaces)
            place(names.first { $0.caseInsensitiveCompare(t) == .orderedSame }.map(FilterFolders.key) ?? FilterFolders.mine)
            return
        }
        names.append(n)
        namesRaw = FilterFolders.encode(names)
        place(FilterFolders.key(n))
    }

    /// The category goes; its filters go back to where they started.
    private func deleteCategory(_ n: String) {
        let k = FilterFolders.key(n)
        namesRaw = FilterFolders.encode(categories.filter { $0 != n })
        foldersRaw = FilterFolders.encode(folderMap.filter { $0.value != k })
        if tabRaw == k { tabRaw = FilterFolders.all }
    }

    /// A tile's filter from the lists already loaded (saved filters without reading the file again).
    private func def(_ id: String) -> FilterDef? {
        if id.hasPrefix("my:") { return mine.first { $0.id == id }.map(FilterLibrary.def) }
        return FilterLibrary.def(id)
    }

    private func pick(_ id: String) -> LookFilter {
        if id.hasPrefix("my:"), let f = mine.first(where: { $0.id == id }) { return LookFilter(id: id, own: f) }
        return FilterLibrary.pick(id)
    }
}

/// The gallery's small pictures: the frame with each filter (and its film effects) at full strength.
enum FilterThumbs {
    private static let context = CIContext(options: [.cacheIntermediates: false])

    static func render(_ src: CIImage, _ filters: [LookFilter]) -> [String: UIImage] {
        var out: [String: UIImage] = [:]
        let size = src.extent.size
        for f in filters {
            let id = f.id
            var img = FilterRenderer.apply(src, f)
            img = EffectsRenderer.canvas(img, FilterRenderer.effects(Effects(), f), size: size, frame: 0)
                .cropped(to: src.extent)
            if let cg = context.createCGImage(img, from: src.extent) { out[id] = UIImage(cgImage: cg) }
        }
        return out
    }
}

/// The Adjust menu of the filter you have: its strength, and a slider for each film effect it comes with (grain and
/// grain size, vignette, halation). Imported LUTs can be removed here.
struct FilterAdjustMenu: View {
    @ObservedObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.closeMenu) private var closeMenu
    @AppStorage("likedFilters") private var likedRaw = ""
    @State private var confirmDelete: String?

    private func close() { if let closeMenu { closeMenu() } else { dismiss() } }

    var body: some View {
        ScrollView {
            PanelStack(spacing: 16, span: 1) {
                header
                if let f = model.editedFilter {
                    rows(f)
                }
            }
            .padding(20)
        }
        .scrollIndicators(.hidden)
        .alert(loc("Are you sure?"), isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } })) {
            Button(loc("Delete"), role: .destructive) { if let id = confirmDelete { deleteOwn(id) } }
            Button(loc("Cancel"), role: .cancel) {}
        } message: {
            Text("The filter goes from your filters. Clips that use it keep their look.")
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            let f = model.editedFilter
            let name = f?.own?.name ?? f.flatMap { FilterLibrary.def($0.id) }.map { loc($0.name) } ?? loc("Filters")
            Text(verbatim: name).font(.pTitle3.weight(.heavy)).lineLimit(1).minimumScaleFactor(Device.mac ? max(0.7, 0.9) : 0.7)
            Spacer(minLength: 4)
            Button { model.resetFilterSettings() } label: {
                Image(systemName: "arrow.counterclockwise").font(.pSubheadline.weight(.bold))
                    .foregroundStyle(.white.opacity(0.8))
                    .frame(width: 32, height: 32)
                    .background(Theme.panel2, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(loc("Reset"))
            DoneCheck(size: 32, fill: Theme.check, ink: Theme.bg) { close() }
        }
    }

    @ViewBuilder
    private func rows(_ f: LookFilter) -> some View {
        slider("Strength", f.strength, def: 1) { v in model.editFilterStrength(v) }
        if let own = f.own {
            ownRows(f, own)
        } else {
            libraryRows(f)
        }
    }

    /// A saved filter: the sliders picked when it was saved (with an effect's own extra controls).
    @ViewBuilder
    private func ownRows(_ f: LookFilter, _ own: MyFilter) -> some View {
        ForEach(own.params) { p in
            paramSlider(f, p, title: p.title, own: own)
            ForEach(p.subParams) { sub in paramSlider(f, sub, title: sub.title, own: own) }
        }
        Button { confirmDelete = f.id } label: {
            Label(loc("Delete filter"), systemImage: "trash")
                .font(.pSubheadline.weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(1).minimumScaleFactor(Device.mac ? max(0.7, 0.9) : 0.7)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(Theme.panel2, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func paramSlider(_ f: LookFilter, _ p: LookParam, title: String, own: MyFilter) -> some View {
        let value = f.ownValue(p) ?? p.neutral
        let def = p.get({ var saved = Look(); saved.effects = own.effects; return saved }())
        if Device.mac {
            MacSliderRow(title: title, value: Binding(get: { f.ownValue(p) ?? p.neutral }, set: { model.editFilterTweak(p, $0) }),
                         range: p.range, display: { p.display($0) },
                         onEditingChanged: { e in if e { model.liveEditBegan() } else { model.liveEditEnded() } },
                         reset: { model.liveEditBegan(); model.editFilterTweak(p, def); model.liveEditEnded() },
                         ink: abs(value - def) < 0.005 ? .white : Theme.accent)
        } else {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(loc(title)).font(.pSubheadline.weight(.bold)).foregroundStyle(Theme.muted)
                Spacer()
                Text(verbatim: p.display(value)).font(.pSubheadline.weight(.bold).monospacedDigit())
            }
            BSlider(value: Binding(get: { f.ownValue(p) ?? p.neutral }, set: { model.editFilterTweak(p, $0) }), in: p.range,
                    onEditingChanged: { e in if e { model.liveEditBegan() } else { model.liveEditEnded() } })
                .doubleTapReset { model.liveEditBegan(); model.editFilterTweak(p, def); model.liveEditEnded() }
        }
        }
    }

    @ViewBuilder
    private func libraryRows(_ f: LookFilter) -> some View {
        // the effects the filter comes with (your values, or its own)
        let own = FilterLibrary.def(f.id)?.fx ?? FilterFX()
        let fx = f.shownFX ?? own
        let uses = own.uses
        if uses.grain {
            slider("Grain", fx.grain, def: own.grain) { v in model.editFilterFX { $0.grain = v } }
            slider("Grain size", fx.grainSize, def: own.grainSize) { v in model.editFilterFX { $0.grainSize = v } }
        }
        if uses.vignette {
            slider("Vignette", fx.vignette, def: own.vignette) { v in model.editFilterFX { $0.vignette = v } }
        }
        if uses.halation {
            slider("Halation", fx.halation, def: own.halation) { v in model.editFilterFX { $0.halation = v } }
        }
        if f.id.hasPrefix("lut:") {
            Button { removeLUT(f.id) } label: {
                Label(loc("Remove LUT"), systemImage: "trash")
                    .font(.pSubheadline.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(1).minimumScaleFactor(Device.mac ? max(0.7, 0.9) : 0.7)
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .background(Theme.panel2, in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private func slider(_ title: String, _ value: Double, def: Double, _ set: @escaping (Double) -> Void) -> some View {
        if Device.mac {
            MacSliderRow(title: title, value: Binding(get: { value }, set: set), range: 0...1,
                         display: { "\(Int(($0 * 100).rounded())) %" },
                         onEditingChanged: { e in if e { model.liveEditBegan() } else { model.liveEditEnded() } },
                         reset: { model.liveEditBegan(); set(def); model.liveEditEnded() },
                         ink: abs(value - def) < 0.005 ? .white : Theme.accent)
        } else {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(loc(title)).font(.pSubheadline.weight(.bold)).foregroundStyle(Theme.muted)
                Spacer()
                Text(verbatim: "\(Int((value * 100).rounded())) %").font(.pSubheadline.weight(.bold).monospacedDigit())
            }
            BSlider(value: Binding(get: { value }, set: set), in: 0...1,
                    onEditingChanged: { e in if e { model.liveEditBegan() } else { model.liveEditEnded() } })
                .doubleTapReset { model.liveEditBegan(); set(def); model.liveEditEnded() }
        }
        }
    }

    /// Takes it off here and out of your filters; other clips that use it keep their copy of the look.
    private func deleteOwn(_ id: String) {
        model.setFilter(nil)
        MyFilterStore.remove(id)
        likedRaw = likedRaw.split(separator: ",").map(String.init).filter { $0 != id }.joined(separator: ",")
        model.lutsVersion += 1
        close()
    }

    private func removeLUT(_ id: String) {
        let file = String(id.dropFirst(4))
        model.setFilter(nil)
        LUTLibrary.remove(file)
        FilterRenderer.forget(id)
        likedRaw = likedRaw.split(separator: ",").map(String.init).filter { $0 != id }.joined(separator: ",")
        model.lutsVersion += 1
        close()
    }
}
