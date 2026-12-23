import Foundation

extension Project {
    /// Captions, layers and sounds stick to the footage they belong to, after the clips changed from `before`.
    /// `trimmed`: a trim or roll of a clip's edge, a Stack's layers are cut with its footage (`pinStackLayers`).
    /// `held`: clips whose video was swapped for another one of the same length (Reverse): what is over them stays
    /// at its time, the moments of the two videos have nothing in common.
    mutating func follow(from before: Project, trimmed: Bool = false, held: Set<UUID> = []) {
        settleStacks()
        guard before.timingKey != timingKey else { return }
        captionTracks = captionTracks.map { $0.remapped(from: before, to: self, held: held) }
        if !overlays.isEmpty {
            // (one added in this same edit was placed on the new timeline already: it stays)
            let known = Set(before.overlays.map(\.id))
            var moved: [UUID: Overlay] = [:]
            for o in Captions.remapOverlays(overlays.filter { known.contains($0.id) }, from: before, to: self, held: held) {
                moved[o.id] = o
            }
            overlays = overlays.compactMap { known.contains($0.id) ? moved[$0.id] : $0 }
            // a Stack's own layers keep their place against it when it only moved
            followStacks(from: before)
            // trimmed: they stay on their frames, cut with the footage
            if trimmed { pinStackLayers(from: before) }
        }
        if !audio.isEmpty {
            audio = Captions.remapAudio(audio, from: before, to: self, held: held)
        }
    }
}
