import AVFoundation
import ImageIO

/// Files that open but can't be played through, because their data is broken somewhere (a copy cut off by a full
/// disk, a damaged download). One of them in the project stopped the whole preview, every time, also after the app was
/// started again (1.5.1). Now the file is found when that happens: the app's own copies (light copies of heavy clips,
/// cleaned-up speech) are thrown away and made again, the user's sounds and layers are left out, and the editor says
/// which one it was. Remembered until the app quits; nothing of it is saved in the project.
enum DamagedMedia {
    /// `file`: all of it (it can't even be opened).
    enum Part: String { case sound, picture, file }

    // MARK: What is left out

    private struct Mark: Hashable {
        let path: String
        let part: Part
    }
    private static let lock = NSLock()
    /// The file's size and date with it: the same name with other contents (sent again from another device) plays.
    private nonisolated(unsafe) static var marks: [Mark: String] = [:]
    /// Own copies thrown away once already (a second bad one isn't made a third time, the original plays).
    private nonisolated(unsafe) static var thrown: Set<String> = []

    private static func version(_ url: URL) -> String {
        let a = try? FileManager.default.attributesOfItem(atPath: url.path)
        return "\(a?[.size] as? Int ?? -1) \((a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)"
    }

    static func leaveOut(_ url: URL, _ part: Part) {
        let v = version(url)
        lock.lock(); marks[Mark(path: url.path, part: part)] = v; lock.unlock()
    }

    static func isLeftOut(_ url: URL, _ part: Part) -> Bool {
        lock.lock(); let known = [marks[Mark(path: url.path, part: part)], marks[Mark(path: url.path, part: .file)]].compactMap { $0 }; lock.unlock()
        return !known.isEmpty && known.contains(version(url))
    }

    /// One of the app's own copies is bad: it goes (it is made again in the background), the second time it stays and
    /// isn't used.
    static func throwAway(_ url: URL, _ part: Part) {
        lock.lock(); let first = thrown.insert(url.path).inserted; lock.unlock()
        PlaybackLog.add("own copy damaged (\(part.rawValue)), " + (first ? "made again" : "not used"))
        if first { try? FileManager.default.removeItem(at: url) } else { leaveOut(url, part) }
    }

    static func forgetAll() {
        lock.lock(); marks = [:]; thrown = []; fine = [:]; spots = [:]; lock.unlock()
    }

    // MARK: Which errors are the file's fault

    /// The file is bad. Not: a decoder that was busy, taken away in the background or reset, no memory (the same file
    /// plays a moment later).
    static func isDamage(_ error: Error?) -> Bool {
        guard let e = error as NSError?, e.domain == AVFoundationErrorDomain else { return false }
        let under = (e.userInfo[NSUnderlyingErrorKey] as? NSError)?.code
        // the video decoder's session invalid / malfunctioning / not available now
        if let under, [-12903, -12911, -12913].contains(under) { return false }
        switch AVError.Code(rawValue: e.code) {
        case .decodeFailed, .fileFailedToParse, .fileFormatNotRecognized, .invalidSourceMedia, .undecodableMediaData, .failedToParse,
             .invalidSampleCursor, .failedToLoadSampleData, .failedToLoadMediaData:      // (a file cut off in the middle)
            return true
        default:
            return false
        }
    }

    // MARK: Finding it

    /// A file as the preview plays it, and where on the timeline.
    struct Suspect {
        enum Owner: Equatable {
            case clip(Int)              // its number on the timeline, from 1
            case layer(gif: Bool)
            case sound(String)          // its name
        }
        let url: URL
        let part: Part
        let owner: Owner
        /// Made by the app (it can be made again).
        let own: Bool
        /// Source seconds the project plays.
        var from: Double
        var to: Double
        /// Timeline seconds.
        let start: Double
        let end: Double
        /// Timeline time of a source time.
        let place: @Sendable (Double) -> Double
    }

    struct Found {
        let suspect: Suspect
        /// Source seconds where it breaks.
        let source: Double
        /// The same on the timeline.
        var at: Double { suspect.place(source) }
    }

    /// The app's own copy that plays instead of a file's sound (cleaned speech, effects), and the second of the file it
    /// starts at.
    private static func madeSound(_ src: SpeechSource?) -> (URL?, Double) {
        guard let f = SpeechCleanup.sound(src), !isLeftOut(f.url, .sound) else { return (nil, 0) }
        return (f.url, f.offset.seconds)
    }

    private static func whole(_ o: Overlay) -> Bool {
        #if BOMBO_NATIVE_MAC
        return o.clip != nil
        #else
        return false
        #endif
    }

    /// Everything the preview (or an `export`, which reads the originals) reads for this project, without what is left
    /// out already.
    static func suspects(_ p: Project, export: Bool = false) -> [Suspect] {
        var out: [Suspect] = []
        func add(_ s: Suspect) {
            guard s.to > s.from, FileManager.default.fileExists(atPath: s.url.path), !isLeftOut(s.url, s.part) else { return }
            // the same file again (a sound used ten times): read once, over all of it that plays. Clips stay apart: which
            // one has the broken spot matters.
            var isClip = false
            if case .clip = s.owner { isClip = true }
            if !isClip, let k = out.firstIndex(where: { $0.url == s.url && $0.part == s.part }) {
                out[k].from = min(out[k].from, s.from)
                out[k].to = max(out[k].to, s.to)
                return
            }
            out.append(s)
        }
        func lightCopy(_ file: String) -> URL? {
            export ? nil : Proxies.ready(file).flatMap { isLeftOut($0, .picture) ? nil : $0 }
        }
        let starts = p.clipStarts
        for (k, c) in p.clips.enumerated() where !c.isOff {
            let rt = c.retime
            guard let a = rt.segs.first, let z = rt.segs.last else { continue }
            let start = starts[k], end = start + rt.outDuration
            let place: @Sendable (Double) -> Double = { start + rt.local(atSource: $0) }
            let file = Paths.mediaURL(c.mediaFile)
            let light = lightCopy(c.mediaFile)
            add(Suspect(url: light ?? file, part: .picture, owner: .clip(k + 1), own: light != nil, from: a.src0, to: z.src0 + z.srcLen,
                        start: start, end: end, place: place))
            if c.volume > 0.001 {
                let (made, off) = madeSound(p.soundSource(clip: k))
                add(Suspect(url: made ?? file, part: .sound, owner: .clip(k + 1), own: made != nil, from: a.src0 - off, to: z.src0 + z.srcLen - off,
                            start: start, end: end, place: { place($0 + off) }))
            }
        }
        let up = p.upperSounds(end: p.duration)
        for o in p.overlays where !o.isOff {
            guard case .video(let name, _, let inPoint) = o.kind else { continue }
            let file = Paths.mediaURL(name), to = o.sourceTime(at: o.end)
            let k = max(to - inPoint, 0.001) / max(o.duration, 0.001)
            let place: @Sendable (Double) -> Double = { o.start + ($0 - inPoint) / k }
            let light = lightCopy(name)
            // (a whole clip on a higher track of the Mac is told like the clips below it, its picture stands still too)
            let owner: Suspect.Owner = whole(o) ? .clip(0) : .layer(gif: o.loop != nil)
            add(Suspect(url: light ?? file, part: .picture, owner: owner, own: light != nil, from: inPoint, to: to,
                        start: o.start, end: o.end, place: place))
            if o.volume > 0.001 {
                let (made, off) = madeSound(up[o.id] ?? p.soundSource(o, end: p.duration))
                add(Suspect(url: made ?? file, part: .sound, owner: .layer(gif: false), own: made != nil, from: inPoint - off, to: to - off,
                            start: o.start, end: o.end, place: { place($0 + off) }))
            }
        }
        for a in p.audio where !a.isOff && a.volume > 0.001 {
            let (made, off) = madeSound(p.soundSource(a, end: p.duration))
            add(Suspect(url: made ?? Paths.mediaURL(a.file), part: .sound, owner: .sound(a.name), own: made != nil,
                        from: a.inPoint - off, to: a.inPoint + a.duration * a.speed - off, start: a.start, end: a.end,
                        place: { a.start + ($0 + off - a.inPoint) / max(a.speed, 0.01) }))
        }
        return out
    }

    /// The damaged files among what plays around `t` (the player reads ahead, sound further than picture); when there
    /// is none, among all the rest, as far as it gets in `seconds` (a long 4K project takes minutes to read). Empty:
    /// nothing found. `t` nil: an export, everything it reads.
    /// `only`: just the sounds, or just the pictures.
    static func find(in p: Project, near t: Double?, seconds: Double = 12, only: Part? = nil) async -> [Found] {
        let until = Date().addingTimeInterval(seconds)
        // sound first: it reads in no time and stops the player from further away
        let read = suspects(p, export: t == nil).filter { only == nil || $0.part == only }
        let all = read.filter { $0.part == .sound } + read.filter { $0.part != .sound }
        func isNear(_ s: Suspect) -> Bool { t.map { s.start < $0 + 15 && s.end > $0 - 1 } ?? true }
        let near = all.filter(isNear), far = all.filter { !isNear($0) }
        for group in [near, far] {
            var out: [Found] = []
            for s in group {
                if Task.isCancelled { return [] }
                if Date() > until { return out }
                if let at = await breaks(s.url, s.part, from: s.from, to: s.to, until: until) { out.append(Found(suspect: s, source: at)) }
            }
            if !out.isEmpty { return out }
        }
        return []
    }

    /// Reads the file's sound or picture the way the player does. Where it breaks (source seconds), nil when it plays
    /// through. It has to break twice, a second apart: a decoder can fail for reasons of its own. Media services that
    /// restart both times count too: a file can be bad enough to bring them down, and then no preview with it ever plays.
    static func breaks(_ url: URL, _ part: Part, from: Double, to: Double, until: Date = .distantFuture) async -> Double? {
        guard let first = await read(url, part, from: from, to: to, until: until) else { return nil }
        try? await Task.sleep(for: .seconds(1))
        guard !Task.isCancelled, let second = await read(url, part, from: from, to: to, until: .distantFuture) else { return nil }
        return max(first, second)
    }

    private static func blames(_ error: Error?) -> Bool {
        #if os(iOS)
        if (error as? AVError)?.code == .mediaServicesWereReset { return true }
        #endif
        return isDamage(error)
    }

    private static func read(_ url: URL, _ part: Part, from: Double, to: Double, until: Date) async -> Double? {
        let asset = AVURLAsset(url: url)
        do {
            let track = part == .sound ? await AudioPick.track(asset) : try await asset.loadTracks(withMediaType: .video).first
            guard let track else { return nil }
            let reader = try AVAssetReader(asset: asset)
            let range = CMTimeRange(start: CMTime(seconds: max(0, from), preferredTimescale: 600),
                                    end: CMTime(seconds: max(to, from + 0.05), preferredTimescale: 600))
            reader.timeRange = range.intersection(try await track.load(.timeRange))
            guard reader.timeRange.duration > .zero else { return nil }
            let out = AVAssetReaderTrackOutput(track: track, outputSettings: part == .sound
                ? [AVFormatIDKey: kAudioFormatLinearPCM]
                : [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
            out.alwaysCopiesSampleData = false
            guard reader.canAdd(out) else { return nil }
            reader.add(out)
            return await watched(reader, out, from: from, until: until)
        } catch {
            return blames(error) ? from : nil
        }
    }

    /// Seconds without a single frame or piece of sound after which a file counts as damaged: iOS waits for the rest of
    /// some cut off files forever.
    nonisolated(unsafe) static var patience = 6.0

    /// How far a reading got, for whoever watches it.
    private final class Progress: @unchecked Sendable {
        private let lock = NSLock()
        private var last: Double
        private var moved = Date()
        private var stopped = false
        private var end: (broken: Double?, Bool)?

        init(_ from: Double) { last = from }
        func got(_ t: Double) { lock.withLock { if t.isFinite { last = max(last, t) }; moved = Date() } }
        func finish(_ reader: AVAssetReader) {
            let broken = reader.status == .failed && blames(reader.error)
            lock.withLock { end = (broken ? last : nil, true) }
        }
        func stop() { lock.withLock { stopped = true } }
        var isStopped: Bool { lock.withLock { stopped } }
        var finished: (broken: Double?, Bool)? { lock.withLock { end } }
        var reached: (at: Double, idle: Double) { lock.withLock { (last, Date().timeIntervalSince(moved)) } }
    }

    /// Reads it on a thread of its own (it can get stuck for good) and says where it broke, nil: it didn't, or there
    /// was no time to get that far.
    private static func watched(_ r: AVAssetReader, _ o: AVAssetReaderTrackOutput, from: Double, until: Date) async -> Double? {
        nonisolated(unsafe) let reader = r, out = o
        let state = Progress(from)
        Thread.detachNewThread {
            if reader.startReading() {
                var more = true
                while more, !state.isStopped {
                    autoreleasepool {
                        guard let s = out.copyNextSampleBuffer() else { more = false; return }
                        state.got(s.presentationTimeStamp.seconds)
                    }
                }
            }
            if state.isStopped { reader.cancelReading() } else { state.finish(reader) }
        }
        while true {
            if let f = state.finished { return f.broken }
            if Task.isCancelled || Date() > until { state.stop(); return nil }
            let now = state.reached
            if now.idle > patience { state.stop(); return now.at }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    // MARK: Saying it

    /// Does the project play on without it (left out or made again)? The picture of a clip isn't left out: the rest
    /// of the clip is fine and its broken spot can be cut out.
    static func playsWithout(_ f: Found) -> Bool {
        if f.suspect.own { return true }
        if case .clip = f.suspect.owner { return f.suspect.part == .sound }
        return true
    }

    /// Puts each found file out of the way.
    static func handle(_ found: [Found]) {
        for f in found {
            if !playsWithout(f) { note(f.suspect.url, from: f.source, onward: false) }
            else if f.suspect.own { throwAway(f.suspect.url, f.suspect.part) } else { leaveOut(f.suspect.url, f.suspect.part) }
        }
    }

    /// What was wrong and what to do about it (nil: only the app's own copies, nothing for the user to do).
    static func text(_ found: [Found]) -> String? {
        var lines: [String] = []
        for f in found where !f.suspect.own {
            let line: String
            switch (f.suspect.owner, f.suspect.part) {
            case (.sound(let name), _):
                line = String(format: loc("The sound “%@” is damaged, so it's left out. Add it again."), name)
            case (.layer(let gif), .picture), (.layer(let gif), .file):
                line = String(format: gif ? loc("The GIF at %@ is damaged, so it's left out. Add it again.")
                                          : loc("The video layer at %@ is damaged, so it's left out. Add it again."), clock(f.suspect.start))
            case (.layer, .sound):
                line = String(format: loc("The sound of the video layer at %@ is damaged, so it plays silent."), clock(f.suspect.start))
            case (.clip(let n), .sound):
                line = String(format: loc("The sound of clip %lld is damaged, so it plays silent."), n)
            case (.clip(let n), .picture), (.clip(let n), .file):
                line = String(format: loc("Clip %lld is damaged at %@. Cut that spot out, or add the clip again."), n, clock(f.at))
            }
            if !lines.contains(line) { lines.append(line) }
        }
        guard !lines.isEmpty else { return nil }
        return lines.prefix(3).joined(separator: "\n")
    }

    /// The same for a file that can't be opened at all, by the ID of the clip, layer or sound it belongs to.
    static func unopened(_ id: UUID, in p: Project) -> String? {
        if let k = p.clips.firstIndex(where: { $0.id == id }) { return String(format: loc("The video of clip %lld can't be opened. Add it again."), k + 1) }
        if let o = p.overlays.first(where: { $0.id == id }) {
            let line = o.loop != nil ? loc("The GIF at %@ is damaged, so it's left out. Add it again.")
                : o.kind.isVideo ? loc("The video layer at %@ is damaged, so it's left out. Add it again.")
                : loc("The picture at %@ is damaged, so it's left out. Add it again.")
            return String(format: line, clock(o.start))
        }
        return p.audio.first { $0.id == id }.map { String(format: loc("The sound “%@” is damaged, so it's left out. Add it again."), $0.name) }
    }

    // MARK: Files that won't open

    /// Files that opened, so nobody opens them twice.
    private nonisolated(unsafe) static var fine: [String: String] = [:]

    /// A video or sound that is here but can't be opened at all (empty, or only half of it). It is left out from now on.
    static func wontOpen(_ asset: AVURLAsset) async -> Bool {
        if isLeftOut(asset.url, .file) { return true }
        do {
            _ = try await asset.load(.tracks)
            opened(asset.url)
            return false
        } catch {
            guard isDamage(error) else { return false }
            leaveOut(asset.url, .file)
            return true
        }
    }

    /// The same for a picture.
    static func pictureWontOpen(_ url: URL) -> Bool {
        if isLeftOut(url, .file) { return true }
        if hasOpened(url) || !FileManager.default.fileExists(atPath: url.path) { return false }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(src) > 0 else {
            leaveOut(url, .file)
            return true
        }
        opened(url)
        return false
    }

    private static func opened(_ url: URL) {
        let v = version(url)
        lock.lock(); fine[url.path] = v; lock.unlock()
    }

    private static func hasOpened(_ url: URL) -> Bool {
        lock.lock(); let v = fine[url.path]; lock.unlock()
        return v != nil && v == version(url)
    }

    /// Before an export: opens what the project plays and says what the video will go without (nil: nothing). Files
    /// that open and break in the middle aren't found here (reading them takes as long as the export): the export
    /// stops at those and names them.
    /// Files cut off in the middle are found (they only have to be asked where their last frame is).
    /// At most `seconds`: the export doesn't wait longer, it stops at a damaged file by itself.
    static func beforeExport(_ p: Project, seconds: Double = 15) async -> String? {
        let look = Task.detached(priority: .userInitiated) { await lookThrough(p) }
        let late = Task { try? await Task.sleep(for: .seconds(seconds)); look.cancel() }
        await look.value
        late.cancel()
        return leftOut(in: p)
    }

    private static func lookThrough(_ p: Project) async {
        for c in p.clips where !c.isOff { await open(c.mediaFile) }
        for o in p.overlays where !o.isOff {
            if case .image(let f) = o.kind { _ = pictureWontOpen(Paths.mediaURL(f)) } else if case .video(let f, _, _) = o.kind { await open(f) }
        }
        for a in p.audio where !a.isOff && a.volume > 0.001 { await open(a.file) }
        var ends: [Mark: Double] = [:]          // each file once, however many pieces of it play
        for s in suspects(p, export: true) {
            if Task.isCancelled { return }
            let m = Mark(path: s.url.path, part: s.part)
            if ends[m] == nil { ends[m] = await cutOff(s.url, s.part) ?? .infinity }
            guard let end = ends[m], end < s.to - 0.05 else { continue }
            let f = Found(suspect: s, source: end)
            if playsWithout(f) { handle([f]); continue }
            #if BOMBO_NATIVE_MAC
            // (a Mac reads a little ahead and stops before the last whole picture)
            let reached = await breaks(s.url, s.part, from: 0, to: max(0.1, end - 0.25)) ?? end
            note(s.url, from: min(end, reached), onward: true)
            #else
            note(s.url, from: end, onward: true)
            #endif
        }
    }

    // MARK: Files cut off in the middle

    /// Where the file's picture or sound ends too soon, in source seconds: its table of contents lists frames past the
    /// end of the file (a full disk, a download that stopped). nil: it is whole. Reading there has to fail too, so a
    /// file with an unusual table is never blamed.
    static func cutOff(_ url: URL, _ part: Part) async -> Double? {
        let asset = AVURLAsset(url: url)
        guard let size = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64,
              let track = part == .sound ? await AudioPick.track(asset) : try? await asset.loadTracks(withMediaType: .video).first,
              (try? await track.load(.canProvideSampleCursors)) == true,
              let last = track.makeSampleCursorAtLastSampleInDecodeOrder() else { return nil }
        func gone(_ c: AVSampleCursor) -> Bool {
            let r = c.currentSampleStorageRange
            return c.currentChunkStorageURL.map { $0.path == url.path } ?? true && r.offset >= 0 && r.length > 0 && r.offset + r.length > size
        }
        guard gone(last) else { return nil }
        var a = 0.0, b = last.presentationTimeStamp.seconds
        guard b.isFinite else { return nil }
        while b - a > 0.02 {
            let m = (a + b) / 2
            guard let c = track.makeSampleCursor(presentationTimeStamp: time(m)) else { return nil }
            if gone(c) { b = m } else { a = m }
        }
        return await breaks(url, part, from: max(0, a - 0.5), to: b + 0.5) == nil ? nil : a
    }

    private static func time(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 60_000) }

    /// Clips whose picture breaks somewhere (they play, the picture stands still there): from which source second, and
    /// whether to the end of the file.
    private nonisolated(unsafe) static var spots: [String: (version: String, from: Double, onward: Bool)] = [:]

    private static func note(_ url: URL, from: Double, onward: Bool) {
        let v = version(url)
        lock.lock(); spots[url.path] = (v, from, onward); lock.unlock()
    }

    /// Source second from which this clip's picture breaks (nil: nothing known, or not in the part that plays).
    private static func brokenSpot(_ s: Suspect) -> Double? {
        lock.lock(); let k = spots[s.url.path]; lock.unlock()
        guard let k, k.version == version(s.url), k.from < s.to - 0.05, k.onward || k.from >= s.from else { return nil }
        return max(k.from, s.from)
    }

    private static func open(_ file: String) async {
        let url = Paths.mediaURL(file)
        guard !hasOpened(url), FileManager.default.fileExists(atPath: url.path) else { return }
        _ = await wontOpen(AVURLAsset(url: url))
    }

    /// What an export of the project goes without (nil: nothing): files found damaged while editing or building it.
    static func leftOut(in p: Project) -> String? {
        var names: [String] = []
        for (k, c) in p.clips.enumerated() where !c.isOff && isLeftOut(Paths.mediaURL(c.mediaFile), .file) {
            names.append(String(format: loc("the video of clip %lld"), k + 1))
        }
        for (k, c) in p.clips.enumerated() where !c.isOff && c.volume > 0.001 && SpeechCleanup.readyURL(c) == nil
            && isLeftOut(Paths.mediaURL(c.mediaFile), .sound) && !isLeftOut(Paths.mediaURL(c.mediaFile), .file) { names.append(String(format: loc("the sound of clip %lld"), k + 1)) }
        for s in suspects(p, export: true) {
            guard case .clip(let n) = s.owner, s.part == .picture, let from = brokenSpot(s) else { continue }
            names.append(String(format: loc("the picture of clip %lld from %@"), n, clock(s.place(from))))
        }
        for o in p.overlays where !o.isOff {
            guard let f = o.kind.mediaFile else { continue }
            guard isLeftOut(Paths.mediaURL(f), .picture) else {
                if o.kind.isVideo, o.volume > 0.001, isLeftOut(Paths.mediaURL(f), .sound) {
                    names.append(String(format: loc("the sound of the video layer at %@"), clock(o.start)))
                }
                continue
            }
            let name = o.loop != nil ? loc("the GIF at %@") : o.kind.isVideo ? loc("the video layer at %@") : loc("the picture at %@")
            names.append(String(format: name, clock(o.start)))
        }
        for a in p.audio where !a.isOff && SpeechCleanup.readyURL(a) == nil && isLeftOut(Paths.mediaURL(a.file), .sound) { names.append("“\(a.name)”") }
        guard !names.isEmpty else { return nil }
        var seen = Set<String>()
        return String(format: loc("Left out because the file is damaged: %@"), names.filter { seen.insert($0).inserted }.prefix(5).joined(separator: ", "))
    }

    #if BOMBO_NATIVE_MAC
    /// The same for the Mac, where clips have names and lie on every track: a line for each file, once (`Reading.name`).
    /// `opened`: without the files that can't be opened at all.
    static func missing(in p: Project, opened: Bool = false) -> [String] {
        var lines: [String] = []
        func say(_ s: String) { if !lines.contains(s) { lines.append(s) } }
        func name(_ f: String) -> String { L("“\(Reading.name(f))”", "„\(Reading.name(f))“") }
        func left(_ f: String, _ part: Part) -> Bool { isLeftOut(Paths.mediaURL(f), part) }
        let starts = p.clipStarts, A = p.canvas.aspect
        let up = p.overlays.compactMap { o in o.clip == nil ? nil : o.asClip(canvas: A).map { ($0, o.start) } }
        for (c, start) in p.clips.indices.map({ (p.clips[$0], starts[$0]) }) + up where !c.isOff && !c.isGap {
            let n = name(c.mediaFile), at = clock(start)
            if left(c.mediaFile, .file) { if !opened { say(L("the shot \(n) at \(at) can't be opened", "záběr \(n) v čase \(at) nejde otevřít")) }; continue }
            if c.volume > 0.001, SpeechCleanup.sound(c.soundSource) == nil, left(c.mediaFile, .sound) { say(L("the sound of \(n) at \(at)", "zvuk záběru \(n) v čase \(at)")) }
            if left(c.mediaFile, .picture) { say(L("the picture of \(n) at \(at)", "obraz záběru \(n) v čase \(at)")); continue }
            let rt = c.retime
            guard let a = rt.segs.first, let z = rt.segs.last else { continue }
            let own = Suspect(url: Paths.mediaURL(c.mediaFile), part: .picture, owner: .clip(0), own: false, from: a.src0, to: z.src0 + z.srcLen,
                              start: start, end: start + rt.outDuration, place: { start + rt.local(atSource: $0) })
            if let from = brokenSpot(own) { say(L("the picture of \(n) from \(clock(own.place(from)))", "obraz záběru \(n) od \(clock(own.place(from)))")) }
        }
        for o in p.overlays where !o.isOff && o.clip == nil {
            guard let f = o.kind.mediaFile else { continue }
            let n = name(f), at = clock(o.start)
            if left(f, .picture) { say(L("\(n) at \(at)", "\(n) v čase \(at)")) }
            else if o.kind.isVideo, o.volume > 0.001, left(f, .sound) { say(L("the sound of \(n) at \(at)", "zvuk záběru \(n) v čase \(at)")) }
        }
        for a in p.audio where !a.isOff && a.volume > 0.001 && SpeechCleanup.sound(p.soundSource(a, end: p.duration)) == nil && left(a.file, .sound) {
            say(L("the sound “\(a.name)”", "zvuk „\(a.name)“"))
        }
        return lines
    }

    /// The second of the file its picture ends at too soon (a copy cut off by a full disk), once that is known.
    static func endsAt(_ url: URL) -> Double? {
        lock.lock(); let k = spots[url.path]; lock.unlock()
        guard let k, k.onward, k.version == version(url) else { return nil }
        return k.from
    }

    /// Where the export stopped and what to do about it (nil: only the app's own copies, they are made again).
    static func stopped(at found: [Found], export: Bool = true) -> String? {
        let some = found.filter { !$0.suspect.own }
        guard !some.isEmpty else { return nil }
        let names = some.prefix(3).map { f in L("“\(Reading.name(f.suspect.url.lastPathComponent))” at \(clock(f.at))", "„\(Reading.name(f.suspect.url.lastPathComponent))“ v čase \(clock(f.at))") }
        let list = names.joined(separator: ", ")
        guard some.allSatisfy(playsWithout) else {
            return L("A file is damaged: \(list). Cut that spot out or add the file again\(export ? ", then export once more" : "").",
                     "Některý soubor je poškozený: \(list). Vystřihni to místo, nebo soubor přidej znovu\(export ? ", a pak exportuj ještě jednou" : "").")
        }
        guard export else {
            return L("A file is damaged: \(list). The video goes on without it, add it again.", "Některý soubor je poškozený: \(list). Video jede bez něj, přidej ho znovu.")
        }
        return L("A file is damaged: \(list). Add it again, or export once more and the video is made without it.",
                 "Některý soubor je poškozený: \(list). Přidej ho znovu, nebo exportuj ještě jednou a video se udělá bez něj.")
    }
    #endif

    /// 1:05
    static func clock(_ t: Double) -> String {
        let s = Int(max(0, t.isFinite ? t : 0))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
