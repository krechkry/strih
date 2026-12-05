import Foundation

// EFF-05 Dadcam: home video from an early 2000s camcorder (MiniDV / Hi8). Built from Krystof's references
// (2026-12-05): low resolution, hard clipped highlights and shadows, glow and star streaks from the bright
// parts, soft but over-sharpened edges, box shaped blur, and an always dirty lens that lights up with the light.

/// How many lines the camcorder has (the short side of the picture, like 480p).
enum DadcamResolution: Int, Codable, CaseIterable {
    case r240 = 240, r360 = 360, r480 = 480

    var title: String { "\(rawValue)p" }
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

/// EFF-05: the settings. The factory ones look like the references right after adding it.
struct DadcamFX: Codable, Hashable {
    var strength = 1.0                    // 0...1 the whole look (0: the picture as it is)
    var resolution = DadcamResolution.r480
    var glow = 0.6                        // 0...1 soft glow around the blown out parts
    var stars = 0.45                      // 0...1 star streaks from the brightest points
    var dirt = 0.6                        // 0...1 the dirty lens, lit by the light in the picture
    var sharpen = 0.6                     // 0...1 the cheap camera's hard edge halos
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
    /// (in the encoded picture, 0...1). At full strength about the darkest 6 % and the brightest 16 %.
    static func clip(_ strength: Double) -> (black: Double, white: Double) {
        let k = min(max(strength, 0), 1)
        return (0.06 * k, 1 - 0.16 * k)
    }

    /// One value through the cut (what the color matrix and clamp do to each channel).
    static func tone(_ x: Double, strength: Double) -> Double {
        let c = clip(strength)
        return min(max((x - c.black) / (c.white - c.black), 0), 1)
    }
}
