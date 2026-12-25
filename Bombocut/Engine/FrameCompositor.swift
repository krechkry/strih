import AVFoundation
import CoreImage
import Metal

/// One frame to draw. Who asks for it brings the source frames and takes the finished one: AVFoundation while playing
/// and exporting, the Mac's own reader while trimming and stepping. The drawing is the same for both.
protocol FrameRequest {
    var instruction: ClipInstruction? { get }
    var time: CMTime { get }
    var size: CGSize { get }
    func source(_ track: CMPersistentTrackID) -> CVPixelBuffer?
    func newFrame() -> CVPixelBuffer?
    func done(_ frame: CVPixelBuffer)
    func failed(_ error: Error)
}

extension AVAsynchronousVideoCompositionRequest: FrameRequest {
    var instruction: ClipInstruction? { videoCompositionInstruction as? ClipInstruction }
    var time: CMTime { compositionTime }
    var size: CGSize { renderContext.size }
    func source(_ track: CMPersistentTrackID) -> CVPixelBuffer? { sourceFrame(byTrackID: track) }
    func newFrame() -> CVPixelBuffer? { renderContext.newPixelBuffer() }
    func done(_ frame: CVPixelBuffer) { finish(withComposedVideoFrame: frame) }
    func failed(_ error: Error) { finish(with: error) }
}

/// Draws every output frame with Core Image on the GPU.
/// Stage 1: rotation + fit/fill into the canvas.
/// Later stages insert keyframe transforms, effects, stabilization and captions here.
class FrameCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
    /// HDR export (`HDRFrameCompositor`): half-float frames in HLG (BT.2100), so HDR footage keeps its highlights.
    class var hdr: Bool { false }
    /// 10-bit footage in plain colors, Sony S-Log3 for one (`DeepFrameCompositor`): the source frames come in as
    /// half floats in Rec. 709 instead of 8 bits, so a log conversion has all the steps to work with. The finished
    /// frame is the usual 8-bit one.
    class var deep: Bool { false }

    private static let pixelAttrs: [String: any Sendable] = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferMetalCompatibilityKey as String: true,
        kCVPixelBufferIOSurfacePropertiesKey as String: [String: Int](),
    ]
    private static let hdrPixelAttrs: [String: any Sendable] = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_64RGBAHalf,
        kCVPixelBufferMetalCompatibilityKey as String: true,
        kCVPixelBufferIOSurfacePropertiesKey as String: [String: Int](),
    ]

    #if os(macOS)
    /// (given the choice, a Mac hands ProRes over in 8 bits)
    private static let deepFormats = [kCVPixelFormatType_64RGBAHalf]
    #else
    private static let deepFormats = [kCVPixelFormatType_32BGRA, kCVPixelFormatType_64RGBAHalf]
    #endif
    private static let deepPixelAttrs: [String: any Sendable] = [
        kCVPixelBufferPixelFormatTypeKey as String: deepFormats,
        kCVPixelBufferMetalCompatibilityKey as String: true,
        kCVPixelBufferIOSurfacePropertiesKey as String: [String: Int](),
    ]

    var sourcePixelBufferAttributes: [String: any Sendable]? {
        Self.hdr ? Self.hdrPixelAttrs : Self.deep ? Self.deepPixelAttrs : Self.pixelAttrs
    }
    var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] { Self.hdr ? Self.hdrPixelAttrs : Self.pixelAttrs }
    var supportsHDRSourceFrames: Bool { Self.hdr }
    var supportsWideColorSourceFrames: Bool { Self.hdr }

    /// HDR frames are read and written in HLG, which also is the working space: effects work on an encoded
    /// picture like in SDR (Rec. 709), so the export looks like the preview, just with the highlights kept.
    static let hlgSpace = CGColorSpace(name: CGColorSpace.itur_2100_HLG)!

    private let context: CIContext
    private let outSpace: CGColorSpace
    #if os(macOS)
    private let firsts: FirstFrames
    #endif

    override init() {
        let hdr = Self.hdr
        let space = hdr ? Self.hlgSpace : CGColorSpace(name: CGColorSpace.itur_709)!
        var options: [CIContextOption: Any] = [.workingColorSpace: space, .cacheIntermediates: false]
        if hdr { options[.workingFormat] = CIFormat.RGBAh }
        if let device = MTLCreateSystemDefaultDevice() {
            context = CIContext(mtlDevice: device, options: options)
        } else {
            context = CIContext(options: options)
        }
        outSpace = hdr ? Self.hlgSpace : Self.videoSpace
        #if os(macOS)
        firsts = FirstFrames(hdr: hdr)
        #endif
        super.init()
    }
    /// Every video frame is read and written in this space. The composition hands the compositor Rec. 709 frames
    /// (iPhone HDR is converted before), so reading them with the very curve the output is written with keeps an
    /// untouched frame byte for byte the same. Letting Core Image pick the curve from the frame's tags read them
    /// with a slightly different one: every trip through Bombocut lifted the shadows and paled the colors.
    static let videoSpace = CGColorSpace(name: CGColorSpace.itur_709)!

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    private static let deepKey = "BombocutRec709" as CFString

    /// A source frame, marked when it is a half-float one in Rec. 709 (those of an HDR export are in HLG).
    /// `color`: the file's own, when AVFoundation turns its frames into the video's (it leaves some out on a Mac).
    private func sourceFrame(_ request: FrameRequest, _ id: CMPersistentTrackID, _ color: SourceColor?) -> CVPixelBuffer? {
        guard var pb = request.source(id) else { return nil }
        #if os(macOS)
        pb = firsts.frame(pb, id, color, alone: request.instruction?.alone == true)
        #endif
        if Self.deep { CVBufferSetAttachment(pb, Self.deepKey, kCFBooleanTrue, .shouldNotPropagate) }
        return pb
    }

    /// The color space a source frame is in. Apple Log comes with its numbers as they were recorded, in an HDR export
    /// too: they aren't HLG there, a LOG filter reads them as Rec. 709's.
    static func space(of pb: CVPixelBuffer) -> CGColorSpace {
        CVPixelBufferGetPixelFormatType(pb) == kCVPixelFormatType_64RGBAHalf
            && CVBufferCopyAttachment(pb, deepKey, nil) == nil
            && CVBufferCopyAttachment(pb, kCVImageBufferLogTransferFunctionKey, nil) == nil ? hlgSpace : videoSpace
    }

    /// One clip's frame, ready to be drawn: the (maybe motion-blurred) source and how it should look.
    private struct Prepared {
        let layer: ClipLayer
        let source: CIImage
        let look: Look
        let state: LookState
        let srcT: Double
        /// Stop Motion / Slow Shutter: the composition time whose keyframes and moves are shown (the held moment)
        var heldT: Double? = nil
        /// Only for finding the subject in: no captions behind it
        var forMask = false
        /// The picture was made between two frames of the footage (smooth slow motion)
        var between = false
    }

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) { draw(request) }

    func draw(_ request: FrameRequest) {
        guard let instr = request.instruction, let first = instr.layers.first else {
            request.failed(CompositionBuilder.err("Missing frame."))
            return
        }
        let t = request.time.seconds
        RenderProbe.shared.mark(t, instr.layers.count > 1 ? "transition" : "clip")
        prepare(first, request, t) { a in
            if instr.layers.count > 1 {
                self.prepare(instr.layers[1], request, t) { b in
                    let both = [a, b].compactMap { $0 }
                    guard !both.isEmpty else { request.failed(CompositionBuilder.err("Missing frame.")); return }
                    // a transition: the second clip comes in over the first (only one there: draw that one)
                    self.finishWithUppers(request, instr, both, t, cut: both.count == 2 ? instr.cut : nil)
                }
            } else if let a {
                self.finishWithUppers(request, instr, [a], t, cut: nil)
            } else {
                request.failed(CompositionBuilder.err("Missing frame."))
            }
        }
    }

    /// The clips on higher tracks get their frames too (one after another: the frame engine may work on each), then
    /// everything is drawn.
    private func finishWithUppers(_ request: FrameRequest, _ instr: ClipInstruction, _ clips: [Prepared], _ t: Double, cut: CutInfo?) {
        var left = instr.uppers.filter { TimelineSnap.covers(t, start: $0.start, end: $0.end) }
        if clips[0].layer.info.bare { left = [] }
        var got: [UUID: Prepared] = [:]
        func next() {
            guard let u = left.popLast() else { finish(request, instr, clips, t, cut: cut, uppers: got); return }
            prepare(u.layer, request, t) { p in
                if let p { got[u.layer.info.clipID] = p }
                next()
            }
        }
        next()
    }

    /// A clip on a higher track on a see-through canvas, or both clips while one comes in over the other.
    private func upperImage(_ id: UUID, _ instr: ClipInstruction, _ got: [UUID: Prepared], t: Double, size: CGSize) -> CIImage? {
        let frame = CGRect(origin: .zero, size: size)
        func one(_ p: Prepared) -> CIImage {
            var masked = false
            return clipImage(p, t: t, size: size, hasOverlays: false, video: { _ in nil }, masked: &masked, withStack: false)
        }
        guard let mine = got[id] else { return nil }
        guard let u = instr.uppers.first(where: { u in
            guard let c = u.cut, u.layer.info.clipID == id || u.from == id else { return false }
            return TimelineSnap.covers(t, start: c.start, end: c.start + c.length)
        }), let built = u.cut, let from = u.from.flatMap({ got[$0] }), let into = got[u.layer.info.clipID] else { return one(mine) }
        let preview = into.layer.info.preview
        let cut = CutLive.shared.live(built.cut, into: into.layer.info.clipID, preview: preview)
        let clear = CIImage(color: .clear).cropped(to: frame)
        let out = one(from), top = one(into)
        let local = t - built.start, length = max(built.length, 1e-6)
        if cut.kind == .smooth, cut.style == nil {
            // (the frame engine's morph has no see-through picture: a blend)
            return out.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: top, kCIInputTimeKey: min(max(local / length, 0), 1)])
                .cropped(to: frame)
        }
        if let style = cut.style {
            return CutStyleRenderer.draw(style, out: out, into: top, local: local, length: length, size: size, preview: preview,
                                         background: clear, mask: nil, frame: built.frame).cropped(to: frame)
        }
        func both(_ x: Double) -> CIImage {
            let poses = cut.poses(min(max(x, 0), length), length: length)
            return Self.posed(top, poses.into, size).composited(over: Self.posed(out, poses.out, size)).composited(over: clear).cropped(to: frame)
        }
        guard cut.moves, cut.shutterAngle > 1 else { return both(local) }
        let times = FXRenderer.shutterTimes(local, shutter: cut.shutterAngle, preview: preview) { a, b in
            let p = cut.poses(min(max(a, 0), length), length: length), q = cut.poses(min(max(b, 0), length), length: length)
            func px(_ x: CutTransition.Pose, _ y: CutTransition.Pose) -> Double {
                FXRenderer.pixels(dx: y.dx - x.dx, dy: y.dy - x.dy, zoom: y.scale - x.scale, size: size)
            }
            return max(px(p.out, q.out), px(p.into, q.into))
        }
        return FXRenderer.average(times.map(both)).cropped(to: frame)
    }

    /// Gets a clip's source frame for time t, through the frame engine when it needs smooth slow motion or
    /// motion blur. nil when the frame is missing.
    private func prepare(_ layer: ClipLayer, _ request: FrameRequest, _ t: Double,
                         _ done: @escaping (Prepared?) -> Void) {
        guard let src = sourceFrame(request, layer.trackID, layer.info.color) else { done(nil); return }
        let info = layer.info
        let state = (info.over ? OverlayStore.shared.clipState(info.clipID) : LookStore.shared.state(info.clipID)) ?? info.state
        // Stop Motion / Slow Shutter: keyframes and moves are read at the held moment (the track holds its frame)
        let heldT = info.steps.map { info.start + $0.held(t - info.start) }
        let srcT = info.retime.source(atLocal: (heldT ?? t) - info.start)
        let look = state.look(atSource: srcT)
        let next = layer.nextTrackID.flatMap { sourceFrame(request, $0, info.color) }
        let prev = layer.prevTrackID.flatMap { sourceFrame(request, $0, info.color) }
        let speed = info.retime.speed(atLocal: t - info.start)
        let srcTime = CMTime(seconds: srcT, preferredTimescale: 600)
        // editor playback works at most at the output size (1080p): a 4K source is scaled down first, so its
        // color, effects and masks are worked out on a quarter of the pixels (export keeps the full source)
        let render = request.size
        let most = max(render.width, render.height) * CGFloat(max(1, look.transform.scale))
        func ready(_ img: CIImage, between: Bool = false) {
            // (frames from the frame engine are already about the output size)
            let long = max(img.extent.width, img.extent.height)
            let cap = info.preview && long.isFinite && long > 0 ? min(1, most / long) : 1
            let small = cap < 0.95 ? img.transformed(by: CGAffineTransform(scaleX: cap, y: cap)) : img
            done(Prepared(layer: layer, source: small, look: look, state: state, srcT: srcT, heldT: heldT, between: between))
        }
        // the frame engine works at (about) the output size, not the source's 4K: much faster, same look
        let work = SmoothFrames.workSize(source: CGSize(width: CVPixelBufferGetWidth(src), height: CVPixelBufferGetHeight(src)),
                                         render: request.size, preview: info.preview)
        // disabled: drawn as the background anyway, no frame engine work. A hot phone / Low Power Mode: the preview
        // shows plain frames (the export still gets smooth slow motion and motion blur)
        // (a Mac in Low Power Mode has a light way to show them, `QuickMotion`)
        if info.off || info.gone != nil || (info.preview && PowerSaver.on && !SmoothFrames.hasQuick) { ready(CIImage(video: src)); return }
        // Slow Shutter: a long exposure, blurred from the frames at the shutter's opening and closing (both sides)
        let longShutter = (info.steps?.open ?? 0) > 0.0001
        let motionBlur = longShutter ? 1.0 : state.motionBlur
        let blurPrev = !longShutter && state.blurDirection == .forward ? nil : prev
        let blurNext = !longShutter && state.blurDirection == .backward ? nil : next

        // smooth slow motion: a new frame between this source frame and the next
        if info.smoothSlowMo, speed < 0.95, let next {
            let pos = srcT * info.srcFps
            let phase = pos - pos.rounded(.down)
            if phase > 0.04 && phase < 0.96 {
                if info.light {
                    var img = SmoothFrames.blend(src, next, phase)
                    if state.motionBlur > 0.001 { img = Self.lightBlur(img, src, nil, next, state.motionBlur) }
                    ready(img, between: true)
                    return
                }
                RenderProbe.shared.mark("smooth slow motion")
                SmoothFrames.shared.interpolate(cur: src, next: next, phase: phase, time: srcTime, work: work,
                                                preview: info.preview) { img in
                    var image = img
                    if state.motionBlur > 0.001 {
                        image = SmoothFrames.average(src, nil, next, state.motionBlur * 0.5)
                            .applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: img, kCIInputTimeKey: 0.6])
                    }
                    ready(image, between: true)
                }
                return
            }
        }
        // motion blur from the neighbouring frames
        if motionBlur > 0.001, blurPrev != nil || blurNext != nil {
            if info.light {
                ready(SmoothFrames.average(src, blurPrev, blurNext, motionBlur))
                return
            }
            RenderProbe.shared.mark("motion blur")
            SmoothFrames.shared.motionBlur(cur: src, prev: blurPrev, next: blurNext, strength: motionBlur,
                                           time: srcTime, work: work, preview: info.preview) { img in ready(img) }
            return
        }
        ready(CIImage(video: src))
    }

    private static func lightBlur(_ img: CIImage, _ cur: CVPixelBuffer, _ prev: CVPixelBuffer?, _ next: CVPixelBuffer?,
                                  _ amount: Double) -> CIImage {
        SmoothFrames.average(cur, prev, next, amount * 0.5)
            .applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: img, kCIInputTimeKey: 0.6])
    }

    private func finish(_ request: FrameRequest, _ instr: ClipInstruction, _ clips: [Prepared],
                        _ t: Double, cut: CutInfo?, uppers: [UUID: Prepared] = [:]) {
        autoreleasepool {
            let size = request.size
            let frame = CGRect(origin: .zero, size: size)
            let videoFrame: (UUID) -> (CIImage, CGAffineTransform)? = { id in
                // a layer that is a whole clip comes as its finished picture on the canvas
                if uppers[id] != nil { return self.upperImage(id, instr, uppers, t: t, size: size).map { ($0, .identity) } }
                guard let ot = instr.overlayTracks[id], ot.shows(t), let pb = self.sourceFrame(request, ot.trackID, ot.color) else { return nil }
                // squeezed pixels of anamorphic footage stretched to the shape the file says (before turning upright)
                let img = CIImage(video: pb)
                return (abs(ot.pixelAspect - 1) > 0.001 ? img.transformed(by: CGAffineTransform(scaleX: ot.pixelAspect, y: 1)) : img,
                        ot.prefTransform)
            }
            let bare = clips[0].layer.info.bare
            let hasOverlays = !bare && !OverlayStore.shared.current.overlays.isEmpty

            var masked = false
            let preview = clips[0].layer.info.preview
            // a transition between two clips of the same Stack: the Stack's layer goes on top of the transition
            let shared: StackStore.Layer? = !bare && clips.count > 1 && cut != nil
                ? StackStore.shared.layer(clips[0].layer.info.clipID).flatMap { a in
                    StackStore.shared.layer(clips[1].layer.info.clipID)?.id == a.id ? a : nil }
                : nil
            var image = clipImage(clips[0], t: t, size: size, hasOverlays: hasOverlays, video: videoFrame, masked: &masked,
                                  withStack: shared == nil && !bare)
            if clips.count > 1, let cut {
                let top = clipImage(clips[1], t: t, size: size, hasOverlays: hasOverlays, video: videoFrame, masked: &masked,
                                    withStack: shared == nil && !bare)
                // the look as the Transition panel's sliders have it right now (preview only)
                let cut = CutInfo(cut: CutLive.shared.live(cut.cut, into: clips[1].layer.info.clipID, preview: preview),
                                  start: cut.start, length: cut.length, stillTrackID: cut.stillTrackID,
                                  stillAt: cut.stillAt, frame: cut.frame)
                let p = min(max((t - cut.start) / max(cut.length, 1e-6), 0), 1)
                if cut.cut.kind == .smooth {
                    // smooth cut: the frame engine morphs the shot going out into the one coming in
                    smoothCut(request, from: image, to: top, phase: p * p * (3 - 2 * p), t: t,
                              light: clips[0].layer.info.light, preview: preview) { morphed in
                        var m = masked
                        var out = morphed
                        if let shared {
                            out = self.stackLayer(out, shared, t: t, size: size, preview: preview, hasOverlays: hasOverlays,
                                                  video: videoFrame, masked: &m)
                        }
                        self.complete(request, out, t: t, masked: m, hasOverlays: hasOverlays, preview: preview, bare: bare,
                                      video: videoFrame)
                    }
                    return
                }
                let bg = CIImage(color: StackStore.shared.background).cropped(to: frame)
                if let style = cut.cut.style {
                    // a transition look (Flash, Shake, Light Leak, Glitch) on the two finished pictures
                    let source = style.kind.needsMask
                        ? maskSource(clips[1], t: t, cut: cut, size: size, withStack: shared == nil && !bare,
                                     still: cut.stillTrackID.flatMap { sourceFrame(request, $0, clips[1].layer.info.color) }) : nil
                    image = CutStyleRenderer.draw(style, out: image, into: top, local: t - cut.start, length: cut.length,
                                                  size: size, preview: preview, background: bg,
                                                  mask: source, frame: cut.frame)
                } else {
                    // both clips move together; the one coming in is drawn over the one going out
                    let out = image
                    func both(_ u: Double) -> CIImage {
                        let poses = cut.cut.poses(min(max(u, 0), cut.length), length: cut.length)
                        return Self.posed(top, poses.into, size)
                            .composited(over: Self.posed(out, poses.out, size))
                            .composited(over: bg)
                            .cropped(to: frame)
                    }
                    let local = t - cut.start
                    if cut.cut.moves, cut.cut.shutterAngle > 1 {
                        // real motion blur of the move (TRANS-00): the two clips at moments across the shutter,
                        // averaged (no zoom blur)
                        let times = FXRenderer.shutterTimes(local, shutter: cut.cut.shutterAngle, preview: preview) { a, b in
                            let p = cut.cut.poses(min(max(a, 0), cut.length), length: cut.length)
                            let q = cut.cut.poses(min(max(b, 0), cut.length), length: cut.length)
                            func px(_ x: CutTransition.Pose, _ y: CutTransition.Pose) -> Double {
                                FXRenderer.pixels(dx: y.dx - x.dx, dy: y.dy - x.dy, zoom: y.scale - x.scale, size: size)
                            }
                            return max(px(p.out, q.out), px(p.into, q.into))
                        }
                        image = FXRenderer.average(times.map(both)).cropped(to: frame)
                    } else {
                        image = both(local)
                    }
                }
                if let shared {
                    image = stackLayer(image, shared, t: t, size: size, preview: preview, hasOverlays: hasOverlays,
                                       video: videoFrame, masked: &masked)
                }
            }
            complete(request, image, t: t, masked: masked, hasOverlays: hasOverlays, preview: preview, bare: bare,
                     video: videoFrame)
        }
    }

    /// The clip coming in, for the transitions that cut out its subject: what its mask depends on, its picture in the
    /// frame the still mask comes from (`still`, held by the composition) and in this one. Both are drawn like the
    /// clip itself but as in the export (no editor helpers) and without color, texts and layers.
    private func maskSource(_ p: Prepared, t: Double, cut: CutInfo, size: CGSize, withStack: Bool,
                            still: CVPixelBuffer?) -> CutMaskSource {
        let live = p.layer.info
        let stack = withStack ? StackStore.shared.layer(live.clipID) : nil
        let key = CutMaskKey(live, state: p.state, length: cut.length, still: cut.stillAt, stack: stack)
        func plain(_ source: CIImage, srcT: Double, heldT: Double?, at t: Double) -> CIImage {
            var info = live
            info.preview = false
            let state = p.state.uncolored
            let layer = ClipLayer(trackID: p.layer.trackID, info: info, prevTrackID: nil, nextTrackID: nil)
            let bare = Prepared(layer: layer, source: source, look: state.look(atSource: srcT), state: state,
                                srcT: srcT, heldT: heldT, forMask: true)
            var masked = false
            let none: (UUID) -> (CIImage, CGAffineTransform)? = { _ in nil }
            let img = self.clipImage(bare, t: t, size: size, hasOverlays: false, video: none, masked: &masked, withStack: false)
            guard var l = stack else { return img }
            l.stack.effects = Effects()
            for i in l.stack.keyframes.indices { l.stack.keyframes[i].look.effects = Effects() }
            l.stack.filter = nil
            l.stack.motionBlurOn = false
            return self.stackLayer(img, l, t: t, size: size, preview: false, hasOverlays: false, video: none, masked: &masked)
        }
        var source = CutMaskSource(slot: "\(live.clipID)|\(live.preview ? "preview" : "export")", key: key)
        source.now = { plain(p.source, srcT: p.srcT, heldT: p.heldT, at: t) }
        source.stillAt = cut.stillAt
        source.frame = cut.frame
        source.preview = live.preview
        guard let still else { return source }
        // (found in another frame while this one was missing: looked for again now)
        source.key = [AnyHashable(key), AnyHashable(true)]
        source.still = {
            let held = live.steps?.held(cut.stillAt) ?? cut.stillAt
            return plain(CIImage(video: still), srcT: live.retime.source(atLocal: held),
                         heldT: live.steps == nil ? nil : live.start + held, at: live.start + cut.stillAt)
        }
        return source
    }

    /// Overlays and captions on top, then the frame goes out.
    private func complete(_ request: FrameRequest, _ base: CIImage, t: Double, masked: Bool,
                          hasOverlays: Bool, preview: Bool, bare: Bool = false,
                          video: @escaping (UUID) -> (CIImage, CGAffineTransform)?) {
        autoreleasepool {
            guard let out = request.newFrame() else {
                request.failed(CompositionBuilder.err("Missing frame."))
                return
            }
            let size = request.size
            let frame = CGRect(origin: .zero, size: size)
            var image = base
            if hasOverlays {
                RenderProbe.shared.mark("layers")
                image = OverlayRenderer.shared.draw(on: image, at: t, size: size, behindOnly: masked ? false : nil,
                                                    preview: preview, hdr: Self.hdr, video: video)
            }
            RenderProbe.shared.mark("captions")
            // (captions behind the subject were already drawn under it, when this frame has a subject mask)
            for caps in CaptionStore.shared.all where !bare && !caps.isOff && !(masked && caps.style.behindSubject) {
                if let text = CaptionRenderer.shared.overlay(caps, at: t, canvas: size) {
                    image = text.composited(over: image).cropped(to: frame)
                }
            }
            RenderProbe.shared.mark("drawing")
            let drawStart = preview ? CFAbsoluteTimeGetCurrent() : 0
            context.render(image, to: out, bounds: frame, colorSpace: outSpace)
            // heavy effects' budget per frame (editor only, 1.5)
            if preview { HeavyFX.shared.frameDrawn(ms: (CFAbsoluteTimeGetCurrent() - drawStart) * 1000) }
            RenderProbe.shared.mark("waiting for the next frame")
            request.done(out)
        }
    }

    /// Smooth cut: optical-flow morph between the two shots (Apple's frame engine on the phone; a plain
    /// blend where it is missing, like the simulator, or in the lighter export).
    private func smoothCut(_ request: FrameRequest, from a: CIImage, to b: CIImage, phase: Double,
                           t: Double, light: Bool, preview: Bool, done: @escaping (CIImage) -> Void) {
        let size = request.size
        let frame = CGRect(origin: .zero, size: size)
        guard !light, let ba = request.newFrame(), let bb = request.newFrame() else {
            done(a.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: b,
                                                                      kCIInputTimeKey: phase]).cropped(to: frame))
            return
        }
        context.render(a, to: ba, bounds: frame, colorSpace: outSpace)
        context.render(b, to: bb, bounds: frame, colorSpace: outSpace)
        let work = SmoothFrames.workSize(source: size, render: size, preview: preview)
        SmoothFrames.shared.interpolate(cur: ba, next: bb, phase: phase, time: CMTime(seconds: t, preferredTimescale: 600),
                                        work: work, preview: preview) { img in
            done(img.cropped(to: frame))
        }
    }

    /// Motion blur along a slide or a zoom, from how fast the picture moves (a half-frame shutter).
    static func transitionBlur(_ img: CIImage, _ m: (dx: Double, dy: Double, zoom: Double), size: CGSize) -> CIImage {
        let frame = CGRect(origin: .zero, size: size)
        let shutter = 1.0 / 60
        var out = img
        let rx = m.dx * size.width * shutter, ry = m.dy * size.height * shutter
        let r = hypot(rx, ry)
        if r > 0.75 {
            out = out.clampedToExtent().applyingFilter("CIMotionBlur", parameters: [
                kCIInputRadiusKey: min(r, 140),
                kCIInputAngleKey: atan2(-ry, rx),       // Core Image is y-up
            ]).cropped(to: frame)
        }
        let z = abs(m.zoom) * shutter * hypot(size.width, size.height) / 2
        if z > 0.75 {
            out = out.clampedToExtent().applyingFilter("CIZoomBlur", parameters: [
                kCIInputCenterKey: CIVector(x: size.width / 2, y: size.height / 2),
                "inputAmount": min(z, 120),
            ]).cropped(to: frame)
        }
        return out
    }

    /// The picture with mirrored copies around it, so a clip zoomed out below full size still fills the frame.
    private static func mirrored(_ img: CIImage, _ r: CGRect) -> CIImage {
        let base = img.cropped(to: r)
        var out = base
        for i in -1...1 {
            for j in -1...1 where i != 0 || j != 0 {
                var t = CGAffineTransform.identity
                if i != 0 {
                    let edge = i < 0 ? r.minX : r.maxX
                    t = t.concatenating(CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: 2 * edge, ty: 0))
                }
                if j != 0 {
                    let edge = j < 0 ? r.minY : r.maxY
                    t = t.concatenating(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: 2 * edge))
                }
                out = base.transformed(by: t).composited(over: out)
            }
        }
        return out
    }

    /// A clip frame moved, scaled (around the center) and faded for a transition.
    private static func posed(_ img: CIImage, _ p: CutTransition.Pose, _ size: CGSize) -> CIImage {
        var out = p.scale < 0.999 ? mirrored(img, CGRect(origin: .zero, size: size)) : img
        if abs(p.dx) > 1e-4 || abs(p.dy) > 1e-4 || abs(p.scale - 1) > 1e-4 {
            let cx = size.width / 2, cy = size.height / 2
            out = out.transformed(by: CGAffineTransform(translationX: -cx, y: -cy)
                .concatenating(CGAffineTransform(scaleX: p.scale, y: p.scale))
                .concatenating(CGAffineTransform(translationX: cx + p.dx * size.width, y: cy - p.dy * size.height)))
        }
        if p.opacity < 0.999 {
            out = out.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: max(0, p.opacity))])
        }
        return out
    }

    /// One clip drawn on the full frame (black around it): color, placement, its own in / out animation,
    /// subject mask with the overlays behind the subject, and the frame effects.
    private func clipImage(_ p: Prepared, t: Double, size: CGSize, hasOverlays: Bool,
                           video: @escaping (UUID) -> (CIImage, CGAffineTransform)?, masked: inout Bool,
                           withStack: Bool = true) -> CIImage {
        let frame = CGRect(origin: .zero, size: size)
        let info = p.layer.info, state = p.state, srcT = p.srcT
        // disabled: its place on the timeline shows the background, nothing of the clip
        if info.off { return CIImage(color: StackStore.shared.background).cropped(to: frame) }
        #if os(macOS)
        // its file can't be read: black with its name, over the whole frame, on a higher track where the clip lies
        if let w = info.gone {
            guard info.over else { return MissingClip.card(w, size) }
            let high = 540.0, card = MissingClip.card(w, CGSize(width: Canvas.even(high * min(max(w.shape, 0.3), 4)), height: Int(high)))
            return Self.place(card, prefTransform: .identity, fill: state.fill, transform: p.look.transform, in: size)
                .composited(over: CIImage(color: .clear).cropped(to: frame)).cropped(to: frame)
        }
        #endif
        var look = p.look
        if info.preview && LookStore.shared.bypassEffects { look.effects = Effects() }
        // AutoZoom: from the clip's first frame to its last, on top of its own placement
        // (the AutoZoom panel shows the clip unzoomed while paused, with the two framings drawn over it)
        // the clip's own part (a transition may play its handles before and after it)
        // (Stop Motion / Slow Shutter: the held moment, so every move steps with the held frames)
        let local = (p.heldT ?? t) - info.start - info.lead
        let length = max(0.01, info.duration - info.lead - info.trail)
        let framing = info.preview && LookStore.shared.framingClip == info.clipID
        if let z = state.autoZoom, info.duration > 0.01, !framing {
            look.transform = z.apply(look.transform, at: min(max(local / length, 0), 1))
        }
        // Spin-That-Shit: a second of whole turns where the phrase was heard
        if let sp = state.spin { look.transform = sp.apply(look.transform, at: local) }
        // (a clip on a higher track that an app put on a point of the picture under it)
        if info.over, let pin = OverlayStore.shared.pinPath(info.clipID) {
            look.transform = pin.apply(look.transform, at: t, aspect: OverlayStore.shared.current.canvasAspect)
        }
        // Effects (they stack, iOS 1.5 13; each at its own step, in their order): Camera Shake moves the picture
        // like a shaken camera; off while comparing
        let fxs: [ClipFX] = (info.preview && LookStore.shared.bypassEffects) ? [] : state.fxs
        let shake: CameraShakeFX? = fxs.shake
        let unshaken = look.transform
        if let sh = shake { look.transform = FXRenderer.shaken(unshaken, sh, at: local, size: size) }
        // where the picture goes: placement, then the clip's own in / out animation (a custom mask goes the same way)
        let anim = state.anim.isNone ? nil : state.anim.pose(local: local, length: length)
        /// Placement and in / out animation at `u` clip seconds (the Slow Shutter's moments across its exposure).
        func motion(_ u: Double) -> (tr: ClipTransform, anim: (dx: Double, dy: Double, scale: Double, opacity: Double)?) {
            let l = u - info.lead
            var tr = state.look(atSource: info.retime.source(atLocal: u)).transform
            if let z = state.autoZoom, info.duration > 0.01, !framing { tr = z.apply(tr, at: min(max(l / length, 0), 1)) }
            if let sp = state.spin { tr = sp.apply(tr, at: l) }
            return (tr, state.anim.isNone ? nil : state.anim.pose(local: l, length: length))
        }
        let editingCrop = info.preview && LookStore.shared.cropEditClip == info.clipID
        let cropNow = state.crop(atSource: srcT)
        func geometry(_ img: CIImage, upright: Bool) -> CIImage { placed(img, upright: upright, look.transform) }
        func placed(_ img: CIImage, upright: Bool, _ tr: ClipTransform,
                    anim given: (dx: Double, dy: Double, scale: Double, opacity: Double)?? = nil) -> CIImage {
            let pose = given ?? anim
            var out = Self.place(img, prefTransform: upright ? .identity : info.transform, fill: state.fill,
                                 transform: editingCrop ? tr.flat : tr,
                                 stab: state.stab.map { $0.pose(at: srcT, between: p.between) },
                                 follow: state.track.map { $0.follow(at: srcT, between: p.between) },
                                 crop: upright ? nil : (cropNow ?? (editingCrop ? CropRect() : nil)),
                                 cropEditing: !upright && editingCrop,
                                 flip: cropNow.flipScale,
                                 desqueeze: state.desqueeze * info.pixelAspect,
                                 in: size)
            if let a = pose, abs(a.dx) > 1e-4 || abs(a.dy) > 1e-4 || abs(a.scale - 1) > 1e-4 {
                let cx = size.width / 2, cy = size.height / 2
                out = out.transformed(by: CGAffineTransform(translationX: -cx, y: -cy)
                    .concatenating(CGAffineTransform(scaleX: a.scale, y: a.scale))
                    .concatenating(CGAffineTransform(translationX: cx + a.dx * size.width, y: cy - a.dy * size.height)))
            }
            return out
        }
        // the filter after Adjust (off with the effects while comparing before / after)
        let filter: LookFilter? = (info.preview && LookStore.shared.bypassEffects) ? nil : state.filter
        // chroma key on the untouched source (its matte in black and white while the Mask panel shows it)
        let key = LookStore.shared.key(state.key, preview: info.preview)
        let showMatte = info.preview && key != nil && LookStore.shared.keyMatte == info.clipID
        let source = KeyRenderer.apply(p.source, key, showMatte: showMatte)
        var colored = showMatte ? source : LogGrade.apply(source, look.effects, filter, log: state.log)
        // Censor Blur: on the upright source (its areas live there), before the picture is placed
        for c in fxs.compactMap(\.censorRendered) where !showMatte {
            colored = Self.censorSource(colored, c, prefTransform: info.transform, at: srcT,
                                        file: info.media, preview: info.preview)
        }
        var image: CIImage
        if let sh = shake, sh.shutter > 1, sh.intensity > 0.001 {
            // the shake's own motion blur: the picture drawn at moments across the shutter and averaged
            let times = FXRenderer.shutterTimes(local, shutter: sh.shutter, preview: info.preview) { a, b in
                let p = FXRenderer.shaken(unshaken, sh, at: a, size: size)
                let q = FXRenderer.shaken(unshaken, sh, at: b, size: size)
                return FXRenderer.pixels(dx: q.x - p.x, dy: q.y - p.y, turn: q.rotation - p.rotation,
                                         zoom: q.scale - p.scale, size: size)
            }
            image = FXRenderer.average(times.map { u in
                placed(colored, upright: false, FXRenderer.shaken(unshaken, sh, at: u, size: size))
            })
        } else if let steps = info.steps, steps.open > 0.0001, !editingCrop {
            // Slow Shutter: the clip's own moves (keyframes, AutoZoom, in / out) smeared across the long exposure,
            // the picture placed at many moments of it and averaged (only when something moves)
            let held = (p.heldT ?? t) - info.start
            let times = steps.shutterTimes(held, count: FrameSteps.samples(preview: info.preview, saving: PowerSaver.on))
            let moves = times.map(motion)
            let still = moves.allSatisfy { $0.tr == moves[0].tr && $0.anim?.dx == moves[0].anim?.dx
                && $0.anim?.dy == moves[0].anim?.dy && $0.anim?.scale == moves[0].anim?.scale }
            image = still ? geometry(colored, upright: false)
                : FXRenderer.average(moves.map { placed(colored, upright: false, $0.tr, anim: .some($0.anim)) })
        } else {
            image = geometry(colored, upright: false)
        }
        // Drop Shadow: under the placed picture, so it follows the crop's (and the moving picture's) outline
        // Contact Shadow: the placed picture standing on its bottom edge (with a subject mask: the subject's own
        // bottom edge, cast on the background under it, below). Both shadows in their order.
        let contact: ContactShadowFX? = showMatte ? nil : fxs.first(.contactShadow)?.contactSettings
        for f in fxs where !showMatte {
            if f.kind == .dropShadow {
                image = FXRenderer.dropShadow(image, f.shadowSettings, scale: look.transform.scale, size: size)
            } else if f.kind == .contactShadow, state.mask == nil {
                image = FXRenderer.contactShadow(image, f.contactSettings, size: size)
            }
        }
        var opacity = look.opacity
        if let a = anim { opacity *= a.opacity }
        func faded(_ img: CIImage) -> CIImage {
            guard opacity < 0.999 else { return img }
            return img.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: max(0, opacity))])
        }
        // on a higher track nothing is behind it: the looks of the whole frame work on its colors carried out over the
        // canvas and are cut back to its own shape, then it fades
        let frameFX = FilterRenderer.effects(look.effects, filter)
        var shape: CIImage?
        if info.over {
            image = image.composited(over: CIImage(color: .clear).cropped(to: frame)).cropped(to: frame)
            if !showMatte, frameFX.hasCanvasFX || state.mask != nil || fxs.contains(where: { FXKind.wholeFrame.contains($0.kind) || $0.bokeh != nil }) {
                shape = LayerAlpha.matte(image, room: frame)
                image = LayerAlpha.bled(image, room: frame, reach: 4)
            }
        } else {
            let bg = CIImage(color: StackStore.shared.background).cropped(to: frame)
            if let mode = state.blend.filter, !showMatte {
                image = faded(image).applyingFilter(mode, parameters: [kCIInputBackgroundImageKey: bg]).cropped(to: frame)
            } else {
                image = faded(image).composited(over: bg).cropped(to: frame)
            }
        }

        // subject cut-out: background effects and overlays that go behind the subject
        if info.over, let m = state.mask, m.cutOut == true {
            // on a higher track only the subject stays: its shape is what is cut out in the end
            if let raw = subjectMask(m, p, at: t, canvasImage: image, frame: frame, geometry: geometry) {
                let mask = SubjectMasker.refine(raw, m, frame: frame)
                shape = (shape ?? CIImage(color: .white).cropped(to: frame))
                    .applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: mask]).cropped(to: frame)
            }
        } else if let m = state.mask, let raw = subjectMask(m, p, at: t, canvasImage: image, frame: frame, geometry: geometry) {
            let mask = SubjectMasker.refine(raw, m, frame: frame)
            var back = m.cutOut == true ? CIImage(color: StackStore.shared.background).cropped(to: frame) : SubjectMasker.background(image, m, frame: frame)
            if let c = contact, !m.invert, !p.forMask,
               let shadow = FXRenderer.contactShadowOnly(of: mask.applyingFilter("CIMaskToAlpha"), c, size: size) {
                back = shadow.composited(over: back).cropped(to: frame)
            }
            if hasOverlays {
                // (a clip inside a Stack: the Stack's own layers behind the subject go here too, under the Stack's layer)
                back = OverlayRenderer.shared.draw(on: back, at: t, size: size, behindOnly: true, preview: info.preview,
                                                   alsoUnder: StackStore.shared.layer(info.clipID)?.id, hdr: Self.hdr, video: video)
            }
            // captions set to go behind the subject: on the background, so the subject covers them
            for caps in CaptionStore.shared.all where !p.forMask && !info.over && caps.style.behindSubject && !caps.isOff {
                if let text = CaptionRenderer.shared.overlay(caps, at: t, canvas: size) {
                    back = text.composited(over: back).cropped(to: frame)
                }
            }
            image = image.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: back,
                                                                        kCIInputMaskImageKey: mask]).cropped(to: frame)
            masked = true
            if info.preview, LookStore.shared.outlineClip == info.clipID {
                image = SubjectMasker.outline(mask, on: image, frame: frame)
            }
        }
        image = EffectsRenderer.canvas(image, frameFX, size: size, frame: Int((t * 30).rounded()))
        // VHS Overlay: on the clip's finished picture, so its lines and screen text sit on the frame
        // Dadcam: on the finished picture too (the whole frame goes through the camcorder), Low Quality too (the toy
        // camera). Lens Blur and Helios: the finished picture through the lens (with Use subject: the subject stays
        // sharp). Gaussian Blur: the finished picture softened. Invert Color: its colors' negative. Wiggle: the finished
        // picture moved by its noise (seeded by the clip, so the preview and the export match). Paper Texture: the
        // flaws of real paper over it (its sheets drawn by lot from the clip too). All in their order.
        for (i, f) in fxs.enumerated() where !showMatte {
            // the tape's clock: when the clip was shot plus where in the file this frame is (trim and speed)
            if f.kind == .vhs {
                image = FXRenderer.vhs(image, f.vhsSettings, at: local, size: size,
                                       clock: RecordedDate.of(info.media)?.addingTimeInterval(srcT))
            }
            if f.kind == .dadcam { image = DadcamRenderer.render(image, f.dadcamSettings, at: local, size: size) }
            if f.kind == .lowQuality { image = LowQualityRenderer.render(image, f.lowQualitySettings, at: local, size: size) }
            if f.kind == .gaussianBlur {
                image = FXRenderer.gaussian(image, f.gaussianSettings, size: size)
                shape = shape.map { FXRenderer.gaussian($0, f.gaussianSettings, size: size) }
            }
            if f.kind == .invertColor { image = FXRenderer.invert(image, f.invertSettings) }
            if f.kind == .wiggle {
                image = WiggleRenderer.render(image, f.wiggleSettings, at: local, size: size, key: "clip \(info.clipID)",
                                              steps: info.steps, lead: info.lead)
                shape = shape.map { WiggleRenderer.render($0, f.wiggleSettings, at: local, size: size, key: "clip \(info.clipID)",
                                                          steps: info.steps, lead: info.lead) }
            }
            if f.kind == .paper {
                image = PaperRenderer.render(image, f.paperSettings, at: local, size: size, key: "clip \(info.clipID)",
                                             steps: info.steps, lead: info.lead)
            }
            if let b = f.bokeh {
                image = BokehRenderer.render(image, b, size: size, preview: info.preview, saving: PowerSaver.on,
                                             memo: "clip \(info.clipID) \(i)", at: t)
            }
        }
        if info.over {
            if let shape {
                image = image.applyingFilter("CIBlendWithMask", parameters: [
                    kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: frame), kCIInputMaskImageKey: shape]).cropped(to: frame)
            }
            return faded(image)
        }
        // the clip is in a Stack: the Stack's own layer on top (unless the caller puts it on after a transition)
        if withStack, let st = StackStore.shared.layer(info.clipID) {
            image = stackLayer(image, st, t: t, size: size, preview: info.preview, hasOverlays: hasOverlays, video: video,
                               masked: &masked)
        }
        return image
    }

    /// A Stack's layer on the finished picture of its clips (the canvas, after their transitions), like a clip of
    /// its own whose source is that picture: Adjust color and filter, placement with keyframes and AutoZoom over the
    /// whole Stack, stabilization and tracking of that picture, crop, in / out animation, opacity, subject mask
    /// (with what goes behind the subject), motion blur of its own moves, and its film effects.
    /// `transparent`: a Stack of layers only (iOS 1.5 24): its layers' picture on a see-through canvas, nothing
    /// under it (no background, no subject mask), the looks only where the layers are.
    func stackLayer(_ img: CIImage, _ l: StackStore.Layer, t: Double, size: CGSize, preview: Bool, hasOverlays: Bool,
                    video: @escaping (UUID) -> (CIImage, CGAffineTransform)?, masked: inout Bool,
                    transparent: Bool = false) -> CIImage {
        let frame = CGRect(origin: .zero, size: size)
        let s = l.stack
        // the Stack's own texts, pictures and videos: on its clips' picture, so its layer goes over them too
        // (the ones behind a clip's subject are already in, under that subject)
        var img = img
        if hasOverlays && !s.layerIDs.isEmpty {
            img = OverlayRenderer.shared.draw(on: img, at: t, size: size, behindOnly: masked ? false : nil, preview: preview,
                                              under: l.id, hdr: Self.hdr, video: video)
        }
        let bypass = preview && LookStore.shared.bypassEffects
        let local = t - l.start
        let length = max(l.duration, 0.01)
        var look = s.look(at: local)
        if bypass { look.effects = Effects() }
        let filter: LookFilter? = bypass ? nil : s.filter
        let framing = preview && LookStore.shared.framingClip == l.id
        let editingCrop = preview && LookStore.shared.cropEditClip == l.id
        func transform(at x: Double) -> ClipTransform {
            var tr = x == local ? look.transform : s.look(at: x).transform
            if let z = s.autoZoom, !framing { tr = z.apply(tr, at: min(max(x / length, 0), 1)) }
            if let trig = s.spinTrigger { tr = SpinPlan(trigger: trig).apply(tr, at: x) }
            return tr
        }
        // its effects (iOS 1.5 24), on the Stack's composed picture like on one clip; off while comparing
        let fxs: [ClipFX] = bypass ? [] : s.shownFXs
        let shake: CameraShakeFX? = fxs.shake.flatMap { $0.intensity > 0.001 ? $0 : nil }
        let unshaken = transform(at: local)
        let tr = shake.map { FXRenderer.shaken(unshaken, $0, at: local, size: size) } ?? unshaken
        let anim = s.anim.isNone ? nil : s.anim.pose(local: local, length: length)
        let cropNow = s.crop(at: local)
        func geometry(_ src: CIImage, _ given: ClipTransform? = nil) -> CIImage {
            let tr = given ?? tr
            var out = Self.place(src, prefTransform: .identity, fill: false, transform: editingCrop ? tr.flat : tr,
                                 stab: l.stab.map { $0.pose(at: local, between: true) },
                                 follow: l.track.map { $0.follow(at: local) },
                                 crop: cropNow ?? (editingCrop ? CropRect() : nil), cropEditing: editingCrop,
                                 flip: cropNow.flipScale, in: size)
            if let a = anim, abs(a.dx) > 1e-4 || abs(a.dy) > 1e-4 || abs(a.scale - 1) > 1e-4 {
                let cx = size.width / 2, cy = size.height / 2
                out = out.transformed(by: CGAffineTransform(translationX: -cx, y: -cy)
                    .concatenating(CGAffineTransform(scaleX: a.scale, y: a.scale))
                    .concatenating(CGAffineTransform(translationX: cx + a.dx * size.width, y: cy - a.dy * size.height)))
            }
            return out
        }
        let key = LookStore.shared.key(s.key, preview: preview)
        let showMatte = preview && key != nil && LookStore.shared.keyMatte == l.id
        let keyed = KeyRenderer.apply(img, key, showMatte: showMatte)
        let colored = showMatte ? keyed : LogGrade.apply(keyed, look.effects, filter, log: l.log)
        var image: CIImage
        if let sh = shake, sh.shutter > 1, !editingCrop {
            // Camera Shake's own motion blur: the picture placed at moments across the shutter and averaged
            let times = FXRenderer.shutterTimes(local, shutter: sh.shutter, preview: preview) { a, b in
                let p = FXRenderer.shaken(unshaken, sh, at: a, size: size)
                let q = FXRenderer.shaken(unshaken, sh, at: b, size: size)
                return FXRenderer.pixels(dx: q.x - p.x, dy: q.y - p.y, turn: q.rotation - p.rotation,
                                         zoom: q.scale - p.scale, size: size)
            }
            image = FXRenderer.average(times.map { geometry(colored, FXRenderer.shaken(unshaken, sh, at: $0, size: size)) })
        } else {
            image = geometry(colored)
        }
        // Drop Shadow and Contact Shadow under the placed picture (they show when it is zoomed out, cropped or
        // moving), in their order; Contact Shadow with a subject mask goes under the subject (below)
        let contact: ContactShadowFX? = showMatte ? nil : fxs.first(.contactShadow)?.contactSettings
        for f in fxs where !showMatte {
            if f.kind == .dropShadow {
                image = FXRenderer.dropShadow(image, f.shadowSettings, scale: tr.scale, size: size)
            } else if f.kind == .contactShadow, s.mask == nil {
                image = FXRenderer.contactShadow(image, f.contactSettings, size: size)
            }
        }
        var opacity = look.opacity
        if let a = anim { opacity *= a.opacity }
        if opacity < 0.999 {
            image = image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: max(0, opacity))])
        }
        if !transparent {
            let bg = CIImage(color: StackStore.shared.background).cropped(to: frame)
            image = image.composited(over: bg).cropped(to: frame)
        }
        // its own moves (keyframes, AutoZoom, in / out) smeared like a camera move
        if s.blurAmount > 0.001 {
            image = Self.transitionBlur(image, Self.stackMotion(s, transform: transform, local: local, length: length,
                                                               amount: s.blurAmount), size: size)
        }
        // subject cut-out of the Stack's picture: what goes behind the subject goes under it
        if let m = s.mask, !m.kind.painted, !transparent,
           let raw = HeavyFX.shared.playingMask("stack \(s.id) \(m.kind)", at: t, preview: preview, find: {
               SubjectMasker.shared.mask(for: image, frame: frame, kind: m.kind) }) {
            let mask = SubjectMasker.refine(raw, m, frame: frame)
            var back = SubjectMasker.background(image, m, frame: frame)
            if let c = contact, !m.invert,
               let shadow = FXRenderer.contactShadowOnly(of: mask.applyingFilter("CIMaskToAlpha"), c, size: size) {
                back = shadow.composited(over: back).cropped(to: frame)
            }
            if hasOverlays {
                back = OverlayRenderer.shared.draw(on: back, at: t, size: size, behindOnly: true, preview: preview, hdr: Self.hdr, video: video)
            }
            for caps in CaptionStore.shared.all where caps.style.behindSubject && !caps.isOff {
                if let text = CaptionRenderer.shared.overlay(caps, at: t, canvas: size) {
                    back = text.composited(over: back).cropped(to: frame)
                }
            }
            image = image.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: back,
                                                                        kCIInputMaskImageKey: mask]).cropped(to: frame)
            masked = true
            if preview, LookStore.shared.outlineClip == l.id { image = SubjectMasker.outline(mask, on: image, frame: frame) }
        }
        image = EffectsRenderer.canvas(image, FilterRenderer.effects(look.effects, filter), size: size, frame: Int((t * 30).rounded()))
        // the looks of the whole picture (VHS, Dadcam, Low Quality, Lens Blur, Helios), in their order
        if showMatte { return image }
        let looked = FXRenderer.frameLooks(image, fxs, at: local, size: size, preview: preview, memo: "stack \(l.id)", t: t)
        // only the looks made for whole pictures fill the see-through parts. Cutting the others to the layers' shape
        // took every soft edge and half opacity twice and cut a blur off at the old outline (audit 1.5.2)
        guard transparent, fxs.contains(where: \.fillsFrame) else { return looked }
        // layers only: the looks stay where the layers are, the rest stays see-through
        return looked.applyingFilter("CIBlendWithAlphaMask", parameters: [
            kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: frame),
            kCIInputMaskImageKey: image]).cropped(to: frame)
    }

    /// How fast a Stack's picture moves at Stack time `local` (canvas fractions and log zoom per second), for its
    /// motion blur. `amount` 0.5 = a half-frame shutter.
    static func stackMotion(_ s: ClipStack, transform: (Double) -> ClipTransform, local: Double, length: Double,
                            amount: Double) -> (dx: Double, dy: Double, zoom: Double) {
        let dt = 1.0 / 60
        var a0 = local - dt, a1 = local + dt
        switch s.blurDirection {
        case .both: break
        case .forward: a0 = local
        case .backward: a1 = local
        }
        let span = max(a1 - a0, 1e-6)
        let p = transform(min(max(a0, 0), length)), q = transform(min(max(a1, 0), length))
        func animPose(_ x: Double) -> (dx: Double, dy: Double, scale: Double) {
            guard !s.anim.isNone else { return (0, 0, 1) }
            let a = s.anim.pose(local: x, length: length)
            return (a.dx, a.dy, a.scale)
        }
        let ap = animPose(a0), aq = animPose(a1)
        let k = amount * 2 / span
        let dx = (q.x - p.x + aq.dx - ap.dx) * k
        let dy = (q.y - p.y + aq.dy - ap.dy) * k
        let zoom = (log(max(q.scale * aq.scale, 1e-6)) - log(max(p.scale * ap.scale, 1e-6))) * k
        return (dx, dy, zoom)
    }

    /// The clip's subject mask on the canvas. People and main subject are found on the finished canvas picture;
    /// custom picks and Magic Mask were painted on the upright source, so they are found there and the mask is placed
    /// like the picture.
    private func subjectMask(_ m: SubjectMask, _ p: Prepared, at t: Double, canvasImage: CIImage, frame: CGRect,
                             geometry: (CIImage, Bool) -> CIImage) -> CIImage? {
        guard m.kind.painted else {
            return HeavyFX.shared.playingMask("clip \(p.layer.info.clipID) \(m.kind)", at: t, preview: p.layer.info.preview && !p.forMask) {
                SubjectMasker.shared.mask(for: canvasImage, frame: frame, kind: m.kind)
            }
        }
        var src = p.source.oriented(Self.orientation(for: p.layer.info.transform))
        let e = src.extent
        src = src.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
        guard let found = SubjectMasker.shared.mask(for: src, frame: CGRect(origin: .zero, size: e.size), subject: m, at: p.srcT)
        else { return nil }
        let black = CIImage(color: .black).cropped(to: frame)
        return geometry(found, true).composited(over: black).cropped(to: frame)
    }

    /// Censor Blur on a clip's raw source frame: turned upright (where its areas are), censored, turned back the
    /// same way, so the placement that follows sees the same picture it always does.
    static func censorSource(_ raw: CIImage, _ c: CensorFX, prefTransform: CGAffineTransform, at s: Double,
                             file: String?, preview: Bool) -> CIImage {
        if c.coversWhole && !c.eyes { return FXRenderer.censored(raw, c) }
        let o = orientation(for: prefTransform)
        let turn = raw.orientationTransform(for: o)
        let turned = raw.extent.applying(turn)
        let toUpright = turn.concatenating(CGAffineTransform(translationX: -turned.minX, y: -turned.minY))
        let upright = raw.transformed(by: toUpright)
        let out = censorUpright(upright, c, at: s, file: file, preview: preview)
        return out.transformed(by: toUpright.inverted()).cropped(to: raw.extent)
    }

    /// Censor Blur on an upright picture whose extent starts at 0, 0 (a clip's turned source, a layer's picture).
    static func censorUpright(_ img: CIImage, _ c: CensorFX, at s: Double, file: String?, preview: Bool) -> CIImage {
        let size = img.extent.size
        guard size.width.isFinite, size.height.isFinite, size.width > 4, size.height > 4 else { return img }
        let bars = c.eyeBars(at: s, file: file, size: size)
        if c.coversWhole { return FXRenderer.eyeBars(FXRenderer.censored(img, c), bars, color: c.barColor) }
        let frame = CGRect(origin: .zero, size: size)
        let regions = c.regions(at: s, file: file, size: size)
        // the bar alone (Censor Bar) or nothing in sight: no squares or blur to make
        if regions.isEmpty && !c.people { return FXRenderer.eyeBars(img, bars, color: c.barColor) }
        let people = c.people ? SubjectMasker.shared.mask(for: img, frame: frame, kind: .person, accurate: !preview) : nil
        let covered = FXRenderer.censor(img, c, regions: regions, people: people, size: size)
        // Censor stripe: the bars on top (solid, over squares or blur alike)
        return FXRenderer.eyeBars(covered, bars, color: c.barColor)
    }

    /// Rotates the source upright, removes camera shake, fits or fills it into the frame, applies the clip's
    /// move / scale / rotate around the canvas center, then (if tracking) shifts so the subject stays put.
    /// The SwiftUI live preview uses the same math.
    static func place(_ input: CIImage, prefTransform: CGAffineTransform, fill: Bool, transform t: ClipTransform,
                      stab: StabPose? = nil,
                      follow: Follow? = nil,
                      crop: CropRect? = nil, cropEditing: Bool = false,
                      flip: (x: CGFloat, y: CGFloat) = (1, 1),
                      desqueeze: CGFloat = 1,
                      in size: CGSize) -> CIImage {
        var img = input.oriented(orientation(for: prefTransform))
        let e = img.extent
        img = img.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
        let w = e.width, h = e.height
        if let crop, !crop.keepsAll || cropEditing {
            let kept = cropped(img, crop, CGSize(width: w, height: h))
            // editing it: the whole picture stays faintly visible around the crop (its softness and corners show)
            img = cropEditing
                ? kept.composited(over: img.applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: 0.3, y: 0, z: 0, w: 0),
                    "inputGVector": CIVector(x: 0, y: 0.3, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: 0.3, w: 0)]))
                : kept
        }
        let p = placement(source: CGSize(width: w, height: h), fill: fill, transform: t, stab: stab, follow: follow,
                          flip: flip, desqueeze: desqueeze, in: size)
        if let stab { img = steadied(img, stab, CGSize(width: w, height: h)) }
        if let window = p.window {
            // a held subject: its picture fills the canvas, and that finished picture is what gets smaller, moved and turned
            img = img.transformed(by: p.place.concatenating(window.inverted())).cropped(to: CGRect(origin: .zero, size: size))
            if t.has3D { return turned(img, place: window, t, anchor: anchorInSource(size, t, flip: (1, 1)), in: size) }
            return img.transformed(by: window)
        }
        if t.has3D {
            return turned(img, place: p.place, t, anchor: anchorInSource(CGSize(width: w, height: h), t, flip: flip), in: size)
        }
        return img.transformed(by: p.place)
    }

    /// The upright picture (its corner at 0, 0) without the shake, inside its own frame.
    static func steadied(_ img: CIImage, _ stab: StabPose, _ size: CGSize) -> CIImage {
        if let warp = stab.warp { return SteadyRenderer.render(img, warp, size: size) }
        return img.transformed(by: stab.plain(size)).cropped(to: CGRect(origin: .zero, size: size))
    }

    /// The crop on the upright picture: outside the kept rectangle see-through, with a soft edge and rounded corners.
    static func cropped(_ img: CIImage, _ c: CropRect, _ size: CGSize) -> CIImage {
        let full = CGRect(origin: .zero, size: size)
        if c.kind != .rect {
            // an ellipse or a drawn curve (with its soft edge, maybe inverted)
            guard let mask = CropShapeMask.mask(c, size) else { return img }
            return img.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: full),
                                                                    kCIInputMaskImageKey: mask]).cropped(to: full)
        }
        let r = c.rect
        let keep = CGRect(x: r.minX * size.width, y: (1 - r.maxY) * size.height, width: r.width * size.width, height: r.height * size.height)
        let short = min(keep.width, keep.height)
        var mask = CIImage(color: .white).cropped(to: keep)
        if c.radius > 0.001, let gen = CIFilter(name: "CIRoundedRectangleGenerator") {
            gen.setValue(CIVector(cgRect: keep), forKey: "inputExtent")
            gen.setValue(c.radius * short / 2, forKey: "inputRadius")
            gen.setValue(CIColor.white, forKey: "inputColor")
            if let m = gen.outputImage { mask = m }
        }
        mask = mask.composited(over: CIImage(color: .black).cropped(to: full)).maskLevel
        if c.softness > 0.001 {
            // the soft edge grows inwards, so the outer line stays where the crop is
            let sigma = c.softness * Double(min(size.width, size.height)) * 0.04
            mask = mask.applyingFilter("CIMorphologyMinimum", parameters: [kCIInputRadiusKey: sigma * 1.6])
                .clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: full)
        }
        return img.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: full),
                                                                kCIInputMaskImageKey: mask]).cropped(to: full)
    }

    /// The two transforms of `place` (Core Image coordinates: y-up, source pixels -> output pixels).
    /// `stab` moves and zooms the upright source (it is then cropped to the source rect; the picture itself goes through
    /// `steadied`, exactly), `place` puts it on the canvas. `window`: only with a held subject (`Tracking.hold`), where the
    /// clip's own size, place and turn put the canvas its picture fills: outside of it nothing of the picture shows.
    static func placement(source: CGSize, fill: Bool, transform t: ClipTransform,
                          stab: StabPose?,
                          follow: Follow?,
                          flip: (x: CGFloat, y: CGFloat) = (1, 1),
                          desqueeze: CGFloat = 1,
                          in size: CGSize) -> (stab: CGAffineTransform, place: CGAffineTransform, window: CGAffineTransform?) {
        if let f = follow, f.hold != nil, f.fill, f.mode == .inPlace, stab == nil, !t.isIdentity {
            let still = placement(source: source, fill: fill, transform: ClipTransform(), stab: nil, follow: follow, flip: flip,
                                  desqueeze: desqueeze, in: size).place
            let window = placement(source: size, fill: false, transform: t, stab: nil, follow: nil, in: size).place
            return (.identity, still.concatenating(window), window)
        }
        let w = source.width, h = source.height
        // an anamorphic picture is fitted as wide as it really is (its pixels are squeezed `desqueeze` times)
        let d = max(desqueeze, 0.01)
        let sx = size.width / max(w * d, 1e-6), sy = size.height / max(h, 1e-6)
        let s = fill ? max(sx, sy) : min(sx, sy)
        // Core Image is y-up, so a clockwise turn on screen is a negative angle here.
        let bw: CGFloat = w * s * d, bh: CGFloat = h * s
        // stretch, scale and turn go around the anchor (the picture's middle unless it was moved)
        let m = CGAffineTransform(scaleX: s * d, y: s)
            .concatenating(CGAffineTransform(translationX: -bw / 2, y: -bh / 2))
            .concatenating(CGAffineTransform(scaleX: flip.x, y: flip.y))   // mirror around the picture's middle
            .concatenating(t.picture(bw, bh, yUp: true))
            .concatenating(CGAffineTransform(translationX: size.width / 2 + t.x * size.width,
                                             y: size.height / 2 - t.y * size.height))
        return (stab?.plain(source) ?? .identity, following(m, stab: stab, source: source, follow: follow, in: size), nil)
    }

    /// The anchor of a picture `source` (upright pixels) in its own pixels (y up), mirrored with the picture.
    static func anchorInSource(_ source: CGSize, _ t: ClipTransform, flip: (x: CGFloat, y: CGFloat)) -> CGPoint {
        CGPoint(x: source.width / 2 + CGFloat(t.anchorX) * source.width * flip.x,
                y: source.height / 2 - CGFloat(t.anchorY) * source.height * flip.y)
    }

    /// A picture placed by `place` (its pixels -> canvas, Core Image y up), then turned in 3D around the anchor
    /// (`Card3D`). The whole extent goes through one perspective map, so crops, masks and soft edges turn with it.
    /// The back of the card shows mirrored unless `hideBack`; a card reaching behind the camera is not drawn.
    static func turned(_ img: CIImage, place: CGAffineTransform, _ t: ClipTransform, anchor: CGPoint,
                       in size: CGSize) -> CIImage {
        let H = size.height
        func down(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: H - p.y) }
        let a = down(anchor.applying(place))
        guard let card = Card3D(t, anchor: a, canvas: size) else { return img.transformed(by: place) }
        if !card.front && t.hideBack { return CIImage.empty() }
        let e = img.extent
        guard e.width.isFinite, e.height.isFinite, e.width > 0, e.height > 0 else { return img.transformed(by: place) }
        let corners = [CGPoint(x: e.minX, y: e.maxY), CGPoint(x: e.maxX, y: e.maxY),
                       CGPoint(x: e.maxX, y: e.minY), CGPoint(x: e.minX, y: e.minY)].map { down($0.applying(place)) }
        guard card.visible(corners) else { return CIImage.empty() }
        let q = corners.map { down(card.apply($0)) }
        return img.applyingFilter("CIPerspectiveTransform", parameters: [
            "inputTopLeft": CIVector(cgPoint: q[0]), "inputTopRight": CIVector(cgPoint: q[1]),
            "inputBottomRight": CIVector(cgPoint: q[2]), "inputBottomLeft": CIVector(cgPoint: q[3])])
    }

    /// Stabilization and tracking on top of a placement `m` (source pixels -> canvas), for a video overlay
    /// copied from a clip: the same math as for the clip.
    static func motion(_ m: CGAffineTransform, source: CGSize, stab: StabPose?,
                       follow: Follow?,
                       in size: CGSize) -> (stab: CGAffineTransform, place: CGAffineTransform) {
        (stab?.plain(source) ?? .identity, following(m, stab: stab, source: source, follow: follow, in: size))
    }

    /// Tracking: shifts placement `m` so the subject stays centered or where it was picked (with no borders, zooms
    /// so the picture always covers the canvas; with retain size, zooms so the subject keeps its size).
    private static func following(_ placed: CGAffineTransform, stab: StabPose?, source: CGSize,
                                  follow: Follow?,
                                  in size: CGSize) -> CGAffineTransform {
        let w = source.width, h = source.height
        var m = placed
        if let f = follow, f.mode != .off {
            func onCanvas(_ u: Double, _ v: Double) -> CGPoint {
                let p = CGPoint(x: u * w, y: (1 - v) * h)
                return (stab?.moved(p, source) ?? p).applying(m)
            }
            let now = onCanvas(f.now.x, f.now.y)
            var target = f.mode == .center ? CGPoint(x: size.width / 2, y: size.height / 2) : onCanvas(f.start.x, f.start.y)
            var held: CGFloat?
            if let hold = f.hold, f.fill, f.mode == .inPlace, stab == nil {
                // it stands still through the whole clip: the smallest zoom that hides the edges wherever it goes in the
                // footage, and the place nearest to where it was picked that this zoom allows
                let r = CGRect(x: 0, y: 0, width: w, height: h).applying(m)
                let ways = [onCanvas(hold.low.x, hold.low.y), onCanvas(hold.high.x, hold.low.y),
                            onCanvas(hold.low.x, hold.high.y), onCanvas(hold.high.x, hold.high.y)]
                let x0 = ways.map(\.x).min()!, x1 = ways.map(\.x).max()!, y0 = ways.map(\.y).min()!, y1 = ways.map(\.y).max()!
                let need = max(size.width / max(r.width - (x1 - x0), 1e-6), size.height / max(r.height - (y1 - y0), 1e-6))
                let cover = max(size.width / max(r.width, 1e-6), size.height / max(r.height, 1e-6), 1)
                // (up to 3x on top of filling the canvas, past that the edges stop it)
                let k = min(max(need, cover), cover * 3)
                func place(_ want: CGFloat, _ from: CGFloat, _ to: CGFloat) -> CGFloat { from <= to ? min(max(want, from), to) : (from + to) / 2 }
                target = CGPoint(x: place(target.x, size.width - k * (r.maxX - x1), k * (x0 - r.minX)),
                                 y: place(target.y, size.height - k * (r.maxY - y1), k * (y0 - r.minY)))
                held = k
            }
            m = m.concatenating(CGAffineTransform(translationX: target.x - now.x, y: target.y - now.y))

            if f.grow > 0 {
                // retain size: the picture covers the canvas on the reference frame, then zooms around the subject
                // exactly as much as it shrank or grew since (zooming out shows borders), so its size stays and it
                // stays centered / where it was picked (no edge clamp: that would push it off its spot)
                let r = CGRect(x: 0, y: 0, width: w, height: h).applying(m)
                let cover = max(size.width / max(r.width, 1e-6), size.height / max(r.height, 1e-6))
                let k = max(cover, 1) * CGFloat(f.grow)
                if abs(k - 1) > 0.0001 {
                    m = m.concatenating(CGAffineTransform(translationX: -target.x, y: -target.y))
                        .concatenating(CGAffineTransform(scaleX: k, y: k))
                        .concatenating(CGAffineTransform(translationX: target.x, y: target.y))
                }
            } else if f.fill {
                // no borders: grow the picture until it covers the canvas, then keep its edges outside
                let cx = size.width / 2, cy = size.height / 2
                var r = CGRect(x: 0, y: 0, width: w, height: h).applying(m)
                let cover = max(size.width / max(r.width, 1e-6), size.height / max(r.height, 1e-6))
                // zoom enough that the subject can stay where it is held over the whole clip
                // without an edge showing (up to 3x; past that the edges stop it instead)
                let sx = min(f.span.x, 0.33), sy = min(f.span.y, 0.33)
                let need = max(size.width / max(r.width * (1 - 2 * sx), 1e-6),
                               size.height / max(r.height * (1 - 2 * sy), 1e-6))
                let k: CGFloat = held ?? max(cover, need, 1), at = held == nil ? CGPoint(x: cx, y: cy) : target
                if k > 1.0001 {
                    m = m.concatenating(CGAffineTransform(translationX: -at.x, y: -at.y))
                        .concatenating(CGAffineTransform(scaleX: k, y: k))
                        .concatenating(CGAffineTransform(translationX: at.x, y: at.y))
                    r = CGRect(x: 0, y: 0, width: w, height: h).applying(m)
                }
                var dx: CGFloat = 0, dy: CGFloat = 0
                if r.minX > 0 { dx = -r.minX } else if r.maxX < size.width { dx = size.width - r.maxX }
                if r.minY > 0 { dy = -r.minY } else if r.maxY < size.height { dy = size.height - r.maxY }
                m = m.concatenating(CGAffineTransform(translationX: dx, y: dy))
            }
        }
        return m
    }

    static func orientation(for t: CGAffineTransform) -> CGImagePropertyOrientation {
        let deg = atan2(t.b, t.a) * 180 / .pi
        switch deg {
        case 45..<135: return .right
        case -135 ..< -45: return .left
        case 135...180, -180 ..< -135: return .down
        default: return .up
        }
    }
}

/// The masks of the ellipse and curve crops, on a picture of `size` pixels (Core Image, y-up). White keeps.
enum CropShapeMask {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var curves: [String: CIImage] = [:]

    static func mask(_ c: CropRect, _ size: CGSize) -> CIImage? {
        let full = CGRect(origin: .zero, size: size)
        guard size.width > 1, size.height > 1 else { return nil }
        var m: CIImage?
        switch c.kind {
        case .rect: return nil
        case .ellipse: m = ellipse(c.ellipse(aspect: Double(size.width / size.height)), feather: c.feather, size)
        case .curve: m = curve(c.points, choppy: c.choppy, feather: c.feather, size)
        }
        guard var mask = m else { return nil }
        mask = mask.composited(over: CIImage(color: .black)).cropped(to: full)
        if c.invert { mask = mask.applyingFilter("CIColorInvert").cropped(to: full) }
        return mask
    }

    /// A radial gradient (soft band inside the edge), stretched into the ellipse.
    private static func ellipse(_ e: CropEllipse, feather: Double, _ size: CGSize) -> CIImage? {
        guard let g = CIFilter(name: "CIRadialGradient") else { return nil }
        let band = max(0.006, min(feather, 1) * 0.7)
        g.setValue(CIVector(x: 0, y: 0), forKey: "inputCenter")
        g.setValue(100 * (1 - band), forKey: "inputRadius0")
        g.setValue(100, forKey: "inputRadius1")
        g.setValue(CIColor.white, forKey: "inputColor0")
        g.setValue(CIColor.black, forKey: "inputColor1")
        guard let out = g.outputImage else { return nil }
        let rx = max(0.001, e.rx) * size.width / 100, ry = max(0.001, e.ry) * size.height / 100
        return out.maskLevel.transformed(by: CGAffineTransform(scaleX: rx, y: ry)
            .concatenating(CGAffineTransform(translationX: e.cx * size.width, y: (1 - e.cy) * size.height)))
    }

    /// The curve filled white on black (drawn once at up to 1024 px and kept), blurred for a soft edge.
    private static func curve(_ pts: [CropPoint], choppy: Bool, feather: Double, _ size: CGSize) -> CIImage? {
        guard pts.count >= 3 else { return nil }
        let key = "\(pts.hashValue)|\(choppy)|\(Int(size.width))x\(Int(size.height))|\(Int(feather * 1000))"
        lock.lock()
        if let hit = curves[key] { lock.unlock(); return hit }
        lock.unlock()
        let s: CGFloat = min(1, 1024 / max(size.width, size.height))
        let w = max(2, Int(size.width * s)), h = max(2, Int(size.height * s))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        // the context is y-up: a point's y from the top becomes (1 - y) from the bottom
        let line = pts.map { CGPoint(x: $0.x * Double(w), y: (1 - $0.y) * Double(h)) }
        ctx.addPath(CropCurve.path(line, choppy: choppy))
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fillPath()
        guard let cg = ctx.makeImage() else { return nil }
        let full = CGRect(origin: .zero, size: size)
        var img = CIImage(cgImage: cg).maskGray.transformed(by: CGAffineTransform(scaleX: size.width / CGFloat(w), y: size.height / CGFloat(h)))
        if feather > 0.001 {
            let sigma = feather * Double(min(size.width, size.height)) * 0.05
            img = img.clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: full)
        }
        lock.lock()
        if curves.count > 8 { curves.removeAll() }
        curves[key] = img
        lock.unlock()
        return img
    }
}

extension CIImage {
    /// A video frame from the composition, read as Rec. 709 (see `FrameCompositor.videoSpace`), or as HLG when it
    /// is a half-float frame of an HDR export (`FrameCompositor.space(of:)`).
    convenience init(video pb: CVPixelBuffer) {
        self.init(cvPixelBuffer: pb, options: [.colorSpace: FrameCompositor.space(of: pb)])
    }
}

/// The compositor of an HDR export.
final class HDRFrameCompositor: FrameCompositor, @unchecked Sendable {
    override class var hdr: Bool { true }
}

/// The compositor of a project with 10-bit log footage (`CameraVideo.deep`).
final class DeepFrameCompositor: FrameCompositor, @unchecked Sendable {
    override class var deep: Bool { true }
}

/// What the renderer did last (timeline time and step), so a stuck export can say where it stopped.
final class RenderProbe: @unchecked Sendable {
    static let shared = RenderProbe()
    private let lock = NSLock()
    private var time = 0.0
    private var step = "start"

    var last: (time: Double, step: String) { lock.lock(); defer { lock.unlock() }; return (time, step) }

    func reset() { mark(0, "start") }

    func mark(_ t: Double, _ s: String) {
        lock.lock(); time = t; step = s; lock.unlock()
    }

    func mark(_ s: String) {
        lock.lock(); step = s; lock.unlock()
    }
}
