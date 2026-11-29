import CoreImage
import CoreGraphics

/// Draws the clip effects (ClipFX) for the frame compositor. Light on purpose: one Core Image pass for the
/// mosaic, a few placements of the same picture for the shake's motion blur (fewer while editing).
enum FXRenderer {
    /// The clip's placement moved by the shake at `u` seconds into the clip, zoomed in so no edge shows.
    static func shaken(_ base: ClipTransform, _ s: CameraShakeFX, at u: Double, size: CGSize) -> ClipTransform {
        let o = ShakeMotion.offset(s, at: u)
        var t = base
        t.x += o.x
        t.y += o.y
        t.rotation += o.rotation
        t.scale *= ShakeMotion.zoom(s, aspect: Double(size.width / max(size.height, 1)))
        return t
    }

    /// Moments across the shutter around `local` (a 180° shutter at 30 fps stays open 1/60 s): 3 while editing,
    /// 7 in the export.
    static func shutterTimes(_ local: Double, shutter: Double, preview: Bool) -> [Double] {
        let open = (1.0 / 30) * min(max(shutter, 0), 360) / 360
        let n = preview ? 3 : 7
        guard open > 0.0001 else { return [local] }
        return (0..<n).map { k in local - open / 2 + open * Double(k) / Double(n - 1) }
    }

    /// The pictures averaged (motion blur from sub-frames).
    static func average(_ images: [CIImage]) -> CIImage {
        guard let first = images.first else { return CIImage.empty() }
        guard images.count > 1 else { return first }
        let w = CGFloat(1) / CGFloat(images.count)
        func part(_ i: CIImage) -> CIImage {
            i.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: w, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: w, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: w, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: w),
            ])
        }
        var sum = part(first)
        for i in images.dropFirst() {
            sum = part(i).applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: sum])
        }
        return sum
    }

    /// EFF-04 Mosaic Blur: the clip's picture in squares (a tenth of a percent to 8 % of its width each).
    static func mosaic(_ img: CIImage, _ m: MosaicFX) -> CIImage {
        let ext = img.extent
        guard ext.width.isFinite, ext.height.isFinite, ext.width > 1, ext.height > 1 else { return img }
        let block = max(2, ext.width * (0.006 + 0.074 * min(max(m.blockSize, 0), 1)))
        return img.clampedToExtent()
            .applyingFilter("CIPixellate", parameters: [
                kCIInputScaleKey: block,
                kCIInputCenterKey: CIVector(x: ext.midX, y: ext.midY),
            ])
            .cropped(to: ext)
    }
}
