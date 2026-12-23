import Foundation

// Low Quality (iOS 1.5 17, Krystof 2026-12-15): "když chci něco znekvalitnit". Footage from a cheap toy digital
// camera (a keychain camera) gets a text or a sticker on top, and the text should get the same digital damage so it
// matches. So it works on clips and on every layer (texts too), and the blocks are measured on the canvas: the same
// Pixelation gives the same block size on the clip and on a text over it.
// Four controls he asked for (pixelation, color loss, sharpness loss, sharpening) and a little noise.

/// Low Quality's settings. Each one at 0 is off; the factory ones are a cheap camera look.
struct LowQualityFX: Codable, Hashable {
    var extra = Extra()
    var pixelation = 0.45     // 0...1 how few pixels (0: full resolution, 1: about 48 lines), blocky upscale
    var colorLoss = 0.4       // 0...1 fewer colors (banding), washed out, colors bleeding past edges
    var blur = 0.25           // 0...1 sharpness loss (a soft cheap lens)
    var sharpen = 0.5         // 0...1 the cheap camera's over-sharpening (hard halos on edges)
    var noise = 0.2           // 0...1 sensor noise, per frame

    init() {}

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let base = LowQualityFX()
        pixelation = (try? c.decodeIfPresent(Double.self, forKey: .pixelation)) ?? base.pixelation
        colorLoss = (try? c.decodeIfPresent(Double.self, forKey: .colorLoss)) ?? base.colorLoss
        blur = (try? c.decodeIfPresent(Double.self, forKey: .blur)) ?? base.blur
        sharpen = (try? c.decodeIfPresent(Double.self, forKey: .sharpen)) ?? base.sharpen
        noise = (try? c.decodeIfPresent(Double.self, forKey: .noise)) ?? base.noise
        extra = try c.decode(Extra.self, forKey: .extra)
    }

    /// Nothing to do (every control at 0).
    var isOff: Bool {
        LowQualityLook.unit(pixelation) < 0.01 && LowQualityLook.unit(colorLoss) < 0.01 && LowQualityLook.unit(blur) < 0.01
            && LowQualityLook.unit(sharpen) < 0.01 && LowQualityLook.unit(noise) < 0.01
    }
}

/// The numbers behind the look (pure, tested). Everything is measured against the canvas's short side, so the
/// preview (a small canvas) and the export (a big one) look the same, and a layer matches the clip under it.
enum LowQualityLook {
    static func unit(_ x: Double) -> Double { x.isFinite ? min(max(x, 0), 1) : 0 }

    /// How many lines the short side of the canvas keeps at this pixelation: 1080 at 0, down to 48 at 1
    /// (exponential, so the slider feels even).
    static func lines(_ pixelation: Double) -> Double {
        1080 * pow(48.0 / 1080, unit(pixelation))
    }

    /// How much the picture is shrunk: `short` is the canvas's short side in this picture's own pixels (a clip: its
    /// own short side; a layer: the canvas measured in the layer's pixels). 1: no shrinking (never blown up).
    static func workScale(pixelation: Double, short: Double) -> Double {
        guard unit(pixelation) >= 0.01, short.isFinite, short > 0 else { return 1 }
        return min(1, lines(pixelation) / short)
    }

    /// Color levels per channel: 64 (barely any banding) down to 5 at full color loss.
    static func levels(_ colorLoss: Double) -> Double {
        (64 * pow(5.0 / 64, unit(colorLoss))).rounded()
    }

    /// Saturation and contrast at this color loss (washed out, never fully gray).
    static func saturation(_ colorLoss: Double) -> Double { 1 - 0.45 * unit(colorLoss) }
    static func contrast(_ colorLoss: Double) -> Double { 1 - 0.25 * unit(colorLoss) }
    /// How far the blacks are lifted (the milky shadows of a cheap sensor).
    static func lift(_ colorLoss: Double) -> Double { 0.08 * unit(colorLoss) }

    /// The blur radius in canvas pixels for a canvas whose short side is `short` (at 1080: up to 9 px).
    static func blurRadius(_ blur: Double, short: Double) -> Double { unit(blur) * short * (9.0 / 1080) }
}
