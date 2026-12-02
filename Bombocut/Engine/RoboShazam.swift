import AVFoundation
import Foundation

/// Where in the song a piece of sound is (ShazamKit). Not switched on yet: see `docs/roadmap.md`.
enum RoboShazam {
    static var available: Bool { false }

    /// The song's time at the start of the samples, and what was recognized. Nil: not recognized or not available.
    static func songTime(of x: [Float], sampleRate: Double) async -> (at: Double, title: String, artist: String)? { nil }

    /// Recognizes the song while listening.
    final class Stream: @unchecked Sendable {
        struct Match {
            var title: String
            var artist: String
            /// Where in the song the listening started (seconds).
            var songTimeAtStart: Double
            /// The same song as the robo one (title and artist alike).
            var sameSong: Bool
        }
        var onMatch: ((Match) -> Void)?
        init?(title: String, artist: String) { return nil }
        func append(_ buffer: AVAudioPCMBuffer, at time: AVAudioTime) {}
    }
}
