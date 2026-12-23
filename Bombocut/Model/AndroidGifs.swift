import Foundation

/// A project from BOMBOCUT for Android (inbox 2026-12-23): there a GIF, a dancing sticker or a GIF made in the app is a
/// picture layer that moves (the file is the animation itself, `loop` its length). Here a picture layer shows only its
/// first frame, a GIF is a looping movie (`GifVideo`). So those layers get their movie when the project file is opened,
/// and move like on Android: same loop length, same speed, from the layer's start. Everything else about them stays.
enum AndroidGifs {
    static func moving(_ p: Project) async -> Project {
        struct Key: Hashable { var file: String, loop: Double? }
        /// The layers of each animated file and the footage the longest of them needs (halves of a split share one movie).
        var needs: [Key: Double] = [:]
        for o in p.overlays {
            guard let file = animated(o) else { continue }
            let k = Key(file: file, loop: o.loop)
            needs[k] = max(needs[k] ?? 0, o.duration * max(o.speed, 0.05))
        }
        guard !needs.isEmpty else { return p }
        var made: [Key: (gif: GifVideo.Made, length: Double)] = [:]
        for (k, need) in needs {
            // one that can't be made stays a picture
            guard let gif = try? await GifVideo.make(from: Paths.mediaURL(k.file), exactLoop: k.loop, atLeast: need),
                  let info = try? await Media.probe(gif.url), info.duration > 0.05 else { continue }
            made[k] = (gif, info.duration)
        }
        var out = p
        for i in out.overlays.indices {
            let o = out.overlays[i]
            guard let file = animated(o), let m = made[Key(file: file, loop: o.loop)] else { continue }
            out.overlays[i].kind = .video(file: m.gif.url.lastPathComponent, sourceDuration: m.length, inPoint: 0)
            out.overlays[i].loop = m.gif.loop
            out.overlays[i].volume = 0
            if o.aspect == nil, m.gif.size.height > 0 { out.overlays[i].aspect = m.gif.size.width / m.gif.size.height }
        }
        return out
    }

    /// The animated file of a picture layer (nil: not one).
    private static func animated(_ o: Overlay) -> String? {
        guard case .image(let file) = o.kind, GifVideo.isAnimated(Paths.mediaURL(file)) else { return nil }
        return file
    }
}
