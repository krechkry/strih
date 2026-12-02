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
}
