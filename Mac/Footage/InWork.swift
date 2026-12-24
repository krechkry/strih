import Foundation

/// A file that is being measured. The window and the line to a model are two programs over the same footage: only one
/// of them works on a file at a time, and both can tell how far it is.
enum InWork {
    /// How far one file is: the picture takes longer than the sound.
    final class Meter: @unchecked Sendable {
        /// The share of the sound and words in the work on a file.
        static let ear = 0.35
        private let lock = NSLock(), fd: Int32, name: String
        private var parts = (picture: 0.0, sound: 0.0), told = Date.distantPast

        fileprivate init(_ fd: Int32, _ name: String) { (self.fd, self.name) = (fd, name); tell() }

        var picture: Double { get { lock.withLock { parts.picture } } set { lock.withLock { parts.picture = newValue }; tell() } }
        var sound: Double { get { lock.withLock { parts.sound } } set { lock.withLock { parts.sound = newValue }; tell() } }

        private func tell() {
            lock.withLock {
                guard Date().timeIntervalSince(told) > 0.3 else { return }
                told = Date()
                let d = Data("\(Int((parts.picture * (1 - Self.ear) + parts.sound * Self.ear) * 100)) \(name)".utf8)
                d.withUnsafeBytes { _ = pwrite(fd, $0.baseAddress, d.count, 0) }
                ftruncate(fd, off_t(d.count))
            }
        }
    }

    private static var folder: URL { Folders.support.appendingPathComponent("Footage/work", isDirectory: true) }

    /// Runs `body` when nobody else, in this program or another, works on the file with this key.
    static func alone<T>(_ key: String, _ name: String, _ body: (Meter) async throws -> T) async throws -> T {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let at = folder.appendingPathComponent(key).path
        var fd: Int32 = -1
        while true {
            fd = open(at, O_CREAT | O_RDWR, 0o600)
            guard fd >= 0 else { throw EditError("the app's folder can't be written to") }
            if flock(fd, LOCK_EX | LOCK_NB) == 0 {
                // (the one before took its file away when it was done: a new one has to be locked)
                var mine = stat(), there = stat()
                if fstat(fd, &mine) == 0, stat(at, &there) == 0, mine.st_ino == there.st_ino { break }
                close(fd)
                continue
            }
            close(fd)
            try await Task.sleep(for: .milliseconds(200))
        }
        defer { unlink(at); close(fd) }
        return try await body(Meter(fd, name))
    }

    /// The files being measured now, by any program: how far each is (0 to 1) by its name.
    static func now() -> [String: Double] {
        var out: [String: Double] = [:]
        for u in Folders.children(of: folder) {
            let fd = open(u.path, O_RDONLY)
            guard fd >= 0 else { continue }
            defer { close(fd) }
            // (a program that was closed in the middle left its file here, and no lock)
            if flock(fd, LOCK_SH | LOCK_NB) == 0 { flock(fd, LOCK_UN); continue }
            let p = ((try? String(contentsOf: u, encoding: .utf8)) ?? "").split(separator: " ", maxSplits: 1)
            if p.count == 2, let v = Double(p[0]) { out[String(p[1])] = v / 100 }
        }
        return out
    }
}

/// The person plays the video, drags something or exports: whatever is measured meanwhile, by any program, goes slowly
/// and leaves the Mac to them.
enum Gentle {
    private static var url: URL { Folders.support.appendingPathComponent("Footage/gentle") }
    nonisolated(unsafe) private static var held: Int32 = -1

    /// Only the window says this.
    @MainActor
    static func set(_ on: Bool) {
        guard on != (held >= 0) else { return }
        if on {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let fd = open(url.path, O_CREAT | O_RDWR, 0o600)
            guard fd >= 0 else { return }
            if flock(fd, LOCK_EX | LOCK_NB) == 0 { held = fd } else { close(fd) }
        } else { close(held); held = -1 }
    }

    static var isOn: Bool {
        let fd = open(url.path, O_RDONLY)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        if flock(fd, LOCK_SH | LOCK_NB) == 0 { flock(fd, LOCK_UN); return false }
        return true
    }
}

/// Rests in long work: three quarters of the time while the person needs the Mac, otherwise none.
struct Breath {
    private var since = DispatchTime.now().uptimeNanoseconds, looked: UInt64 = 0, slow = false

    mutating func take() async {
        let now = DispatchTime.now().uptimeNanoseconds, worked = now - since
        guard worked > 40_000_000 else { return }
        if now - looked > 400_000_000 { slow = Gentle.isOn; looked = now }
        if slow { try? await Task.sleep(nanoseconds: worked * 3) }
        since = DispatchTime.now().uptimeNanoseconds
    }
}
