import CoreImage

extension CIImage {
    /// The finished picture of a whole frame, about to be made smaller, moved, turned or tilted: nothing of it past
    /// `frame`. It says it ends there anyway, but Core Image leaves out a crop as big as the picture already is, and moved
    /// it was drawn past its own frame too: with Lens Blur, Helios or Wiggle its edge pixels went on and on over the whole
    /// canvas, with Grain on footage smaller than the canvas faintly. Through a kernel that says it is a bit bigger the
    /// crop is a real one, and the edge smooth. Whoever moves a finished picture so that its edge can show takes it
    /// through here.
    func bounded(to frame: CGRect) -> CIImage {
        Self.asItIs?.apply(extent: frame.insetBy(dx: -4, dy: -4), arguments: [self])?.cropped(to: frame) ?? cropped(to: frame)
    }

    private static let asItIs = CIColorKernel(source: "kernel vec4 bomboAsItIs(__sample s) { return s; }")
}
