import Foundation
import Photos
import UniformTypeIdentifiers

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
