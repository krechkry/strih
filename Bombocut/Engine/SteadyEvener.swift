import CoreImage
import CoreVideo
import Foundation
import Metal
import os
import simd

/// Evens out the sharpness of a stabilized shot (iOS 1.6 01), picture by picture: a frame blurred by the hand gets the
/// fine detail of the finished one before it (which got it from the one before), then the sharpest frames are softened to
/// their neighbours. What happens to which frame is decided in `EvenPlan`, so every export makes the same pictures.
///
/// It works on the footage as it was shot, before stabilizing, colors and effects: nothing done to the clip changes it, and
/// all of that then works with its result like with any other frame.
///
/// Only the frame before is kept, in ten bits a color: 33 MB for 4K, and as much for the one being made. Everything that is
/// only measured is measured on a small copy (about 480 pixels), whatever the footage has.
///
/// No blur is ever worked out or put on a frame to compare it with another (patents); the frames are told apart by how much
/// fine detail they have.
final class SteadyEvener: @unchecked Sendable {
    /// The editor's preview. It outlives the compositors (a new one comes with every change), so a paused frame stays as
    /// it was while it played. An export has one of its own.
    static let preview = SteadyEvener(preview: true)

    /// How the numbers of a picture are kept: plain 0...1, or with room below black and above white (LOG and HDR).
    struct Range: Equatable {
        var from: Float, size: Float
        static let plain = Range(from: 0, size: 1), wide = Range(from: -0.075, size: 1.175)
    }

    /// A picture to work on.
    struct Frame {
        var image: CIImage
        /// The very frame `image` shows, when nothing was done to it: read directly, without another copy.
        var buffer: CVPixelBuffer?
        /// How it has to be turned to be upright.
        var turn = CGImagePropertyOrientation.up
        var space: CGColorSpace
        var range = Range.plain
        /// 1 for ordinary footage, less where the same difference of light is a smaller difference of numbers (LOG).
        var contrast: Float = 1
    }

    private let isPreview: Bool
    private let lock = NSLock()
    private var chains: [UUID: Chain] = [:]

    init(preview: Bool = false) { isPreview = preview }

    // MARK: How much of it at once

    /// Pixels of all pictures evened out at the same time: two of 4K in an export, three of 1080p in the preview. Whatever
    /// is over that stays as it was shot (`EvenFrames.fitting`).
    static func most(preview: Bool) -> Int { preview ? 3 * 2_100_000 : 2 * 8_900_000 }
    /// The longest side it works at. (8K is made smaller for it: no iPhone exports that.)
    static let side: CGFloat = 4096
    /// Memory one 4K clip needs, with what drawing it takes on top.
    static let need = 160 * 1024 * 1024

    private static var memoryLow: Bool {
        #if os(iOS)
        let free = os_proc_available_memory()
        return free > 0 && free < 350 * 1024 * 1024
        #else
        return false
        #endif
    }

    private static let counting = NSLock()
    nonisolated(unsafe) private static var left = 0
    /// Frames of the running export that should have been evened out and weren't.
    static var missed: Int {
        get { counting.lock(); defer { counting.unlock() }; return left }
        set { counting.lock(); left = newValue; counting.unlock() }
    }

    // (the preview gives up while it plays when the phone doesn't keep up; paused, it is there)
    private var slow = 0.0, tooSlow = false, playing = false
    /// Milliseconds of the graphics chip a frame may take in the preview.
    static let budget = 14.0
    /// What the last frames took on the graphics chip.
    private(set) var times: [Double] = []

    func setPlaying(_ on: Bool) {
        lock.lock(); defer { lock.unlock() }
        (playing, tooSlow, slow) = (on, false, 0)
    }

    /// What it keeps now, bytes.
    var memory: Int {
        lock.lock(); defer { lock.unlock() }
        return chains.values.reduce(0) { $0 + $1.bytes } + scratch.values.reduce(0) { $0 + $1.allocatedSize }
    }

    // MARK: A clip

    /// A finished picture.
    private struct Done {
        let step: Int
        /// Like an export makes it, or as it was seen while it played.
        let whole: Bool
        let buffer: CVPixelBuffer
        let texture: MTLTexture
    }

    /// The small copies of a finished picture, for the next one.
    private struct Small { var plain: MTLTexture, calm: MTLTexture, detail: MTLTexture }

    private final class Chain {
        let plan: EvenPlan
        let w: Int, h: Int, range: Range
        var pool: CVPixelBufferPool?
        var done: [Done] = []
        var small: Small?
        var spare: Small?
        /// The step `small` and the last of `done` belong to.
        var last = -1
        /// It has followed every picture since one that borrows nothing: the same as in an export.
        var whole = false
        init(_ plan: EvenPlan, _ w: Int, _ h: Int, _ range: Range) { (self.plan, self.w, self.h, self.range) = (plan, w, h, range) }
        var bytes: Int { done.reduce(0) { $0 + CVPixelBufferGetDataSize($1.buffer) } + [small, spare].compactMap { $0 }.reduce(0) { $0 + $1.plain.allocatedSize + $1.calm.allocatedSize + $1.detail.allocatedSize } }
    }

    /// The clips on the screen now; what is kept of the others goes.
    func only(_ ids: Set<UUID>) {
        lock.lock(); defer { lock.unlock() }
        for id in chains.keys where !ids.contains(id) { chains[id] = nil }
    }

    /// iOS is short of memory: everything kept goes.
    func letGo() {
        lock.lock(); defer { lock.unlock() }
        chains.removeAll()
        scratch.removeAll()
    }

    /// Is the picture of `plan` shown at `time` ready just as an export makes it?
    func isThere(_ id: UUID, _ plan: EvenPlan, step: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let c = chains[id], c.plan === plan else { return false }
        return c.done.contains { $0.step == step && $0.whole }
    }

    /// The picture of `f` evened out. `long`: the longest side it should have (the preview's, 0: as it is). nil: it stays as
    /// it is (no memory, the preview doesn't keep up).
    func even(_ f: Frame, _ id: UUID, _ plan: EvenPlan, step k: Int, long: CGFloat = 0) -> CIImage? {
        guard plan.steps.indices.contains(k), let gpu = Self.gpu else { return nil }
        let e = f.image.extent
        guard e.width.isFinite, e.height.isFinite, e.width >= 64, e.height >= 64 else { return nil }
        let cap = min(1, (long > 0 ? min(long, Self.side) : Self.side) / max(e.width, e.height))
        let w = cap > 0.99 ? Int(e.width.rounded()) : Int((e.width * cap).rounded()), h = cap > 0.99 ? Int(e.height.rounded()) : Int((e.height * cap).rounded())
        lock.lock(); defer { lock.unlock() }
        let c: Chain
        if let was = chains[id], was.plan === plan, was.w == w, was.h == h, was.range == f.range {
            c = was
        } else {
            c = Chain(plan, w, h, f.range)
            chains[id] = c
        }
        if let have = c.done.last(where: { $0.step == k }) { return picture(have, c, f, e) }
        if isPreview, tooSlow || Self.memoryLow {
            (c.done, c.small, c.last, c.whole) = ([], nil, -1, false)
            return nil
        }
        // the one before; the preview may have skipped a few and goes on over them
        let step = plan.steps[k]
        var back: Mat3?
        if !step.fresh, c.last >= 0, c.small != nil, c.last < k, k - c.last <= (isPreview ? 4 : 1), !plan.steps[(c.last + 1)...k].contains(where: \.apart) {
            var m = Mat3.identity
            for i in (c.last + 1)...k { m = plan.steps[i].back.times(m) }
            back = m
            if k - c.last > 1 { c.whole = false }
        } else {
            c.whole = step.fresh
            // (somewhere else now: what is kept from there was never followed to here)
            if k != c.last + 1 { c.done.removeAll() }
        }
        guard let now = make(gpu, f, c, k, back) else {
            if !isPreview { Self.missed += 1 }
            (c.done, c.small, c.last, c.whole) = ([], nil, -1, false)
            return nil
        }
        // the preview keeps a few: the player draws ahead of what is on the screen when it stops
        let keep = isPreview ? (chains.count > 1 ? 3 : 6) : 1
        c.done.append(now)
        if c.done.count > keep { c.done.removeFirst(c.done.count - keep) }
        c.last = k
        return picture(now, c, f, e)
    }

    /// The finished picture for Core Image: in its own numbers and size again, softened if it is one of the sharpest.
    private func picture(_ d: Done, _ c: Chain, _ f: Frame, _ e: CGRect) -> CIImage {
        var img = CIImage(cvPixelBuffer: d.buffer, options: [.colorSpace: f.space])
        let frame = CGRect(x: 0, y: 0, width: c.w, height: c.h), soft = c.plan.steps[d.step].soft
        if soft > 0.02 || c.range != .plain, let kernel = Self.finish {
            // a light blur mixed in, as much as it takes; a stronger one when that isn't enough
            let much = soft > 0.55, share = soft > 0.02 ? min(1, soft / (much ? 0.9 : 0.72)) : 0
            let sigma = (much ? 1.6 : 0.9) * Double(min(c.w, c.h)) / 1080
            let r = 4 * sigma + 2
            img = kernel.apply(extent: frame, roiCallback: { _, r0 in r0.insetBy(dx: -r, dy: -r) },
                               arguments: [img.clampedToExtent(), CIVector(x: share, y: sigma), CIVector(x: CGFloat(c.range.from), y: CGFloat(c.range.size))]) ?? img
        }
        if abs(e.width - frame.width) > 0.001 || abs(e.height - frame.height) > 0.001 {
            img = img.transformed(by: CGAffineTransform(scaleX: e.width / frame.width, y: e.height / frame.height))
        }
        return e.minX == 0 && e.minY == 0 ? img : img.transformed(by: CGAffineTransform(translationX: e.minX, y: e.minY))
    }

    private static let finish: CIKernel? = CIKernel(source: """
    vec4 bomboring(sampler s, vec2 d, float r) {
        // eight places around, each between pixels so it reads more of them at once
        vec2 a = vec2(r, 0.0), b = vec2(0.92388 * r, 0.38268 * r), c = vec2(0.70711 * r), e = vec2(0.38268 * r, 0.92388 * r), f = vec2(0.0, r);
        return (sample(s, samplerTransform(s, d + a)) + sample(s, samplerTransform(s, d - a)) + sample(s, samplerTransform(s, d + f)) + sample(s, samplerTransform(s, d - f))
              + sample(s, samplerTransform(s, d + c)) + sample(s, samplerTransform(s, d - c)) + sample(s, samplerTransform(s, d + vec2(c.x, -c.y))) + sample(s, samplerTransform(s, d + vec2(-c.x, c.y)))) * 0.125;
    }
    kernel vec4 bomboevened(sampler s, vec2 soft, vec2 range) {
        vec2 d = destCoord();
        vec4 o = sample(s, samplerTransform(s, d));
        if (soft.x > 0.0) {
            // a round blur of soft.y pixels: the middle and three rings
            float g = soft.y, r1 = 0.8 * g, r2 = 1.6 * g, r3 = 2.5 * g;
            float w0 = 0.10, w1 = 0.38, w2 = 0.40, w3 = 0.12;
            vec4 m = o * w0 + bomboring(s, d, r1) * w1 + bomboring(s, d, r2) * w2 + bomboring(s, d, r3) * w3;
            o = mix(o, m, soft.x);
        }
        return vec4(o.rgb * range.y + range.x, 1.0);
    }
    """)

    // MARK: The work

    private struct Put {
        var back = matrix_identity_float3x3
        var size = SIMD2<Float>(), small = SIMD2<Float>()
        var read = SIMD2<Float>(0, 1), keep = SIMD2<Float>(0, 1)
        var part: Float = 4, has: Float = 0, sigma: Float = 0
        var tau: Float = 0.06, loose: Float = 0.5, fade = Float(EvenPlan.fade), lo: Float = 1, hi: Float = 1.15, like: Float = 0.3, sure: Float = 0.3
    }

    private var scratch: [String: MTLTexture] = [:]

    private func small(_ gpu: GPU, _ w: Int, _ h: Int, _ f: MTLPixelFormat = .rgba16Float) -> MTLTexture? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: max(w, 1), height: max(h, 1), mipmapped: false)
        d.usage = [.shaderRead, .shaderWrite]
        d.storageMode = .private
        return gpu.device.makeTexture(descriptor: d)
    }

    /// One used again for every frame of this size.
    private func kept(_ gpu: GPU, _ name: String, _ w: Int, _ h: Int, _ f: MTLPixelFormat = .rgba16Float) -> MTLTexture? {
        let key = "\(name) \(w) \(h) \(f.rawValue)"
        if let t = scratch[key] { return t }
        // (another size: a project with clips of all kinds shouldn't collect them)
        if scratch.count > 48 { scratch.removeAll() }
        let t = small(gpu, w, h, f)
        scratch[key] = t
        return t
    }

    private func make(_ gpu: GPU, _ f: Frame, _ c: Chain, _ k: Int, _ back: Mat3?) -> Done? {
        guard let (out, outT) = gpu.buffer(c.w, c.h, &c.pool) else { return nil }
        var u = Put()
        // what to read: the frame itself, or drawn into a buffer first
        var cur: MTLTexture?, holds: CVPixelBuffer?
        if let b = f.buffer, CVPixelBufferGetWidth(b) == c.w, CVPixelBufferGetHeight(b) == c.h, let t = gpu.texture(b, write: false) {
            cur = t
        } else if let (b, t) = gpu.buffer(c.w, c.h, &c.pool) {
            let e = f.image.extent
            var img = f.image.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
            if e.width != CGFloat(c.w) || e.height != CGFloat(c.h) { img = img.transformed(by: CGAffineTransform(scaleX: CGFloat(c.w) / e.width, y: CGFloat(c.h) / e.height)) }
            if c.range != .plain {
                let s = CGFloat(1 / c.range.size), o = CGFloat(-c.range.from / c.range.size)
                img = img.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: s, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: s, z: 0, w: 0),
                                                                      "inputBVector": CIVector(x: 0, y: 0, z: s, w: 0), "inputBiasVector": CIVector(x: o, y: o, z: o, w: 0)])
            }
            let r = CGRect(x: 0, y: 0, width: c.w, height: c.h)
            gpu.drawing(f.space).render(img, to: b, bounds: r, colorSpace: f.space)
            u.read = SIMD2(c.range.from, c.range.size)
            (cur, holds) = (t, b)
        }
        guard let cur, let cb = gpu.queue.makeCommandBuffer() else { return nil }
        let part = max(1, Int((Double(max(c.w, c.h)) / 480).rounded())), sw = (c.w + part - 1) / part, sh = (c.h + part - 1) / part
        (u.size, u.small, u.part) = (SIMD2(Float(c.w), Float(c.h)), SIMD2(Float(sw), Float(sh)), Float(part))
        u.keep = SIMD2(c.range.from, c.range.size)
        u.tau *= f.contrast
        func run(_ name: String, _ t: [MTLTexture], _ w: Int, _ h: Int) {
            guard let p = gpu.pipes[name], let e = cb.makeComputeCommandEncoder() else { return }
            e.setComputePipelineState(p)
            for (i, x) in t.enumerated() { e.setTexture(x, index: i) }
            e.setBytes(&u, length: MemoryLayout<Put>.stride, index: 0)
            let tw = p.threadExecutionWidth, th = max(1, min(8, p.maxTotalThreadsPerThreadgroup / tw))
            e.dispatchThreadgroups(MTLSize(width: (w + tw - 1) / tw, height: (h + th - 1) / th, depth: 1), threadsPerThreadgroup: MTLSize(width: tw, height: th, depth: 1))
            e.endEncoding()
        }
        /// Softened by `sigma` of its own pixels.
        func blur(_ a: MTLTexture, _ b: MTLTexture, _ sigma: Float) -> Bool {
            guard let between = kept(gpu, "between", a.width, a.height, a.pixelFormat) else { return false }
            u.sigma = sigma
            run("across", [a, between], a.width, a.height)
            run("down", [between, b], a.width, a.height)
            return true
        }
        func copies(_ t: MTLTexture, _ s: Small, read: SIMD2<Float>) -> Bool {
            let was = u.read
            u.read = read
            defer { u.read = was }
            run("shrink", [t, s.plain], sw, sh)
            guard blur(s.plain, s.calm, 2.2) else { return false }
            run("detail", [t, s.calm, s.detail], sw, sh)
            return true
        }
        func set(_ name: String) -> Small? {
            guard let a = kept(gpu, name + " plain", sw, sh), let b = kept(gpu, name + " calm", sw, sh), let d = kept(gpu, name + " detail", sw, sh, .r16Float) else { return nil }
            return Small(plain: a, calm: b, detail: d)
        }
        func new() -> Small? {
            guard let a = small(gpu, sw, sh), let b = small(gpu, sw, sh), let d = small(gpu, sw, sh, .r16Float) else { return nil }
            return Small(plain: a, calm: b, detail: d)
        }
        guard let here = set("here"), copies(cur, here, read: u.read) else { return nil }
        // (its small copies are read while its own are made: two sets taking turns)
        guard let next = c.spare ?? new() else { return nil }
        if let back, let was = c.small, let before = c.done.last?.texture,
           let there = kept(gpu, "there", sw, sh, .r16Float), let way = kept(gpu, "way", max(sw / 8, 1), max(sh / 8, 1), .rg16Float),
           let agreed = kept(gpu, "agreed", max(sw / 8, 1), max(sh / 8, 1), .rg16Float),
           let much = kept(gpu, "much", sw, sh, .rg16Float), let much2 = kept(gpu, "much2", sw, sh, .rg16Float),
           let marks = kept(gpu, "marks", sw, sh), let marks2 = kept(gpu, "marks2", sw, sh) {
            u.back = Self.pixels(back, aspect: c.plan.aspect, f.turn, c.w, c.h)
            u.has = 1
            run("there", [was.calm, there], sw, sh)
            run("match", [here.calm, there, way], way.width, way.height)
            run("agree", [way, agreed], way.width, way.height)
            run("compare", [here.plain, here.calm, here.detail, was.plain, was.calm, was.detail, agreed, much, marks], sw, sh)
            guard blur(much, much2, 3), blur(marks, marks2, 7) else { return nil }
            run("borrow", [cur, before, outT, here.calm, was.calm, agreed, much2, marks2], c.w, c.h)
            guard copies(outT, next, read: u.keep) else { return nil }
        } else {
            run("copy", [cur, outT], c.w, c.h)
            guard copies(outT, next, read: u.keep) else { return nil }
        }
        cb.commit()
        cb.waitUntilCompleted()
        withExtendedLifetime((holds, f.buffer)) {}
        guard cb.status == .completed else { return nil }
        (c.small, c.spare) = (next, c.small)
        let ms = (cb.gpuEndTime - cb.gpuStartTime) * 1000
        times.append(ms)
        if times.count > 600 { times.removeFirst(300) }
        if isPreview, playing {
            slow = slow == 0 ? ms : slow * 0.85 + ms * 0.15
            if slow > Self.budget, times.count > 12 { tooSlow = true }
        }
        return Done(step: k, whole: c.whole || playing, buffer: out, texture: outT)
    }

    /// A move in picture heights (upright, y up) as one in the pixels of the frame as it lies in memory (y down).
    static func pixels(_ m: Mat3, aspect: Double, _ turn: CGImagePropertyOrientation, _ w: Int, _ h: Int) -> simd_float3x3 {
        let W = Double(w), H = Double(h)
        // pixel -> upright, 0...1 across and up
        let unit: Mat3
        switch turn {
        case .right, .rightMirrored: unit = Mat3(a: 0, b: -1 / H, c: 1, d: -1 / W, e: 0, f: 1)      // a quarter clockwise
        case .left, .leftMirrored: unit = Mat3(a: 0, b: 1 / H, c: 0, d: 1 / W, e: 0, f: 0)
        case .down, .downMirrored: unit = Mat3(a: -1 / W, b: 0, c: 1, d: 0, e: 1 / H, f: 0)
        default: unit = Mat3(a: 1 / W, b: 0, c: 0, d: 0, e: -1 / H, f: 1)
        }
        let to = Mat3(a: aspect, b: 0, c: -aspect / 2, d: 0, e: 1, f: -0.5).times(unit)
        let q = to.inverse.times(m).times(to).normalized
        let v: [Float] = q.values.map { Float($0) }
        let rows: [SIMD3<Float>] = [SIMD3(v[0], v[1], v[2]), SIMD3(v[3], v[4], v[5]), SIMD3(v[6], v[7], v[8])]
        return simd_float3x3(rows: rows)
    }

    // MARK: The graphics chip

    /// Gets it ready beside, so the first frame doesn't wait for it.
    static func warm() { DispatchQueue.global(qos: .userInitiated).async { _ = gpu } }

    private static let gpu = GPU()

    private final class GPU: @unchecked Sendable {
        let device: MTLDevice, queue: MTLCommandQueue
        let pipes: [String: MTLComputePipelineState]
        private let cache: CVMetalTextureCache
        private let lock = NSLock()
        private var contexts: [String: CIContext] = [:]

        init?() {
            guard let d = MTLCreateSystemDefaultDevice(), let q = d.makeCommandQueue(), let lib = try? d.makeLibrary(source: SteadyEvener.source, options: nil) else { return nil }
            var p: [String: MTLComputePipelineState] = [:]
            for n in lib.functionNames { p[n] = lib.makeFunction(name: n).flatMap { try? d.makeComputePipelineState(function: $0) } }
            guard p.count == lib.functionNames.count else { return nil }
            var c: CVMetalTextureCache?
            CVMetalTextureCacheCreate(nil, nil, d, nil, &c)
            guard let c else { return nil }
            (device, queue, pipes, cache) = (d, q, p, c)
        }

        func texture(_ b: CVPixelBuffer, write: Bool) -> MTLTexture? {
            let f: MTLPixelFormat
            switch CVPixelBufferGetPixelFormatType(b) {
            case kCVPixelFormatType_32BGRA: f = .bgra8Unorm
            case kCVPixelFormatType_64RGBAHalf: f = .rgba16Float
            case kCVPixelFormatType_ARGB2101010LEPacked: f = .bgr10a2Unorm
            default: return nil
            }
            let usage: MTLTextureUsage = write ? [.shaderRead, .shaderWrite] : .shaderRead
            var t: CVMetalTexture?
            CVMetalTextureCacheCreateTextureFromImage(nil, cache, b, [kCVMetalTextureUsage: usage.rawValue] as CFDictionary, f, CVPixelBufferGetWidth(b), CVPixelBufferGetHeight(b), 0, &t)
            return t.flatMap(CVMetalTextureGetTexture)
        }

        /// A picture of ten bits a color to write into, given back by itself once nobody holds it.
        func buffer(_ w: Int, _ h: Int, _ pool: inout CVPixelBufferPool?) -> (CVPixelBuffer, MTLTexture)? {
            if pool == nil {
                CVPixelBufferPoolCreate(nil, [kCVPixelBufferPoolMaximumBufferAgeKey: 0.5] as CFDictionary, [
                    kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_ARGB2101010LEPacked, kCVPixelBufferWidthKey: w, kCVPixelBufferHeightKey: h,
                    kCVPixelBufferMetalCompatibilityKey: true, kCVPixelBufferIOSurfacePropertiesKey: [String: Any](),
                ] as CFDictionary, &pool)
            }
            var b: CVPixelBuffer?
            guard let pool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &b) == kCVReturnSuccess, let b, let t = texture(b, write: true) else { return nil }
            return (b, t)
        }

        /// Draws a picture that isn't a plain frame (made smaller, a new one between two frames, a Stack).
        func drawing(_ space: CGColorSpace) -> CIContext {
            lock.lock(); defer { lock.unlock() }
            let key = space.name.map { $0 as String } ?? ""
            if let c = contexts[key] { return c }
            let c = CIContext(mtlCommandQueue: queue, options: [.workingColorSpace: space, .workingFormat: CIFormat.RGBAh, .cacheIntermediates: false])
            contexts[key] = c
            return c
        }
    }

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    constexpr sampler lin(filter::linear, address::clamp_to_edge, coord::pixel);
    struct Put { float3x3 back; float2 size, small, read, keep; float part, has, sigma, tau, loose, fade, lo, hi, like, sure; };
    static float lum(float3 c) { return dot(c, float3(0.2126, 0.7152, 0.0722)); }
    static bool out_(uint2 g, uint2 n) { return g.x >= n.x || g.y >= n.y; }
    static uint2 size(texture2d<float, access::write> t) { return uint2(t.get_width(), t.get_height()); }

    kernel void copy(texture2d<float> t [[texture(0)]], texture2d<float, access::write> o [[texture(1)]], constant Put& u [[buffer(0)]], uint2 g [[thread_position_in_grid]]) {
        if (out_(g, size(o))) return;
        float3 c = t.read(g).rgb * u.read.y + u.read.x;
        o.write(float4((c - u.keep.x) / u.keep.y, 1), g);
    }
    // a small copy, every pixel the average of its part of the picture
    kernel void shrink(texture2d<float> t [[texture(0)]], texture2d<float, access::write> o [[texture(1)]], constant Put& u [[buffer(0)]], uint2 g [[thread_position_in_grid]]) {
        if (out_(g, size(o))) return;
        int n = int(u.part), k = (n + 1) / 2;
        float3 s = 0; float w = 0;
        // (between two pixels: both of them in one read)
        for (int y = 0; y < k; y++) for (int x = 0; x < k; x++) {
            float2 d = float2(min(x * 2 + 1.0, n - 0.5), min(y * 2 + 1.0, n - 0.5));
            float m = (x * 2 + 1 < n ? 2 : 1) * (y * 2 + 1 < n ? 2 : 1);
            s += t.sample(lin, float2(g) * u.part + d).rgb * m; w += m;
        }
        o.write(float4(s / w * u.read.y + u.read.x, 1), g);
    }
    static float4 soften(texture2d<float> t, uint2 g, int2 way, float sigma) {
        int r = int(ceil(sigma * 2.6)); int2 n = int2(t.get_width(), t.get_height()) - 1;
        float4 s = 0; float w = 0;
        for (int i = -r; i <= r; i++) { float k = exp(-float(i * i) / (2 * sigma * sigma)); s += t.read(uint2(clamp(int2(g) + way * i, int2(0), n))) * k; w += k; }
        return s / w;
    }
    kernel void across(texture2d<float> t [[texture(0)]], texture2d<float, access::write> o [[texture(1)]], constant Put& u [[buffer(0)]], uint2 g [[thread_position_in_grid]]) {
        if (!out_(g, size(o))) o.write(soften(t, g, int2(1, 0), u.sigma), g);
    }
    kernel void down(texture2d<float> t [[texture(0)]], texture2d<float, access::write> o [[texture(1)]], constant Put& u [[buffer(0)]], uint2 g [[thread_position_in_grid]]) {
        if (!out_(g, size(o))) o.write(soften(t, g, int2(0, 1), u.sigma), g);
    }
    // how much fine detail there is in each part of the picture
    kernel void detail(texture2d<float> t [[texture(0)]], texture2d<float> calm [[texture(1)]], texture2d<float, access::write> o [[texture(2)]], constant Put& u [[buffer(0)]], uint2 g [[thread_position_in_grid]]) {
        if (out_(g, size(o))) return;
        int n = int(u.part); uint2 last = uint2(t.get_width(), t.get_height()) - 1;
        float s = 0;
        for (int y = 0; y < n; y++) for (int x = 0; x < n; x++) {
            uint2 p = min(g * uint(n) + uint2(x, y), last);
            float d = lum(t.read(p).rgb * u.read.y + u.read.x - calm.sample(lin, (float2(p) + 0.5) / u.part).rgb);
            s += d * d;
        }
        o.write(float4(s / float(n * n) * 100, 0, 0, 1), g);
    }
    static float2 before(constant Put& u, float2 p) { float3 q = u.back * float3(p, 1); return q.xy / q.z; }
    // the calm copy of the picture before, where this picture's points are
    kernel void there(texture2d<float> t [[texture(0)]], texture2d<float, access::write> o [[texture(1)]], constant Put& u [[buffer(0)]], uint2 g [[thread_position_in_grid]]) {
        if (out_(g, size(o))) return;
        o.write(float4(lum(t.sample(lin, before(u, (float2(g) + 0.5) * u.part) / u.part).rgb), 0, 0, 1), g);
    }
    // how far each part moved besides that (things at other distances): in small pixels, one for 8 x 8 of them
    kernel void match(texture2d<float> a [[texture(0)]], texture2d<float> b [[texture(1)]], texture2d<float, access::write> o [[texture(2)]], uint2 g [[thread_position_in_grid]]) {
        if (out_(g, size(o))) return;
        int2 c = int2(g) * 8 + 4, n = int2(a.get_width(), a.get_height()) - 1;
        const int R = 5; float cost[121]; float best = 1e9; int2 where_ = 0;
        float av[49], ma = 0; int k = 0;
        for (int y = -6; y <= 6; y += 2) for (int x = -6; x <= 6; x += 2) { av[k] = lum(a.read(uint2(clamp(c + int2(x, y), int2(0), n))).rgb); ma += av[k++]; }
        ma /= 49;
        for (int dy = -R; dy <= R; dy++) for (int dx = -R; dx <= R; dx++) {
            float s = 0, mb = 0, bv[49]; k = 0;
            for (int y = -6; y <= 6; y += 2) for (int x = -6; x <= 6; x += 2) { bv[k] = b.read(uint2(clamp(c + int2(x + dx, y + dy), int2(0), n))).r; mb += bv[k++]; }
            mb /= 49;
            for (int i = 0; i < 49; i++) { float d = av[i] - ma - bv[i] + mb; s += d * d; }
            s = s / 49 + 2e-6 * float(dx * dx + dy * dy);
            cost[(dy + R) * 11 + dx + R] = s;
            if (s < best) { best = s; where_ = int2(dx, dy); }
        }
        float2 v = float2(where_);
        if (abs(where_.x) < R && abs(where_.y) < R) {
            int i = (where_.y + R) * 11 + where_.x + R;
            float l = cost[i - 1], r = cost[i + 1], t = cost[i - 11], d = cost[i + 11];
            v.x += clamp(0.5 * (l - r) / max(l + r - 2 * best, 1e-9), -0.5, 0.5);
            v.y += clamp(0.5 * (t - d) / max(t + d - 2 * best, 1e-9), -0.5, 0.5);
        }
        o.write(float4(v, 0, 1), g);
    }
    // the middle one of the neighbours: one part alone can't be right
    kernel void agree(texture2d<float> t [[texture(0)]], texture2d<float, access::write> o [[texture(1)]], uint2 g [[thread_position_in_grid]]) {
        if (out_(g, size(o))) return;
        int2 n = int2(t.get_width(), t.get_height()) - 1; float2 v[9]; int k = 0;
        for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) v[k++] = t.read(uint2(clamp(int2(g) + int2(x, y), int2(0), n))).xy;
        float2 best = v[4]; float least = 1e9;
        for (int i = 0; i < 9; i++) { float s = 0; for (int j = 0; j < 9; j++) s += length(v[i] - v[j]); if (s < least) { least = s; best = v[i]; } }
        o.write(float4(best, 0, 1), g);
    }
    // where a point (pixels) is in the picture before
    static float2 found(constant Put& u, texture2d<float> way, float2 p) { return before(u, p + way.sample(lin, p / (u.part * 8)).xy * u.part); }
    // the fine detail of both, and their coarser marks (what a shaken frame still has): are they the same ones?
    kernel void compare(texture2d<float> a [[texture(0)]], texture2d<float> la [[texture(1)]], texture2d<float> ea [[texture(2)]],
                        texture2d<float> b [[texture(3)]], texture2d<float> lb [[texture(4)]], texture2d<float> eb [[texture(5)]], texture2d<float> way [[texture(6)]],
                        texture2d<float, access::write> much [[texture(7)]], texture2d<float, access::write> marks [[texture(8)]], constant Put& u [[buffer(0)]], uint2 g [[thread_position_in_grid]]) {
        if (out_(g, size(much))) return;
        float2 q = found(u, way, (float2(g) + 0.5) * u.part) / u.part;
        float3 x = a.read(g).rgb - la.read(g).rgb, y = b.sample(lin, q).rgb - lb.sample(lin, q).rgb;
        much.write(float4(ea.read(g).r, eb.sample(lin, q).r, 0, 1), g);
        marks.write(float4(dot(x, x), dot(y, y), dot(x, y), 1) * 100, g);
    }
    static float3 cubic(texture2d<float> t, float2 x) {
        float2 c = floor(x - 0.5) + 0.5, f = x - c;
        float2 w0 = f * (-0.5 + f * (1.0 - 0.5 * f)), w1 = 1.0 + f * f * (-2.5 + 1.5 * f), w2 = f * (0.5 + f * (2.0 - 1.5 * f)), w3 = f * f * (-0.5 + 0.5 * f);
        float2 w12 = w1 + w2, x0 = c - 1, x3 = c + 2, x12 = c + w2 / w12;
        float3 o = t.sample(lin, float2(x0.x, x12.y)).rgb * w0.x * w12.y + t.sample(lin, float2(x12.x, x0.y)).rgb * w12.x * w0.y + t.sample(lin, x12).rgb * w12.x * w12.y
            + t.sample(lin, float2(x3.x, x12.y)).rgb * w3.x * w12.y + t.sample(lin, float2(x12.x, x3.y)).rgb * w12.x * w3.y;
        return o / (w0.x * w12.y + w12.x * w0.y + w12.x * w12.y + w3.x * w12.y + w12.x * w3.y);
    }
    kernel void borrow(texture2d<float> a [[texture(0)]], texture2d<float> b [[texture(1)]], texture2d<float, access::write> o [[texture(2)]],
                       texture2d<float> la [[texture(3)]], texture2d<float> lb [[texture(4)]], texture2d<float> way [[texture(5)]],
                       texture2d<float> much [[texture(6)]], texture2d<float> marks [[texture(7)]], constant Put& u [[buffer(0)]], uint2 g [[thread_position_in_grid]]) {
        if (out_(g, size(o))) return;
        float2 p = float2(g) + 0.5, q = p / u.part, x = found(u, way, p);
        float3 c = a.read(g).rgb * u.read.y + u.read.x;
        if (all(x > 2) && all(x < u.size - 2)) {
            float3 was = cubic(b, x) * u.keep.y + u.keep.x, lc = la.sample(lin, q).rgb, lw = lb.sample(lin, x / u.part).rgb;
            float2 d = sqrt(much.sample(lin, q).xy * 0.01) + 1e-4;
            // the calm copies have to agree, the more detail there is the less exactly
            float apart = length(lc - lw) / (u.tau + u.loose * d.y);
            float same = exp(-apart * apart);
            // the one before has to have more of it
            float more = smoothstep(u.lo, u.hi, d.y / d.x);
            // and the coarser marks have to be the same ones
            float3 z = marks.sample(lin, q).xyz;
            float k = same * more * smoothstep(u.like, u.like + u.sure, z.z / sqrt(z.x * z.y + 1e-7));
            c += k * ((was - lw) * u.fade - (c - lc));
        }
        o.write(float4((c - u.keep.x) / u.keep.y, 1), g);
    }
    """
}
