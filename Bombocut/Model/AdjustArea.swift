import Foundation
import CoreGraphics

// iOS 1.5.2 28 (Krystof 2026-12-22: "Kromě režimu prolnutí to všechno přidej do adjustment layer"): an adjustment
// layer can work on a part of the picture only. A rectangle or an ellipse with a soft edge, or the people / the main
// subject Vision finds in the frame under the layer (like a layer's Mask). Invert: everything but that part.
//
// The rectangle and the ellipse are the layer's own placement (`Overlay.transform`, which an adjustment layer had no
// use for before): the middle is its x / y, the size the whole canvas times its scale and stretch, the turn its
// rotation. So the keyframes (the diamond), the easing and Track (the layer's pin) move, size and turn the area with
// no new machinery, and preview and export read the same numbers.

/// Where an adjustment layer works. nil on the layer: the whole frame, as before.
struct AdjustArea: Codable, Hashable {
    var extra = Extra()
    enum Shape: String, Codable, CaseIterable {
        case rect, ellipse, people, subject

        var title: String {
            switch self {
            case .rect: return "Rectangle"
            case .ellipse: return "Ellipse"
            case .people: return "People"
            case .subject: return "Main subject"
            }
        }

        var icon: String {
            switch self {
            case .rect: return "rectangle.dashed"
            case .ellipse: return "circle.dashed"
            case .people: return "person.crop.rectangle"
            case .subject: return "viewfinder"
            }
        }

        /// Drawn on the preview (moved, sized, keyframed and tracked), not found by Vision.
        var drawn: Bool { self == .rect || self == .ellipse }
    }

    var shape = Shape.rect
    var feather = 0.25       // 0...1 soft edge
    var invert = false       // everything but the area

    init(shape: Shape = .rect, feather: Double = 0.25, invert: Bool = false) {
        self.shape = shape
        self.feather = feather
        self.invert = invert
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let base = AdjustArea()
        shape = (try? c.decodeIfPresent(Shape.self, forKey: .shape)) ?? base.shape
        feather = (try? c.decodeIfPresent(Double.self, forKey: .feather)) ?? base.feather
        invert = (try? c.decodeIfPresent(Bool.self, forKey: .invert)) ?? base.invert
        extra = try c.decode(Extra.self, forKey: .extra)
    }

    /// Where a new rectangle or ellipse starts: in the middle, half the canvas each way.
    static let startScale = 0.5

    /// The drawn area on a canvas of `size` pixels for the layer's placement `t` (as shown: keyframes and pin
    /// applied), in Core Image pixels (y up): its middle, width, height and turn (radians, counter-clockwise).
    static func box(_ t: ClipTransform, size: CGSize) -> (center: CGPoint, width: CGFloat, height: CGFloat, angle: CGFloat) {
        let w = size.width, h = size.height
        let sx = CGFloat(abs(t.scale * t.stretchX)), sy = CGFloat(abs(t.scale * t.stretchY))
        return (CGPoint(x: w * CGFloat(0.5 + t.x), y: h * CGFloat(0.5 - t.y)), w * sx, h * sy, CGFloat(-t.rotation))
    }

    /// Soft edge in pixels for a canvas of `size` (up to 12 % of its short side).
    func softness(_ size: CGSize) -> CGFloat {
        CGFloat(Double(min(size.width, size.height)) * 0.12 * min(max(feather, 0), 1))
    }

    /// The same area read as a layer Mask's settings (People / Main subject go through `SubjectMasker`).
    var subjectMask: SubjectMask {
        var m = SubjectMask(kind: shape == .subject ? .subject : .person)
        m.feather = min(max(feather, 0), 1)
        m.invert = invert
        return m
    }
}

extension Overlay {
    /// The adjustment layer works on a drawn part of the picture (a rectangle or an ellipse).
    var hasDrawnArea: Bool { isAdjustment && area?.shape.drawn == true }

    /// An adjustment layer gets a drawn area: while its placement is still the unused one (the whole canvas), it
    /// becomes a box half the canvas big in the middle, on every keyframe too (only the place and size, the opacity
    /// stays). A placement set before (the area was drawn, then People, then drawn again) is kept.
    mutating func startDrawnArea() {
        guard transform.isIdentity, keyframes.allSatisfy({ $0.transform?.isIdentity ?? true }) else { return }
        let t = ClipTransform(x: 0, y: 0, scale: AdjustArea.startScale, rotation: 0)
        transform = t
        keyframes.editTransforms { $0 = t }
    }
}
