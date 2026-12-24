import CryptoKit
import Foundation

/// Why an edit can't be done, as a sentence that says what to do instead. People and models read the same one.
struct EditError: Error, Equatable, LocalizedError {
    let text: String
    init(_ text: String) { self.text = text }
    var errorDescription: String? { text }
}

/// Every change of a project is one of these, whoever makes it: a mouse, a key, a menu, a model or a test.
///
/// The rules (docs/mac-native.md, 3.2):
/// - things are named by their id or by a moment of the footage, never by a position or a timeline time, so one
///   edit doesn't move the target of the next
/// - it says where to end up, not by how much, so doing it twice changes nothing more
/// - a clip an edit makes has its id before the edit runs: the same edit always makes the same clip
/// - it either works whole, or throws a sentence and changes nothing
enum EditCommand: Codable, Equatable {
    /// This footage goes out of the main track everywhere it plays, and the gap closes (seconds in the source).
    case cut(media: String, from: Double, to: Double)
    case split(clip: UUID, at: Double, new: UUID)
    case trim(clip: UUID, side: Side, to: Double)
    case delete(clip: UUID)
    /// After another clip, nil: to the very start.
    case move(clip: UUID, after: UUID?)
    /// A piece of footage already in the project, after a clip (nil: to the very start). `length`: of the whole file.
    /// `like`: what is known about a file no clip plays yet.
    case insert(media: String, from: Double, to: Double, length: Double, after: UUID?, new: UUID, like: NewClip? = nil)
    case volume(clip: UUID, to: Double)
    case speed(clip: UUID, to: Double)
    case off(clip: UUID, Bool)
    case caption(line: UUID, text: String)
    case deleteCaption(line: UUID)
    /// A text over the picture, from this moment of the clip's footage.
    case addText(new: UUID, text: String, clip: UUID, at: Double, length: Double)
    /// A GIF, an arrow or one of the person's own things over the picture, from this moment of the clip's footage (its own
    /// `start` doesn't count).
    case addPicture(Overlay, clip: UUID, at: Double)
    case deleteLayer(UUID)
    /// Somebody's name and the title under it.
    case lowerThird(LowerThird)
    /// How all names in the project look.
    case nameStyle(LowerThird.Dress, side: NameTag.Side?)
    /// Everything into tracks by what it is (Tidy.swift). The picture and the sound stay the same.
    case tidy
    /// All parts of the video anew (VideoParts.swift), none: there are none any more.
    case parts([NewPart])

    // Below: the look, the sound and the captions (LookCommands.swift). Each says the whole new state of its thing.

    /// Both ends at once: another part of the same footage.
    case range(clip: UUID, from: Double, to: Double)
    /// An adjustment layer over a stretch of the timeline (nothing happens when one is there already). It wears a look like
    /// a clip, so what follows (`filter`, `adjust`, `effects`) can name it.
    case layer(new: UUID, over: Stretch)
    case filter(clip: UUID, LookFilter?)
    case adjust(clip: UUID, Effects)
    case effects(clip: UUID, [ClipFX])
    case frame(clip: UUID, fill: Bool, ClipTransform)
    /// How much of it is seen and how it mixes with what is under it: a clip, a picture or a text on any track. An
    /// adjustment layer has only the opacity. `opacity` nil: as it is.
    case composite(of: UUID, opacity: Double?, BlendMode)
    /// How a clip, a picture, a text or an adjustment layer comes and goes.
    case moves(of: UUID, AnimPair)
    /// Into this clip, from the one before it.
    case transition(clip: UUID, CutTransition?)
    case voice(clip: UUID, SpeechFX?)
    case fades(clip: UUID, in: Double, out: Double)
    /// A song or a sound, its start at this moment of the clip's footage (its own `start` doesn't count).
    case addSound(AudioItem, clip: UUID, at: Double)
    /// The sound begins at this second of the clip's footage.
    case moveSound(UUID, clip: UUID, at: Double)
    case sound(UUID, SoundSet)
    case deleteSound(UUID)
    /// The captions made anew from what is said on the timeline. The first track is replaced.
    case captions(CaptionPlan)
    case captionStyle(track: Int, CaptionStyle, template: UUID?)
    /// A whole track of captions made beforehand (a translation): instead of number `at`, nil: next to the others.
    case captionTrack(Captions, at: Int?)
    case deleteCaptionTrack(Int)
    case textStyle(layer: UUID, CaptionStyle)
    /// Where the middle of a text is, in parts of the picture from the left top.
    case placeText(layer: UUID, x: Double, y: Double)
    /// Volumes, ducking and the loudness of the whole, as measured.
    case mix(AutoMixState)
    /// The cameras and microphones of a podcast as they lie on each other, with the clips they are made of. `fresh`: a
    /// timeline made of them, otherwise the new ones come to those that are there.
    case cameras([Rig.Part], made: [String: Clip], fresh: Bool)
    /// Which camera is seen when, in seconds of a recording of the podcast.
    case show(media: String, [Seen])
    /// This recording of the podcast is heard, or not.
    case hear(media: String, Bool)
    /// Who is on a camera of the podcast: a voice, everybody (`wide`), nobody the app should know about.
    case onCamera(Int, voice: String?, wide: Bool)
    /// What kind of video this is ("podcast", "vlog"), so the window offers the steps that belong to it.
    case kind(String)
    /// Stretches of the talk that go all at once: pauses, hesitations, sentences said again.
    case clean([Bit])
    /// Clips and layers held together as one thing, and apart again.
    case stack(new: UUID, of: [UUID])
    case unstack(UUID)
    case stackLook(UUID, StackSet)
    /// A silent shot over the talk, which goes on under it.
    case over(Shot)
    case canvas(Canvas)
    /// What the timeline is made in: the shorter side and frames a second, nil by the footage.
    case size(side: Int?, fps: Double?)
    /// The BPM of the project and its grid, nil: none.
    case tempo(ProjectTempo?)
    /// Marks on the beats of a sound: 1 every bar, 2 every other beat, 4 every beat, 8 and 16 between them. nil: none.
    case beats(UUID, Int?)
    /// The effects on the sound of a clip, a layer or a sound on a track, in their order, and its Autotune.
    case audioFX(of: UUID, [AudioFXItem], AutotuneFX?)

    // Parts of the picture (FollowCommands.swift).

    /// The clip follows something in it. nil: it doesn't any more.
    case track(clip: UUID, Tracking?)
    /// A text, a picture or an area goes with a place of the video.
    case stick(layer: UUID, OverlayPin?)
    /// Where an adjustment layer works (nil: everywhere) and, for a drawn one, its place.
    case area(layer: UUID, AdjustArea?, place: ClipTransform?)
    /// What was measured of a clip's shake, and how it is taken out.
    case steady(clip: UUID, Stabilization?)
    /// On any track. nil: the whole picture.
    case crop(of: UUID, CropRect?)

    struct Seen: Codable, Equatable { var camera: Int, from: Double, to: Double }

    /// A part of a file, in its own seconds.
    struct Bit: Codable, Equatable { var media: String, from: Double, to: Double }

    struct Shot: Codable, Equatable {
        var new: UUID
        var media: String
        var from: Double, to: Double
        /// Of the whole file.
        var length: Double
        /// It begins at this second of the clip's footage.
        var clip: UUID
        var at: Double
        var like: NewClip?
    }

    struct NewClip: Codable, Equatable {
        var aspect: Double?
        var still = false
        var fill = false
        var filter: String?
    }

    /// A part of the video from this moment of the clip's footage on.
    struct NewPart: Codable, Equatable {
        var id: UUID
        var name: String
        var color: Int?
        var clip: UUID
        var at: Double
    }

    /// How a sound plays.
    struct SoundSet: Codable, Equatable {
        var from: Double, length: Double, volume: Double
        var fadeIn: Double, fadeOut: Double
    }

    struct CaptionPlan: Codable, Equatable {
        var language: String
        var style: CaptionStyle
        var template: UUID?
        /// What is said in each file.
        var words: [String: [Spoken.Word]]
        /// Only what is said in these clips (nil: everything that can be heard).
        var clips: Set<UUID>?
        /// Only this stretch of the timeline (nil: all of it). Lines outside stay as they are.
        var part: Stretch?
        /// The lines get their ids from this one.
        var seed: UUID
    }

    /// A stretch of the timeline, by the footage at its ends: it goes with it when something before it changes.
    struct Stretch: Codable, Equatable {
        var first: UUID, from: Double
        var last: UUID, to: Double
    }

    enum Side: String, Codable { case start, end }

    /// The shortest piece a cut leaves (the iPhone's split has the same limit).
    static let shortest = 0.05
}

extension UUID {
    /// Always the same id for the same parts, so an edit that makes a clip makes the same one every time it runs.
    static func made(from parts: String...) -> UUID {
        var b = Array(SHA256.hash(data: Data(parts.joined(separator: "|").utf8)).prefix(16))
        b[6] = b[6] & 0x0F | 0x80
        b[8] = b[8] & 0x3F | 0x80
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }
}

extension Project {
    /// The one place where an edit changes a project. Throws without changing anything.
    mutating func apply(_ command: EditCommand) throws {
        var p = self
        if try p.changeRig(command) {
            p.cleanStacks()
            p.holdParts(since: self)
            p.settleLight(since: self)
            self = p
            return
        }
        try p.change(command)
        p.settle(from: self, trimmed: { if case .trim = command { return true } else { return false } }())
        p.holdParts(since: self, carried: { if case let .move(id, _) = command { return [id] } else { return [] } }(), opens: false)
        p.settleLight(since: self)
        self = p
    }

    /// Adjust on log footage counts in the light of the scene: every clip knows which log it was shot in, and one that
    /// was set in an older version keeps looking as it did (the iPhone does the same after each edit).
    private mutating func settleLight(since old: Project) {
        guard self != old else { return }
        settleLooks()
        fillLogs()
    }

    /// Everything that belongs to the footage finds its place again after the clips changed from `old`.
    private mutating func settle(from old: Project, trimmed: Bool) {
        // a clip turned backwards (or forwards again) has another video of the same length: what lies over it stays
        let was = Dictionary(old.clips.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        follow(from: old, trimmed: trimmed, held: Set(clips.filter { c in was[c.id].map { ($0.reversed == nil) != (c.reversed == nil) } ?? false }.map(\.id)))
        normalizeOverlays()
        cleanStacks()
        keepStackTime(since: old)
    }

    /// An edit of the hand in the window, which has no command of its own (a drag, a slider, typing). Captions and
    /// layers go with their footage as with any command, music and sounds stay where the hand left them. `still`: the
    /// rest of the timeline doesn't move (a clip taken out leaves an empty place), so the layers stay too. `settled`:
    /// `body` put everything on every track where it belongs.
    mutating func edit(still: Bool = false, settled: Bool = false, _ body: (inout Project) throws -> Void) throws {
        var p = self
        let hand = HeldThings()
        try Self.$hand.withValue(hand) { try body(&p) }
        if settled {
            p.keepStacks(since: self, moved: hand.ids, open: hand.open)
            p.settleStacks()
            p.normalizeOverlays()
            p.cleanStacks()
            p.keepStackTime(since: self)
            if !hand.held { p.holdParts(since: self, carried: hand.ids) }
            p.settleLight(since: self)
            self = p
            return
        }
        let sounds = p.audio, layers = p.overlays
        p.settle(from: self, trimmed: false)
        p.audio = sounds
        if still, p.timingKey != timingKey {
            // (a Stack's own layers belong to its clips)
            let own = Set(p.stacks.flatMap(\.layerIDs)), rows = Dictionary(p.overlays.map { ($0.id, $0.track) }, uniquingKeysWith: { a, _ in a })
            p.overlays = p.overlays.filter { own.contains($0.id) } + layers.filter { !own.contains($0.id) }.map { l in
                var l = l
                l.track = rows[l.id] ?? l.track
                return l
            }
            p.normalizeOverlays()
        }
        if !hand.held { p.holdParts(since: self, carried: hand.ids) }
        p.settleLight(since: self)
        self = p
    }

    private mutating func change(_ command: EditCommand) throws {
        if try changeLook(command) || changeShape(command) || changeStack(command) { return }
        func finite(_ v: Double, _ name: String) throws { if !v.isFinite { throw EditError("\(name) is not a number") } }
        switch command {
        case .cameras, .show, .hear, .onCamera: throw EditError("only a podcast with more cameras has them, line_up makes one")   // (done by `changeRig`)
        case let .kind(k):
            guard [Rig.podcast, Rig.vlog].contains(k) else { throw EditError("a video is a podcast or a vlog") }
            if rig?.kind != k { rig = Rig(k) }
        case let .over(shot): try put(shot)
        case let .clean(list):
            guard !list.isEmpty else { throw EditError("there is nothing to clean") }
            // (what somebody cut out meanwhile is clean already)
            var did = false
            for x in list { if x.to - x.from >= EditCommand.shortest - 1e-9, let new = try? cutting(x.media, x.from, x.to) { (clips, did) = (new, true) } }
            guard did else { throw EditError("nothing of this is on the timeline any more") }
            guard !clips.isEmpty else { throw EditError("nothing would be left") }
        case let .cut(media, from, to):
            try finite(from, "from"); try finite(to, "to")
            guard to - from >= EditCommand.shortest - 1e-9 else { throw EditError("a cut has to be at least 0.05 s long") }
            clips = try cutting(media, from, to)

        case let .split(id, at, new):
            try finite(at, "at")
            let i = try clipAt(id)
            guard !clips.contains(where: { $0.id == new }) else { throw EditError("this split is already done") }
            guard var (a, b) = clips[i].halves(at: at) else {
                throw EditError("the clip plays \(clips[i].span), a split has to be inside, at least 0.05 s from its edges")
            }
            a.id = id
            b.id = new
            clips[i] = a
            clips.insert(b, at: i + 1)
            joinStack(new, with: id)

        case let .trim(id, side, to):
            try finite(to, "to")
            let i = try clipAt(id)
            guard !clips[i].hasCurve else { throw EditError("this clip has a speed curve, trims of those are not in yet") }
            guard to >= -1e-6, to <= clips[i].sourceDuration + 1e-6 else {
                throw EditError("the footage runs from 0 to \(clips[i].sourceDuration.short), not to \(to.short)")
            }
            let t = min(max(0, to), clips[i].sourceDuration)
            if side == .start { clips[i].inPoint = t } else { clips[i].outPoint = t }
            guard clips[i].outPoint - clips[i].inPoint >= 0.1 - 1e-9 else { throw EditError("the clip would be shorter than 0.1 s, delete it instead") }

        case let .delete(id):
            clips.remove(at: try clipAt(id))

        case let .move(id, after):
            guard id != after else { throw EditError("a clip can't go after itself") }
            let c = clips.remove(at: try clipAt(id))
            clips.insert(c, at: try after.map { try clipAt($0) + 1 } ?? 0)
            leaveStackIfMovedAway(id)

        case let .insert(media, from, to, length, after, new, like):
            try finite(from, "from"); try finite(to, "to"); try finite(length, "length")
            guard !clips.contains(where: { $0.id == new }) else { throw EditError("this insert is already done") }
            guard from >= -1e-6, to <= length + 1e-6, to - from >= 0.1 - 1e-9 else {
                throw EditError("the footage runs from 0 to \(length.short), and a piece has to be at least 0.1 s long")
            }
            // it looks like the footage around it: the same fill, color and effects as another clip of the same file
            var c = Clip(mediaFile: media, sourceDuration: length)
            c.motionBlurOn = false
            if let l = like { (c.aspect, c.still, c.fill, c.filter) = (l.aspect, l.still, l.fill, l.filter.map { LookFilter(id: $0) }); c.log = LogCurve.of(c.filter, file: nil) }
            if let like = clips.first(where: { $0.mediaFile == media && $0.stack == nil }) {
                c = like
                c.cut = nil
                c.anim = AnimPair()
                c.speed = 1
                c.speedCurve = nil
                c.disabled = nil
                (c.fadeIn, c.fadeOut, c.volume) = (0, 0, 1)
                for k in c.keyframes.indices { c.keyframes[k].id = UUID.made(from: new.uuidString, "key", String(k)) }
            }
            c.id = new
            c.inPoint = max(0, from)
            c.outPoint = min(to, c.sourceDuration)
            clips.insert(c, at: try after.map { try clipAt($0) + 1 } ?? 0)

        case let .volume(id, to):
            try finite(to, "volume")
            guard to >= 0, to <= Gain.max + 0.01 else { throw EditError("the volume goes from 0 (silent) through 1 (as recorded) to 39 (32 dB louder)") }
            clips[try clipAt(id)].volume = to

        case let .speed(id, to):
            try finite(to, "speed")
            guard to >= 0.1, to <= 100 else { throw EditError("the speed goes from 0.1 to 100") }
            let i = try clipAt(id)
            guard clips[i].gifLoop == nil, !clips[i].still else { throw EditError("a picture has no speed") }
            clips[i].speed = to
            clips[i].speedCurve = nil

        case let .off(id, off):
            clips[try clipAt(id)].disabled = off ? true : nil

        case let .caption(id, text):
            let (k, q) = try lineAt(id)
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw EditError("the text is empty, delete the line instead") }
            captionTracks[k].cues[q].retype(text)

        case let .deleteCaption(id):
            let (k, q) = try lineAt(id)
            captionTracks[k].cues.remove(at: q)

        case let .addText(new, text, clip, at, length):
            try finite(at, "at"); try finite(length, "length")
            guard !overlays.contains(where: { $0.id == new }) else { throw EditError("this text is already there") }
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw EditError("the text is empty") }
            guard length >= 0.1, length <= 600 else { throw EditError("a text shows for 0.1 to 600 s") }
            let i = try clipAt(clip)
            guard at >= clips[i].inPoint - 0.001, at < clips[i].outPoint else { throw EditError("the clip plays \(clips[i].span), not \(at.short)") }
            let start = clipStarts[i] + clips[i].retime.local(atSource: at)
            var o = Overlay(kind: .text(text), start: start, duration: min(length, max(0.1, duration - start)))
            o.id = new
            // a free row, so it doesn't land inside another layer
            let taken = Set(overlays.filter { $0.start < o.end && $0.end > o.start }.map { $0.track ?? 0 })
            o.track = (0...taken.count).first { !taken.contains($0) }
            overlays.append(o)
            sortIn([new])

        case let .addPicture(picture, clip, at):
            try finite(at, "at"); try finite(picture.duration, "length")
            guard !overlays.contains(where: { $0.id == picture.id }) else { throw EditError("this one is already there") }
            guard picture.duration >= 0.1, picture.duration <= 600 else { throw EditError("it shows for 0.1 to 600 s") }
            let i = try clipAt(clip)
            guard at >= clips[i].inPoint - 0.001, at < clips[i].outPoint else { throw EditError("the clip plays \(clips[i].span), not \(at.short)") }
            var o = picture
            o.start = clipStarts[i] + clips[i].retime.local(atSource: at)
            o.duration = min(o.duration, max(0.1, duration - o.start))
            placeNewOverlay(&o)
            overlays.append(o)
            sortIn([o.id])

        case .tidy: self = tidied().project
        case let .parts(list): try layParts(list)

        case let .lowerThird(t): try add(t)
        case let .nameStyle(d, side):
            guard !names.isEmpty else { throw EditError("there are no names on the picture yet") }
            dressNames(d, side: side)

        case let .deleteLayer(id):
            guard let k = overlays.firstIndex(where: { $0.id == id }) else { throw EditError("the layer is not there any more") }
            overlays.remove(at: k)

        default: throw EditError("this edit is not known")
        }
    }

    func clipAt(_ id: UUID) throws -> Int {
        guard let i = clips.firstIndex(where: { $0.id == id }) else { throw EditError("the clip is not on the timeline any more") }
        return i
    }

    private func lineAt(_ id: UUID) throws -> (track: Int, line: Int) {
        for k in captionTracks.indices {
            if let q = captionTracks[k].cues.firstIndex(where: { $0.id == id }) { return (k, q) }
        }
        throw EditError("the caption line is not there any more")
    }

    /// The clips without this stretch of footage. New edges get a tiny sound fade, so the cut doesn't click.
    private mutating func cutting(_ media: String, _ from: Double, _ to: Double) throws -> [Clip] {
        let edge = EditCommand.shortest
        var out: [Clip] = [], hit = false, joins: [(new: UUID, old: UUID)] = [], taken = Set(clips.map(\.id))
        for c in clips {
            guard c.mediaFile == media, !c.still, c.outPoint > from + 0.001, c.inPoint < to - 0.001 else { out.append(c); continue }
            hit = true
            let left = from - c.inPoint > edge ? c.until(from) : nil
            var right = c.outPoint - to > edge ? c.since(to) : nil
            if var a = left {
                if right == nil {
                    // only its end goes: what the clip does at its end stays
                    a.anim.outAnim = c.anim.outAnim
                }
                a.fadeOut = Swift.max(a.fadeOut, Silence.Settings().fade)
                out.append(a)
            }
            if right != nil {
                if left == nil {
                    right!.id = c.id
                    right!.cut = c.cut
                    right!.anim.inAnim = c.anim.inAnim
                } else {
                    // (the same cut made twice, with the footage put back between: the first piece is still there)
                    var id = UUID.made(from: c.id.uuidString, "cut", String(from), String(to))
                    while !taken.insert(id).inserted { id = UUID.made(from: id.uuidString, "again") }
                    right!.id = id
                    joins.append((right!.id, c.id))
                }
                right!.fadeIn = Swift.max(right!.fadeIn, Silence.Settings().fade)
                out.append(right!)
            }
        }
        guard hit else { throw EditError("this footage is not on the timeline any more") }
        for j in joins { joinStack(j.new, with: j.old) }
        return out
    }
}

extension CaptionCue {
    /// New text for the line. With the same number of words every word keeps its own time (a typo fix must not move
    /// the highlight), otherwise the words spread over the line like on the iPhone.
    mutating func retype(_ t: String) {
        let new = t.split(whereSeparator: \.isWhitespace).map(String.init)
        guard new.count == words.count, !words.isEmpty else { setText(t); return }
        text = t
        for k in words.indices { words[k].text = new[k] }
    }
}

extension Clip {
    /// The clip up to this moment of its footage, and from it on. Unlike `halves` it doesn't mind that the other part
    /// would be too short to stay.
    fileprivate func until(_ src: Double) -> Clip {
        if let h = halves(at: src) { return h.0 }
        var c = self
        c.outPoint = min(src, outPoint)
        c.anim.outAnim = .none
        c.fadeOut = 0
        if hasCurve { c.speedCurve = subCurve(0, (c.outPoint - inPoint) / (outPoint - inPoint)) }
        return c
    }

    fileprivate func since(_ src: Double) -> Clip {
        if let h = halves(at: src) { return h.1 }
        var c = self
        c.inPoint = max(src, inPoint)
        c.cut = nil
        c.anim.inAnim = .none
        c.fadeIn = 0
        if hasCurve { c.speedCurve = subCurve((c.inPoint - inPoint) / (outPoint - inPoint), 1) }
        return c
    }

    /// The footage it plays, for messages.
    var span: String { "\(inPoint.short) to \(outPoint.short)" }
}

extension Double {
    /// Two decimals, for messages and for what a model reads.
    var short: String { String(format: "%.2f", self) }
    var short3: String { String(format: "%.3f", self) }
}
