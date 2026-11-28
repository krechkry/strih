import Foundation

/// A hot phone or Low Power Mode: the editor's preview does less work (smaller picture, no frame engine for smooth
/// slow motion / motion blur while playing), so base iPhones heat up less and the battery lasts. Exports are never
/// affected.
enum PowerSaver {
    nonisolated static var on: Bool {
        let p = ProcessInfo.processInfo
        return p.isLowPowerModeEnabled || p.thermalState == .serious || p.thermalState == .critical
    }

    /// The preview picture's short side.
    nonisolated static var previewShortSide: Int { on ? 720 : 1080 }
}
