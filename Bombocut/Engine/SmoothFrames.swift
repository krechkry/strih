import AVFoundation
import CoreImage
import QuartzCore
import VideoToolbox

/// Apple's machine-learning frame engine (iOS 26+, real devices): invents in-between frames for smooth slow
/// motion and adds real motion blur from the movement between frames. Falls back to simple frame blending.
final class SmoothFrames: @unchecked Sendable {
    static let shared = SmoothFrames()

    private let ctx = CIContext(options: [.cacheIntermediates: false])
    // each frame's temporary objects are released right after it (a long export otherwise keeps every
    // frame's leftovers until the queue goes idle, which is never, and iOS ends the app)
    private let queue = DispatchQueue(label: "bombocut.smoothframes", autoreleaseFrequency: .workItem)
    private var sessions: [String: AnyObject] = [:]
    /// At most a few frames wait for the engine at once: each holds full source frames, and an export
    /// asking faster than the engine works would otherwise pile them up until the memory runs out.
    private let inFlight = DispatchSemaphore(value: 3)
    private let onQueue = DispatchSpecificKey<Bool>()

    /// Takes a slot (waits while the engine is busy). Never waits on the engine's own queue: a transition
    /// asks for its second clip from inside the first one's completion.
    private func acquire() -> Bool {
        if DispatchQueue.getSpecific(key: onQueue) == true { return false }
        inFlight.wait()
        return true
    }

    private init() {
        queue.setSpecific(key: onQueue, value: true)
    }

    /// Editor playback size (fraction of the output): steps down when the engine can't keep up with
    /// ~30 fps on this phone, steps back up when there is room. Export always uses full size.
    private let scaleLock = NSLock()
    private var scaleStep = 0
    private static let previewSteps: [CGFloat] = [0.6, 0.45, 0.33]
    private var slowAvg = 0.0
    var previewScale: CGFloat {
        // (on a Mac a smaller picture takes the engine just as long, and each new size half a second to a second and a
        // half before its first frame: playback has its own way there, see `quick`)
        if Self.hasQuick { return 1 }
        scaleLock.lock()
        defer { scaleLock.unlock() }
        return Self.previewSteps[scaleStep]
    }

    private func measured(_ seconds: Double, preview: Bool) {
        guard preview else { return }
        scaleLock.lock()
        defer { scaleLock.unlock() }
        slowAvg = slowAvg * 0.8 + seconds * 0.2
        if slowAvg > 0.038 && scaleStep < Self.previewSteps.count - 1 {
            scaleStep += 1
            slowAvg = 0.025
        } else if slowAvg < 0.014 && scaleStep > 0 {
            scaleStep -= 1
            slowAvg = 0.025
        }
    }

    /// Size the frame engine works at: the source fitted to the output (export) or to 60 % of it (editor
    /// playback, so it keeps up frame by frame). Never larger than the source. Even sizes only.
    static func workSize(source: CGSize, render: CGSize, preview: Bool) -> CGSize {
        let k = preview ? shared.previewScale : 1.0
        let fit = min(1, max(render.width, render.height) * k / max(source.width, source.height, 1))
        func even(_ v: CGFloat) -> CGFloat { max(64, (v * fit / 2).rounded() * 2) }
        return CGSize(width: even(source.width), height: even(source.height))
    }

    // MARK: A preview that moves (the Mac)

    /// Whether the preview draws with `QuickMotion` while it plays or is scrubbed. The iPhone doesn't yet. A Mac without
    /// Apple's engine (before macOS 26) blends frames in the export, which plays as it is: the preview shows the same.
    static let hasQuick: Bool = {
        #if os(macOS)
        guard #available(macOS 26.0, *), VTMotionBlurConfiguration.isSupported, VTFrameRateConversionConfiguration.isSupported else { return false }
        return QuickMotion.shared != nil
        #else
        return false
        #endif
    }()

    /// The preview was told an exact picture, which its quick one stood in for, can be drawn now (any thread). Without
    /// anybody listening a still preview waits for the engine.
    var ready: (() -> Void)? {
        get { scaleLock.withLock { whenReady } }
        set { scaleLock.withLock { whenReady = newValue } }
    }
    private var whenReady: (() -> Void)?
    private var drewQuick = false
    /// The engine runs already for these ("blur|1920x1080"), or is being started.
    private var going: Set<String> = [], starting: Set<String> = []

    /// Whether quick pictures were drawn since the last time somebody asked.
    func tookQuick() -> Bool { scaleLock.withLock { defer { drewQuick = false }; return drewQuick } }

    /// The quick picture, when it is the preview's turn for one: it moves, or the engine for the still one isn't
    /// running yet (it is started meanwhile and `ready` told).
    private func quick(_ kind: String, _ work: CGSize, preview: Bool, _ draw: (QuickMotion) -> CIImage?) -> CIImage? {
        guard preview, Self.hasQuick, let q = QuickMotion.shared else { return nil }
        let key = "\(kind)|\(Int(work.width))x\(Int(work.height))"
        if !HeavyFX.shared.isPlaying {
            let wait = scaleLock.withLock { () -> Bool? in
                guard whenReady != nil, !going.contains(key) else { return nil }
                return !starting.insert(key).inserted
            }
            guard let wait else { return nil }
            if !wait { start(kind, key, work) }
        }
        guard let i = draw(q) else { return nil }
        scaleLock.withLock { drewQuick = true }
        return i
    }

    /// Starts the engine for a size away from the pictures being drawn, its first frame included (it is the slow one).
    private func start(_ kind: String, _ key: String, _ work: CGSize) {
        #if !targetEnvironment(simulator)
        guard #available(iOS 26.0, macOS 26.0, *) else { return }
        DispatchQueue.global(qos: .utility).async {
            let w = Int(work.width), h = Int(work.height)
            let s = (kind == "blur" ? Self.blurSetup(w, h) : Self.betweenSetup(w, h)).flatMap { Session(config: $0, width: w, height: h) }
            if let s { autoreleasepool { self.first(kind, s) } }
            self.queue.async {
                if let s, self.sessions[key] == nil { self.keep(s, key, kind) }
                let tell = self.scaleLock.withLock { () -> (() -> Void)? in
                    self.starting.remove(key)
                    self.going.insert(key)   // (it couldn't start: the still picture is the one without it, as always)
                    return self.whenReady
                }
                tell?()
            }
        }
        #endif
    }

    // MARK: Smooth slow motion

    /// A frame `phase` (0...1) of the way from `cur` to `next`.
    func interpolate(cur: CVPixelBuffer, next: CVPixelBuffer, phase: Double, time: CMTime, work: CGSize,
                     preview: Bool = false, completion: @escaping (CIImage) -> Void) {
        if let i = quick("frc", work, preview: preview, { $0.between(cur: cur, next: next, phase: phase, work: work) }) { completion(i); return }
        #if !targetEnvironment(simulator)
        // (macOS 15 has the class but not this question, asking it there ends the app)
        if #available(iOS 26.0, macOS 26.0, *), VTFrameRateConversionConfiguration.isSupported {
            let slot = acquire()
            queue.async {
                let out = autoreleasepool {
                    self.frc(cur: cur, next: next, phase: Float(phase), time: time, work: work, preview: preview)
                        ?? Self.blend(cur, next, phase)
                }
                if slot { self.inFlight.signal() }
                completion(out)
            }
            return
        }
        #endif
        completion(Self.blend(cur, next, phase))
    }

    // MARK: Motion blur

    /// Blur along the movement; `strength` 0...1.
    func motionBlur(cur: CVPixelBuffer, prev: CVPixelBuffer?, next: CVPixelBuffer?, strength: Double, time: CMTime,
                    work: CGSize, preview: Bool = false, completion: @escaping (CIImage) -> Void) {
        if let i = quick("blur", work, preview: preview, { $0.blur(cur: cur, prev: prev, next: next, strength: strength, work: work) }) { completion(i); return }
        #if !targetEnvironment(simulator)
        if #available(iOS 26.0, macOS 26.0, *), VTMotionBlurConfiguration.isSupported {
            let slot = acquire()
            queue.async {
                let out = autoreleasepool {
                    self.blur(cur: cur, prev: prev, next: next, strength: strength, time: time, work: work, preview: preview)
                        ?? Self.average(cur, prev, next, strength)
                }
                if slot { self.inFlight.signal() }
                completion(out)
            }
            return
        }
        #endif
        completion(Self.average(cur, prev, next, strength))
    }

    // MARK: Fallbacks (any device)

    static func blend(_ a: CVPixelBuffer, _ b: CVPixelBuffer, _ f: Double) -> CIImage {
        let ia = CIImage(video: a), ib = CIImage(video: b)
        return ia.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: ib, kCIInputTimeKey: f])
    }

    static func average(_ cur: CVPixelBuffer, _ prev: CVPixelBuffer?, _ next: CVPixelBuffer?, _ s: Double) -> CIImage {
        var out = CIImage(video: cur)
        let w = min(max(s, 0), 1) * 0.45
        if let p = prev { out = out.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: CIImage(video: p), kCIInputTimeKey: w]) }
        if let n = next { out = out.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: CIImage(video: n), kCIInputTimeKey: w * 0.8]) }
        return out
    }

    // MARK: Video Toolbox

    #if !targetEnvironment(simulator)
    @available(iOS 26.0, *)
    private final class Session {
        let processor = VTFrameProcessor()
        let inPool: CVPixelBufferPool
        let outPool: CVPixelBufferPool
        var lastTime: CMTime = .invalid
        var used = 0.0

        init?(config: any VTFrameProcessorConfiguration, width: Int, height: Int) {
            func pool(_ attrs: [String: Any]) -> CVPixelBufferPool? {
                var a = attrs
                a[kCVPixelBufferWidthKey as String] = width
                a[kCVPixelBufferHeightKey as String] = height
                a[kCVPixelBufferIOSurfacePropertiesKey as String] = [String: Any]()
                var p: CVPixelBufferPool?
                CVPixelBufferPoolCreate(nil, nil, a as CFDictionary, &p)
                return p
            }
            guard let i = pool(config.sourcePixelBufferAttributes), let o = pool(config.destinationPixelBufferAttributes),
                  (try? processor.startSession(configuration: config)) != nil else { return nil }
            inPool = i
            outPool = o
        }

        func buffer(_ p: CVPixelBufferPool) -> CVPixelBuffer? {
            var b: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, p, &b)
            return b
        }

        deinit { processor.endSession() }
    }

    @available(iOS 26.0, *)
    private func session(_ kind: String, width: Int, height: Int, make: () -> (any VTFrameProcessorConfiguration)?) -> Session? {
        let key = "\(kind)|\(width)x\(height)"
        if let s = sessions[key] as? Session { s.used = CACurrentMediaTime(); return s }
        guard Self.kept > 1 else {
            // one size per kind at a time: drop older sessions of this kind
            sessions = sessions.filter { !$0.key.hasPrefix(kind + "|") }
            guard let cfg = make(), let s = Session(config: cfg, width: width, height: height) else { return nil }
            sessions[key] = s
            return s
        }
        guard let cfg = make(), let s = Session(config: cfg, width: width, height: height) else { return nil }
        keep(s, key, kind)
        return s
    }

    /// Sizes per kind that stay ready: two clips of different sizes on screen at once would have the engine started
    /// anew for every frame. A phone hasn't the memory for more than one.
    #if os(macOS)
    private static let kept = 2
    #else
    private static let kept = 1
    #endif

    @available(iOS 26.0, *)
    private func keep(_ s: Session, _ key: String, _ kind: String) {
        let old = sessions.filter { $0.key.hasPrefix(kind + "|") }.sorted { (($0.value as? Session)?.used ?? 0) < (($1.value as? Session)?.used ?? 0) }
        let gone = old.prefix(max(0, old.count + 1 - Self.kept)).map(\.key)
        for k in gone { sessions[k] = nil }
        s.used = CACurrentMediaTime()
        sessions[key] = s
        scaleLock.withLock { going.subtract(gone); going.insert(key) }
    }

    @available(iOS 26.0, *)
    private static func blurSetup(_ w: Int, _ h: Int) -> (any VTFrameProcessorConfiguration)? {
        VTMotionBlurConfiguration.isSupported
            ? VTMotionBlurConfiguration(frameWidth: w, frameHeight: h, usePrecomputedFlow: false, qualityPrioritization: .normal,
                                        revision: VTMotionBlurConfiguration.defaultRevision) : nil
    }
    @available(iOS 26.0, *)
    private static func betweenSetup(_ w: Int, _ h: Int) -> (any VTFrameProcessorConfiguration)? {
        VTFrameRateConversionConfiguration.isSupported
            ? VTFrameRateConversionConfiguration(frameWidth: w, frameHeight: h, usePrecomputedFlow: false, qualityPrioritization: .normal,
                                                 revision: VTFrameRateConversionConfiguration.defaultRevision) : nil
    }

    /// An empty frame through a session that has just started.
    @available(iOS 26.0, *)
    private func first(_ kind: String, _ s: Session) {
        let t = CMTime(value: 0, timescale: 600), after = CMTime(value: 1, timescale: 600)
        guard let a = s.buffer(s.inPool).flatMap({ VTFrameProcessorFrame(buffer: $0, presentationTimeStamp: t) }),
              let b = s.buffer(s.inPool).flatMap({ VTFrameProcessorFrame(buffer: $0, presentationTimeStamp: after) }),
              let o = s.buffer(s.outPool).flatMap({ VTFrameProcessorFrame(buffer: $0, presentationTimeStamp: t) }) else { return }
        if kind == "blur" {
            guard let p = VTMotionBlurParameters(sourceFrame: a, nextFrame: b, previousFrame: nil, nextOpticalFlow: nil, previousOpticalFlow: nil,
                                                 motionBlurStrength: 50, submissionMode: .random, destinationFrame: o) else { return }
            _ = run(s, p, preview: false)
        } else {
            guard let p = VTFrameRateConversionParameters(sourceFrame: a, nextFrame: b, opticalFlow: nil, interpolationPhase: [0.5],
                                                          submissionMode: .random, destinationFrames: [o]) else { return }
            _ = run(s, p, preview: false)
        }
    }

    /// Copies a frame into the processor's pixel format.
    @available(iOS 26.0, *)
    private func frame(_ src: CVPixelBuffer, in s: Session, time: CMTime) -> VTFrameProcessorFrame? {
        guard let b = s.buffer(s.inPool) else { return nil }
        // the same color tags as the source, so a YCbCr buffer is written and read with the source's matrix
        CVBufferPropagateAttachments(src, b)
        var img = CIImage(video: src)
        let sx = CGFloat(CVPixelBufferGetWidth(b)) / img.extent.width, sy = CGFloat(CVPixelBufferGetHeight(b)) / img.extent.height
        if abs(sx - 1) > 0.001 || abs(sy - 1) > 0.001 {
            img = img.transformed(by: CGAffineTransform(scaleX: sx, y: sy))
        }
        ctx.render(img, to: b, bounds: CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(b), height: CVPixelBufferGetHeight(b)),
                   colorSpace: Self.space(of: src))
        return VTFrameProcessorFrame(buffer: b, presentationTimeStamp: time)
    }

    /// The color space a source frame is read in (CIImage(video:)): HLG for the HDR pipeline's half-float frames,
    /// Rec. 709 otherwise. The engine's own buffers are written and read back in the source's space.
    private static func space(of src: CVPixelBuffer) -> CGColorSpace {
        FrameCompositor.space(of: src)
    }

    /// The engine's output, scaled back to the source size so the rest of the pipeline is unchanged.
    private func back(_ out: CVPixelBuffer, to src: CVPixelBuffer) -> CIImage {
        // read in the space it was written in: the engine works in half floats, and CIImage(video:) takes a
        // half-float frame for HLG, which made every invented frame darker, more saturated and warmer
        CVBufferPropagateAttachments(src, out)
        let img = CIImage(cvPixelBuffer: out, options: [.colorSpace: Self.space(of: src)])
        let sx = CGFloat(CVPixelBufferGetWidth(src)) / img.extent.width, sy = CGFloat(CVPixelBufferGetHeight(src)) / img.extent.height
        if abs(sx - 1) < 0.001 && abs(sy - 1) < 0.001 { return img }
        return img.transformed(by: CGAffineTransform(scaleX: sx, y: sy))
    }

    /// Runs one request and waits for it (we are on our own serial queue).
    @available(iOS 26.0, *)
    private func run(_ s: Session, _ params: any VTFrameProcessorParameters, preview: Bool) -> Bool {
        let t0 = CACurrentMediaTime()
        defer { measured(CACurrentMediaTime() - t0, preview: preview) }
        let done = DispatchSemaphore(value: 0)
        var ok = false
        s.processor.process(parameters: params) { _, error in
            ok = error == nil
            done.signal()
        }
        _ = done.wait(timeout: .now() + 2)
        return ok
    }

    @available(iOS 26.0, *)
    private func frc(cur: CVPixelBuffer, next: CVPixelBuffer, phase: Float, time: CMTime, work: CGSize, preview: Bool) -> CIImage? {
        let w = Int(work.width), h = Int(work.height)
        guard w <= 4096, h <= 4096, let s = session("frc", width: w, height: h, make: {
            VTFrameRateConversionConfiguration(frameWidth: w, frameHeight: h, usePrecomputedFlow: false,
                                               qualityPrioritization: .normal,
                                               revision: VTFrameRateConversionConfiguration.defaultRevision)
        }) else { return nil }
        let next1 = CMTimeAdd(time, CMTime(value: 1, timescale: 600))
        guard let a = frame(cur, in: s, time: time), let b = frame(next, in: s, time: next1),
              let outBuf = s.buffer(s.outPool),
              let dst = VTFrameProcessorFrame(buffer: outBuf, presentationTimeStamp: time) else { return nil }
        let mode: VTFrameRateConversionParameters.SubmissionMode = s.lastTime == time ? .sequentialReferencesUnchanged : .random
        s.lastTime = time
        guard let p = VTFrameRateConversionParameters(sourceFrame: a, nextFrame: b, opticalFlow: nil,
                                                      interpolationPhase: [min(max(phase, 0.01), 0.99)],
                                                      submissionMode: mode, destinationFrames: [dst]),
              run(s, p, preview: preview) else { return nil }
        return back(outBuf, to: cur)
    }

    @available(iOS 26.0, *)
    private func blur(cur: CVPixelBuffer, prev: CVPixelBuffer?, next: CVPixelBuffer?, strength: Double, time: CMTime,
                      work: CGSize, preview: Bool) -> CIImage? {
        let w = Int(work.width), h = Int(work.height)
        guard w <= 4096, h <= 4096, let s = session("blur", width: w, height: h, make: {
            VTMotionBlurConfiguration(frameWidth: w, frameHeight: h, usePrecomputedFlow: false,
                                      qualityPrioritization: .normal,
                                      revision: VTMotionBlurConfiguration.defaultRevision)
        }) else { return nil }
        let step = CMTime(value: 1, timescale: 600)
        guard let c = frame(cur, in: s, time: time), let outBuf = s.buffer(s.outPool),
              let dst = VTFrameProcessorFrame(buffer: outBuf, presentationTimeStamp: time) else { return nil }
        let n = next.flatMap { frame($0, in: s, time: CMTimeAdd(time, step)) }
        let p = prev.flatMap { frame($0, in: s, time: CMTimeSubtract(time, step)) }
        let mode: VTMotionBlurParameters.SubmissionMode =
            s.lastTime.isValid && CMTimeCompare(time, s.lastTime) > 0 && CMTimeGetSeconds(CMTimeSubtract(time, s.lastTime)) < 0.1
            ? .sequential : .random
        s.lastTime = time
        guard let params = VTMotionBlurParameters(sourceFrame: c, nextFrame: n, previousFrame: p,
                                                  nextOpticalFlow: nil, previousOpticalFlow: nil,
                                                  motionBlurStrength: max(1, min(100, Int(strength * 100))),
                                                  submissionMode: mode, destinationFrame: dst),
              run(s, params, preview: preview) else { return nil }
        return back(outBuf, to: cur)
    }
    #endif
}
