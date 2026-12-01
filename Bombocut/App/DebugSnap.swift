import UIKit
import AVFoundation

/// Xcode (Debug) builds only: `BOMBO_SNAP=/path/shot.png` saves a picture of the app window after
/// `BOMBO_SNAP_AFTER` seconds (default 8) and quits. `BOMBO_SNAP_SIZE` and `BOMBO_SNAP_PX` size it for the store. Lets Claude look at the Mac layout without screen access,
/// together with `-demo <mode>` (see `Demo`). Not in TestFlight or App Store builds.
enum DebugSnap {
    @MainActor
    static func startIfAsked() {
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        guard let path = env["BOMBO_SNAP"] else { return }
        let after = Double(env["BOMBO_SNAP_AFTER"] ?? "") ?? 8
        Task { @MainActor in
            // BOMBO_SNAP_SIZE=1280x800: the window's size on the Mac's screen (store screenshots)
            if let size = env["BOMBO_SNAP_SIZE"]?.split(separator: "x").compactMap({ Double($0) }), size.count == 2 {
                try? await Task.sleep(for: .seconds(1))
                let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
                #if targetEnvironment(macCatalyst)
                // a tall window (2560 x 1400 on a 1440 screen, the critic's 4K set) moves up so macOS doesn't shrink it
                let screenH = scene?.screen.bounds.height ?? 0
                let y = max(0, min(80, screenH - size[1] - 30))
                scene?.requestGeometryUpdate(.Mac(systemFrame: CGRect(x: min(80, max(0, (scene?.screen.bounds.width ?? 0) - size[0])), y: y, width: size[0], height: size[1]))) { _ in }
                #endif
            }
            try? await Task.sleep(for: .seconds(after))
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            guard let w = scenes.first?.keyWindow ?? scenes.first?.windows.first else { exit(2) }
            // BOMBO_SNAP_PX=2560: the picture's width in pixels (default: one pixel per app point)
            let format = UIGraphicsImageRendererFormat()
            format.scale = (Double(env["BOMBO_SNAP_PX"] ?? "") ?? w.bounds.width) / w.bounds.width
            // the video itself isn't in a window picture: draw each player's current frame where it shows
            var frames: [(AVPlayerLayer, CGImage)] = []
            for pl in playerLayers(w.layer) {
                guard let item = pl.player?.currentItem else { continue }
                let gen = AVAssetImageGenerator(asset: item.asset)
                gen.videoComposition = item.videoComposition
                gen.requestedTimeToleranceBefore = .zero
                gen.requestedTimeToleranceAfter = .zero
                gen.maximumSize = CGSize(width: 2400, height: 2400)
                if let (cg, _) = try? await gen.image(at: item.currentTime()) {
                    frames.append((pl, cg))
                }
            }
            // each frame goes into its player as a picture layer, so what lies above the video in the app (the tool
            // bar's open category, block 26) stays above it in the picture too
            var shown: [CALayer] = []
            for (pl, cg) in frames {
                let l = CALayer()
                l.contents = cg
                l.contentsGravity = .resize
                l.frame = pl.videoRect
                pl.addSublayer(l)
                shown.append(l)
            }
            let img = UIGraphicsImageRenderer(bounds: w.bounds, format: format).image { _ in
                w.drawHierarchy(in: w.bounds, afterScreenUpdates: true)
            }
            shown.forEach { $0.removeFromSuperlayer() }
            try? img.pngData()?.write(to: URL(fileURLWithPath: path))
            print("SNAP", w.bounds.size, w.windowScene?.screen.bounds.size ?? .zero)
            exit(0)
        }
        #endif
    }

    private static func playerLayers(_ l: CALayer) -> [AVPlayerLayer] {
        var out: [AVPlayerLayer] = []
        if let p = l as? AVPlayerLayer, !p.isHidden, p.opacity > 0 { out.append(p) }
        for s in l.sublayers ?? [] { out += playerLayers(s) }
        return out
    }
}
