import ImageIO
import SwiftUI

extension EditorModel {
    /// A dance at the playhead (on the nearest beat when the project has a tempo), as a looping layer.
    func addBomboDance(_ dance: BomboDance) async {
        guard let url = dance.url else { return }
        var start = onFrame(min(currentTime, max(0, duration - 0.5)))
        if let t = project.tempo, t.on {
            let b = t.nearest(start)
            if b >= 0, b < duration - 0.1 { start = onFrame(b) }
        }
        showNote(loc("Turning the GIF into a clip…"))
        let made = try? await GifVideo.make(from: url, exactLoop: dance.loop)
        hideNote()
        guard let gif = made, let info = try? await Media.probe(gif.url), info.duration > 0.05 else { return }
        let speed = BomboDance.speed(for: project.tempo)
        let room = max(0.5, duration - start)
        let most = min(room, info.duration / speed)
        var o = Overlay(kind: .video(file: gif.url.lastPathComponent, sourceDuration: info.duration, inPoint: 0), start: start,
                        duration: GifLoop.startLength(loop: gif.loop / speed, atLeast: min(Defaults.layerLength, room), most: most))
        o.loop = gif.loop
        o.speed = speed
        o.volume = 0
        if gif.size.height > 0 { o.aspect = gif.size.width / gif.size.height }
        let new = o
        mutate { p in var n = new; p.placeNewOverlay(&n); p.overlays.append(n) }
        selectOverlay(o.id)
    }
}

/// One dance looping by the clock (the frame for the time now), so it plays at its real tempo.
struct BomboDanceTile: View {
    let dance: BomboDance
    @State private var frames: [CGImage] = []

    var body: some View {
        SwiftUI.TimelineView(.animation) { tl in
            if frames.isEmpty {
                Color.clear
            } else {
                let t = tl.date.timeIntervalSinceReferenceDate
                let i = Int((t / dance.loop * Double(frames.count)).rounded(.down)) % frames.count
                Image(decorative: frames[i], scale: 1).resizable().scaledToFit()
            }
        }
        .task {
            guard frames.isEmpty, let url = dance.url, let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return }
            frames = (0..<CGImageSourceGetCount(src)).compactMap { CGImageSourceCreateImageAtIndex(src, $0, nil) }
        }
    }
}
