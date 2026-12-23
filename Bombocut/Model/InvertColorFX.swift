import Foundation

/// Invert Color (iOS 1.5.2, inbox 2026-12-21, Krystof: "Invert color", CS "Převrátit barvy", "skoro žádné nastavení,
/// prostě to invertuje"): the picture's colors turned to their negative. The one choice is which channels: R, G and
/// B (all on at first), so only some of them can be turned. Only the colors: on a layer with see-through parts (a
/// GIF, a cut-out, a text) the see-through parts stay as they are.
struct InvertColorFX: Codable, Hashable {
    var extra = Extra()
    var red = true
    var green = true
    var blue = true

    init(red: Bool = true, green: Bool = true, blue: Bool = true) {
        self.red = red; self.green = green; self.blue = blue
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        red = (try? c.decodeIfPresent(Bool.self, forKey: .red)) ?? true
        green = (try? c.decodeIfPresent(Bool.self, forKey: .green)) ?? true
        blue = (try? c.decodeIfPresent(Bool.self, forKey: .blue)) ?? true
        extra = try c.decode(Extra.self, forKey: .extra)
    }

    var any: Bool { red || green || blue }
}
