import Foundation

extension EditorModel {
    /// One of your own GIFs at the playhead, as a looping layer (a still one as a picture layer).
    func addMyGif(_ item: MyGifs.Item) async {
        guard let url = MyGifs.copyToMedia(item) else {
            showNote(loc("This picture can't be opened."))
            return
        }
        await addMediaOverlay(url: url, isVideo: false)
        // the animated file was turned into a movie: its copy isn't needed any more
        if GifVideo.isAnimated(url) { try? FileManager.default.removeItem(at: url) }
    }
}
