import Foundation

/// Settings > iCloud > Sync presets and settings (off until turned on): caption and text presets, my colors, liked fonts
/// and filters, Defaults, the quick menu, export and safe-zone choices and Basic / Pro follow the Apple ID through
/// Apple's iCloud key-value store (up to 1 MB, in the user's own iCloud, nothing goes to us). The store keeps
/// changes while offline and sends them later. Without iCloud it simply stays on the device.
/// Imported fonts and LUTs are files and stay on the device: a preset using one falls back to a bundled font.
/// Every local change is pushed right away, so once a device has joined, the cloud's values win at launch.
/// Lists (presets, my colors, liked fonts and filters, categories) are merged item by item, see `SyncedLists`.
final class CloudPrefs {
    static let shared = CloudPrefs()
    static let enabledKey = "icloud.prefs"
    static var enabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }
    /// This device's settings were merged with the cloud's once (cleared when sync is turned off).
    static let joinedKey = "icloud.prefs.joined"

    /// Until 1.5.1 this sync was on without anyone saying so. Where it has been running it stays on: written down
    /// before anything reads the switch. A new install starts with it off and nobody is asked (Krystof 2026-12-23).
    static func keepRunning(_ defaults: UserDefaults = .standard) {
        guard defaults.object(forKey: enabledKey) == nil, defaults.bool(forKey: joinedKey) else { return }
        defaults.set(true, forKey: enabledKey)
    }

    /// UserDefaults keys that follow the Apple ID. Not here: things about this device (downloaded models,
    /// subtitle languages: each needs its model downloaded on the device) and panel tabs. The iCloud switches
    /// themselves follow the Apple ID even with this off (`CloudSwitches`).
    static let keys: [String] = [
        UIMode.key, AppLanguage.key, AudioMix.key,
        "safeZone", "safeZoneAlways", "guides", "guidesOn", "guideFrame",
        "export.autoBitrate", "export.bitrate", "export.customW", "export.customH", "export.endCard",
        "defTransition", "defStill", "defLayer", "defFill", "quickActions",
        "translateTarget", "translateAsNewTrack", "presetsSeeded", "presetsSeeded14", "captionPunctuation", "captionNaturalBreaks",
    ] + TemplateStore.seedKeys
    /// Presets changed on another device (views that list them can reload).
    static let presetsChanged = Notification.Name("CloudPrefs.presetsChanged")

    private let kv = NSUbiquitousKeyValueStore.default
    private let lists = SyncedLists.shared
    private var observers: [NSObjectProtocol] = []
    private var pushPending = false
    private var running: Bool { !observers.isEmpty }

    /// At launch (main thread) and when turned on.
    func start() {
        guard Self.enabled, !running else { return }
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                                        object: kv, queue: .main) { [weak self] n in self?.external(n) })
        observers.append(nc.addObserver(forName: UserDefaults.didChangeNotification,
                                        object: nil, queue: .main) { [weak self] _ in self?.schedulePush() })
        kv.synchronize()
        if UserDefaults.standard.bool(forKey: Self.joinedKey) { pullAll() } else { join() }
    }

    func stop() {
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers = []
        UserDefaults.standard.set(false, forKey: Self.joinedKey)
    }

    func setEnabled(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Self.enabledKey)
        CloudSwitches.chosen(Self.enabledKey, on)
        if on { start() } else { stop() }
    }

    /// A preset file was just saved on this device.
    static func fileSaved() {
        DispatchQueue.main.async { if shared.running { shared.syncLists { $0.hasPrefix("file.") } } }
    }

    // MARK: - Merging

    /// First time on this device: the cloud's settings win (except Basic / Pro, when it was picked here), presets
    /// from both sides are kept (the cloud's version of the same preset wins), then everything goes up.
    private func join() {
        let ud = UserDefaults.standard
        for key in Self.keys {
            if key != UIMode.key || ud.object(forKey: key) == nil, let c = kv.object(forKey: key) {
                if !same(c, ud.object(forKey: key)) {
                    ud.set(c, forKey: key)
                    Self.took(key, c)
                }
            } else if let l = ud.object(forKey: key) {
                kv.set(l, forKey: key)
            }
        }
        ud.set(true, forKey: Self.joinedKey)
        syncLists()
    }

    /// The lists merged with the cloud's, item by item, both ways (all of them, or the ones picked).
    private func syncLists(_ which: (String) -> Bool = { _ in true }) {
        let changed = SyncedLists.kinds.keys.sorted().filter { which($0) && lists.sync($0) }
        if changed.contains(where: { $0.hasPrefix("file.") }) { NotificationCenter.default.post(name: Self.presetsChanged, object: nil) }
    }

    /// The cloud's values into this device (launch, after the first join).
    private func pullAll() {
        Self.keys.forEach(apply)
        syncLists()
    }

    private func external(_ n: Notification) {
        let reason = n.userInfo?[NSUbiquitousKeyValueStoreChangeReasonKey] as? Int
        if reason == NSUbiquitousKeyValueStoreAccountChange {
            // another Apple ID: merge again
            lists.forgetMarks()
            join()
            return
        }
        if reason == NSUbiquitousKeyValueStoreQuotaViolationChange { return }
        let changed = n.userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String] ?? []
        for key in changed where Self.keys.contains(key) { apply(key) }
        syncLists { changed.contains($0) || changed.contains("marks." + $0) }
    }

    private func apply(_ key: String) {
        guard let c = kv.object(forKey: key), !same(c, UserDefaults.standard.object(forKey: key)) else { return }
        UserDefaults.standard.set(c, forKey: key)
        Self.took(key, c)
    }

    /// Settings that do something when they change (not just read when needed).
    private static func took(_ key: String, _ value: Any) {
        if key == AppLanguage.key, let code = value as? String { AppLanguage.set(code) }
        if key == AudioMix.key { AudioMix.apply() }
    }

    // MARK: - Pushing

    private func schedulePush() {
        guard !pushPending else { return }
        pushPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self else { return }
            self.pushPending = false
            guard self.running else { return }
            for key in Self.keys {
                if let l = UserDefaults.standard.object(forKey: key), !self.same(l, self.kv.object(forKey: key)) {
                    self.kv.set(l, forKey: key)
                }
            }
            self.syncLists { !$0.hasPrefix("file.") }
        }
    }

    private func same(_ a: Any?, _ b: Any?) -> Bool {
        guard let a = a as? NSObject, let b = b as? NSObject else { return a == nil && b == nil }
        return a.isEqual(b)
    }
}

/// The three iCloud switches (presets and settings, fonts and LUTs, projects) are the same on every device with
/// the Apple ID: turned on or off on one, the others follow. Always on, also with "Sync presets and settings" off.
/// At launch a device takes the cloud's switches (before anything starts); when the cloud has none yet, this
/// device's go up. Later the last change on any device wins.
enum CloudSwitches {
    static let keys = [CloudPrefs.enabledKey, CloudFiles.enabledKey, "icloud.projects"]
    /// Switches changed from another device (Settings refresh their toggles).
    static let changed = Notification.Name("CloudSwitches.changed")
    private static var observer: NSObjectProtocol?

    private static func cloudKey(_ k: String) -> String { "switch." + k }

    /// At launch, before CloudPrefs / CloudFiles / CloudBackup start.
    static func start() {
        CloudPrefs.keepRunning()
        let kv = NSUbiquitousKeyValueStore.default
        kv.synchronize()
        let ud = UserDefaults.standard
        for k in keys {
            if let c = kv.object(forKey: cloudKey(k)) as? Bool {
                ud.set(c, forKey: k)
            } else if let l = ud.object(forKey: k) as? Bool {
                kv.set(l, forKey: cloudKey(k))
            }
        }
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                                                          object: kv, queue: .main) { n in
            let keysChanged = n.userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String] ?? []
            MainActor.assumeIsolated { took(keysChanged) }
        }
    }

    /// Turned on or off here: every device follows.
    static func chosen(_ key: String, _ on: Bool) {
        let kv = NSUbiquitousKeyValueStore.default
        guard kv.object(forKey: cloudKey(key)) as? Bool != on else { return }
        kv.set(on, forKey: cloudKey(key))
    }

    @MainActor
    private static func took(_ changedKeys: [String]) {
        let kv = NSUbiquitousKeyValueStore.default
        var any = false
        for k in keys where changedKeys.contains(cloudKey(k)) {
            guard let on = kv.object(forKey: cloudKey(k)) as? Bool, on != UserDefaults.standard.bool(forKey: k)
                    || UserDefaults.standard.object(forKey: k) == nil else { continue }
            any = true
            switch k {
            case CloudPrefs.enabledKey: CloudPrefs.shared.setEnabled(on)
            case CloudFiles.enabledKey: CloudFiles.shared.setEnabled(on)
            default: CloudBackup.shared.setEnabled(on)
            }
        }
        if any { NotificationCenter.default.post(name: changed, object: nil) }
    }
}
