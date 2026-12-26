import UIKit

/// The Replace panel on a GIF layer (iOS 1.6 10): a tap on a tile puts that GIF on the layer at once, one after another,
/// all of it one undo step (`EditorModel.swapGif`). What the layer keeps is in `Overlay.showing`.
extension EditorModel {
    /// The GIF layer Replace works on.
    var gifLayer: Overlay? {
        guard let i = selectedOverlayIndex, project.overlays[i].isGif else { return nil }
        return project.overlays[i]
    }

    /// The panel opened: the playhead goes on the layer, to a moment when even a GIF that draws itself on is whole.
    func gifPanelOpened() {
        guard let o = gifLayer else { return }
        pause()
        gifTriesEnded()
        let whole = o.start + min(BasicGif.still, o.duration * 0.6)
        if currentTime < whole - 0.001 || currentTime >= o.end - 0.001 { scrub(to: onFrame(whole)) }
    }

    /// A tile was tapped.
    func replaceGif(with item: GifItem) {
        guard let layer = gifLayer else { return }
        gifTask?.cancel()
        gifTask = nil
        gifLoading = nil
        guard layer.gifID != item.id else { return }
        // back on the one it had
        if gifBefore(layer.id)?.gifID == item.id { swapGif(layer.id, to: nil, id: item.id); return }
        if case .sticker(let s) = item { swapGif(layer.id, to: .drawing(s), id: item.id); return }
        gifLoading = item.id
        gifTask = Task {
            let made = await gifPicture(item, for: gifBefore(layer.id) ?? layer)
            guard !Task.isCancelled else { return }
            gifLoading = nil
            gifTask = nil
            guard let made else { showNote(loc("This picture can't be opened.")); return }
            swapGif(layer.id, to: made, id: item.id)
        }
    }

    /// The movie (or still picture) of a tile, long enough for the layer. One made while the project is open is used again.
    private func gifPicture(_ item: GifItem, for o: Overlay) async -> GifPicture? {
        var pace = 1.0, exact: Double?
        let url: URL
        switch item {
        case .sticker(let s): return .drawing(s)
        case .dance(let d):
            guard let u = d.url else { return nil }
            (url, exact, pace) = (u, d.loop, BomboDance.speed(for: project.tempo))
        case .mine(let file):
            guard let m = MyGifs.shared.items.first(where: { $0.id == file }) else { return nil }
            guard GifVideo.isAnimated(m.url) else {
                guard let copy = MyGifs.copyToMedia(m), let img = UIImage(contentsOfFile: copy.path), img.size.height > 0 else { return nil }
                return .still(file: copy.lastPathComponent, aspect: img.size.width / img.size.height)
            }
            url = m.url
        }
        let need = o.gifFootage(for: item.id, pace: pace)
        if case .movie(let file, let length, let loop, let aspect, _)? = gifMovies[item.id], length >= need - 0.001,
           FileManager.default.fileExists(atPath: Paths.mediaURL(file).path) {
            return .movie(file: file, length: length, loop: loop, aspect: aspect, pace: pace)
        }
        guard let gif = try? await GifVideo.make(from: url, exactLoop: exact, atLeast: need), !Task.isCancelled,
              let info = try? await Media.probe(gif.url), info.duration > 0.05, gif.size.height > 0 else { return nil }
        let made = GifPicture.movie(file: gif.url.lastPathComponent, length: info.duration, loop: gif.loop,
                                    aspect: gif.size.width / gif.size.height, pace: pace)
        gifMovies[item.id] = made
        return made
    }
}
