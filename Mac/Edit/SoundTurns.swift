import Foundation

// What the window and a model do with a sound on a track.

extension Fade {
    /// The longest fade that all of these have room for.
    static func room(_ long: [Double]) -> Double { max(0.1, min(most, (long.max() ?? 0) / 2)) }
}

extension Project {
    /// The same stretch of the sound faster or slower. (There may be less left of the file than before.) One that ended
    /// with the video or before it doesn't make the video longer, as on the iPhone.
    mutating func soundSpeed(_ ids: Set<UUID>, _ v: Double) {
        for k in audio.indices where ids.contains(audio[k].id) && abs(audio[k].speed - v) > 0.0001 {
            let span = audio[k].duration * audio[k].speed, room = audio[k].end <= duration + 0.05 ? max(0.2, duration - audio[k].start) : .infinity
            audio[k].speed = v
            audio[k].duration = min(span, max(0.05, audio[k].sourceDuration - audio[k].inPoint)) / v
            audio[k].duration = min(audio[k].duration, room)
        }
    }
}

extension AudioItem {
    /// The same stretch of the other file: `length` is how long that one is.
    private func mirrored(_ length: Double) -> Double { min(max(0, length - (inPoint + duration * speed)), max(0, length - duration * speed)) }
    /// The same place, length and speed, only backwards (`file` is a copy turned round) or forwards again.
    func turned(to file: String, length: Double) -> AudioItem {
        var a = self
        a.inPoint = mirrored(length)
        a.reverse = AudioReverse(file: self.file, sourceDuration: sourceDuration)
        (a.file, a.sourceDuration) = (file, length)
        return a
    }
    var forwards: AudioItem {
        guard let f = reverse else { return self }
        var a = self
        a.inPoint = min(max(0, sourceDuration - (inPoint + duration * speed)), max(0, f.sourceDuration - duration * speed))
        (a.file, a.sourceDuration, a.reverse) = (f.file, f.sourceDuration, nil)
        return a
    }
}

extension SpeechFX {
    /// Something of Speech is on. (Autotune is kept here too, but it belongs to Audio FX.)
    var cleans: Bool { denoise > 0.001 || restore > 0.001 || mix != nil }
}
