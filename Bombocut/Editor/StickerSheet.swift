import ImageIO
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// GIFs (1.5, called Stickers until iOS 1.5 26): moving pictures in a grid, a tap puts one on the video at the
/// playhead. In categories since iOS 1.5.2 34 (GifLibrary.swift), a row of chips on top like Effects:
/// Mine: your own GIFs, imported from Photos or Files (MyGifs.swift) or made from a video with its subject cut out
/// (Create your own, GifMakerSheet.swift), kept for every project; Favorites (the heart, or hold a GIF);
/// Bombo: the green guy dancing on the beat (BomboDance.swift, iOS 1.5 06) and our own drawings (Stickers.swift);
/// Basic: circles, arrows, rays, underlines and marks drawn on, then wiggling (BasicGifs.swift).
/// `replacing` (iOS 1.6 10): the same library as a panel under the video, a tap puts the GIF on the selected layer instead
/// of its own (GifReplaceEdits.swift). The panel stays open, the GIF on the layer has a lime frame.
struct StickerSheet: View {
    @ObservedObject var model: EditorModel
    var replacing = false
    @ObservedObject private var mine = MyGifs.shared
    @Environment(\.dismiss) private var dismiss
    @State private var photosOpen = false
    @State private var photoItem: PhotosPickerItem?
    @State private var filesOpen = false
    @State private var deleting: MyGifs.Item?
    /// The Photos and Files pickers are shared (two of a kind on one view clash): true while they pick a video for
    /// Create your own.
    @State private var forMaker = false
    /// The video Create your own works on (copied into Media, gone when it closes).
    @State private var makerVideo: URL?

    var body: some View {
        pickers(Group { if replacing { panel } else { library } })
    }

    /// Mine, Favorites and the categories on top, like Effects (iOS 1.5.2 34, Krystof 2026-12-22)
    private var shelves: some View {
        LibraryShelfView(library: .gifs, categories: GifLibrary.categories,
                         emptyHint: "No favorite GIFs yet. Tap the heart on a GIF (or hold it) to keep it here, in every project.",
                         leading: [GifLibrary.mine], showsAll: false, fallback: GifLibrary.fallback,
                         opensAt: replacing ? currentShelf : nil) { shelf, favorites, toggle in
            shelfView(shelf, favorites: favorites, toggle: toggle)
        }
    }

    // MARK: Replace (iOS 1.6 10)

    /// The tile of the GIF on the layer.
    private var current: String? { replacing ? model.gifLayer?.gifID : nil }

    /// The category it is in.
    private var currentShelf: String? {
        guard let id = current else { return nil }
        return GifLibrary.items(mine: mine.items.map(\.id)).first { $0.id == id }?.categories.first
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(loc("Replace")).font(.title3.weight(.heavy)).padding(.horizontal, 20)
            ScrollViewReader { scroll in
                ScrollView {
                    shelves.padding(.horizontal, 20).padding(.bottom, 30)
                }
                .scrollIndicators(.hidden)
                .onAppear {
                    model.gifPanelOpened()
                    if let id = current { DispatchQueue.main.async { scroll.scrollTo(id, anchor: .center) } }
                }
            }
        }
        .padding(.top, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .sheet(isPresented: Binding(get: { makerVideo != nil }, set: { if !$0 { makerVideo = nil } })) {
            if let url = makerVideo {
                NavigationStack {
                    GifMakerView(video: url) { item in makerVideo = nil; kept(item) }
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) { EndButton(end: .close, inBar: true) { makerVideo = nil } }
                        }
                }
                .presentationBackground(Theme.bg)
            }
        }
    }

    // MARK: The library

    private var library: some View {
        NavigationStack {
            ScrollView { shelves.padding(16) }
            .background(Theme.bg.ignoresSafeArea())
            .navigationDestination(item: $makerVideo) { url in
                GifMakerView(video: url) { item in kept(item) }
            }
            .navigationTitle(loc("GIFs"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    EndButton(end: .close, inBar: true) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(Theme.bg)
    }

    /// Photos, Files and the question before a GIF of yours is deleted.
    private func pickers<V: View>(_ v: V) -> some View {
        v
        .photosPicker(isPresented: $photosOpen, selection: $photoItem, matching: forMaker ? .videos : .images,
                      photoLibrary: .shared())
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            photoItem = nil
            if forMaker {
                Task {
                    if let m = try? await item.loadTransferable(type: ImportedMovie.self) { makerVideo = m.url }
                    else { model.showNote(loc("This video can't be opened.")) }
                }
            } else {
                Task { await importPhoto(item) }
            }
        }
        .fileImporter(isPresented: $filesOpen, allowedContentTypes: forMaker ? [.movie] : MyGifs.types) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if forMaker {
                if let copy = try? Media.copyIn(url) { makerVideo = copy }
                else { model.showNote(loc("This video can't be opened.")) }
            } else {
                kept(MyGifs.shared.add(fileAt: url))
            }
        }
        .confirmationDialog(loc("Delete this GIF?"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button(loc("Delete"), role: .destructive) {
                if let d = deleting { mine.delete(d) }
                deleting = nil
            }
        } message: {
            Text(loc("It goes from Mine. Projects that use it keep it."))
        }
    }

    // MARK: Shelves (iOS 1.5.2 34)

    private var columns: [GridItem] { [GridItem(.adaptive(minimum: 100), spacing: 12)] }

    /// A shelf: a line about it, then its tiles (Mine: Import and Create your own first).
    @ViewBuilder
    private func shelfView(_ shelf: String, favorites: [String], toggle: @escaping (String) -> Void) -> some View {
        let items = LibraryShelf.filter(GifLibrary.items(mine: mine.items.map(\.id)), shelf: shelf, favorites: favorites,
                                        id: \.id, categories: \.categories)
        VStack(alignment: .leading, spacing: 10) {
            if !replacing, let note = Self.note(shelf) {
                Text(loc(note))
                    .font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            LazyVGrid(columns: columns, spacing: 12) {
                if shelf == GifLibrary.mine.id { mineActions }
                ForEach(items) { item in
                    tile(item, liked: favorites.contains(item.id)) { toggle(item.id) }
                        .id(item.id)
                }
            }
        }
    }

    private static func note(_ shelf: String) -> String? {
        switch shelf {
        case GifLibrary.mine.id:
            return "Your own GIFs, in every project: import one, or make one from a video with its subject cut out. Hold one to delete it."
        case GifLibrary.bombo: return "Dancing on the beat: 132 BPM, or your project's BPM when it has one."
        case GifLibrary.basics: return "Circles, arrows, rays, underlines and marks that draw themselves on, then wiggle. Any color, turn a layer to point it."
        default: return nil
        }
    }

    /// Import and Create your own (iOS 1.5 26).
    @ViewBuilder
    private var mineActions: some View {
        Menu {
            Button { forMaker = false; photosOpen = true } label: { Label(loc("From Photos"), systemImage: "photo.on.rectangle") }
            Button { forMaker = false; filesOpen = true } label: { Label(loc("From Files"), systemImage: "folder") }
        } label: {
            actionTile(loc("Import GIF"), icon: "square.and.arrow.down")
        }
        .accessibilityLabel(loc("Import GIF"))
        // a GIF from a video, its subject cut out (iOS 1.5 26)
        Menu {
            Button { forMaker = true; photosOpen = true } label: { Label(loc("Video from Photos"), systemImage: "video") }
            Button { forMaker = true; filesOpen = true } label: { Label(loc("Video from Files"), systemImage: "folder") }
        } label: {
            actionTile(loc("Create your own"), icon: "person.crop.rectangle.badge.plus")
        }
        .accessibilityLabel(loc("Create your own"))
    }

    /// A GIF: playing, its name under it, the heart in the corner. Tap puts it on the video; hold: Favorites (and
    /// Delete for your own).
    private func tile(_ item: GifItem, liked: Bool, toggle: @escaping () -> Void) -> some View {
        let name = title(item)
        let on = current == item.id
        return Button { add(item) } label: {
            VStack(spacing: 6) {
                picture(item)
                    .frame(maxWidth: .infinity)
                    .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 14))
                    .overlay {
                        if on { RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.accent, lineWidth: 2.5) }
                        if replacing, model.gifLoading == item.id {
                            ZStack {
                                RoundedRectangle(cornerRadius: 14).fill(.black.opacity(0.55))
                                ProgressView().tint(.white)
                            }
                        }
                    }
                Text(name)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(on ? Theme.accent : .white)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) { LikeHeart(liked: liked, toggle: toggle) }
        .contextMenu {
            Button(action: toggle) {
                Label(loc(liked ? "Remove from Favorites" : "Add to Favorites"), systemImage: liked ? "heart.slash" : "heart")
            }
            if case .mine(let file) = item, let m = mine.items.first(where: { $0.id == file }) {
                Button(role: .destructive) { deleting = m } label: { Label(loc("Delete"), systemImage: "trash") }
            }
        }
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func title(_ item: GifItem) -> String {
        switch item {
        case .mine(let file): return loc(file.hasPrefix(MyGifs.madePrefix) ? "Your GIF" : "Imported GIF")
        case .dance(let d): return d.title
        case .sticker(let s): return loc(s.name)
        }
    }

    @ViewBuilder
    private func picture(_ item: GifItem) -> some View {
        switch item {
        case .mine(let file):
            if let m = mine.items.first(where: { $0.id == file }) {
                AnimatedFileTile(url: m.url).aspectRatio(1, contentMode: .fit).padding(6)
            }
        case .dance(let d):
            BomboDanceTile(dance: d).aspectRatio(1, contentMode: .fit).padding(6)
        case .sticker(let s):
            StickerPreview(sticker: s).padding(10)
        }
    }

    private func add(_ item: GifItem) {
        if replacing { model.replaceGif(with: item); return }
        switch item {
        case .mine(let file):
            guard let m = mine.items.first(where: { $0.id == file }) else { return }
            dismiss()
            Task { await model.addMyGif(m) }
        case .dance(let d):
            dismiss()
            Task { await model.addBomboDance(d) }
        case .sticker(let s):
            model.addSticker(s)
            dismiss()
        }
    }

    private func actionTile(_ title: String, icon: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(Theme.accent)
                .frame(maxWidth: .infinity)
                .aspectRatio(1, contentMode: .fit)
                .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 14))
            Text(title)
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
    }

    private func importPhoto(_ item: PhotosPickerItem) async {
        guard let data = try? await item.loadTransferable(type: Data.self) else {
            model.showNote(loc("This picture can't be opened."))
            return
        }
        kept(MyGifs.shared.add(data: data, ext: item.supportedContentTypes.first?.preferredFilenameExtension))
    }

    /// An import is kept in Mine and goes on the video at the playhead.
    private func kept(_ item: MyGifs.Item?) {
        guard let item else {
            model.showNote(loc("This picture can't be opened."))
            return
        }
        if replacing { model.replaceGif(with: .mine(item.id)); return }
        dismiss()
        Task { await model.addMyGif(item) }
    }
}

/// An animated picture file (GIF, animated PNG, WebP) playing by the clock at its own frame times, small.
struct AnimatedFileTile: View {
    let url: URL
    @State private var frames: [CGImage] = []
    @State private var ends: [Double] = []     // each frame's end, seconds into the loop

    var body: some View {
        SwiftUI.TimelineView(.animation(minimumInterval: 1.0 / 30)) { tl in
            if let img = frame(at: tl.date.timeIntervalSinceReferenceDate) {
                Image(decorative: img, scale: 1).resizable().scaledToFit()
            } else {
                Color.clear
            }
        }
        .task(id: url) {
            let (f, e) = await Task.detached(priority: .utility) { [url] in Self.load(url) }.value
            frames = f
            ends = e
        }
    }

    private func frame(at t: Double) -> CGImage? {
        guard !frames.isEmpty else { return nil }
        guard frames.count > 1, let loop = ends.last, loop > 0 else { return frames[0] }
        let x = t.truncatingRemainder(dividingBy: loop)
        return frames[min(ends.firstIndex { x < $0 } ?? 0, frames.count - 1)]
    }

    nonisolated private static func load(_ url: URL) -> ([CGImage], [Double]) {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return ([], []) }
        let n = min(CGImageSourceGetCount(src), 150)
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceThumbnailMaxPixelSize: 220,
                                     kCGImageSourceCreateThumbnailWithTransform: true]
        let frames = (0..<n).compactMap { CGImageSourceCreateThumbnailAtIndex(src, $0, opts as CFDictionary) }
        var run = 0.0
        let ends = GifVideo.delays(src).prefix(n).map { run += $0; return run }
        return (frames, Array(ends))
    }
}
