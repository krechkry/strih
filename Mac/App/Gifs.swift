import CoreImage
import ImageIO
import SwiftUI
@testable import Bombocut

/// The iPhone's GIFs: the green guy and his friends, and circles, arrows and underlines that draw themselves on.
/// (Your own GIF is footage as any other: drop it on the window.)
enum Gifs {
    static var groups: [(String, [GifItem])] { [(L("To point at something", "Na ukázání"), GifItem.pointing), ("Bombo", GifItem.bombo)] }
    /// What one of the buttons over them shows. Favorites have no place of their own among all of them, only a heart.
    static func groups(_ shelf: String, liked: Set<String>) -> [(String, [GifItem])] {
        switch shelf {
        case LibraryShelf.favorites: [(loc("Favorites"), GifItem.app.filter { liked.contains($0.id) })]
        case GifLibrary.basics: [groups[0]]
        case GifLibrary.bombo: [groups[1]]
        default: groups
        }
    }

    /// A tile: on dark, as most of them are bright.
    static func picture(_ g: GifItem, at t: Double) -> CIImage? {
        let r = CGRect(origin: .zero, size: LookShot.size), side = r.height * 0.86
        let i: CGImage? = switch g {
        case .sticker(let s): StickerRenderer.cgImage(s, color: .lime, t: t, side: Int(side))
        case .dance(let d): Dances.shared.frame(d, at: t)
        case .mine: nil
        }
        guard let i else { return nil }
        let k = side / Double(max(i.width, i.height)), back = CIImage(color: CIColor(red: 0.11, green: 0.11, blue: 0.12)).cropped(to: r)
        return CIImage(cgImage: i).transformed(by: CGAffineTransform(scaleX: k, y: k))
            .transformed(by: CGAffineTransform(translationX: (r.width - Double(i.width) * k) / 2, y: (r.height - Double(i.height) * k) / 2)).composited(over: back)
    }

    /// Frames of the dances, read once.
    final class Dances: @unchecked Sendable {
        static let shared = Dances()
        private let lock = NSLock()
        private var all: [BomboDance: [CGImage]] = [:]
        func frame(_ d: BomboDance, at t: Double) -> CGImage? {
            let f = lock.withLock { () -> [CGImage] in
                if let f = all[d] { return f }
                let src = d.film.flatMap { CGImageSourceCreateWithURL($0 as CFURL, nil) }
                let small: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 170]
                let f = src.map { s in (0..<CGImageSourceGetCount(s)).compactMap { CGImageSourceCreateThumbnailAtIndex(s, $0, small as CFDictionary) } } ?? []
                all[d] = f
                return f
            }
            return f.isEmpty ? nil : f[Int(max(0, t) / d.loop * Double(f.count)) % f.count]
        }
    }
}

extension GifItem {
    var name: String { switch self { case .mine: "GIF"; case .dance(let d): d.title; case .sticker(let s): loc(s.name) } }
    /// How long it moves in its tile, and the moment that shows it whole.
    var moves: Double { switch self { case .dance(let d): d.loop; case .sticker(.basic): 2.5; default: 4 } }
    var still: Double { if case .sticker(let s) = self { s.stillMoment } else { 0 } }
}

extension Session {
    /// Over the video at the playhead, for three seconds. A dance lasts whole rounds. `at` and `lane`: where the hand let go
    /// of it, there or on the nearest free track above.
    func addGif(_ g: GifItem, at: Double? = nil, lane: Int? = nil) {
        guard !p.placedClips.isEmpty || !p.overlays.isEmpty else { return Desk.shared.say(L("Put a shot into the video first.", "Nejdřív dej do videa nějaký záběr."), bad: true) }
        // (in the marked part it is there for all of it)
        let r = at == nil ? part : nil, t = r?.lowerBound ?? stage.grid(at.map { max(0, $0) } ?? min(stage.time, max(0, p.duration - 0.5))), id = UUID(), name = L("Add a GIF", "Přidat GIF")
        let room = max(0.5, p.duration - t)
        func put(_ o: Overlay, still: Bool) {
            var o = o
            (o.id, o.start) = (id, t)
            let made = o
            let ok = if let lane { arrange(name) { $0.bring(made, lane: lane) } } else {
                change(name, still: still) { q in var n = made; q.placeNewOverlay(&n); q.overlays.append(n); q.sortIn([id]) }
            }
            guard ok else { return }
            stage.pause()
            picked = [id]
            if let r { come(into: r); sayOver(r, "GIF") }
        }
        if case .sticker(let s) = g, let o = g.drawn(r?.long ?? min(Defaults.layerLength, room)) {
            put(o, still: true)
            // (an arrow draws itself on: the playhead goes to where it is whole)
            if picked == [id] { stage.seek(stage.grid(t + min(s.stillMoment, o.duration / 2))) }
        } else if case .dance(let d) = g {
            work(d.title) { _ in
                let o = try await d.danced(r?.long, room: room, tempo: self.p.tempo)
                try Task.checkCancellation()
                put(o, still: false)
            }
        }
    }
    /// Only drawn things are selected: they have a color, but no picture to crop.
    var picksDrawn: Bool { let some = p.overlays.filter { picked.contains($0.id) }; return !some.isEmpty && some.count == picked.count && some.allSatisfy(\.kind.isSticker) }
}

/// The color of a drawn GIF.
struct DrawnColor: View {
    let s: Session, o: Overlay
    var body: some View {
        if case .sticker(let name, let color) = o.kind {
            let id = o.id
            Fold(title: L("Color", "Barva")) {
                ColorRow(title: L("Color", "Barva"), color: color, live: { c in s.show([id]); s.preview(still: true) { q in if let k = q.overlays.firstIndex(where: { $0.id == id }) { q.overlays[k].kind = .sticker(name, color: c) } } },
                         done: { s.keepPreview(L("Color", "Barva"), still: true) })
            }
        }
    }
}

/// Which GIFs the folder shows, as on the iPhone. It stays for the next time.
@MainActor @Observable
final class GifShelf {
    static let shared = GifShelf()
    static var now: String { shared.pick }
    var pick = UserDefaults.standard.string(forKey: "macGifs") ?? LibraryShelf.all { didSet { UserDefaults.standard.set(pick, forKey: "macGifs") } }
    /// The same hearts as on the iPhone.
    private(set) var liked = Likes(key: Likes.gifs).all
    func flip(_ id: String) { Likes.flip(id, Likes.gifs); liked = Likes(key: Likes.gifs).all }
}
struct GifKinds: View {
    var body: some View {
        ShelfChips(all: [ShelfChip(id: LibraryShelf.favorites, name: loc("Favorites"), icon: "heart.fill"), ShelfChip(id: LibraryShelf.all, name: loc("All")), ShelfChip(id: GifLibrary.basics, name: L("To point", "Na ukázání")), ShelfChip(id: GifLibrary.bombo, name: "Bombo")],
                   pick: Binding { GifShelf.now } set: { GifShelf.shared.pick = $0 }).padding(.horizontal, -8)
    }
}
