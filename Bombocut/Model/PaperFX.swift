import CoreGraphics
import Foundation

/// How worn the sheet of a Paper Texture is.
enum PaperKind: String, Codable, CaseIterable, Identifiable {
    case clean, mid, dirty

    var id: String { rawValue }

    /// Its name in the panel (the key of the translation: English shows Clean, Mid and Dirty).
    var title: String {
        switch self {
        case .clean: return "Clean paper"
        case .mid: return "Worn paper"
        case .dirty: return "Dirty paper"
        }
    }

    /// How many different sheets there are of it (`PaperTextures/clean-1.jpg`...).
    static let sheets = 3
}

/// Paper Texture (iOS 1.5.2 45, Krystof 2026-12-23: "an overlay of paper imperfections, ideally merged through
/// Multiply, from real photos"): the flaws of a real sheet of paper (grain, fibers, folds, stains) darken the
/// picture. The paper itself counts as white, so the picture as a whole keeps its brightness; on black nothing shows,
/// that is what Multiply does.
///
/// Like an animation drawn on paper, every few frames (`hold`, see `HoldFrames`) there is another sheet: the next
/// photo of the same kind, moved and mirrored at random, and turned by up to `rotation`. Hold frames at 0: one sheet
/// that stays, also behind a cut (every clip lies on the same one).
struct PaperFX: Codable, Hashable {
    var extra = Extra()
    var kind = PaperKind.mid
    var amount = 0.5              // how strong the flaws are (0.5: as they are on the paper)
    var rotation = 0.25           // how far a new sheet may be turned, a part of half a turn (0: never turned)
    var hold = HoldFrames.usual   // how many frames one sheet stays (0: always the same one)

    init(kind: PaperKind = .mid, amount: Double = 0.5, rotation: Double = 0.25, hold: Int = HoldFrames.usual) {
        self.kind = kind; self.amount = amount; self.rotation = rotation; self.hold = hold
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let base = PaperFX()
        kind = (try? c.decodeIfPresent(PaperKind.self, forKey: .kind)) ?? base.kind
        amount = (try? c.decodeIfPresent(Double.self, forKey: .amount)) ?? base.amount
        rotation = (try? c.decodeIfPresent(Double.self, forKey: .rotation)) ?? base.rotation
        hold = (try? c.decodeIfPresent(Int.self, forKey: .hold)) ?? base.hold
        extra = try c.decode(Extra.self, forKey: .extra)
    }

    /// One sheet that stays, nothing jumps.
    var isStill: Bool { hold <= 0 }

    /// How much of the flaws is taken: 1 at the middle of the slider, twice as much at its end.
    var strength: Double { 2 * WiggleFX.unit(amount) }

    /// The farthest a sheet is turned to either side, in degrees (0...180).
    var degrees: Double { 180 * WiggleFX.unit(rotation) }

    /// Which sheet lies there at `local` seconds into the clip or layer (`steps`, `lead`: see `HoldFrames.index`).
    func number(at local: Double, steps: FrameSteps? = nil, lead: Double = 0) -> Int {
        isStill ? 0 : HoldFrames.index(local, hold: hold, steps: steps, lead: lead)
    }

    /// How sheet `n` of a clip or layer (`seed`) lies. The one that stays is the same whatever it lies on: the pieces
    /// of a cut clip are new clips, and their paper must not jump at the cut (audit 1.5.2).
    func sheet(_ n: Int, seed: UInt32) -> PaperSheet {
        let n = isStill ? 0 : n, seed = isStill ? PaperSheet.staying : seed
        // the photos take turns, so the same one never comes twice in a row
        let first = Int(PaperSheet.bits(seed, 0, 0) % UInt32(PaperKind.sheets))
        let photo = ((n % PaperKind.sheets) + PaperKind.sheets + first) % PaperKind.sheets
        return PaperSheet(photo: photo,
                          angle: (PaperSheet.unit(seed, n, 1) * 2 - 1) * degrees * .pi / 180,
                          x: PaperSheet.unit(seed, n, 2), y: PaperSheet.unit(seed, n, 3),
                          mirrored: PaperSheet.bits(seed, n, 4) & 1 == 1)
    }
}

/// How one sheet of paper lies on the picture. The photo repeats with no seam and one repeat is as long as the
/// picture's diagonal (`side`), so however it is turned and moved, it covers the whole picture (no corner of the
/// paper ever shows) and no part of it is seen twice.
struct PaperSheet: Hashable {
    var photo = 0                 // which of the kind's photos, 0...
    var angle = 0.0               // turned by, radians
    var x = 0.0, y = 0.0          // moved by, parts of the photo
    var mirrored = false

    /// How long the photo's side is on a picture this big, in pixels.
    static func side(_ size: CGSize) -> Double { max(Double(hypot(size.width, size.height)), 1) }

    /// From a pixel of the picture (counted from `center`) to a place on the photo, in repeats of the photo.
    func place(side: Double, center: CGPoint) -> CGAffineTransform {
        CGAffineTransform(translationX: -center.x, y: -center.y)
            .concatenating(CGAffineTransform(rotationAngle: CGFloat(-angle)))
            .concatenating(CGAffineTransform(scaleX: CGFloat((mirrored ? -1 : 1) / side), y: CGFloat(1 / side)))
            .concatenating(CGAffineTransform(translationX: CGFloat(x), y: CGFloat(y)))
    }

    /// The number of the sheet that stays.
    static let staying = seed("one sheet")

    /// A clip's or layer's own number from its name, the same in the preview and the export (FNV-1a, never Swift's
    /// `hashValue`, which changes every launch).
    static func seed(_ key: String) -> UInt32 {
        var h: UInt32 = 2_166_136_261
        for b in key.utf8 { h = (h ^ UInt32(b)) &* 16_777_619 }
        return h
    }

    /// Random bits for value `k` of sheet `n`, always the same ones (MurmurHash3's finish).
    static func bits(_ seed: UInt32, _ n: Int, _ k: UInt32) -> UInt32 {
        var h = seed ^ (UInt32(truncatingIfNeeded: n) &* 0x9E37_79B9) ^ (k &* 0x85EB_CA6B)
        for m in [0x85EB_CA6B, 0xC2B2_AE35] as [UInt32] {
            h ^= h >> 15
            h = h &* m
        }
        return h ^ (h >> 16)
    }

    /// A random number 0..<1.
    static func unit(_ seed: UInt32, _ n: Int, _ k: UInt32) -> Double { Double(bits(seed, n, k)) / 4_294_967_296 }
}
