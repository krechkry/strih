import CoreImage
import ImageIO
import SwiftUI
@testable import Bombocut

/// The iPhone's GIFs: the green guy and his friends, and circles, arrows and underlines that draw themselves on.
/// (Your own GIF is footage as any other: drop it on the window.)
enum Gifs {
    /// How big a drawn one comes, a part of the frame.
    static let size = 0.5
    /// (circles and arrows first: a person comes for them more often than for the dances)
    static var groups: [(String, [GifItem])] {
        [(L("To point at something", "Na ukázání"), BasicGif.allCases.map { .sticker(.basic($0)) }),
         ("Bombo", BomboDance.allCases.map { .dance($0) } + Sticker.all.filter { $0.shelf == GifLibrary.bombo }.map { .sticker($0) })]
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
                let src = Gifs.url(d).flatMap { CGImageSourceCreateWithURL($0 as CFURL, nil) }
                let small: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 170]
                let f = src.map { s in (0..<CGImageSourceGetCount(s)).compactMap { CGImageSourceCreateThumbnailAtIndex(s, $0, small as CFDictionary) } } ?? []
                all[d] = f
                return f
            }
            return f.isEmpty ? nil : f[Int(max(0, t) / d.loop * Double(f.count)) % f.count]
        }
    }
    /// (it lies in the framework, not in the app)
    static func url(_ d: BomboDance) -> URL? { Bundle.bombocut.url(forResource: d.rawValue, withExtension: "apng") }
}

extension GifItem {
    var name: String { switch self { case .mine: "GIF"; case .dance(let d): d.title; case .sticker(let s): loc(s.name) } }
    /// How long it moves in its tile, and the moment that shows it whole.
    var moves: Double { switch self { case .dance(let d): d.loop; case .sticker(.basic): 2.5; default: 4 } }
    var still: Double { if case .sticker(let s) = self { s.stillMoment } else { 0 } }
}

extension Session {
    /// Over the video at the playhead, for three seconds. A dance lasts whole rounds.
    func addGif(_ g: GifItem) {
        // (in the marked part it is there for all of it)
        let r = part, t = r?.lowerBound ?? stage.grid(min(stage.time, max(0, p.duration - 0.5))), room = max(0.5, p.duration - t), id = UUID(), name = L("Add a GIF", "Přidat GIF")
        func put(_ o: Overlay, still: Bool) {
            var o = o
            o.id = id
            let made = o
            guard change(name, still: still, { q in var n = made; q.placeNewOverlay(&n); q.overlays.append(n); q.sortIn([id]) }) else { return }
            stage.pause()
            picked = [id]
            if let r { come(into: r); sayOver(r, "GIF") }
        }
        switch g {
        case .sticker(let s):
            var o = Overlay(kind: .sticker(s.id, color: .lime), start: t, duration: r?.long ?? min(Defaults.layerLength, room))
            o.aspect = 1
            o.transform.scale = Gifs.size
            put(o, still: true)
            // (an arrow draws itself on: the playhead goes to where it is whole)
            if picked == [id] { stage.seek(stage.grid(t + min(s.stillMoment, o.duration / 2))) }
        case .dance(let d):
            guard let url = Gifs.url(d) else { return }
            work(d.title) { _ in
                let gif = try await GifVideo.make(from: url, exactLoop: d.loop), info = try await Media.probe(gif.url)
                try Task.checkCancellation()
                Files.rename(gif.url.lastPathComponent, d.title, made: true)
                let speed = BomboDance.speed(for: self.p.tempo)
                var o = Overlay(kind: .video(file: gif.url.lastPathComponent, sourceDuration: info.duration, inPoint: 0), start: t,
                                duration: r.map { min($0.long, info.duration / speed) } ?? GifLoop.startLength(loop: gif.loop / speed, atLeast: min(Defaults.layerLength, room), most: min(room, info.duration / speed)))
                (o.loop, o.speed, o.volume) = (gif.loop, speed, 0)
                if gif.size.height > 0 { o.aspect = gif.size.width / gif.size.height }
                put(o, still: false)
            }
        case .mine: break
        }
    }
    /// Only drawn things are selected: they have a color, but no picture to crop.
    var picksDrawn: Bool { let some = p.overlays.filter { picked.contains($0.id) }; return !some.isEmpty && some.count == picked.count && some.allSatisfy(\.kind.isSticker) }
}

extension Session {
    /// The place on the left where GIFs and arrows wait.
    func openGifs() { open(3, .gifs) }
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
