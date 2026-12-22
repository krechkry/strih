import UIKit

/// iOS hands finished background downloads to the app through its delegate.
final class AppDelegate: NSObject, UIApplicationDelegate {
    /// iPhone: portrait, except full screen playback of a horizontal video (`Orientation`).
    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        MainActor.assumeIsolated { Orientation.mask }
    }

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        MainActor.assumeIsolated {
            if let d = ModelDownload.forSession(identifier) {
                d.backgroundCompletion = completionHandler
            } else {
                completionHandler()
            }
        }
    }
}
