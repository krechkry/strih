import AVFoundation
import CryptoKit
import Foundation

// Audio FX in the app: what sound a clip, a layer or a sound plays with its effects, made once into a file in Caches
// (`SpeechCleanup` does the work, one sound at a time) that the preview and the export play instead of its own sound.
// The effects themselves are plain math in Engine/AudioFX.

/// The effects of one clip, layer or sound and the stretch of its file they are for.
struct SoundEffects: Hashable, Sendable {
    /// Only the effects that do something, in their order.
    var chain: [AudioFXItem]
    /// The stretch that plays, in samples of the file (48 kHz).
    var from: Int
    var to: Int
    /// How long the file is.
    var count: Int

    /// It rings on or stops at the end: made for exactly this stretch. Everything else is made for more than what
    /// plays, so trimming and splitting need no new sound.
    var placed: Bool { chain.contains(where: \.placed) }

    /// What is read of the file: all of it, or out of a long one the minutes around the clip.
    var window: Range<Int> {
        let rate = Int(SpeechCleanup.sampleRate)
        guard count > 90 * rate else { return 0..<count }
        let minute = 60 * rate, around = 5 * rate
        let a = max(0, from - around) / minute * minute
        let b = (to + around + minute - 1) / minute * minute
        return a..<min(max(b, to), count)
    }

    /// The samples of the file the made sound stands for (what rings on comes after them).
    var covers: Range<Int> { placed ? from..<to : window }

    /// The same effects on the same file, whatever the stretch.
    func family(base: String) -> String {
        var s = "\(base)|\(AudioFX.version)"
        for f in chain { s += String(format: "|%@|%.4f|%.4f", f.name, f.a, f.b) }
        let h = SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
        return "fx-" + h.prefix(24)
    }
}

extension SpeechSource {
    /// The sound of `file` between two of its seconds with effects on it (`cleaned`: its cleaned-up voice, if it has
    /// one, which the effects then go on). Nil: it plays as it is.
    static func with(_ cleaned: SpeechSource?, file: String, chain: [AudioFXItem]?, from: Double, to: Double, length: Double) -> SpeechSource? {
        let on = (chain ?? []).filter { !$0.idle }
        let rate = SpeechCleanup.sampleRate
        guard !on.isEmpty, length.isFinite, from.isFinite, to.isFinite, length < 1e6 else { return cleaned }
        let n = Int((length * rate).rounded())
        let a = min(max(0, Int((from * rate).rounded())), n), b = min(Int((to * rate).rounded()), n)
        guard b > a else { return cleaned }
        var s = cleaned ?? SpeechSource(file: file, fx: SpeechFX())
        s.effects = SoundEffects(chain: on, from: a, to: b, count: n)
        return s
    }

    /// The cleaned-up voice under the effects.
    var cleaned: SpeechSource? {
        guard fx.renders else { return nil }
        var s = self
        s.effects = nil
        return s
    }

    /// What has to be made, one after the other: the cleaned voice, then the effects on it.
    var steps: [SpeechSource] { [cleaned, effects == nil ? nil : self].compactMap { $0 } }

    /// The effects without the stretch (part of the file's name).
    var family: String? { effects?.family(base: cleaned.flatMap { SpeechCleanup.key($0) } ?? file) }
}

extension Clip {
    /// What plays as its sound between its in and out point (nil: the video's own sound). A clip that isn't heard
    /// needs no effects made.
    var soundSource: SpeechSource? {
        let heard = volume > 0.001 && !isOff && !still
        return .with(speechSource, file: mediaFile, chain: heard ? audioFX : nil, from: inPoint, to: outPoint, length: sourceDuration)
    }
}

extension Overlay {
    /// The voice settings of a video layer (Autotune).
    var speechSource: SpeechSource? {
        guard let fx = speech, fx.renders, case .video(let file, _, _) = kind else { return nil }
        return SpeechSource(file: file, fx: fx)
    }
}

extension Project {
    /// What clip `i` plays, with the seconds its transitions borrow on both sides.
    func soundSource(clip i: Int) -> SpeechSource? {
        clips[i].withHandles(head: cutShape(i).head, tail: cutShape(i + 1).tail).soundSource
    }

    /// What a sound plays; one that is longer than the video ends with it (`end`: where the video ends).
    func soundSource(_ a: AudioItem, end: Double) -> SpeechSource? {
        let heard = a.volume > 0.001 && !a.isOff
        let len = min(a.duration, max(0, end - a.start))
        return .with(a.speechSource, file: a.file, chain: heard ? a.audioFX : nil, from: a.inPoint, to: a.inPoint + len * a.speed, length: a.sourceDuration)
    }

    /// What a video layer plays (nil: its own sound, or it has none).
    /// (one that is a whole clip plays what `upperSounds` says)
    func soundSource(_ o: Overlay, end: Double) -> SpeechSource? {
        guard o.clip == nil else { return nil }
        guard case .video(let file, let length, let inPoint) = o.kind, o.volume > 0.001, !o.isOff else { return nil }
        let len = min(o.duration, max(0, end - o.start))
        var to = inPoint + len * min(max(o.speed, 0.05), 100)
        if let rt = o.curveRetime { to = rt.source(atLocal: min(rt.local(atSource: inPoint) + len, rt.outDuration)) }
        return .with(o.speechSource, file: file, chain: o.audioFX, from: inPoint, to: to, length: length)
    }

    /// Everything that plays another sound than its own file's: clips, sounds, layers.
    var soundSources: [SpeechSource?] {
        let end = duration
        let up = upperSounds(end: end)
        return clips.indices.map { soundSource(clip: $0) } + audio.map { soundSource($0, end: end) } + overlays.map { up[$0.id] ?? soundSource($0, end: end) }
    }

    /// What the clips on higher tracks (LayerClip) play when it isn't just their file's sound, with the seconds their
    /// transitions borrow, like the ones on the first track.
    func upperSounds(end: Double) -> [UUID: SpeechSource] {
        func changed(_ o: Overlay) -> Bool {
            guard let c = o.clip?.clip else { return false }
            return c.speech != nil || o.speech != nil || c.audioFX != nil || o.audioFX != nil
        }
        guard overlays.contains(where: changed) else { return [:] }
        var out: [UUID: SpeechSource] = [:]
        let there = overlays.filter { $0.clip != nil && $0.kind.isVideo && !$0.isOff && $0.start < end - 0.02 }
        for (_, row) in Dictionary(grouping: there, by: { $0.track ?? 0 }) {
            let row = row.sorted { $0.start < $1.start }.compactMap { o in o.asClip(canvas: canvas.aspect).map { (o: o, clip: $0) } }
            func ending(_ k: Int) -> Clip {
                let room = end - row[k].o.start
                return row[k].clip.duration > room + 0.0005 ? row[k].clip.trimmed(toLength: room, leading: false) : row[k].clip
            }
            func shape(_ k: Int) -> (tail: Double, head: Double) {
                guard row.indices.contains(k), k > 0 else { return (0, 0) }
                let a = ending(k - 1)
                return UpperCut.shape(row[k].clip, after: a, gap: row[k].o.start - (row[k - 1].o.start + a.duration))
            }
            for k in row.indices where changed(row[k].o) {
                out[row[k].o.id] = ending(k).withHandles(head: shape(k).head, tail: shape(k + 1).tail).soundSource
            }
        }
        return out
    }
}

/// A made sound: where it is and which part of the clip's file it stands for.
struct SoundFile: Equatable, Sendable {
    let url: URL
    /// The sample of the clip's file its first one is.
    var from = 0
    /// How many samples stand for the file; after them comes what rings on (nil: all of it, nothing rings on).
    var body: Int?
    /// Made for this very stretch, so what rings on after it fits.
    var exact = true

    private static let rate = CMTimeScale(SpeechCleanup.sampleRate)
    /// Seconds of the clip's file before its first sample.
    var offset: CMTime { CMTime(value: CMTimeValue(from), timescale: Self.rate) }

    /// Of a track `range` long, the part that stands for the clip's file (in the clip's file's own seconds).
    func stands(_ range: CMTimeRange) -> CMTimeRange {
        guard let body else { return range }
        return CMTimeRange(start: offset, duration: min(range.end, CMTime(value: CMTimeValue(body), timescale: Self.rate)))
    }

    /// What rings on after the end (nil: nothing does, or it isn't this stretch's).
    func tail(_ range: CMTimeRange) -> CMTimeRange? {
        guard let body, exact else { return nil }
        let from = CMTime(value: CMTimeValue(body), timescale: Self.rate)
        return range.end - from > CMTime(value: 1, timescale: 1000) ? CMTimeRange(start: from, end: range.end) : nil
    }
}

/// The sounds with effects that are in Caches (their names say which effects and which stretch).
enum SoundShelf {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var stretches: [String: Set<Range<Int>>]?
    /// Bytes they may take up together before the oldest go.
    static let room = 1_000_000_000

    nonisolated static func name(_ family: String, _ r: Range<Int>) -> String { "\(family)_\(r.lowerBound)_\(r.upperBound)" }

    nonisolated private static func parse(_ file: String) -> (family: String, stretch: Range<Int>)? {
        guard file.hasPrefix("fx-"), file.hasSuffix(".wav") else { return nil }
        let p = file.dropLast(4).split(separator: "_")
        guard p.count == 3, let a = Int(p[1]), let b = Int(p[2]), a < b else { return nil }
        return (String(p[0]), a..<b)
    }

    /// A made sound with these effects that has the whole stretch in it: `want` itself if it's there, else the
    /// shortest one around `r`.
    nonisolated static func find(_ family: String, _ r: Range<Int>, want: Range<Int>) -> Range<Int>? {
        lock.lock()
        defer { lock.unlock() }
        if stretches == nil {
            var all: [String: Set<Range<Int>>] = [:]
            for f in (try? FileManager.default.contentsOfDirectory(atPath: SpeechCleanup.folder.path)) ?? [] {
                if let p = parse(f) { all[p.family, default: []].insert(p.stretch) }
            }
            stretches = all
        }
        let have = (stretches?[family] ?? []).filter { $0.lowerBound <= r.lowerBound && $0.upperBound >= r.upperBound }
        for s in have.sorted(by: { a, b in a == want || (b != want && a.count < b.count) }) {
            if FileManager.default.fileExists(atPath: SpeechCleanup.url(forKey: name(family, s)).path) { return s }
            stretches?[family]?.remove(s)   // iOS (or Storage) emptied the folder
        }
        return nil
    }

    nonisolated static func add(_ family: String, _ r: Range<Int>) {
        lock.lock()
        defer { lock.unlock() }
        stretches?[family, default: []].insert(r)
    }

    /// Too many of them: the oldest go, never one from the last hour or one in `keep`.
    nonisolated static func tidy(keep: Set<String>) {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: SpeechCleanup.folder, includingPropertiesForKeys: Array(keys)) else { return }
        var made: [(url: URL, date: Date, size: Int)] = []
        for f in files where parse(f.lastPathComponent) != nil {
            let v = try? f.resourceValues(forKeys: keys)
            made.append((f, v?.contentModificationDate ?? .now, v?.fileSize ?? 0))
        }
        var total = made.reduce(0) { $0 + $1.size }
        for f in made.sorted(by: { $0.date < $1.date }) {
            guard total > room, f.date < Date.now.addingTimeInterval(-3600) else { return }
            guard !keep.contains(f.url.deletingPathExtension().lastPathComponent) else { continue }
            if (try? FileManager.default.removeItem(at: f.url)) != nil { total -= f.size }
        }
    }
}

extension SpeechCleanup {
    /// What to play for this source: with its effects when they are made, else its cleaned voice when that is made
    /// (nil: its own sound).
    nonisolated static func sound(_ src: SpeechSource?) -> SoundFile? {
        guard let src else { return nil }
        if let e = src.effects, let family = src.family, let r = SoundShelf.find(family, e.from..<e.to, want: e.covers) {
            return SoundFile(url: url(forKey: SoundShelf.name(family, r)), from: r.lowerBound, body: r.count, exact: !e.placed || r == e.covers)
        }
        return src.cleaned.flatMap { readyURL($0) }.map { SoundFile(url: $0) }
    }

    /// Reads the stretch, puts the effects on it and writes it (piece by piece: a long sound never is in memory whole).
    nonisolated static func renderEffects(_ src: SpeechSource, to out: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard let e = src.effects, let family = src.family else { return }
        var file = Paths.mediaURL(src.file)
        if let c = src.cleaned {
            guard let u = readyURL(c) else { throw AudioExtract.err("Could not read the audio.") }
            file = u
        }
        let asset = AVURLAsset(url: file)
        guard let track = await AudioPick.track(asset) else { throw AudioExtract.err("This video has no sound.") }
        let window = e.window
        let source = try read(asset, track, window) { progress(0.15 * $0) }
        let part = e.placed ? (e.from - window.lowerBound)..<(e.to - window.lowerBound) : nil
        let made = try AudioFX.run(source, chain: e.chain, range: part) { p in
            try Task.checkCancellation()
            progress(0.15 + 0.75 * p)
        }
        try write(count: made.count, to: out) { r in
            try Task.checkCancellation()
            let s = try made.sound(r)
            return (s.l, s.r)
        }
        SoundShelf.add(family, e.covers)
        progress(1)
    }

    /// The samples `window` of a sound track (48 kHz stereo), silence where it has none.
    nonisolated private static func read(_ asset: AVURLAsset, _ track: AVAssetTrack, _ window: Range<Int>, progress: (Double) -> Void) throws -> FXTape {
        let tape = try FXTape(rate: sampleRate, room: window.count, body: window.count, start: window.lowerBound)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderAudioMixOutput(audioTracks: [track], audioSettings: pcm)
        output.alwaysCopiesSampleData = false
        reader.add(output)
        let scale = CMTimeScale(sampleRate)
        reader.timeRange = CMTimeRange(start: CMTime(value: CMTimeValue(window.lowerBound), timescale: scale),
                                       duration: CMTime(value: CMTimeValue(window.count), timescale: scale))
        guard reader.startReading() else { throw reader.error ?? AudioExtract.err("Could not read the audio.") }
        func silence(to n: Int) throws {
            while tape.count < n {
                let some = [Float](repeating: 0, count: min(n - tape.count, 48_000))
                try tape.append(some[...], some[...])
            }
        }
        var first = true
        while tape.count < window.count, let sb = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            try autoreleasepool {
                guard let block = sb.dataBuffer else { return }
                let bytes = CMBlockBufferGetDataLength(block)
                var data = [Float](repeating: 0, count: bytes / 4)
                data.withUnsafeMutableBytes { raw in
                    _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes, destination: raw.baseAddress!)
                }
                let frames = data.count / 2
                var skip = 0
                if first {
                    first = false
                    let at = sb.presentationTimeStamp.seconds
                    if at.isFinite {
                        let d = Int((at * sampleRate).rounded()) - window.lowerBound
                        if d > 0 { try silence(to: min(d, window.count)) } else { skip = min(-d, frames) }
                    }
                }
                let n = min(frames - skip, window.count - tape.count)
                guard n > 0 else { return }
                var l = [Float](repeating: 0, count: n), r = l
                for i in 0..<n {
                    l[i] = data[2 * (skip + i)]
                    r[i] = data[2 * (skip + i) + 1]
                }
                try tape.append(l[...], r[...])
            }
            progress(Double(tape.count) / Double(max(window.count, 1)))
        }
        if reader.status == .failed { throw reader.error ?? AudioExtract.err("Could not read the audio.") }
        reader.cancelReading()
        try silence(to: window.count)
        return tape
    }
}
