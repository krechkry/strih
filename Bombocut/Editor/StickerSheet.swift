import ImageIO
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// GIFs (1.5, called Stickers until iOS 1.5 26): our own drawings, moving, in a grid. A tap puts one on the video at
/// the playhead. On top, Mine: your own GIFs, imported from Photos or Files (MyGifs.swift) or made from a video
/// with its subject cut out (Create your own, GifMakerSheet.swift), kept for every project;
/// then Dancing: the green guy dancing on the beat (BomboDance.swift, iOS 1.5 06).
struct StickerSheet: View {
    @ObservedObject var model: EditorModel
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
        NavigationStack {
            ScrollView {
                mineSection
                dancing
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 12)], spacing: 12) {
                    ForEach(Sticker.all) { s in
                        Button {
                            model.addSticker(s)
                            dismiss()
                        } label: {
                            VStack(spacing: 6) {
                                StickerPreview(sticker: s)
                                    .padding(10)
                                    .frame(maxWidth: .infinity)
                                    .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 14))
                                Text(loc(s.name))
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1).minimumScaleFactor(0.7)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(loc(s.name))
                    }
                }
                .padding(16)
            }
            .background(Theme.bg.ignoresSafeArea())
            .navigationDestination(item: $makerVideo) { url in
                GifMakerView(video: url) { item in kept(item) }
            }
            .navigationTitle(loc("GIFs"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Image(systemName: "xmark").font(.body.weight(.bold)) }
                        .accessibilityLabel(loc("Close"))
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(Theme.bg)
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

    // MARK: Mine (iOS 1.5 26)

    /// Your own GIFs: Import first, then the ones you have, newest first. Hold one to delete it.
    private var mineSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(loc("Mine")).font(.headline).foregroundStyle(.white)
            Text(loc("Your own GIFs, in every project: import one, or make one from a video with its subject cut out. Hold one to delete it."))
                .font(.footnote).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 12)], spacing: 12) {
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
                ForEach(mine.items) { item in
                    Button {
                        dismiss()
                        Task { await model.addMyGif(item) }
                    } label: {
                        AnimatedFileTile(url: item.url)
                            .aspectRatio(1, contentMode: .fit)
                            .padding(6)
                            .frame(maxWidth: .infinity)
                            .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button(role: .destructive) { deleting = item } label: { Label(loc("Delete"), systemImage: "trash") }
                    }
                    .accessibilityLabel(loc(item.made ? "Your GIF" : "Imported GIF"))
                }
            }
        }
        .padding(.horizontal, 16).padding(.top, 16)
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
        dismiss()
        Task { await model.addMyGif(item) }
    }

    /// The dances: tiles playing at their tempo, a tap adds one at the playhead (on the beat with a project tempo).
    private var dancing: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(loc("Dancing")).font(.headline).foregroundStyle(.white)
            Text(loc("Dancing on the beat: 132 BPM, or your project's BPM when it has one."))
                .font(.footnote).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 12)], spacing: 12) {
                ForEach(BomboDance.allCases) { dance in
                    Button {
                        dismiss()
                        Task { await model.addBomboDance(dance) }
                    } label: {
                        VStack(spacing: 6) {
                            BomboDanceTile(dance: dance)
                                .aspectRatio(1, contentMode: .fit)
                                .padding(6)
                                .frame(maxWidth: .infinity)
                                .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 14))
                            Text(dance.title)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .lineLimit(1).minimumScaleFactor(0.7)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(dance.title)
                }
            }
        }
        .padding(.horizontal, 16).padding(.top, 16)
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
