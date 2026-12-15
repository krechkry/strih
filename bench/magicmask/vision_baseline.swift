// Today's Custom mask, for comparison: Apple Vision splits each frame into objects
// (VNGenerateForegroundInstanceMaskRequest), the tap picks one on frame 0 and it is followed to the next
// frame by overlap on a 64 x 64 grid (like PickFollower in Bombocut/Engine/Analyzer.swift, simplified:
// one keep point, no remove points).
//
//   swift vision_baseline.swift CLIPDIR OUTDIR X Y
// Writes 320 px wide PNG masks like track.py, and run.json with the time.
import AppKit
import CoreImage
import Foundation
import Vision

let a = CommandLine.arguments
let clip = a[1], out = a[2]
let tapX = Double(a[3])!, tapY = Double(a[4])!
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
let files = try FileManager.default.contentsOfDirectory(atPath: clip).filter { $0.hasSuffix(".jpg") }.sorted()
let g = 64

func labels(_ cg: CGImage) -> (w: Int, h: Int, l: [UInt8])? {
    let req = VNGenerateForegroundInstanceMaskRequest()
    let h = VNImageRequestHandler(cgImage: cg)
    guard (try? h.perform([req])) != nil, let obs = req.results?.first else { return nil }
    let pb = obs.instanceMask
    CVPixelBufferLockBaseAddress(pb, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
    let w = CVPixelBufferGetWidth(pb), hh = CVPixelBufferGetHeight(pb), bpr = CVPixelBufferGetBytesPerRow(pb)
    let src = CVPixelBufferGetBaseAddress(pb)!.assumingMemoryBound(to: UInt8.self)
    var l = [UInt8](repeating: 0, count: w * hh)
    for y in 0..<hh { for x in 0..<w { l[y * w + x] = src[y * bpr + x] } }
    return (w, hh, l)
}

func small(_ cg: CGImage, maxSide: Int = 512) -> CGImage {
    let s = Double(maxSide) / Double(max(cg.width, cg.height))
    let w = Int(Double(cg.width) * s), h = Int(Double(cg.height) * s)
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
    return ctx.makeImage()!
}

func savePNG(_ m: [UInt8], _ w: Int, _ h: Int, _ path: String) {
    let ow = 320, oh = Int((Double(320) * Double(h) / Double(w)).rounded())
    var px = [UInt8](repeating: 0, count: ow * oh)
    for y in 0..<oh { for x in 0..<ow { px[y * ow + x] = m[min(h - 1, y * h / oh) * w + min(w - 1, x * w / ow)] } }
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: ow, pixelsHigh: oh, bitsPerSample: 8,
                               samplesPerPixel: 1, hasAlpha: false, isPlanar: false,
                               colorSpaceName: .deviceWhite, bytesPerRow: ow, bitsPerPixel: 8)!
    memcpy(rep.bitmapData!, px, px.count)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

var prevCells: Set<Int> = []
let t0 = Date()
for (i, f) in files.enumerated() {
    let src = NSImage(contentsOfFile: "\(clip)/\(f)")!.cgImage(forProposedRect: nil, context: nil, hints: nil)!
    let cg = small(src)
    var chosen = Set<UInt8>()
    var w = 1, h = 1, l: [UInt8] = [0]
    if let r = labels(cg) {
        (w, h, l) = r
        if i == 0 {
            // the tap, or the nearest object within 2.5% of the frame (like InstanceMap.label(at:))
            let px = tapX / Double(src.width), py = tapY / Double(src.height)
            func at(_ x: Double, _ y: Double) -> UInt8 {
                l[min(h - 1, max(0, Int(y * Double(h)))) * w + min(w - 1, max(0, Int(x * Double(w))))]
            }
            var v = at(px, py)
            if v == 0 {
                outer: for rr in [0.0125, 0.025] { for k in 0..<8 {
                    let an = Double(k) * .pi / 4
                    v = at(px + cos(an) * rr, py + sin(an) * rr); if v != 0 { break outer }
                } }
            }
            if v != 0 { chosen = [v] }
        } else {
            // the object that overlaps most with last frame's pick
            var votes: [UInt8: Int] = [:]
            for c in prevCells {
                let gx = c % g, gy = c / g
                let v = l[min(h - 1, (gy * h + h / 2) / g) * w + min(w - 1, (gx * w + w / 2) / g)]
                if v != 0 { votes[v, default: 0] += 1 }
            }
            if let best = votes.max(by: { $0.value < $1.value }) { chosen = [best.key] }
        }
    }
    let m = l.map { chosen.contains($0) ? UInt8(255) : 0 }
    if !chosen.isEmpty || i == 0 {
        var cells = Set<Int>()
        for gy in 0..<g { for gx in 0..<g {
            if m[min(h - 1, (gy * h + h / 2) / g) * w + min(w - 1, (gx * w + w / 2) / g)] > 0 { cells.insert(gy * g + gx) }
        } }
        if !cells.isEmpty { prevCells = cells }   // keep the last known place when the object is lost
    }
    savePNG(m, w, h, String(format: "%@/%05d.png", out, i))
}
let dt = Date().timeIntervalSince(t0)
try! "{\"model\": \"vision\", \"frames\": \(files.count), \"seconds\": \(String(format: "%.2f", dt))}"
    .write(toFile: "\(out)/run.json", atomically: true, encoding: .utf8)
print("vision", clip, files.count, "frames", String(format: "%.1f", dt), "s")
