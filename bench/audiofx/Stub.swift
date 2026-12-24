import AVFoundation

// The two things `Autotune.swift` needs from the app that the effects don't: only here, so the command line tool builds.
enum AudioPick {
    nonisolated static func track(_ asset: AVAsset) async -> AVAssetTrack? { try? await asset.loadTracks(withMediaType: .audio).first }
}

func loc(_ s: String) -> String { s }
