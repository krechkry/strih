import AVFoundation
import SwiftUI
import XCTest
@testable import Bombocut

/// Export's "Same as your first clip" is lit while the settings are the first clip's (inbox 2026-12-23).
@MainActor
final class ExportSheetTests: XCTestCase {
    /// How much of the first tile is lime. The sheet reads the clip first, on a busy Mac that takes a while.
    private func lit(_ p: Project, pro: Bool, hdr: Bool, then: (() -> Void)? = nil) async throws -> Double {
        let d = UserDefaults.standard
        let was = (d.object(forKey: UIMode.key), d.object(forKey: "export.hdr"))
        defer { d.set(was.0, forKey: UIMode.key); d.set(was.1, forKey: "export.hdr") }
        d.set(pro ? "pro" : "basic", forKey: UIMode.key)
        d.set(hdr, forKey: "export.hdr")
        let size = CGSize(width: 390, height: 844)
        let w = UIWindow(frame: CGRect(origin: .zero, size: size))
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first { w.windowScene = scene }
        w.rootViewController = UIHostingController(rootView: ExportSheet(project: p))
        w.makeKeyAndVisible()
        defer { w.isHidden = true }
        var share = try await settled(w, size)
        if let then {
            then()
            // time to go out, if it would
            try await Task.sleep(for: .seconds(1))
            share = try await settled(w, size)
        }
        return share
    }

    /// Waits for the tile to light up, 15 s at most.
    private func settled(_ w: UIWindow, _ size: CGSize) async throws -> Double {
        var share = 0.0
        for _ in 0..<60 {
            share = try lime(w, size)
            if share > 0.8 { break }
            try await Task.sleep(for: .milliseconds(250))
        }
        return share
    }

    private func lime(_ w: UIWindow, _ size: CGSize) throws -> Double {
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        let img = UIGraphicsImageRenderer(size: size, format: f).image { c in w.layoutIfNeeded(); w.layer.render(in: c.cgContext) }
        let cg = try XCTUnwrap(img.cgImage)
        var px = [UInt8](repeating: 0, count: 390 * 844 * 4)
        CGContext(data: &px, width: 390, height: 844, bitsPerComponent: 8, bytesPerRow: 390 * 4, space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.draw(cg, in: CGRect(origin: .zero, size: size))
        var n = 0
        for y in 60..<300 { for x in 0..<390 {
            let i = (y * 390 + x) * 4
            if px[i] > 200, px[i + 1] > 230, px[i + 2] < 140 { n += 1 }
        } }
        return Double(n) / Double(350 * 54)
    }

    func testFirstClipTileIsLit() async throws {
        let img = UIGraphicsImageRenderer(size: CGSize(width: 1080, height: 1920)).image { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 1080, height: 1920))
        }
        let h264 = try await StillVideo.make(from: img.cgImage!).lastPathComponent
        let file = "hevc-\(UUID().uuidString).mov"
        let ex = try XCTUnwrap(AVAssetExportSession(asset: AVURLAsset(url: Paths.mediaURL(h264)), presetName: AVAssetExportPresetHEVCHighestQuality))
        ex.timeRange = CMTimeRange(start: .zero, duration: CMTime(value: 3, timescale: 1))
        try await ex.export(to: Paths.mediaURL(file), as: .mov)
        defer { for f in [h264, file] { try? FileManager.default.removeItem(at: Paths.mediaURL(f)) } }
        var p = Project(name: "e")
        var c = Clip(mediaFile: file, sourceDuration: 60)
        c.outPoint = 2
        p.clips = [c]
        for f in [file, h264] {
            p.clips[0].mediaFile = f
            for pro in [false, true] {
                let on = try await lit(p, pro: pro, hdr: false)
                XCTAssertGreaterThan(on, 0.8, "\(f) pro \(pro)")
                // the HDR switch is a setting of its own: the size and frame rate are still the first clip's
                for hdr in [false, true] {
                    let still = try await lit(p, pro: pro, hdr: hdr) { UserDefaults.standard.set(!hdr, forKey: "export.hdr") }
                    XCTAssertGreaterThan(still, 0.8, "\(f) pro \(pro), HDR switched from \(hdr)")
                }
            }
        }
    }
}
