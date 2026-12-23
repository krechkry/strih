import Foundation

/// Gaussian Blur (iOS 1.5.2, inbox 2026-12-21, Krystof: "základní Gaussian Blur, posuvník Síla"): a plain soft
/// blur of the whole picture. On a layer with see-through parts (a GIF, a cut-out, a text) its edge blurs too
/// (`LayerAlpha`).
struct GaussianBlurFX: Codable, Hashable {
    var extra = Extra()
    var amount = 0.4          // 0...1 how soft

    init(amount: Double = 0.4) { self.amount = amount }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        amount = (try? c.decodeIfPresent(Double.self, forKey: .amount)) ?? 0.4
        extra = try c.decode(Extra.self, forKey: .extra)
    }

    static func unit(_ v: Double) -> Double { v.isFinite ? min(max(v, 0), 1) : 0 }

    /// The blur's sigma in pixels on a picture whose short side is `short`: up to 4 % of it (about 43 px on a
    /// 1080 picture), gentle at the bottom of the slider.
    func sigma(short: Double) -> Double {
        let a = Self.unit(amount)
        guard a > 0.001, short.isFinite, short > 0 else { return 0 }
        return short * 0.04 * pow(a, 1.6)
    }
}
