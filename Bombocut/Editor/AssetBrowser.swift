import SwiftUI
import UIKit

/// Mac: the Assets tab of the workspace (docs/mac.md block 17). Categories in a narrow column on the left, like
/// the Finder's sidebar, and the category's tiles on the right. A click puts the thing into the project: on the
/// selected clip or text, on the cut nearest the playhead, or in at the playhead, whatever fits.
/// Pictures and sounds can also be kept in your own library, which every project sees.
struct AssetBrowser: View {
    @ObservedObject var model: EditorModel
    @ObservedObject private var thumbs = ThumbnailCache.shared

    @AppStorage("macAssetCategory") private var categoryRaw = AssetCategory.texts.rawValue
    private var category: AssetCategory {
        AssetCategory(rawValue: categoryRaw).flatMap { Self.shown.contains($0) ? $0 : nil } ?? .texts
    }

    /// Effects and transitions have their own workspace tabs, filters their panel (with live pictures): one place
    /// each (block 25a, K-7), so the browser keeps what has no other home.
    static let shown: [AssetCategory] = AssetCategory.allCases.filter { ![.effects, .transitions, .filters].contains($0) }

    @State private var width: CGFloat = 300
    @State private var textPresets: [TextPreset] = []
    @State private var captionStyles: [CaptionTemplate] = []
    @State private var myFilters: [MyFilter] = []
    @State private var luts: [String] = []
    @State private var filterThumbs: [String: UIImage] = [:]
    @State private var libraryPictures: [OwnLibraryItem] = []
    @State private var librarySounds: [OwnLibraryItem] = []
    @State private var pictures: [URL: UIImage] = [:]

    /// Narrow: the categories are icons with a small name under them (at the workspace's usual width too, so the
    /// tiles get the room, block 25a).
    private var compact: Bool { width < 560 }

    var body: some View {
        HStack(spacing: 0) {
            categories
                .frame(width: compact ? 68 : 142)
            Rectangle().fill(Theme.line).frame(width: 1)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width = $0 }
        .onAppear { reload() }
        .onReceive(NotificationCenter.default.publisher(for: CloudPrefs.presetsChanged)) { _ in reload() }
        .onReceive(NotificationCenter.default.publisher(for: AssetLibrary.changed)) { _ in reload() }
        .onChange(of: categoryRaw) { _, _ in reload() }
        .task(id: filterSourceKey) { await loadFilterThumbs() }
    }

    // MARK: Categories

    private var categories: some View {
        ScrollView {
            VStack(spacing: 4) {
                ForEach(Self.shown) { c in
                    let on = c == category
                    Button { categoryRaw = c.rawValue } label: {
                        Group {
                            if compact {
                                VStack(spacing: 4) {
                                    Image(systemName: c.icon).font(.system(size: 16, weight: .bold))
                                    Text(loc(c.short)).font(.system(size: 10, weight: .bold))
                                        .lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.8)
                                }
                                .frame(maxWidth: .infinity, minHeight: 54)
                            } else {
                                HStack(spacing: 8) {
                                    Image(systemName: c.icon).font(.system(size: 14, weight: .bold)).frame(width: 20)
                                    Text(loc(c.short)).font(.pFootnote.weight(.bold)).lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 9).frame(height: 34)
                            }
                        }
                        .foregroundStyle(on ? .black : .white.opacity(0.85))
                        .background(on ? Theme.accent : .clear, in: RoundedRectangle(cornerRadius: 10))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(loc(c.title))
                }
            }
            .padding(6)
        }
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        let page = ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text(loc(category.title)).font(.pHeadline.weight(.heavy))
                Text(loc(category.hint)).font(.pCaption.weight(.semibold)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                switch category {
                case .texts: texts
                case .captions: captions
                case .filters: filters
                case .effects: effects
                case .transitions: transitions
                case .stacks: stacks
                case .sounds: sounds
                case .pictures: picturesPage
                }
            }
            .padding(10)
        }
        if category == .sounds || category == .pictures {
            page.fileDrop("Keep in my library") { keep($0) }
        } else {
            page
        }
    }

    private var grid: [GridItem] { [GridItem(.adaptive(minimum: 84), spacing: 8)] }

    private func section(_ title: String) -> some View {
        Text(loc(title)).font(.pCaption.weight(.heavy)).foregroundStyle(.white.opacity(0.7))
            .textCase(.uppercase).padding(.top, 4)
    }

    private func empty(_ s: String) -> some View {
        Text(loc(s)).font(.pFootnote.weight(.semibold)).foregroundStyle(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.panel2.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: Text styles

    private var selectedText: Overlay? {
        guard let i = model.selectedOverlayIndex, case .text = model.project.overlays[i].kind else { return nil }
        return model.project.overlays[i]
    }

    private var texts: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: grid, spacing: 8) {
                tile("New text", on: false, action: { model.pause(); model.addText() }) {
                    Image(systemName: "plus").font(.system(size: 20, weight: .heavy)).foregroundStyle(Theme.accent)
                }
                ForEach(textPresets) { p in
                    let on = selectedText.map { TextPreset.look($0.style) == TextPreset.look(p.style) } ?? false
                    tile(p.name, on: on, verbatim: true, action: { useText(p) }) { StyleSample(style: p.style) }
                        .contextMenu {
                            // block 29: right click
                            Button { model.pause(); model.addText(style: p.style) } label: { Label(loc("New text in this style"), systemImage: "plus") }
                            if selectedText != nil {
                                Button { useText(p) } label: { Label(loc("Put on the selected text"), systemImage: "textformat") }
                            }
                        }
                }
            }
            if textPresets.isEmpty {
                empty("Save a text's look in its Presets tab and it shows up here, in every project.")
            }
        }
    }

    private func useText(_ p: TextPreset) {
        model.pause()
        if selectedText != nil {
            model.setOverlay { o in o.style = TextPreset.restyled(o.style, with: p.style) }
        } else {
            model.addText(style: p.style)
        }
    }

    // MARK: Caption styles

    private var captions: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: grid, spacing: 8) {
                ForEach(captionStyles) { t in
                    tile(t.name, on: model.project.captions?.templateID == t.id, verbatim: true, action: { useCaptions(t) }) {
                        StyleSample(style: t.style)
                    }
                    .contextMenu {
                        Button { useCaptions(t) } label: { Label(loc("Put on the captions"), systemImage: "captions.bubble") }
                            .disabled(model.project.captions == nil)
                    }
                }
            }
            if model.project.captions == nil {
                empty("No captions yet. Make them in Captions in the tools, then pick a style here.")
            }
        }
    }

    private func useCaptions(_ t: CaptionTemplate) {
        guard let c = model.project.captions else { model.showToast(loc("Make captions first")); return }
        model.setCaptions(c.applying(t))
    }

    // MARK: Filters

    private var filters: some View {
        let mine = myFilters.map(FilterLibrary.def) + luts.map { FilterDef(id: FilterLibrary.lutID($0), name: LUTLibrary.title($0), colors: .lut($0)) }
        return VStack(alignment: .leading, spacing: 10) {
            if !mine.isEmpty {
                section("Mine")
                filterGrid(mine)
            }
            section("Filters")
            filterGrid(FilterLibrary.builtIn)
            section("Apple Log")
            filterGrid(FilterLibrary.appleLog)
        }
    }

    private func filterGrid(_ defs: [FilterDef]) -> some View {
        LazyVGrid(columns: grid, spacing: 8) {
            ForEach(defs) { d in
                tile(d.name, on: model.editedFilter?.id == d.id, verbatim: true, action: { useFilter(d) }) {
                    if let img = filterThumbs[d.id] {
                        Image(uiImage: img).resizable().scaledToFill()
                    } else {
                        Image(systemName: d.mono ? "circle.lefthalf.filled" : "camera.filters")
                            .font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.accent)
                    }
                }
                .contextMenu {
                    Button { useFilter(d) } label: {
                        Label(loc(model.editedFilter?.id == d.id ? "Take off the selected clip" : "Put on the selected clip"),
                              systemImage: "camera.filters")
                    }
                    .disabled(!model.filterTarget)
                }
                .draggable(DragItem.filter(d.id).text)
            }
        }
    }

    private func useFilter(_ d: FilterDef) {
        guard model.filterTarget else { model.showToast(loc("Select a clip first")); return }
        model.pause()
        model.setFilter(model.editedFilter?.id == d.id ? nil : FilterLibrary.pick(d.id))
    }

    /// The filter tiles show the selected clip (or the one under the playhead) with each filter.
    private var filterSourceKey: String {
        guard category == .filters else { return "" }
        return [model.selectedClipID?.uuidString, model.selectedOverlayIndex.map(String.init), String(myFilters.count + luts.count)]
            .compactMap { $0 }.joined(separator: "-")
    }

    private func loadFilterThumbs() async {
        guard category == .filters else { return }
        let ids = (FilterLibrary.builtIn + FilterLibrary.appleLog).map(\.id) + luts.map(FilterLibrary.lutID)
        let list = ids.map { LookFilter(id: $0) } + myFilters.map { LookFilter(id: $0.id, own: $0) }
        filterThumbs = await model.filterTilePictures(list)
    }

    // MARK: Effects and transitions

    private var effects: some View {
        LazyVGrid(columns: grid, spacing: 8) {
            ForEach(FXKind.library) { k in
                iconTile(k.title, k.icon, on: model.pickedClip?.fxs.contains { $0.kind == k } == true) { model.putEffect(k) }
                    .contextMenu {
                        Button { model.putEffect(k) } label: { Label(loc("Put on the selected clip"), systemImage: "sparkles") }
                            .disabled(model.selectedIndex == nil)
                        Button { model.putEffectEverywhere(k) } label: { Label(loc("Put on every clip"), systemImage: "square.stack") }
                    }
                    .draggable(DragItem.effect(k.rawValue).text)
            }
        }
    }

    private var transitions: some View {
        LazyVGrid(columns: grid, spacing: 8) {
            ForEach(MotionAnim.allCases.filter { $0 != .none }, id: \.self) { k in
                iconTile(k.title, k.icon, on: false) { model.putTransition { model.setCutTransition(k) } }
                    .contextMenu { transitionMenu { model.setCutTransition(k) } }
                    .draggable(DragItem.transition(k.rawValue).text)
            }
            ForEach(CutStyleKind.allCases) { k in
                iconTile(k.title, k.icon, on: false) { model.putTransition { model.setCutStyle(k) } }
                    .contextMenu { transitionMenu { model.setCutStyle(k) } }
                    .draggable(DragItem.cutStyle(k.rawValue).text)
            }
        }
    }

    @ViewBuilder
    private func transitionMenu(_ apply: @escaping () -> Void) -> some View {
        Button { model.putTransition(apply) } label: { Label(loc("On the cut at the playhead"), systemImage: "scissors") }
        Button { model.macTransitionEverywhere(apply) } label: { Label(loc("On every cut"), systemImage: "square.stack") }
    }

    // MARK: Stacks

    private var stacks: some View {
        let list = model.project.stacks.compactMap { s -> (ClipStack, Double, Double, String)? in
            guard let t = model.project.stackTime(s),
                  let first = model.project.clips.first(where: { $0.id == s.clipIDs.first }) else { return nil }
            return (s, t.start, t.end, first.mediaFile)
        }.sorted { $0.1 < $1.1 }
        return VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: grid, spacing: 8) {
                ForEach(Array(list.enumerated()), id: \.element.0.id) { n, item in
                    let (s, start, end, file) = item
                    tile(String(format: loc("Stack %lld"), n + 1), on: model.selectedStackID == s.id,
                         detail: Self.clock(end - start), verbatim: true,
                         action: { model.pause(); model.scrub(to: start + 0.01); model.selectStack(s.id) }) {
                        ZStack {
                            ClipTile.tint(file)
                            if let img = thumbs.image(file: file, at: 0.5) { Image(uiImage: img).resizable().scaledToFill() }
                            Image(systemName: "square.stack.3d.up.fill").font(.system(size: 16, weight: .heavy))
                                .foregroundStyle(.white).shadow(radius: 3)
                        }
                    }
                    .contextMenu {
                        Button { model.pause(); model.scrub(to: start + 0.01); model.selectStack(s.id) } label: {
                            Label(loc("Select"), systemImage: "cursorarrow.click")
                        }
                        Button { model.toggleStackOpen(s.id) } label: { Label(loc(s.open ? "Close stack" : "Open stack"), systemImage: "square.stack.3d.up") }
                    }
                }
            }
            if list.isEmpty {
                empty("No Stacks yet. Hold neighbouring clips together with Stack in the tools and they show up here.")
            }
        }
    }

    // MARK: Music and sounds

    private var sounds: some View {
        let used = model.project.soundFiles
        return VStack(alignment: .leading, spacing: 10) {
            section("In this project")
            if used.isEmpty {
                empty("No sounds in this project yet.")
            } else {
                LazyVGrid(columns: grid, spacing: 8) {
                    ForEach(used, id: \.file) { s in
                        tile(s.name, on: false, detail: Self.clock(s.length), verbatim: true,
                             action: { model.pause(); model.placeAudio(file: s.file, name: s.name, sourceDuration: s.length, at: model.currentTime) }) {
                            Image(systemName: "waveform").font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.accent)
                        }
                        .contextMenu {
                            Button(loc("Keep in my library")) { keep(Paths.mediaURL(s.file), name: s.name) }
                        }
                        .draggable(DragItem.media(s.file).text)
                    }
                }
            }
            section("My library")
            if librarySounds.isEmpty {
                empty("Drop music and sounds here from the Finder, or right-click a sound above: Keep in my library.")
            } else {
                LazyVGrid(columns: grid, spacing: 8) {
                    ForEach(librarySounds) { item in
                        tile(item.name, on: false, verbatim: true, action: { useLibrary(item) }) {
                            Image(systemName: "music.note").font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.accent)
                        }
                        .contextMenu { libraryMenu(item) }
                        .draggable(DragItem.librarySound(item.url.path).text)
                    }
                }
            }
        }
    }

    // MARK: Pictures and logos

    private var picturesPage: some View {
        let used = model.project.layerPictures
        return VStack(alignment: .leading, spacing: 10) {
            section("In this project")
            if used.isEmpty {
                empty("No pictures on top of the video yet.")
            } else {
                LazyVGrid(columns: grid, spacing: 8) {
                    ForEach(used, id: \.self) { file in
                        let url = Paths.mediaURL(file)
                        tile("Picture", on: false, action: {
                            model.pause()
                            Task { await model.addMediaOverlay(url: url, isVideo: false) }
                        }) { picture(url) }
                        .contextMenu {
                            Button(loc("Keep in my library")) { keep(url, name: loc("Picture")) }
                        }
                        .draggable(DragItem.media(file).text)
                    }
                }
            }
            section("My library")
            if libraryPictures.isEmpty {
                empty("Drop your logos and pictures here from the Finder, or right-click a picture above: Keep in my library.")
            } else {
                LazyVGrid(columns: grid, spacing: 8) {
                    ForEach(libraryPictures) { item in
                        tile(item.name, on: false, verbatim: true, action: { useLibrary(item) }) { picture(item.url) }
                            .contextMenu { libraryMenu(item) }
                            .draggable(DragItem.libraryPicture(item.url.path).text)
                    }
                }
            }
        }
    }

    private func picture(_ url: URL) -> some View {
        ZStack {
            Theme.panel2
            if let img = pictures[url] {
                Image(uiImage: img).resizable().scaledToFit().padding(4)
            } else {
                Image(systemName: "photo").foregroundStyle(Theme.muted)
                    .task { loadPicture(url) }
            }
        }
    }

    private func loadPicture(_ url: URL) {
        Task.detached(priority: .utility) {
            let img = UIImage(contentsOfFile: url.path)?.preparingThumbnail(of: CGSize(width: 180, height: 120))
            await MainActor.run { if let img { pictures[url] = img } }
        }
    }

    // MARK: Your library

    @ViewBuilder
    private func libraryMenu(_ item: OwnLibraryItem) -> some View {
        Button(loc("Remove from my library"), role: .destructive) {
            AssetLibrary.shared.remove(item)
            NotificationCenter.default.post(name: AssetLibrary.changed, object: nil)
        }
    }

    /// From the library into the project (the project gets its own copy).
    private func useLibrary(_ item: OwnLibraryItem) {
        model.pause()
        Task {
            switch item.kind {
            case .sound:
                await model.addAudioFile(item.url)
            case .picture:
                guard let copy = try? Media.copyIn(item.url) else { return }
                await model.addMediaOverlay(url: copy, isVideo: false)
            }
        }
    }

    private func keep(_ urls: [URL]) {
        var kept = 0
        for u in urls where AssetLibrary.kind(of: u) != nil {
            if (try? AssetLibrary.shared.add(u)) != nil { kept += 1 }
        }
        NotificationCenter.default.post(name: AssetLibrary.changed, object: nil)
        model.showToast(kept > 0 ? String(format: loc("%lld kept in your library"), kept) : loc("Only pictures and sounds go into the library."))
    }

    private func keep(_ url: URL, name: String) {
        guard (try? AssetLibrary.shared.add(url, name: name)) != nil else { return }
        NotificationCenter.default.post(name: AssetLibrary.changed, object: nil)
        model.showToast(loc("Kept in your library"))
    }

    // MARK: Loading

    private func reload() {
        switch category {
        case .texts: textPresets = TextPresetStore.load()
        case .captions: captionStyles = TemplateStore.load()
        case .filters:
            myFilters = MyFilterStore.load()
            luts = LUTLibrary.files()
        case .sounds: librarySounds = AssetLibrary.shared.items(.sound)
        case .pictures: libraryPictures = AssetLibrary.shared.items(.picture)
        case .effects, .transitions, .stacks: break
        }
    }

    // MARK: Tiles

    private func iconTile(_ title: String, _ icon: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        tile(title, on: on, action: action) {
            Image(systemName: icon).font(.system(size: 20, weight: .bold)).foregroundStyle(on ? .black : Theme.accent)
        }
    }

    /// A square-ish tile: a picture on top, the name under it, lime while it's in use.
    private func tile<P: View>(_ title: String, on: Bool, detail: String? = nil, verbatim: Bool = false,
                               action: @escaping () -> Void, @ViewBuilder preview: () -> P) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                preview()
                    .frame(maxWidth: .infinity).frame(height: 54)
                    .background(on ? Theme.accent.opacity(0.25) : Theme.bg.opacity(0.5))
                    .clipShape(RoundedRectangle(cornerRadius: 9))
                Text(verbatim ? title : loc(title)).font(.pCaption.weight(.bold)).lineLimit(1).minimumScaleFactor(0.75)
                    .foregroundStyle(on ? .black : .white)
                if let detail {
                    Text(verbatim: detail).font(.pCaption2.weight(.semibold)).foregroundStyle(on ? .black.opacity(0.6) : Theme.muted)
                }
            }
            .padding(5)
            .frame(maxWidth: .infinity)
            .background(on ? Theme.accent : Theme.panel2, in: RoundedRectangle(cornerRadius: 12))
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }

    private static func clock(_ s: Double) -> String {
        let t = Int(s.rounded())
        return String(format: "%d:%02d", t / 60, t % 60)
    }
}

/// "Aa" in a text or caption style's font and colors (the asset browser, Find a feature).
struct StyleSample: View {
    let style: CaptionStyle
    var size: CGFloat = 24

    var body: some View {
        let st = style
        Text(verbatim: st.caps ? "AA" : "Aa")
            .font(Font(CaptionRenderer.uiFont(st, size: size) as CTFont))
            .foregroundStyle(Color(red: st.text.r, green: st.text.g, blue: st.text.b))
            .padding(.horizontal, 8).padding(.vertical, 2)
            .background(st.box ? Color(red: st.boxColor.r, green: st.boxColor.g, blue: st.boxColor.b).opacity(st.boxOpacity) : .clear,
                        in: RoundedRectangle(cornerRadius: 6))
            .shadow(color: st.strokeWidth > 0 ? .black : .clear, radius: 0, x: 1, y: 1)
            .shadow(color: st.shadow ? .black.opacity(0.6) : .clear, radius: 3, y: 2)
    }
}
