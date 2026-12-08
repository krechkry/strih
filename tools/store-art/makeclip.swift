// A short demo clip of one meme character (art/memes/svg) on the store footage's calm dark background,
// so every store screen shows a different guy. No ffmpeg: AVAssetWriter.
//   swift tools/store-art/makeclip.swift CHAR.svg OUT.mp4 WIDTH HEIGHT SECONDS
import AppKit
import AVFoundation

let a = CommandLine.arguments
let svg = NSImage(contentsOf: URL(fileURLWithPath: a[1]))!
let out = URL(fileURLWithPath: a[2])
let W = Int(a[3])!, H = Int(a[4])!, secs = Double(a[5])!
let fps = 30
try? FileManager.default.removeItem(at: out)
let writer = try! AVAssetWriter(outputURL: out, fileType: .mp4)
let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
    AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: W, AVVideoHeightKey: H,
    AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 6_000_000]])
let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB, kCVPixelBufferWidthKey as String: W,
    kCVPixelBufferHeightKey as String: H])
writer.add(input)
writer.startWriting()
writer.startSession(atSourceTime: .zero)
let cs = CGColorSpaceCreateDeviceRGB()
// the character drawn once, big
let side = Double(min(W, H)) * (W < H ? 0.95 : 0.8)
let charImg = svg.cgImage(forProposedRect: nil, context: nil, hints: [.ctm: NSAffineTransform(transform: AffineTransform(scaleByX: side / 480, byY: side / 480))])!
let n = Int(secs * Double(fps))
for f in 0..<n {
    while !input.isReadyForMoreMediaData { usleep(2000) }
    var pb: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
    CVPixelBufferLockBaseAddress(pb!, [])
    let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb!), width: W, height: H, bitsPerComponent: 8,
                        bytesPerRow: CVPixelBufferGetBytesPerRow(pb!), space: cs,
                        bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue)!
    // the store footage's background: dark, a soft lilac light top right
    ctx.setFillColor(CGColor(red: 0.13, green: 0.13, blue: 0.17, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
    let g = CGGradient(colorsSpace: cs, colors: [CGColor(red: 0.36, green: 0.34, blue: 0.46, alpha: 1),
                                                CGColor(red: 0.13, green: 0.13, blue: 0.17, alpha: 1)] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(g, startCenter: CGPoint(x: Double(W) * 0.68, y: Double(H) * 0.8), startRadius: 0,
                           endCenter: CGPoint(x: Double(W) * 0.68, y: Double(H) * 0.8), endRadius: Double(max(W, H)) * 0.7, options: [])
    // a little life: slow push in and a bob
    let t = Double(f) / Double(fps)
    let s = 1.0 + 0.06 * t / secs
    let bob = sin(t * 2.4) * Double(H) * 0.008
    let w = side * s
    let x = (Double(W) - w) / 2, y = (W < H ? Double(H) * 0.1 : (Double(H) - w) / 2) + bob
    ctx.draw(charImg, in: CGRect(x: x, y: y, width: w, height: w))
    CVPixelBufferUnlockBaseAddress(pb!, [])
    adaptor.append(pb!, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps)))
}
input.markAsFinished()
let sem = DispatchSemaphore(value: 0)
writer.finishWriting { sem.signal() }
sem.wait()
