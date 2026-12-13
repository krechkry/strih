// Bombo dances: our own characters bouncing on the beat at 132 BPM, transparent.
// The characters are taken as they are drawn: the Deadpan guy from art/memes/svg/11_deadpan.svg and the guy from
// the end card (last frame of Bombocut/Resources/EndCard.mp4). Each one bounces up and down, landing on every beat.
// Stop motion timing: 6 drawings per beat (13.2 fps). Clean frames, no line boil (Krystof 2026-12-13).
// Run from the repo root: swift art/bombo-dance/dance.swift [out folder] [names...]   (see README.md)
import AppKit
import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Timing

let bpm = 132.0
let beat = 60.0 / bpm               // 0.4545 s
let perBeat = 6                     // drawings per beat: 13.2 fps
let frameTime = beat / Double(perBeat)   // 5/66 s
let loopBeats = 4                   // every beat is the same bounce; 4 beats keep the GIF's 1/100 s steps on time

let lime = (r: 0xE8, g: 0xFD, b: 0x6E)
let repo = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

// MARK: - Characters

/// A character as a lime picture with see-through around it, cropped to the figure, feet at the bottom.
struct Character {
    let name: String
    let image: CGImage
}

func bitmap(_ w: Int, _ h: Int) -> CGContext {
    CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: sRGB,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}

/// Lime everywhere, see-through by `alpha` (0...1 per pixel, rows from the top), cropped to the figure.
func limeCutout(width w: Int, height h: Int, alpha: (Int, Int) -> Double) -> CGImage {
    var minX = w, minY = h, maxX = -1, maxY = -1
    var a = [Double](repeating: 0, count: w * h)
    for y in 0..<h { for x in 0..<w {
        let v = alpha(x, y)
        guard v > 0 else { continue }
        a[y * w + x] = v
        minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
    } }
    let cw = maxX - minX + 1, ch = maxY - minY + 1
    var px = [UInt8](repeating: 0, count: cw * ch * 4)
    for y in 0..<ch { for x in 0..<cw {
        let v = a[(y + minY) * w + x + minX], i = (y * cw + x) * 4
        px[i] = UInt8((Double(lime.r) * v).rounded()); px[i + 1] = UInt8((Double(lime.g) * v).rounded())
        px[i + 2] = UInt8((Double(lime.b) * v).rounded()); px[i + 3] = UInt8((255 * v).rounded())
    } }
    let ctx = CGContext(data: &px, width: cw, height: ch, bitsPerComponent: 8, bytesPerRow: cw * 4, space: sRGB,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    return ctx.makeImage()!
}

/// RGBA bytes, rows from the top.
func pixels(_ img: CGImage) -> [UInt8] {
    let w = img.width, h = img.height
    var buf = [UInt8](repeating: 0, count: w * h * 4)
    let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: sRGB,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    return buf
}

/// The Deadpan guy: the approved meme still (lime on see-through), drawn big.
func deadpan() -> Character {
    let svg = repo.appendingPathComponent("art/memes/svg/11_deadpan.svg")
    guard let ns = NSImage(contentsOf: svg) else { fatalError("missing \(svg.path), run from the repo root") }
    let s = 1920
    let ctx = bitmap(s, s)
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    ns.draw(in: NSRect(x: 0, y: 0, width: s, height: s))
    NSGraphicsContext.current = nil
    let px = pixels(ctx.makeImage()!)
    return Character(name: "deadpan", image: limeCutout(width: s, height: s) { x, y in
        Double(px[(y * s + x) * 4 + 3]) / 255
    })
}

/// The end card guy: the last frame of the end card (lime on black). How lime a pixel is gives its alpha.
func endCard() async throws -> Character {
    let asset = AVURLAsset(url: repo.appendingPathComponent("Bombocut/Resources/EndCard.mp4"))
    let dur = try await asset.load(.duration)
    let gen = AVAssetImageGenerator(asset: asset)
    gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
    let frame = try await gen.image(at: CMTimeSubtract(dur, CMTime(value: 1, timescale: 30))).image
    let w = frame.width, h = frame.height
    let px = pixels(frame)
    // only the figure: the "Made with" line under it is left out
    let cutY = Int(Double(h) * 0.62)
    return Character(name: "endcard", image: limeCutout(width: w, height: cutY) { x, y in
        let r = Double(px[(y * w + x) * 4]), g = Double(px[(y * w + x) * 4 + 1]), b = Double(px[(y * w + x) * 4 + 2])
        guard g > b + 20 else { return 0 }           // white text and grey noise are not lime
        let v = min(1, max(0, (g - 24) / (Double(lime.g) - 40)))
        return v < 0.05 || r > g + 30 ? 0 : v
    })
}

// MARK: - The bounce

/// Height (0...1) and squash at `p` beats: lands on every beat with a small squash, a soft hop in between.
func bounce(_ p: Double) -> (up: CGFloat, sx: CGFloat, sy: CGFloat) {
    let u = p - p.rounded(.down)
    let up = CGFloat(4 * u * (1 - u))
    if u < 0.01 { return (0, 1.035, 0.955) }            // landing on the beat
    if u < 0.2 { return (up, 0.99, 1.015) }              // leaving the floor, a touch taller
    return (up, 1, 1)
}

func render(_ c: Character, frame i: Int, size: Int) -> CGImage {
    let ctx = bitmap(size, size)
    let S = CGFloat(size)
    let fig = S * 0.74                                   // figure height
    let k = fig / CGFloat(c.image.height)
    let w = CGFloat(c.image.width) * k
    let floor = S * 0.04                                 // from the bottom (CG y up)
    let hop = fig * 0.075
    let b = bounce(Double(i) / Double(perBeat))
    ctx.interpolationQuality = .high
    ctx.translateBy(x: S / 2, y: floor + hop * b.up)
    ctx.scaleBy(x: b.sx, y: b.sy)
    ctx.draw(c.image, in: CGRect(x: -w / 2, y: 0, width: w, height: fig))
    return ctx.makeImage()!
}

// MARK: - Writers

/// Frame delays in 1/100 s, rounded on the running time so every loop ends on the beat.
func gifDelays(_ count: Int) -> [Int] {
    (0..<count).map { Int((Double($0 + 1) * frameTime * 100).rounded()) - Int((Double($0) * frameTime * 100).rounded()) }
}

func lzw(_ data: [UInt8], minSize: Int) -> [UInt8] {
    let clear = 1 << minSize, eoi = clear + 1
    var size = minSize + 1, next = eoi + 1
    var table: [Int: Int] = [:]
    var out: [UInt8] = []
    var acc = 0, bits = 0
    func emit(_ code: Int) {
        acc |= code << bits; bits += size
        while bits >= 8 { out.append(UInt8(acc & 0xFF)); acc >>= 8; bits -= 8 }
    }
    emit(clear)
    var cur = Int(data[0])
    for k in data.dropFirst() {
        let key = (cur << 8) | Int(k)
        if let c = table[key] { cur = c; continue }
        emit(cur)
        if next == 4096 {
            emit(clear); size = minSize + 1; next = eoi + 1; table = [:]
        } else {
            if next >= (1 << size) { size += 1 }
            table[key] = next; next += 1
        }
        cur = Int(k)
    }
    emit(cur); emit(eoi)
    if bits > 0 { out.append(UInt8(acc & 0xFF)) }
    return out
}

/// Own GIF writer: colour 0 see-through, colour 1 lime; every frame replaces the one before.
func writeGIF(_ frames: [CGImage], delays: [Int], to url: URL) throws {
    let w = frames[0].width, h = frames[0].height
    var d = Data("GIF89a".utf8)
    func u16(_ v: Int) { d.append(UInt8(v & 0xFF)); d.append(UInt8(v >> 8)) }
    u16(w); u16(h)
    d.append(contentsOf: [0xF1, 0, 0])                   // global palette, 4 colours
    d.append(contentsOf: [0, 0, 0, UInt8(lime.r), UInt8(lime.g), UInt8(lime.b), 0, 0, 0, 0, 0, 0])
    d.append(contentsOf: [0x21, 0xFF, 0x0B] + Array("NETSCAPE2.0".utf8) + [3, 1, 0, 0, 0])   // loop forever
    for (f, img) in frames.enumerated() {
        d.append(contentsOf: [0x21, 0xF9, 4, 0x09])      // clear to see-through after, colour 0 is see-through
        u16(delays[f]); d.append(contentsOf: [0, 0])
        d.append(0x2C); u16(0); u16(0); u16(w); u16(h); d.append(0)
        let px = pixels(img)
        let idx = (0..<(w * h)).map { px[$0 * 4 + 3] >= 128 ? UInt8(1) : UInt8(0) }
        d.append(2)
        let codes = lzw(idx, minSize: 2)
        var i = 0
        while i < codes.count {
            let n = min(255, codes.count - i)
            d.append(UInt8(n)); d.append(contentsOf: codes[i..<(i + n)]); i += n
        }
        d.append(0)
    }
    d.append(0x3B)
    try d.write(to: url)
}

/// Animated PNG with soft edges, frame times in whole milliseconds rounded on the running time.
func writeAPNG(_ frames: [CGImage], to url: URL) throws {
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, frames.count, nil) else {
        throw CocoaError(.fileWriteUnknown)
    }
    CGImageDestinationSetProperties(dest, [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGLoopCount: 0]] as CFDictionary)
    for (i, f) in frames.enumerated() {
        let delay = ((Double(i + 1) * frameTime * 1000).rounded() - (Double(i) * frameTime * 1000).rounded()) / 1000
        CGImageDestinationAddImage(dest, f, [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: delay]] as CFDictionary)
    }
    guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
}

/// HEVC with alpha .mov, the loop repeated `loops` times, frames on exact 1/66 s ticks (one drawing = 5 ticks).
func writeMOV(_ frames: [CGImage], loops: Int, to url: URL) async throws {
    try? FileManager.default.removeItem(at: url)
    let w = frames[0].width, h = frames[0].height
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.hevcWithAlpha, AVVideoWidthKey: w, AVVideoHeightKey: h,
        AVVideoCompressionPropertiesKey: ["TargetQualityForAlpha": 1.0, AVVideoQualityKey: 0.9],
    ])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
    ])
    writer.add(input)
    guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    writer.startSession(atSourceTime: .zero)
    var t: Int64 = 0
    for _ in 0..<loops {
        for f in frames {
            var pb: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
            CVPixelBufferLockBaseAddress(pb!, [])
            let c = CGContext(data: CVPixelBufferGetBaseAddress(pb!), width: w, height: h, bitsPerComponent: 8,
                              bytesPerRow: CVPixelBufferGetBytesPerRow(pb!), space: sRGB,
                              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            c.clear(CGRect(x: 0, y: 0, width: w, height: h))
            c.draw(f, in: CGRect(x: 0, y: 0, width: w, height: h))
            CVPixelBufferUnlockBaseAddress(pb!, [])
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            adaptor.append(pb!, withPresentationTime: CMTime(value: t, timescale: 66))
            t += 5
        }
    }
    input.markAsFinished()
    writer.endSession(atSourceTime: CMTime(value: t, timescale: 66))
    await writer.finishWriting()
    if writer.status != .completed { throw writer.error ?? CocoaError(.fileWriteUnknown) }
}

func writePNG(_ img: CGImage, to url: URL) throws {
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(dest, img, nil)
    guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
}

/// One beat of drawings side by side on grey, to look at.
func sheet(_ frames: [CGImage]) -> CGImage {
    let s = frames[0].width
    let ctx = bitmap(s * frames.count, s)
    for (i, f) in frames.enumerated() {
        let r = CGRect(x: i * s, y: 0, width: s, height: s)
        ctx.setFillColor(gray: i % 2 == 0 ? 0.30 : 0.35, alpha: 1); ctx.fill(r)
        ctx.draw(f, in: r)
    }
    return ctx.makeImage()!
}

extension URL {
    func creatingDir() -> URL {
        try? FileManager.default.createDirectory(at: deletingLastPathComponent(), withIntermediateDirectories: true)
        return self
    }
}

// MARK: - Main

let args = Array(CommandLine.arguments.dropFirst())
let outDir = URL(fileURLWithPath: args.first ?? "out", isDirectory: true)
let only = Set(args.dropFirst())
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

let characters = [deadpan(), try await endCard()]
for c in characters where only.isEmpty || only.contains(c.name) {
    let base = "bombo-\(c.name)-bounce"
    let count = loopBeats * perBeat
    let small = (0..<count).map { render(c, frame: $0, size: 512) }
    let big = (0..<count).map { render(c, frame: $0, size: 1080) }
    try writeGIF(small, delays: gifDelays(count), to: outDir.appendingPathComponent(base + ".gif"))
    try writeAPNG(big, to: outDir.appendingPathComponent(base + ".png"))
    try writePNG(sheet(Array(small.prefix(perBeat))), to: outDir.appendingPathComponent("sheets/" + base + ".png").creatingDir())
    let loops = Int((15.0 / (Double(count) * frameTime)).rounded())     // about 15 s, whole loops
    try await writeMOV(big, loops: loops, to: outDir.appendingPathComponent("mov/" + base + ".mov").creatingDir())
    print(base, count, "frames,", String(format: "%.4f s loop, %d loops in the mov", Double(count) * frameTime, loops))
}
