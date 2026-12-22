import Foundation

/// Bombo dances (1.5, iOS 1.5 06): the cast dancing at 132 BPM on see-through, as animated stickers. Each one is
/// an animated PNG in the app (made by art/bombo-dance/dance.swift), one loop = 4 beats (the arm wave 8). Added like a GIF (a looping
/// video layer, see GifVideo), with the loop's exact length so it stays on the beat, and at the project's own tempo
/// when it has one (BPM tool).
enum BomboDance: String, CaseIterable, Identifiable {
    case deadpanWave = "bombo-deadpan-wave"
    case squat = "bombo-deadpan-squat"
    case sway = "bombo-deadpan-sway"
    case armWave = "bombo-deadpan-armwave"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .deadpanWave: return loc("Deadpan wave")
        case .squat: return loc("Squat")
        case .sway: return loc("Sway")
        case .armWave: return loc("Arm wave")
        }
    }

    static let bpm = 132.0
    /// Beats in one loop.
    var beats: Int { self == .armWave ? 8 : 4 }
    /// One loop in seconds: 4 beats at 132 BPM = 20/11 s (8 beats: 40/11 s).
    var loop: Double { Double(beats) * 60 / Self.bpm }

    var url: URL? { Bundle.main.url(forResource: rawValue, withExtension: "apng") }

    /// Playback speed that puts the dance on the project's tempo: its BPM over 132, halved or doubled to stay
    /// nearest the drawn speed (a 66 BPM project gets the dance as drawn, one move every other beat of it). 1 with no tempo.
    static func speed(for tempo: ProjectTempo?) -> Double {
        guard let t = tempo, t.on, t.bpm > 0 else { return 1 }
        let r = t.bpm / bpm
        return [r / 2, r, r * 2].min { abs(log($0)) < abs(log($1)) } ?? 1
    }
}
