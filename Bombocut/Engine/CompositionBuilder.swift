import AVFoundation
import CoreImage

/// Per-clip data the compositor needs to draw a frame.
struct ClipRenderInfo {
    var transform: CGAffineTransform   // source preferredTransform (rotation)
    var clipID: UUID
    var start: Double                  // where the clip starts in the composition (seconds)
    var retime: Retime                 // composition time -> source time
    var state: LookState               // fallback if the live LookStore has nothing for this clip
    var srcFps: Double = 30            // source frame rate (smooth slow motion phase)
    var smoothSlowMo = false
    var preview = false                // editor playback (lighter frame-engine work) vs export
    var duration: Double = 0           // length in the composition, handles included
    var lead: Double = 0               // handle played before the clip's own start (a transition into it)
    var trail: Double = 0              // handle played after the clip's own end (a transition out of it)
    var light = false                  // simple frame blending instead of Apple's frame engine (less memory)
    var bare = false                   // just the clips: no Stack layer, overlays or captions (analysing a Stack)
    var off = false                    // disabled: drawn as the background, no effects, no sound
    var steps: FrameSteps? = nil       // held frames (Stop Motion, Slow Shutter): the track holds them already
    var pixelAspect: CGFloat = 1       // the file's own pixel shape, upright (anamorphic footage that says so itself)
    var media = ""                     // the clip's file (what its transition's mask was found in)
    var over = false                   // on a higher track: nothing behind it, what is under it shows (LayerClip)
    var color: SourceColor? = nil      // its frames are turned into the video's colors (nil: they are in them already)
    var gone: MissingClip.Words? = nil // its file can't be read (the Mac): black with these words instead of a picture
}

/// One clip drawn in a frame: its footage track and, for motion blur / smooth slow motion, the same
/// footage one frame earlier and later.
struct ClipLayer {
    let trackID: CMPersistentTrackID
    let info: ClipRenderInfo
    let prevTrackID: CMPersistentTrackID?
    let nextTrackID: CMPersistentTrackID?
}

/// A transition in progress: the top layer comes in over the bottom one.
struct CutInfo {
    let cut: CutTransition
    let start: Double                  // composition seconds where the overlap begins
    let length: Double
    /// A track holding one frame of the clip coming in for the whole transition (looks that cut out its subject:
    /// the still mask comes from that frame wherever the playhead is), and how far into the transition it plays.
    var stillTrackID: CMPersistentTrackID? = nil
    var stillAt: Double = 0
    /// Seconds between the video's frames (a look that shows something for exactly one of them).
    var frame: Double = 1.0 / 30
}

/// A clip on a higher track (a layer that is a whole clip, see LayerClip): when it is on screen (seconds, with what its
/// transitions show of it past its own ends) and how it comes in over the one before it on its track.
struct UpperClip {
    let layer: ClipLayer
    let start: Double
    let end: Double
    var cut: CutInfo? = nil
    var from: UUID? = nil
}

/// One instruction per stretch of time: one clip, or two while a transition blends them.
/// The custom compositor reads it for every frame.
final class ClipInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    let timeRange: CMTimeRange
    let enablePostProcessing: Bool = false
    let containsTweening: Bool = true
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID: CMPersistentTrackID = kCMPersistentTrackID_Invalid

    let layers: [ClipLayer]            // bottom first
    let cut: CutInfo?
    let overlayTracks: [UUID: OverlayTrack]
    let uppers: [UpperClip]
    /// Its frames are asked for one by one, not played or read in a row (`BuiltComposition.stills`).
    let alone: Bool

    init(timeRange: CMTimeRange, layers: [ClipLayer], cut: CutInfo? = nil, overlayTracks: [UUID: OverlayTrack] = [:],
         uppers: [UpperClip] = [], alone: Bool = false) {
        self.alone = alone
        self.timeRange = timeRange
        self.layers = layers
        self.cut = cut
        // only the video layers on screen in this part: a layer's track has no frames outside its own time, and
        // asking for them anyway could leave the export waiting forever (1.3.1: stuck on a cut where a layer ended)
        // (a millisecond is never a frame: a layer ending with its clip isn't waited for in the next part)
        let a = timeRange.start.seconds + 0.001, b = timeRange.end.seconds - 0.001
        let overlayTracks = overlayTracks.filter { $0.value.end > a && $0.value.start < b }
        self.overlayTracks = overlayTracks
        let uppers = uppers.filter { $0.end > a && $0.start < b }
        self.uppers = uppers
        var ids: [NSNumber] = []
        for l in layers + uppers.map(\.layer) {
            ids.append(NSNumber(value: l.trackID))
            if let p = l.prevTrackID { ids.append(NSNumber(value: p)) }
            if let n = l.nextTrackID { ids.append(NSNumber(value: n)) }
        }
        if let f = cut?.stillTrackID { ids.append(NSNumber(value: f)) }
        ids += Set(overlayTracks.values.map(\.trackID)).sorted().map { NSNumber(value: $0) }
        self.requiredSourceTrackIDs = ids
        super.init()
    }
}

struct BuiltComposition {
    let composition: AVComposition
    let videoComposition: AVVideoComposition
    let audioMix: AVAudioMix
    let duration: Double
    /// Where the end card starts (the end of the last clip), when there is one.
    var cardStart: Double? = nil
    /// Clips, layers and sounds whose file is here but can't be opened (a stand-in plays instead of the clips).
    var unopened: [UUID] = []
    /// Video layers a lighter preview leaves out.
    var layersLeftOut = 0

    /// For an image generator: every picture it makes starts anew (see `FirstFrames`).
    var stills: AVVideoComposition {
        guard let vc = videoComposition.mutableCopy() as? AVMutableVideoComposition else { return videoComposition }
        vc.instructions = videoComposition.instructions.map { i in
            guard let c = i as? ClipInstruction else { return i }
            return ClipInstruction(timeRange: c.timeRange, layers: c.layers, cut: c.cut, overlayTracks: c.overlayTracks, uppers: c.uppers, alone: true)
        }
        return vc
    }

    var videoTracks: Int { composition.tracks(withMediaType: .video).count }
    var soundTracks: Int { composition.tracks(withMediaType: .audio).count }
}

/// Files kept open from one build to the next, so a small edit doesn't open every file again (the Mac's window
/// builds after each edit). Without it a build opens what it needs and lets go of it.
final class OpenFiles: @unchecked Sendable {
    private struct Entry { let asset: AVURLAsset; let changed: Date?; var used: Int }
    private let lock = NSLock()
    private var entries: [URL: Entry] = [:]
    private var round = 0

    /// A new build starts: what the last few builds didn't use is closed.
    func begin() {
        lock.lock()
        defer { lock.unlock() }
        round += 1
        entries = entries.filter { $0.value.used > round - 20 }
    }

    /// The file as it is now: one written again meanwhile (a new light copy, cleaned sound) is opened anew.
    func asset(_ url: URL) -> AVURLAsset {
        let changed = (try? FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path))?[.modificationDate] as? Date
        lock.lock()
        defer { lock.unlock() }
        if var e = entries[url], e.changed == changed, changed != nil {
            e.used = round
            entries[url] = e
            return e.asset
        }
        let a = AVURLAsset(url: url)
        entries[url] = Entry(asset: a, changed: changed, used: round)
        return a
    }

    /// These files are opened anew the next time (one that failed stays failed as long as it is open).
    func forget(_ urls: Set<URL>) {
        lock.lock()
        entries = entries.filter { !urls.contains($0.key) }
        lock.unlock()
    }

    func close() {
        lock.lock()
        entries = [:]
        lock.unlock()
    }
}

/// The transition between two clips that touch on a higher track. Nothing there may move, so it only plays over footage
/// the two have past the cut (on the first track what is missing overlaps them and the video gets shorter).
enum UpperCut {
    static func shape(_ b: Clip, after a: Clip?, gap: Double) -> (tail: Double, head: Double) {
        guard let a, let cut = b.cut, cut.kind != .none, abs(gap) < 0.002 else { return (0, 0) }
        var centered = cut
        centered.handles = true
        let s = Project.cutShape(centered, a, b)
        return (s.tail, s.head)
    }
}

enum CompositionBuilder {
    static let timescale: CMTimeScale = 60000

    static func frameDuration(fps: Double) -> CMTime {
        // NTSC rates get exact 1001-based durations
        for (rate, ts) in [(23.976, 24000), (29.97, 30000), (59.94, 60000)] where abs(fps - rate) < 0.01 {
            return CMTime(value: 1001, timescale: CMTimeScale(ts))
        }
        return CMTime(value: 1, timescale: CMTimeScale(max(1, fps.rounded())))
    }

    fileprivate static func time(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: timescale) }
    /// From a to b, each end rounded on its own (pieces cut from one source line up tick for tick).
    private static func span(_ a: Double, _ b: Double) -> CMTimeRange { CMTimeRange(start: time(a), end: time(b)) }

    /// Appends empty time so the next insert lands exactly at `t`.
    private static func pad(_ track: AVMutableCompositionTrack, to t: CMTime) {
        let end = track.segments.isEmpty ? CMTime.zero : track.timeRange.end
        if end < t { track.insertEmptyTimeRange(CMTimeRange(start: end, end: t)) }
    }

    /// One of the two lanes clips alternate on when they overlap (crossfades). Tracks are made on demand.
    private final class Lane {
        let comp: AVMutableComposition
        var video: AVMutableCompositionTrack?
        var prev: AVMutableCompositionTrack?
        var next: AVMutableCompositionTrack?
        /// Clip sound: two tracks per pitch mode (and per boost above 0 dB), used in turn, so the next clip's
        /// sound never goes on the track that holds this clip's (retimed) sound. Sharing one track let a slowed
        /// clip's stretch get lost, pulling every later clip's sound early as if the clip played at 1x.
        /// A clip turned up past 0 dB goes on tracks of its own loudness: the boost (GainTap) is per track.
        struct AudioKey: Hashable { let keepPitch: Bool; let boost: Int }
        var audioTracks: [AudioKey: [(AVMutableCompositionTrack, AVMutableAudioMixInputParameters)]] = [:]
        private var turn: [AudioKey: Int] = [:]
        /// Where each audio track's sound ends, kept here (not read back from the track after a retime).
        var audioEnd: [CMPersistentTrackID: CMTime] = [:]

        init(_ comp: AVMutableComposition) { self.comp = comp }

        func videoTrack() throws -> AVMutableCompositionTrack {
            if let v = video { return v }
            guard let v = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
            else { throw CompositionBuilder.err("Could not create tracks.") }
            video = v
            return v
        }

        func neighbourTracks() -> (prev: AVMutableCompositionTrack?, next: AVMutableCompositionTrack?) {
            if next == nil {
                next = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
                prev = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
            }
            return (prev, next)
        }

        /// The audio track for the next clip: keeps pitch when retimed, or shifts it like tape (varispeed), and
        /// made `boost` times louder (1: as it is). Alternates between two tracks per kind (see `audioTracks`).
        func audio(keepPitch: Bool, boost: Double = 1) -> (AVMutableCompositionTrack, AVMutableAudioMixInputParameters)? {
            let key = AudioKey(keepPitch: keepPitch, boost: Int((boost * 10_000).rounded()))
            let k = (turn[key] ?? -1) + 1
            turn[key] = k
            let slot = k % 2
            let have = audioTracks[key] ?? []
            if slot < have.count { return have[slot] }
            guard let t = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                return have.first
            }
            let p = AVMutableAudioMixInputParameters(track: t)
            p.audioTimePitchAlgorithm = keepPitch ? .spectral : .varispeed
            p.audioTapProcessor = GainTap.make(gain: boost)
            audioTracks[key, default: []].append((t, p))
            return (t, p)
        }

        /// Silence up to `t` on an audio track (from the end this lane put there, not the track's own report).
        func padAudio(_ track: AVMutableCompositionTrack, to t: CMTime) {
            let end = audioEnd[track.trackID] ?? .zero
            if end < t { track.insertEmptyTimeRange(CMTimeRange(start: end, end: t)) }
        }
    }

    /// Tracks for video layers and for sounds, shared by the ones that never meet. With a track each, the player kept
    /// decoded frames ready for every one of them, playing or not: 60 short layers one after another held 1.2 GB
    /// (45 MB without them), more than an iPhone gives, and the preview died again and again (1.5.1).
    private final class SharedTracks {
        /// Seconds of nothing between two on one track. Layers right after each other take turns on two tracks, so one
        /// never shows the other's frame at the seam, and the next one's decoder has time to get ready.
        static let rest = 0.25

        private let comp: AVMutableComposition
        private let media: AVMediaType
        private let share: Bool
        /// At most this many tracks (nil: as many as it takes).
        private let most: Int?
        private var open: [(kind: String, track: AVMutableCompositionTrack)] = []

        init(_ comp: AVMutableComposition, _ media: AVMediaType, share: Bool, most: Int? = nil) {
            self.comp = comp
            self.media = media
            self.share = share
            self.most = most
        }

        /// A track free from `start` on, and from when it is (zero: a new one). Ask in the order of the starts. Only
        /// the same `kind` of footage or sound shares, so a decoder never has to change format on the way; nil kind:
        /// always a track of its own. nil: no more tracks to give.
        func track(_ kind: String?, from start: CMTime) -> (track: AVMutableCompositionTrack, free: CMTime)? {
            let rest = CompositionBuilder.time(Self.rest)
            if share, let kind, let t = open.first(where: { $0.kind == kind && $0.track.timeRange.end + rest <= start })?.track {
                return (t, t.timeRange.end)
            }
            if let most, open.count >= most { return nil }
            guard let t = comp.addMutableTrack(withMediaType: media, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
            open.append((kind ?? "own \(t.trackID)", t))
            return (t, .zero)
        }

        /// Nothing could be put on it: a track with nothing else goes away.
        func giveBack(_ t: AVMutableCompositionTrack) {
            guard t.segments.allSatisfy(\.isEmpty) else { return }
            open.removeAll { $0.track === t }
            comp.removeTrack(t)
        }
    }

    /// Footage that can follow other footage on one track: the same codec, see-through or not, the same colors.
    private static func kind(_ formats: [CMFormatDescription]) -> String {
        guard let f = formats.first else { return "" }
        let alpha = CMFormatDescriptionGetExtension(f, extensionKey: kCMFormatDescriptionExtension_ContainsAlphaChannel) as? Bool ?? false
        let curve = CMFormatDescriptionGetExtension(f, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String ?? ""
        return "\(CMFormatDescriptionGetMediaSubType(f)) \(alpha) \(CameraVideo(f).bits) \(curve)"
    }

    /// Sound that can follow other sound on one track: the same codec, sample rate and channels, turned up the same
    /// (the boost past 0 dB is per track).
    private static func kind(_ formats: [CMFormatDescription], boost: Double) -> String {
        let d = formats.first.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee }
        return "\(d?.mFormatID ?? 0) \(d?.mSampleRate ?? 0) \(d?.mChannelsPerFrame ?? 0) \(Int((boost * 10_000).rounded()))"
    }

    /// Where a clip landed in the composition.
    private struct Placed {
        let start: CMTime
        let end: CMTime
        let layer: ClipLayer
        let cut: CutTransition?                 // how it comes in over the clip before
        let footage: (asset: AVAsset, track: AVAssetTrack, range: CMTimeRange)
        let audio: (AVMutableAudioMixInputParameters, Float)?
        /// The clip's sound fades (seconds), and where a ramp at its start ends (a later ramp starts after it).
        var fade: (in: Double, out: Double) = (0, 0)
        var rampedUntil: CMTime = .zero
        /// An echo or a reverb that rings on after the clip (under the next one).
        var tail: Tail?
    }

    /// What an effect (Audio FX) lets ring on after the end of a clip, a layer or a sound.
    private struct Tail {
        let track: AVAssetTrack
        let range: CMTimeRange
        /// Timeline seconds per second of it.
        let stretch: Double
        let keepPitch: Bool
        let boost: Double
        let volume: Float
    }

    /// The tracks the tails are on: one of its own for each that rings at the same time.
    private final class Tails {
        private struct Row { let key: Lane.AudioKey; let track: AVMutableCompositionTrack; let params: AVMutableAudioMixInputParameters; var end: CMTime }
        private let comp: AVMutableComposition
        private var rows: [Row] = []
        var params: [AVAudioMixInputParameters] { rows.map(\.params) }

        init(_ comp: AVMutableComposition) { self.comp = comp }

        /// Plays `t` from `at` on, at the latest to `end` (softly out there).
        func add(_ t: Tail, at: CMTime, until end: CMTime) {
            let full = CompositionBuilder.time(t.range.duration.seconds * t.stretch)
            let room = min(full, end - at)
            guard room.seconds > 0.01, t.volume > 0.0001 else { return }
            let key = Lane.AudioKey(keepPitch: t.keepPitch, boost: Int((t.boost * 10_000).rounded()))
            var k = rows.firstIndex { $0.key == key && $0.end <= at }
            if k == nil {
                guard let track = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { return }
                let p = AVMutableAudioMixInputParameters(track: track)
                p.audioTimePitchAlgorithm = t.keepPitch ? .spectral : .varispeed
                p.audioTapProcessor = GainTap.make(gain: t.boost)
                rows.append(Row(key: key, track: track, params: p, end: .zero))
                k = rows.count - 1
            }
            guard let k else { return }
            let row = rows[k]
            if row.end < at { row.track.insertEmptyTimeRange(CMTimeRange(start: row.end, end: at)) }
            let part = CMTimeRange(start: t.range.start, duration: min(t.range.duration, CompositionBuilder.time(room.seconds / t.stretch)))
            guard (try? row.track.insertTimeRange(part, of: t.track, at: at)) != nil else { rows[k].end = max(row.end, at); return }
            if part.duration != room { row.track.scaleTimeRange(CMTimeRange(start: at, duration: part.duration), toDuration: room) }
            rows[k].end = at + room
            row.params.setVolume(t.volume, at: at)
            if room < full {
                let out = min(room, CompositionBuilder.time(0.15))
                row.params.setVolumeRamp(fromStartVolume: t.volume, toEndVolume: 0, timeRange: CMTimeRange(start: at + room - out, duration: out))
            }
        }
    }

    /// The end of a clip's sound when the next clip doesn't come in over it: it sinks to silence (its fade out), or
    /// keeps its volume to the last moment. The volume is set at the end too: between two set volumes iOS slides from
    /// one to the other the whole way, so a clip faded towards the volume of the next one on its track.
    private static func finish(_ q: Placed) {
        guard case let (params, vol)? = q.audio else { return }
        let from = max(q.end - time(q.fade.out), q.rampedUntil, q.start)
        if q.fade.out > 0.01, q.end > from {
            params.setVolumeRamp(fromStartVolume: vol, toEndVolume: 0, timeRange: CMTimeRange(start: from, end: q.end))
        } else {
            params.setVolume(vol, at: q.end)
        }
    }

    /// How much wider than tall one pixel of the file shows (1: square). Anamorphic footage can carry it in the
    /// file (a pixel aspect ratio, e.g. 4:3 for a 1.33x lens): Photos and the player show it stretched, and the
    /// frames the compositor gets are the squeezed pixels, so the compositor has to stretch them itself.
    nonisolated static func pixelAspect(_ formats: [CMFormatDescription]) -> CGFloat {
        guard let f = formats.first,
              let d = CMFormatDescriptionGetExtension(f, extensionKey: kCMFormatDescriptionExtension_PixelAspectRatio) as? NSDictionary,
              let hs = (d[kCMFormatDescriptionKey_PixelAspectRatioHorizontalSpacing] as? NSNumber)?.doubleValue,
              let vs = (d[kCMFormatDescriptionKey_PixelAspectRatioVerticalSpacing] as? NSNumber)?.doubleValue,
              hs > 0, vs > 0 else { return 1 }
        let r = hs / vs
        return r >= 0.25 && r <= 4 ? CGFloat(r) : 1
    }

    /// The pixel shape on the upright picture: a video turned a quarter turn has its pixels' width upright.
    nonisolated static func upright(_ pixelAspect: CGFloat, _ t: CGAffineTransform) -> CGFloat {
        abs(t.b) > 0.5 ? 1 / pixelAspect : pixelAspect
    }

    /// The preview's light copy of a media file (nil: it has none, or a bad one).
    private static func lightCopy(_ file: String) -> URL? {
        Proxies.ready(file).flatMap { DamagedMedia.isLeftOut($0, .picture) ? nil : $0 }
    }

    /// The video track to read, from the preview's light copy when it opens (a bad copy is thrown away).
    private static func picture(_ asset: AVURLAsset, light: URL?, open: (URL) -> AVURLAsset) async throws -> (asset: AVURLAsset, track: AVAssetTrack)? {
        if let light {
            let copy = open(light)
            do {
                if let t = try await copy.loadTracks(withMediaType: .video).first { return (copy, t) }
                DamagedMedia.throwAway(light, .picture)
            } catch {
                if DamagedMedia.isDamage(error) { DamagedMedia.throwAway(light, .picture) }
            }
        }
        return try await asset.loadTracks(withMediaType: .video).first.map { (asset, $0) }
    }

    /// The sound to read: `made` (cleaned-up speech, the sound with its effects) when it opens, else the file's own.
    private static func sound(_ asset: AVURLAsset, made: SoundFile?, open: (URL) -> AVURLAsset) async -> (asset: AVURLAsset, track: AVAssetTrack, made: SoundFile?)? {
        if let made, !DamagedMedia.isLeftOut(made.url, .sound) {
            let file = open(made.url)
            if let t = await AudioPick.track(file) { return (file, t, made) }
        }
        guard !DamagedMedia.isLeftOut(asset.url, .sound) else { return nil }
        return await AudioPick.track(asset).map { (asset, $0, nil) }
    }

    /// The most video tracks a lighter preview (`light`, when the full one keeps dying) gives to video layers.
    static let lightLayers = 4

    static func build(project: Project, renderSize: CGSize, fps: Double, preview: Bool = false,
                      endCard: Bool = false, light: Bool = false, bare: Bool = false,
                      hdr: Bool = false, sharing: Bool = true, files: OpenFiles? = nil) async throws -> BuiltComposition {
        files?.begin()
        func opened(_ url: URL) -> AVURLAsset { files?.asset(url) ?? AVURLAsset(url: url) }
        let comp = AVMutableComposition()
        let lanes = [Lane(comp), Lane(comp)]
        var stackVolume: [UUID: Double] = [:]
        for st in project.stacks where abs(st.volume - 1) > 0.001 { for id in st.clipIDs { stackVolume[id] = st.volume } }
        // a Stack's sound fades in on its first clip and out on its last
        var stackFadeIn: [UUID: Double] = [:], stackFadeOut: [UUID: Double] = [:]
        for st in project.stacks {
            guard let r = project.stackRange(st) else { continue }
            if st.fadeIn > 0.01 { stackFadeIn[project.clips[r.lowerBound].id] = st.fadeIn }
            if st.fadeOut > 0.01 { stackFadeOut[project.clips[r.upperBound].id] = st.fadeOut }
        }
        var lane = 0
        var placed: [Placed] = []
        /// Preview: seconds of timeline per source frame rate (the preview plays at the footage's own rate).
        var rateTime: [Int: Double] = [:]
        /// 10-bit log footage is read in full precision (`DeepFrameCompositor`). Not in the lighter export (half the
        /// memory matters more there), and in the preview only from the small copy, a 4K original would stutter.
        var deep = false
        func look(at formats: [CMFormatDescription]) {
            guard !hdr, !light, !deep else { return }
            deep = formats.contains { f in
                let d = CMVideoFormatDescriptionGetDimensions(f)
                return CameraVideo(f).deep && (!preview || max(d.width, d.height) <= 2000)
            }
        }

        /// The colors of a file, when they are not the video's.
        func color(_ formats: [CMFormatDescription]) async -> SourceColor? {
            guard let c = SourceColor(formats, hdr: hdr) else { return nil }
            #if os(macOS)
            await FirstFrames.look()
            #endif
            return c
        }

        /// Puts one clip on the timeline at `at` on lane `ln`. Returns where it ended (nil: no video in the file).
        /// `source`: its sound, when that isn't just what the clip says (one on a higher track).
        func place(_ clip: Clip, asset: AVURLAsset, at start: CMTime, lane ln: Lane, cut: CutTransition?,
                   lead: Double = 0, trail: Double = 0, over: Bool = false, gone: MissingClip.Words? = nil, source: SpeechSource? = nil) async throws -> Placed? {
            // the preview plays a heavy clip's light copy (Proxies), when it's made; its sound stays the original's
            guard let (videoAsset, src) = try await Self.picture(asset, light: preview ? Self.lightCopy(clip.mediaFile) : nil, open: opened)
            else { return nil }
            let (prefTransform, wholeRange, nominalFps, formats) = try await src.load(.preferredTransform, .timeRange,
                                                                                       .nominalFrameRate, .formatDescriptions)
            var srcRange = wholeRange
            #if BOMBO_NATIVE_MAC
            // a file cut off in the middle: a Mac's reader stops when it comes near the hole, so the last whole picture stands from there on
            var stands: Double?
            if let end = DamagedMedia.endsAt(videoAsset.url), end - 0.4 > wholeRange.start.seconds, end < wholeRange.end.seconds {
                stands = end - 0.35
                srcRange = CMTimeRange(start: wholeRange.start, end: time(end - 0.25))
            }
            #endif
            // anamorphic footage whose file says its pixels are wider than tall: the preview's light copy has square
            // pixels already, the original doesn't, so this goes by the file that is actually read
            let pixelAspect = Self.upright(Self.pixelAspect(formats), prefTransform)
            look(at: formats)
            let fps = nominalFps > 1 ? Double(nominalFps) : 30
            // (an empty place or a photo that is switched off says nothing about the footage)
            if !(clip.isOff && clip.still) { rateTime[Int((fps * 100).rounded()), default: 0] += clip.duration }
            let vTrack = try ln.videoTrack()
            let aux = clip.needsNeighbours && !(preview && light)
            let neighbours: (prev: AVMutableCompositionTrack?, next: AVMutableCompositionTrack?) =
                aux ? ln.neighbourTracks() : (nil, nil)
            // cleaned-up speech or the sound with its effects, once made, plays instead of the video's own sound
            // a muted clip (or one in a muted Stack) puts no sound in at all, like muted layers and sounds: a volume
            // of 0 in the mix alone sometimes still let it play (retimed tracks, live edits)
            let heard = !clip.isOff && clip.volume * (stackVolume[clip.id] ?? 1) > 0.001
            let sound = heard ? await Self.sound(asset, made: SpeechCleanup.sound(source ?? clip.soundSource), open: opened) : nil
            let srcAudio = sound?.track, made = sound?.made
            let audioTime = try await srcAudio?.load(.timeRange)
            let audioRange = audioTime.map { made?.stands($0) ?? $0 }, audioOffset = made?.offset ?? .zero
            // a clip in a Stack: the Stack's volume on top of its own; past 0 dB the track's tap does the rest
            let gain = GainTap.split(clip.volume * (stackVolume[clip.id] ?? 1))
            let audioOut = srcAudio != nil ? ln.audio(keepPitch: clip.pitchCorrect, boost: gain.boost) : nil
            var cursor = start
            var hadAudio = false
            pad(vTrack, to: start)
            // Stop Motion / Slow Shutter: the picture is put in as held frames below (the sound plays on as usual)
            let steps = clip.isOff ? nil : clip.fxs.steps

            for seg in clip.retime.segs {
                // start and end rounded on their own, so one piece ends on the very tick the next starts
                // (a tick of overlap or gap sent the decoder back to a keyframe at every piece)
                let r = span(seg.src0, seg.src0 + seg.srcLen).intersection(srcRange)
                guard r.duration.seconds > 0.0005 else { continue }
                let ratio = seg.outLen / max(seg.srcLen, 1e-9)
                let outEnd = start + time(seg.out0 + (r.end.seconds - seg.src0) * ratio)
                guard outEnd > cursor else { continue }
                let outDur = outEnd - cursor

                if steps == nil {
                    try vTrack.insertTimeRange(r, of: src, at: cursor)
                    if outDur != r.duration {
                        vTrack.scaleTimeRange(CMTimeRange(start: cursor, duration: r.duration), toDuration: outDur)
                    }
                }
                if aux, steps == nil {
                    for (track, shift) in [(neighbours.next, 1.0), (neighbours.prev, -1.0)] {
                        guard let track else { continue }
                        let sr = CMTimeRange(start: r.start + time(shift / fps), duration: r.duration).intersection(srcRange)
                        guard sr.duration.seconds > 0.0005 else { continue }
                        // keep it aligned with the main track
                        let at = cursor + time(max(0, (sr.start - (r.start + time(shift / fps))).seconds) * ratio)
                        pad(track, to: at)
                        if (try? track.insertTimeRange(sr, of: src, at: at)) != nil {
                            let o = time(sr.duration.seconds * ratio)
                            if o != sr.duration { track.scaleTimeRange(CMTimeRange(start: at, duration: sr.duration), toDuration: o) }
                        }
                    }
                }
                if let srcAudio, let audioRange, let aTrack = audioOut?.0 {
                    let ar = r.intersection(audioRange)
                    if ar.duration.seconds > 0.0005 {
                        // never before what is already there (an insert inside earlier sound would push it on)
                        let want = cursor + time((ar.start - r.start).seconds * ratio)
                        let at = max(want, ln.audioEnd[aTrack.trackID] ?? .zero)
                        ln.padAudio(aTrack, to: at)
                        if (try? aTrack.insertTimeRange(CMTimeRange(start: ar.start - audioOffset, duration: ar.duration), of: srcAudio, at: at)) != nil {
                            let aOut = ar == r && at == cursor ? outDur : time(ar.duration.seconds * ratio)
                            if aOut != ar.duration {
                                aTrack.scaleTimeRange(CMTimeRange(start: at, duration: ar.duration), toDuration: aOut)
                            }
                            ln.audioEnd[aTrack.trackID] = at + aOut
                            hadAudio = true
                        }
                    }
                }
                cursor = cursor + outDur
            }
            #if BOMBO_NATIVE_MAC
            let until = start + time(clip.retime.segs.last.map { $0.out0 + $0.outLen } ?? 0)
            if let stands, steps == nil, until > cursor {
                let one = span(stands, stands + 1 / fps).intersection(srcRange)
                pad(vTrack, to: cursor)
                if (try? vTrack.insertTimeRange(one, of: src, at: cursor)) != nil { vTrack.scaleTimeRange(CMTimeRange(start: cursor, duration: one.duration), toDuration: until - cursor) }
                cursor = until
            }
            #endif
            guard cursor > start else { return nil }
            if let steps {
                // one source frame per step, held for the whole step: true holds (seeking lands on them too), and
                // the decoder only reads forward. With a long shutter the neighbour tracks hold the frames at the
                // shutter's opening and closing, so the motion blur spans the whole exposure.
                let total = (cursor - start).seconds
                let frameLen = 1 / fps
                let first = srcRange.start.seconds, last = max(first, srcRange.end.seconds - frameLen)
                func hold(_ track: AVMutableCompositionTrack, _ src0: Double, from a: CMTime, to b: CMTime) {
                    let s0 = min(max(src0, first), last)
                    let r = span(s0, s0 + frameLen).intersection(srcRange)
                    guard r.duration.seconds > 0.0005, b > a else { return }
                    pad(track, to: a)
                    if (try? track.insertTimeRange(r, of: src, at: a)) != nil, b - a != r.duration {
                        track.scaleTimeRange(CMTimeRange(start: a, duration: r.duration), toDuration: b - a)
                    }
                }
                var k = 0
                while steps.start(k) < total - 0.0005 {
                    let l0 = steps.start(k), l1 = min(steps.start(k + 1), total)
                    let a = start + time(l0), b = start + time(l1)
                    let mid = clip.retime.source(atLocal: steps.held(l0))
                    hold(vTrack, mid, from: a, to: b)
                    if aux {
                        let open0 = clip.retime.source(atLocal: l0), open1 = clip.retime.source(atLocal: l0 + steps.open)
                        if let p = neighbours.prev { hold(p, min(open0, mid - frameLen), from: a, to: b) }
                        if let n = neighbours.next { hold(n, max(open1, mid + frameLen), from: a, to: b) }
                    }
                    k += 1
                }
            }
            let info = ClipRenderInfo(transform: prefTransform, clipID: clip.id, start: start.seconds,
                                      retime: clip.retime, state: clip.lookState, srcFps: fps,
                                      smoothSlowMo: clip.smoothSlowMo && steps == nil, preview: preview,
                                      duration: (cursor - start).seconds, lead: lead, trail: trail, light: light,
                                      bare: bare, off: clip.isOff, steps: steps, pixelAspect: pixelAspect,
                                      media: clip.mediaFile, over: over, color: await color(formats), gone: gone)
            let layer = ClipLayer(trackID: vTrack.trackID, info: info,
                                  prevTrackID: aux ? neighbours.prev?.trackID : nil,
                                  nextTrackID: aux ? neighbours.next?.trackID : nil)
            withExtendedLifetime(sound) {}
            var out = Placed(start: start, end: cursor, layer: layer, cut: cut, footage: (videoAsset, src, srcRange),
                             audio: hadAudio ? audioOut.map { ($0.1, gain.mix) } : nil)
            if hadAudio, let srcAudio, let audioTime, let rest = made?.tail(audioTime), let last = clip.retime.segs.last {
                out.tail = Tail(track: srcAudio, range: rest, stretch: last.outLen / max(last.srcLen, 1e-9),
                                keepPitch: clip.pitchCorrect, boost: gain.boost, volume: gain.mix)
            }
            return out
        }

        var unopened: [UUID] = []
        for (k, original) in project.clips.enumerated() {
            // a clip whose video isn't on this device plays a stand-in as long as itself (nothing else moves)
            var clip = original
            var url = Paths.mediaURL(original.mediaFile)
            var gone: MissingClip.Words? = nil
            // (nor does one whose file is here but broken: it used to take the whole preview with it)
            if let stand = await MissingClip.stand(for: original, open: opened) {
                if !MissingClip.isMissing(original) { unopened.append(original.id) }
                (clip, url, gone) = stand
            }
            let asset = opened(url)
            var start = placed.last?.end ?? .zero
            var cut: CutTransition? = nil
            let shape = project.cutShape(k)
            let window = shape.shrink + shape.tail + shape.head
            var head = 0.0
            if window > 0.001, let before = placed.last {
                // the clip comes in over the one before: both play for the length of the transition (the one
                // before on past its end, this one from before its start, where they have footage there)
                start = max(before.start, before.end - time(window))
                head = shape.head
                cut = clip.cut
                lane = 1 - lane
            }
            let tail = project.cutShape(k + 1).tail
            guard var p = try await place(clip.withHandles(head: head, tail: tail), asset: asset, at: start, lane: lanes[lane], cut: cut,
                                          lead: head, trail: tail, gone: gone) else {
                if cut != nil { lane = 1 - lane }
                continue
            }
            p.fade = clip.fades
            if stackFadeIn[clip.id] != nil || stackFadeOut[clip.id] != nil {
                p.fade = Fade.fit(max(clip.fadeIn, stackFadeIn[clip.id] ?? 0), max(clip.fadeOut, stackFadeOut[clip.id] ?? 0),
                                  length: clip.duration)
            }
            p.rampedUntil = p.start
            // nothing comes in over the clip before: its own fade out plays to its end
            if cut == nil, let before = placed.last { finish(before) }
            // sound: the clip coming in fades up while the one before fades down (or its own fade in)
            if case let (params, vol)? = p.audio {
                if cut != nil, p.start < (placed.last?.end ?? .zero) {
                    params.setVolumeRamp(fromStartVolume: 0, toEndVolume: vol,
                                         timeRange: CMTimeRange(start: p.start, end: placed.last!.end))
                    p.rampedUntil = placed.last!.end
                } else if p.fade.in > 0.01 {
                    let until = min(p.start + time(p.fade.in), p.end)
                    params.setVolumeRamp(fromStartVolume: 0, toEndVolume: vol, timeRange: CMTimeRange(start: p.start, end: until))
                    p.rampedUntil = until
                } else {
                    params.setVolume(vol, at: p.start)
                }
            }
            if cut != nil, let before = placed.last, case let (params, vol)? = before.audio, p.start < before.end {
                params.setVolumeRamp(fromStartVolume: vol, toEndVolume: 0, timeRange: CMTimeRange(start: p.start, end: before.end))
            }
            placed.append(p)
        }
        if let last = placed.last { finish(last) }
        let contentEnd = placed.last?.end ?? .zero
        // echoes and reverbs ring on under the clip that follows, unless their clip faded out by its end
        let tails = Tails(comp)
        for (k, p) in placed.enumerated() {
            guard let t = p.tail, p.fade.out <= 0.01, k + 1 == placed.count || placed[k + 1].start >= p.end else { continue }
            tails.add(t, at: p.end, until: contentEnd)
        }
        // (where sounds and layers stop, as the project counts it: their effects were made up to there)
        let projectEnd = project.duration

        // the Bombocut end card after the last clip (switch on the export page)
        var cardStart: Double?
        if endCard, !placed.isEmpty, let url = await EndCard.url() {
            let asset = opened(url)
            let length = (try? await asset.load(.duration))?.seconds ?? EndCard.length
            var card = Clip(mediaFile: url.lastPathComponent, sourceDuration: length)
            card.id = EndCard.clipID
            if let p = try? await place(card, asset: asset, at: contentEnd, lane: lanes[lane], cut: nil) {
                // its own volume: without one it played at that of the clip before it on its track (a clip turned
                // down or fading to silence took the card with it)
                if case let (params, vol)? = p.audio { params.setVolume(vol, at: p.start) }
                finish(p)
                placed.append(p)
                cardStart = contentEnd.seconds
            }
        }
        let cursor = placed.last?.end ?? .zero

        guard !placed.isEmpty else { throw err("Nothing to play.") }

        // Video overlays: muted, placed at the overlay's time, in the order they start (layers that never meet share
        // a track; what is drawn on top of what doesn't go by the tracks).
        var overlayTracks: [UUID: OverlayTrack] = [:]
        let layerTracks = SharedTracks(comp, .video, share: sharing, most: preview && light ? lightLayers : nil)
        var layersLeftOut = 0
        let soundTracks = SharedTracks(comp, .audio, share: sharing)
        /// The mix of each sound track, by its ID, and the volume its last sound ends at.
        var soundMix: [CMPersistentTrackID: (params: AVMutableAudioMixInputParameters, last: Float)] = [:]
        /// The mix of a track one more sound goes on, and from when its volume can be set (the sound before it is
        /// over). `ends`: the volume this sound ends at.
        func mix(_ track: AVMutableCompositionTrack, free: CMTime, boost: Double, ends: Float) -> (AVMutableAudioMixInputParameters, CMTime) {
            if let (p, last) = soundMix[track.trackID] {
                // the sound before keeps its volume until it is over: between two set volumes iOS slides from one to
                // the other the whole way, so a quiet sound turned down the one before it
                p.setVolume(last, at: free + time(SharedTracks.rest / 4))
                soundMix[track.trackID] = (p, ends)
                return (p, free + time(SharedTracks.rest / 2))
            }
            let p = AVMutableAudioMixInputParameters(track: track)
            p.audioTimePitchAlgorithm = .spectral
            p.audioTapProcessor = GainTap.make(gain: boost)
            soundMix[track.trackID] = (p, ends)
            return (p, .zero)
        }
        for o in project.overlays.sorted(by: { $0.start < $1.start }) {
            if case .image(let file) = o.kind, !o.isOff, DamagedMedia.pictureWontOpen(Paths.mediaURL(file)) { unopened.append(o.id) }
            guard case .video(let file, _, let inPoint) = o.kind, o.clip == nil, !o.isOff, o.start < contentEnd.seconds else { continue }
            let asset = opened(Paths.mediaURL(file))
            if await DamagedMedia.wontOpen(asset) { unopened.append(o.id); continue }
            guard !DamagedMedia.isLeftOut(asset.url, .picture),
                  let (videoAsset, src) = try? await Self.picture(asset, light: preview ? Self.lightCopy(file) : nil, open: opened),
                  let loaded = try? await src.load(.preferredTransform, .timeRange, .formatDescriptions)
            else { continue }
            defer { withExtendedLifetime(videoAsset) {} }
            guard let track = layerTracks.track(Self.kind(loaded.2), from: time(o.start))?.track else {
                layersLeftOut += 1
                continue
            }
            let (pref, range, formats) = loaded
            let par = Self.pixelAspect(formats)
            look(at: formats)
            // Stop Motion / Slow Shutter on the layer (iOS 1.4.1): its picture put in as held frames, like a clip's
            let steps = o.shownFXs.steps
            let own = await color(formats)
            /// One source frame per step, held for the whole step, over the layer's first `len` seconds.
            func holdFrames(_ len: Double) -> Bool {
                guard let steps else { return false }
                let frameLen = 1.0 / 30
                let first = range.start.seconds, last = max(first, range.end.seconds - frameLen)
                var any = false
                var k = 0
                while steps.start(k) < len - 0.0005 {
                    let l0 = steps.start(k), l1 = min(steps.start(k + 1), len)
                    let s0 = min(max(o.sourceTime(at: o.start + steps.held(l0)), first), last)
                    let r = span(s0, s0 + frameLen).intersection(range)
                    let a = time(o.start + l0), b = time(o.start + l1)
                    if r.duration.seconds > 0.0005, b > a {
                        pad(track, to: a)
                        if (try? track.insertTimeRange(r, of: src, at: a)) != nil {
                            any = true
                            if b - a != r.duration { track.scaleTimeRange(CMTimeRange(start: a, duration: r.duration), toDuration: b - a) }
                        }
                    }
                    k += 1
                }
                return any
            }
            // its sound, with Autotune and effects once they are made
            let sound = o.volume > 0.001 ? await Self.sound(asset, made: SpeechCleanup.sound(project.soundSource(o, end: projectEnd)), open: opened) : nil
            defer { withExtendedLifetime(sound) {} }
            let made = sound?.made
            let gain = GainTap.split(o.volume)
            /// What rings on after the layer, played at `stretch` timeline seconds per second of it.
            func ring(_ a: AVAssetTrack, _ range: CMTimeRange, at: CMTime, stretch: Double) {
                guard let t = made?.tail(range) else { return }
                tails.add(Tail(track: a, range: t, stretch: stretch, keepPitch: true, boost: gain.boost, volume: gain.mix), at: at, until: contentEnd)
            }
            if let rt = o.curveRetime {
                // a speed curve (copied from a clip): the same segments as the clip, from the overlay's in point
                var audioSrc: AVAssetTrack?
                var audioTime: CMTimeRange?
                if o.volume > 0.001, let a = sound?.track {
                    audioSrc = a
                    audioTime = try? await a.load(.timeRange)
                }
                let audioRange = audioTime.map { made?.stands($0) ?? $0 }, audioOffset = made?.offset ?? .zero
                // (retimed sound never shares a track, see `Lane.audioTracks`)
                let aTrack = audioSrc != nil ? soundTracks.track(nil, from: time(o.start))?.track : nil
                let off = rt.local(atSource: inPoint)
                let len = min(o.duration, rt.outDuration - off, contentEnd.seconds - o.start)
                var cursor = time(o.start)
                var any = false, anyAudio = false
                var stretch = 1.0
                if len > 0.04 {
                    for seg in rt.segs {
                        let a = max(seg.out0, off), b = min(seg.out0 + seg.outLen, off + len)
                        guard b - a > 1e-5, seg.outLen > 0 else { continue }
                        let f0 = (a - seg.out0) / seg.outLen, f1 = (b - seg.out0) / seg.outLen
                        let r = span(seg.src0 + f0 * seg.srcLen, seg.src0 + f1 * seg.srcLen).intersection(range)
                        guard r.duration.seconds > 0.0005 else { continue }
                        let outEnd = time(o.start + (b - off))
                        guard outEnd > cursor else { continue }
                        let outDur = outEnd - cursor
                        if steps == nil {
                            pad(track, to: cursor)
                            guard (try? track.insertTimeRange(r, of: src, at: cursor)) != nil else { continue }
                            if outDur != r.duration { track.scaleTimeRange(CMTimeRange(start: cursor, duration: r.duration), toDuration: outDur) }
                            any = true
                        }
                        if let aTrack, let audioSrc, let audioRange {
                            let ar = r.intersection(audioRange)
                            if ar.duration.seconds > 0.0005 {
                                let ratio = (b - a) / max(r.duration.seconds, 1e-9)
                                stretch = ratio
                                let at = cursor + time((ar.start - r.start).seconds * ratio)
                                pad(aTrack, to: at)
                                if (try? aTrack.insertTimeRange(CMTimeRange(start: ar.start - audioOffset, duration: ar.duration), of: audioSrc, at: at)) != nil {
                                    let aOut = time(ar.duration.seconds * ratio)
                                    if aOut != ar.duration { aTrack.scaleTimeRange(CMTimeRange(start: at, duration: ar.duration), toDuration: aOut) }
                                    anyAudio = true
                                }
                            }
                        }
                        cursor = cursor + outDur
                    }
                    if steps != nil { any = holdFrames(len) }
                }
                if any {
                    overlayTracks[o.id] = OverlayTrack(trackID: track.trackID, prefTransform: pref, shown: track,
                                                       from: time(o.start), pixelAspect: par, color: own)
                } else {
                    layerTracks.giveBack(track)
                }
                if let aTrack {
                    if any && anyAudio {
                        let (p, from) = mix(aTrack, free: .zero, boost: gain.boost, ends: gain.mix)
                        p.setVolume(gain.mix, at: from)
                        if let audioSrc, let audioTime { ring(audioSrc, audioTime, at: cursor, stretch: stretch) }
                    } else {
                        comp.removeTrack(aTrack)
                    }
                }
                continue
            }
            // at its speed, the overlay plays `len` timeline seconds of `len × speed` source seconds
            let speed = min(max(o.speed, 0.05), 100)
            let len = min(o.duration, (range.duration.seconds - inPoint) / speed, contentEnd.seconds - o.start)
            guard len > 0.04 else { layerTracks.giveBack(track); continue }
            let r = CMTimeRange(start: time(inPoint), duration: time(len * speed)).intersection(range)
            let outLen = time(r.duration.seconds / speed)
            if steps != nil {
                if holdFrames(min(len, r.duration.seconds / speed)) {
                    overlayTracks[o.id] = OverlayTrack(trackID: track.trackID, prefTransform: pref, shown: track,
                                                       from: time(o.start), pixelAspect: par, color: own)
                } else {
                    layerTracks.giveBack(track)
                    continue
                }
            } else if (try? track.insertTimeRange(r, of: src, at: time(o.start))) != nil {
                if abs(speed - 1) > 0.001 { track.scaleTimeRange(CMTimeRange(start: time(o.start), duration: r.duration), toDuration: outLen) }
                overlayTracks[o.id] = OverlayTrack(trackID: track.trackID, prefTransform: pref, shown: track,
                                                   from: time(o.start), pixelAspect: par, color: own)
            } else {
                layerTracks.giveBack(track)
                continue
            }
            // its sound, never on a track with another one playing, so its volume is separate (pitch kept when sped up
            // or slowed down; retimed sound never shares a track, see `Lane.audioTracks`)
            if o.volume > 0.001, let a = sound?.track,
               let (whole, formats) = try? await a.load(.timeRange, .formatDescriptions),
               let (at, free) = soundTracks.track(abs(speed - 1) > 0.001 ? nil : Self.kind(formats, boost: gain.boost), from: time(o.start)) {
                let rr = r.intersection(made?.stands(whole) ?? whole)
                let startAt = time(o.start + (rr.start - r.start).seconds / speed)
                if rr.duration.seconds > 0.01,
                   (try? at.insertTimeRange(CMTimeRange(start: rr.start - (made?.offset ?? .zero), duration: rr.duration), of: a, at: startAt)) != nil {
                    if abs(speed - 1) > 0.001 {
                        at.scaleTimeRange(CMTimeRange(start: startAt, duration: rr.duration), toDuration: time(rr.duration.seconds / speed))
                    }
                    let (p, from) = mix(at, free: free, boost: gain.boost, ends: gain.mix)
                    p.setVolume(gain.mix, at: from)
                    ring(a, whole, at: startAt + time(rr.duration.seconds / speed), stretch: 1 / speed)
                } else {
                    soundTracks.giveBack(at)
                }
            }
        }

        // Clips on higher tracks (LayerClip): put in and mixed by the same code as those on the first one. The clips of
        // one row follow each other on the same tracks, two sets of them for the transitions between them.
        var upperLanes: [Lane] = []
        var uppers: [UpperClip] = []
        let upperRows = Dictionary(grouping: project.overlays.filter {
            $0.clip != nil && $0.kind.isVideo && !$0.isOff && $0.start < contentEnd.seconds - 0.02
        }, by: { $0.track ?? 0 })
        let upperSounds = project.upperSounds(end: projectEnd)
        for (_, row) in upperRows.sorted(by: { $0.key > $1.key }) {
            var pair = [Lane(comp), Lane(comp)], ends = [CMTime.zero, CMTime.zero], lane = 0
            defer { upperLanes += pair }
            let shown = row.sorted { $0.start < $1.start }.compactMap { o in
                o.asClip(canvas: project.canvas.aspect).map { (o: o, clip: $0) }
            }
            var before: (placed: Placed, clip: Clip, end: Double)?
            /// The clip ends and nothing comes in over it: what its effects let ring on does.
            func end(_ p: Placed) {
                finish(p)
                if let t = p.tail, p.fade.out <= 0.01 { tails.add(t, at: p.end, until: contentEnd) }
            }
            for (k, item) in shown.enumerated() {
                var clip = item.clip
                // it ends with the video
                let room = contentEnd.seconds - item.o.start
                if clip.duration > room + 0.0005 { clip = clip.trimmed(toLength: room, leading: false) }
                let length = clip.duration, own = clip
                // (its picture breaks in the middle, found by an export or the preview: the video goes without it)
                if DamagedMedia.isLeftOut(Paths.mediaURL(clip.mediaFile), .picture), !MissingClip.isMissing(clip) { unopened.append(item.o.id); continue }
                // its transition, over the footage past the cut that both of them have
                var shape = UpperCut.shape(clip, after: before?.clip, gap: item.o.start - (before?.end ?? -1))
                if before == nil { shape = (0, 0) }
                let tail = k + 1 < shown.count
                    ? UpperCut.shape(shown[k + 1].clip, after: own, gap: shown[k + 1].o.start - (item.o.start + length)).tail : 0
                var url = Paths.mediaURL(clip.mediaFile)
                var gone: MissingClip.Words? = nil
                if let stand = await MissingClip.stand(for: clip, open: opened) {
                    if !MissingClip.isMissing(clip) { unopened.append(item.o.id) }
                    (clip, url, gone) = stand
                }
                var at = time(item.o.start - shape.head)
                if ends[lane] > at {
                    // two at once on one row (a transition, or a tick from rounding): the other set, or right after it
                    if ends[lane] - at > time(0.001) { lane = 1 - lane }
                    if ends[lane] - at > time(0.001) { pair.append(Lane(comp)); ends.append(.zero); lane = pair.count - 1 }
                    at = max(at, ends[lane])
                }
                guard var p = try await place(clip.withHandles(head: shape.head, tail: tail), asset: opened(url), at: at, lane: pair[lane],
                                              cut: nil, lead: shape.head, trail: tail, over: true, gone: gone,
                                              source: gone == nil ? upperSounds[item.o.id] : nil) else { continue }
                ends[lane] = p.end
                p.fade = own.fades
                p.rampedUntil = p.start
                let crossing = shape.head + shape.tail > 0.001 ? before.map { ($0.placed, min($0.placed.end, p.end)) } : nil
                if case let (params, vol)? = p.audio {
                    if let (_, until) = crossing, until > p.start {
                        params.setVolumeRamp(fromStartVolume: 0, toEndVolume: vol, timeRange: CMTimeRange(start: p.start, end: until))
                        p.rampedUntil = until
                    } else if p.fade.in > 0.01 {
                        let until = min(p.start + time(p.fade.in), p.end)
                        params.setVolumeRamp(fromStartVolume: 0, toEndVolume: vol, timeRange: CMTimeRange(start: p.start, end: until))
                        p.rampedUntil = until
                    } else {
                        params.setVolume(vol, at: p.start)
                    }
                }
                if let b = before {
                    if let (_, until) = crossing, case let (params, vol)? = b.placed.audio, until > p.start {
                        params.setVolumeRamp(fromStartVolume: vol, toEndVolume: 0, timeRange: CMTimeRange(start: p.start, end: until))
                    } else {
                        end(b.placed)
                    }
                }
                var up = UpperClip(layer: p.layer, start: p.start.seconds, end: p.end.seconds)
                if let c = own.cut, let (b, until) = crossing, until > p.start {
                    up = UpperClip(layer: p.layer, start: p.start.seconds, end: p.end.seconds,
                                   cut: CutInfo(cut: c, start: p.start.seconds, length: (until - p.start).seconds), from: b.layer.info.clipID)
                }
                uppers.append(up)
                before = (p, own, item.o.start + length)
            }
            if let b = before { end(b.placed) }
        }

        // (the microphones of a podcast with more of them, in hundreds of pieces: one track for a microphone)
        let rigged = await RigSound.put(project, into: comp, until: contentEnd.seconds, opened: opened)
        // Sound on the audio lane: its own volume, cut at the end of the video (sounds that never meet share a track).
        let sounds = SharedTracks(comp, .audio, share: sharing)
        for a in project.audio.sorted(by: { $0.start < $1.start })
        where !a.isOff && a.start < contentEnd.seconds - 0.02 && a.volume > 0.001 && !rigged.done.contains(a.id) {
            // up to 0 dB in the mix (with its fades and ducks), louder than that through the track's tap
            let (vol, boost) = GainTap.split(a.volume)
            // cleaned speech or the sound with its effects when it has them and they're made
            let file = opened(Paths.mediaURL(a.file))
            guard let (asset, src, made) = await Self.sound(file, made: SpeechCleanup.sound(project.soundSource(a, end: projectEnd)), open: opened) else {
                if await DamagedMedia.wontOpen(file) { unopened.append(a.id) }
                continue
            }
            guard let (whole, formats) = try? await src.load(.timeRange, .formatDescriptions),
                  let (track, free) = sounds.track(abs(a.speed - 1) > 0.001 ? nil : Self.kind(formats, boost: boost), from: time(a.start))
            else { continue }
            defer { withExtendedLifetime(asset) {} }
            let len = min(a.duration, contentEnd.seconds - a.start)
            let r = CMTimeRange(start: time(a.inPoint), duration: time(len * a.speed)).intersection(made?.stands(whole) ?? whole)
            let inFile = CMTimeRange(start: r.start - (made?.offset ?? .zero), duration: r.duration)
            guard r.duration.seconds > 0.01, (try? track.insertTimeRange(inFile, of: src, at: time(a.start))) != nil else {
                sounds.giveBack(track)
                continue
            }
            if abs(a.speed - 1) > 0.001 {
                track.scaleTimeRange(CMTimeRange(start: time(a.start), duration: r.duration), toDuration: time(r.duration.seconds / a.speed))
            }
            // fades: in from its start, out to its end (or where the video ends, if that comes first)
            let f = a.fades
            let (p, from0) = mix(track, free: free, boost: boost, ends: f.out > 0.01 ? 0 : vol)
            let s0 = time(a.start)
            let e0 = time(a.start + min(a.duration, r.duration.seconds / max(a.speed, 0.01), len))
            /// What rings on after it, as loud as the sound was at its end.
            func ring(_ v: Float) {
                guard f.out <= 0.01, let t = made?.tail(whole) else { return }
                tails.add(Tail(track: src, range: t, stretch: 1 / max(a.speed, 0.01), keepPitch: true, boost: boost, volume: v), at: e0, until: contentEnd)
            }
            // ducked by Auto Mix: one envelope of fades and ducks as consecutive ramps (ramps can't overlap)
            if let duck = project.autoMix?.duck(for: a.id), !duck.spans.isEmpty {
                let pts = VolumeEnvelope.points(start: s0.seconds, end: e0.seconds, volume: Double(vol),
                                                fadeIn: f.in, fadeOut: f.out, ducks: duck.spans, depthDB: duck.depthDB)
                Self.applyEnvelope(pts, to: p, from: from0)
                ring(Float(pts.last?.v ?? 0))
                continue
            }
            var rampEnd = s0
            if f.in > 0.01 {
                rampEnd = min(s0 + time(f.in), e0)
                p.setVolume(0, at: from0)
                p.setVolumeRamp(fromStartVolume: 0, toEndVolume: vol, timeRange: CMTimeRange(start: s0, end: rampEnd))
            } else {
                p.setVolume(vol, at: from0)
            }
            if f.out > 0.01 {
                let from = max(e0 - time(f.out), rampEnd)
                if e0 > from { p.setVolumeRamp(fromStartVolume: vol, toEndVolume: 0, timeRange: CMTimeRange(start: from, end: e0)) }
            }
            ring(vol)
        }

        var mixParams: [AVAudioMixInputParameters] = []
        for l in lanes + upperLanes {
            for pair in l.audioTracks.values.flatMap({ $0 }).sorted(by: { $0.0.trackID < $1.0.trackID }) {
                let (track, p) = pair
                if track.segments.contains(where: { !$0.isEmpty }) { mixParams.append(p) } else { comp.removeTrack(track) }
            }
        }
        let audioMix = AVMutableAudioMix()
        audioMix.inputParameters = mixParams + rigged.params + tails.params + soundMix.sorted { $0.key < $1.key }.map(\.value.params)

        // Instructions must cover the whole composition without gaps: each clip alone, and both clips
        // while one comes in over the other.
        let total = max(cursor, comp.duration)
        let frameTime = frameDuration(fps: preview ? previewRate(rateTime, fallback: fps) : fps)
        // mask transitions: the frame their still mask comes from, held through the transition (transitions never
        // overlap: one track for all)
        var stills: AVMutableCompositionTrack?
        func holdStill(_ p: Placed, until end: CMTime) -> (id: CMPersistentTrackID, at: Double)? {
            let info = p.layer.info, window = CMTimeRange(start: p.start, end: max(p.start, end))
            guard let style = p.cut?.style, style.kind.needsMask, !info.off, window.duration > .zero else { return nil }
            // Flash Mask: the first frame the new clip shows, so the silhouette goes over into it without a jump.
            // Subject Slide In shows it from the start.
            let at = style.kind == .flashMask
                ? style.flashMaskSettings.firstShown(start: p.start.seconds, length: window.duration.seconds, frame: frameTime.seconds) : 0
            let range = p.footage.range
            let last = range.end.seconds - 1 / info.srcFps
            let s0 = max(min(info.retime.source(atLocal: info.steps?.held(at) ?? at), last), range.start.seconds)
            if stills == nil { stills = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) }
            guard let track = stills, track.segments.isEmpty || track.timeRange.end <= window.start else { return nil }
            // a sliver of the frame, so the one after never gets in
            let r = span(s0, s0 + 0.001)
            pad(track, to: window.start)
            guard (try? track.insertTimeRange(r, of: p.footage.track, at: window.start)) != nil else { return nil }
            track.scaleTimeRange(CMTimeRange(start: window.start, duration: r.duration), toDuration: window.duration)
            return (track.trackID, at)
        }
        var instructions: [ClipInstruction] = []
        // a clip on a higher track begins and ends with an instruction: it only waits for frames that are there
        let edges = Set(uppers.flatMap { [time($0.start), time($0.end)] }).sorted()
        func add(_ r: CMTimeRange, _ layers: [ClipLayer], cut: CutInfo? = nil) {
            var from = r.start
            for e in edges.filter({ $0 > r.start && $0 < r.end }) + [r.end] {
                instructions.append(ClipInstruction(timeRange: CMTimeRange(start: from, end: e), layers: layers, cut: cut,
                                                    overlayTracks: overlayTracks, uppers: uppers))
                from = e
            }
        }
        var t = CMTime.zero
        for (i, p) in placed.enumerated() {
            if i > 0, let cut = p.cut, p.start < placed[i - 1].end {
                let a = placed[i - 1]
                let r = CMTimeRange(start: t, end: min(a.end, p.end))
                if r.duration > .zero {
                    let still = holdStill(p, until: r.end)
                    add(r, [a.layer, p.layer], cut: CutInfo(cut: cut, start: p.start.seconds,
                                                            length: (min(a.end, p.end) - p.start).seconds,
                                                            stillTrackID: still?.id, stillAt: still?.at ?? 0,
                                                            frame: frameTime.seconds))
                    t = r.end
                }
            }
            let soloEnd = i == placed.count - 1 ? total : min(placed[i + 1].start, p.end)
            if soloEnd > t {
                add(CMTimeRange(start: t, end: soloEnd), [p.layer])
                t = soloEnd
            }
        }

        if let stills, stills.segments.allSatisfy(\.isEmpty) { comp.removeTrack(stills) }

        let vc = AVMutableVideoComposition()
        vc.customVideoCompositorClass = hdr ? HDRFrameCompositor.self : deep ? DeepFrameCompositor.self : FrameCompositor.self
        vc.instructions = instructions
        vc.renderSize = renderSize
        vc.frameDuration = frameTime
        if hdr {
            // HDR export: every source arrives as HLG (BT.2100); SDR clips sit at SDR white inside it
            vc.colorPrimaries = AVVideoColorPrimaries_ITU_R_2020
            vc.colorTransferFunction = AVVideoTransferFunction_ITU_R_2100_HLG
            vc.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_2020
        } else {
            // Convert iPhone HDR (HLG / Dolby Vision) sources to standard Rec.709 before compositing.
            vc.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
            vc.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
            vc.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        }

        return BuiltComposition(composition: comp, videoComposition: vc, audioMix: audioMix, duration: cursor.seconds,
                                cardStart: cardStart, unopened: unopened, layersLeftOut: layersLeftOut)
    }

    /// The preview's frame rate: the rate most of the footage was shot at, at most 30 (24 fps footage plays
    /// at 24, 25 at 25, 60 at 30, 50 at 25), so playback never repeats frames unevenly.
    static func previewRate(_ rateTime: [Int: Double], fallback: Double) -> Double {
        guard let top = rateTime.max(by: { $0.value < $1.value })?.key else { return min(fallback, 30) }
        let rate = Double(top) / 100
        guard rate > 30.5 else { return max(rate, 15) }
        return rate / (rate / 30.5).rounded(.up)
    }

    /// Breakpoints (time, volume) as volume ramps between neighbours; flat stretches need nothing.
    /// `from`: when the track is its own (a sound before it on the same track keeps its volume until then).
    static func applyEnvelope(_ pts: [(t: Double, v: Double)], to p: AVMutableAudioMixInputParameters, from: CMTime = .zero) {
        guard let first = pts.first else { return }
        p.setVolume(Float(first.v), at: from)
        for k in pts.indices.dropFirst() {
            let a = pts[k - 1], b = pts[k]
            guard b.t - a.t > 0.0005 else { continue }
            let r = CMTimeRange(start: CMTime(seconds: a.t, preferredTimescale: 48_000),
                                end: CMTime(seconds: b.t, preferredTimescale: 48_000))
            p.setVolumeRamp(fromStartVolume: Float(a.v), toEndVolume: Float(b.v), timeRange: r)
        }
    }

    static func err(_ s: String) -> NSError {
        NSError(domain: "Bombocut", code: 2, userInfo: [NSLocalizedDescriptionKey: loc(s)])
    }
}
