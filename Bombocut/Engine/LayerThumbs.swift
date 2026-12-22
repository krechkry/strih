import ImageIO
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Small pictures for the layer blocks on the timeline (1.5): a picture layer shows its picture, a video or GIF
/// layer one frame of its footage (from the filmstrip cache, `ThumbnailCache`). Pictures are read once, shrunk
/// to a tiny thumbnail off the main thread, and kept in memory, so scrolling the timeline stays smooth.
@MainActor
final class LayerThumbs: ObservableObject {
    static let shared = LayerThumbs()

    @Published private(set) var pictures: [String: UIImage] = [:]
    private var pending: Set<String> = []
    private var failed: Set<String> = []

    /// The thumbnail of a picture file in Media (nil until it's read; the view redraws when it is).
    func picture(_ file: String) -> UIImage? {
        if let img = pictures[file] { return img }
        guard !pending.contains(file), !failed.contains(file) else { return nil }
        pending.insert(file)
        Task.detached(priority: .utility) {
            let img = LayerThumbs.shrink(Paths.mediaURL(file), side: 96)
            await MainActor.run {
                self.pending.remove(file)
                if let img { self.pictures[file] = img } else { self.failed.insert(file) }
            }
        }
        return nil
    }

    /// A sticker layer's drawing (its first moment, in its color).
    func sticker(_ o: Overlay) -> UIImage? {
        guard case .sticker(let id, let color) = o.kind, let st = Sticker(id: id) else { return nil }
        let key = "sticker|\(id)|\(color.hashValue)"
        if let img = pictures[key] { return img }
        guard let cg = StickerRenderer.cgImage(st, color: color, t: st.stillMoment, side: 64) else { return nil }
        let img = UIImage(cgImage: cg)
        DispatchQueue.main.async { self.pictures[key] = img }   // not while the view is being drawn
        return img
    }

    /// Memory is short: the thumbnails go (read again when drawn).
    func trim() {
        pictures = [:]
        failed = []
    }

    /// The picture at `url` at most `side` pixels on its longer side, upright.
    nonisolated static func shrink(_ url: URL, side: Int) -> UIImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: side,
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }
}
