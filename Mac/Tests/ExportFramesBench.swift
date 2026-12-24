import AVFoundation
import CryptoKit
import XCTest
@testable import Bombocut

/// Every frame of an export as it is drawn, in a file, to compare two versions of the app:
/// `TEST_RUNNER_BOMBOCUT_FRAMES=file.json` and `TEST_RUNNER_BOMBOCUT_FRAMES_FROM=footage` for one of them.
@MainActor
final class ExportFramesBench: XCTestCase {
    func testFrames() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let out = env["BOMBOCUT_FRAMES"], let from = env["BOMBOCUT_FRAMES_FROM"] else { throw XCTSkip("only when asked") }
        let src = URL(fileURLWithPath: from), file = src.lastPathComponent
        Paths.ensure()
        try? FileManager.default.createSymbolicLink(at: Paths.mediaURL(file), withDestinationURL: src)
        var all: [String: [String]] = [:], points = Data()   // (a few thousand points of each frame: how far two that aren't the same are)
        let blur: (inout Clip) -> Void = { $0.motionBlurOn = true; $0.motionBlur = 0.5 }
        let shutter: (inout Clip) -> Void = { $0.fxs = [ClipFX.factory(.slowShutter)] }
        let bend: (inout Clip) -> Void = { $0.speedCurve = [SpeedPoint(t: 0, v: 1), SpeedPoint(t: 0.35, v: 3), SpeedPoint(t: 0.6, v: 0.4), SpeedPoint(t: 1, v: 1)] }
        typealias Change = (inout Clip) -> Void
        let bothBend: Change = { blur(&$0); shutter(&$0); bend(&$0) }, bendBlur: Change = { blur(&$0); bend(&$0) }
        let smooth: Change = { $0.speed = 0.4; $0.smoothSlowMo = true }
        let lens: Change = { $0.fxs = [ClipFX.factory(.lensBlur)] }, helios: Change = { $0.fxs = [ClipFX.factory(.helios)] }
        let person: Change = { $0.mask = SubjectMask(kind: .person, blur: 0.6) }
        let cases: [(String, Int, Bool, Change)] = [
            ("blur", 1080, false, blur), ("blur-4k", 2160, false, blur), ("shutter", 1080, false, shutter), ("shutter-4k", 2160, false, shutter),
            ("both-bend", 1080, false, bothBend), ("bend-blur", 1080, false, bendBlur), ("smooth", 1080, false, smooth),
            ("over-blur", 1080, true, blur), ("over-shutter", 1080, true, shutter),
            ("lens", 1080, false, lens), ("helios", 1080, false, helios), ("person", 1080, false, person),
        ]
        for (name, side, over, change) in cases {
            var c = Clip(mediaFile: file, sourceDuration: 10)
            (c.inPoint, c.outPoint, c.aspect, c.fill) = (2, 4, 16.0 / 9, true)
            var p = Project(name: name)
            p.canvas = Canvas(ratioW: 16, ratioH: 9)
            if over {
                p.clips = [c]
                var d = c
                d.id = UUID()
                change(&d)
                d.transform.scale = 0.5
                p.overlays = [Overlay.of(d, at: 0, canvas: p.canvas.aspect)]
                p.normalizeOverlays()
            } else { change(&c); p.clips = [c] }
            LookStore.shared.update(p.clips)
            CutLive.shared.update(p.clips)
            StackStore.shared.update(p)
            CaptionStore.shared.update(p.captionTracks)
            OverlayStore.shared.update(p)
            let b = try await CompositionBuilder.build(project: p, renderSize: p.canvas.size(shortSide: side), fps: 25, preview: false)
            let r = try AVAssetReader(asset: b.composition)
            let o = AVAssetReaderVideoCompositionOutput(videoTracks: try await b.composition.loadTracks(withMediaType: .video), videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
            o.videoComposition = b.videoComposition
            r.add(o)
            r.startReading()
            var list: [String] = []
            while let s = o.copyNextSampleBuffer() {
                guard let pb = CMSampleBufferGetImageBuffer(s) else { continue }
                CVPixelBufferLockBaseAddress(pb, .readOnly)
                var h = SHA256()
                let row = CVPixelBufferGetBytesPerRow(pb), base = CVPixelBufferGetBaseAddress(pb)!
                for y in 0..<CVPixelBufferGetHeight(pb) { h.update(bufferPointer: UnsafeRawBufferPointer(start: base + y * row, count: CVPixelBufferGetWidth(pb) * 4)) }
                let step = CVPixelBufferGetHeight(pb) / 90
                for y in stride(from: 0, to: 90 * step, by: step) { for x in stride(from: 0, to: 160 * step, by: step) { points.append((base + y * row + x * 4).assumingMemoryBound(to: UInt8.self), count: 3) } }
                CVPixelBufferUnlockBaseAddress(pb, .readOnly)
                list.append(h.finalize().map { String(format: "%02x", $0) }.joined())
            }
            XCTAssertGreaterThan(list.count, 20, name)
            all[name] = list
            print("BENCH frames", name, list.count)
        }
        try JSONEncoder().encode(all).write(to: URL(fileURLWithPath: out))
        try points.write(to: URL(fileURLWithPath: out + ".points"))
    }
}
