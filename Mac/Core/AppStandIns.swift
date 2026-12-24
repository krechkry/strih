import Foundation

// What the shared code asks the iPhone app for and the Mac answers in its own way.

enum Device {
    static let pad = true
    static let mac = true
}

enum FavoriteColors { static let key = AppKeys.favoriteColors }
enum FontPicking { static let likedKey = AppKeys.likedFonts }
enum HelperPractice { static let prefix = AppKeys.practicePrefix }

/// iOS asks whether other apps' music may keep playing. On a Mac it always does.
enum AudioMix {
    static let key = AppKeys.mixWithOtherAudio
    static func apply() {}
}

/// iOS gives an app a little time in the background when it asks for it. A Mac app keeps running, it only has to say
/// that the work matters, so the system doesn't slow it down (App Nap) or put the Mac to sleep in the middle.
final class UIApplication: @unchecked Sendable {
    enum State { case active, inactive, background }
    static let shared = UIApplication()
    private let lock = NSLock()
    private var running: [UIBackgroundTaskIdentifier: NSObjectProtocol] = [:]
    private var next = 1

    /// Asked before syncing: a Mac app syncs whether its window is in front or not.
    var applicationState: State { .active }

    /// The Mac doesn't go to sleep on its own while something is being made (`KeepAwake`); its screen may.
    var isIdleTimerDisabled = false {
        didSet {
            guard isIdleTimerDisabled != oldValue else { return }
            awake.map(ProcessInfo.processInfo.endActivity)
            awake = isIdleTimerDisabled ? ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "making a video") : nil
        }
    }
    private var awake: NSObjectProtocol?

    func beginBackgroundTask(withName name: String, expirationHandler: (() -> Void)? = nil) -> UIBackgroundTaskIdentifier {
        let work = ProcessInfo.processInfo.beginActivity(options: [.userInitiated], reason: name)
        lock.lock()
        defer { lock.unlock() }
        let id = UIBackgroundTaskIdentifier(rawValue: next)
        next += 1
        running[id] = work
        return id
    }

    func endBackgroundTask(_ id: UIBackgroundTaskIdentifier) {
        lock.lock()
        let work = running.removeValue(forKey: id)
        lock.unlock()
        if let work { ProcessInfo.processInfo.endActivity(work) }
    }
}

struct UIBackgroundTaskIdentifier: Hashable {
    let rawValue: Int
    static let invalid = UIBackgroundTaskIdentifier(rawValue: 0)
}

/// Names the copy when a project was changed on two devices at once.
struct UIDevice {
    enum Idiom { case mac, pad, phone }
    static let current = UIDevice()
    let model = "Mac"
    let userInterfaceIdiom = Idiom.mac
}
