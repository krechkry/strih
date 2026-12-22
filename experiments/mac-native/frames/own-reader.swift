// THROWAWAY: own frame source (sample cursor + VideoToolbox) instead of AVPlayer + AVComposition.
import AVFoundation
import VideoToolbox
import CoreImage
setvbuf(stdout, nil, _IOLBF, 0)
func now() -> Double { CFAbsoluteTimeGetCurrent() * 1000 }
func pct(_ a: [Double], _ q: Double) -> Double { let s = a.sorted(); return s.isEmpty ? 0 : s[min(s.count - 1, Int(Double(s.count) * q))] }

/// One open file with its own decoder. frame(at:) decodes from the nearest full picture before it, or just carries on.
final class Reader: @unchecked Sendable {
    let track: AVAssetTrack, gen: AVSampleBufferGenerator, fmt: CMFormatDescription
    var session: VTDecompressionSession!
    var cursor: AVSampleCursor?          // next sample to decode
    var cache: [Int64: CVPixelBuffer] = [:]; var order: [Int64] = []
    var decoded = 0; let lock = NSLock()
    init(_ u: URL) async throws {
        let a = AVURLAsset(url: u); track = try await a.loadTracks(withMediaType: .video)[0]; fmt = try await track.load(.formatDescriptions)[0]
        _ = try await a.load(.duration); gen = AVSampleBufferGenerator(asset: a, timebase: nil)
        let attrs = [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange, kCVPixelBufferMetalCompatibilityKey: true, kCVPixelBufferIOSurfacePropertiesKey: [:]] as [CFString: Any]
        VTDecompressionSessionCreate(allocator: nil, formatDescription: fmt, decoderSpecification: nil, imageBufferAttributes: attrs as CFDictionary, outputCallback: nil, decompressionSessionOut: &session)
    }
    static func key(_ t: CMTime) -> Int64 { Int64((t.seconds * 1000).rounded()) }
    private func put(_ k: Int64, _ b: CVPixelBuffer) { lock.lock(); cache[k] = b; order.append(k); if order.count > 30 { cache[order.removeFirst()] = nil }; lock.unlock() }
    private func got(_ k: Int64) -> CVPixelBuffer? { lock.lock(); defer { lock.unlock() }; return cache[k] }
    func frame(at t: Double) -> CVPixelBuffer? {
        guard let want = track.makeSampleCursor(presentationTimeStamp: CMTime(seconds: t + 0.001, preferredTimescale: 90000)) else { return nil }
        let k = Self.key(want.presentationTimeStamp)
        if let b = got(k) { return b }
        // carry on when the target is a little ahead of where the decoder is, else start at the full picture before it
        var from = want.copy() as! AVSampleCursor
        var back = 0
        while !from.currentSampleSyncInfo.sampleIsFullSync.boolValue, from.stepInDecodeOrder(byCount: -1) == -1 { back += 1 }
        if let c = cursor, c.decodeTimeStamp > from.decodeTimeStamp, c.decodeTimeStamp <= want.decodeTimeStamp { from = c }
        while true {
            let last = from.decodeTimeStamp >= want.decodeTimeStamp
            let req = AVSampleBufferRequest(start: from)
            guard let sb = try? gen.makeSampleBuffer(for: req) else { return nil }
            let pts = Self.key(from.presentationTimeStamp)
            decoded += 1
            VTDecompressionSessionDecodeFrame(session, sampleBuffer: sb, flags: [._EnableAsynchronousDecompression], infoFlagsOut: nil) { [weak self] st, _, img, _, _ in
                if st == noErr, let img { self?.put(pts, img) }
            }
            let more = from.stepInDecodeOrder(byCount: 1) == 1
            if last || !more { cursor = more ? from : nil; break }
        }
        VTDecompressionSessionWaitForAsynchronousFrames(session)
        return got(k)
    }
}

let home = URL(fileURLWithPath: CommandLine.arguments[1])
let files = ["C1946.MP4", "IMG_1816.MOV", "IMG_1817.MOV"].map { home.appendingPathComponent($0) }
var l = [0.0, 0, 0]; getloadavg(&l, 3); print(String(format: "load %.1f", l[0]))

for f in files.prefix(2) {
    let r = try await Reader(f)
    // how far apart full pictures are
    var c = r.track.makeSampleCursor(presentationTimeStamp: CMTime(seconds: 2, preferredTimescale: 600))!, n = 0, sync: [Int] = []
    while n < 120 { if c.currentSampleSyncInfo.sampleIsFullSync.boolValue { sync.append(n) }; if c.stepInDecodeOrder(byCount: 1) != 1 { break }; n += 1 }
    var rnd: [Double] = [], step: [Double] = [], back: [Double] = []
    for k in 0..<40 { let t = Double((k * 37 + 5) % 100) / 10; let a = now(); let b = r.frame(at: t); rnd.append(now() - a); if b == nil { print("MISSING", t) } }
    for k in 0..<50 { let a = now(); _ = r.frame(at: 3 + Double(k) / 25); step.append(now() - a) }
    for k in 0..<50 { let a = now(); _ = r.frame(at: 8 - Double(k) / 25); back.append(now() - a) }
    print(f.lastPathComponent, "full pictures at", sync.prefix(6), String(format: "| random frame median %.0f ms 95th %.0f | step forward median %.1f ms 95th %.1f | step back median %.1f ms 95th %.0f", pct(rnd, 0.5), pct(rnd, 0.95), pct(step, 0.5), pct(step, 0.95), pct(back, 0.5), pct(back, 0.95)))
}
// A timeline of N one second cuts on three lanes. An edit only changes the list: nothing is rebuilt.
struct Cut { var file: Int; var src: Double; var len: Double }
let ctx = CIContext(mtlDevice: MTLCreateSystemDefaultDevice()!, options: [.workingFormat: CIFormat.RGBAh, .cacheIntermediates: false])
let W = 2160, H = 3840
var target: CVPixelBuffer!; CVPixelBufferCreate(nil, W, H, kCVPixelFormatType_64RGBAHalf, [kCVPixelBufferMetalCompatibilityKey: true, kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &target)
func draw(_ b: [CVPixelBuffer]) {
    var img = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: W, height: H))
    for (i, p) in b.enumerated() {
        var s = CIImage(cvPixelBuffer: p); if s.extent.width > s.extent.height { s = s.oriented(.right) }
        let k = CGFloat(W) / s.extent.width * (i == 0 ? 1 : 0.5)
        s = s.transformed(by: CGAffineTransform(scaleX: k, y: k)).transformed(by: CGAffineTransform(translationX: i == 2 ? 1000 : 0, y: i == 0 ? 0 : CGFloat(i) * 900))
        if i == 0 { s = s.applyingFilter("CIColorControls", parameters: ["inputContrast": 1.2, "inputSaturation": 1.1]) }
        img = s.composited(over: img)
    }
    let d = CIRenderDestination(pixelBuffer: target); try! ctx.startTask(toRender: img, to: d).waitUntilCompleted()
}
let N = 1000
var lanes: [[Cut]] = (0..<3).map { l in (0..<N).map { k in Cut(file: l, src: Double((k * 3 + l) % 8), len: 1) } }
/// Each lane has two readers: one plays, the other gets the next cut ready.
final class Lane: @unchecked Sendable {
    let a: Reader, b: Reader; let q = DispatchQueue(label: "lane"); var ready: [Int: CVPixelBuffer] = [:]; let lock = NSLock(); var starve = 0
    init(_ u: URL) async throws { a = try await Reader(u); b = try await Reader(u) }
    func pic(_ cuts: [Cut], _ t: Double) -> CVPixelBuffer? { let k = min(cuts.count - 1, Int(t)); let c = cuts[k]; return (k % 2 == 0 ? a : b).frame(at: c.src + (t - Double(k))) }
}
var eng: [Lane] = []; for f in files { eng.append(try await Lane(f)) }
var edit: [Double] = []
_ = { for i in 0..<3 { _ = eng[i].pic(lanes[i], 10.5); _ = eng[i].pic(lanes[i], 11.5) } }()   // readers and shaders warm
draw((0..<3).compactMap { eng[$0].pic(lanes[$0], 10.5) })
for k in 0..<20 {   // one edit in the middle of 1000 clips, then the picture there
    let t = 500.2 + Double(k); let a = now()
    lanes[0][Int(t)].src = Double((k * 5) % 9) + 0.32
    let snap = lanes
    let pics = await withTaskGroup(of: (Int, CVPixelBuffer?).self) { g in for i in 0..<3 { g.addTask { (i, eng[i].pic(snap[i], t)) } }; var o = [CVPixelBuffer?](repeating: nil, count: 3); for await (i, p) in g { o[i] = p }; return o.compactMap { $0 } }
    draw(pics); edit.append(now() - a)
}
print(String(format: "EDIT in %d x 3 clips, new picture drawn (4K, 16 bit float, 3 layers): median %.0f ms, 95th %.0f ms", N, pct(edit, 0.5), pct(edit, 0.95)))
// play 20 s: a cut every second on every lane. Each lane has two readers on their own threads: one plays its
// cut, the other one already decodes the first pictures of the next cut.
let fps = 25.0, first = 100, secs = 20, snap = lanes
final class Box: @unchecked Sendable { var f: [Int: CVPixelBuffer] = [:]; let l = NSLock(); var played = -1
    func set(_ k: Int, _ p: CVPixelBuffer?) { l.lock(); f[k] = p; l.unlock() }
    func take(_ k: Int) -> CVPixelBuffer? { l.lock(); defer { l.unlock() }; let p = f[k]; return p }
    func done(_ k: Int) { l.lock(); f[k] = nil; played = k; l.unlock() }
    var at: Int { l.lock(); defer { l.unlock() }; return played } }
let boxes = (0..<3).map { _ in Box() }, per = Int(fps)
for i in 0..<3 { for odd in 0..<2 { Thread.detachNewThread {
    let r = odd == 0 ? eng[i].a : eng[i].b
    for s in stride(from: odd, to: secs, by: 2) {
        let c = snap[i][first + s]
        for j in 0..<per {
            let k = s * per + j
            // the playing cut: 10 pictures ahead; the next cut: its first 10 pictures as soon as this reader is free
            while k > boxes[i].at + 10, !(j < 10) { usleep(500) }
            boxes[i].set(k, r.frame(at: c.src + Double(j) / fps + 0.002))
        }
    }
} } }
usleep(600_000)
var late = 0, drawMs: [Double] = [], worst = 0.0; var t0 = now(); let total = secs * per
for k in 0..<total {
    let due = t0 + Double(k) * 1000 / fps
    while now() < due { usleep(300) }
    var p = boxes.compactMap { $0.take(k) }
    while p.count < 3 { usleep(300); p = boxes.compactMap { $0.take(k) } }
    let a = now(); draw(p); drawMs.append(now() - a); boxes.forEach { $0.done(k) }
    let over = now() - due - 1000 / fps
    if over > 0 { late += 1; worst = max(worst, over) }
}
print(String(format: "PLAY %d s, 3 lanes of 4K, a cut every second on all of them, 4K 16 bit float: late frames %d of %d, worst %.0f ms late, draw median %.1f ms 95th %.1f", secs, late, total, worst, pct(drawMs, 0.5), pct(drawMs, 0.95)))
