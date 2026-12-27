import AVFoundation
import Photos
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// BOMBOCUT's own gallery, like the Photos app: everything or just videos / photos / favorites, slide a finger
/// across to select many, the selection order is the clip order, and what is already in the project is marked.
/// Needs access to the library; without it, the system picker takes over (`fallback`).
struct MediaPicker: View {
    /// Photos items already used in the project (marked, still pickable).
    var used: Set<String> = []
    /// 1: tap picks and closes (overlays).
    var limit = 50
    var title = "Add clips"
    let done: ([PHAsset]) -> Void
    let fallback: () -> Void
    @Environment(\.dismiss) private var dismiss

    enum Filter: String, CaseIterable {
        case all, videos, photos, favorites
        var title: String {
            switch self {
            case .all: return "All"
            case .videos: return "Videos"
            case .photos: return "Photos"
            case .favorites: return "Favorites"
            }
        }
    }

    @AppStorage("pickerFilter") private var filter = Filter.all
    /// The album shown ("" = the whole library) and the order (user, 2026-11-21: clips for an edit go in one album).
    @AppStorage("pickerAlbum") private var albumID = ""
    @AppStorage("pickerSort") private var sort = GallerySort.created
    @State private var albums: [PHAssetCollection] = []
    @State private var manageAccess = false
    @State private var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @State private var fetch: PHFetchResult<PHAsset>?
    @State private var picked: [String] = []                // local identifiers, in the order picked
    @State private var index: [String: Int] = [:]           // picked id → index in the current fetch
    @State private var painting = false
    @State private var paintAnchor: Int?
    @State private var paintTarget = true
    @State private var paintBase: [String] = []

    /// Four across on iPhone; a wide iPad window fits more, so the thumbnails stay about the same size.
    private static func columns(_ width: CGFloat) -> Int { max(4, Int(width / 150)) }
    private static let spacing: CGFloat = 2

    var body: some View {
        NavigationStack {
            Group {
                switch status {
                case .authorized, .limited: grid
                case .notDetermined: ProgressView().tint(Theme.accent)
                default: noAccess
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.bg)
            .navigationTitle(loc(title))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    EndButton(end: .close, inBar: true, label: "Cancel") { dismiss() }
                }
                if status == .authorized || status == .limited {
                    ToolbarItem(placement: .topBarTrailing) { sortMenu }
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) { if status == .authorized || status == .limited { filters } }
            // floats over the grid (as a bar it pushed the whole grid up when it appeared)
            .overlay(alignment: .bottom) {
                if limit > 1 && !picked.isEmpty {
                    addBar.transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.spring(duration: 0.28, bounce: 0.15), value: picked.isEmpty)
        }
        .task {
            if status == .notDetermined { status = await PHPhotoLibrary.requestAuthorization(for: .readWrite) }
            load()
        }
        .onChange(of: filter) { load() }
        .onChange(of: albumID) { load() }
        .onChange(of: sort) { load() }
    }

    // MARK: Parts

    /// The last chip of the filter row: which album (the whole library first). Lime while an album is picked
    /// (user, 2026-11-21: in the row, not as the title).
    private var albumChip: some View {
        let picked = !albumID.isEmpty
        return Menu {
            Picker(selection: $albumID) {
                Label(loc("All photos"), systemImage: "photo.on.rectangle").tag("")
                ForEach(albums, id: \.localIdentifier) { a in
                    Text(verbatim: a.localizedTitle ?? "").tag(a.localIdentifier)
                }
            } label: { EmptyView() }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 5) {
                Text(verbatim: albumTitle)
                    .font(.subheadline.weight(.bold))
                    .lineLimit(1)
                Image(systemName: "chevron.down").font(.caption.weight(.heavy))
            }
            .foregroundStyle(picked ? .black : .white)
            .padding(.horizontal, 14).frame(height: 34)
            .frame(maxWidth: 180)
            .background(picked ? Theme.accent : Theme.panel2, in: Capsule())
        }
        .accessibilityLabel(loc("Album"))
    }

    private var albumTitle: String {
        if !albumID.isEmpty, let a = albums.first(where: { $0.localIdentifier == albumID }) {
            return a.localizedTitle ?? loc("Album")
        }
        return loc("Album")
    }

    /// Same icon and size as Home's project sorting.
    private var sortMenu: some View {
        Menu {
            Picker(selection: $sort) {
                ForEach(GallerySort.allCases) { o in
                    Label(loc(o.title), systemImage: o.icon).tag(o)
                }
            } label: { EmptyView() }
            .pickerStyle(.inline)
        } label: {
            // the size of Home's sort icon, white like the close button next to it
            Image(systemName: "arrow.up.arrow.down")
                .font(.footnote.weight(.bold))
                .foregroundStyle(.white)
        }
        .accessibilityLabel(loc("Sort by"))
    }

    /// All / Videos / Photos / favorites (a heart) and the album chip, one row.
    private var filters: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(Filter.allCases, id: \.self) { f in
                    Button { filter = f } label: { filterLabel(f) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(loc(f.title))
                }
                albumChip
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
        }
        .scrollIndicators(.hidden)
        .background(Theme.bg)
    }

    @ViewBuilder
    private func filterLabel(_ f: Filter) -> some View {
        let on = filter == f
        Group {
            if f == .favorites {
                Image(systemName: on ? "heart.fill" : "heart").font(.subheadline.weight(.bold))
                    .frame(width: 22)
            } else {
                Text(loc(f.title)).font(.subheadline.weight(.bold))
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .foregroundStyle(on ? .black : .white)
        .padding(.horizontal, 14).frame(height: 34)
        .background(on ? Theme.accent : Theme.panel2, in: Capsule())
    }

    private var addBar: some View {
        Button {
            let assets = picked.compactMap { id in PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject }
            dismiss()
            done(assets)
        } label: {
            Text(String(format: loc("Add %lld"), picked.count))
                .font(.headline.weight(.heavy)).foregroundStyle(.black)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(Theme.accent, in: Capsule())
        }
        .buttonStyle(.plain)
        .shadow(color: .black.opacity(0.5), radius: 12, y: 4)
        .padding(.horizontal, 16).padding(.bottom, 10)
    }

    private var noAccess: some View {
        VStack(spacing: 14) {
            Image(systemName: "photo.on.rectangle.angled").font(.system(size: 40, weight: .semibold)).foregroundStyle(Theme.muted)
            Text("BOMBOCUT can't see your library").font(.title3.weight(.heavy))
            Text("Allow access in Settings to pick clips here, with slide to select. Or pick them in the system picker.")
                .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
            Button {
                if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
            } label: {
                Text("Open Settings").font(.headline.weight(.bold)).foregroundStyle(.black)
                    .padding(.horizontal, 22).frame(height: 46)
                    .background(Theme.accent, in: Capsule())
            }
            .buttonStyle(.plain)
            Button("Use the system picker") { dismiss(); fallback() }
                .font(.subheadline.weight(.bold)).tint(.white)
        }
        .padding(30)
    }

    @ViewBuilder
    private var grid: some View {
        if let fetch {
            GeometryReader { g in
                let n = Self.columns(g.size.width)
                let side = (g.size.width - Self.spacing * CGFloat(n - 1)) / CGFloat(n)
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(side), spacing: Self.spacing), count: n),
                              spacing: Self.spacing) {
                        ForEach(0..<fetch.count, id: \.self) { i in
                            cell(fetch.object(at: i), index: i, side: side)
                        }
                    }
                    .gesture(SidewaysPan { start, now in
                        paint(from: cellIndex(start, side: side, n: n, count: fetch.count), to: cellIndex(now, side: side, n: n, count: fetch.count))
                    } ended: {
                        paintEnded()
                    })
                    // room under the last row for the floating Add button, always there so nothing jumps
                    Color.clear.frame(height: limit > 1 ? 84 : 0)
                    if status == .limited { limitedNote }
                }
                .scrollDisabled(painting)
                .defaultScrollAnchor(.bottom)
                .id("\(filter.rawValue)|\(albumID)|\(sort.rawValue)")
            }
        } else {
            ProgressView().tint(Theme.accent)
        }
    }

    private func cell(_ a: PHAsset, index i: Int, side: CGFloat) -> some View {
        let id = a.localIdentifier
        let order = picked.firstIndex(of: id)
        return ZStack {
            AssetThumb(asset: a, side: side)
            if used.contains(id) && order == nil {
                Color.black.opacity(0.45)
            }
        }
        .frame(width: side, height: side)
        .clipped()
        .overlay(alignment: .bottomLeading) {
            // a favorite in Photos: a little heart, like in Photos
            if a.isFavorite {
                Image(systemName: "heart.fill").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.7), radius: 2)
                    .padding(5)
                    .accessibilityLabel(loc("Favorites"))
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if a.mediaType == .video {
                Text(Self.time(a.duration)).font(.caption2.weight(.heavy).monospacedDigit()).foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.7), radius: 2)
                    .padding(5)
            }
        }
        .overlay {
            if used.contains(id) && order == nil {
                // already in the timeline: a check in the middle
                Image(systemName: "checkmark").font(.system(size: 20, weight: .heavy)).foregroundStyle(.black)
                    .frame(width: 40, height: 40)
                    .background(Theme.accent, in: Circle())
                    .shadow(color: .black.opacity(0.4), radius: 3)
                    .accessibilityLabel(loc("In the timeline"))
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .topTrailing) {
            if let order {
                Text(verbatim: "\(order + 1)").font(.caption.weight(.heavy)).foregroundStyle(.black)
                    .frame(width: 24, height: 24).background(Theme.accent, in: Circle())
                    .overlay(Circle().strokeBorder(.black.opacity(0.3), lineWidth: 1))
                    .padding(5)
            } else if limit > 1 {
                Circle().strokeBorder(.white.opacity(0.9), lineWidth: 1.5).frame(width: 22, height: 22).padding(6)
                    .shadow(color: .black.opacity(0.4), radius: 2)
            }
        }
        .overlay { if order != nil { Rectangle().strokeBorder(Theme.accent, lineWidth: 3) } }
        .contentShape(Rectangle())
        .onTapGesture { tap(a, index: i) }
        // hold: a bigger look (a video plays), like in Photos
        .contextMenu {
            Button(loc(limit == 1 ? "Add" : (order == nil ? "Select" : "Deselect")),
                   systemImage: order == nil ? "checkmark.circle" : "xmark.circle") { tap(a, index: i) }
        } preview: {
            AssetPreview(asset: a)
        }
    }

    // MARK: Selection

    private func cellIndex(_ p: CGPoint, side: CGFloat, n: Int, count: Int) -> Int? {
        guard p.x >= 0, p.y >= 0 else { return nil }
        let col = min(Int(p.x / (side + Self.spacing)), n - 1), row = Int(p.y / (side + Self.spacing))
        let k = row * n + col
        return k < count ? k : nil
    }

    /// Slide select, like Photos: start on an item, everything from there to the finger gets selected (or
    /// unselected, when the first one was selected), in the order the finger went.
    private func paint(from a: Int?, to b: Int?) {
        guard limit > 1, let fetch else { return }
        if paintAnchor == nil {
            guard let a else { return }
            paintAnchor = a
            paintTarget = !picked.contains(fetch.object(at: a).localIdentifier)
            paintBase = picked
            painting = true
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
        guard let anchor = paintAnchor, let b else { return }
        let range = anchor <= b ? Array(anchor...b) : Array((b...anchor).reversed())
        var list = paintBase
        var ix = index
        for k in range {
            let id = fetch.object(at: k).localIdentifier
            if paintTarget {
                if !list.contains(id) && list.count < limit { list.append(id); ix[id] = k }
            } else {
                list.removeAll { $0 == id }
                ix[id] = nil
            }
        }
        if list != picked {
            picked = list
            index = ix.filter { list.contains($0.key) }
            UISelectionFeedbackGenerator().selectionChanged()
        }
    }

    private func paintEnded() {
        paintAnchor = nil
        painting = false
    }

    private func tap(_ a: PHAsset, index i: Int) {
        let id = a.localIdentifier
        if limit == 1 {
            dismiss()
            done([a])
            return
        }
        if picked.contains(id) {
            picked.removeAll { $0 == id }
            index[id] = nil
        } else if picked.count < limit {
            picked.append(id)
            index[id] = i
        }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    /// Limited Photos access: what it means, and Manage (like Instagram's) = pick more photos right here, or
    /// open BOMBOCUT's page in Settings.
    private var limitedNote: some View {
        HStack(alignment: .center, spacing: 12) {
            Text("BOMBOCUT sees only the items you allowed.")
                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button { manageAccess = true } label: {
                Text("Manage").font(.subheadline.weight(.bold)).foregroundStyle(.white)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .padding(.horizontal, 14).frame(height: 34)
                    .background(Theme.panel2, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .confirmationDialog("", isPresented: $manageAccess, titleVisibility: .hidden) {
            Button(loc("Select more photos")) { pickMore() }
            Button(loc("Change settings")) {
                if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
            }
            Button(loc("Cancel"), role: .cancel) {}
        }
    }

    /// Apple's own picker for adding photos and videos to what BOMBOCUT may see; the grid reloads after.
    private func pickMore() {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        guard var top = scene?.keyWindow?.rootViewController else { return }
        while let next = top.presentedViewController { top = next }
        PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: top) { _ in
            Task { @MainActor in
                status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
                load()
            }
        }
    }

    private func load() {
        guard status == .authorized || status == .limited else { return }
        if albums.isEmpty {
            var list: [PHAssetCollection] = []
            PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil)
                .enumerateObjects { c, _, _ in list.append(c) }
            albums = list
        }
        let o = PHFetchOptions()
        // newest / longest nearest the thumb: the grid opens at its bottom
        switch sort {
        case .created: o.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        case .added: break      // Photos' own order: in an album, the order things were put in
        case .duration: o.sortDescriptors = [NSSortDescriptor(key: "duration", ascending: true)]
        }
        switch filter {
        case .all:
            o.predicate = NSPredicate(format: "mediaType == %d || mediaType == %d", PHAssetMediaType.video.rawValue, PHAssetMediaType.image.rawValue)
        case .videos: o.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.video.rawValue)
        case .photos: o.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        case .favorites:
            o.predicate = NSPredicate(format: "favorite == YES && (mediaType == %d || mediaType == %d)",
                                      PHAssetMediaType.video.rawValue, PHAssetMediaType.image.rawValue)
        }
        let album = albumID.isEmpty ? nil
            : PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [albumID], options: nil).firstObject
        if album == nil && !albumID.isEmpty { albumID = "" }
        let f = album.map { PHAsset.fetchAssets(in: $0, options: o) } ?? PHAsset.fetchAssets(with: o)
        fetch = f
        // where the picked items sit in this list (the ones filtered out keep their place in the order)
        var ix: [String: Int] = [:]
        if !picked.isEmpty {
            let found = PHAsset.fetchAssets(withLocalIdentifiers: picked, options: nil)
            found.enumerateObjects { a, _, _ in
                let k = f.index(of: a)
                if k != NSNotFound { ix[a.localIdentifier] = k }
            }
        }
        index = ix
    }

    static func time(_ d: Double) -> String {
        let s = Int(d.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// One square thumbnail from Photos (iCloud items load when they can).
private struct AssetThumb: View {
    let asset: PHAsset
    let side: CGFloat
    @State private var image: UIImage?
    @Environment(\.displayScale) private var scale

    var body: some View {
        ZStack {
            Theme.panel2
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
                    .frame(width: side, height: side)
            }
        }
        .frame(width: side, height: side)
        .task(id: asset.localIdentifier) {
            let o = PHImageRequestOptions()
            o.deliveryMode = .opportunistic
            o.isNetworkAccessAllowed = true
            o.resizeMode = .fast
            let px = side * scale
            PHCachingImageManager.default().requestImage(for: asset, targetSize: CGSize(width: px, height: px),
                                                          contentMode: .aspectFill, options: o) { img, _ in
                if let img { image = img }
            }
        }
    }
}

extension Media {
    /// A Photos item copied into the Media folder in its original quality (iCloud items are downloaded):
    /// a video's file as recorded (with its edits, when it was edited in Photos), or a photo's image data.
    /// `dest`: where it goes (a new name otherwise), used to bring back a light project file's videos.
    /// A video already copied in for another project (same Photos item, not edited since) is reused instead of
    /// copied again: one file here, one file in iCloud (`PhotosMedia`).
    /// `work` / `row`: the import checklist row this item reports to (downloading from iCloud, copying).
    static func load(_ asset: PHAsset, to dest: URL? = nil, work: WorkSteps? = nil, row: Int = 0) async -> URL? {
        Paths.ensure()
        if asset.mediaType == .video {
            if dest == nil, let same = PhotosMedia.existing(asset) {
                work?.update(row, loc("Already in BOMBOCUT"), progress: 1)
                return same
            }
            let res = PHAssetResource.assetResources(for: asset)
            guard let r = res.first(where: { $0.type == .fullSizeVideo }) ?? res.first(where: { $0.type == .video }) else { return nil }
            let ext = (r.originalFilename as NSString).pathExtension.lowercased()
            let url = dest ?? Paths.mediaURL(UUID().uuidString + "." + (ext.isEmpty ? "mov" : ext))
            let o = PHAssetResourceRequestOptions()
            o.isNetworkAccessAllowed = true
            // only called while the original comes down from iCloud
            o.progressHandler = { p in
                work?.markCloud()
                work?.update(row, String(format: loc("Downloading from iCloud · %lld %%"), Int(p * 100)), progress: p)
            }
            work?.update(row, loc("Copying into BOMBOCUT…"), progress: nil)
            let watch = WorkText.watch(url) { n in
                work?.update(row, String(format: loc("Copying into BOMBOCUT · %@"), WorkText.bytes(n)), progress: nil)
            }
            defer { watch.cancel() }
            do {
                try await PHAssetResourceManager.default().writeData(for: r, toFile: url, options: o)
                PhotosMedia.remember(asset, url)
                return url
            } catch {
                try? FileManager.default.removeItem(at: url)
                return nil
            }
        }
        let o = PHImageRequestOptions()
        o.isNetworkAccessAllowed = true
        o.version = .current
        o.deliveryMode = .highQualityFormat
        o.progressHandler = { p, _, _, _ in
            work?.markCloud()
            work?.update(row, String(format: loc("Downloading from iCloud · %lld %%"), Int(p * 100)), progress: p)
        }
        work?.update(row, loc("Copying into BOMBOCUT…"), progress: nil)
        let got: (Data, String)? = await withCheckedContinuation { c in
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: o) { data, uti, _, _ in
                c.resume(returning: data.map { ($0, uti ?? "public.jpeg") })
            }
        }
        guard let (data, uti) = got else { return nil }
        let ext = UTType(uti)?.preferredFilenameExtension ?? "jpg"
        let url = dest ?? Paths.mediaURL(UUID().uuidString + "." + ext)
        return (try? data.write(to: url)) != nil ? url : nil
    }

    /// Picked Photos items as clips, in the picked order, each remembering where it came from.
    /// One checklist row per picked item ("Video 1 · 0:14", "Photo 2"), for `makeClips(from:work:)`.
    @MainActor
    static func importSteps(_ assets: [PHAsset], title: String = "Importing media") -> WorkSteps {
        WorkSteps(title: title, steps: assets.enumerated().map { k, a in
            a.mediaType == .video
                ? String(format: loc("Video %lld · %@"), k + 1, Fmt.duration(a.duration))
                : String(format: loc("Photo %lld"), k + 1)
        })
    }

    /// `work`: rows made by `importSteps`, one per asset, told what is happening to each (one after another).
    static func makeClips(from assets: [PHAsset], work: WorkSteps? = nil) async -> (clips: [Clip], firstSize: CGSize?) {
        var clips: [Clip] = []
        var first: CGSize?
        // Getting the files (iCloud download + copy) runs 3 at a time: each iCloud clip takes a few seconds to
        // get going, and those waits overlap instead of adding up. The clips are made one by one in the picked
        // order, each as soon as it and all before it are here.
        var loaded: [Int: URL] = [:]
        var missing: Set<Int> = []
        var nextToStart = 0, nextToRead = 0, running = 0
        await withTaskGroup(of: (Int, URL?).self) { group in
            while true {
                while nextToStart < assets.count, running < 3 {
                    if let work, await work.cancelled { break }
                    let k = nextToStart, a = assets[k]
                    group.addTask { (k, await load(a, work: work, row: k)) }
                    nextToStart += 1
                    running += 1
                }
                guard running > 0, let (k, url) = await group.next() else { break }
                running -= 1
                if let url { loaded[k] = url } else { missing.insert(k) }
                // every clip that's next in order and here
                while nextToRead < nextToStart, loaded[nextToRead] != nil || missing.contains(nextToRead) {
                    let i = nextToRead
                    nextToRead += 1
                    guard let url = loaded.removeValue(forKey: i) else {
                        await work?.failed(i, loc("Couldn't get it from Photos"), why: loc("Couldn't get it from Photos"))
                        continue
                    }
                    // cancelled: what came down for it goes
                    if let work, await work.cancelled {
                        if !PhotosMedia.isShared(url) { try? FileManager.default.removeItem(at: url) }
                        continue
                    }
                    let a = assets[i]
                    await work?.working(i, a.mediaType == .video ? loc("Reading the clip…") : loc("Turning the photo into a clip…"))
                    // a camera format this iPhone has no decoder for: said out loud instead of a black clip
                    if a.mediaType == .video, let why = await CameraVideo.problem(url) {
                        await work?.failed(i, loc("Couldn't open it"), why: why)
                        continue
                    }
                    // a reused file belongs to other projects too: never removed here, even when it can't be read
                    let got: (clips: [Clip], firstSize: CGSize?)
                    if PhotosMedia.isShared(url) {
                        got = await videoClip(url)
                    } else {
                        got = await makeClips(from: [url])
                    }
                    if first == nil { first = got.firstSize }
                    if got.clips.isEmpty {
                        await work?.failed(i, loc("Couldn't open it"), why: loc("Couldn't open it"))
                    } else {
                        await work?.done(i, WorkText.clipInfo(got.firstSize))
                    }
                    clips += got.clips.map { var c = $0; c.asset = a.localIdentifier; return c }
                }
            }
        }
        return (clips, first)
    }
}

/// A pan that only starts when the finger moves sideways, so the grid still scrolls up and down; the scroll view
/// waits for it to give up first. Reports where it started and where the finger is (in the view's own space).
struct SidewaysPan: UIGestureRecognizerRepresentable {
    /// Up and down too: the panel under it then stays where it is.
    var anyWay = false
    let changed: (CGPoint, CGPoint) -> Void
    let ended: () -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var start = CGPoint.zero
        var anyWay = false

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard !anyWay, let p = g as? UIPanGestureRecognizer else { return true }
            let v = p.velocity(in: p.view)
            return abs(v.x) > abs(v.y) * 1.2
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer && other.view is UIScrollView
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let g = UIPanGestureRecognizer()
        g.maximumNumberOfTouches = 1
        g.delegate = context.coordinator
        context.coordinator.anyWay = anyWay
        return g
    }

    func handleUIGestureRecognizerAction(_ g: UIPanGestureRecognizer, context: Context) {
        let here = context.converter.localLocation
        switch g.state {
        case .began:
            let t = g.translation(in: g.view)
            context.coordinator.start = CGPoint(x: here.x - t.x, y: here.y - t.y)
            changed(context.coordinator.start, here)
        case .changed:
            changed(context.coordinator.start, here)
        default:
            ended()
        }
    }
}


/// Holding an item in the gallery: the photo bigger, or the video playing with its sound, on a loop.
private struct AssetPreview: View {
    let asset: PHAsset
    @State private var image: UIImage?
    @State private var player: AVQueuePlayer?
    @State private var looper: AVPlayerLooper?

    private var size: CGSize {
        let w = CGFloat(max(asset.pixelWidth, 1)), h = CGFloat(max(asset.pixelHeight, 1))
        let maxW: CGFloat = 340, maxH: CGFloat = 520
        let k = min(maxW / w, maxH / h)
        return CGSize(width: w * k, height: h * k)
    }

    var body: some View {
        ZStack {
            Color.black
            if let image { Image(uiImage: image).resizable().scaledToFit() }
            if let player { LoopingPlayer(player: player) }
        }
        .frame(width: size.width, height: size.height)
        .onAppear(perform: load)
        .onDisappear { player?.pause() }
    }

    private func load() {
        let io = PHImageRequestOptions()
        io.deliveryMode = .opportunistic
        io.isNetworkAccessAllowed = true
        PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: size.width * 3, height: size.height * 3),
                                              contentMode: .aspectFit, options: io) { img, _ in
            if let img { image = img }
        }
        guard asset.mediaType == .video else { return }
        let vo = PHVideoRequestOptions()
        vo.isNetworkAccessAllowed = true
        vo.deliveryMode = .fastFormat
        PHImageManager.default().requestPlayerItem(forVideo: asset, options: vo) { item, _ in
            guard let item else { return }
            DispatchQueue.main.async {
                // with its sound, the same way the editor plays (the app's playback audio session)
                AudioMix.apply()
                let q = AVQueuePlayer()
                looper = AVPlayerLooper(player: q, templateItem: item)
                player = q
                q.play()
            }
        }
    }
}

private struct LoopingPlayer: UIViewRepresentable {
    let player: AVPlayer
    func makeUIView(context: Context) -> PlayerLayerView {
        let v = PlayerLayerView()
        v.playerLayer.player = player
        v.playerLayer.videoGravity = .resizeAspect
        return v
    }
    func updateUIView(_ v: PlayerLayerView, context: Context) { v.playerLayer.player = player }

    final class PlayerLayerView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}

/// Which Media file holds which Photos video, so picking the same video again (another project, another layer)
/// reuses it: no second copy here, nothing uploaded twice. Only videos: a picked photo becomes a made still video
/// and its image is removed. A video edited in Photos since (new trim, filter) is copied again.
enum PhotosMedia {
    private static let key = "photosMedia"

    /// What the copy depends on: unedited, a video never changes; edited, the edit's date says which edit.
    private static func stamp(_ a: PHAsset) -> String {
        let res = PHAssetResource.assetResources(for: a)
        let edited = res.contains { $0.type == .fullSizeVideo || $0.type == .adjustmentData }
        let edit = edited ? String(Int((a.modificationDate ?? .distantPast).timeIntervalSince1970)) : "-"
        return "\(Int((a.duration * 1000).rounded())).\(a.pixelWidth)x\(a.pixelHeight).\(edit)"
    }

    private static var table: [String: String] {
        UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
    }

    /// The Media file already holding this video, if it's still there and still the same.
    static func existing(_ a: PHAsset) -> URL? {
        guard let entry = table[a.localIdentifier] else { return nil }
        let parts = entry.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2, parts[1] == stamp(a) else { return nil }
        let url = Paths.mediaURL(parts[0])
        guard FileManager.default.fileExists(atPath: url.path) else {
            var t = table
            t.removeValue(forKey: a.localIdentifier)
            UserDefaults.standard.set(t, forKey: key)
            return nil
        }
        // counts as new for a moment, so a clean up can't take it before the project using it is saved
        try? (url as NSURL).setResourceValue(Date(), forKey: .contentModificationDateKey)
        return url
    }

    static func remember(_ a: PHAsset, _ url: URL) {
        guard url.deletingLastPathComponent().standardizedFileURL == Paths.media.standardizedFileURL else { return }
        var t = table.filter { FileManager.default.fileExists(atPath: Paths.mediaURL($0.value.components(separatedBy: "|")[0]).path) }
        t[a.localIdentifier] = url.lastPathComponent + "|" + stamp(a)
        UserDefaults.standard.set(t, forKey: key)
    }

    /// The file is one remembered for a Photos video (so it may be in other projects).
    static func isShared(_ url: URL) -> Bool {
        table.values.contains { $0.hasPrefix(url.lastPathComponent + "|") } || ImportedFiles.isKnown(url)
    }
}

/// Gallery order (the menu next to the album).
enum GallerySort: String, CaseIterable, Identifiable {
    case added, created, duration

    var id: String { rawValue }

    var title: String {
        switch self {
        case .added: return "Date added"
        case .created: return "Date created"
        case .duration: return "Duration"
        }
    }

    var icon: String {
        switch self {
        case .added: return "plus.square.on.square"
        case .created: return "calendar"
        case .duration: return "timer"
        }
    }
}
