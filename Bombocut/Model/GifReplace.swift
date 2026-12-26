import Foundation

// Replace on a GIF layer (iOS 1.6 10, Krystof 2026-12-26: "u GIFů, abych měl v bottom bar možnost prohodit GIF za
// jiný ... Typicky třeba vyměnit šipku za jinou šipku"). Only what the layer shows changes. Its place in time, moves,
// keyframes, effects, color, mask, shadow, Track, animations, Stack and row stay. Nothing here needs the iPhone's UI.

/// What a tile of the GIFs library puts on a layer.
enum GifPicture: Equatable {
    /// One of our own drawings.
    case drawing(Sticker)
    /// A looping movie (`GifVideo`): `length` seconds in the file, `loop` seconds in one loop, `pace` the speed it
    /// is meant to play at (a dance on the project's tempo).
    case movie(file: String, length: Double, loop: Double, aspect: Double, pace: Double)
    /// A picture that doesn't move, kept in Mine.
    case still(file: String, aspect: Double)
}

extension Overlay {
    /// One of the GIFs: a drawing, a dance, an animated GIF, a still picture from Mine. Not a color layer.
    var isGif: Bool {
        switch kind {
        case .sticker: return !kind.isSolid
        case .video: return loop != nil
        case .image(let file): return gif != nil || file.hasPrefix(MyGifs.layerPrefix)
        case .text, .adjustment: return false
        }
    }

    /// The tile of the GIFs library it shows (`GifItem.id`). Nil when it isn't known: a GIF that came in as a photo, or
    /// one added before iOS 1.6.
    var gifID: String? {
        if case .sticker(let id, _) = kind { return Sticker(id: id).map { GifItem.sticker($0).id } }
        return isGif ? gif : nil
    }

    /// A dance (added before 1.6: told by the length of its loop, whole beats at 132 BPM).
    private var isDance: Bool {
        if let gif { return GifItem.isDance(gif) }
        guard kind.isVideo, let loop else { return false }
        return BomboDance.allCases.contains { abs($0.loop - loop) < 1e-4 }
    }

    /// How fast the new GIF plays: dances are all drawn at one tempo and other GIFs as they were made, so between
    /// GIFs of one sort the layer's own speed stays. Else the new one's `pace`.
    func gifSpeed(for id: String, pace: Double) -> Double {
        kind.isVideo && isDance == GifItem.isDance(id) ? speed : pace
    }

    /// Seconds of the new GIF's movie the layer plays, so its length can stay.
    func gifFootage(for id: String, pace: Double) -> Double {
        if isCurved, let span = curveSpan { return span }
        return duration * max(gifSpeed(for: id, pace: pace), 0.05)
    }

    /// The layer with another GIF in it (the library's tile `id`), playing from the layer's start. A GIF of another shape
    /// keeps the middle and takes as much room as the old one, never stretched.
    func showing(_ new: GifPicture, id: String, canvasAspect A: Double) -> Overlay {
        var o = self
        // a GIF without a color remembers it for the next drawing
        if case .sticker(_, let c) = kind { o.gifColor = c }
        // what was found in the old footage, or says where it came from
        (o.stabilization, o.tracking, o.log, o.asset, o.loop, o.gif) = (nil, nil, nil, nil, nil, nil)
        o.extra.drop("clip")
        o.extra.drop("kind")
        o.speed = 1
        var shape = 1.0, curve = false
        switch new {
        case .drawing(let s):
            o.kind = .sticker(s.id, color: o.gifColor ?? .lime)
            o.gifColor = nil
        case .still(let file, let aspect):
            o.kind = .image(file: file)
            o.gif = id
            shape = aspect
        case .movie(let file, let length, let loop, let aspect, let pace):
            var from = 0.0
            if isCurved, case .video(_, _, let at) = kind, let a = curveIn {
                curve = true
                from = max(0, at - a)
                o.curveIn = 0
            }
            o.kind = .video(file: file, sourceDuration: length, inPoint: from)
            o.gif = id
            o.loop = loop
            o.speed = gifSpeed(for: id, pace: pace)
            o.volume = 0
            shape = aspect
        }
        if !curve { (o.speedCurve, o.curveIn, o.curveSpan) = (nil, nil, nil) }
        o.aspect = shape * (desqueeze ?? 1)

        let was = baseFraction(canvasAspect: A), now = o.baseFraction(canvasAspect: A)
        let k = (Double(was.width * was.height) / max(Double(now.width * now.height), 1e-9)).squareRoot()
        func placed(_ t: ClipTransform) -> ClipTransform {
            var n = t
            n.scale = t.scale * k
            // the middle stays where it is also when the layer turns around another point
            if t.anchored {
                let (a, b) = (t.middle(was, canvasAspect: A), n.middle(now, canvasAspect: A))
                n.x += (a.x - b.x) / A
                n.y += a.y - b.y
            }
            return n
        }
        o.transform = placed(transform)
        o.keys = keys.map { var q = $0; q.transform = placed($0.transform); return q }
        return o
    }
}

private extension ClipTransform {
    /// How far the anchor pushes the picture's middle from (x, y), for a picture `base` of a canvas `canvasAspect` x 1.
    func middle(_ base: CGSize, canvasAspect A: Double) -> (x: Double, y: Double) {
        let p = CGPoint.zero.applying(picture(base.width * A, base.height, yUp: false))
        return (Double(p.x), Double(p.y))
    }
}

extension GifItem {
    static func isDance(_ id: String) -> Bool { id.hasPrefix("dance.") }
}
