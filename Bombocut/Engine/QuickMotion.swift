import CoreImage
import CoreVideo
import Foundation
import Metal

/// Motion blur and in-between frames for a preview that moves (Mac 2.0 17).
///
/// Apple's frame engine (`SmoothFrames`) takes about 30 ms for a picture whatever its size and up to a second and a half
/// to get going, so playback can't wait for it. This finds the movement on the GPU in a few milliseconds: small gray
/// copies of the frames, from the coarsest to the finest, each point looks where its surroundings went. The picture
/// is then smeared along it, or moved a part of the way. Paused the preview shows the engine's frame and the export
/// never comes here.
final class QuickMotion: @unchecked Sendable {
    static let shared: QuickMotion? = QuickMotion()

    /// The size (long side) of the finest gray copy, and how many times it is halved.
    private static let grayLong = 512, halvings = 4
    /// The most the coarsest copy looks around for a match (its own pixels, 1/32 of the picture's width each).
    private static let reach: Int32 = 6
    /// How far the blur goes to each side for a strength of 1, in the movement between two frames. (Measured against
    /// Apple's engine, `QuickMotionTests`.)
    static let shutter: Float = 0.47

    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let shrink, gray, half, match, median, tiles, widest, mirror, smear, between: MTLComputePipelineState
    private let lock = NSLock()
    private var cache: CVMetalTextureCache?
    private var room: Room?
    private var pools: [String: CVPixelBufferPool] = [:]

    /// The textures it works in, for one size of picture.
    private final class Room {
        let key: String
        /// [frame][level], the finest first
        var gray: [[MTLTexture]] = []
        /// [direction][level], half as fine as the gray copies at the finest level
        var flow: [[MTLTexture]] = [], spare: [[MTLTexture]] = []
        var tile, wide, other: MTLTexture
        var small: [MTLTexture] = []

        init?(_ d: MTLDevice, key: String, width: Int, height: Int, format: MTLPixelFormat) {
            self.key = key
            func make(_ w: Int, _ h: Int, _ f: MTLPixelFormat) -> MTLTexture? {
                let t = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: max(1, w), height: max(1, h), mipmapped: false)
                t.usage = [.shaderRead, .shaderWrite]
                t.storageMode = .private
                return d.makeTexture(descriptor: t)
            }
            let long = Double(max(width, height)), k = min(1, Double(QuickMotion.grayLong) / long)
            let w = max(16, Int(Double(width) * k)), h = max(16, Int(Double(height) * k))
            for _ in 0..<3 {
                var levels: [MTLTexture] = []
                for l in 0...QuickMotion.halvings { guard let t = make(w >> l, h >> l, .r16Float) else { return nil }; levels.append(t) }
                gray.append(levels)
                guard let s = make(width, height, format) else { return nil }
                small.append(s)
            }
            for _ in 0..<2 {
                var a: [MTLTexture] = [], b: [MTLTexture] = []
                for l in 0...QuickMotion.halvings {
                    let g = max(1, l)   // the finest gray copy is only looked at, its vectors are half as dense
                    guard let x = make(w >> g, h >> g, .rg16Float), let y = make(w >> g, h >> g, .rg16Float) else { return nil }
                    a.append(x)
                    b.append(y)
                }
                flow.append(a)
                spare.append(b)
            }
            let t = QuickMotion.tile
            let tw = (w / 2 + t - 1) / t, th = (h / 2 + t - 1) / t
            guard let x = make(tw, th, .rgba16Float), let y = make(tw, th, .rgba16Float), let z = make(tw, th, .rgba16Float) else { return nil }
            (tile, wide, other) = (x, y, z)
        }
    }
    fileprivate static let tile = 16

    private init?() {
        guard let d = MTLCreateSystemDefaultDevice(), let q = d.makeCommandQueue(),
              let lib = try? d.makeLibrary(source: Self.source, options: nil) else { return nil }
        func pipe(_ n: String) -> MTLComputePipelineState? { lib.makeFunction(name: n).flatMap { try? d.makeComputePipelineState(function: $0) } }
        guard let a = pipe("shrinkColor"), let b = pipe("shrinkGray"), let c = pipe("halfGray"), let e = pipe("match"), let f = pipe("calm"),
              let g = pipe("tiles"), let h = pipe("widest"), let i = pipe("smear"), let m = pipe("mirror"), let j = pipe("between") else { return nil }
        (device, queue) = (d, q)
        (shrink, gray, half, match, median, tiles, widest, mirror, smear, between) = (a, b, c, e, f, g, h, m, i, j)
        CVMetalTextureCacheCreate(nil, nil, d, nil, &cache)
    }

    // MARK: Keeping up

    /// A Mac with a small graphics chip draws it smaller when it takes too long (milliseconds of the GPU's time).
    static let sizes: [CGFloat] = [1, 0.7, 0.5]
    static let tooLong = 9.0, easy = 3.0
    private var step = 0, middle = 0.0, counted = 0
    /// What a picture takes the GPU now, on average.
    var takes: Double { lock.withLock { middle } }

    /// The size to go on with after `counted` pictures of `middle` ms.
    static func next(_ step: Int, _ middle: Double, _ counted: Int) -> Int {
        guard counted >= 8 else { return step }
        return middle > tooLong ? min(step + 1, sizes.count - 1) : middle < easy ? max(step - 1, 0) : step
    }
    private func measured(_ ms: Double) {
        middle = counted == 0 ? ms : middle * 0.8 + ms * 0.2
        counted += 1
        let n = Self.next(step, middle, counted)
        if n != step { (step, counted) = (n, 0) }
    }

    // MARK: What it is asked for

    /// `cur` smeared along its movement, `strength` 0...1. nil when it can't (a kind of frame it doesn't know).
    func blur(cur: CVPixelBuffer, prev: CVPixelBuffer?, next: CVPixelBuffer?, strength: Double, work: CGSize) -> CIImage? {
        guard prev != nil || next != nil else { return nil }
        return draw(cur, [prev, next], work) { e, r, out in
            self.set(e, self.tiles, [r.flow[0][0], r.flow[1][0], r.tile])
            self.go(e, r.tile)
            self.set(e, self.widest, [r.tile, r.wide, r.other, r.flow[0][0], r.flow[1][0]])
            self.go(e, r.wide)
            self.set(e, self.smear, [r.small[0], r.flow[0][0], r.flow[1][0], r.wide, r.other, out])
            let s = Float(max(strength, 0)) * Self.shutter
            var sides = SIMD2<Float>(s, s)
            e.setBytes(&sides, length: MemoryLayout<SIMD2<Float>>.size, index: 0)
            self.go(e, out)
        }
    }

    /// A frame `phase` (0...1) of the way from `cur` to `next`.
    func between(cur: CVPixelBuffer, next: CVPixelBuffer, phase: Double, work: CGSize) -> CIImage? {
        draw(cur, [next], work, back: true) { e, r, out in
            self.set(e, self.between, [r.small[0], r.small[1], r.flow[0][0], r.flow[1][0], out])
            var p = Float(min(max(phase, 0), 1))
            e.setBytes(&p, length: 4, index: 0)
            self.go(e, out)
        }
    }

    // MARK: One picture

    /// Finds the movement from `cur` to each of `others` (`back`: and from the first of them to `cur`), then `last` draws.
    private func draw(_ cur: CVPixelBuffer, _ others: [CVPixelBuffer?], _ work: CGSize, back: Bool = false,
                      last: (MTLComputeCommandEncoder, Room, MTLTexture) -> Void) -> CIImage? {
        lock.lock()
        defer { lock.unlock() }
        let k = Self.sizes[step], w = Int(work.width * k / 2) * 2, h = Int(work.height * k / 2) * 2, kind = CVPixelBufferGetPixelFormatType(cur)
        guard w >= 16, h >= 16, kind == kCVPixelFormatType_32BGRA || kind == kCVPixelFormatType_64RGBAHalf else { return nil }
        let format: MTLPixelFormat = kind == kCVPixelFormatType_32BGRA ? .bgra8Unorm : .rgba16Float
        let key = "\(w)x\(h) \(kind)"
        if room?.key != key { room = Room(device, key: key, width: w, height: h, format: format) }
        guard let r = room, let pb = buffer(w, h, kind, key), let out = texture(pb, format), let src = texture(cur, format),
              let c = queue.makeCommandBuffer(), let e = c.makeComputeCommandEncoder() else { return nil }
        // (the frames and the finished picture have to outlive the GPU's work, it ends inside this call)
        var kept: [Any] = [src, out]
        func take(_ t: CVMetalTexture, _ at: Int, color: Bool) {
            let m = CVMetalTextureGetTexture(t)!
            if color { set(e, shrink, [m, r.small[at]]); go(e, r.small[at]) }
            set(e, gray, [m, r.gray[at][0]])
            go(e, r.gray[at][0])
            for l in 1...Self.halvings { set(e, half, [r.gray[at][l - 1], r.gray[at][l]]); go(e, r.gray[at][l]) }
        }
        take(src, 0, color: true)
        for (k, o) in others.enumerated() {
            guard let o else { continue }
            guard CVPixelBufferGetPixelFormatType(o) == kind, let t = texture(o, format) else { e.endEncoding(); return nil }
            kept.append(t)
            take(t, k + 1, color: back)
            find(e, r, from: 0, to: k + 1, into: k)
            if back { find(e, r, from: k + 1, to: 0, into: 1) }
        }
        // only one side is known: it moved the same way on the other one (Apple's engine does that too)
        if !back, let one = others.firstIndex(where: { $0 != nil }), others.contains(where: { $0 == nil }) {
            set(e, mirror, [r.flow[one][0], r.flow[1 - one][0]])
            go(e, r.flow[1 - one][0])
        }
        last(e, r, CVMetalTextureGetTexture(out)!)
        e.endEncoding()
        c.commit()
        c.waitUntilCompleted()
        guard c.status == .completed else { return nil }
        measured((c.gpuEndTime - c.gpuStartTime) * 1000)
        withExtendedLifetime(kept) {}
        CVBufferPropagateAttachments(cur, pb)
        let img = CIImage(cvPixelBuffer: pb, options: [.colorSpace: FrameCompositor.space(of: cur)])
        // as big as the frame it came from, so the rest of the drawing doesn't change
        let sx = CGFloat(CVPixelBufferGetWidth(cur)) / CGFloat(w), sy = CGFloat(CVPixelBufferGetHeight(cur)) / CGFloat(h)
        return abs(sx - 1) < 0.0001 && abs(sy - 1) < 0.0001 ? img : img.transformed(by: CGAffineTransform(scaleX: sx, y: sy))
    }

    private func find(_ e: MTLComputeCommandEncoder, _ r: Room, from a: Int, to b: Int, into d: Int) {
        for l in stride(from: Self.halvings, through: 0, by: -1) {
            let first = l == Self.halvings
            set(e, match, [r.gray[a][l], r.gray[b][l], first ? r.flow[d][l] : r.flow[d][l + 1], r.spare[d][l]])
            var look = SIMD2<Int32>(first ? Self.reach : 0, l == 0 ? 1 : 0)
            e.setBytes(&look, length: MemoryLayout<SIMD2<Int32>>.size, index: 0)
            go(e, r.spare[d][l])
            set(e, median, [r.spare[d][l], r.flow[d][l]])
            go(e, r.flow[d][l])
        }
    }

    private func set(_ e: MTLComputeCommandEncoder, _ p: MTLComputePipelineState, _ t: [MTLTexture]) {
        e.setComputePipelineState(p)
        for (k, x) in t.enumerated() { e.setTexture(x, index: k) }
    }
    private func go(_ e: MTLComputeCommandEncoder, _ over: MTLTexture) {
        // (every step waits for the one before by itself: the encoder is a serial one)
        e.dispatchThreadgroups(MTLSize(width: (over.width + 7) / 8, height: (over.height + 7) / 8, depth: 1),
                               threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
    }

    private func texture(_ pb: CVPixelBuffer, _ f: MTLPixelFormat) -> CVMetalTexture? {
        guard let cache else { return nil }
        var t: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(nil, cache, pb, nil, f, CVPixelBufferGetWidth(pb), CVPixelBufferGetHeight(pb), 0, &t)
        return t.flatMap { CVMetalTextureGetTexture($0) == nil ? nil : $0 }
    }
    private func buffer(_ w: Int, _ h: Int, _ kind: OSType, _ key: String) -> CVPixelBuffer? {
        if pools[key] == nil {
            if pools.count > 3 { pools = [:] }
            let a: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kind, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](), kCVPixelBufferMetalCompatibilityKey as String: true,
            ]
            var p: CVPixelBufferPool?
            CVPixelBufferPoolCreate(nil, nil, a as CFDictionary, &p)
            pools[key] = p
        }
        var b: CVPixelBuffer?
        if let p = pools[key] { CVPixelBufferPoolCreatePixelBuffer(nil, p, &b) }
        return b
    }

    // MARK: The GPU's part

    /// Vectors are in parts of the picture's width and height, so they mean the same at every size.
    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    constexpr sampler lin(coord::normalized, address::clamp_to_edge, filter::linear);
    constexpr sampler near(coord::normalized, address::clamp_to_edge, filter::nearest);
    #define INSIDE(o) if (p.x >= o.get_width() || p.y >= o.get_height()) return; float2 px = 1.0 / float2(o.get_width(), o.get_height()); float2 uv = (float2(p) + 0.5) * px;

    static float4 box(texture2d<float> s, float2 uv, float2 px) {
        float4 c = 0;
        for (int y = 0; y < 4; y++) for (int x = 0; x < 4; x++) c += s.sample(lin, uv + (float2(x, y) - 1.5) * 0.25 * px);
        return c / 16;
    }
    kernel void shrinkColor(texture2d<float> s [[texture(0)]], texture2d<float, access::write> o [[texture(1)]], uint2 p [[thread_position_in_grid]]) {
        INSIDE(o)
        if (s.get_width() == o.get_width() && s.get_height() == o.get_height()) { o.write(s.read(p), p); return; }
        o.write(box(s, uv, px), p);
    }
    kernel void shrinkGray(texture2d<float> s [[texture(0)]], texture2d<float, access::write> o [[texture(1)]], uint2 p [[thread_position_in_grid]]) {
        INSIDE(o)
        o.write(float4(dot(box(s, uv, px).rgb, float3(0.25, 0.6, 0.15))), p);
    }
    kernel void halfGray(texture2d<float> s [[texture(0)]], texture2d<float, access::write> o [[texture(1)]], uint2 p [[thread_position_in_grid]]) {
        INSIDE(o)
        o.write(s.sample(lin, uv), p);
    }

    // Where the surroundings of a point went. look.x: the coarsest copy tries everything that far around, the finer ones
    // go on from what their coarser one found. look.y: the finest one, down to a quarter of a pixel.
    kernel void match(texture2d<float> a [[texture(0)]], texture2d<float> b [[texture(1)]], texture2d<float> coarse [[texture(2)]],
                      texture2d<float, access::write> o [[texture(3)]], constant int2 &look [[buffer(0)]], uint2 p [[thread_position_in_grid]]) {
        INSIDE(o)
        float2 g = 1.0 / float2(a.get_width(), a.get_height());
        float own[25];
        for (int y = -2; y <= 2; y++) for (int x = -2; x <= 2; x++) own[(y + 2) * 5 + x + 2] = a.sample(lin, uv + float2(x, y) * g).r;
        #define COST(v, to) { float2 w = (v); float s = 0; \\
            for (int y = -2; y <= 2; y++) for (int x = -2; x <= 2; x++) s += abs(b.sample(lin, uv + w + float2(x, y) * g).r - own[(y + 2) * 5 + x + 2]); \\
            s += 0.02 * length((w - (to)) / g); \\
            if (s < best) { best = s; v0 = w; } }
        float best = 1e9;
        float2 v0 = 0;
        if (look.x > 0) {
            for (int y = -look.x; y <= look.x; y++) for (int x = -look.x; x <= look.x; x++) COST(float2(x, y) * g, float2(0))
        } else {
            float2 c = 1.0 / float2(coarse.get_width(), coarse.get_height()), from = coarse.sample(lin, uv).rg;
            COST(from, from)
            COST(float2(0), from)
            for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) COST(coarse.sample(near, uv + float2(x, y) * c).rg, from)
            float2 at = v0;
            for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) if (x != 0 || y != 0) COST(at + float2(x, y) * g, from)
            at = v0;
            for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) if (x != 0 || y != 0) COST(at + 0.5 * float2(x, y) * g, from)
            if (look.y > 0) {
                at = v0;
                for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) if (x != 0 || y != 0) COST(at + 0.25 * float2(x, y) * g, from)
            }
        }
        o.write(float4(v0, 0, 0), p);
    }

    // The middle one of nine: a point that got lost goes with its neighbours.
    kernel void calm(texture2d<float> s [[texture(0)]], texture2d<float, access::write> o [[texture(1)]], uint2 p [[thread_position_in_grid]]) {
        INSIDE(o)
        float2 v[9];
        for (int y = 0; y < 3; y++) for (int x = 0; x < 3; x++) v[y * 3 + x] = s.sample(near, uv + (float2(x, y) - 1) * px).rg;
        float least = 1e9;
        float2 mid = v[4];
        for (int i = 0; i < 9; i++) {
            float d = 0;
            for (int j = 0; j < 9; j++) d += length(v[i] - v[j]);
            if (d < least) { least = d; mid = v[i]; }
        }
        o.write(float4(mid, 0, 0), p);
    }

    kernel void mirror(texture2d<float> s [[texture(0)]], texture2d<float, access::write> o [[texture(1)]], uint2 p [[thread_position_in_grid]]) {
        if (p.x < o.get_width() && p.y < o.get_height()) o.write(-s.read(p), p);
    }

    // The biggest movement in each tile, then around it: what may be smeared over a point from its surroundings.
    kernel void tiles(texture2d<float> a [[texture(0)]], texture2d<float> b [[texture(1)]], texture2d<float, access::write> o [[texture(2)]], uint2 p [[thread_position_in_grid]]) {
        if (p.x >= o.get_width() || p.y >= o.get_height()) return;
        float4 most = 0;
        float l = -1;
        for (uint y = 0; y < 16; y++) for (uint x = 0; x < 16; x++) {
            uint2 q = p * 16 + uint2(x, y);
            if (q.x >= a.get_width() || q.y >= a.get_height()) continue;
            float4 v = float4(a.read(q).rg, b.read(q).rg);
            float d = dot(v, v);
            if (d > l) { l = d; most = v; }
        }
        o.write(most, p);
    }
    // `o`: the biggest one around, `u`: the one that differs from it the most (what is behind it, or in front).
    kernel void widest(texture2d<float> a [[texture(0)]], texture2d<float, access::write> o [[texture(1)]], texture2d<float, access::write> u [[texture(2)]],
                       texture2d<float> before [[texture(3)]], texture2d<float> after [[texture(4)]], uint2 p [[thread_position_in_grid]]) {
        if (p.x >= o.get_width() || p.y >= o.get_height()) return;
        float4 most = 0, far = 0;
        float l = -1;
        for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
            int2 q = clamp(int2(p) + int2(x, y), int2(0), int2(a.get_width(), a.get_height()) - 1);
            float4 v = a.read(uint2(q));
            float d = dot(v, v);
            if (d > l) { l = d; most = v; }
        }
        l = -1;
        for (int y = -8; y < 24; y += 3) for (int x = -8; x < 24; x += 3) {
            int2 q = clamp(int2(p) * 16 + int2(x, y), int2(0), int2(before.get_width(), before.get_height()) - 1);
            float4 v = float4(before.read(uint2(q)).rg, after.read(uint2(q)).rg);
            float d = distance_squared(v, most);
            if (d > l) { l = d; far = v; }
        }
        o.write(most, p);
        u.write(far, p);
    }

    // What passes over each point while the shutter is open: for moments across the exposure, which point of the frame
    // is here by then, tried from where the point itself and the movements around it would have it come from.
    // sides: how much of the movement from the frame before and to the one after belongs to the exposure.
    kernel void smear(texture2d<float> c [[texture(0)]], texture2d<float> before [[texture(1)]], texture2d<float> after [[texture(2)]],
                      texture2d<float> wide [[texture(3)]], texture2d<float> other [[texture(4)]], texture2d<float, access::write> o [[texture(5)]],
                      constant float2 &sides [[buffer(0)]], uint2 p [[thread_position_in_grid]]) {
        INSIDE(o)
        float2 size = float2(o.get_width(), o.get_height());
        float noise = fract(52.9829189 * fract(dot(float2(p), float2(0.06711056, 0.00583715))));
        float2 tile = 1.0 / float2(wide.get_width(), wide.get_height());
        float2 there = uv + (noise - 0.5) * 0.5 * tile;   // (the edge between two tiles is broken up, it would be seen)
        float4 ways[3] = { float4(before.sample(lin, uv).rg, after.sample(lin, uv).rg), wide.sample(near, there), other.sample(near, there) };
        float4 here = c.sample(lin, uv);
        float longest = 0;
        for (int j = 0; j < 3; j++) longest = max(longest, max(length(ways[j].xy * size) * sides.x, length(ways[j].zw * size) * sides.y));
        if (longest < 0.4) { o.write(here, p); return; }
        int n = clamp(int(longest) + 3, 5, 21);
        float4 sum = 0;
        for (int i = 0; i < n; i++) {
            float t = (float(i) + 0.5 + (noise - 0.5) * 0.9) / float(n) * (sides.x + sides.y) - sides.x;
            float k = abs(t), all = 0.02;
            float4 color = here * all;
            for (int j = 0; j < 3; j++) {
                float2 v = t < 0 ? ways[j].xy : ways[j].zw, at = uv - v * k;
                for (int m = 0; m < 2; m++) { v = (t < 0 ? before : after).sample(lin, at).rg; at = m == 0 ? uv - v * k : at; }
                float miss = length((at + v * k - uv) * size);
                float w = (j == 0 ? 1.0 : 1.0) * exp(-miss * miss * 0.5);
                color += w * c.sample(lin, at);
                all += w;
            }
            sum += color / all;
        }
        o.write(sum / float(n), p);
    }

    // A frame a part of the way between two.
    kernel void between(texture2d<float> a [[texture(0)]], texture2d<float> b [[texture(1)]], texture2d<float> there [[texture(2)]],
                        texture2d<float> back [[texture(3)]], texture2d<float, access::write> o [[texture(4)]],
                        constant float &k [[buffer(0)]], uint2 p [[thread_position_in_grid]]) {
        INSIDE(o)
        float2 v = there.sample(lin, uv).rg, u = back.sample(lin, uv).rg;
        for (int i = 0; i < 3; i++) { v = there.sample(lin, uv - v * k).rg; u = back.sample(lin, uv - u * (1 - k)).rg; }
        float4 a0 = a.sample(lin, uv - v * k), b0 = b.sample(lin, uv + v * (1 - k));
        float4 a1 = a.sample(lin, uv + u * k), b1 = b.sample(lin, uv - u * (1 - k));
        float e0 = length(a0.rgb - b0.rgb) + 0.004, e1 = length(a1.rgb - b1.rgb) + 0.004;
        float w = e0 * e0 / (e0 * e0 + e1 * e1);
        float4 moved = mix(mix(a0, b0, k), mix(a1, b1, k), w);
        // (nothing matches, another shot for one: one goes over into the other in its place)
        float lost = smoothstep(0.15, 0.35, min(e0, e1));
        o.write(mix(moved, mix(a.sample(lin, uv), b.sample(lin, uv), k), lost), p);
    }
    """
}
