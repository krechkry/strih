import Foundation

/// The one switch for Music (robo songs: search on Deezer / iTunes / LRCLIB, Listen, ShazamKit, screen recordings,
/// the "rough guess" tip, the export option with a robo song). Krystof 2026-12-03: off for 1.4, the code stays for
/// later. Off: nothing of it shows in the app, nothing of it reaches the network or the microphone, and a robo song
/// in an older project is taken out when the project opens. BPM, the grid and Beats are not robo songs and stay.
enum MusicFeature {
    static let robo = false

    /// A project as the editor opens it: with Music off, robo songs leave (they were never exported anyway).
    static func opening(_ p: Project) -> Project {
        guard !robo else { return p }
        var p = p
        p.audio.removeAll { $0.isRobo }
        return p
    }
}
