import AVFoundation
import Foundation

/// A few seconds of a sound with an effect on them, to hear it before it is put on.
enum SoundPeek {
    static let long = 4.0

    /// Up to four seconds of a file from `from` on (48 kHz stereo). A silent beginning is skipped: an effect on silence
    /// can't be heard.
    static func piece(_ url: URL, from: Double, to: Double) async -> (l: [Float], r: [Float]) {
        let asset = AVURLAsset(url: url), rate = SpeechCleanup.sampleRate
        guard let track = await AudioPick.track(asset), let reader = try? AVAssetReader(asset: asset) else { return ([], []) }
        let out = AVAssetReaderAudioMixOutput(audioTracks: [track], audioSettings: SpeechCleanup.pcm)
        guard reader.canAdd(out) else { return ([], []) }
        reader.add(out)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: max(0, from), preferredTimescale: 48_000), duration: CMTime(seconds: min(20, max(0.2, to - from)), preferredTimescale: 48_000))
        guard reader.startReading() else { return ([], []) }
        var l: [Float] = [], r: [Float] = []
        while let s = out.copyNextSampleBuffer() {
            guard let b = s.dataBuffer else { continue }
            var d = [Float](repeating: 0, count: b.dataLength / 4)
            d.withUnsafeMutableBytes { raw in _ = CMBlockBufferCopyDataBytes(b, atOffset: 0, dataLength: b.dataLength, destination: raw.baseAddress!) }
            for i in stride(from: 0, to: d.count - 1, by: 2) { l.append(d[i]); r.append(d[i + 1]) }
        }
        let first = l.firstIndex { abs($0) > 0.02 } ?? 0, a = max(0, first - Int(0.1 * rate)), b = min(l.count, a + Int(long * rate))
        return (Array(l[a..<b]), Array(r[a..<b]))
    }

    /// The piece as it sounds with these effects, in a file of its own.
    static func made(_ x: (l: [Float], r: [Float]), _ chain: [AudioFXItem]) throws -> URL {
        let s = AudioFX.render(x.l, x.r, rate: SpeechCleanup.sampleRate, chain: chain)
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("peek-" + UUID().uuidString + ".wav")
        try SpeechCleanup.write(s.l, s.r, to: u)
        return u
    }
}

extension Project {
    /// The voice settings and the effects on the sound of a clip, a layer or a sound on a track.
    func soundLook(_ id: UUID) -> (speech: SpeechFX?, chain: [AudioFXItem])? {
        if let c = clips.first(where: { $0.id == id }) { return (c.speech, c.audioFX ?? []) }
        if let a = audio.first(where: { $0.id == id }) { return (a.speech, a.audioFX ?? []) }
        return overlays.first { $0.id == id }.map { ($0.speech, $0.audioFX ?? []) }
    }

    /// Where Autotune takes the key from: the longest music of the project, otherwise the voice itself.
    func keySource(_ ids: Set<UUID>) -> (url: URL, from: Double, long: Double, music: Bool)? {
        if let m = audio.filter({ !$0.isOff && !ids.contains($0.id) && $0.speech?.autotune == nil && $0.duration >= 5 && $0.said != .voice }).max(by: { $0.duration < $1.duration }) { return (Paths.mediaURL(m.file), m.inPoint, m.duration * m.speed, true) }
        if let a = audio.first(where: { ids.contains($0.id) }) { return (Paths.mediaURL(a.file), a.inPoint, a.duration * a.speed, false) }
        return footage.first { ids.contains($0.clip.id) }.map { (Paths.mediaURL($0.clip.mediaFile), $0.clip.inPoint, $0.clip.outPoint - $0.clip.inPoint, false) }
    }
}
