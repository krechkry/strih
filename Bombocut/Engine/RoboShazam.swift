import AVFoundation
import Foundation
import ShazamKit

// MARK: ShazamKit: which song is playing and where in it
//
// Used two ways, both only to place the timing (never to get any sound): where in the song Deezer's 30 s preview
// is (so its beat grid covers the whole song), and where in the song Listen started (so the song may play from
// anywhere: Listen asks with what it heard so far, 3.5 s in and every 3 s after, until it hits). ShazamKit sends
// a sound fingerprint (not the sound) to Apple's Shazam catalog, so it needs the
// internet. It needs the ShazamKit service on the App ID `cz.krechler.bombocut` (on since 2026-12-02, checked in
// App Store Connect). Everything works without it: `serviceOn = false` turns it off in code, and a failed call
// just leaves the timing as it was.

enum RoboShazam {
    /// The ShazamKit App Service is on for the App ID. Off: no recognizing at all (previews and Listen still work).
    static let serviceOn = true
    static var available: Bool { serviceOn && MusicFeature.robo }

    /// ShazamKit takes 16, 32, 44.1 or 48 kHz mono.
    static let rate = 16_000.0

    /// Mono float samples to a 16 kHz buffer for the signature.
    static func buffer(_ x: ArraySlice<Float>, sampleRate: Double) -> AVAudioPCMBuffer? {
        guard let from = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false),
              let to = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false),
              let src = AVAudioPCMBuffer(pcmFormat: from, frameCapacity: AVAudioFrameCount(x.count)),
              let conv = AVAudioConverter(from: from, to: to) else { return nil }
        src.frameLength = AVAudioFrameCount(x.count)
        x.withUnsafeBufferPointer { src.floatChannelData![0].update(from: $0.baseAddress!, count: x.count) }
        return convert(src, with: conv, to: to)
    }

    static func convert(_ src: AVAudioPCMBuffer, with conv: AVAudioConverter, to: AVAudioFormat) -> AVAudioPCMBuffer? {
        let cap = AVAudioFrameCount(Double(src.frameLength) * to.sampleRate / src.format.sampleRate + 64)
        guard let out = AVAudioPCMBuffer(pcmFormat: to, frameCapacity: cap) else { return nil }
        var given = false
        var err: NSError?
        conv.convert(to: out, error: &err) { _, status in
            if given { status.pointee = .noDataNow; return nil }
            given = true
            status.pointee = .haveData
            return src
        }
        return err == nil && out.frameLength > 0 ? out : nil
    }

    /// The song's time at the first sample (seconds; negative when the samples start before the song), and what
    /// was recognized. 12 s from the middle are matched. Nil: not recognized, no internet or ShazamKit off.
    static func songTime(of x: [Float], sampleRate: Double) async -> (at: Double, title: String, artist: String)? {
        guard available, x.count > Int(sampleRate * 3) else { return nil }
        let n = min(x.count, Int(12 * sampleRate))
        let start = (x.count - n) / 2
        guard let buf = buffer(x[start..<(start + n)], sampleRate: sampleRate) else { return nil }
        let gen = SHSignatureGenerator()
        guard (try? gen.append(buf, at: nil)) != nil else { return nil }
        let sig = gen.signature()
        // Apple's service now and then answers 401 for one request: one more try
        for _ in 0..<2 {
            switch await SHSession().result(from: sig) {
            case .match(let m):
                guard let item = m.mediaItems.first else { return nil }
                return (item.matchOffset - Double(start) / sampleRate, item.title ?? "", item.artist ?? "")
            case .noMatch:
                return nil
            case .error:
                continue
            }
        }
        return nil
    }

    /// Title and artist alike (case, accents, "feat." and punctuation don't matter; one may contain the other).
    static func same(_ a: (String, String), _ b: (String, String)) -> Bool {
        func norm(_ s: String) -> String {
            let base = s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            let cut = base.components(separatedBy: CharacterSet(charactersIn: "([")).first ?? base
            let noFeat = cut.components(separatedBy: " feat").first ?? cut
            return String(noFeat.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
        }
        let t1 = norm(a.0), t2 = norm(b.0), a1 = norm(a.1), a2 = norm(b.1)
        guard !t1.isEmpty, !t2.isEmpty else { return false }
        let titles = t1 == t2 || t1.contains(t2) || t2.contains(t1)
        let artists = a1.isEmpty || a2.isEmpty || a1.contains(a2) || a2.contains(a1)
        return titles && artists
    }
}
