import SwiftUI

/// Block 33: the colors a track or a clip can wear on the Mac timeline, the 16 clip colors of DaVinci Resolve.
/// Saved by name ("orange"), so a name this app doesn't know (a newer version) is simply no color.
/// A clip's own color wins over its track's color.
enum TrackColor: String, CaseIterable, Identifiable {
    case orange, apricot, yellow, lime, olive, green, teal, navy, blue, purple, violet, pink, tan, beige, brown, chocolate

    var id: String { rawValue }

    /// The menu's name ("Orange"), translated with `loc`.
    var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

    private var rgb: (Double, Double, Double) {
        switch self {
        case .orange: return (0.93, 0.53, 0.18)
        case .apricot: return (0.98, 0.68, 0.40)
        case .yellow: return (0.91, 0.79, 0.24)
        case .lime: return (0.62, 0.80, 0.25)
        case .olive: return (0.51, 0.58, 0.25)
        case .green: return (0.27, 0.66, 0.38)
        case .teal: return (0.18, 0.63, 0.66)
        case .navy: return (0.22, 0.31, 0.62)
        case .blue: return (0.30, 0.52, 0.93)
        case .purple: return (0.55, 0.34, 0.80)
        case .violet: return (0.73, 0.45, 0.86)
        case .pink: return (0.92, 0.44, 0.66)
        case .tan: return (0.78, 0.64, 0.47)
        case .beige: return (0.86, 0.79, 0.65)
        case .brown: return (0.60, 0.40, 0.24)
        case .chocolate: return (0.43, 0.27, 0.18)
        }
    }

    var color: Color { Color(red: rgb.0, green: rgb.1, blue: rgb.2) }

    /// Dark enough that writing on it reads better in white than in black.
    var dark: Bool {
        let (r, g, b) = rgb
        return 0.2126 * r + 0.7152 * g + 0.0722 * b < 0.45
    }

    /// The color saved under `name` (nil: none, or a name this app doesn't know).
    static func named(_ name: String?) -> TrackColor? { name.flatMap(TrackColor.init(rawValue:)) }
}

extension Project {
    /// The color of row `key` (nil: none).
    func trackColor(_ key: String) -> TrackColor? { TrackColor.named(trackState(key).color) }

    /// What a row's header says: its own name, or `fallback` ("V2", "A1", "C1"...) when it has none.
    func trackName(_ key: String, fallback: String? = nil) -> String {
        if let n = trackState(key).name?.trimmingCharacters(in: .whitespacesAndNewlines), !n.isEmpty { return n }
        return fallback ?? TrackKey.label(key)
    }

    /// Every row the timeline has now: the caption tracks, the layer rows, V1 and the sound rows.
    var allTrackKeys: [String] {
        var keys = captionTracks.indices.map { TrackKey.captions($0 + 1) }
        let layers = overlayRows().count
        keys += (0..<layers).map { Self.layerKey(row: $0, of: layers) }
        keys.append(TrackKey.main)
        keys += Self.audioRows(audio).indices.map { TrackKey.audio($0 + 1) }
        return keys
    }

    /// The color a clip in V1 is drawn with: its own, else V1's.
    func color(ofClip c: Clip) -> TrackColor? { TrackColor.named(c.color) ?? trackColor(TrackKey.main) }

    /// The color a layer is drawn with: its own, else its row's (`key`).
    func color(ofLayer o: Overlay, row key: String) -> TrackColor? { TrackColor.named(o.color) ?? trackColor(key) }

    /// The color a sound is drawn with: its own, else its row's (`key`).
    func color(ofSound a: AudioItem, row key: String) -> TrackColor? { TrackColor.named(a.color) ?? trackColor(key) }

    /// The color a caption line is drawn with: its own, else its track's (`track`, 0-based).
    func color(ofCue cue: CaptionCue, track: Int) -> TrackColor? {
        TrackColor.named(cue.color) ?? trackColor(TrackKey.captions(track + 1))
    }

    /// Gives the clips, layers, sounds and caption lines with these ids their own color (nil: back to the track's).
    mutating func setItemColor(_ c: TrackColor?, ids: Set<UUID>) {
        let name = c?.rawValue
        for k in clips.indices where ids.contains(clips[k].id) { clips[k].color = name }
        for k in overlays.indices where ids.contains(overlays[k].id) { overlays[k].color = name }
        for k in audio.indices where ids.contains(audio[k].id) { audio[k].color = name }
        for t in captionTracks.indices {
            for k in captionTracks[t].cues.indices where ids.contains(captionTracks[t].cues[k].id) {
                captionTracks[t].cues[k].color = name
            }
        }
    }
}
