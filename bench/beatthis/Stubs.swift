import AVFoundation

// What Beats.swift needs from the rest of the app, for the measurement tool only.
enum AudioPick {
    static func track(_ asset: AVAsset) async -> AVAssetTrack? { try? await asset.loadTracks(withMediaType: .audio).first }
}

enum Paths {
    static func mediaURL(_ file: String) -> URL { URL(fileURLWithPath: file) }
}

struct AudioItem {
    var beatsOn: Bool?
    var file = ""
    var beatNote: Int?
    var speed = 1.0
    var start = 0.0
    var inPoint = 0.0
    var end = 0.0
}
