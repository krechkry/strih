import UIKit

/// Xcode (Debug) builds only: `BOMBO_SNAP=/path/shot.png` saves a picture of the app window after
/// `BOMBO_SNAP_AFTER` seconds (default 8) and quits. Lets Claude look at the Mac layout without screen access,
/// together with `-demo <mode>` (see `Demo`). Not in TestFlight or App Store builds.
enum DebugSnap {
    @MainActor
    static func startIfAsked() {
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        guard let path = env["BOMBO_SNAP"] else { return }
        let after = Double(env["BOMBO_SNAP_AFTER"] ?? "") ?? 8
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(after))
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            guard let w = scenes.first?.keyWindow ?? scenes.first?.windows.first else { exit(2) }
            let img = UIGraphicsImageRenderer(bounds: w.bounds).image { _ in
                w.drawHierarchy(in: w.bounds, afterScreenUpdates: true)
            }
            try? img.pngData()?.write(to: URL(fileURLWithPath: path))
            print("SNAP", w.bounds.size, w.windowScene?.screen.bounds.size ?? .zero)
            exit(0)
        }
        #endif
    }
}
