import SwiftUI
import AppKit
func loc(_ s: String) -> String { s }
enum Device { static let mac = true, pad = true }
enum UIMode { static let key = "uiMode" ; static var isPro: Bool { true } }
enum FavoriteColors { static let key = "favoriteColors" }
enum FontPicking { static let key = "fontPicks" }
enum PhotosMedia { static func isShared(_ u: URL) -> Bool { false } }
enum StorageReport { static func children(of u: URL) -> [URL] { (try? FileManager.default.contentsOfDirectory(at: u, includingPropertiesForKeys: nil)) ?? [] } }
enum HostMemory { static func free() -> Int { Int(ProcessInfo.processInfo.physicalMemory / 2) } }
enum CloudPrefs { static func fileSaved() {} }
enum CloudSwitches { static func chosen(_ k: String, _ on: Bool) {} }
final class CloudBackup { static let shared = CloudBackup(); func changed(_ id: UUID) {}; static let containerID = "none"; static func cleanName(_ s: String) -> String { s } }
