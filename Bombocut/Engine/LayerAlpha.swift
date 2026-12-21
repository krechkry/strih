import CoreImage

/// iOS 1.5.2 (inbox 2026-12-21): the looks made for whole pictures (Lens Blur, Helios, VHS, Dadcam, Low Quality,
/// Gaussian Blur) on a layer with see-through parts (a GIF, a cut-out, a text).
///
/// Core Image keeps a picture's colors multiplied by its alpha. These looks were worked on that picture and then
/// cut back to the layer's old shape: the soft edge was taken by its alpha twice (a dark rim, black and blue pixels
/// with Low Quality), the bokeh kept the old alpha under blurred colors (a bright rim) and nothing blurred or moved
/// the edge itself (Lens Blur at 74 still had a sharp outline).
///
/// Here the look works on the colors alone, opaque, bled out past the edge (so no black comes in from the
/// see-through parts), and the shape goes through the look's own blurs and moves (the alpha as a gray picture,
/// white where the layer is): the colors are cut to that new shape once. The edge blurs, shifts and goes blocky
/// with the rest of the picture.
enum LayerAlpha {
    /// `img`: the layer's picture at 0, 0, `box` big (colors times alpha). `pad`: room for what spreads past the
    /// edge. `color`: the look on an opaque picture of the given size; `shape`: the look's blurs and moves alone
    /// on the gray alpha. The result is `pad` bigger on each side, the layer's picture still at 0, 0.
    static func apply(_ img: CIImage, box: CGSize, pad: CGFloat,
                      color: @escaping (CIImage, CGSize) -> CIImage, shape: @escaping (CIImage, CGSize) -> CIImage) -> CIImage {
        apply(img, box: box, pad: pad) { colors, gray, size in (color(colors, size), shape(gray, size)) }
    }

    /// The same with one call for both (a look that finds something once for the two, like a subject mask):
    /// `look(colors, gray alpha, size)` gives the looked colors and the looked shape.
    static func apply(_ img: CIImage, box: CGSize, pad: CGFloat,
                      look: (CIImage, CIImage, CGSize) -> (CIImage, CIImage)) -> CIImage {
        let p = max(0, min(pad, max(box.width, box.height)).rounded(.up))
        let room = CGRect(x: 0, y: 0, width: box.width + 2 * p, height: box.height + 2 * p)
        let clear = CIImage(color: .clear).cropped(to: room)
        let placed = img.cropped(to: CGRect(origin: .zero, size: box))
            .transformed(by: CGAffineTransform(translationX: p, y: p))
            .composited(over: clear)
        let (c, m) = look(bled(placed, room: room, reach: max(p, 4)), matte(placed, room: room), room.size)
        let looked = c.cropped(to: room)
        let edge = m.cropped(to: room)
            .applyingFilter("CIMaximumComponent")   // a look that moves red and blue apart: the edge of all three
        return looked.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: clear,
                                                                     kCIInputMaskImageKey: edge])
            .cropped(to: room)
            .transformed(by: CGAffineTransform(translationX: -p, y: -p))
    }

    /// `img` opaque over `room`: where it is see-through, the colors near its edge carried out (blurs of it divided
    /// by their own alpha: only colors that are there count), a near reach over a wide one, black past both.
    static func bled(_ img: CIImage, room: CGRect, reach: CGFloat) -> CIImage {
        func spread(_ r: CGFloat) -> CIImage {
            // Core Image's color matrix works on un-premultiplied color: alpha 1 after it keeps the colors as they are
            img.applyingGaussianBlur(sigma: Double(r)).cropped(to: room)
                .applyingFilter("CIColorMatrix", parameters: [
                    "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                    "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                ])
                .cropped(to: room)
        }
        let black = CIImage(color: .black).cropped(to: room)
        return img.composited(over: spread(reach * 0.35)).composited(over: spread(reach * 1.5))
            .composited(over: black).cropped(to: room)
    }

    /// The alpha of `img` as an opaque gray picture over `room` (white: there, black: see-through).
    static func matte(_ img: CIImage, room: CGRect) -> CIImage {
        img.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1),
        ])
        .composited(over: CIImage(color: .black).cropped(to: room))
        .cropped(to: room)
    }
}
