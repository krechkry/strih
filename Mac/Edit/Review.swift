import AVFoundation
import CoreImage

/// The look over one's own work before it is handed in: the timeline against what is known about the footage, then the
/// finished file as it really is. Nobody has to believe a model that says "done".
@MainActor
enum Review {
    // MARK: The timeline

    /// `length`: how long the video should be, when the brief says so.
    static func timeline(_ p: Project, _ doc: ProjectDoc, length: Double? = nil) async -> [String] {
        var out = Checks.run(p, spoken: doc.spoken, name: doc.name)
        if let l = length, abs(p.duration - l) > max(1.5, l * 0.04) { out.append("the video is \(p.duration.short) s long, it should be \(l.short) s") }
        let shown = zip(p.clips, p.clipStarts).filter { !$0.0.isOff }
        var used: [(clip: Clip, name: String)] = []
        for (c, start) in shown {
            let n = doc.name(c.id)
            if !c.still, let u = used.first(where: { $0.clip.mediaFile == c.mediaFile && min($0.clip.outPoint, c.outPoint) - max($0.clip.inPoint, c.inPoint) > 0.3 }) { out.append("\(n) shows a part of the same picture as \(u.name)") }
            used.append((c, n))
            guard let s = doc.spoken.first(where: { $0.media == c.mediaFile }), let f = s.key.flatMap(Footage.known) else { continue }
            if f.log != nil, f.filter != nil, c.filter == nil { out.append("\(n) is \(f.log!) without a filter, it looks grey") }
            guard !c.still else { continue }
            if start < 0.01, let best = f.moments.map(\.sharp).max(), let m = f.moments.min(by: { abs($0.at - c.inPoint) < abs($1.at - c.inPoint) }), m.shake > 2.5 || m.pan > 8 || m.sharp < best * 0.4 {
                out.append("the video opens on a blurred or moving picture (\(n)), and that is what people see first: start a bit later or put a calm shot in front")
            }
            func inside(_ a: Double, _ b: Double) -> Bool { a < c.outPoint - 0.05 && b > c.inPoint + 0.05 }
            let talks = f.words.contains { inside($0.from, $0.to) }, heard = f.sounds.filter { inside($0.from, $0.to) && $0.sure > 0.6 }
            if c.volume > 0.02, f.hasSound, !talks, heard.isEmpty { out.append("\(n) is only noise here and it can be heard (volume \(c.volume.short))") }
            if c.volume < 0.02, let x = heard.first { out.append("\(n) is muted and there is \(x.name) at \(x.from.short) s of \(s.name) (\(Int(x.sure * 100)) % sure), worth keeping quietly?") }
            if c.volume < 0.02, let g = f.words.first(where: { inside($0.from, $0.to) && FootageFile.greetings.contains(Checks.plain($0.text)) }) { out.append("\(n) is muted and someone calls \"\(g.text)\" at \(g.from.short) s of \(s.name), worth keeping quietly?") }
            if !talks, !f.good.isEmpty {
                let good = f.good.reduce(0.0) { $0 + max(0, min($1.to, c.outPoint) - max($1.from, c.inPoint)) }
                if good < (c.outPoint - c.inPoint) * 0.4 { out.append("\(n) (at \(start.short) s) is mostly shaky or blurred, better parts of \(s.name): \(f.good.prefix(3).map { "\($0.from.short)-\($0.to.short)" }.joined(separator: ", "))") }
            }
        }
        out += await music(p, doc)
        out += captions(p, doc)
        return out
    }

    /// Music that starts away from a cut, and picture cuts away from the beat (where nobody talks).
    private static func music(_ p: Project, _ doc: ProjectDoc) async -> [String] {
        var out: [String] = []
        let shown = zip(p.clips, p.clipStarts).filter { !$0.0.isOff }, cuts = shown.map(\.1)
        for a in p.audio where !a.isOff && a.start > 0.1 && a.duration > 6 {
            if let c = cuts.min(by: { abs($0 - a.start) < abs($1 - a.start) }), abs(c - a.start) > 0.06 { out.append("\(doc.name(a.id)) starts \(abs(c - a.start).short) s away from the nearest cut") }
        }
        if let a = p.audio.filter({ !$0.isOff && $0.duration > 6 }).min(by: { $0.start < $1.start }), a.start > p.duration * 0.6 { out.append("the first music, \(doc.name(a.id)), starts only at \(a.start.short) s of \(p.duration.short)") }
        var off: [String] = []
        for (x, y) in zip(shown, shown.dropFirst()) {
            func quiet(_ c: Clip) -> Bool { c.volume < 0.02 || !(doc.spoken.first { $0.media == c.mediaFile }?.words.contains { $0.from < c.outPoint - 0.05 && $0.to > c.inPoint + 0.05 } ?? false) }
            guard quiet(x.0), quiet(y.0), y.0.cut == nil, let g = await SongGrid.at(y.1, in: p), y.1 > g.item.start + 0.1 else { continue }
            if abs(g.nearest(y.1, step: 0.5) - y.1) > 0.05 { off.append(doc.name(y.0.id)) }
        }
        if !off.isEmpty { out.append("off the beat: the start of \(off.joined(separator: ", ")) (to_beat puts them on it)") }
        return out
    }

    /// Lines drawn outside the picture, under the buttons of a phone app, and speech without a line.
    static func captions(_ p: Project, _ doc: ProjectDoc) -> [String] {
        let tracks = p.captionTracks.filter { !$0.isOff }
        guard !tracks.isEmpty else { return [] }
        var out: [String] = [], low: [String] = [], over: [String] = [], chins: [Double] = [], tall = 0.0
        let full = p.canvas.size(shortSide: 360), ctx = CIContext(options: [.cacheIntermediates: false])
        for t in tracks {
            let r = CaptionRenderer()
            for q in t.cues where q.disabled != true && !q.text.isEmpty {
                guard let img = r.overlay(t, at: (q.start + q.end) / 2, canvas: full), let box = drawn(img, around: full, ctx) else { continue }
                let n = doc.name(q.id)
                if box.minX < -1 || box.maxX > full.width + 1 || box.minY < -1 || box.maxY > full.height + 1 { out.append("caption \(n) \"\(q.text.prefix(30))\" runs out of the picture") }
                // (Core Image counts from the bottom; the lowest sixth of a tall video is under the name and the text)
                else if full.height > full.width, box.minY < full.height * 0.15 { low.append(n) }
                let top = CGRect(x: box.minX / full.width, y: 1 - box.maxY / full.height, width: box.width / full.width, height: box.height / full.height)
                if let f = face(p, doc, at: (q.start + q.end) / 2), f.insetBy(dx: f.width * 0.12, dy: f.height * 0.12).intersects(top) {
                    over.append(n)
                    chins.append(f.maxY)
                    tall = max(tall, top.height)
                }
            }
        }
        if !low.isEmpty { out.append("under the buttons and the text of Reels: caption \(low.prefix(5).joined(separator: ", "))\(low.count > 5 ? " and \(low.count - 5) more" : "")") }
        if !over.isEmpty {
            // (under the chin of most of them, never under the buttons)
            // (a face that fills the picture leaves no better place)
            let y = min(0.78, chins.sorted()[chins.count * 3 / 4] + tall / 2 + 0.02)
            out.append("over a face: caption \(over.prefix(5).joined(separator: ", "))\(over.count > 5 ? " and \(over.count - 5) more" : "")" + (tracks[0].style.y >= y - 0.01 ? ", the face reaches down there, a smaller or moved picture (frame) would help" : ", lower is better, caption_style with \"y\" about \(y.short)"))
        }
        var silent: [String] = []
        for (c, start) in zip(p.clips, p.clipStarts) where !c.isOff && c.volume > 0.2 && !c.still && (p.autoMix?.sources.first { $0.id == c.id }?.category ?? .dialogue) == .dialogue {
            guard let s = doc.spoken.first(where: { $0.media == c.mediaFile }) else { continue }
            let lost = s.words.filter { w in
                guard w.from >= c.inPoint, w.to <= c.outPoint else { return false }
                let at = start + c.retime.local(atSource: (w.from + w.to) / 2)
                return !tracks.contains { $0.cues.contains { $0.disabled != true && $0.start - 0.3 <= at && $0.end + 0.3 >= at } }
            }
            if let w = lost.first { silent.append("\(doc.name(c.id)) from \"\(w.text)\" (\(lost.count) words)") }
        }
        if !silent.isEmpty { out.append("said without a caption: \(silent.joined(separator: ", "))") }
        return out
    }

    /// The biggest face in the picture at this moment of the video, in parts of the picture from the left top.
    private static func face(_ p: Project, _ doc: ProjectDoc, at t: Double) -> CGRect? {
        guard let l = p.locate(t), let f = doc.spoken.first(where: { $0.media == l.media })?.key.flatMap(Footage.known), f.height > 0,
              let m = f.moments.min(by: { abs($0.at - l.src) < abs($1.at - l.src) }), abs(m.at - l.src) < 0.5, let who = m.who?.max(by: { $0.size < $1.size }) else { return nil }
        let c = p.clips[l.index], ratio = Double(f.width) / Double(f.height) / p.canvas.aspect
        // the picture against the video: filling it, or whole inside it
        let (w, h) = (ratio > 1) == c.fill ? (ratio, 1.0) : (1.0, 1 / ratio), z = c.transform.scale
        let size = who.size * h * z, across = who.size * z * w / (Double(f.width) / Double(f.height)) * 0.8
        let x = 0.5 + c.transform.x + (who.x - 0.5) * w * z, y = 0.5 + c.transform.y + (who.y - 0.5) * h * z
        return CGRect(x: x - across / 2, y: y - size / 2, width: across, height: size)
    }

    /// Where anything is really drawn, in the picture's points. Looks a third of the picture around it too.
    private static func drawn(_ img: CIImage, around size: CGSize, _ ctx: CIContext) -> CGRect? {
        let m = size.width / 3, area = CGRect(x: -m, y: -m, width: size.width + 2 * m, height: size.height + 2 * m)
        let w = Int(area.width.rounded()), h = Int(area.height.rounded())
        guard !img.extent.isEmpty else { return nil }
        var px = [UInt8](repeating: 0, count: w * h * 4)
        ctx.render(img, toBitmap: &px, rowBytes: w * 4, bounds: CGRect(x: area.minX.rounded(), y: area.minY.rounded(), width: CGFloat(w), height: CGFloat(h)), format: .RGBA8, colorSpace: nil)
        var (x0, x1, y0, y1) = (w, -1, h, -1)
        for y in 0..<h { for x in 0..<w where px[(y * w + x) * 4 + 3] > 90 { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y) } }
        guard x1 >= x0 else { return nil }
        return CGRect(x: area.minX + CGFloat(x0), y: area.minY + CGFloat(h - 1 - y1), width: CGFloat(x1 - x0 + 1), height: CGFloat(y1 - y0 + 1))
    }

    // MARK: The finished file

    struct Film: Sendable {
        var length = 0.0
        var black: [ClosedRange<Double>] = [], still: [ClosedRange<Double>] = []
    }

    /// What is wrong with the file, and one line of what was measured.
    static func file(_ url: URL, _ p: Project, language: String? = nil) async -> (wrong: [String], measured: String) {
        var out: [String] = [], facts: [String] = []
        guard let film = await Task.detached(priority: .userInitiated, operation: { await watch(url) }).value else { return (["the finished file doesn't open"], "") }
        if abs(film.length - p.duration) > 0.15 { out.append("the file is \(film.length.short) s long, the timeline \(p.duration.short) s") }
        for b in film.black { out.append("black picture at \(b.lowerBound.short)-\(b.upperBound.short) s") }
        let stills = zip(p.clips, p.clipStarts).filter { $0.0.still }.map { ($0.1 - 0.05, $0.1 + $0.0.duration + 0.05) }
        for s in film.still where !stills.contains(where: { $0.0 <= s.lowerBound && $0.1 >= s.upperBound }) { out.append("the picture stands still at \(s.lowerBound.short)-\(s.upperBound.short) s") }
        if let ear = await Listening.listen(url) {
            if let l = ear.loudness {
                facts.append("\(l.short) LUFS")
                if let want = p.autoMix?.settings.target.lufs, abs(l - want) > 2.5 { out.append("loudness \(l.short) LUFS, it should be about \(Int(want))") }
            }
            var since: Int?
            let nothing = Float(min(-55, (ear.loudness ?? -15) - 40))
            for k in 0...ear.levels.count {
                if k < ear.levels.count, ear.levels[k] < nothing { since = since ?? k; continue }
                if let a = since, k - a > 100 { out.append("nothing is heard at \((Double(a) / 100).short)-\((Double(k) / 100).short) s") }
                since = nil
            }
        } else if p.clips.contains(where: { $0.volume > 0.02 && !$0.still }) { out.append("the file has no sound") }
        if let said = await understood(url, p, language: language) {
            facts.append("\(said.share) % of the captioned words are understood")
            if said.share < 80 { out.append("hard to understand in the finished sound: \(said.lost.prefix(8).joined(separator: ", "))") }
        }
        return (out, facts.joined(separator: ", "))
    }

    /// The finished sound is listened to once more: are the words of the captions still heard under the music?
    private static func understood(_ url: URL, _ p: Project, language: String?) async -> (share: Int, lost: [String])? {
        guard Footage.transcribes, let t = p.captionTracks.first(where: { !$0.isOff && $0.words.count >= 5 }), SpeechModels.complete(.parakeet),
              let heard = try? await Listening.words(url, length: p.duration, language: language ?? t.language) else { return nil }
        let there = heard.map { (Checks.plain($0.text).folding(options: .diacriticInsensitive, locale: nil), $0.from) }
        var lost: [String] = []
        for w in t.words {
            let n = Checks.plain(w.text).folding(options: .diacriticInsensitive, locale: nil)
            if n.count > 2, !there.contains(where: { abs($0.1 - w.start) < 1 && alike($0.0, n) }) { lost.append("\"\(w.text)\" at \(w.start.short)") }
        }
        let all = t.words.filter { Checks.plain($0.text).count > 2 }.count
        return all == 0 ? nil : (100 - lost.count * 100 / all, lost)
    }

    /// The same word but for a letter or its ending.
    nonisolated static func alike(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let n = min(a.count, b.count)
        return n >= 4 && a.commonPrefix(with: b).count >= max(3, n - 2)
    }

    /// Every frame, small.
    nonisolated private static func watch(_ url: URL) async -> Film? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first, let reader = try? AVAssetReader(asset: asset), let length = try? await asset.load(.duration).seconds else { return nil }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else { return nil }
        var film = Film(length: length), last: [UInt8] = [], dark: Double?, held: Double?, t = 0.0
        func close(_ s: inout Double?, _ list: inout [ClosedRange<Double>], _ least: Double) {
            if let a = s, t - a >= least { list.append(a...t) }
            s = nil
        }
        while let sb = output.copyNextSampleBuffer() {
            guard let pb = CMSampleBufferGetImageBuffer(sb) else { continue }
            t = CMSampleBufferGetPresentationTimeStamp(sb).seconds
            CVPixelBufferLockBaseAddress(pb, .readOnly)
            let w = CVPixelBufferGetWidthOfPlane(pb, 0), h = CVPixelBufferGetHeightOfPlane(pb, 0), row = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
            var px: [UInt8] = []
            px.reserveCapacity(1024)
            if let base = CVPixelBufferGetBaseAddressOfPlane(pb, 0)?.assumingMemoryBound(to: UInt8.self) {
                for y in 0..<32 { for x in 0..<32 { px.append(base[(y * 2 + 1) * h / 64 * row + (x * 2 + 1) * w / 64]) } }
            }
            CVPixelBufferUnlockBaseAddress(pb, .readOnly)
            // (16 is black)
            if px.allSatisfy({ $0 < 24 }) { dark = dark ?? t } else { close(&dark, &film.black, 0.03) }
            let same = !last.isEmpty && zip(px, last).allSatisfy { abs(Int($0) - Int($1)) <= 1 }
            if same { held = held ?? t } else { close(&held, &film.still, 0.8) }
            last = px
        }
        t = length
        close(&dark, &film.black, 0.03)
        close(&held, &film.still, 0.8)
        return film
    }
}
