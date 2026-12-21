import Foundation

/// Invert Color (iOS 1.5.2, inbox 2026-12-21, Krystof: "Invert color", CS "Převrátit barvy"): the picture's colors
/// turned to their negative. Amount mixes it with the original (100 % the full negative). Only the colors: on a
/// layer with see-through parts (a GIF, a cut-out, a text) the see-through parts stay as they are.
struct InvertColorFX: Codable, Hashable {
    var amount = 1.0          // 0...1 how much of the negative

    init(amount: Double = 1.0) { self.amount = amount }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        amount = (try? c.decodeIfPresent(Double.self, forKey: .amount)) ?? 1.0
    }

    /// How much of the negative, 0...1 (a broken value is none).
    var mix: Double { amount.isFinite ? min(max(amount, 0), 1) : 0 }
}
