import AVFoundation
import CoreImage
import XCTest
#if canImport(UIKit)
import UIKit
#endif
@testable import Bombocut

/// Every effect, filter and slider drawn by the whole pipeline into pictures. For comparing two versions of the code:
/// only runs with a folder in EFFECT_SHOTS and a video in EFFECT_MEDIA.
final class EffectShotsTests: XCTestCase {
    func testShots() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let out = env["EFFECT_SHOTS"], let media = env["EFFECT_MEDIA"] else { throw XCTSkip("no folder") }
        try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        Paths.ensure()
        let to = Paths.mediaURL("shots.mov")
        try? FileManager.default.removeItem(at: to)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: media), to: to)
        for k in ["fxLast"] { for (n, _) in UserDefaults.standard.dictionaryRepresentation() where n.hasPrefix(k) { UserDefaults.standard.removeObject(forKey: n) } }
        var jobs: [(String, (inout Clip) -> Void)] = [("plain", { _ in })]
        for k in FXKind.allCases {
            jobs.append(("fx-\(k)-added", { $0.fxs = [ClipFX.remembered(k)] }))
            let strong = try Self.changed(ClipFX.factory(k))
            jobs.append(("fx-\(k)-strong", { $0.fxs = [strong] }))
        }
        for f in FilterLibrary.builtIn + FilterLibrary.log { jobs.append(("filter-\(f.id)", { $0.filter = LookFilter(id: f.id) })) }
        for p in LookParam.allCases where p != .opacity {
            jobs.append(("adjust-\(p.rawValue)", { c in
                var l = Look()
                if p == .bloomSize || p == .bloomThreshold { LookParam.bloom.set(&l, 0.7) }
                if p == .halationSize || p == .halationThreshold { LookParam.halation.set(&l, 0.7) }
                if p == .grainSize { LookParam.grain.set(&l, 0.7) }
                p.set(&l, p.range.lowerBound < 0 ? 0.5 : 0.8)
                c.effects = l.effects
            }))
        }
        let only = env["EFFECT_ONLY"]
        for (name, change) in jobs where only == nil || name.contains(only!) {
            var c = Clip(mediaFile: "shots.mov", sourceDuration: 5)
            c.id = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
            c.aspect = 16.0 / 9
            c.motionBlurOn = false
            change(&c)
            if name == "fx-dropShadow-added" || name.hasPrefix("fx-dropShadow") || name.hasPrefix("fx-contactShadow") { c.transform.scale = 0.6 }
            var p = Project(name: "shots")
            p.canvas = Canvas(ratioW: 16, ratioH: 9)
            p.background = [0.8, 0.8, 0.8]
            p.clips = [c]
            LookStore.shared.update(p.clips)
            CutLive.shared.update(p.clips)
            StackStore.shared.update(p)
            CaptionStore.shared.update(p.captionTracks)
            OverlayStore.shared.update(p)
            for preview in [true, false] {
                let b = try await CompositionBuilder.build(project: p, renderSize: CGSize(width: 1920, height: 1080), fps: 30, preview: preview)
                let g = AVAssetImageGenerator(asset: b.composition)
                g.videoComposition = b.videoComposition
                g.requestedTimeToleranceBefore = .zero
                g.requestedTimeToleranceAfter = .zero
                for t in preview ? [1.0, 2.5] : [1.0] {
                    let i = try await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image
                    try Self.write(i, URL(fileURLWithPath: out).appendingPathComponent("\(name)-\(preview ? "p" : "e")-\(t).raw"))
                }
            }
        }
        print("SHOTS done \(jobs.count)")
    }
    /// The numbers as they are, 960 x 540.
    private static func write(_ i: CGImage, _ u: URL) throws {
        let w = 960, h = 540
        var d = Data(count: w * h * 4)
        d.withUnsafeMutableBytes { b in
            let c = CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: i.colorSpace ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            c.interpolationQuality = .none
            c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        try d.write(to: u)
    }
    /// Every number and switch somewhere else than it comes.
    private static func changed(_ f: ClipFX) throws -> ClipFX {
        var d = try JSONSerialization.jsonObject(with: JSONEncoder().encode(f)) as! [String: Any]
        for (k, v) in d where v is [String: Any] {
            var x = v as! [String: Any]
            for (n, y) in x {
                guard let m = y as? NSNumber, !["seed", "anchor", "resolution", "fps", "boxAt", "useSubject", "blades"].contains(n) else { continue }
                if CFGetTypeID(m) == CFBooleanGetTypeID() { if !["faces", "people", "eyes", "eyeBlur", "track", "scale"].contains(n) { x[n] = !m.boolValue } }
                else if n == "hold" { x[n] = 6 } else if m.doubleValue <= 1, m.doubleValue >= 0 { x[n] = m.doubleValue > 0.5 ? 0.25 : 0.85 } else { x[n] = m.doubleValue * 0.6 }
            }
            d[k] = x
        }
        return try JSONDecoder().decode(ClipFX.self, from: JSONSerialization.data(withJSONObject: d))
    }
}
