import AVFoundation
import XCTest
@testable import Bombocut

/// Tidy changes nothing that is seen or heard: the frames and the sound of many projects before and after, compared
/// number by number. The projects are thrown together at random: layers over layers, masks, modes, keys, adjustment
/// layers, transitions, speed curves, detached sound, hidden, silent and locked tracks.
@MainActor
final class TidyPictureTests: XCTestCase {
    private static let size = CGSize(width: 180, height: 320)

    private func show(_ p: Project) {
        LookStore.shared.update(p.clips)
        CutLive.shared.update(p.clips)
        StackStore.shared.update(p)
        CaptionStore.shared.update(p.captionTracks)
        OverlayStore.shared.update(p)
    }

    private func frames(_ p: Project, at times: [Double]) async throws -> [[UInt8]] {
        show(p)
        let b = try await CompositionBuilder.build(project: p, renderSize: Self.size, fps: 25)
        let g = AVAssetImageGenerator(asset: b.composition)
        g.videoComposition = b.videoComposition
        g.requestedTimeToleranceBefore = .zero
        g.requestedTimeToleranceAfter = .zero
        var out: [[UInt8]] = []
        for t in times { out.append(LayerClipTests.pixels(try await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image)) }
        return out
    }

    private func sound(_ p: Project) async throws -> [Float] {
        show(p)
        let b = try await CompositionBuilder.build(project: p, renderSize: CGSize(width: 90, height: 160), fps: 25)
        let tracks = try await b.composition.loadTracks(withMediaType: .audio)
        guard !tracks.isEmpty else { return [] }
        let r = try AVAssetReader(asset: b.composition)
        let out = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
        out.audioMix = b.audioMix
        r.add(out)
        XCTAssertTrue(r.startReading())
        var all: [Float] = []
        while let sb = out.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sb) else { continue }
            var d = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / 4)
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: d.count * 4, destination: &d)
            all += d
        }
        return all
    }

    /// A round see-through picture.
    private static func drawnPicture() throws -> String {
        let name = "drawn-round.png", url = Paths.mediaURL(name)
        Paths.ensure()
        let c = CGContext(data: nil, width: 200, height: 120, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(red: 1, green: 0.3, blue: 0.1, alpha: 0.7))
        c.fillEllipse(in: CGRect(x: 10, y: 5, width: 180, height: 110))
        let d = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(d, c.makeImage()!, nil)
        XCTAssertTrue(CGImageDestinationFinalize(d))
        return name
    }

    /// Eight seconds of anything. Titles and shots lie next to each other on the same tracks, so there is work to do.
    private func thrown(_ d: inout Dice, _ picture: String) async throws -> Project {
        let long = 8.0
        func place() -> ClipTransform {
            ClipTransform(x: d.within(-0.25...0.25), y: d.within(-0.25...0.25), scale: d.within(0.3...1.1), rotation: d.chance(0.4) ? d.within(-0.6...0.6) : 0)
        }
        func shot(_ length: Double) async throws -> Clip {
            let tall = d.chance(0.4), from = d.within(0...(6 - min(5.5, length)) * 0.9)
            var c = try await Drawn.clip(tall ? 180 : 320, tall ? 320 : 180, from: from, to: min(6, from + length))
            c.fill = d.chance(0.5)
            if d.chance(0.6) { c.transform = place() }
            if d.chance(0.3) { c.opacity = d.within(0.3...0.9) }
            if d.chance(0.3) { c.effects.exposure = d.within(-0.5...0.5); c.effects.saturation = d.within(-0.8...0.5) }
            if d.chance(0.15) { c.mask = SubjectMask() }
            if d.chance(0.15) { c.key = ChromaKey() }
            if d.chance(0.2) { c.volume = d.within(0...1.9) }
            if d.chance(0.2) { c.fxs = [ClipFX.factory(d.one([.vhs, .gaussianBlur, .invertColor]))] }
            if d.chance(0.2) { (c.fadeIn, c.fadeOut) = (0.3, 0.4) }
            return c
        }
        var p = Project(name: "x")
        var t = 0.0
        while t < long - 0.3 {
            let l = min(d.within(0.8...4), long - t)
            var c = d.chance(0.25) ? Clip.gap(l) : try await shot(l)
            if !c.isGap, d.chance(0.25) { c.speedCurve = [SpeedPoint(t: 0, v: 0.6), SpeedPoint(t: 0.5, v: 2), SpeedPoint(t: 1, v: 1)] }
            p.clips.append(c)
            t += c.duration
        }
        let lanes = Int(d.within(2...5))
        for l in 2...lanes {
            var t = d.within(0...2)
            while t < long - 0.4 {
                let length = min(d.within(0.4...3), long - t)
                var o: Overlay
                switch Int(d.within(0...9.99)) {
                case 0...2:
                    o = Overlay(kind: .text(d.one(["Ahoj", "Text\nna dva", "123"])), start: t, duration: length)
                    o.transform = place()
                    o.style.size = 0.12
                case 3:
                    o = Overlay(kind: .adjustment, start: t, duration: length)
                    o.effects.exposure = d.within(-0.6...0.6)
                    o.effects.temperature = d.within(-0.8...0.8)
                case 4:
                    o = Overlay(kind: .image(file: picture), start: t, duration: length)
                    o.aspect = 200.0 / 120
                    o.transform = place()
                case 5:
                    o = Overlay(kind: .video(file: try await Drawn.movie(), sourceDuration: 6, inPoint: 0.5), start: t, duration: min(length, 2))
                    o.aspect = 320.0 / 180
                    o.transform = place()
                    if d.chance(0.5) { o.loop = 1 }
                    if d.chance(0.4) { o.key = ChromaKey() }
                    if d.chance(0.3) { o.behindSubject = true }
                default:
                    // two shots, sometimes with a transition between them
                    let a = try await shot(length)
                    o = Overlay.of(a, at: t, canvas: p.canvas.aspect)
                    let next = t + o.duration
                    if d.chance(0.5), next < long - 1.2 {
                        var b = try await shot(1)
                        if d.chance(0.7) { b.cut = CutTransition(); b.cut?.duration = 0.4 }
                        var x = Overlay.of(b, at: next, canvas: p.canvas.aspect)
                        (x.lane, x.track) = (l, 50 - l)
                        (o.lane, o.track) = (l, 50 - l)
                        p.overlays.append(o)
                        t = next
                        o = x
                    }
                }
                if d.chance(0.35), !o.isAdjustment { o.blend = d.one([.screen, .multiply, .overlay, .difference]) }
                if d.chance(0.3) { o.opacity = min(o.opacity, d.within(0.4...0.9)) }
                if d.chance(0.06) { o.disabled = true }
                (o.lane, o.track) = (l, 50 - l)
                p.overlays.append(o)
                t = o.end + (d.chance(0.5) ? 0 : d.within(0...1.5))
            }
        }
        let film = try await Drawn.movie()
        for l in 1...3 {
            var t = d.within(0...3)
            while t < long - 0.5 {
                var a = AudioItem(file: film, name: "x", sourceDuration: 6, start: t, duration: min(d.within(0.5...4), long - t))
                a.inPoint = d.within(0...1.9)
                a.volume = d.within(0.1...1.5)
                a.lane = l
                a.said = d.one([.voice, .music, .sounds])
                if d.chance(0.3) { a.fadeIn = 0.3 }
                if d.chance(0.2) { a.speed = 1.3; a.duration = min(a.duration, 2) }
                p.audio.append(a)
                t = a.end + d.within(0...2)
            }
        }
        p.holdEnd(long)
        p.normalizeOverlays()
        if d.chance(0.3), let o = p.overlays.randomElement(using: &d), !o.isAdjustment {
            // a Stack of layers, drawn at the place of its lowest one
            var s = ClipStack(clipIDs: [])
            s.layerIDs = p.overlays.filter { $0.start < o.end && $0.end > o.start && !$0.isAdjustment }.prefix(3).map(\.id)
            s.opacity = 0.7
            s.transform.rotation = 0.2
            p.stacks = [s]
        }
        for _ in 0..<3 where d.chance(0.4) { p.flip(d.one([.hidden, .silent, .alone, .locked]), d.one(["V1", "V2", "V3", "V4", "A1", "A2", "A3"])) }
        try p.edit(settled: true) { _ in }
        return p
    }

    private func difference(_ a: [[UInt8]], _ b: [[UInt8]]) -> Int {
        zip(a, b).map { x, y in zip(x, y).reduce(0) { max($0, abs(Int($1.0) - Int($1.1))) } }.max() ?? 0
    }

    /// What plays at every twentieth of a second: which second of which file, how fast and how loud. The same lists are
    /// the same sound. (The samples themselves differ a little every time, also when the same project is rendered twice.)
    private func playing(_ p: Project) async throws -> [[String]] {
        show(p)
        let b = try await CompositionBuilder.build(project: p, renderSize: CGSize(width: 90, height: 160), fps: 25)
        var out = Array(repeating: [String](), count: Int(p.duration * 20))
        for t in b.composition.tracks(withMediaType: .audio) {
            let mix = b.audioMix.inputParameters.first { $0.trackID == t.trackID }
            for s in t.segments ?? [] where !s.isEmpty {
                let m = s.timeMapping, from = m.target.start.seconds, long = m.target.duration.seconds, rate = m.source.duration.seconds / max(long, 1e-9)
                for k in out.indices {
                    let at = (Double(k) + 0.37) / 20
                    guard at >= from, at < from + long else { continue }
                    var (a, z, r) = (Float(1), Float(1), CMTimeRange.invalid)
                    var loud: Float = 1
                    if let mix, mix.getVolumeRamp(for: CMTime(seconds: at, preferredTimescale: 60000), startVolume: &a, endVolume: &z, timeRange: &r) {
                        let x = r.isValid && r.duration.isNumeric && r.duration.seconds > 0 ? Float((at - r.start.seconds) / r.duration.seconds) : 0
                        loud = a + (z - a) * min(1, max(0, x))
                    }
                    let file = s.sourceURL?.lastPathComponent ?? "?"
                    out[k].append(String(format: "%@ %.3f x%.3f %.3f %@ %@", file, m.source.start.seconds + (at - from) * rate, rate, loud, mix?.audioTapProcessor == nil ? "-" : "louder", mix?.audioTimePitchAlgorithm?.rawValue ?? "-"))
                }
            }
        }
        return out.map { $0.sorted() }
    }

    /// How loud every tenth of a second is.
    private func loudness(_ x: [Float]) -> [Float] {
        stride(from: 0, to: x.count - 4800, by: 4800).map { i in (x[i..<i + 4800].reduce(0) { $0 + $1 * $1 } / 4800).squareRoot() }
    }

    func testTheSamePictureAndSound() async throws {
        let picture = try Self.drawnPicture()
        var tidied = 0, looked = 0, worst = 0, loudest: Float = 0, wrong = 0, seen = 0, layers = 0, sounds = 0, rounded = 0, n = 0
        while tidied < 40, n < 80 {
            n += 1
            var d = Dice(n)
            let p = try await thrown(&d, picture)
            var doc = ProjectDoc(p)
            let was = doc.project, r = was.tidied(mostNew: 99)
            guard !r.did.isNothing else { continue }
            tidied += 1
            layers += p.overlays.count
            TidyTests.check(was, r.project, "project \(n)")
            try doc.change("Tidy", settled: true) { $0 = $0.tidied(mostNew: 99).project }
            var now = doc.project
            now.modified = r.project.modified
            XCTAssertEqual(now, r.project, "project \(n): the edit does nothing else")

            // ten moments, and the frames next to where something begins
            var times = (0..<8).map { _ in d.within(0.02...7.9) }
            times += p.overlays.shuffled(using: &d).prefix(4).flatMap { [$0.start + 0.01, max(0, $0.start - 0.03)] }.filter { $0 < 7.95 }
            let a = try await frames(was, at: times), b = try await frames(now, at: times), diff = difference(a, b)
            looked += times.count
            worst = max(worst, diff)
            XCTAssertLessThanOrEqual(diff, 1, "project \(n) looks different")
            if diff > 0 { rounded += 1; print("TIDY project \(n) differs by \(diff), the same one twice by \(difference(a, try await frames(was, at: times)))") }
            seen += a.count { Set($0).count > 12 }

            let x = try await playing(was), y = try await playing(now)
            XCTAssertEqual(x, y, "project \(n) sounds different")
            sounds += x.map(\.count).max() ?? 0
            if tidied <= 10 {
                // and listened to: what differs more than two takes of the same project do
                let one = loudness(try await sound(was)), again = loudness(try await sound(was)), after = loudness(try await sound(now))
                for k in 0..<min(one.count, again.count, after.count) where abs(one[k] - again[k]) < 0.005 { loudest = max(loudest, abs(one[k] - after[k])) }
            }

            // one step back is exactly what was
            try doc.undo()
            var back = doc.project
            back.modified = was.modified
            XCTAssertEqual(back, was, "project \(n): Undo")
            func file(_ p: Project) throws -> NSObject? { try JSONSerialization.jsonObject(with: ProjectCoder.encode(p)) as? NSObject }
            XCTAssertEqual(try file(back), try file(was), "project \(n): Undo, the file")
            // and the file with the tidied tracks reads as the same project
            XCTAssertEqual(try ProjectCoder.decode(Project.self, from: ProjectCoder.encode(now)), now, "project \(n): through a file")

            // the other way round it would be seen: the eye of this test works
            var other = was
            for k in other.overlays.indices { other.overlays[k].track = 100 - (other.overlays[k].track ?? 0) }
            other.normalizeOverlays()
            if n % 4 == 0, difference(a, try await frames(other, at: times)) > 4 { wrong += 1 }
        }
        print("TIDY PICTURES \(tidied) projects of \(n), \(layers) layers, \(looked) frames (\(seen) with a picture), biggest difference \(worst) of 255 (in \(rounded) projects), \(sounds) sounds, loudness off by \(loudest), wrong order seen in \(wrong)")
        XCTAssertGreaterThanOrEqual(tidied, 30)
        XCTAssertGreaterThan(wrong, 3)
    }
}
