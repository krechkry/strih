import AVFoundation
import CoreImage
import XCTest
@testable import Bombocut

/// Texts with everything captions can do (iOS 1.6 15): old projects as they were, the words' timing, parts, presets,
/// cutting, captions dragged into the layers.
final class TextMotionTests: XCTestCase {
    private let size = CGSize(width: 180, height: 320)
    private let ctx = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])

    private func text(_ s: String, _ duration: Double = 4, _ change: (inout CaptionStyle) -> Void = { _ in }) -> Overlay {
        var o = Overlay(kind: .text(s), start: 1, duration: duration)
        o.restyle(change)
        return o
    }

    /// The layer at `t` on an empty canvas, as bytes.
    private func pixels(_ o: Overlay, _ t: Double) -> [UInt8] {
        let area = CGRect(origin: .zero, size: size)
        let clear = CIImage(color: .clear).cropped(to: area)
        let img = OverlayRenderer.shared.layer(o, at: t, size: size, canvasAspect: size.width / size.height) { _ in nil }
        let out = (img?.composited(over: clear) ?? clear).cropped(to: area)
        var px = [UInt8](repeating: 0, count: Int(size.width * size.height) * 4)
        ctx.render(out, toBitmap: &px, rowBytes: Int(size.width) * 4, bounds: area, format: .RGBA8, colorSpace: nil)
        return px
    }

    private func ink(_ o: Overlay, _ t: Double) -> Int { stride(from: 3, to: Int(size.width * size.height) * 4, by: 4).reduce(0) { $0 + Int(pixelsOf(o, t)[$1]) } }

    private var last: (Overlay, Double, [UInt8])?
    private func pixelsOf(_ o: Overlay, _ t: Double) -> [UInt8] {
        if let l = last, l.0 == o, l.1 == t { return l.2 }
        let p = pixels(o, t)
        last = (o, t, p)
        return p
    }

    private func plan(_ o: Overlay) -> TextPlan {
        guard case .text(let s) = o.kind else { fatalError() }
        return TextPlan(s, style: o.style.asText, words: o.textWords, duration: o.duration)
    }

    /// How far apart two pictures are: the biggest difference in any channel.
    private func off(_ a: [UInt8], _ b: [UInt8]) -> Int { zip(a, b).reduce(0) { max($0, abs(Int($1.0) - Int($1.1))) } }

    // MARK: Old projects

    /// Everything a text could carry without anyone seeing it.
    private func oldText() -> Overlay {
        var o = Overlay(kind: .text("Starý text\nna dvou řádcích"), start: 1, duration: 4)
        o.style.stacked = true
        o.style.vhs = true
        o.style.activeColors = CaptionStyle.brainrotActive
        o.style.wordBox = true
        o.style.wordBoxSlide = true
        o.style.maxWords = 1
        o.style.maxChars = 8
        o.style.lines = 1
        return o
    }

    func testAnOldTextLooksTheSame() {
        for anim in CaptionAnim.allCases {
            var old = oldText()
            old.style.anim = anim
            let was = CaptionRenderer.shared.textImage("Starý text\nna dvou řádcích", style: old.style, canvas: size)!
            let box = OverlayRenderer.shared.baseSize(old, canvas: size, canvasAspect: size.width / size.height, at: 2)
            XCTAssertEqual(box.width, was.extent.width, accuracy: 12)
            // it never moves, and nothing of what it carries shows
            let first = pixels(old, 1.02)
            XCTAssertLessThanOrEqual(off(first, pixels(old, 2.9)), 1, anim.rawValue)
            guard anim == .none else { continue }
            var plain = old
            plain.style.stacked = nil
            plain.style.vhs = nil
            plain.style.activeColors = nil
            plain.style.wordBox = nil
            plain.style.wordBoxSlide = nil
            plain.style.maxWords = nil
            XCTAssertLessThanOrEqual(off(first, pixels(plain, 2.9)), 1)
        }
    }

    func testAnOldTextIsSavedAsItWasUntilYouChangeIt() throws {
        let old = oldText()
        let data = try ProjectCoder.encode(old)
        let words = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(words.contains("\"motion\"") || words.contains("textWords"))
        var back = try ProjectCoder.decode(Overlay.self, from: data)
        XCTAssertEqual(back, old)
        back.restyle { $0.size = old.style.size }        // nothing changed
        XCTAssertEqual(back, old)
        // the first change brings nothing hidden to life
        let before = pixels(old, 2)
        back.restyle { $0.behindSubject = true }
        XCTAssertNotNil(back.style.motion)
        XCTAssertNil(back.style.stacked)
        XCTAssertNil(back.style.vhs)
        XCTAssertNil(back.style.maxWords)
        XCTAssertLessThanOrEqual(off(pixels(back, 2), before), 1)
    }

    func testNewSettingsSurviveAnAppThatDoesNotKnowThem() throws {
        // what 1.5.2 does: reads a style with keys it has never heard of and writes them back
        var o = text("Ahoj světe") { $0.anim = .wordRise; $0.maxWords = 1; $0.motion?.pace = 5 }
        o.style.motion?.lines = 2
        let data = try ProjectCoder.encode(o)
        XCTAssertEqual(try ProjectCoder.decode(Overlay.self, from: data), o)
        // there the text stands still: its own `anim` says none
        XCTAssertEqual(o.style.anim, .none)
        XCTAssertEqual(o.style.asText.anim, .wordRise)
        var p = Project(name: "t")
        p.overlays = [o]
        XCTAssertTrue(ProjectFormat.needed(by: p).needs.isEmpty)
        // an animation from the future stays in the file
        let future = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "wordRise", with: "hologram")
        let read = try ProjectCoder.decode(Overlay.self, from: Data(future.utf8))
        XCTAssertEqual(read.style.asText.anim, .none)
        XCTAssertTrue(String(decoding: try ProjectCoder.encode(read), as: UTF8.self).contains("hologram"))
    }

    // MARK: Timing

    func testWordsComeAtOnePaceAndFitTheLayer() {
        let words = "jedna dvě tři čtyři pět šest sedm osm"
        for anim in CaptionAnim.allCases where anim.bringsWords {
            let long = plan(text(words, 20) { $0.anim = anim })
            XCTAssertEqual(long.step, 1 / TextMotion.usualPace, accuracy: 1e-9)
            for d in [4.0, 1.5, 0.3] {
                let p = plan(text(words, d) { $0.anim = anim })
                let starts = p.cues.flatMap(\.words).map(\.start)
                XCTAssertEqual(starts.count, 8)
                for (a, b) in zip(starts, starts.dropFirst()) { XCTAssertEqual(b - a, p.step, accuracy: 1e-9) }
                XCTAssertLessThanOrEqual(starts.last! + p.step, d * 0.8 + 1e-9, "\(anim) \(d)")
            }
        }
        let fast = plan(text(words, 20) { $0.anim = .words; $0.motion?.pace = 8 })
        XCTAssertEqual(fast.step, 0.125, accuracy: 1e-9)
    }

    func testHighlightGoesThroughTheWholeText() {
        for d in [2.0, 9.0] {
            let p = plan(text("jedna dvě tři čtyři", d) { $0.anim = .highlight; $0.motion?.pace = 10 })
            XCTAssertEqual(p.cues[0].words.map(\.start), [0, d / 4, d / 2, d * 3 / 4])
        }
    }

    // MARK: Parts

    func testAFewWordsAtATime() {
        let s = "Letní výprodej – jenom\ndnes"
        XCTAssertEqual(plan(text(s) { $0.maxWords = 1 }).cues.map(\.text), ["Letní", "výprodej –", "jenom", "dnes"])
        XCTAssertEqual(plan(text(s) { $0.maxWords = 2 }).cues.map(\.text), ["Letní výprodej –", "jenom\ndnes"])
        XCTAssertEqual(plan(text(s) { $0.maxWords = 10 }).cues.map(\.text), [s])
        XCTAssertEqual(plan(text(s)).cues.map(\.text), [s])
        // one after another with no gap, the last one stays to the end
        let p = plan(text(s, 6) { $0.maxWords = 1; $0.motion?.pace = 2 })
        XCTAssertEqual(p.cues.map(\.start), [0, 0.5, 1.5, 2])
        for (a, b) in zip(p.cues, p.cues.dropFirst()) { XCTAssertEqual(a.end, b.start) }
        XCTAssertEqual(p.cues.last!.end, 6)
        for d in [2.0, 0.6] { XCTAssertLessThan(plan(text(s, d) { $0.maxWords = 1 }).cues.last!.start, d) }
    }

    func testLinesAndCharacters() {
        let s = "jedna dvě\ntři čtyři pět"
        func cues(_ lines: Int?, _ chars: Int?) -> [String] {
            plan(text(s) { $0.motion?.lines = lines; $0.motion?.chars = chars }).cues.map(\.text)
        }
        XCTAssertEqual(cues(1, nil), ["jedna dvě tři čtyři pět"])
        XCTAssertEqual(cues(2, nil).first?.components(separatedBy: "\n").count, 2)
        XCTAssertEqual(cues(nil, 10), ["jedna dvě\ntři čtyři\npět"])
        XCTAssertEqual(cues(1, 10), ["jedna dvě", "tři čtyři", "pět"])
    }

    // MARK: Drawing

    func testEveryAnimationEndsWithTheWholeTextAndNeverBlinks() {
        let still = text("medvěd medvěd medvěd")
        for anim in CaptionAnim.allCases {
            let o = text("medvěd medvěd medvěd") { $0.anim = anim }
            let full = ink(still, 3), now = ink(o, 4)
            XCTAssertEqual(Double(now), Double(full), accuracy: Double(full) * 0.12, anim.rawValue)
            let one = text("medvěd medvěd medvěd") { $0.anim = anim; $0.maxWords = 1; $0.motion?.pace = 6 }
            for t in stride(from: 1.17, to: 1.6, by: 1.0 / 30) {
                XCTAssertGreaterThan(ink(one, t), full / 3 / 12, "\(anim.rawValue) \(t)")
            }
        }
    }

    func testStackedVHSAndSpokenColorsShow() {
        let plain = pixels(text("Tohle je velký medvěd"), 3)
        XCTAssertGreaterThan(off(plain, pixels(text("Tohle je velký medvěd") { $0.stacked = true }, 3)), 20)
        XCTAssertGreaterThan(off(plain, pixels(text("Tohle je velký medvěd") { $0.vhs = true }, 3)), 20)
        XCTAssertGreaterThan(off(plain, pixels(text("Tohle je velký medvěd") { $0.activeColors = CaptionStyle.brainrotActive }, 3)), 20)
        XCTAssertGreaterThan(off(plain, pixels(text("Tohle je velký medvěd") { $0.wordBox = true; $0.anim = .highlight }, 3)), 20)
    }

    func testAMovingTextStaysInItsPlace() {
        // Pop and Slide up reach past the text's box: the box (and what it turns around) must not move with them
        for anim in [CaptionAnim.pop, .slide, .popWords] {
            let o = text("medvěd") { $0.anim = anim }
            let base = OverlayRenderer.shared.baseSize(o, canvas: size, canvasAspect: size.width / size.height, at: 1.05)
            XCTAssertEqual(base, OverlayRenderer.shared.baseSize(o, canvas: size, canvasAspect: size.width / size.height, at: 3))
            var big = o
            big.transform.scale = 2
            big.transform.rotation = .pi / 2
            XCTAssertGreaterThan(ink(big, 3), ink(o, 3) * 3)
        }
    }

    /// The middle of what is drawn.
    private func middle(_ o: Overlay, _ t: Double) -> CGPoint {
        let p = pixels(o, t), w = Int(size.width)
        var (sum, x, y) = (0.0, 0.0, 0.0)
        for i in stride(from: 3, to: p.count, by: 4) where p[i] > 0 {
            let a = Double(p[i]), k = i / 4
            sum += a
            x += a * Double(k % w)
            y += a * Double(k / w)
        }
        return CGPoint(x: x / max(sum, 1), y: y / max(sum, 1))
    }

    func testWithEffects() {
        var o = text("medvěd") { $0.anim = .pop }
        o.transform.y = 0.1
        var looked = o
        looked.effects.grain = 0.3
        looked.fxs = [ClipFX.factory(.gaussianBlur), ClipFX.factory(.dropShadow)]
        // in the middle of its pop (bigger than its box) and later: the effects leave it where it is
        for t in [1.1, 1.15, 3.0] {
            XCTAssertGreaterThan(ink(looked, t), 0)
            XCTAssertEqual(middle(looked, t).x, middle(o, t).x, accuracy: 6)
            XCTAssertEqual(middle(o, t).x, size.width / 2, accuracy: 3)
        }
    }

    /// The whole canvas: how much light a project's layers put on black at `t`, and its middle across.
    private func light(_ p: Project, _ t: Double) -> (sum: Double, x: Double) {
        OverlayStore.shared.update(p)
        OverlayStore.shared.update(p.overlays, canvasAspect: size.width / size.height)
        defer { OverlayStore.shared.update([], canvasAspect: 1) }
        let area = CGRect(origin: .zero, size: size), w = Int(size.width)
        let img = OverlayRenderer.shared.draw(on: CIImage(color: .black).cropped(to: area), at: t, size: size) { _ in nil }
        var px = [UInt8](repeating: 0, count: w * Int(size.height) * 4)
        ctx.render(img, toBitmap: &px, rowBytes: w * 4, bounds: area, format: .RGBA8, colorSpace: nil)
        var sum = 0.0, x = 0.0
        for i in stride(from: 0, to: px.count, by: 4) where px[i] > 0 {
            sum += Double(px[i])
            x += Double(px[i]) * Double((i / 4) % w)
        }
        return (sum, x / max(sum, 1))
    }

    func testItsOwnWayInKeyframesAndAStack() {
        var o = text("medvěd medvěd") { $0.anim = .words; $0.motion?.pace = 1 }
        var p = Project(name: "t")
        p.overlays = [o]
        let alone = light(p, 1.5), all = light(p, 3.5)
        XCTAssertGreaterThan(all.sum, alone.sum * 1.6)            // the second word came
        // the layer's own fade goes on top of the words coming in
        o.anim.inAnim = .fade
        o.anim.inDur = 1
        p.overlays = [o]
        XCTAssertLessThan(light(p, 1.5).sum, alone.sum * 0.9)
        XCTAssertEqual(light(p, 3.5).sum, all.sum, accuracy: all.sum * 0.01)
        o.anim.inAnim = .none
        // keyframes move it while the words come
        o.changePose(at: 1) { t, _ in t.x = -0.1 }
        o.keyframes.insert(Keyframe(t: 0, .move(ClipTransform(x: -0.15))))
        o.keyframes.insert(Keyframe(t: 3, .move(ClipTransform(x: 0.15))))
        p.overlays = [o]
        XCTAssertLessThan(light(p, 2.2).x, light(p, 3.9).x - 10)
        // in a Stack made smaller
        o.keyframes = []
        o.transform = ClipTransform()
        var other = text("a")
        other.start = 20
        p.overlays = [o, other]
        let plain = light(p, 3.5).sum
        var st = ClipStack(clipIDs: [])
        st.layerIDs = [o.id, other.id]
        st.transform.scale = 0.5
        p.stacks = [st]
        let small = light(p, 3.5).sum
        XCTAssertGreaterThan(small, plain * 0.15)
        XCTAssertLessThan(small, plain * 0.4)
        XCTAssertLessThan(light(p, 1.5).sum, small * 0.7)
    }

    // MARK: Cutting and trimming

    @MainActor func testASplitTextGoesOnOverTheCut() throws {
        for anim in [CaptionAnim.words, .highlight, .wordRise, .typewriter] {
            let o = text("jedna dvě tři čtyři pět") { $0.anim = anim; $0.motion?.pace = 2 }
            let (a, b) = try XCTUnwrap(EditorModel.overlayHalves(o, at: 2.2))
            for t in [1.107, 1.813, 2.157] { XCTAssertLessThanOrEqual(off(pixels(a, t), pixels(o, t)), 1, "\(anim) \(t)") }
            for t in [2.213, 2.613, 3.417, 4.507] { XCTAssertLessThanOrEqual(off(pixels(b, t), pixels(o, t)), 1, "\(anim) \(t)") }
            let (c, d) = try XCTUnwrap(EditorModel.overlayHalves(b, at: 3))
            XCTAssertLessThanOrEqual(off(pixels(c, 2.613), pixels(o, 2.613)), 1)
            XCTAssertLessThanOrEqual(off(pixels(d, 3.417), pixels(o, 3.417)), 1)
            // the same when a Stack's trim cuts it
            let trimmed = try XCTUnwrap(o.trimmed(head: 1.2, tail: 0.5))
            XCTAssertLessThanOrEqual(off(pixels(trimmed, 2.613), pixels(o, 2.613)), 1)
            // another animation or another text in the second half starts from the beginning
            var other = b
            other.restyle { $0.anim = .popWords }
            XCTAssertNil(other.textWords)
            other = b
            other.retype("něco jiného")
            XCTAssertNil(other.textWords)
        }
        let still = text("jedna dvě")
        XCTAssertNil(try XCTUnwrap(EditorModel.overlayHalves(still, at: 2)).1.textWords)
    }

    // MARK: Presets

    func testACaptionLookOnAText() {
        for t in CaptionTemplate.builtIns {
            var o = text("Ahoj světe") { $0.maxWords = 3; $0.motion?.pace = 7 }
            o.style.y = 0.3
            let (transform, duration) = (o.transform, o.duration)
            o.wear(t.style)
            let s = o.style.asText
            XCTAssertEqual(s.anim, t.style.anim, t.name)
            XCTAssertEqual(s.size, t.style.size)
            XCTAssertEqual(s.stacked, t.style.stacked)
            XCTAssertEqual(s.vhs, t.style.vhs)
            XCTAssertEqual(s.y, 0.3)
            XCTAssertEqual(s.maxWords, 3)
            XCTAssertEqual(s.motion?.pace, 7)
            XCTAssertNil(s.motion?.chars)
            XCTAssertEqual(o.transform, transform)
            XCTAssertEqual(o.duration, duration)
            XCTAssertGreaterThan(ink(o, 4), 0, t.name)
        }
    }

    func testASavedPresetKeepsTheAnimation() throws {
        let o = text("Ahoj") { $0.anim = .popWords; $0.maxWords = 2 }
        let p = TextPreset(name: "moje", style: o.style)
        let back = try ProjectCoder.decode(TextPreset.self, from: ProjectCoder.encode(p))
        XCTAssertEqual(back.style.asText.anim, .popWords)
        XCTAssertEqual(back.style.maxWords, 2)
        // one saved before looks the same as the text it was made from, whatever it carries unseen
        XCTAssertEqual(TextPreset.look(oldText().style), TextPreset.look({ var s = oldText().style; s.vhs = nil; return s }()))
    }

    // MARK: A caption into the layers

    @MainActor func testACaptionDraggedIntoTheLayersKeepsItsAnimationAndTimes() async throws {
        let file = try await TestMedia.video(seconds: 8)
        var p = Project(name: "t")
        p.clips = [Clip(mediaFile: file, sourceDuration: 8)]
        var style = CaptionTemplate.builtIns.first { $0.name == "Popping" }!.style
        style.lines = 2
        let ws = [CaptionWord(text: "ahoj", start: 2, end: 2.3), CaptionWord(text: "ty", start: 2.35, end: 2.5),
                  CaptionWord(text: "tam", start: 3, end: 3.4)]
        var caps = Captions(language: "cs", words: ws, cues: [], style: style, templateID: nil)
        caps.cues = [CaptionCue(start: 2, end: 3.6, text: "ahoj ty\ntam", words: ws)]
        p.captionTracks = [caps]
        let model = EditorModel(project: p, store: ProjectStore())
        model.cueToText(track: 0, caps.cues[0].id, at: 2)
        let o = try XCTUnwrap(model.project.overlays.first)
        XCTAssertEqual(o.style.asText.anim, .popWords)
        let starts = plan(o).cues[0].words.map(\.start)
        for (a, b) in zip(starts, [0, 0.35, 1]) { XCTAssertEqual(a, b, accuracy: 1e-6) }
        // made longer it keeps them, made shorter they still fit
        var long = o
        long.duration = 5
        XCTAssertEqual(plan(long).cues[0].words[2].start, 1, accuracy: 1e-6)
        var short = o
        short.duration = 0.8
        XCTAssertLessThan(plan(short).cues[0].words[2].start, 0.8)
        // a pace set by hand takes over
        var paced = o
        paced.restyle { $0.motion?.pace = 9 }
        XCTAssertNil(paced.textWords?.starts)
        // a corrected word keeps the times, an added one doesn't
        var typed = o
        typed.retype("čau ty\ntam")
        XCTAssertNotNil(typed.textWords?.starts)
        typed.retype("čau ty tam všichni")
        XCTAssertNil(typed.textWords)
    }

    // MARK: Export

    /// The words come in the finished file at the same moments as in the preview.
    func testTheWordsComeInTheExport() async throws {
        let file = try await TestMedia.video(seconds: 3, level: 0)
        defer { try? FileManager.default.removeItem(at: Paths.mediaURL(file)) }
        var p = Project(name: "t")
        p.clips = [Clip(mediaFile: file, sourceDuration: 3)]
        var o = text("medvěd medvěd medvěd", 3) { $0.anim = .words; $0.motion?.pace = 1.25; $0.size = 0.12; $0.motion?.chars = 8 }
        o.start = 0
        p.overlays = [o]
        let url = try await Exporter().export(project: p, settings: ExportSettings(width: 180, height: 320, fps: 30, bitrateMbps: 4, hevc: false)) { _ in }
        defer { try? FileManager.default.removeItem(at: url) }
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        var light: [Double] = []
        for t in [0.6, 1.4, 2.4] {
            let cg = try await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)).image
            let mean = CIImage(cgImage: cg).applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(x: 0, y: 0, z: 180, w: 320)])
            var px = [Float](repeating: 0, count: 4)
            ctx.render(mean, toBitmap: &px, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBAf, colorSpace: nil)
            light.append(Double(px[0]))
        }
        XCTAssertGreaterThan(light[0], 0.005)
        XCTAssertEqual(light[1] / light[0], 2, accuracy: 0.35)
        XCTAssertEqual(light[2] / light[0], 3, accuracy: 0.5)
    }

    // MARK: Speed

    /// An animated text costs about what the same animated caption does.
    func testAnAnimatedTextIsNoSlowerThanACaption() {
        let words = "Tohle je docela dlouhý text na dva řádky"
        for anim in [CaptionAnim.wordRise, .popWords, .typewriter] {
            var s = CaptionStyle()
            s.anim = anim
            s.motion = nil
            var cue = CaptionCue(start: 0, end: 4, text: "Tohle je docela dlouhý\ntext na dva řádky", words: [])
            let step = 1 / TextMotion.usualPace
            cue.words = TextPlan.words(words).enumerated().map { CaptionWord(text: $1, start: Double($0) * step, end: Double($0 + 1) * step) }
            let caps = Captions(language: "cs", words: cue.words, cues: [cue], style: s, templateID: nil)
            var o = Overlay(kind: .text(cue.text), start: 0, duration: 4)
            o.style = s
            o.style.motion = TextMotion(anim: anim)
            o.style.anim = .none
            let big = CGSize(width: 1080, height: 1920)
            func time(_ draw: (Double) -> Void) -> Double {
                CaptionRenderer.shared.clearCache()
                let from = CACurrentMediaTime()
                for f in 0..<120 { draw(Double(f) / 30) }
                return CACurrentMediaTime() - from
            }
            _ = time { _ = CaptionRenderer.shared.overlay(caps, at: $0, canvas: big) }
            let caption = time { _ = CaptionRenderer.shared.overlay(caps, at: $0, canvas: big) }
            let layer = time { t in _ = OverlayRenderer.shared.layer(o, at: t, size: big, canvasAspect: 9.0 / 16) { _ in nil } }
            print("TEXTSPEED \(anim.rawValue): caption \(caption * 1000 / 120) ms, text \(layer * 1000 / 120) ms")
            XCTAssertLessThan(layer, caption * 2 + 0.1, anim.rawValue)
        }
    }
}
