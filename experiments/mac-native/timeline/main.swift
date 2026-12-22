// THROWAWAY: a native timeline drawn with Metal in an AppKit view, against the same thing with Core Graphics.
import AppKit
import Metal
import QuartzCore
setvbuf(stdout, nil, _IOLBF, 0)
func ms() -> Double { CACurrentMediaTime() * 1000 }
func pct(_ a: [Double], _ q: Double) -> Double { let s = a.sorted(); return s.isEmpty ? 0 : s[min(s.count - 1, Int(Double(s.count) * q))] }
struct Item { var start: Double, len: Double, track: Int, kind: Int, name: Int }   // kind 0 video 1 text 2 sound
let count = Int(CommandLine.arguments[1])!, real = CommandLine.arguments.contains("window"), cg = CommandLine.arguments.contains("cg")
var items: [Item] = []; let tracks = 9; var at = [Double](repeating: 0, count: tracks)
for i in 0..<count { let t = i % tracks; let len = 1.0 + Double((i * 7919) % 50) / 12; items.append(Item(start: at[t], len: len, track: t, kind: t < 2 ? 1 : t < 5 ? 0 : 2, name: i % 200)); at[t] += len + (t < 5 ? 0 : 0.3) }
let total = at.max()!
var byTrack = [[Item]](repeating: [], count: tracks); for i in items { byTrack[i.track].append(i) }
let W = 3840, H = 1400, rowH: Float = 130
let peaks: [Float] = (0..<200_000).map { Float(abs(sin(Double($0) * 0.13) * sin(Double($0) * 0.011))) }
/// only what is on screen, found by binary search
func visible(_ row: [Item], _ a: Double, _ b: Double) -> ArraySlice<Item> {
    var lo = 0, hi = row.count; while lo < hi { let m = (lo + hi) / 2; if row[m].start + row[m].len < a { lo = m + 1 } else { hi = m } }
    var e = lo; while e < row.count, row[e].start < b { e += 1 }; return row[lo..<e]
}
let dev = MTLCreateSystemDefaultDevice()!, queue = dev.makeCommandQueue()!
let src = """
#include <metal_stdlib>
using namespace metal;
struct Q { float4 r; float4 uv; float4 c; float4 p; };   // rect px, uv, colour, (radius, kind, slice, -)
struct V { float4 pos [[position]]; float2 uv; float2 px; float2 size; float4 c; float4 p [[flat]]; };
vertex V v(uint vid [[vertex_id]], uint i [[instance_id]], const device Q *q [[buffer(0)]], constant float2 &s [[buffer(1)]]) {
  float2 k = float2(vid & 1, vid >> 1); Q a = q[i]; float2 xy = a.r.xy + k * a.r.zw; V o;
  o.pos = float4(xy.x / s.x * 2 - 1, 1 - xy.y / s.y * 2, 0, 1); o.uv = a.uv.xy + k * a.uv.zw; o.px = k * a.r.zw; o.size = a.r.zw; o.c = a.c; o.p = a.p; return o; }
fragment float4 f(V in [[stage_in]], texture2d_array<float> th [[texture(0)]], texture2d<float> tx [[texture(1)]]) {
  constexpr sampler s(filter::linear); float4 c = in.c;
  if (in.p.y == 1) c = th.sample(s, in.uv, uint(in.p.z)); if (in.p.y == 2) { float a = tx.sample(s, in.uv).r; c = float4(in.c.rgb, in.c.a * a); }
  float2 h = in.size * 0.5, d = abs(in.px - h) - h + in.p.x; float m = length(max(d, 0.0)) + min(max(d.x, d.y), 0.0) - in.p.x; c.a *= saturate(0.5 - m); return c; }
"""
let lib = try! dev.makeLibrary(source: src, options: nil)
let pd = MTLRenderPipelineDescriptor(); pd.vertexFunction = lib.makeFunction(name: "v"); pd.fragmentFunction = lib.makeFunction(name: "f")
let ca = pd.colorAttachments[0]!; ca.pixelFormat = .bgra8Unorm; ca.isBlendingEnabled = true; ca.sourceRGBBlendFactor = .sourceAlpha; ca.destinationRGBBlendFactor = .oneMinusSourceAlpha; ca.sourceAlphaBlendFactor = .one; ca.destinationAlphaBlendFactor = .oneMinusSourceAlpha
let pipe = try! dev.makeRenderPipelineState(descriptor: pd)
struct Q { var r: SIMD4<Float>, uv: SIMD4<Float>, c: SIMD4<Float>, p: SIMD4<Float> }
// 256 small pictures (footage thumbnails) and 200 names in one texture
let td = MTLTextureDescriptor(); td.textureType = .type2DArray; td.pixelFormat = .bgra8Unorm; td.width = 160; td.height = 90; td.arrayLength = 256
let thumbs = dev.makeTexture(descriptor: td)!; var px = [UInt8](repeating: 255, count: 160 * 90 * 4)
for s in 0..<256 { for y in 0..<90 { for x in 0..<160 { let o = (y * 160 + x) * 4; px[o] = UInt8((x + s * 3) % 200); px[o + 1] = UInt8((y * 2 + s) % 180); px[o + 2] = UInt8((s * 5) % 160) } }; thumbs.replace(region: MTLRegionMake2D(0, 0, 160, 90), mipmapLevel: 0, slice: s, withBytes: px, bytesPerRow: 640, bytesPerImage: 0) }
let nd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: 1024, height: 200 * 32, mipmapped: false); let names = dev.makeTexture(descriptor: nd)!
let nameStr = (0..<200).map { ["C19\($0) mluvi do kamery", "Hudba \($0)", "TITULEK \($0)", "detail ruce \($0)"][$0 % 4] }
do { let c = CGContext(data: nil, width: 1024, height: 6400, bitsPerComponent: 8, bytesPerRow: 1024, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
    c.setFillColor(gray: 1, alpha: 1); for (i, n) in nameStr.enumerated() { let l = CTLineCreateWithAttributedString(NSAttributedString(string: n, attributes: [.font: NSFont.systemFont(ofSize: 22, weight: .medium), .foregroundColor: NSColor.white])); c.textPosition = CGPoint(x: 0, y: 6400 - i * 32 - 24); CTLineDraw(l, c) }
    names.replace(region: MTLRegionMake2D(0, 0, 1024, 6400), mipmapLevel: 0, withBytes: c.data!, bytesPerRow: 1024) }
let bufs = (0..<3).map { _ in dev.makeBuffer(length: 200_000 * MemoryLayout<Q>.stride, options: .storageModeShared)! }
func fill(_ b: MTLBuffer, _ off: Double, _ pps: Double) -> Int {
    let q = b.contents().bindMemory(to: Q.self, capacity: 200_000); var n = 0
    func add(_ x: Float, _ y: Float, _ w: Float, _ h: Float, _ c: SIMD4<Float>, _ p: SIMD4<Float>, _ uv: SIMD4<Float> = .init(0, 0, 1, 1)) { q[n] = Q(r: .init(x, y, w, h), uv: uv, c: c, p: p); n += 1 }
    let b2 = off + Double(W) / pps
    for t in 0..<tracks { let y = Float(t) * (rowH + 8) + 60
        for it in visible(byTrack[t], off, b2) {
            let x = Float((it.start - off) * pps), w = max(1, Float(it.len * pps) - 2)
            add(x, y, w, rowH, it.kind == 0 ? .init(0.16, 0.18, 0.24, 1) : it.kind == 1 ? .init(0.42, 0.3, 0.5, 1) : .init(0.16, 0.34, 0.3, 1), .init(8, 0, 0, 0))
            if it.kind == 0, w > 30 { var u: Float = 0; let tw: Float = 160; while u < w { let cw = min(tw, w - u); if x + u + cw > 0, x + u < Float(W) { add(x + u, y + 34, cw, 90, .init(1, 1, 1, 1), .init(0, 1, Float((it.name + Int(u / tw)) % 256), 0), .init(0, 0, cw / tw, 1)) }; u += tw } }
            if it.kind == 2 { var u = max(0, -x); let e = min(w, Float(W) - x); while u < e { let k = Int((it.start * pps + Double(u)) / pps * 100); let a = peaks[abs(k) % peaks.count] * 80 + 2; add(x + u, y + 80 - a / 2, 3, a, .init(0.5, 0.95, 0.75, 1), .init(1, 0, 0, 0)); u += 4 } }
            if w > 60 { let tw = min(w - 16, 400); add(x + 10, y + 3, tw, 28, .init(1, 1, 1, 0.9), .init(0, 2, 0, 0), .init(0, Float(it.name) * 32 / 6400, tw / 1024, 28 / 6400)) }
            if it.name == 7 { add(x - 2, y - 2, w + 4, 4, .init(0.894, 1, 0.353, 1), .init(0, 0, 0, 0)) }
        } }
    var s = (off / 1).rounded(.up); let stepT = max(1, (120 / pps).rounded(.up)); s = (s / stepT).rounded(.up) * stepT
    while s < b2 { add(Float((s - off) * pps), 20, 2, 30, .init(1, 1, 1, 0.4), .init(0, 0, 0, 0)); s += stepT }
    return n
}
func drawInto(_ tex: MTLTexture, _ b: MTLBuffer, _ n: Int, _ cb: MTLCommandBuffer) {
    let rp = MTLRenderPassDescriptor(); rp.colorAttachments[0].texture = tex; rp.colorAttachments[0].loadAction = .clear; rp.colorAttachments[0].clearColor = .init(red: 0.05, green: 0.055, blue: 0.063, alpha: 1); rp.colorAttachments[0].storeAction = .store
    let e = cb.makeRenderCommandEncoder(descriptor: rp)!; e.setRenderPipelineState(pipe); e.setVertexBuffer(b, offset: 0, index: 0); var s = SIMD2<Float>(Float(W), Float(H)); e.setVertexBytes(&s, length: 8, index: 1)
    e.setFragmentTexture(thumbs, index: 0); e.setFragmentTexture(names, index: 1); if n > 0 { e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: n) }; e.endEncoding()
}
/// zoom from the whole project to close up and back, scrolling at the same time
let fit = Double(W) / total
func camera(_ k: Int, _ n: Int) -> (Double, Double) { let f = 0.5 - 0.5 * cos(Double(k) / Double(n) * 4 * .pi); let pps = fit * pow(max(1.01, 260 / fit), f); let mid = total * (0.3 + 0.4 * Double(k) / Double(n)); return (max(0, mid - Double(W) / 2 / pps), pps) }
var l = [0.0, 0, 0]; getloadavg(&l, 3)
print(String(format: "%d clips on %d tracks, %.0f min, timeline %d x %d px, load %.1f", count, tracks, total / 60, W, H, l[0]))
if cg {
    let c = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    let tc = CGContext(data: nil, width: 160, height: 90, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!; tc.setFillColor(red: 0.4, green: 0.3, blue: 0.2, alpha: 1); tc.fill(CGRect(x: 0, y: 0, width: 160, height: 90)); let img = tc.makeImage()!
    let lines = nameStr.map { CTLineCreateWithAttributedString(NSAttributedString(string: $0, attributes: [.font: NSFont.systemFont(ofSize: 22), .foregroundColor: NSColor.white])) }
    var a: [Double] = []
    for k in 0..<120 { let t0 = ms(); let (off, pps) = camera(k, 120); c.setFillColor(red: 0.05, green: 0.05, blue: 0.06, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: W, height: H))
        for t in 0..<tracks { let y = CGFloat(t) * 138 + 60; for it in visible(byTrack[t], off, off + Double(W) / pps) { let r = CGRect(x: (it.start - off) * pps, y: Double(y), width: max(1, it.len * pps - 2), height: 130)
            c.setFillColor(red: 0.2, green: 0.25, blue: 0.3, alpha: 1); c.addPath(CGPath(roundedRect: r, cornerWidth: min(8, r.width / 2), cornerHeight: 8, transform: nil)); c.fillPath()
            if it.kind == 0, r.width > 30 { var u = 0.0; while u < r.width { let q = CGRect(x: r.minX + u, y: y + 6, width: min(160, r.width - u), height: 90); if q.maxX > 0, q.minX < CGFloat(W) { c.saveGState(); c.clip(to: q); c.draw(img, in: CGRect(x: q.minX, y: q.minY, width: 160, height: 90)); c.restoreGState() }; u += 160 } }
            if it.kind == 2 { c.setFillColor(red: 0.5, green: 0.95, blue: 0.75, alpha: 1); var u = max(0, -r.minX); while u < min(r.width, CGFloat(W) - r.minX) { let h = CGFloat(peaks[Int(abs(r.minX + u)) % 9999]) * 80 + 2; c.fill(CGRect(x: r.minX + u, y: y + 50 - h / 2, width: 3, height: h)); u += 4 } }
            if r.width > 60 { c.textPosition = CGPoint(x: r.minX + 10, y: y + 106); CTLineDraw(lines[it.name], c) } } }
        a.append(ms() - t0) }
    print(String(format: "  Core Graphics: %.1f ms median, %.1f ms 95th, %.1f worst", pct(a, 0.5), pct(a, 0.95), a.max()!)); exit(0)
}
if !real {
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: W, height: H, mipmapped: false); d.usage = [.renderTarget, .shaderRead]; let tex = dev.makeTexture(descriptor: d)!
    var cpu: [Double] = [], gpu: [Double] = [], most = 0
    for k in 0..<600 { let (off, pps) = camera(k, 600); let t0 = ms(); let b = bufs[k % 3]; let n = fill(b, off, pps); most = max(most, n); let cb = queue.makeCommandBuffer()!; drawInto(tex, b, n, cb); cb.commit(); cpu.append(ms() - t0); cb.waitUntilCompleted(); gpu.append((cb.gpuEndTime - cb.gpuStartTime) * 1000) }
    print(String(format: "  Metal: CPU %.2f ms median, %.2f 95th, %.2f worst; GPU %.2f ms median, %.2f 95th; up to %d shapes in a frame", pct(cpu, 0.5), pct(cpu, 0.95), cpu.max()!, pct(gpu, 0.5), pct(gpu, 0.95), most))
    exit(0)
}
// a real window with a display link: how even the frames come
final class Tl: NSView { var link: CADisplayLink!; let ml = CAMetalLayer(); var k = 0, last = 0.0, gaps: [Double] = [], missed = 0; let sem = DispatchSemaphore(value: 3)
    override func makeBackingLayer() -> CALayer { ml.device = dev; ml.pixelFormat = .bgra8Unorm; ml.drawableSize = CGSize(width: W, height: H); return ml }
    func go() { link = displayLink(target: self, selector: #selector(tick)); link.add(to: .main, forMode: .common) }
    @objc func tick(_ d: CADisplayLink) { autoreleasepool {
        if last > 0 { let g = (d.timestamp - last) * 1000; gaps.append(g); if g > d.duration * 1500 { missed += 1 } }; last = d.timestamp
        sem.wait(); guard let dr = ml.nextDrawable() else { sem.signal(); return }
        let (off, pps) = camera(k, 600); let b = bufs[k % 3]; let n = fill(b, off, pps); let cb = queue.makeCommandBuffer()!; drawInto(dr.texture, b, n, cb); cb.present(dr); let s = sem; cb.addCompletedHandler { _ in s.signal() }; cb.commit(); k += 1
        if k == 600 { print(String(format: "  Window on a real display: %d frames at %.0f Hz, missed %d, worst gap %.1f ms", k, 1 / d.duration, missed, gaps.max()!)); exit(0) } } } }
let app = NSApplication.shared; app.setActivationPolicy(.accessory)
print("  screens:", NSScreen.screens.map { "\(Int($0.frame.width))x\(Int($0.frame.height)) @\($0.backingScaleFactor)x \($0.maximumFramesPerSecond) Hz" })
guard let scr = NSScreen.main else { print("  no display"); exit(0) }
let w = NSWindow(contentRect: NSRect(x: 20, y: 60, width: min(1920, scr.frame.width - 40), height: 700), styleMask: [.titled], backing: .buffered, defer: false); w.title = "Timeline (throwaway test)"
let v = Tl(frame: w.contentView!.bounds); v.wantsLayer = true; w.contentView = v; w.orderFrontRegardless(); v.go()
DispatchQueue.main.asyncAfter(deadline: .now() + 25) { print("  the display link gave only \(v.k) frames in 25 s (display asleep?)"); exit(0) }
app.run()
