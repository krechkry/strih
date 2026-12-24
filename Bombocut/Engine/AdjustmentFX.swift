import CoreImage
import CoreVideo
import Vision

// iOS 1.5.2 28 (Krystof 2026-12-22): what an adjustment layer does on top of its color, filter and whole frame
// looks. Its area (a drawn rectangle or ellipse, or the people / main subject found in the frame under it),
// Censor on the finished frame under it (faces and eyes found in that frame as it plays) and Stop Motion / Slow
// Shutter holding the finished frame under it.

extension OverlayRenderer {
    /// White where the adjustment layer works (its area at timeline time t, soft edged, inverted when set), nil
    /// when it works on the whole frame. `under`: the frame under the layer (where people and the main subject are
    /// found).
    func areaMask(_ o: Overlay, under: CIImage, at t: Double, size: CGSize, preview: Bool) -> CIImage? {
        guard o.isAdjustment, let area = o.area else { return nil }
        let frame = CGRect(origin: .zero, size: size)
        if area.shape.drawn {
            return Self.drawnMask(area, OverlayStore.shared.shown(o, at: t), size: size)
        }
        let m = area.subjectMask
        let black = CIImage(color: .black).cropped(to: frame)
        // nothing found in this frame: the area is empty (inverted: everything)
        guard let raw = HeavyFX.shared.playingMask("area \(o.id) \(m.kind)", at: t, preview: preview, find: {
            SubjectMasker.shared.mask(for: under, frame: frame, kind: m.kind, accurate: !preview) }) else {
            return area.invert ? CIImage(color: .white).cropped(to: frame).maskLevel : black
        }
        return SubjectMasker.refine(raw.composited(over: black).cropped(to: frame), m, frame: frame)
    }

    /// A drawn area (rectangle or ellipse) as a mask on a canvas of `size` pixels, for the layer's placement `t`
    /// as shown (keyframes and Track applied): white inside, its edge soft, inverted when set.
    static func drawnMask(_ area: AdjustArea, _ t: ClipTransform, size: CGSize) -> CIImage {
        let frame = CGRect(origin: .zero, size: size)
        let black = CIImage(color: .black).cropped(to: frame)
        let b = AdjustArea.box(t, size: size)
        var m = black
        if b.width >= 1, b.height >= 1 {
            let shape = FXRenderer.shape(CGRect(x: -b.width / 2, y: -b.height / 2, width: b.width, height: b.height),
                                         ellipse: area.shape == .ellipse, soft: area.softness(size))
                .transformed(by: CGAffineTransform(rotationAngle: b.angle)
                    .concatenating(CGAffineTransform(translationX: b.center.x, y: b.center.y)))
            m = shape.composited(over: black).cropped(to: frame)
        }
        if area.invert { m = m.applyingFilter("CIColorInvert").cropped(to: frame) }
        return m
    }
}

// MARK: Censor on the finished frame

/// Censor Blur and Censor Bar on an adjustment layer: the faces and eyes are looked for in each finished frame under
/// the layer (Vision, on the phone), not in a clip file ahead of time. Each frame's sightings are kept for a moment
/// (`CensorSight.merged`), so a face the detector misses for a frame stays covered; looking at the same frame
/// again (paused, redrawn) reuses what was found.
final class LiveCensor: @unchecked Sendable {
    static let shared = LiveCensor()
    private let lock = NSLock()
    /// By layer (and preview / export): recent frames' sightings, by their time.
    private var seen: [String: [(t: Double, sight: CensorSight)]] = [:]

    func reset() {
        lock.lock(); seen.removeAll(); lock.unlock()
    }

    /// The faces and eyes in `img` (upright, extent from 0, 0, `size` pixels) at `t` seconds into the layer, with
    /// the ones just seen before.
    func sight(_ img: CIImage, _ c: CensorFX, key: String, at t: Double, size: CGSize) -> CensorSight {
        let faces = c.looksForFaces, eyes = c.looksForEyes
        guard faces || eyes else { return CensorSight() }
        let k = "\(key)|\(faces)|\(eyes)"
        lock.lock()
        let list = seen[k] ?? []
        lock.unlock()
        let now: CensorSight
        if let hit = list.first(where: { abs($0.t - t) < 0.5 / 30 }) {
            now = hit.sight
        } else {
            let frame = CGRect(origin: .zero, size: size)
            guard let (buf, handler) = SubjectMasker.shared.analysable(img, frame: frame, detail: 720) else { return CensorSight() }
            let s = CensorAnalysis.sight(handler, size: CGSize(width: CVPixelBufferGetWidth(buf), height: CVPixelBufferGetHeight(buf)),
                                         faces: faces, eyes: eyes, at: t)
            now = s
            lock.lock()
            var l = seen[k] ?? []
            l.removeAll { abs($0.t - t) > 2 }   // a jump elsewhere: what was seen there doesn't count here
            l.append((t, s))
            if l.count > 24 { l.removeFirst(l.count - 24) }
            seen[k] = l
            lock.unlock()
        }
        return CensorSight.merged(now, at: t, recent: list.filter { abs($0.t - t) >= 0.5 / 30 })
    }

    /// The censor on a finished frame (upright, extent from 0, 0): the whole of it, or its drawn area, the faces,
    /// the people and the eyes in it, then the bars over the eyes.
    func apply(_ img: CIImage, _ c: CensorFX, key: String, at t: Double, size: CGSize, preview: Bool) -> CIImage {
        guard size.width > 4, size.height > 4, !c.coversNothing else { return img }
        let frame = CGRect(origin: .zero, size: size)
        let s = sight(img, c, key: key, at: t, size: size)
        let bars = c.liveBars(s, size: size)
        if c.coversWhole { return FXRenderer.eyeBars(FXRenderer.censored(img, c), bars, color: c.barColor) }
        let regions = c.liveRegions(s, size: size)
        if regions.isEmpty && !c.people { return FXRenderer.eyeBars(img, bars, color: c.barColor) }
        let people = c.people ? SubjectMasker.shared.mask(for: img, frame: frame, kind: .person, accurate: !preview) : nil
        let covered = FXRenderer.censor(img, c, regions: regions, people: people, size: size)
        return FXRenderer.eyeBars(covered, bars, color: c.barColor)
    }
}

// MARK: Stop Motion and Slow Shutter on the finished frame

/// Stop Motion and Slow Shutter on an adjustment layer hold the whole finished frame under it. A frame can only
/// show what plays at its own moment, so the held picture is kept from the frame that starts each step (kept in
/// memory, on the GPU) and shown for the rest of the step. Slow Shutter's long exposure is the frames just before
/// the step starts averaged (the shutter closes as the step begins), so it needs nothing from the future.
/// The export and the playing preview go frame by frame, so both show the same; paused in the middle of a step the
/// preview shows the step's frame when it saw the step start, else the frame there.
final class FrameHold: @unchecked Sendable {
    static let shared = FrameHold()
    private let lock = NSLock()
    // the compositor's own working spaces (HLG in an HDR export): rendered in Core Image's usual, linear one, every
    // Adjust, filter, fade and negative under the layer came out in other colors for as long as the layer ran, and
    // an HDR export darker (audit 1.5.2)
    private let ctx = CIContext(options: [.workingColorSpace: FrameCompositor.videoSpace, .cacheIntermediates: false])
    private static let hdrCtx = CIContext(options: [.workingColorSpace: FrameCompositor.hlgSpace,
                                                    .workingFormat: CIFormat.RGBAh, .cacheIntermediates: false])
    private var pool: CVPixelBufferPool?
    private var poolSize = CGSize.zero
    private var poolHDR = false

    private struct Held {
        var frame: Int        // the frame (since the layer starts) the picture was taken at
        var image: CIImage
    }
    private struct State {
        var held: [Int: Held] = [:]            // by step
        var exposure: [Int: (image: CIImage, frames: Set<Int>)] = [:]   // Slow Shutter, by the step it is for
    }
    private var states: [String: State] = [:]

    /// Something changed in the project: pictures kept from before may be out of date.
    func reset() {
        lock.lock(); states.removeAll(); lock.unlock()
    }

    /// The picture shown at `local` seconds into the layer for the frame `under` there.
    func held(_ under: CIImage, key: String, local: Double, steps: FrameSteps, size: CGSize, hdr: Bool = false) -> CIImage {
        let f = Int((local * 30).rounded())
        let k = steps.index(local)
        lock.lock()
        var st = states[key] ?? State()
        lock.unlock()
        defer {
            // only the steps around this one stay in memory
            st.held = st.held.filter { abs($0.key - k) <= 1 }
            st.exposure = st.exposure.filter { $0.key == k || $0.key == k + 1 }
            lock.lock(); states[key] = st; lock.unlock()
        }
        // Slow Shutter: a frame in the open shutter before the next step adds to its exposure
        if steps.open > 0.0001 {
            let next = k + 1
            let opens = steps.start(next) - steps.open
            if local >= opens - 0.5 / 30, local < steps.start(next) - 1e-6 {
                var e = st.exposure[next]
                if e == nil {
                    if let img = keep(under, size, hdr) { st.exposure[next] = (img, [f]) }
                } else if !e!.frames.contains(f) {
                    let n = CGFloat(e!.frames.count + 1)
                    if let img = keep(Self.mix(e!.image, under, 1 / n, size), size, hdr) {
                        e!.image = img
                        e!.frames.insert(f)
                        st.exposure[next] = e
                    }
                }
            }
        }
        // the step's picture: kept from its earliest frame seen (a frame earlier in the step replaces a later one)
        if let h = st.held[k], h.frame <= f { return h.image }
        var picture = under
        if let e = st.exposure[k] {
            picture = Self.mix(e.image, under, 1 / CGFloat(e.frames.count + 1), size)
        }
        guard let img = keep(picture, size, hdr) else { return picture }
        st.held[k] = Held(frame: f, image: img)
        return img
    }

    /// `a` and `b` mixed, `k` of `b`.
    private static func mix(_ a: CIImage, _ b: CIImage, _ k: CGFloat, _ size: CGSize) -> CIImage {
        a.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: b, kCIInputTimeKey: min(max(k, 0), 1)])
            .cropped(to: CGRect(origin: .zero, size: size))
    }

    /// The picture rendered into memory of its own (the frame's own pixels go back to the video engine).
    private func keep(_ img: CIImage, _ size: CGSize, _ hdr: Bool) -> CIImage? {
        let w = Int(size.width.rounded()), h = Int(size.height.rounded())
        guard w > 0, h > 0, let buf = buffer(w, h, hdr) else { return nil }
        let space = hdr ? FrameCompositor.hlgSpace : FrameCompositor.videoSpace
        (hdr ? Self.hdrCtx : ctx).render(img.cropped(to: CGRect(x: 0, y: 0, width: w, height: h)), to: buf,
                   bounds: CGRect(x: 0, y: 0, width: w, height: h), colorSpace: space)
        return CIImage(cvPixelBuffer: buf, options: [.colorSpace: space])
    }

    private func buffer(_ w: Int, _ h: Int, _ hdr: Bool) -> CVPixelBuffer? {
        lock.lock()
        defer { lock.unlock() }
        if pool == nil || poolSize != CGSize(width: w, height: h) || poolHDR != hdr {
            let attrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: hdr ? kCVPixelFormatType_64RGBAHalf : kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: w,
                kCVPixelBufferHeightKey as String: h,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
                kCVPixelBufferMetalCompatibilityKey as String: true,
            ]
            var p: CVPixelBufferPool?
            CVPixelBufferPoolCreate(nil, nil, attrs as CFDictionary, &p)
            pool = p
            poolSize = CGSize(width: w, height: h)
            poolHDR = hdr
        }
        guard let pool else { return nil }
        var out: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out)
        return out
    }
}
