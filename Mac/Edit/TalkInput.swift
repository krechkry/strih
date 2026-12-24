import AVFoundation
import Foundation

// What a model asks for a podcast and a vlog: who is on which camera, cameras by who speaks, the talk cleaned at once,
// a vlog started from its talk, shots over it. Measured here, written into commands that carry only the result.

@MainActor
extension EditInput {
    // MARK: What is said

    /// Everything that is said on the timeline now, every word once.
    func talk(only: Set<UUID>? = nil) async -> (words: [CaptionWord], cuts: [Double]) {
        now.said(await words(), only: only)
    }
    /// The words of the footage that is heard, by its file.
    func words() async -> [String: [Spoken.Word]] {
        let all = Dictionary(doc.spoken.map { ($0.media, $0.words) }, uniquingKeysWith: { a, _ in a }).filter { !$0.value.isEmpty }
        guard now.isRigged, let rig = now.rig else {
            let used = Set(now.clips.map(\.mediaFile) + now.overlays.filter { $0.kind.isVideo && $0.loop == nil }.compactMap(\.kind.mediaFile))
            return all.filter { used.contains($0.key) }
        }
        let ears = rig.parts.filter { $0.heard && $0.at != nil }
        let several = Set(ears.filter { all[$0.file] != nil }.map(\.number)).count > 1
        let said = several ? try? await RigTalk.byMics(of: rig)?.said : nil
        return rig.once(all, said: said)
    }

    // MARK: Cameras

    /// Who speaks in the podcast.
    private func speakers(_ rig: Rig) async throws -> RigTalk {
        if let t = try await RigTalk.byMics(of: rig) { return t }
        do { return try RigTalk.byVoices(rig, czech: false) } catch RigTalk.Need.model { throw EditError(Assistant.noVoices) } catch RigTalk.Need.words {
            let files = rig.parts.filter { $0.heard && $0.at != nil }.map { Spoken(name: $0.name, media: $0.file, words: []) }
            throw EditError(await Ready.shared.wait(files, 1, words: true) ?? "nobody speaks in what is heard, so the cameras can't follow it. Change them with camera")
        } catch { throw EditError("nobody speaks in what is heard, so the cameras can't follow it. Change them with camera") }
    }
    /// What a model calls somebody who speaks: the name of their microphone (A4), or the voice as words says it (v1).
    private func called(_ v: RigTalk.Voice, _ t: RigTalk) -> String {
        guard !t.byMics else { return doc.spoken.first { $0.media == v.id }?.name ?? v.name }
        return numbers().first { $0.value == v.id }?.key ?? v.id
    }
    /// Voices as the whole project counts them (v1), with the ones the podcast itself knows.
    private func numbers() -> [String: String] {
        guard let rig = now.rig else { return [:] }
        let all = Assistant.cast(doc), own = RigTalk.cast(rig)
        var out: [String: String] = [:]
        for (k, p) in all.people.enumerated() { if let n = own.people.firstIndex(where: { !Set($0.places).isDisjoint(with: p.places) }) { out["v\(k + 1)"] = "v\(n + 1)" } }
        return out
    }
    private func list(_ t: RigTalk) -> String {
        t.voices.map { v in
            let n = called(v, t), first = t.said.first { $0.who == v.id && $0.length > 2 } ?? t.said.first { $0.who == v.id }
            return "\(n)\(n == v.name ? "" : " (\(v.name))") speaks \(Int(v.seconds)) s" + (first.map { ", first at \(($0.from - (now.rigSpans.first?.clock ?? 0)).short)" } ?? "")
        }.joined(separator: "; ")
    }

    func onCamera(_ n: Int, _ who: String) throws -> EditCommand {
        guard let rig = now.rig, now.isRigged else { throw EditError("only a podcast with more cameras has them, line_up makes one") }
        switch who.lowercased() {
        case "everybody", "everyone", "all": return .onCamera(n, voice: nil, wide: true)
        case "nobody", "none": return .onCamera(n, voice: nil, wide: false)
        default: break
        }
        // a microphone of somebody: all its files are one
        let mics = rig.parts.filter { $0.isMic && $0.heard && $0.at != nil }
        let file = doc.spoken.first { $0.name == who }?.media
        if let m = mics.first(where: { $0.file == file || RigEyes.person($0.name).lowercased() == who.lowercased() }) {
            return .onCamera(n, voice: mics.first { $0.number == m.number }!.file, wide: false)
        }
        if let v = numbers()[who.lowercased()] { return .onCamera(n, voice: v, wide: false) }
        throw EditError("\"who\" is a microphone of the podcast (\(mics.compactMap { m in doc.spoken.first { $0.media == m.file }?.name }.joined(separator: ", "))), a voice (v1, as words says it), everybody, or nobody")
    }

    /// The cameras by who speaks, over the whole podcast.
    func cameras(_ pace: String?) async throws -> (commands: [EditCommand], notes: [String]) {
        guard now.isRigged, let rig = now.rig, rig.cameras.count > 1 else { throw EditError("there is only one camera, nothing to change between") }
        guard let pace = Switching.Pace(rawValue: pace ?? "normal") else { throw EditError("\"pace\" is one of \(Switching.Pace.allCases.map(\.rawValue).joined(separator: ", "))") }
        let talk = try await speakers(rig), ids = talk.voices.map(\.id)
        var out: [EditCommand] = [], notes: [String] = [], p = now
        // what somebody said about a camera stays
        if !rig.parts.contains(where: { !$0.isMic && ($0.wide || $0.voice.map(ids.contains) == true) }) {
            let g = await RigEyes.find(rig, talk)
            for c in rig.cameras {
                guard g.who[c] != nil || g.wide.contains(c) else { continue }
                out.append(.onCamera(c, voice: g.who[c], wide: g.wide.contains(c)))
            }
            for c in out { try p.apply(c) }
            let sure = g.who.sorted { $0.key < $1.key }.map { c, v in "camera \(c) \(talk.voices.first { $0.id == v }.map { called($0, talk) } ?? v)" } + g.wide.sorted().map { "camera \($0) everybody" }
            if !g.unsure.isEmpty {
                notes.append("who is on camera \(g.unsure.sorted().map(String.init).joined(separator: ", ")) isn't clear, it is not used\(sure.isEmpty ? "" : " (found: \(sure.joined(separator: ", ")))"). Look at its frames, say it with on_camera and do cameras again. Who speaks: \(list(talk))")
            } else if !sure.isEmpty { notes.append("found by the names of the files and by whose mouth moves: \(sure.joined(separator: ", ")). Look whether it is right, on_camera changes it") }
        }
        guard p.rig!.canSwitch(ids) else {
            throw EditError("it isn't clear who is on which camera. Look at the frames of the cameras and say it with on_camera, two of them at least. Who speaks: \(list(talk))")
        }
        let shots = p.shots(by: talk.said, pace: pace)
        guard !shots.isEmpty, let ear = rig.parts.first(where: { $0.heard && $0.at != nil }) ?? rig.parts.first(where: { $0.at != nil }) else { throw EditError("only one person speaks, or everybody is on one camera: there is nothing to change between") }
        out.append(.show(media: ear.file, shots.compactMap { s in
            guard let a = p.rigClock(s.from + 0.001), let b = p.rigClock(s.to - 0.001) else { return nil }
            return .init(camera: s.camera, from: ear.own(a - 0.001), to: ear.own(b + 0.001))
        }))
        let short = shots.map(\.length).min() ?? 0
        notes.append("\(shots.count) shots, the shortest \(short.short) s")
        return (out, notes)
    }

    // MARK: Cleaning

    /// Pauses, hesitations and sentences said again, as they are on the timeline now.
    func clean(in r: ClosedRange<Double>? = nil, pause: Double?, fillers: Bool, again: Bool) async throws -> (command: EditCommand?, note: String) {
        let (w, cuts) = await talk()
        guard !w.isEmpty else { throw EditError("nothing is said on the timeline, so there is nothing to clean") }
        let end = now.duration, p = pause ?? 1
        guard p >= 0.3, p <= 30 else { throw EditError("\"pauses\" is how long a silence has to be to go, 0.3 to 30 s, or false") }
        let known = Dictionary(films(Assistant.offered(doc)).map { ($0.media, $0) }, uniquingKeysWith: { a, _ in a }), apart = now.wordless(w) { known[$0] }, shots = apart.map(\.at)
        let all = await Task.detached(priority: .userInitiated) { Cleaning.find(w, end: end, cuts: cuts, shots: shots, pause: p, repeats: again) }.value
        let found = r.map { all.only(in: [$0]) } ?? all
        let goes = found.all(pauses: pause != nil, fillers: fillers, again: again)
        guard !goes.isEmpty else { return (nil, "the talk is clean already, nothing was taken out") }
        var note = ["\(pause != nil ? found.pauses.count : 0) pauses, \(fillers ? found.fillers.count : 0) hesitations"]
        if again { note += found.again.map { "said \($0.goes.count + 1) times, the last whole one stays: \"\($0.text.prefix(90))\"" } }
        let untold = apart.filter(\.untold).count
        if untold > 0 { note.append("\(untold) clips where somebody talks have no text yet, they were left as they are. Write them down with captions and \"clip\"") }
        return (.clean(now.stretches(goes)), "\(Cleaning.length(goes).short) s went: " + note.joined(separator: "; "))
    }

    // MARK: A vlog

    /// What is known about every shot of the project.
    private func films(_ some: [Spoken]) -> [Vlog.Film] {
        some.compactMap { s in
            let f = Footage.known(s)
            guard f?.kind != .sound, f?.problem == nil, let l = s.length ?? f?.length, l > 0 || s.still == true else { return nil }
            return Vlog.Film(media: s.media, length: l, taken: s.taken ?? f?.shot, words: s.words.isEmpty ? f?.words ?? [] : s.words, talk: f?.talk ?? [], good: f?.good ?? [], still: s.still == true || f?.kind == .photo)
        }
    }

    /// Everybody who talks to the camera, by the time it was filmed, from their first word to the last one.
    mutating func vlog(_ src: [String]?) async throws -> (commands: [EditCommand], notes: [String]) {
        guard now.clips.allSatisfy(\.isGap), now.overlays.isEmpty else { throw EditError("vlog begins with an empty timeline. Start a new project for it") }
        let some = try src?.map { try doc.file($0) } ?? Assistant.offered(doc), all = films(some)
        let talks = all.enumerated().filter { Vlog.talks($0.element) }.sorted { ($0.element.taken ?? .distantFuture, $0.offset) < ($1.element.taken ?? .distantFuture, $1.offset) }.map(\.element)
        guard !talks.isEmpty else { throw EditError("nobody talks in this footage, so a vlog has nothing to hold on to. Build it from the pictures with insert, and music") }
        var out: [EditCommand] = [.kind(Rig.vlog)], last: UUID?
        for f in talks {
            guard let s = some.first(where: { $0.media == f.media }) else { continue }
            let like = try await like(s)
            for r in Vlog.spans(f) where r.upperBound - r.lowerBound >= 0.2 {
                let id = UUID()
                out.append(.insert(media: f.media, from: r.lowerBound, to: r.upperBound, length: f.length, after: last, new: id, like: like))
                last = id
            }
        }
        let rest = Vlog.free(all.filter { f in !talks.contains { $0.media == f.media } }, in: now)
        func name(_ f: Vlog.Film) -> String { some.first { $0.media == f.media }?.name ?? f.media }
        var notes = ["the talk by the time it was filmed: \(talks.map(name).joined(separator: ", ")). Read it, take out what doesn't belong and move what tells it better earlier"]
        if !rest.isEmpty { notes.append("shots without speech for over: \(rest.map(name).joined(separator: ", "))") }
        return (out, notes)
    }

    /// Silent shots over the talk. Without a place each goes where the app would put it: with a sentence, next to what was
    /// filmed around the same time, and the face comes back between them.
    mutating func over(_ src: [String]?, from: Double?, to: Double?, long: Double?, place: (clip: UUID, at: Double)?, _ x: [String: Any]) async throws -> (commands: [EditCommand], notes: [String]) {
        let some = try src?.map { try doc.file($0) } ?? Assistant.offered(doc)
        if let long, long < 0.5 || long > 60 { throw EditError("\"length\" of a shot over the talk is 0.5 to 60 s") }
        if let place {
            guard some.count == 1, src != nil else { throw EditError("one shot goes to one place: \"src\" is one name here") }
            let s = some[0], film = films([s]).first, all = try await whole(s)
            let part = film.map { Vlog.best($0, long ?? to.map { $0 - (from ?? 0) } ?? min(3.5, all)) } ?? 0...min(3.5, all)
            let a = from ?? to.map { max(0, $0 - (long ?? 3.5)) } ?? part.lowerBound, b = to ?? min(all, a + (long ?? part.upperBound - part.lowerBound))
            return ([.over(.init(new: try newID(x), media: s.media, from: a, to: b, length: all, clip: place.0, at: place.1, like: try await like(s)))], [])
        }
        guard !now.isRigged else { throw EditError("say where in the podcast: \"of\" (a recording, A1) and \"at\" (its second)") }
        let films = films(some), talking = self.films(Assistant.offered(doc))
        let words = await talk().words, offers = Vlog.offers(talking.filter { f in Vlog.talks(f) || films.contains { $0.media == f.media } }, in: now, words: words, length: long ?? 3.5)
        guard !offers.isEmpty else { throw EditError("there is no free place over the talk filmed around the same time, or no shot without speech that isn't in the video yet. Say \"clip\" and \"at\" to put one somewhere by hand") }
        var out: [EditCommand] = [], notes: [String] = []
        for o in offers {
            guard let s = some.first(where: { $0.media == o.media }), let k = now.clips.indices.last(where: { now.clipStarts[$0] <= o.at + 0.001 }) else { continue }
            let c = now.clips[k], at = c.retime.source(atLocal: o.at - now.clipStarts[k])
            out.append(.over(.init(new: UUID(), media: o.media, from: o.from, to: o.to, length: try await whole(s), clip: c.id, at: at, like: try await like(s))))
            notes.append("\(s.name) at \(o.at.short) s of the timeline, over \"\(o.words)\"")
        }
        let left = films.filter { f in !Vlog.talks(f) && !offers.contains { $0.media == f.media } && !now.ownFiles.contains(f.media) }
        if !left.isEmpty { notes.append("no free place next to the talk of their time for \(left.compactMap { f in some.first { $0.media == f.media }?.name }.joined(separator: ", "))") }
        return (out, notes)
    }
    private func whole(_ s: Spoken) async throws -> Double {
        if let l = s.length ?? Footage.known(s)?.length, l > 0 { return l }
        return try await AVURLAsset(url: Paths.mediaURL(s.media)).load(.duration).seconds
    }
}

extension RigTalk {
    /// The last podcast that was listened to: a model asks more times about the same one.
    @MainActor private static var last: (parts: [Rig.Part], talk: RigTalk?)?

    /// By the microphones in the Media folder.
    @MainActor static func byMics(of rig: Rig) async throws -> RigTalk? {
        let mics = rig.parts.filter { $0.isMic && $0.heard && $0.at != nil }.map { p in var p = p; (p.voice, p.rests) = (nil, nil); return p }
        guard Set(mics.map(\.number)).count > 1 else { return nil }
        if let l = last, l.parts == mics { return l.talk }
        let meter = Patience.meter, t = try await byMics(rig, url: { Paths.mediaURL($0) }) { f in Task { @MainActor in meter?.tell(f, "listening who speaks") } }
        last = (mics, t)
        return t
    }
}

extension RigEyes {
    /// Every camera looked at while everybody speaks.
    static func find(_ rig: Rig, _ talk: RigTalk, _ far: @escaping @MainActor (Double) -> Void = { _ in }) async -> Guess {
        let cams = rig.cameras
        let looks = await withTaskGroup(of: (Int, Look).self) { g in
            for c in cams {
                let own = rig.camera(c)
                g.addTask(priority: .userInitiated) { (c, await look(own, talk) { Paths.mediaURL($0) }) }
            }
            var out: [Int: Look] = [:]
            for await (c, l) in g {
                out[c] = l
                await far(Double(out.count) / Double(cams.count))
            }
            return out
        }
        return guess(looks, talk.voices, names: Dictionary(cams.map { c in (c, rig.camera(c).map(\.name).joined(separator: " ")) }, uniquingKeysWith: { a, _ in a }))
    }
}

extension Rig {
    /// Two microphones hear both people. Every word stays only in the one it was said into (`said`), or, when nobody knows
    /// who speaks, in the first one that ran.
    func once(_ words: [String: [Spoken.Word]], said: [Speaking]?) -> [String: [Spoken.Word]] {
        let ears = parts.filter { $0.heard && $0.at != nil && words[$0.file]?.isEmpty == false }.sorted { ($0.isMic ? 0 : 1, $0.number, $0.at!) < ($1.isMic ? 0 : 1, $1.number, $1.at!) }
        var out: [String: [Spoken.Word]] = [:]
        guard let said = said?.sorted(by: { $0.from < $1.from }), !said.isEmpty else {
            for (k, p) in ears.enumerated() {
                let before = ears[..<k].filter { $0.isMic != p.isMic || $0.number != p.number }
                out[p.file] = words[p.file]!.filter { w in let t = p.clock((w.from + w.to) / 2); return !before.contains { $0.at! <= t && $0.end! >= t } }
            }
            return out.filter { !$0.value.isEmpty }
        }
        // (a microphone in more files goes by the first of them)
        let first = Dictionary(parts.filter { $0.isMic && $0.heard && $0.at != nil }.reversed().map { ($0.number, $0.file) }, uniquingKeysWith: { _, b in b })
        for p in ears where p.isMic {
            var k = 0
            out[p.file] = words[p.file]!.filter { w in
                let t = p.clock((w.from + w.to) / 2)
                while k + 1 < said.count, said[k].to < t { k += 1 }
                // the one who speaks there, in a short silence whoever is nearer
                var near = said[k]
                if k > 0, near.from > t, t - said[k - 1].to < near.from - t { near = said[k - 1] }
                return near.who == first[p.number]
            }
        }
        return out.filter { !$0.value.isEmpty }
    }
}

extension Project {
    /// What is said, where it is heard on the timeline, and where a line may not go on: the footage changes there.
    /// `only`: what is said in these clips.
    func said(_ words: [String: [Spoken.Word]], only: Set<UUID>? = nil) -> (words: [CaptionWord], cuts: [Double]) {
        var said: [CaptionWord] = [], cuts: [Double] = []
        if isRigged, let rig {
            let mine = Set(rig.parts.map(\.file))
            let places = only.map { ids in zip(clips, clipStarts).filter { ids.contains($0.0.id) }.map { $0.1...($0.1 + $0.0.duration) } }
            for a in audio where mine.contains(a.file) && a.volume > 0.001 && !a.isOff {
                guard let w = words[a.file] else { continue }
                let from = a.inPoint, to = a.inPoint + a.duration * a.speed
                var lo = 0, hi = w.count
                while lo < hi { let m = (lo + hi) / 2; if w[m].to <= from { lo = m + 1 } else { hi = m } }
                while lo < w.count, w[lo].from < to {
                    let x = w[lo], p = max(x.from, from), q = min(x.to, to)
                    lo += 1
                    guard q - p > (x.to - x.from) * 0.5 else { continue }
                    let new = CaptionWord(text: x.text, start: a.start + (p - from) / a.speed, end: a.start + (q - from) / a.speed)
                    if places?.contains(where: { $0.contains((new.start + new.end) / 2) }) ?? true { said.append(new) }
                }
            }
            let spans = rigSpans
            for (x, y) in zip(spans, spans.dropFirst()) where abs(y.clock - x.clock - x.length) > 1 { cuts.append(y.from) }
            said.sort { $0.start < $1.start }
            return (said, cuts)
        }
        // what was mixed as a sound in the background is not captioned, unless these very clips were asked for
        let behind = only != nil ? [] : Set((autoMix?.sources ?? []).filter { $0.isClip && $0.category != .dialogue }.map(\.id))
        for (k, (c, start)) in zip(clips, clipStarts).enumerated() {
            // a line never runs over a cut to other footage
            if k > 0, clips[k - 1].mediaFile != c.mediaFile || abs(clips[k - 1].outPoint - c.inPoint) > 1 { cuts.append(start) }
            guard !c.isOff, c.volume > 0.001, !c.still, c.reversed == nil, c.stack == nil, only?.contains(c.id) ?? !behind.contains(c.id), let w = words[c.mediaFile] else { continue }
            let r = c.retime
            for x in w {
                let a = max(x.from, c.inPoint), b = min(x.to, c.outPoint)
                guard b - a > (x.to - x.from) * 0.5 else { continue }
                said.append(CaptionWord(text: x.text, start: start + r.local(atSource: a), end: start + r.local(atSource: b)))
            }
        }
        // a voice on a track of its own, and clips over the first track
        let A = canvas.aspect, muted = Set(audio.filter { $0.isOff || $0.volume <= 0.001 || $0.reverse != nil }.map(\.id))
        for o in overlays where o.kind.isVideo && !o.isOff && o.volume > 0.001 && only?.contains(o.id) ?? true {
            guard let c = o.asClip(canvas: A), c.reversed == nil, let w = words[c.mediaFile] else { continue }
            let r = c.retime
            hear(w, c.inPoint, c.outPoint) { o.start + r.local(atSource: $0) }
        }
        for a in audio where !muted.contains(a.id) && only?.contains(a.id) ?? true {
            guard let w = words[a.file] else { continue }
            hear(w, a.inPoint, a.inPoint + a.duration * a.speed) { a.start + ($0 - a.inPoint) / a.speed }
        }
        /// (the same thing heard twice at once is one voice)
        func hear(_ w: [Spoken.Word], _ from: Double, _ to: Double, _ at: (Double) -> Double) {
            let there = said
            for x in w {
                let a = max(x.from, from), b = min(x.to, to)
                guard b - a > (x.to - x.from) * 0.5 else { continue }
                let n = CaptionWord(text: x.text, start: at(a), end: at(b))
                if !there.contains(where: { abs($0.start - n.start) < 0.1 && $0.text == n.text }) { said.append(n) }
            }
        }
        said.sort { $0.start < $1.start }
        return (said, cuts)
    }

    /// Stretches of the timeline in seconds of the footage that plays there: of a podcast in one of its recordings.
    func stretches(_ list: [ClosedRange<Double>]) -> [EditCommand.Bit] {
        if isRigged, let rig, let ear = rig.parts.first(where: { $0.heard && $0.at != nil }) ?? rig.parts.first(where: { $0.at != nil }) {
            var out: [EditCommand.Bit] = [], k = 0
            let spans = rigSpans
            for r in list.sorted(by: { $0.lowerBound < $1.lowerBound }) {
                while k < spans.count, spans[k].to <= r.lowerBound { k += 1 }
                var j = k
                while j < spans.count, spans[j].from < r.upperBound {
                    let s = spans[j], a = max(r.lowerBound, s.from), b = min(r.upperBound, s.to)
                    if b - a > Self.rigMin { out.append(.init(media: ear.file, from: ear.own(s.clock + a - s.from), to: ear.own(s.clock + b - s.from))) }
                    j += 1
                }
            }
            return out
        }
        var out: [EditCommand.Bit] = []
        let here = Array(zip(clips, clipStarts))
        for r in list {
            for (c, start) in here where !c.isGap && !c.still && c.reversed == nil && start < r.upperBound && start + c.duration > r.lowerBound {
                let a = max(r.lowerBound, start) - start, b = min(r.upperBound, start + c.duration) - start
                guard b - a >= EditCommand.shortest else { continue }
                out.append(.init(media: c.mediaFile, from: c.retime.source(atLocal: a), to: c.retime.source(atLocal: b)))
            }
        }
        return out
    }

    /// A silent shot over whatever plays there.
    mutating func put(_ s: EditCommand.Shot) throws {
        guard !overlays.contains(where: { $0.id == s.new }) else { throw EditError("this shot is there already") }
        for v in [s.from, s.to, s.length, s.at] where !v.isFinite { throw EditError("a time is not a number") }
        guard s.from >= -1e-6, s.to <= s.length + 1e-6, s.to - s.from >= 0.3 - 1e-9 else { throw EditError("the footage runs from 0 to \(s.length.short), and a shot over the talk has to be at least 0.3 s long") }
        let k = try clipAt(s.clip), on = clips[k]
        guard s.at >= on.inPoint - 0.001, s.at < on.outPoint else { throw EditError("the clip plays \(on.inPoint.short) to \(on.outPoint.short), not \(s.at.short)") }
        let start = clipStarts[k] + on.retime.local(atSource: s.at)
        var c = Clip(mediaFile: s.media, sourceDuration: s.length)
        c.motionBlurOn = false
        if let l = s.like { (c.aspect, c.still, c.fill, c.filter) = (l.aspect, l.still, l.fill, l.filter.map { LookFilter(id: $0) }); c.log = LogCurve.of(c.filter, file: nil) }
        c.id = s.new
        c.inPoint = max(0, s.from)
        c.outPoint = min(s.to, s.length)
        c.volume = 0
        // the video doesn't get longer by it
        guard duration - start >= 0.3 else { throw EditError("the video ends there") }
        c.outPoint = min(c.outPoint, c.inPoint + duration - start)
        bring([c], at: start, lane: freeLane(start...(start + c.duration)), insert: false)
        sortIn([s.new])
    }
}
