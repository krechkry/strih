import Foundation

/// Names of stored settings that both the app's screens and the shared code (Engine, Model, Import) need.
enum AppKeys {
    static let favoriteColors = "favoriteColors"
    static let likedFonts = "likedFonts"
    static let mixWithOtherAudio = "mixWithOtherAudio"
    /// Bombo's practice files in the media folder start with this.
    static let practicePrefix = "bombo-practice-"
}
