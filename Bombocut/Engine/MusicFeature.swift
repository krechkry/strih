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

/// The one switch for the Sound library (Bombo Library, AUD-04). Krystof 2026-12-05: not in 1.4, it comes in 1.5
/// after more tuning; the code, the bundled sounds and the tests stay. Off: the "Sound library" tool, the item in
/// the sound + menu and the tool on the Basic / Pro screen are gone. "Add sound" (Files, a video's sound) stays.
/// A sound that came from the library is a normal sound file in the project, so older projects open and play it.
/// v1.5: set this to true when merging v1.4 into v1.5 (the library is on there).
/// The Mac app keeps it (its Sounds tab, block 35, was built and uploaded before that): on there.
enum SoundLibraryFeature {
    #if targetEnvironment(macCatalyst)
    static let on = true
    #else
    static let on = false
    #endif
}
