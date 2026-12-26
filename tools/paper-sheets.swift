// Makes the families of sheets for the Paper Texture effect (iOS 1.6 09): five sheets of the same paper for Clean,
// Mid and Dirty, `PaperTextures/clean-b1.jpg` to `dirty-b5.jpg`. The single sheets of 1.5.2 (`clean-1.jpg`...) come
// from `tools/paper-textures.swift` and stay as they are, projects made with them use them.
//
//   swiftc -O tools/paper-sheets.swift -o /tmp/paper-sheets
//   /tmp/paper-sheets ORIGINALS OUT [clean mid dirty]
//
// ORIGINALS: a folder with the unpacked zips from ambientCG (Paper001/Paper001_2K-JPG_NormalGL.jpg...), see
// `PaperTextures/sources.json`. Nothing is generated, every fold, grain and stain is from those photos.
//
// How the sheets of one family are alike and still not the same: the big folds and stains are the same ones on all
// five, at the same place (`common`). What each sheet has for itself (`own`) are the small folds, the grain and the
// splashes: another part of the same photo, turned by quarters or mirrored. The relief (a normal map) is turned
// first and lit after, so the lamp shines on every sheet from the same side. In the end each sheet gets the same
// average and the same contrast, so changing them never changes the brightness of the picture.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

func fail(_ s: String) -> Never { print(s); exit(1) }
let args = Array(CommandLine.arguments.dropFirst())
guard args.count >= 2 else { fail("paper-sheets ORIGINALS OUT [clean mid dirty]") }
let originals = URL(fileURLWithPath: args[0]), outDir = URL(fileURLWithPath: args[1])
let size = 1536
let sheets = 5

// MARK: Reading

struct Source { let w: Int, h: Int, px: [SIMD3<Float>] }
var sources: [String: Source] = [:]

/// A photo as RGB 0...1, whole. The ones from ambientCG repeat with no seam.
func source(_ file: String) -> Source {
    if let s = sources[file] { return s }
    guard let src = CGImageSourceCreateWithURL(originals.appendingPathComponent(file) as CFURL, nil),
          let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { fail("cannot read \(file)") }
    let w = img.width, h = img.height
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: img.colorSpace?.model == .rgb ? img.colorSpace! : CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    let p = ctx.data!.assumingMemoryBound(to: UInt8.self)
    let s = Source(w: w, h: h, px: (0..<(w * h)).map { SIMD3(Float(p[$0 * 4]), Float(p[$0 * 4 + 1]), Float(p[$0 * 4 + 2])) / 255 })
    sources[file] = s
    return s
}

/// Which part of a photo and which way up: moved by parts of the photo, turned by quarters, mirrored.
struct Cut { var x = 0.0, y = 0.0, turns = 0, mirrored = false }

/// A square of a photo, `size` big, that repeats with no seam. `side`: how much of the photo, in its pixels.
func square(_ file: String, side: Int, _ cut: Cut) -> [SIMD3<Float>] {
    let s = source(file)
    let wx = side == s.w, wy = side == s.h            // the photo's own repeat fits
    let fold = size / 7
    let nx = size + (wx ? 0 : fold), ny = size + (wy ? 0 : fold)
    let k = Double(side) / Double(size)
    func at(_ x: Double, _ y: Double) -> SIMD3<Float> {
        let x0 = x.rounded(.down), y0 = y.rounded(.down), fx = Float(x - x0), fy = Float(y - y0)
        func p(_ i: Int, _ j: Int) -> SIMD3<Float> { s.px[((j % s.h) + s.h) % s.h * s.w + ((i % s.w) + s.w) % s.w] }
        let i = Int(x0), j = Int(y0)
        return (p(i, j) * (1 - fx) + p(i + 1, j) * fx) * (1 - fy) + (p(i, j + 1) * (1 - fx) + p(i + 1, j + 1) * fx) * fy
    }
    var a = [SIMD3<Float>](repeating: .zero, count: nx * ny)
    a.withUnsafeMutableBufferPointer { b in
        nonisolated(unsafe) let b = b
        DispatchQueue.concurrentPerform(iterations: ny) { y in
            for x in 0..<nx {
                // two samples a pixel each way: the photo gets a little smaller
                var v = SIMD3<Float>.zero
                for dy in [0.25, 0.75] { for dx in [0.25, 0.75] {
                    v += at(cut.x * Double(s.w) + (Double(x) + dx) * k - 0.5, cut.y * Double(s.h) + (Double(y) + dy) * k - 0.5)
                } }
                b[y * nx + x] = v / 4
            }
        }
    }
    // the last `fold` columns and rows go over the first ones; the grain stays as strong as elsewhere
    let mid = a.reduce(SIMD3<Float>.zero, +) / Float(a.count)
    func mix(_ p: SIMD3<Float>, _ q: SIMD3<Float>, _ i: Int) -> SIMD3<Float> {
        let t = (Float(i) + 0.5) / Float(fold), w = t * t * (3 - 2 * t)
        return mid + (p - mid) * w.squareRoot() + (q - mid) * (1 - w).squareRoot()
    }
    var out = [SIMD3<Float>](repeating: .zero, count: size * size)
    for y in 0..<size {
        for x in 0..<size {
            func row(_ y: Int) -> SIMD3<Float> { !wx && x < fold ? mix(a[y * nx + x], a[y * nx + x + size], x) : a[y * nx + x] }
            out[y * size + x] = !wy && y < fold ? mix(row(y), row(y + size), y) : row(y)
        }
    }
    return out
}

/// Turned by quarters and mirrored; `slopes`: the values are directions (x right, y up) and turn along.
func turned<T>(_ a: [T], _ cut: Cut, flip: (T) -> T, swap: (T) -> T) -> [T] {
    var a = a
    let n = size
    func mirror() { let b = a; for y in 0..<n { for x in 0..<n { a[y * n + x] = flip(b[y * n + n - 1 - x]) } } }
    if cut.mirrored { mirror() }
    for _ in 0..<(cut.turns % 4) {
        let b = a
        for y in 0..<n { for x in 0..<n { a[y * n + x] = swap(b[x * n + y]) } }
        mirror()
    }
    return a
}

/// The relief of a paper: how steep it is at each spot, sideways and up.
func relief(_ name: String, side: Int, _ cut: Cut) -> [SIMD2<Float>] {
    let s = square("\(name)/\(name)_2K-JPG_NormalGL.jpg", side: side, cut).map { c -> SIMD2<Float> in
        let v = c * 2 - SIMD3(repeating: 1), z = max(v.z, 0.05)
        return SIMD2(v.x / z, v.y / z)
    }
    return turned(s, cut, flip: { SIMD2(-$0.x, $0.y) }, swap: { SIMD2(-$0.y, -$0.x) })
}

/// Dirt on a sheet, 0 none ... 1: what is brighter than most of the scan.
func dirt(_ name: String, side: Int, _ cut: Cut) -> [Float] {
    let d = turned(square("\(name)/\(name)_2K-JPG_Opacity.jpg", side: side, cut).map(\.x), cut, flip: { $0 }, swap: { $0 })
    let base = part(d, 0.5)
    return d.map { max($0 - base, 0) / (1 - base) }
}

// MARK: Tools

func part(_ a: [Float], _ p: Double) -> Float {
    let s = stride(from: 0, to: a.count, by: 7).map { a[$0] }.sorted()
    return s[min(Int(Double(s.count) * p), s.count - 1)]
}

/// Mean of a box `2r + 1` wide, three times (close to a Gauss), over the edges it goes on at the other side.
func blur(_ a: [Float], _ r: Int) -> [Float] {
    var a = a
    let n = size
    for _ in 0..<3 {
        for vertical in [false, true] {
            var b = a
            a.withUnsafeBufferPointer { src in
                b.withUnsafeMutableBufferPointer { dst in
                    nonisolated(unsafe) let a = src, b = dst
                    DispatchQueue.concurrentPerform(iterations: n) { j in
                        func ix(_ i: Int) -> Int { let i = (i + n) % n; return vertical ? i * n + j : j * n + i }
                        var sum: Double = 0
                        for i in -r...r { sum += Double(a[ix(i)]) }
                        for i in 0..<n {
                            b[ix(i)] = Float(sum / Double(2 * r + 1))
                            sum += Double(a[ix(i + r + 1)]) - Double(a[ix(i - r)])
                        }
                    }
                }
            }
            a = b
        }
    }
    return a
}

/// How much light a relief gives back, lit from the upper left, 45 degrees up: 1 on a flat place.
func lit(_ s: [SIMD2<Float>]) -> [Float] {
    s.map { max((-0.5 * $0.x + 0.5 * $0.y + 0.7071) / (1 + $0.x * $0.x + $0.y * $0.y).squareRoot() / 0.7071, 0) }
}

func + (a: [SIMD2<Float>], b: [SIMD2<Float>]) -> [SIMD2<Float>] { zip(a, b).map { $0 + $1 } }
func * (a: [SIMD2<Float>], k: Float) -> [SIMD2<Float>] { a.map { $0 * k } }

/// The flaws of a lit sheet: 0 the paper itself (`white` of the sheet is darker than that), above it the darker spots.
func flaws(_ light: [Float], flat: Double, white: Double) -> [Float] {
    let even = blur(light, max(Int(Double(size) * flat / 2), 1))
    let v = zip(light, even).map { $0 / max($1, 0.02) }
    let paper = part(v, white)
    return v.map { max(1 - $0 / paper, 0) }
}

/// The same average and the same contrast for every sheet of a family.
func matched(_ d: [Float], mean: Double, spread: Double) -> [Float] {
    var gain = 1.0, off = 0.0, out = d
    for _ in 0..<40 {
        out = d.map { min(max(Float(gain) * $0 - Float(off), 0), 0.75) }
        let m = out.reduce(0.0) { $0 + Double($1) } / Double(d.count)
        let s = (out.reduce(0.0) { $0 + (Double($1) - m) * (Double($1) - m) } / Double(d.count)).squareRoot()
        gain *= 1 + 0.8 * (spread / max(s, 1e-6) - 1)
        off += 0.8 * (m - mean)
    }
    return out
}

func write(_ d: [Float], _ name: String, quality: Double) {
    let bytes = d.map { UInt8(((1 - $0) * 255).rounded()) }
    let img = CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: size,
                      space: CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)!, bitmapInfo: CGBitmapInfo(rawValue: 0),
                      provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    let url = outDir.appendingPathComponent(name + ".jpg")
    let to = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(to, img, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
    guard CGImageDestinationFinalize(to) else { fail("cannot write \(name)") }
    let m = bytes.reduce(0.0) { $0 + Double($1) } / Double(bytes.count)
    let s = (bytes.reduce(0.0) { $0 + (Double($1) - m) * (Double($1) - m) } / Double(bytes.count)).squareRoot()
    print("\(name): \(((try? Data(contentsOf: url))?.count ?? 0) / 1024) kB, average \(String(format: "%.1f, contrast %.1f", m, s))")
}

// MARK: The families

/// The own part of each sheet: five other places of the photo, turned and mirrored another way.
let own = [Cut(x: 0.13, y: 0.41, turns: 1), Cut(x: 0.62, y: 0.27, turns: 2, mirrored: true), Cut(x: 0.35, y: 0.78, turns: 3),
           Cut(x: 0.81, y: 0.09, turns: 2), Cut(x: 0.48, y: 0.55, turns: 1, mirrored: true)]
/// The grain (Paper 001): upside down or mirrored, never on its side, its fibers run one way. The photo's own edges
/// and the rough patch at its right stay out.
let tooth = 1040
let grain = [Cut(x: 0.01, y: 0.004), Cut(x: 0.29, y: 0.004, turns: 2), Cut(x: 0.15, y: 0.004, mirrored: true),
             Cut(x: 0.31, y: 0.004), Cut(x: 0.05, y: 0.004, turns: 2, mirrored: true)]
let still = Cut(x: 0.22, y: 0.004, turns: 2)
let kinds = args.count > 2 ? Array(args[2...]) : ["clean", "mid", "dirty"]

if kinds.contains("clean") {
    // one drawing paper with a fine tooth (Paper 001): half of the grain stays, half is from other parts of it
    let common = relief("Paper001", side: tooth, still)
    for k in 0..<sheets {
        let d = flaws(lit(common * 0.75 + relief("Paper001", side: tooth, grain[k]) * 0.65), flat: 0.05, white: 0.6)
        write(matched(d, mean: 0.036, spread: 0.042), "clean-b\(k + 1)", quality: 0.5)
    }
}
if kinds.contains("mid") {
    // paper crumpled and smoothed out again (Paper 003): the big folds stay, each sheet has a few folds of its own
    let common = relief("Paper003", side: 2048, Cut())
    for k in 0..<sheets {
        let s = common * 0.8 + relief("Paper003", side: 2048, own[k]) * 0.2 + relief("Paper001", side: tooth, grain[k]) * 0.12
        write(matched(flaws(lit(s), flat: 0.3, white: 0.6), mean: 0.035, spread: 0.04), "mid-b\(k + 1)", quality: 0.5)
    }
}
if kinds.contains("dirty") {
    // the same paper with stains (Surface Imperfections 002) and splashes (012) that stay, and a few fainter small ones
    // that don't. Only small ones: a big stain that comes and goes is what flickers
    func small(_ a: [Float], _ r: Int) -> [Float] { zip(a, blur(a, r)).map { max($0 - 2 * $1, 0) } }
    let common = relief("Paper003", side: 2048, Cut(x: 0.4, y: 0.3, turns: 2))
    let stains = dirt("SurfaceImperfections002", side: 2048, Cut())
    let splashes = small(dirt("SurfaceImperfections012", side: 2048, Cut(x: 0.2, y: 0.1, turns: 1)), 14)
    for k in 0..<sheets {
        let s = common * 0.45 + relief("Paper003", side: 2048, own[k]) * 0.1 + relief("Paper001", side: tooth, grain[k]) * 0.12
        let paper = flaws(lit(s), flat: 0.3, white: 0.6)
        let drops = small(dirt("SurfaceImperfections012", side: 2048, own[k]), 14)
        let spots = small(dirt("SurfaceImperfections002", side: 2048, own[(k + 2) % 5]), 20)
        let d = paper.indices.map { i in
            1 - (1 - paper[i]) * (1 - 0.6 * stains[i]) * (1 - 0.4 * splashes[i]) * (1 - 0.2 * drops[i]) * (1 - 0.2 * spots[i])
        }
        write(matched(d, mean: 0.07, spread: 0.083), "dirty-b\(k + 1)", quality: 0.5)
    }
}
