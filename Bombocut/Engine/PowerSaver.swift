import Foundation

/// Battery saver (Settings > Playback, on by itself for iPhones with less than 6.5 GB of memory), a hot phone or
/// Low Power Mode: the editor's preview does less work (720p picture, no frame engine for smooth slow motion /
/// motion blur while editing), so phones heat up less and the battery lasts. Exports are never affected.
enum PowerSaver {
    nonisolated static let settingKey = "batterySaver"

    /// iPhone 13 / 14 / 15 and other 4 to 6 GB phones start with it on.
    nonisolated static var defaultOn: Bool { ProcessInfo.processInfo.physicalMemory < 6_979_321_856 }

    nonisolated static var setting: Bool { UserDefaults.standard.object(forKey: settingKey) as? Bool ?? defaultOn }

    nonisolated static var on: Bool {
        let p = ProcessInfo.processInfo
        return setting || p.isLowPowerModeEnabled || p.thermalState == .serious || p.thermalState == .critical
    }

    /// The preview picture's short side.
    nonisolated static var previewShortSide: Int { on ? 720 : 1080 }
}
