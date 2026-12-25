import Foundation

/// Mac 2.0 has whole clips on higher tracks. It saves each as a video layer with the clip inside (`clip`). This app shows
/// the layer and hands the clip back untouched (`Extra`). Only what sticks to its footage reads the layer as a clip here
/// (`PinPath`), so a text pinned on the Mac moves on the phone too.
///
/// The Mac's own version of this file does much more: a merge into the Mac app keeps the Mac's.
extension Overlay {
    /// What the Mac keeps in a layer that is a clip (nil: an ordinary layer).
    var clip: JSONValue? { extra.keys["clip"] }

    /// The layer as a clip that shows the same part of its footage at the same place (nil: it isn't a video).
    func asClip(canvas A: Double) -> Clip? {
        guard case .video(let file, let long, let inPoint) = kind else { return nil }
        var c = Clip(mediaFile: file, sourceDuration: long)
        c.id = id
        c.aspect = aspect
        (c.desqueeze, c.crop, c.stabilization, c.tracking, c.autoZoom) = (desqueeze, crop, stabilization, tracking, autoZoom)
        if let rt = curveRetime, let a = curveIn, let span = curveSpan {
            var whole = c
            (whole.inPoint, whole.outPoint, whole.speedCurve) = (a, a + span, speedCurve)
            let end = rt.source(atLocal: min(rt.local(atSource: inPoint) + duration, rt.outDuration))
            c.speedCurve = whole.subCurve((inPoint - a) / span, (end - a) / span)
            (c.inPoint, c.outPoint) = (inPoint, end)
        } else {
            c.speed = min(max(speed, 0.05), 100)
            (c.inPoint, c.outPoint) = (inPoint, min(long, inPoint + duration * c.speed))
        }
        // a layer starts at 70 % of the canvas, a clip fits all of it
        let k = Double(baseFraction(canvasAspect: A).width / max(c.baseFraction(canvasAspect: A).width, 1e-6))
        func placed(_ t: ClipTransform) -> ClipTransform { var n = t; n.scale = t.scale * k; return n }
        c.transform = placed(transform)
        let rt = c.retime
        c.keyframes = keys.map { q in
            Keyframe(t: rt.source(atLocal: q.t), look: Look(transform: placed(q.transform), opacity: q.opacity), ease: q.ease, easeDir: q.easeDir, crop: q.crop)
        }
        return c
    }
}
