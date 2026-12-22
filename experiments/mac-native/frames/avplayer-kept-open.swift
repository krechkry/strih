// THROWAWAY: the same edit, the same clips, two ways. AVPlayer with the files kept open against an own frame reader (see frames/own-reader.swift).
import AppKit
import AVFoundation
import CoreImage
setvbuf(stdout, nil, _IOLBF, 0)
let home = URL(fileURLWithPath: CommandLine.arguments[1]); let files = ["C1946.MP4", "IMG_1816.MOV", "IMG_1817.MOV"].map { home.appendingPathComponent($0) }
func now() -> Double { CACurrentMediaTime() * 1000 }
func pct(_ a: [Double], _ q: Double) -> Double { let s = a.sorted(); return s[min(s.count - 1, Int(Double(s.count) * q))] }
let ctx = CIContext(mtlDevice: MTLCreateSystemDefaultDevice()!, options: [.workingFormat: CIFormat.RGBAh, .cacheIntermediates: false])
final class Comp: NSObject, AVVideoCompositing, @unchecked Sendable {
    let sourcePixelBufferAttributes: [String: any Sendable]? = [kCVPixelBufferPixelFormatTypeKey as String: [kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]]
    let requiredPixelBufferAttributesForRenderContext: [String: any Sendable] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_64RGBAHalf]
    func renderContextChanged(_ c: AVVideoCompositionRenderContext) {}
    func startRequest(_ r: AVAsynchronousVideoCompositionRequest) {
        let W = r.renderContext.size.width, H = r.renderContext.size.height; var img = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: W, height: H))
        for (i, t) in r.sourceTrackIDs.map(\.int32Value).sorted().enumerated() { guard let p = r.sourceFrame(byTrackID: t) else { continue }
            var s = CIImage(cvPixelBuffer: p); if s.extent.width > s.extent.height { s = s.oriented(.right) }
            let k = W / s.extent.width * (i == 0 ? 1 : 0.5); s = s.transformed(by: CGAffineTransform(scaleX: k, y: k)).transformed(by: CGAffineTransform(translationX: i == 2 ? 1000 : 0, y: i == 0 ? 0 : CGFloat(i) * 900))
            if i == 0 { s = s.applyingFilter("CIColorControls", parameters: ["inputContrast": 1.2, "inputSaturation": 1.1]) }; img = s.composited(over: img) }
        let o = r.renderContext.newPixelBuffer()!; try! ctx.startTask(toRender: img, to: CIRenderDestination(pixelBuffer: o)).waitUntilCompleted(); r.finish(withComposedVideoFrame: o) }
}
struct Cut { var file: Int; var src: Double }
let assets = files.map { AVURLAsset(url: $0) }; var vt: [AVAssetTrack] = [], at: [AVAssetTrack?] = []
for a in assets { vt.append(try await a.loadTracks(withMediaType: .video)[0]); at.append(try await a.loadTracks(withMediaType: .audio).first) }
let app = NSApplication.shared; app.setActivationPolicy(.accessory)
for lanesN in [1, 3] { for N in [50, 300, 1000] {
    var lanes = (0..<lanesN).map { l in (0..<N).map { k in Cut(file: l, src: Double((k * 3 + l) % 8)) } }
    let player = AVPlayer(); player.isMuted = true; var build: [Double] = [], all: [Double] = []
    for k in 0..<14 {
        let t = Double(N) / 2 + 0.2 + Double(k); let a = now(); lanes[0][Int(t)].src = Double((k * 5) % 9) + 0.32
        let c = AVMutableComposition()
        for (i, l) in lanes.enumerated() {
            let v = c.addMutableTrack(withMediaType: .video, preferredTrackID: CMPersistentTrackID(i + 1))!, s = at[i].map { _ in c.addMutableTrack(withMediaType: .audio, preferredTrackID: CMPersistentTrackID(i + 11))! }
            let r = l.map { CMTimeRange(start: CMTime(seconds: $0.src, preferredTimescale: 600), duration: CMTime(value: 600, timescale: 600)) }
            try v.insertTimeRanges(r.map { NSValue(timeRange: $0) }, of: Array(repeating: vt[i], count: N), at: .zero); if let s, let q = at[i] { try s.insertTimeRanges(r.map { NSValue(timeRange: $0) }, of: Array(repeating: q, count: N), at: .zero) }
        }
        let vc = AVMutableVideoComposition(); vc.customVideoCompositorClass = Comp.self; vc.renderSize = CGSize(width: 2160, height: 3840); vc.frameDuration = CMTime(value: 1, timescale: 25)
        let ins = AVMutableVideoCompositionInstruction(); ins.timeRange = CMTimeRange(start: .zero, duration: c.duration); ins.layerInstructions = c.tracks(withMediaType: .video).map { AVMutableVideoCompositionLayerInstruction(assetTrack: $0) }; vc.instructions = [ins]
        let m = now()
        let it = AVPlayerItem(asset: c); it.videoComposition = vc; let out = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_64RGBAHalf]); it.add(out)
        let want = CMTime(seconds: t, preferredTimescale: 600); it.seek(to: want, toleranceBefore: .zero, toleranceAfter: .zero, completionHandler: nil); player.replaceCurrentItem(with: it)
        while !out.hasNewPixelBuffer(forItemTime: want), now() - a < 5000 { try await Task.sleep(for: .microseconds(500)) }
        if k > 1 { build.append(m - a); all.append(now() - a) }
    }
    print(String(format: "AVPlayer, files kept open, 4K 10 bit in, 16 bit float: %d lane(s) x %4d clips: build %.0f ms, new picture median %.0f ms, 95th %.0f ms", lanesN, N, pct(build, 0.5), pct(all, 0.5), pct(all, 0.95)))
} }
exit(0)
