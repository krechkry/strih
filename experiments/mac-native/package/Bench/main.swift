// THROWAWAY: the iPhone engine in a native Mac window. bench reader|play|hdr <main> <l1,l2> <short side> <seconds>
import AppKit
import AVFoundation
@testable import BomboCore

setvbuf(stdout, nil, _IOLBF, 0)
let args = CommandLine.arguments
let mode = args[1], files = args[2].split(separator: ",").map(String.init), shortSide = Int(args[3])!, secs = Double(args[4])!
if mode == "words" { try await wordsBench(); exit(0) }
let looks = args.count > 5 && args[5] == "looks"

func project() async throws -> Project {
    var p = Project(name: "bench")
    p.canvas = Canvas(ratioW: 9, ratioH: 16)
    func len(_ f: String) async throws -> Double { try await AVURLAsset(url: Paths.mediaURL(f)).load(.duration).seconds }
    var c = Clip(mediaFile: files[0], sourceDuration: try await len(files[0])); c.outPoint = min(secs, c.sourceDuration); c.fill = true
    if looks { c.effects.exposure = 0.2; c.effects.contrast = 0.3; c.effects.saturation = 0.2 }
    p.clips = [c]
    for (i, f) in files.dropFirst().enumerated() {
        let d = try await len(f)
        var o = Overlay(kind: .video(file: f, sourceDuration: d, inPoint: 0), start: 0, duration: min(secs, d))
        o.aspect = 9.0 / 16; o.track = i
        o.transform = ClipTransform(x: i == 0 ? -0.2 : 0.2, y: i == 0 ? -0.2 : 0.25, scale: 0.5)
        if looks { o.effects.contrast = 0.2 }
        p.overlays.append(o)
    }
    return p
}
func pct(_ a: [Double], _ q: Double) -> Double { let s = a.sorted(); return s.isEmpty ? 0 : s[min(s.count - 1, Int(Double(s.count) * q))] }

var p = try await project()
if mode == "rebuild" {   // many cuts: how long one edit takes to show (build the composition + swap the player item + first frame)
    let n = Int(args[5])!, d = p.clips[0].sourceDuration, base = p.clips[0]
    p.overlays = []; p.clips = (0..<n).map { k in var c = base; c.id = UUID(); c.inPoint = Double(k % 8); c.outPoint = min(d, c.inPoint + 1 + Double(k % 3) * 0.4); return c }
    let sz = p.canvas.size(shortSide: shortSide); let player = AVPlayer(); player.isMuted = true
    var build: [Double] = [], first: [Double] = []
    for _ in 0..<8 {
        p.clips[n / 2].outPoint -= 0.04
        LookStore.shared.update(p.clips); OverlayStore.shared.update(p)
        let a = CFAbsoluteTimeGetCurrent()
        let b = try await CompositionBuilder.build(project: p, renderSize: sz, fps: 25, preview: true)
        let m = CFAbsoluteTimeGetCurrent()
        let it = AVPlayerItem(asset: b.composition); it.videoComposition = b.videoComposition; it.audioMix = b.audioMix
        let out = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]); it.add(out)
        player.replaceCurrentItem(with: it)
        while it.status == .unknown { try await Task.sleep(for: .milliseconds(1)) }
        let at = CMTime(seconds: b.duration / 2, preferredTimescale: 600)
        await player.seek(to: at, toleranceBefore: .zero, toleranceAfter: .zero)
        while !out.hasNewPixelBuffer(forItemTime: at), CFAbsoluteTimeGetCurrent() - m < 5 { try await Task.sleep(for: .milliseconds(1)) }
        let e = CFAbsoluteTimeGetCurrent(); build.append((m - a) * 1000); first.append((e - m) * 1000)
    }
    print(String(format: "REBUILD %d clips: build median %.0f ms, new item + first frame median %.0f ms (worst %.0f), together %.0f ms", n, pct(build, 0.5), pct(first, 0.5), first.max()!, pct(build, 0.5) + pct(first, 0.5)))
    exit(0)
}
if mode == "still" {   // do captions and texts look right when drawn natively?
    var caps: [Captions] = []
    for (i, a) in [CaptionAnim.highlight, .none].enumerated() { var c = Captions(language: "cs", words: [], cues: [], style: CaptionStyle()); c.style.anim = a; c.style.size = 0.09; c.style.highlight = .lime; c.style.y = i == 0 ? 0.72 : 0.86
        if i == 1 { c.style.font = .rounded; c.style.box = true; c.style.size = 0.055 }
        let ws = (i == 0 ? "Příliš žluťoučký kůň" : "druhá stopa titulků").split(separator: " ").enumerated().map { CaptionWord(text: String($0.element), start: Double($0.offset) * 0.5, end: Double($0.offset) * 0.5 + 0.45) }
        c.cues = [CaptionCue(start: 0, end: 2, text: ws.map(\.text).joined(separator: " "), words: ws)]; caps.append(c) }
    var t = Overlay(kind: .text("Nadpis BOMBOCUT"), start: 0, duration: 2); t.transform = ClipTransform(x: 0, y: -0.3, scale: 1); p.overlays = [t]
    LookStore.shared.update(p.clips); OverlayStore.shared.update(p); CaptionStore.shared.update(caps)
    let b = try await CompositionBuilder.build(project: p, renderSize: CGSize(width: 1080, height: 1920), fps: 25)
    let g = AVAssetImageGenerator(asset: b.composition); g.videoComposition = b.videoComposition; g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
    let im = try await g.image(at: CMTime(seconds: 0.7, preferredTimescale: 600)).image
    try NSBitmapImageRep(cgImage: im).representation(using: .jpeg, properties: [:])!.write(to: URL(fileURLWithPath: args[5])); exit(0)
}
LookStore.shared.update(p.clips); OverlayStore.shared.update(p); CaptionStore.shared.update([])
let size = p.canvas.size(shortSide: shortSide)
let fps = 25.0
let built = try await CompositionBuilder.build(project: p, renderSize: size, fps: fps, preview: mode == "play" || mode == "seek", hdr: mode == "hdr")
print("project \(files.count) layers, render \(Int(size.width))x\(Int(size.height)), \(String(format: "%.1f", built.duration)) s, looks \(looks), load", ProcessInfo.processInfo.systemUptime > 0 ? { var l = [0.0, 0, 0]; getloadavg(&l, 3); return String(format: "%.1f", l[0]) }() : "")

if mode == "reader" || mode == "hdr" {
    let r = try AVAssetReader(asset: built.composition)
    let tracks = try await built.composition.loadTracks(withMediaType: .video)
    let o = AVAssetReaderVideoCompositionOutput(videoTracks: tracks, videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: mode == "hdr" ? kCVPixelFormatType_64RGBAHalf : kCVPixelFormatType_32BGRA])
    o.videoComposition = built.videoComposition; o.alwaysCopiesSampleData = false
    r.add(o); r.startReading()
    let t0 = CFAbsoluteTimeGetCurrent(); var n = 0
    while o.copyNextSampleBuffer() != nil { n += 1 }
    let dt = CFAbsoluteTimeGetCurrent() - t0
    print(String(format: "RENDER %d frames in %.2f s = %.1f fps (real time needs %.0f) %@", n, dt, Double(n) / dt, 1 / built.videoComposition.frameDuration.seconds, r.status == .failed ? "\(r.error!)" : "ok"))
    exit(0)
}
// play in a native window
let app = NSApplication.shared; app.setActivationPolicy(.accessory)
let item = AVPlayerItem(asset: built.composition); item.videoComposition = built.videoComposition; item.audioMix = built.audioMix
let out = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]); item.add(out)
let player = AVPlayer(playerItem: item); player.isMuted = true
let w = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 540, height: 960), styleMask: [.titled], backing: .buffered, defer: false)
w.title = "BOMBOCUT engine, native window (throwaway test)"
let v = NSView(); v.wantsLayer = true; let l = AVPlayerLayer(player: player); l.frame = CGRect(x: 0, y: 0, width: 540, height: 960); v.layer!.addSublayer(l); w.contentView = v
w.orderFrontRegardless()
// the first picture and seeking
let t00 = CFAbsoluteTimeGetCurrent(); while item.status == .unknown { try await Task.sleep(for: .milliseconds(5)) }
print(String(format: "ready after %.0f ms, status %d", (CFAbsoluteTimeGetCurrent() - t00) * 1000, item.status.rawValue))
var seeks: [Double] = [], step: [Double] = []
func shownAfterSeek(_ sec: Double) async throws -> Double {
    let t = CMTime(value: CMTimeValue((sec * fps).rounded()) * 24, timescale: 600)
    let a = CFAbsoluteTimeGetCurrent(); player.seek(to: t, toleranceBefore: .zero, toleranceAfter: .zero) { _ in }
    while CFAbsoluteTimeGetCurrent() - a < 2 {
        var d = CMTime.zero
        if out.hasNewPixelBuffer(forItemTime: t), out.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: &d) != nil, abs(d.seconds - t.seconds) < 0.03 { return (CFAbsoluteTimeGetCurrent() - a) * 1000 }
        try await Task.sleep(for: .microseconds(500))
    }
    return 2000
}
for k in 0..<30 { seeks.append(try await shownAfterSeek(Double((k * 37 + 5) % Int(built.duration * 10)) / 10)) }
for k in 0..<50 { step.append(try await shownAfterSeek(2 + Double(k) / fps)) }
print(String(format: "SEEK to a random frame, until it is drawn: median %.0f ms, 95th %.0f ms, worst %.0f ms", pct(seeks, 0.5), pct(seeks, 0.95), seeks.max()!))
print(String(format: "STEP one frame forward: median %.0f ms, 95th %.0f ms", pct(step, 0.5), pct(step, 0.95)))
if mode == "seek" { exit(0) }
await player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
_ = await player.preroll(atRate: 1)
player.play()
let start = CFAbsoluteTimeGetCurrent(); var shown: [(Double, Double)] = []
let frameLen = built.videoComposition.frameDuration.seconds
while player.currentTime().seconds < built.duration - 0.2, CFAbsoluteTimeGetCurrent() - start < built.duration * 3 {
    let it = player.currentTime(); var disp = CMTime.zero
    if out.hasNewPixelBuffer(forItemTime: it), out.copyPixelBuffer(forItemTime: it, itemTimeForDisplay: &disp) != nil { shown.append((CFAbsoluteTimeGetCurrent() - start, disp.seconds)) }
    try await Task.sleep(for: .milliseconds(3))
}
let wall = CFAbsoluteTimeGetCurrent() - start
let want = Int((built.duration - 0.2) / frameLen)
let gaps = zip(shown.dropFirst(), shown).map { ($0.0 - $1.0) * 1000 }
print(String(format: "PLAY %.1f s of video in %.1f s, frames shown %d of %d (%.1f %%), longest gap %.0f ms, 95th %.0f ms", built.duration - 0.2, wall, shown.count, want, 100 * Double(shown.count) / Double(want), gaps.max() ?? 0, pct(gaps, 0.95)))
exit(0)
