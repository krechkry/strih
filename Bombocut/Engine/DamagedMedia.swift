import AVFoundation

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
        lock.lock(); marks = [:]; thrown = []; lock.unlock()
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
            case layer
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
        /// Timeline seconds where it breaks.
        let at: Double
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
                let clean = SpeechCleanup.readyURL(c).flatMap { isLeftOut($0, .sound) ? nil : $0 }
                add(Suspect(url: clean ?? file, part: .sound, owner: .clip(k + 1), own: clean != nil, from: a.src0, to: z.src0 + z.srcLen,
                            start: start, end: end, place: place))
            }
        }
        for o in p.overlays where !o.isOff {
            guard case .video(let name, _, let inPoint) = o.kind else { continue }
            let file = Paths.mediaURL(name), to = o.sourceTime(at: o.end)
            let k = max(to - inPoint, 0.001) / max(o.duration, 0.001)
            let place: @Sendable (Double) -> Double = { o.start + ($0 - inPoint) / k }
            let light = lightCopy(name)
            add(Suspect(url: light ?? file, part: .picture, owner: .layer, own: light != nil, from: inPoint, to: to,
                        start: o.start, end: o.end, place: place))
            if o.volume > 0.001 {
                add(Suspect(url: file, part: .sound, owner: .layer, own: false, from: inPoint, to: to, start: o.start, end: o.end, place: place))
            }
        }
        for a in p.audio where !a.isOff && a.volume > 0.001 {
            let clean = SpeechCleanup.readyURL(a).flatMap { isLeftOut($0, .sound) ? nil : $0 }
            add(Suspect(url: clean ?? Paths.mediaURL(a.file), part: .sound, owner: .sound(a.name), own: clean != nil,
                        from: a.inPoint, to: a.inPoint + a.duration * a.speed, start: a.start, end: a.end,
                        place: { a.start + ($0 - a.inPoint) / max(a.speed, 0.01) }))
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
                if let at = await breaks(s.url, s.part, from: s.from, to: s.to, until: until) { out.append(Found(suspect: s, at: s.place(at))) }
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
        isDamage(error) || (error as? AVError)?.code == .mediaServicesWereReset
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
            guard reader.startReading() else { return blames(reader.error) ? from : nil }
            return readOut(reader, out, from: from, until: until)
        } catch {
            return blames(error) ? from : nil
        }
    }

    private static func readOut(_ reader: AVAssetReader, _ out: AVAssetReaderTrackOutput, from: Double, until: Date) -> Double? {
        var last = from
        var more = true
        while more {
            autoreleasepool {
                if Task.isCancelled || Date() > until { reader.cancelReading(); more = false; return }
                guard let s = out.copyNextSampleBuffer() else { more = false; return }
                let t = s.presentationTimeStamp.seconds
                if t.isFinite { last = max(last, t) }
            }
        }
        return reader.status == .failed && blames(reader.error) ? last : nil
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
        for f in found where playsWithout(f) {
            if f.suspect.own { throwAway(f.suspect.url, f.suspect.part) } else { leaveOut(f.suspect.url, f.suspect.part) }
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
            case (.layer, .picture), (.layer, .file):
                line = String(format: loc("The video layer at %@ is damaged, so it's left out. Add it again."), clock(f.suspect.start))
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
            return String(format: loc("The video layer at %@ is damaged, so it's left out. Add it again."), clock(o.start))
        }
        return p.audio.first { $0.id == id }.map { String(format: loc("The sound “%@” is damaged, so it's left out. Add it again."), $0.name) }
    }

    /// What an export of the project goes without (nil: nothing): files found damaged while editing or building it.
    static func leftOut(in p: Project) -> String? {
        var names: [String] = []
        for (k, c) in p.clips.enumerated() where !c.isOff && isLeftOut(Paths.mediaURL(c.mediaFile), .file) {
            names.append(String(format: loc("the video of clip %lld"), k + 1))
        }
        for (k, c) in p.clips.enumerated() where !c.isOff && c.volume > 0.001 && SpeechCleanup.readyURL(c) == nil
            && isLeftOut(Paths.mediaURL(c.mediaFile), .sound) && !isLeftOut(Paths.mediaURL(c.mediaFile), .file) { names.append(String(format: loc("the sound of clip %lld"), k + 1)) }
        for o in p.overlays where !o.isOff {
            guard case .video(let f, _, _) = o.kind, isLeftOut(Paths.mediaURL(f), .picture) else { continue }
            names.append(String(format: loc("the video layer at %@"), clock(o.start)))
        }
        for a in p.audio where !a.isOff && SpeechCleanup.readyURL(a) == nil && isLeftOut(Paths.mediaURL(a.file), .sound) { names.append("“\(a.name)”") }
        guard !names.isEmpty else { return nil }
        var seen = Set<String>()
        return String(format: loc("Left out because the file is damaged: %@"), names.filter { seen.insert($0).inserted }.prefix(5).joined(separator: ", "))
    }

    /// 1:05
    static func clock(_ t: Double) -> String {
        let s = Int(max(0, t.isFinite ? t : 0))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
