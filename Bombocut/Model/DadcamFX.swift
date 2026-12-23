import Foundation

// EFF-05 Dadcam: home video from an early 2000s camcorder (MiniDV / Hi8). Built from Krystof's references
// (2026-12-05): low resolution, hard clipped highlights and shadows, glow and star streaks from the bright
// parts, soft but over-sharpened edges, box shaped blur, and an always dirty lens that lights up with the light.

/// How many lines the camcorder has (the short side of the picture, like 480p). Saved as the number of lines,
/// so projects from before the slider (240 / 360 / 480 only) open with the same look. Krystof 2026-12-15: one
/// slider that snaps to the standard qualities from 144p to 720p, in this order (low to high).
enum DadcamResolution: Int, Codable, CaseIterable {
    case r144 = 144, r240 = 240, r360 = 360, r480 = 480, r576 = 576, r720 = 720

    var title: String { "\(rawValue)p" }

    /// The slider position (0 = 144p ... 5 = 720p).
    var step: Int { Self.allCases.firstIndex(of: self) ?? 2 }

    /// The quality the slider snaps to at this position (rounded to the nearest step, clamped to the ends).
    static func snapped(_ position: Double) -> DadcamResolution {
        let all = allCases
        guard position.isFinite else { return .r360 }
        let i = Int(position.rounded())
        return all[min(max(i, 0), all.count - 1)]
    }
}

/// The color the camcorder gives: warm (yellowish, the references) or neutral.
enum DadcamColor: String, Codable, CaseIterable {
    case warm, neutral

    var title: String {
        switch self {
        case .warm: return "Warm"
        case .neutral: return "Neutral"
        }
    }
}

/// EFF-05: the settings. The factory ones are gentle (Krystof 2026-12-05, after TestFlight): the camcorder feel
/// without blowing the picture out; glow, stars and dirt are there to turn up.
struct DadcamFX: Codable, Hashable {
    var extra = Extra()
    var strength = 1.0                    // 0...1 the whole look (0: the picture as it is)
    var resolution = DadcamResolution.r360
    var glow = 0.35                       // 0...1 soft glow on the edges of bright parts (never brighter)
    var stars = 0.3                       // 0...1 small star streaks, only from fully blown out points
    var dirt = 0.0                        // 0...1 the dirty lens, lit by the light in the picture (off at first)
    var sharpen = 0.4                     // 0...1 the cheap camera's hard edge halos
    var color = DadcamColor.warm

    init() {}

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let base = DadcamFX()
        strength = (try? c.decodeIfPresent(Double.self, forKey: .strength)) ?? base.strength
        resolution = (try? c.decodeIfPresent(DadcamResolution.self, forKey: .resolution)) ?? base.resolution
        glow = (try? c.decodeIfPresent(Double.self, forKey: .glow)) ?? base.glow
        stars = (try? c.decodeIfPresent(Double.self, forKey: .stars)) ?? base.stars
        dirt = (try? c.decodeIfPresent(Double.self, forKey: .dirt)) ?? base.dirt
        sharpen = (try? c.decodeIfPresent(Double.self, forKey: .sharpen)) ?? base.sharpen
        color = (try? c.decodeIfPresent(DadcamColor.self, forKey: .color)) ?? base.color
        extra = try c.decode(Extra.self, forKey: .extra)
    }
}

/// The numbers behind the look (pure, tested).
enum DadcamLook {
    /// How much the picture is shrunk so its short side has at most `res` lines (1: it is already that small).
    static func workScale(_ width: Double, _ height: Double, _ res: DadcamResolution) -> Double {
        let short = min(width, height)
        guard short.isFinite, short > 0 else { return 1 }
        return min(1, Double(res.rawValue) / short)
    }

    /// Where the histogram is cut at this strength: everything below `black` goes black, above `white` goes white
    /// (in the encoded picture, 0...1). Only the deepest shadows are crushed (3 % at full strength); the white
    /// stays where the original clips, so nothing gets blown out that was not blown out already.
    static func clip(_ strength: Double) -> (black: Double, white: Double) {
        let k = min(max(strength, 0), 1)
        return (0.03 * k, 1)
    }

    /// One value through the cut (what the color matrix and clamp do to each channel).
    static func tone(_ x: Double, strength: Double) -> Double {
        let c = clip(strength)
        return min(max((x - c.black) / (c.white - c.black), 0), 1)
    }
}
