import AVFoundation
import XCTest
@testable import Bombocut

/// Mac 1.4.1 02: how fast a long 1080p export runs (printed for docs/decisions.md). Only with
/// `BOMBOCUT_EXPORT_BENCH` = a long video (e.g. the 90 minute test video, made outside git).
final class ExportBenchTests: XCTestCase {
    func testLongExportSpeed() async throws {
        guard let src = ProcessInfo.processInfo.environment["BOMBOCUT_EXPORT_BENCH"] else {
            throw XCTSkip("No long video (BOMBOCUT_EXPORT_BENCH)")
        }
        Paths.ensure()
        let name = "export-bench-\(UUID().uuidString).mp4"
        let media = Paths.mediaURL(name)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: src), to: media)
        defer { try? FileManager.default.removeItem(at: media) }
        let total = try await AVURLAsset(url: media).load(.duration).seconds
        // 30 clips of 10 s from across the video, like an edited podcast: 5 minutes out
        var p = Project(name: "bench")
        p.canvas = Canvas(ratioW: 16, ratioH: 9)
        p.clips = (0..<30).map { k in
            var c = Clip(mediaFile: name, sourceDuration: total)
            c.inPoint = Double(k) * (total - 20) / 30
            c.outPoint = c.inPoint + 10
            return c
        }
        let settings = ExportSettings(width: 1920, height: 1080, fps: 30, bitrateMbps: 12, hevc: false)
        let t0 = Date()
        let out = try await Exporter().export(project: p, settings: settings) { _ in }
        let took = Date().timeIntervalSince(t0)
        defer { try? FileManager.default.removeItem(at: out) }
        let d = try await AVURLAsset(url: out).load(.duration).seconds
        XCTAssertEqual(d, 300, accuracy: 1)
        print(String(format: "Export bench: %.0f s of 1080p in %.1f s (%.1fx real time)", d, took, d / took))
    }
}
