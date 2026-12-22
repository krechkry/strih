import Foundation

/// How much of the editor shows. Basic: the few things most people do (cut, text, music, subtitles,
/// speed, export). Pro: everything.
enum UIMode: String, CaseIterable {
    case basic, pro

    static let key = "uiMode"
    /// Existing users had everything, so Pro is the default until someone picks.
    static var current: UIMode { UIMode(rawValue: UserDefaults.standard.string(forKey: key) ?? "pro") ?? .pro }
    static var isPro: Bool { current == .pro }

    /// "Advanced", not "Pro": nothing here is a paid tier, it's only how much of the editor shows.
    var title: String { self == .basic ? "Basic" : "Advanced" }

    var summary: String {
        switch self {
        case .basic:
            return "Cut and arrange clips, add text and music, automatic subtitles, speed, volume and the video shape. Nothing else in the way."
        case .pro:
            return "Everything: keyframes, transitions, overlays and blend modes, masks, tracking, stabilization, motion blur, speed curves, animations and social layouts."
        }
    }
}
