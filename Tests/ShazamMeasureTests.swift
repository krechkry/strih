import XCTest
@testable import Bombocut

/// Measurement, not a test: where in the song Deezer's and iTunes's 30 s previews are (ShazamKit `matchOffset`),
/// for the same 10 songs as the beat measurement. Needs the internet and a signed app, so it only runs when asked:
///   TEST_RUNNER_BOMBOCUT_SHAZAM_MEASURE=1 xcodebuild test ... -only-testing:BombocutTests/ShazamMeasureTests
/// Previews go to temp and are deleted right after (BeatDetector.samples reads them, RoboShazam matches 12 s).
final class ShazamMeasureTests: XCTestCase {
    private let songs = [
        ("Blinding Lights", "The Weeknd"), ("Levels", "Avicii"), ("Get Lucky", "Daft Punk"),
        ("Billie Jean", "Michael Jackson"), ("Another One Bites The Dust", "Queen"), ("bad guy", "Billie Eilish"),
        ("Levitating", "Dua Lipa"), ("Happy", "Pharrell Williams"), ("Shake It Off", "Taylor Swift"),
        ("Shape of You", "Ed Sheeran"),
    ]

    private func json(_ url: String) async throws -> [String: Any] {
        let (d, _) = try await URLSession.shared.data(from: URL(string: url)!)
        return try JSONSerialization.jsonObject(with: d) as? [String: Any] ?? [:]
    }

    private func place(_ preview: String?) async -> String {
        guard let p = preview, let u = URL(string: p), let file = await SongSearch.downloadPreview(u) else { return "no preview" }
        defer { try? FileManager.default.removeItem(at: file) }
        guard let x = await BeatDetector.samples(file) else { return "unreadable" }
        guard let m = await RoboShazam.songTime(of: x, sampleRate: BeatDetector.sampleRate) else { return "no match" }
        return String(format: "%.2f s (%@)", m.at, m.title)
    }

    func testWhereThePreviewsAre() async throws {
        guard ProcessInfo.processInfo.environment["BOMBOCUT_SHAZAM_MEASURE"] == "1" else { throw XCTSkip("measurement only") }
        var lines: [String] = []
        for (title, artist) in songs {
            let q = "\(artist) \(title)".addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)!
            let dz = (try? await json("https://api.deezer.com/search?q=\(q)&limit=1"))?["data"] as? [[String: Any]]
            let it = (try? await json("https://itunes.apple.com/search?term=\(q)&entity=song&limit=1"))?["results"] as? [[String: Any]]
            let length = dz?.first?["duration"] as? Int ?? 0
            let d = await place(dz?.first?["preview"] as? String)
            let i = await place(it?.first?["previewUrl"] as? String)
            lines.append("SHAZAM \(title) | \(length) s | Deezer \(d) | iTunes \(i)")
        }
        print(lines.joined(separator: "\n"))
    }

    private func samples(_ preview: String?) async -> [Float]? {
        guard let p = preview, let u = URL(string: p), let file = await SongSearch.downloadPreview(u) else { return nil }
        defer { try? FileManager.default.removeItem(at: file) }
        return await BeatDetector.samples(file)
    }

    private func wrap(_ d: Double, _ period: Double) -> Double {
        var x = d.truncatingRemainder(dividingBy: period)
        if x > period / 2 { x -= period }
        if x < -period / 2 { x += period }
        return x
    }

    /// Quick listen, measured on the previews: how exact ShazamKit's place is from 4, 6 and 8 s (against the whole
    /// preview), and a 9 s quick listen inside the Deezer preview against the grid of the whole Deezer preview,
    /// once alone and once pinned against the iTunes preview (another place in the song, when it is the same version).
    func testQuickListenOnThePreviews() async throws {
        guard ProcessInfo.processInfo.environment["BOMBOCUT_SHAZAM_MEASURE"] == "1" else { throw XCTSkip("measurement only") }
        let sr = BeatThis.sampleRate
        var lines: [String] = []
        for (title, artist) in songs {
            let q = "\(artist) \(title)".addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)!
            let dz = (try? await json("https://api.deezer.com/search?q=\(q)&limit=1"))?["data"] as? [[String: Any]]
            let it = (try? await json("https://itunes.apple.com/search?term=\(q)&entity=song&limit=1"))?["results"] as? [[String: Any]]
            let length = Double(dz?.first?["duration"] as? Int ?? 0)
            guard let x = await samples(dz?.first?["preview"] as? String), x.count > Int(25 * sr),
                  let full = await RoboShazam.songTime(of: x, sampleRate: sr),
                  let a = try? BeatThis.activations(x), let ref = BeatFit.grid(a, bpm: nil) else {
                lines.append("QUICK \(title) | no Deezer preview place"); continue
            }
            let period = 60 / ref.bpm
            let refBar = full.at + ref.barLine
            // ShazamKit's place from short pieces
            var places: [String] = []
            for len in [4.0, 6.0, 8.0] {
                for from in [2.0, 16.0] {
                    let clip = Array(x[Int(from * sr)..<Int((from + len) * sr)])
                    if let m = await RoboShazam.songTime(of: clip, sampleRate: sr) {
                        places.append(String(format: "%.0f s@%.0f: %+.0f ms", len, from, (m.at - from - full.at) * 1000))
                    } else {
                        places.append(String(format: "%.0f s@%.0f: none", len, from))
                    }
                }
            }
            // a 9 s quick listen from 16 s into the preview, placed by ShazamKit from what it heard
            let clip = Array(x[Int(16 * sr)..<Int(25 * sr)])
            var base = SongMap(id: "deezer:0", title: title, artist: artist, duration: length, bpm: RoboTempo.tidy(ref.bpm), firstBeat: 0,
                               key: 0, minor: false, sections: [.init(kind: .verse, startBar: 0, bars: max(1, Int(length / (4 * period))))],
                               accents: [], source: "estimate")
            base.guesses.tempo = false
            var quick = "quick: not placed"
            if let m = await RoboShazam.songTime(of: clip, sampleRate: sr), let ca = try? BeatThis.activations(clip),
               let res = try? ListenAnalysis.applyQuick(clip, sampleRate: sr, to: base, songTimeAtStart: m.at, activations: ca) {
                let qm = res.0
                let beatOff = wrap(qm.firstBeat - refBar, period) * 1000
                let barOff = Int((wrap(qm.firstBeat - refBar, 4 * period) / period).rounded())
                quick = String(format: "quick: beat %+.0f ms, bar %+d", beatOff, barOff)
            }
            // pinned: the map's grid from the iTunes preview (placed by ShazamKit), the quick listen in the Deezer one
            var pinned = "pinned: no iTunes place"
            if let y = await samples(it?.first?["previewUrl"] as? String), let ip = await RoboShazam.songTime(of: y, sampleRate: sr),
               let ia = try? BeatThis.activations(y) {
                let heard = RoboAnalysis.Heard(bpm: ref.bpm, activations: ia, songTime: ip.at)
                let placed = RoboAnalysis.placed(base, heard: heard)
                if placed.gridFrom == "preview", let m = await RoboShazam.songTime(of: clip, sampleRate: sr),
                   let ca = try? BeatThis.activations(clip),
                   let res = try? ListenAnalysis.applyQuick(clip, sampleRate: sr, to: placed, songTimeAtStart: m.at, activations: ca) {
                    let (qm, r) = res
                    let beatOff = wrap(qm.time(bar: ((refBar - qm.firstBeat) / qm.bar).rounded()) - refBar, period) * 1000
                    pinned = String(format: "pinned %@ (iTunes at %.0f s, %.0f s away): %.2f BPM (preview %.2f), beat %+.0f ms",
                                    r.tempoPinned ? "yes" : "no", ip.at, abs(m.at + 4.5 - (placed.gridAt ?? 0)), qm.bpm, ref.bpm, beatOff)
                }
            }
            lines.append("QUICK \(title) | Deezer at \(String(format: "%.1f", full.at)) s | " + places.joined(separator: ", ")
                         + " | " + quick + " | " + pinned)
        }
        print(lines.joined(separator: "\n"))
    }
}
