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

    /// How many different sheets there are of it, in a family (`PaperTextures/clean-b1.jpg`...).
    static let sheets = 5
    /// And how many single ones, from 1.5.2 (`PaperTextures/clean-1.jpg`...).
    static let singles = 3

    func sheets(family: Bool) -> Int { family ? Self.sheets : Self.singles }

    /// The name of its photo `n` (0...).
    func photo(_ n: Int, family: Bool) -> String { "\(rawValue)-\(family ? "b" : "")\(n + 1)" }
}

/// Paper Texture (iOS 1.5.2 45, Krystof 2026-12-23: "an overlay of paper imperfections, ideally merged through
/// Multiply, from real photos"): the flaws of a real sheet of paper (grain, fibers, folds, stains) darken the
/// picture. The paper itself counts as white, so the picture as a whole keeps its brightness; on black nothing shows,
/// that is what Multiply does.
///
/// Like an animation drawn on paper, every few frames (`hold`, see `HoldFrames`) there is another sheet. Hold frames
/// at 0: one sheet that stays, also behind a cut (every clip lies on the same one).
///
/// Since 1.6 (Krystof 2026-12-26: "they flicker a lot, I want the textures of one kind to be alike, with small
/// changes") the sheets of a kind are a family: five of the same paper with the same big folds and stains, equally
/// bright, each with its own small folds, grain and drops. They all lie at the same place, so the paper lives and
/// doesn't flicker; only Random rotation turns each new one, and moves it the more the further it is (`reach`).
/// An effect made in 1.5.2 (`family` isn't in the file) keeps its three single papers, moved and mirrored anywhere.
struct PaperFX: Codable, Hashable {
    var extra = Extra()
    var kind = PaperKind.mid
    var amount = 0.5              // how strong the flaws are (0.5: as they are on the paper)
    var rotation = 0.0            // how far a new sheet may be turned, a part of half a turn (0: never turned)
    var hold = HoldFrames.usual   // how many frames one sheet stays (0: always the same one)
    /// 2: a family of sheets that are alike. nil: the single papers of 1.5.2, the file then says nothing about it
    /// (1.5.2 carries the field along and shows its own papers).
    var family: Int? = PaperFX.current

    static let current = 2
    /// Random rotation a new effect had in 1.5.2.
    static let singlesRotation = 0.25

    init(kind: PaperKind = .mid, amount: Double = 0.5, rotation: Double = 0, hold: Int = HoldFrames.usual,
         family: Int? = PaperFX.current) {
        self.kind = kind; self.amount = amount; self.rotation = rotation; self.hold = hold; self.family = family
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let base = PaperFX()
        kind = (try? c.decodeIfPresent(PaperKind.self, forKey: .kind)) ?? base.kind
        amount = (try? c.decodeIfPresent(Double.self, forKey: .amount)) ?? base.amount
        family = (try? c.decodeIfPresent(Int.self, forKey: .family)) ?? nil
        rotation = (try? c.decodeIfPresent(Double.self, forKey: .rotation)) ?? (family == nil ? Self.singlesRotation : base.rotation)
        hold = (try? c.decodeIfPresent(Int.self, forKey: .hold)) ?? base.hold
        extra = try c.decode(Extra.self, forKey: .extra)
    }

    /// The settings last used, for a new effect. Ones from 1.5.2 get the new sheets: the paper, Amount and Hold
    /// frames stay, Random rotation starts anew (45 degrees there was the start, here it would make the folds jump).
    static var last: PaperFX? {
        guard var p = FXMemory.load(PaperFX.self, .paper) else { return nil }
        if !p.alike { p.family = current; p.rotation = 0 }
        return p
    }

    /// Sheets that are alike (not the single ones of 1.5.2).
    var alike: Bool { family != nil }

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

    /// How far a new sheet of a family may be moved to either side, parts of the photo: not at all at first, anywhere
    /// when Random rotation is all the way right (whoever wants it wild gets it wild).
    var reach: Double { 0.5 * WiggleFX.unit(rotation) }

    /// How sheet `n` of a clip or layer (`seed`) lies. The one that stays is the same whatever it lies on: the pieces
    /// of a cut clip are new clips, and their paper must not jump at the cut (audit 1.5.2).
    func sheet(_ n: Int, seed: UInt32) -> PaperSheet {
        let n = isStill ? 0 : n, seed = isStill ? PaperSheet.staying : seed
        // the photos take turns, so the same one never comes twice in a row
        let many = kind.sheets(family: alike)
        let first = Int(PaperSheet.bits(seed, 0, 0) % UInt32(many))
        let photo = ((n % many) + many + first) % many
        if alike {
            // around the same place for every clip, so the big folds and stains don't jump, not even at a cut
            return PaperSheet(photo: photo,
                              angle: (PaperSheet.unit(seed, n, 1) * 2 - 1) * degrees * .pi / 180,
                              x: 0.5 + (PaperSheet.unit(seed, n, 2) * 2 - 1) * reach,
                              y: 0.5 + (PaperSheet.unit(seed, n, 3) * 2 - 1) * reach)
        }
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
