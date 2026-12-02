import Foundation

/// Mac (block 28, Krystof 2026-12-02): the sound of every video as a block of its own on a sound row under the
/// video rows (A1 for V1, then one row for each layer row that has videos), linked to its video: it is drawn from
/// the video itself, so it moves, trims and changes speed with it, and nothing new is saved. "Detach sound" takes it
/// out into a real sound (Sound from video), after which the video is silent and its linked block goes away.
/// iPhone and iPad keep the sound as a waveform inside the clip.
struct LinkedSound: Identifiable {
    /// The video's id (a clip in V1 or a video layer).
    let id: UUID
    let file: String
    let start: Double
    let duration: Double
    /// Seconds of the file across the block (layers: a curve drawn as if even); clips use `retime`.
    let from: Double
    let length: Double
    let retime: Retime?
    let fadeIn: Double
    let fadeOut: Double
    let volume: Double
    let off: Bool
    let isClip: Bool
    /// Block 33: the video's color (its own, else its row's), the block takes it.
    var color: TrackColor? = nil
}

/// One row of linked sounds and the video row it belongs to ("v1", "v2"...).
struct LinkedSoundRow {
    let video: String
    let items: [LinkedSound]
}

extension Project {
    /// The linked sound rows, top to bottom: V1's sound first (right under the clips), then the layer rows that
    /// have videos, from the lowest (V2) up. A row is there as soon as its video row has a video (with sound or not),
    /// so the rows don't jump while the sound is being read; detached sounds aren't listed.
    func linkedSoundRows() -> [LinkedSoundRow] {
        var out: [LinkedSoundRow] = []
        let videos = clips.filter { !$0.still }
        if !videos.isEmpty {
            let starts = clipStarts
            var items: [LinkedSound] = []
            for (k, c) in clips.enumerated() where !c.still && c.soundDetached != true {
                let f = c.fades
                items.append(LinkedSound(id: c.id, file: c.mediaFile, start: starts[k], duration: c.duration,
                                         from: c.inPoint, length: c.outPoint - c.inPoint, retime: c.retime,
                                         fadeIn: f.in, fadeOut: f.out, volume: c.volume, off: c.isOff, isClip: true,
                                         color: color(ofClip: c)))
            }
            out.append(LinkedSoundRow(video: TrackKey.main, items: items))
        }
        let rows = overlayRows()
        for r in rows.indices.reversed() {
            let vids = rows[r].filter { $0.kind.isVideo }
            guard !vids.isEmpty else { continue }
            var items: [LinkedSound] = []
            let key = Self.layerKey(row: r, of: rows.count)
            for o in vids where o.soundDetached != true {
                guard case .video(let file, _, let inPoint) = o.kind else { continue }
                let f = o.fades
                items.append(LinkedSound(id: o.id, file: file, start: o.start, duration: o.duration,
                                         from: inPoint, length: o.sourceTime(at: o.end) - inPoint,
                                         retime: nil, fadeIn: f.in, fadeOut: f.out, volume: o.volume,
                                         off: o.isOff, isClip: false, color: color(ofLayer: o, row: key)))
            }
            out.append(LinkedSoundRow(video: key, items: items))
        }
        return out
    }
}
