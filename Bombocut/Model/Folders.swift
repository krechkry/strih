import Foundation

/// Where the app keeps its files. On the iPhone each app has its own Documents, Application Support and Caches. A Mac
/// app outside a sandbox shares them with everything else, so there it gets a BOMBOCUT folder in each, and never
/// touches the person's own Documents. `BOMBOCUT_HOME` puts all three somewhere else (tests, the command line tool).
enum Folders {
    #if os(macOS)
    private static let home: URL? = {
        if let p = ProcessInfo.processInfo.environment["BOMBOCUT_HOME"] { return URL(fileURLWithPath: p, isDirectory: true) }
        // tests never see the person's real projects
        guard NSClassFromString("XCTestCase") != nil else { return nil }
        return FileManager.default.temporaryDirectory.appendingPathComponent("bombocut-tests-\(getpid())", isDirectory: true)
    }()
    static let support = there(home?.appendingPathComponent("Support", isDirectory: true) ?? own(.applicationSupportDirectory))
    static let caches = there(home?.appendingPathComponent("Caches", isDirectory: true) ?? own(.cachesDirectory))
    static let documents = home?.appendingPathComponent("Documents", isDirectory: true) ?? support.appendingPathComponent("Documents", isDirectory: true)

    private static func own(_ d: FileManager.SearchPathDirectory) -> URL {
        FileManager.default.urls(for: d, in: .userDomainMask)[0].appendingPathComponent("BOMBOCUT", isDirectory: true)
    }

    /// (on the iPhone the system makes these)
    private static func there(_ u: URL) -> URL {
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    #else
    static let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    static let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    static let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    #endif

    static func children(of dir: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
    }
}

extension Bundle {
    /// The fonts, filters, models and texts that come with the app. On the iPhone they are in the app, on the Mac in
    /// the framework with the shared code, so a tool without a window has them too.
    #if os(macOS)
    static let bombocut = Bundle(for: BundleMark.self)
    private final class BundleMark {}
    #else
    static let bombocut = Bundle.main
    #endif
}
