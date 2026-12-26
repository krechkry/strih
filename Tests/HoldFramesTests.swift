import AVFoundation
import CoreImage
import XCTest
@testable import Bombocut

/// Hold frames (iOS 1.5.2 45): a drawing stands for a few frames and then jumps to the next one. The jumps are
/// moments of the clip, so the preview and an export at any frame rate jump at the same ones, after a cut, at
/// another speed and backwards too, and together with Stop Motion on the same clip.
final class HoldFramesTests: XCTestCase {
    // MARK: Which drawing

    func testFramesOfOneDrawing() {
        // 3 frames each on the editor's 30 a second
        XCTAssertEqual((0..<9).map { HoldFrames.index(Double($0) / 30, hold: 3) }, [0, 0, 0, 1, 1, 1, 2, 2, 2])
        XCTAssertEqual((0..<4).map { HoldFrames.index(Double($0) / 30, hold: 1) }, [0, 1, 2, 3])
        XCTAssertEqual(HoldFrames.index(1, hold: 12), 2)
        // a transition's handle before the clip's own start: the drawings before the first one
        XCTAssertEqual((-3..<0).map { HoldFrames.index(Double($0) / 30, hold: 3) }, [-1, -1, -1])
        // out of range or broken numbers
        XCTAssertEqual(HoldFrames.index(1, hold: 500), HoldFrames.index(1, hold: HoldFrames.most))
        XCTAssertEqual(HoldFrames.index(.nan, hold: 3), 0)
        XCTAssertTrue((8...12).contains(Int(HoldFrames.fps) / HoldFrames.usual))      // new drawings a second at first
    }

    /// Each drawing starts at the same moment at every frame rate (the first frame there), and every one lasts its
    /// frames also when the clip starts a hair beside a frame.
    func testSameMomentsAtAnyFrameRate() {
        for fps in [24000.0 / 1001, 24, 25, 30000.0 / 1001, 30, 50, 60] {
            for hold in [1, 2, 3, 5, 12] {
                for n in 0..<400 {
                    let t = Double(n) / fps
                    let frame: Double = t * 30 + 0.03
                    let want = Int((frame / Double(hold)).rounded(.down))
                    XCTAssertEqual(HoldFrames.index(t, hold: hold), want, "\(fps) \(hold) \(n)")
                }
            }
        }
        for off in [-8e-6, 0, 8e-6] {
            for n in 0..<300 {
                let t: Double = Double(n) / 30 + off
                XCTAssertEqual(HoldFrames.index(t, hold: 3), n / 3)
            }
        }
    }

    func testJumpsWithStopMotion() {
        for rate in StopMotionFX.rates {
            for lead in [0, 0.4] {
                for hold in 1...HoldFrames.most {
                    let steps = FrameSteps(fps: rate)
                    var jumps: Set<Int> = [], pictures: [Int: Int] = [:]
                    var before: (drawing: Int, picture: Int)?
                    for n in 0..<600 {
                        let t = Double(n) / 60                        // since the footage starts
                        let picture = steps.index(t)
                        let drawing = HoldFrames.index(steps.held(t) - lead, hold: hold, steps: steps, lead: lead)
                        if let b = before, b.drawing != drawing {
                            XCTAssertNotEqual(b.picture, picture, "\(rate) \(hold): a jump inside a held picture")
                            jumps.insert(picture)
                        }
                        pictures[drawing] = (pictures[drawing] ?? 0) + (before?.picture == picture ? 0 : 1)
                        before = (drawing, picture)
                    }
                    // even: every drawing stands for the same number of pictures, close to the frames asked for
                    let each = Set(pictures.filter { $0.key != pictures.keys.max() }.values)
                    XCTAssertEqual(each.count, 1, "\(rate) \(hold)")
                    let lasts: Double = Double(each.first ?? 0) / rate, asked: Double = max(Double(hold) / 30, 1 / rate)
                    XCTAssertEqual(lasts, asked, accuracy: 0.5 / rate + 1e-9)
                    XCTAssertFalse(jumps.isEmpty)
                }
            }
        }
        // a new Wiggle on a Stop Motion clip: a new shape with every picture
        let steps = FrameSteps(fps: 12)
        XCTAssertEqual((0..<8).map { HoldFrames.index(steps.start($0), hold: HoldFrames.usual, steps: steps) }, Array(0..<8))
    }

    // MARK: In the finished video

    private static let size = CGSize(width: 90, height: 160)

    /// A held picture full of small squares, so any move of it shows.
    private func still() async throws -> String {
        let w = 180, h = 320
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: StillVideo.space,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        for y in 0..<(h / 10) {
            for x in 0..<(w / 10) {
                let k: Int = (x * 7 + y * 13) % 11
                let v = Double(k) / 10
                ctx.setFillColor(CGColor(colorSpace: StillVideo.space, components: [v, 1 - v, Double((x + y) % 2), 1])!)
                ctx.fill(CGRect(x: x * 10, y: y * 10, width: 10, height: 10))
            }
        }
        return try await StillVideo.make(from: ctx.makeImage()!).lastPathComponent
    }

    /// Every frame of the finished video: its time and its picture (gray levels, 0...255).
    @MainActor private func frames(_ p: Project, preview: Bool, fps: Double) async throws -> [(t: Double, px: [Int])] {
        LookStore.shared.update(p.clips)
        StackStore.shared.update(p)
        OverlayStore.shared.update(p)
        let built = try await CompositionBuilder.build(project: p, renderSize: Self.size, fps: fps, preview: preview)
        let out = AVAssetReaderVideoCompositionOutput(videoTracks: try await built.composition.loadTracks(withMediaType: .video),
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        out.videoComposition = built.videoComposition
        let reader = try AVAssetReader(asset: built.composition)
        reader.add(out)
        XCTAssertTrue(reader.startReading(), "\(String(describing: reader.error))")
        var all: [(Double, [Int])] = []
        while let s = out.copyNextSampleBuffer(), let pb = CMSampleBufferGetImageBuffer(s) {
            CVPixelBufferLockBaseAddress(pb, .readOnly)
            let base = CVPixelBufferGetBaseAddress(pb)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRow(pb)
            var px: [Int] = []
            for y in stride(from: 1, to: CVPixelBufferGetHeight(pb), by: 3) {
                for x in stride(from: 1, to: CVPixelBufferGetWidth(pb), by: 3) {
                    let i = y * row + x * 4
                    let b = Int(base[i]), g = Int(base[i + 1]), r = Int(base[i + 2])
                    px.append((b + g + r) / 3)
                }
            }
            CVPixelBufferUnlockBaseAddress(pb, .readOnly)
            all.append((CMSampleBufferGetPresentationTimeStamp(s).seconds, px))
        }
        return all
    }

    private func apart(_ a: [Int], _ b: [Int]) -> Double {
        var sum = 0
        for (x, y) in zip(a, b) { sum += abs(x - y) }
        return Double(sum) / Double(max(a.count, 1))
    }

    /// A clip cut in two, then one twice as fast, then one played backwards: in the preview and in exports at 24, 30
    /// and 60 fps every drawing is the same picture and stands on the frames it should.
    @MainActor func testPreviewAndExportsJumpTogether() async throws {
        let file = try await still()
        defer { try? FileManager.default.removeItem(at: Paths.mediaURL(file)) }
        var whole = Clip(mediaFile: file, sourceDuration: 60)
        whole.outPoint = 1.6
        whole.aspect = 9.0 / 16
        whole.fxs = [ClipFX(kind: .wiggle, wiggle: WiggleFX(amount: 0.7, size: 0.3, hold: 4))]
        let (a, b) = try XCTUnwrap(EditorModel.clipHalves(whole, at: 0.77))
        var fast = whole
        fast.id = UUID()
        fast.speed = 2
        var back = whole.reversing(to: file, length: 60)
        back.id = UUID()
        back.outPoint = back.inPoint + 0.9
        var p = Project(name: "holds")
        p.clips = [a, b, fast, back]
        let starts = p.clipStarts

        func drawing(_ t: Double) -> [Int] {
            let i = (starts.lastIndex { $0 <= t + 1e-4 }) ?? 0
            return [i, HoldFrames.index(t - starts[i], hold: 4)]
        }
        var pictures: [[Int]: [Int]] = [:]
        for (preview, fps) in [(true, 30.0), (false, 30), (false, 60), (false, 24)] {
            let all = try await frames(p, preview: preview, fps: fps)
            XCTAssertGreaterThan(all.count, Int(p.duration * 23))
            for (k, f) in all.enumerated() {
                let d = drawing(f.t)
                if let seen = pictures[d] {
                    XCTAssertLessThan(apart(seen, f.px), 1.5, "preview \(preview), \(fps) fps, \(f.t): not the drawing \(d)")
                } else {
                    pictures[d] = f.px
                }
                if k > 0, drawing(all[k - 1].t) != d {
                    XCTAssertGreaterThan(apart(all[k - 1].px, f.px), 4, "preview \(preview), \(fps) fps, \(f.t): no jump")
                }
            }
        }
        XCTAssertGreaterThan(pictures.count, 20)
    }

    /// With Stop Motion on the clip (its keyframed zoom steps with the held pictures) and on a layer: everything
    /// stands between two steps and changes on them.
    @MainActor func testTheVideoJumpsWithStopMotion() async throws {
        let file = try await still()
        defer { try? FileManager.default.removeItem(at: Paths.mediaURL(file)) }
        var stop = ClipFX.factory(.stopMotion)
        stop.stopMotion?.fps = 8
        let effects = [ClipFX(kind: .wiggle, wiggle: WiggleFX(amount: 0.7, size: 0.3)), stop,
                       ClipFX(kind: .paper, paper: PaperFX(kind: .dirty, amount: 1))]
        var clip = Clip(mediaFile: file, sourceDuration: 60)
        clip.outPoint = 1.5
        clip.aspect = 9.0 / 16
        var plain = Project(name: "layer")
        plain.clips = [clip]
        var layer = Overlay(kind: .video(file: file, sourceDuration: 60, inPoint: 0), start: 0, duration: 1.5)
        layer.aspect = 9.0 / 16
        layer.fxs = effects
        plain.overlays = [layer]
        clip.fxs = effects
        var near = clip.staticLook
        near.transform.scale = 1.6
        clip.sharedKeyframes = [SharedKeyframe(t: 0, look: clip.staticLook), SharedKeyframe(t: 1.5, look: near)]
        var own = Project(name: "clip")
        own.clips = [clip]
        for (name, p) in [("clip", own), ("layer", plain)] {
            for (preview, fps) in [(true, 30.0), (false, 60)] {
                let all = try await frames(p, preview: preview, fps: fps)
                XCTAssertGreaterThan(all.count, 40)
                let steps = FrameSteps(fps: 8)
                for k in 1..<all.count {
                    let moved = apart(all[k - 1].px, all[k].px)
                    if steps.index(all[k - 1].t) == steps.index(all[k].t) {
                        XCTAssertLessThan(moved, 0.5, "\(name), preview \(preview), \(all[k].t): moved inside a held picture")
                    } else {
                        XCTAssertGreaterThan(moved, 4, "\(name), preview \(preview), \(all[k].t): no jump")
                    }
                }
            }
        }
    }
}
