import Foundation
import Network

/// Whether the phone is on mobile data right now (big downloads ask first).
final class NetworkWatch: @unchecked Sendable {
    static let shared = NetworkWatch()
    private let monitor = NWPathMonitor()
    private let lock = NSLock()
    private var expensive = false
    private var satisfied = true

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            self?.lock.lock()
            self?.expensive = path.isExpensive
            self?.satisfied = path.status == .satisfied
            self?.lock.unlock()
        }
        monitor.start(queue: DispatchQueue(label: "bombocut.network"))
    }

    var online: Bool {
        lock.lock()
        defer { lock.unlock() }
        return satisfied
    }

    var onMobileData: Bool {
        lock.lock()
        defer { lock.unlock() }
        return expensive
    }
}
