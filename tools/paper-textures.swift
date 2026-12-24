// Makes the pictures of the Paper Texture effect (Bombocut/PaperTextures) from photos or scans of real paper.
//
//   swiftc -O tools/paper-textures.swift -o /tmp/paper-textures
//   /tmp/paper-textures IN OUT.jpg [options]
//
// What it does: takes a square cut of the photo, turns it to grays, evens out the light (a scan darker at one side
// comes out even), sets the paper itself to white, so in Multiply only the flaws darken the picture, and folds the
// edges into each other, so the picture repeats with no seam.
//
//   --crop x,y,side   the square to take, 0...1 of the photo's width (x, side) and height (y), from the top left
//   --size 2048       side of the result
//   --flat 0.12       how big the uneven light may be (part of the side); bigger keeps bigger stains. 0 = leave it
//   --white 0.6       which part of the picture is darker than plain white (0.6 = the darker 60 % shows)
//   --gain 1          contrast of the flaws
//   --floor 0.25      the darkest a flaw may get
//   --normal          IN is a normal map (ambientCG "NormalGL"): lit from the side like a sheet under a lamp
//   --times FILE      a second picture (color map) multiplied in, whole, same size
//   --stain FILE,0.5  stains from a scan of dirt (white = dirt, repeats already), this strong
//   --tiled           IN repeats already (ambientCG): no folding of the edges
//   --quality 0.6     JPEG quality
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

func fail(_ s: String) -> Never { print(s); exit(1) }
var args = Array(CommandLine.arguments.dropFirst())
func flag(_ n: String) -> Bool { if let i = args.firstIndex(of: n) { args.remove(at: i); return true }; return false }
func value(_ n: String) -> String? {
    guard let i = args.firstIndex(of: n), i + 1 < args.count else { return nil }
    let v = args[i + 1]; args.removeSubrange(i...(i + 1)); return v
}
let size = Int(value("--size") ?? "2048")!
let flat = Double(value("--flat") ?? "0.12")!, white = Double(value("--white") ?? "0.6")!
let gain = Float(value("--gain") ?? "1")!, floorV = Float(value("--floor") ?? "0.25")!
let quality = Double(value("--quality") ?? "0.6")!
let crop = value("--crop")?.split(separator: ",").map { Double($0)! }
let times = value("--times")
let stain = value("--stain")
let normal = flag("--normal"), tiled = flag("--tiled")
guard args.count == 2 else { fail("paper-textures IN OUT.jpg [--crop x,y,side] [--flat] [--white] [--gain] [--normal] [--tiled]") }

/// A square cut of the picture as `n` x `n` RGB, 0...1.
func read(_ path: String, _ crop: [Double]?, _ n: Int) -> [SIMD3<Float>] {
    guard let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let img = CGImageSourceCreateImageAtIndex(s, 0, nil) else { fail("cannot read \(path)") }
    let w = Double(img.width), h = Double(img.height)
    let side = crop.map { $0[2] * w } ?? min(w, h)
    let x = crop.map { $0[0] * w } ?? (w - side) / 2, y = crop.map { $0[1] * h } ?? (h - side) / 2
    guard x >= 0, y >= 0, x + side <= w + 1, y + side <= h + 1 else { fail("the cut is outside the picture") }
    if side < Double(n) { print("note: \(Int(side)) px of the photo stretched to \(n)") }
    let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                        space: img.colorSpace?.model == .rgb ? img.colorSpace! : CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.interpolationQuality = .high
    let k = Double(n) / side
    ctx.draw(img, in: CGRect(x: -x * k, y: -(h - y - side) * k, width: w * k, height: h * k))
    let p = ctx.data!.assumingMemoryBound(to: UInt8.self)
    return (0..<(n * n)).map { SIMD3(Float(p[$0 * 4]), Float(p[$0 * 4 + 1]), Float(p[$0 * 4 + 2])) / 255 }
}

/// Mean of a box `2r + 1` wide, three times (close to a Gauss), the edges repeated or held.
func blur(_ a: [Float], _ n: Int, _ r: Int, wrap: Bool) -> [Float] {
    func at(_ i: Int) -> Int { wrap ? ((i % n) + n) % n : min(max(i, 0), n - 1) }
    var a = a
    for _ in 0..<3 {
        for vertical in [false, true] {
            var b = a
            a.withUnsafeBufferPointer { src in
                b.withUnsafeMutableBufferPointer { dst in
                    nonisolated(unsafe) let a = src, b = dst
                    DispatchQueue.concurrentPerform(iterations: n) { j in
                        func ix(_ i: Int) -> Int { vertical ? i * n + j : j * n + i }
                        var sum: Double = 0
                        for i in -r...r { sum += Double(a[ix(at(i))]) }
                        for i in 0..<n {
                            b[ix(i)] = Float(sum / Double(2 * r + 1))
                            sum += Double(a[ix(at(i + r + 1))]) - Double(a[ix(at(i - r))])
                        }
                    }
                }
            }
            a = b
        }
    }
    return a
}

let fold = tiled ? 0 : size / 7
let n = size + fold
let rgb = read(args[0], crop, n)
var g: [Float]
if normal {
    // light from the upper left, 45 degrees up: 1 on a flat place
    let l = SIMD3<Float>(-0.5, 0.5, 0.7071)
    g = rgb.map { c in
        var v = c * 2 - SIMD3(repeating: 1)
        v /= max((v * v).sum().squareRoot(), 0.001)
        return max((v * l).sum() / l.z, 0)
    }
} else {
    g = rgb.map { ($0 * SIMD3(0.299, 0.587, 0.114)).sum() }
}
if let times {
    let c = read(times, nil, n)
    for i in g.indices { g[i] *= (c[i] * SIMD3(0.299, 0.587, 0.114)).sum() }
}
if flat > 0 {
    let light = blur(g, n, max(Int(Double(n) * flat / 2), 1), wrap: tiled)
    for i in g.indices { g[i] /= max(light[i], 0.02) }
}
// the paper itself: the gray that `white` of the picture is darker than
let sorted = stride(from: 0, to: g.count, by: 7).map { g[$0] }.sorted()
let paper = sorted[min(Int(Double(sorted.count) * white), sorted.count - 1)]
for i in g.indices { g[i] = (g[i] / paper - 1) * gain }      // 0 = the paper, below = a flaw

// the last `fold` columns and rows go over the first ones: the right edge continues at the left one
if fold > 0 {
    func mix(_ a: Float, _ b: Float, _ i: Int) -> Float {
        let t = (Float(i) + 0.5) / Float(fold), s = t * t * (3 - 2 * t)
        return a * s.squareRoot() + b * (1 - s).squareRoot()          // the grain stays as strong as elsewhere
    }
    var h = [Float](repeating: 0, count: size * n)
    for y in 0..<n { for x in 0..<size { h[y * size + x] = x < fold ? mix(g[y * n + x], g[y * n + x + size], x) : g[y * n + x] } }
    g = (0..<(size * size)).map { i in
        let y = i / size, x = i % size
        return y < fold ? mix(h[y * size + x], h[(y + size) * size + x], y) : h[y * size + x]
    }
}
// stains: what is brighter than most of the scan of dirt
if let stain {
    let p = stain.split(separator: ","), much = Float(p.count > 1 ? p[1] : "0.5")!
    let d = read(String(p[0]), nil, size).map(\.x)
    let base = stride(from: 0, to: d.count, by: 7).map { d[$0] }.sorted()[d.count / 14]
    for i in g.indices { g[i] = (1 + min(g[i], 0)) * (1 - much * max(d[i] - base, 0) / max(1 - base, 0.05)) - 1 }
}
var bytes = [UInt8](repeating: 0, count: size * size)
var sum = 0.0
for i in bytes.indices {
    let v = min(max(1 + g[i], floorV), 1)
    sum += Double(v)
    bytes[i] = UInt8((v * 255).rounded())
}
let out = CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: size,
                  space: CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)!, bitmapInfo: CGBitmapInfo(rawValue: 0),
                  provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
let url = URL(fileURLWithPath: args[1])
let d = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(d, out, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
guard CGImageDestinationFinalize(d) else { fail("cannot write \(args[1])") }
let kb = ((try? Data(contentsOf: url))?.count ?? 0) / 1024
print("\(url.lastPathComponent): \(size) px, \(kb) kB, mean \(String(format: "%.3f", sum / Double(bytes.count)))")
