import SwiftUI
import AVFoundation

@main
struct BombocutApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = ProjectStore()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // editor audio plays even when the ring/silent switch is on (and, if chosen, next to other apps' music)
        AudioMix.apply()
        FirstLaunch.checkNewBuild()
        // presets and settings follow the Apple ID (Settings > iCloud)
        // the iCloud switches first: they're the same on all the user's devices
        CloudSwitches.start()
        CloudPrefs.shared.start()
        CloudFiles.shared.sync()
        Task.detached(priority: .background) { StorageReport.tidyTemp() }
        // the speech model is big: drop it if iOS runs short of memory (it reloads when needed)
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification,
                                               object: nil, queue: .main) { _ in
            Task { await SpeechEngine.shared.unload() }
            HeavyFX.shared.memoryWarning()   // heavy effects in the preview: the lightest step for a while
            Task { @MainActor in ThumbnailCache.shared.trim(); LayerThumbs.shared.trim() }
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                // iPhone SE / mini with a larger text size: everything still fits
                .smallScreenText()
                .environmentObject(store)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
                .fontWeight(.medium)
                // a .bbc project opened from Files, AirDrop, Mail…
                .onOpenURL { ProjectInbox.shared.receive($0) }
                // projects on all devices with the same Apple ID (Settings > iCloud > Sync projects)
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { CloudBackup.shared.becameActive() }
                    if phase == .background { CloudBackup.shared.wentToBackground() }
                }
                .task {
                    if Demo.mode == nil { CloudBackup.shared.start(store) }
                    if Demo.mode == nil { SpeechEngine.warmUp() }
                    // a speech model download that was running (not paused) when the app closed carries on
                    ModelDownload.shared.resumeIfWanted()
                    ModelDownload.voice.resumeIfWanted()
                    if MagicMask.enabled { ModelDownload.magicMask.resumeIfWanted() }
                }
        }
        // keyboard shortcuts in the editor (iPad menu bar, ⌘ held shows them)
        .commands { EditorCommands() }
    }
}

/// Test builds (run from Xcode, or TestFlight) show the first-launch screens again after every update,
/// so each new build can be tried the way a new user meets it. App Store installs show them once.
enum FirstLaunch {
    private static let key = "seenBuild"

    /// Something that changes with every build: the build number and when the app binary was made.
    private static var buildStamp: String {
        let v = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        let made = Bundle.main.executableURL
            .flatMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
            .map { String(Int($0.timeIntervalSince1970)) } ?? ""
        return v + "|" + made
    }

    /// Xcode builds show the first-launch screens again after each build. Store and TestFlight builds never do.
    private static var isTestBuild: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }

    static func checkNewBuild() {
        guard Demo.mode == nil else { return }
        let d = UserDefaults.standard
        let stamp = buildStamp
        guard d.string(forKey: key) != stamp else { return }
        d.set(stamp, forKey: key)
        if isTestBuild {
            d.set(false, forKey: "onboarded")
            d.set(false, forKey: FirstRun.seenKey)
            HelperWelcome.reset()
        }
    }
}

/// Whether music from other apps (Spotify, Apple Music...) keeps playing while you edit. Set in Settings.
enum AudioMix {
    static let key = AppKeys.mixWithOtherAudio
    static var on: Bool { UserDefaults.standard.bool(forKey: key) }

    static func apply() {
        let s = AVAudioSession.sharedInstance()
        if on {
            // the editor's sound plays on top of the other app's, which never gets stopped
            try? s.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        } else {
            try? s.setCategory(.playback, mode: .moviePlayback)
        }
    }
}

