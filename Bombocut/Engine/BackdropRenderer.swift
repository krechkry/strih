import CoreImage
import Metal
import simd

/// Draws what is around a clip when it isn't one color (`Backdrop`): the clip's own picture blurred, or its glow. Both
/// are worked out in a few pixels and only then made as big as the canvas, so 4K costs about the same as Full HD.
enum BackdropRenderer {
    // MARK: Blurred video

    /// How the picture lies in its file and which part of it is shown.
    struct Shown {
        var orientation: CGImagePropertyOrientation
        /// What the crop keeps, 0...1, top left (`CropRect.keptBox`).
        var kept = CGRect(x: 0, y: 0, width: 1, height: 1)
        var flip: (x: CGFloat, y: CGFloat) = (1, 1)
        /// Quarter turns, clockwise.
        var turns = 0
        var desqueeze: CGFloat = 1
        var stab: StabPose? = nil
    }

    /// The picture over the whole canvas, blurred. `grade`: its key, colors and filter, on the small picture.
    static func blurred(_ source: CIImage, _ s: Shown, _ drop: Backdrop, size: CGSize, hdr: Bool = false, grade: (CIImage) -> CIImage) -> CIImage? {
        let e = source.extent, frame = CGRect(origin: .zero, size: size)
        guard e.width > 1, e.height > 1, e.width.isFinite, e.height.isFinite, size.width > 1, size.height > 1 else { return nil }
        let lying = [.left, .right].contains(s.orientation)
        let w: CGFloat = lying ? e.height : e.width, h: CGFloat = lying ? e.width : e.height
        let d = max(s.desqueeze, 0.01), odd = s.turns % 2 != 0
        let keptW: CGFloat = s.kept.width * w * d, keptH: CGFloat = s.kept.height * h
        let bw: CGFloat = odd ? keptH : keptW, bh: CGFloat = odd ? keptW : keptH
        let cover: CGFloat = max(size.width / max(bw, 1e-3), size.height / max(bh, 1e-3)) * CGFloat(drop.zoom)
        // a blur of this many pixels is made in a picture where it is `fine` of them
        let sigma: CGFloat = CGFloat(drop.sigma) * min(size.width, size.height), fine: CGFloat = 4
        let q: CGFloat = sigma > fine ? fine / sigma : 1
        let k: CGFloat = min(1, cover * q * max(d, 1))
        let small = Shrink.down(source.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY)),
                                to: (max(4, Int((e.width * k).rounded(.up))), max(4, Int((e.height * k).rounded(.up)))))
        var img = grade(small).oriented(s.orientation)
        let o = img.extent
        img = img.transformed(by: CGAffineTransform(translationX: -o.minX, y: -o.minY))
        let own = CGSize(width: o.width, height: o.height)
        if let stab = s.stab { img = FrameCompositor.steadied(img, stab, own).composited(over: img) }
        let box = CGRect(x: s.kept.minX * own.width, y: (1 - s.kept.maxY) * own.height,
                         width: s.kept.width * own.width, height: s.kept.height * own.height)
        // the edge pixels go on past the box, so the blur never mixes in anything else
        let sx: CGFloat = w / own.width * d * cover * q, sy: CGFloat = h / own.height * cover * q
        let put = CGAffineTransform(translationX: -box.midX, y: -box.midY)
            .concatenating(CGAffineTransform(scaleX: sx * s.flip.x, y: sy * s.flip.y))
            .concatenating(CGAffineTransform(rotationAngle: -CGFloat(s.turns) * .pi / 2))
            .concatenating(CGAffineTransform(translationX: size.width * q / 2, y: size.height * q / 2))
        // (whole pixels only: half of one would be half see-through and go on like that)
        let x0 = box.minX.rounded(.up), y0 = box.minY.rounded(.up)
        let solid = CGRect(x: x0, y: y0, width: max(1, box.maxX.rounded(.down) - x0), height: max(1, box.maxY.rounded(.down) - y0))
        img = img.cropped(to: solid).clampedToExtent().transformed(by: put)
        guard sigma > 0.05 else { return img.cropped(to: frame) }
        img = img.applyingGaussianBlur(sigma: Double(sigma * q))
        if q < 1 {
            let low = CGRect(x: 0, y: 0, width: (size.width * q).rounded(.up) + 2, height: (size.height * q).rounded(.up) + 2)
            img = img.cropped(to: low).clampedToExtent().transformed(by: CGAffineTransform(scaleX: 1 / q, y: 1 / q))
        }
        return dithered(img.cropped(to: frame), frame, hdr: hdr)
    }

    // MARK: Glow

    /// Canvas pixels in one pixel of the glow while it is worked out.
    static func step(_ size: CGSize) -> CGFloat { max(max(size.width, size.height) / 160, 1) }

    /// The glow around a picture, see-through where it is gone.
    /// `placed`: the picture's calm colors where it lies on the canvas. `lines`: the lines around it, on the canvas (y up).
    static func glow(_ placed: CIImage, _ lines: [[CGPoint]], _ drop: Backdrop, size: CGSize) -> CIImage? {
        let frame = CGRect(origin: .zero, size: size)
        let g = step(size), long: CGFloat = max(size.width, size.height)
        var edges: [SIMD4<Float>] = []
        for line in lines {
            var area: CGFloat = 0
            for i in line.indices { let a = line[i], b = line[(i + 1) % line.count]; area += a.x * b.y - b.x * a.y }
            let way: CGFloat = area >= 0 ? 1 : -1
            let xs = line.map(\.x), ys = line.map(\.y)
            guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max() else { continue }
            let short: CGFloat = min(x1 - x0, y1 - y0)
            for p in BackdropShape.pieces(line, count: 72) {
                let dx = p.b.x - p.a.x, dy = p.b.y - p.a.y, len = max(hypot(dx, dy), 1e-6)
                // the color of a place on the edge is taken just inside the picture, that of the light further out deeper in it
                func inside(_ part: CGFloat) -> SIMD2<Float> {
                    let x: CGFloat = (p.a.x + p.b.x) / 2 - dy / len * short * part * way
                    let y: CGFloat = (p.a.y + p.b.y) / 2 + dx / len * short * part * way
                    return SIMD2(Float(x / g), Float(y / g))
                }
                let edge = inside(0.03), deep = inside(0.14), deeper = inside(0.28)
                edges.append(SIMD4(Float(p.a.x / g), Float(p.a.y / g), Float(p.b.x / g), Float(p.b.y / g)))
                edges.append(SIMD4(edge.x, edge.y, Float(len / g), 0))
                edges.append(SIMD4(deep.x, deep.y, deeper.x, deeper.y))
            }
        }
        guard !edges.isEmpty, edges.count < 3000, edges.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.z.isFinite && $0.w.isFinite }) else { return nil }
        let low = CGRect(x: 0, y: 0, width: (size.width / g).rounded(.up), height: (size.height / g).rounded(.up))
        // (a picture bigger than the canvas has edges outside of it)
        let seen = low.insetBy(dx: -(low.width / 2).rounded(.up), dy: -(low.height / 2).rounded(.up))
        let input = placed.transformed(by: CGAffineTransform(scaleX: 1 / g, y: 1 / g)).composited(over: CIImage(color: .clear).cropped(to: seen)).cropped(to: seen)
        let job = GlowKernel.Job(edges: edges, reach: Float(CGFloat(drop.distance) * long / g), soft: Float(0.012 * long / g))
        guard let out = try? GlowKernel.apply(withExtent: low, inputs: [input], arguments: ["job": job, "seen": seen]) else { return nil }
        return out.clampedToExtent().transformed(by: CGAffineTransform(scaleX: g, y: g)).cropped(to: frame)
    }

    // MARK: No bands

    /// A slow gradient written in 8 bits (10 in HDR) shows steps: a noise of about one step, always the same one, hides
    /// them.
    static func dithered(_ img: CIImage, _ frame: CGRect, hdr: Bool) -> CIImage {
        noise?.apply(extent: frame, arguments: [img, hdr ? 1.0 / 1023 : 1.0 / 255]) ?? img
    }

    private static let noise = CIColorKernel(source: """
    float bombograin(vec2 p) { return fract(52.9829189 * fract(dot(p, vec2(0.06711056, 0.00583715)))); }
    kernel vec4 bombodither(__sample s, float step)
    {
        vec2 p = floor(destCoord());
        float n = bombograin(p) + bombograin(p + vec2(47.0, 17.0)) - 1.0;
        return vec4(s.rgb + vec3(n * step) * s.a, s.a);
    }
    """)
}

extension CropRect {
    /// The part of the picture the crop leaves, 0...1 from the top left: the box around an ellipse or a drawn shape, all
    /// of it when the shape is cut out of the picture.
    func keptBox(aspect: Double) -> CGRect {
        let all = CGRect(x: 0, y: 0, width: 1, height: 1)
        var r = all
        switch kind {
        case .rect: r = rect
        case .ellipse:
            if invert { return all }
            let e = ellipse(aspect: aspect)
            r = CGRect(x: e.cx - e.rx, y: e.cy - e.ry, width: e.rx * 2, height: e.ry * 2)
        case .curve:
            let pts = shapes.filter { $0.drawn && !$0.isHole }.flatMap(\.points)
            guard !invert, let x0 = pts.map(\.x).min(), let x1 = pts.map(\.x).max(), let y0 = pts.map(\.y).min(), let y1 = pts.map(\.y).max() else { return all }
            r = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
        }
        let cut = r.intersection(all)
        guard !cut.isNull, cut.width > 0.02, cut.height > 0.02 else { return all }
        return cut
    }

    /// The lines around what the crop keeps, in the pixels of an upright picture (y up).
    func outlines(_ size: CGSize) -> [[CGPoint]] {
        let w = size.width, h = size.height
        func box(_ r: CGRect) -> [[CGPoint]] {
            let x0 = r.minX * w, x1 = r.maxX * w, y0 = (1 - r.maxY) * h, y1 = (1 - r.minY) * h
            return [[CGPoint(x: x0, y: y0), CGPoint(x: x1, y: y0), CGPoint(x: x1, y: y1), CGPoint(x: x0, y: y1)]]
        }
        let all = box(CGRect(x: 0, y: 0, width: 1, height: 1))
        switch kind {
        case .rect: return box(rect)
        case .ellipse:
            if invert { return all }
            let e = ellipse(aspect: Double(w / max(h, 1)))
            guard let now = e.grown(growth, feather: feather, w, h) else { return [] }
            return [(0..<48).map { i in
                let a: Double = Double(i) / 48 * 2 * .pi
                return CGPoint(x: e.cx * w + cos(a) * now.rx, y: (1 - e.cy) * h + sin(a) * now.ry)
            }]
        case .curve:
            if invert { return all }
            let drawn = shapes.filter { $0.drawn && !$0.isHole }
            let lines = drawn.prefix(8).map { s in
                CropCurve.path(s.points.map { CGPoint(x: $0.x * w, y: (1 - $0.y) * h) }, corners: s.corners, choppy: choppy).points(6)
            }.filter { $0.count >= 3 }
            return lines.isEmpty ? all : lines
        }
    }
}

extension CGPath {
    /// The line as points, `per` of them on every curved piece.
    fileprivate func points(_ per: Int) -> [CGPoint] {
        var out: [CGPoint] = []
        applyWithBlock { e in
            let p = e.pointee.points
            switch e.pointee.type {
            case .moveToPoint, .addLineToPoint: out.append(p[0])
            case .addCurveToPoint:
                guard let a = out.last else { return }
                for i in 1...per {
                    let t = CGFloat(i) / CGFloat(per), u: CGFloat = 1 - t
                    let k0: CGFloat = u * u * u, k1: CGFloat = 3 * u * u * t, k2: CGFloat = 3 * u * t * t, k3: CGFloat = t * t * t
                    let x: CGFloat = a.x * k0 + p[0].x * k1 + p[1].x * k2 + p[2].x * k3
                    let y: CGFloat = a.y * k0 + p[0].y * k1 + p[1].y * k2 + p[2].y * k3
                    out.append(CGPoint(x: x, y: y))
                }
            default: break
            }
        }
        // (closed by whoever reads it)
        if out.count > 1, let a = out.first, let b = out.last, hypot(a.x - b.x, a.y - b.y) < 1e-3 { out.removeLast() }
        return out
    }
}

/// A picture made much smaller, every pixel of it counted (Core Image's own scaling reads only a few and the result
/// would flicker). The picture's corner is at 0, 0, and so is the result's.
enum Shrink {
    static func down(_ img: CIImage, to size: (w: Int, h: Int)) -> CIImage {
        var out = img
        var w = img.extent.width, h = img.extent.height
        guard let kernel, w.isFinite, h.isFinite, w >= 1, h >= 1 else { return img }
        // at most eight times smaller at once: that is what sixteen reads between pixels cover
        while w > CGFloat(size.w) * 1.001 || h > CGFloat(size.h) * 1.001 {
            let nw = max(CGFloat(size.w), (w / 8).rounded(.up)), nh = max(CGFloat(size.h), (h / 8).rounded(.up))
            let kx: CGFloat = w / min(nw, w.rounded(.up)), ky: CGFloat = h / min(nh, h.rounded(.up))
            let to = CGRect(x: 0, y: 0, width: min(nw, w.rounded(.up)), height: min(nh, h.rounded(.up)))
            let all = CGRect(x: 0, y: 0, width: w, height: h)
            guard let next = kernel.apply(extent: to, roiCallback: { _, r in
                CGRect(x: r.minX * kx, y: r.minY * ky, width: r.width * kx, height: r.height * ky).insetBy(dx: -2, dy: -2).intersection(all)
            }, arguments: [out, CIVector(x: kx, y: ky), CIVector(x: w - 0.5, y: h - 0.5)]) else { return out }
            out = next
            (w, h) = (to.width, to.height)
        }
        return out
    }

    private static let kernel: CIKernel? = CIKernel(source: """
    kernel vec4 bomboshrink(sampler s, vec2 k, vec2 most)
    {
        vec2 at = floor(destCoord()) * k;
        vec4 sum = vec4(0.0);
        for (float y = 0.5; y < 4.0; y += 1.0) {
            for (float x = 0.5; x < 4.0; x += 1.0) {
                vec2 p = clamp(at + vec2(x, y) * 0.25 * k, vec2(0.5), most);
                sum += sample(s, samplerTransform(s, p));
            }
        }
        return sum / 16.0;
    }
    """)
}

/// The glow itself, in one pass: every pixel looks at all pieces of the picture's edge. The nearer a piece, the more its
/// color counts, so right at the picture there is the color of that very place and further out they flow together, with
/// more and more of the light from deeper in the picture (a dark rim alone would make no glow). How
/// much of it is left goes by the distance to the picture alone, so it doesn't jump when the picture moves.
final class GlowKernel: CIImageProcessorKernel {
    final class Job: @unchecked Sendable {
        let edges: [SIMD4<Float>]
        let reach: Float
        let soft: Float
        init(edges: [SIMD4<Float>], reach: Float, soft: Float) { (self.edges, self.reach, self.soft) = (edges, reach, soft) }
    }

    override class var outputFormat: CIFormat { .RGBAh }
    override class func formatForInput(at input: Int32) -> CIFormat { .RGBAh }
    override class func roi(forInput input: Int32, arguments: [String: Any]?, outputRect: CGRect) -> CGRect {
        arguments?["seen"] as? CGRect ?? outputRect
    }

    private struct Put {
        var input: SIMD4<Float>        // where the input lies: x, top, width, height
        var output: SIMD2<Float>       // the left and the top of the output
        var count: UInt32
        var reach: Float
        var soft: Float
        var deep: Float = 0.7          // how much of the far light comes from deeper in the picture
    }

    override class func process(with inputs: [any CIImageProcessorInput]?, arguments: [String: Any]?, output: any CIImageProcessorOutput) throws {
        guard let input = inputs?.first, let job = arguments?["job"] as? Job, let from = input.metalTexture, let to = output.metalTexture,
              let buffer = output.metalCommandBuffer, let pipe = pipe(buffer.device), let enc = buffer.makeComputeCommandEncoder() else {
            throw CocoaError(.featureUnsupported)
        }
        let i = input.region, o = output.region
        var put = Put(input: SIMD4(Float(i.minX), Float(i.maxY), Float(i.width), Float(i.height)),
                      output: SIMD2(Float(o.minX), Float(o.maxY)), count: UInt32(job.edges.count / 3), reach: max(job.reach, 0.01), soft: job.soft)
        enc.setComputePipelineState(pipe)
        enc.setTexture(from, index: 0)
        enc.setTexture(to, index: 1)
        enc.setBytes(&put, length: MemoryLayout<Put>.stride, index: 0)
        if let b = buffer.device.makeBuffer(bytes: job.edges, length: job.edges.count * 16, options: .storageModeShared) { enc.setBuffer(b, offset: 0, index: 1) }
        let w = pipe.threadExecutionWidth
        let groups = MTLSize(width: (to.width + w - 1) / w, height: (to.height + 7) / 8, depth: 1)
        enc.dispatchThreadgroups(groups, threadsPerThreadgroup: MTLSize(width: w, height: 8, depth: 1))
        enc.endEncoding()
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var made: [UInt64: MTLComputePipelineState] = [:]
    private static func pipe(_ device: any MTLDevice) -> MTLComputePipelineState? {
        lock.lock()
        defer { lock.unlock() }
        if let p = made[device.registryID] { return p }
        guard let f = try? device.makeLibrary(source: source, options: nil).makeFunction(name: "bomboglow"),
              let p = try? device.makeComputePipelineState(function: f) else { return nil }
        made[device.registryID] = p
        return p
    }

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct Put { float4 input; float2 output; uint count; float reach; float soft; float deep; };
    kernel void bomboglow(texture2d<float> from [[texture(0)]], texture2d<float, access::write> to [[texture(1)]],
                          constant Put &p [[buffer(0)]], constant float4 *edges [[buffer(1)]], uint2 g [[thread_position_in_grid]])
    {
        if (g.x >= to.get_width() || g.y >= to.get_height()) { return; }
        constexpr sampler smooth(filter::linear, address::clamp_to_edge);
        float2 at = float2(p.output.x + float(g.x) + 0.5, p.output.y - float(g.y) - 0.5);
        float near = 1e12;
        bool inside = false;
        float4 sum = float4(0.0), deep = float4(0.0);
        float soft = p.soft * p.soft;
        for (uint i = 0; i < p.count; i++) {
            float4 e = edges[i * 3], c = edges[i * 3 + 1], q = edges[i * 3 + 2];
            float2 a = e.xy, d = e.zw - e.xy, v = at - a;
            float2 off = v - d * clamp(dot(v, d) / max(dot(d, d), 1e-9), 0.0, 1.0);
            float far = dot(off, off);
            near = min(near, far);
            if ((e.y > at.y) != (e.w > at.y) && at.x < a.x + v.y / d.y * d.x) { inside = !inside; }
            float2 uv = float2(c.x - p.input.x, p.input.y - c.y) / p.input.zw;
            float n = far + soft;
            float w = c.z / (n * sqrt(n));
            sum += from.sample(smooth, uv, level(0)) * w;
            float2 uv1 = float2(q.x - p.input.x, p.input.y - q.y) / p.input.zw, uv2 = float2(q.z - p.input.x, p.input.y - q.w) / p.input.zw;
            deep += (from.sample(smooth, uv1, level(0)) + from.sample(smooth, uv2, level(0))) * w * 0.5;
        }
        float x = inside ? 0.0 : clamp(sqrt(near) / p.reach, 0.0, 1.0);
        sum = mix(sum, deep, p.deep * smoothstep(0.0, 0.6, x));
        if (!(sum.a > 0.0)) { to.write(float4(0.0), g); return; }
        float u = 1.0 - x;
        float left = u * u * (0.35 + 0.65 * u);
        to.write(float4(sum.rgb / sum.a * left, left), g);
    }
    """
}
