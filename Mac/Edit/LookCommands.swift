import Foundation

extension Project {
    /// The commands for the look, the sound and the captions. False: it is one of the others.
    mutating func changeLook(_ command: EditCommand) throws -> Bool {
        func between(_ v: Double, _ a: Double, _ b: Double, _ name: String) throws {
            guard v.isFinite, v >= a - 1e-9, v <= b + 1e-9 else { throw EditError("\(name) goes from \(a.short) to \(b.short)") }
        }
        switch command {
        case let .range(id, from, to):
            let i = try clipAt(id)
            guard !clips[i].hasCurve else { throw EditError("this clip has a speed curve, trims of those are not in yet") }
            try between(from, 0, clips[i].sourceDuration, "the footage"); try between(to, 0, clips[i].sourceDuration, "the footage")
            guard to - from >= 0.1 - 1e-9 else { throw EditError("the clip would be shorter than 0.1 s, delete it instead") }
            (clips[i].inPoint, clips[i].outPoint) = (max(0, from), min(to, clips[i].sourceDuration))

        case let .layer(new, over):
            guard !overlays.contains(where: { $0.id == new }) else { throw EditError("this layer is already there") }
            coat(try stretch(over), new: new, but: Set(overlays.map(\.id)))

        case let .filter(id, f):
            if let f { try between(f.strength, 0, 1, "strength") }
            if let k = coatAt(id) { overlays[k].filter = f } else if !upper(id, { $0.filter = f }) { clips[try clipAt(id)].filter = f }

        case let .adjust(id, e):
            if let k = coatAt(id) { overlays[k].effects = e; break }
            if upper(id, { c in c.effects = e; for k in c.keyframes.indices { c.keyframes[k].look.effects = e } }) { break }
            let i = try clipAt(id)
            clips[i].effects = e
            for k in clips[i].keyframes.indices { clips[i].keyframes[k].look.effects = e }

        case let .effects(id, list):
            guard Set(list.map(\.kind)).count == list.count else { throw EditError("a clip has each effect once") }
            if let k = coatAt(id) { overlays[k].fxs = list } else if !upper(id, { $0.fxs = list }) { clips[try clipAt(id)].fxs = list }

        case let .frame(id, fill, t):
            let i = try clipAt(id)
            try between(t.scale, 0.05, 20, "the zoom"); try between(t.x, -5, 5, "x"); try between(t.y, -5, 5, "y")
            clips[i].fill = fill
            clips[i].transform = t
            for k in clips[i].keyframes.indices { clips[i].keyframes[k].look.transform = t }

        case let .composite(id, see, mode):
            if let see { try between(see, 0, 1, "opacity") }
            if let k = overlays.firstIndex(where: { $0.id == id }) {
                if let see { overlays[k].opacity = see; for n in overlays[k].keys.indices { overlays[k].keys[n].opacity = see } }
                guard !overlays[k].isAdjustment else {
                    if mode != .normal { throw EditError("an adjustment layer has no picture of its own to mix, only an opacity") }
                    break
                }
                overlays[k].blend = mode
                break
            }
            let i = try clipAt(id)
            if let see { clips[i].opacity = see; for k in clips[i].keyframes.indices { clips[i].keyframes[k].look.opacity = see } }
            clips[i].blend = mode == .normal ? nil : mode

        case let .moves(id, a):
            try between(a.inDur, 0.05, 10, "how long it comes"); try between(a.outDur, 0.05, 10, "how long it goes")
            if let s = stacks.firstIndex(where: { $0.id == id }) { stacks[s].anim = a; break }
            guard let k = overlays.firstIndex(where: { $0.id == id }) else { clips[try clipAt(id)].anim = a; break }
            if overlays[k].isAdjustment { overlays[k].anim = a.fadesOnly; break }
            if overlays[k].clip != nil { editClips([id]) { $0.anim = a } } else { overlays[k].anim = a }

        case let .transition(id, cut):
            let i = try clipAt(id)
            if let cut {
                guard i > 0 else { throw EditError("the first clip has nothing before it, so no transition") }
                try between(cut.duration, 0.05, 3, "a transition")
            }
            clips[i].cut = cut

        case let .voice(id, fx):
            let i = try clipAt(id)
            guard fx == nil || !clips[i].still else { throw EditError("a picture has no voice") }
            if let fx { try between(fx.denoise, 0, 1, "clean"); try between(fx.restore, 0, 1, "restore") }
            clips[i].speech = fx?.isActive == true ? fx : nil

        case let .fades(id, a, b):
            try between(a, 0, Fade.most, "a fade"); try between(b, 0, Fade.most, "a fade")
            let i = try clipAt(id)
            (clips[i].fadeIn, clips[i].fadeOut) = (a, b)

        case let .addSound(item, clip, at):
            guard !audio.contains(where: { $0.id == item.id }) else { throw EditError("this sound is already there") }
            var a = item
            a.start = try moment(clip, at)
            audio.append(a)
            sortIn([a.id])
            try settle(audio.count - 1, EditCommand.SoundSet(from: a.inPoint, length: a.duration, volume: a.volume, fadeIn: a.fadeIn ?? 0, fadeOut: a.fadeOut ?? 0))

        case let .moveSound(id, clip, at): audio[try soundAt(id)].start = try moment(clip, at)
        case let .sound(id, s): try settle(try soundAt(id), s)
        case let .deleteSound(id): audio.remove(at: try soundAt(id))

        case let .captions(plan) where plan.part != nil:
            // only a stretch: whole lines are made again, all the others stay as they are
            let r = try stretch(plan.part!), old = captionTracks.first, made = plan.track(for: self)
            var c = old ?? Captions(language: plan.language, words: [], cues: [], style: plan.style, templateID: plan.template)
            guard !c.renew(made.words, in: [c.whole(r)], cuts: (made.cuts ?? []).filter { r.contains($0) }, seed: plan.seed).isEmpty else { throw EditError("nothing is said in this part, so there is nothing to caption") }
            if captionTracks.isEmpty { captionTracks = [c] } else { captionTracks[0] = c }
            activeCaption = 0

        case let .captions(plan):
            // only some clips: the lines of the others stay, and the new ones look like them
            let spans = plan.clips.map { places(of: $0).map { ($0.lowerBound, $0.upperBound) } } ?? [(0, .infinity)]
            func stays(_ a: Double, _ b: Double) -> Bool { !spans.contains { (a + b) / 2 >= $0.0 && (a + b) / 2 < $0.1 } }
            let old = captionTracks.first, kept = old?.cues.filter { stays($0.start, $0.end) } ?? []
            var plan = plan
            if !kept.isEmpty, let old { (plan.style, plan.template) = (old.style, old.templateID) }
            var made = plan.track(for: self)
            guard !made.cues.isEmpty else { throw EditError("nothing is said in these clips, so there is nothing to caption") }
            made.disabled = old?.disabled
            if !kept.isEmpty, let old {
                let (words, cues, cuts) = (made.words, made.cues, made.cuts ?? [])
                made = old
                made.words = (old.words.filter { stays($0.start, $0.end) } + words).sorted { $0.start < $1.start }
                made.cues = (kept + cues).sorted { $0.start < $1.start }
                made.cuts = Set((old.cuts ?? []) + cuts).sorted()
            }
            if captionTracks.isEmpty { captionTracks = [made] } else { captionTracks[0] = made }
            activeCaption = 0

        case let .captionStyle(track, style, template):
            guard captionTracks.indices.contains(track) else { throw EditError(captionTracks.isEmpty ? "there are no captions yet" : "there are caption tracks 1 to \(captionTracks.count)") }
            // the lines are cut anew only when the style asks for other lines
            let old = captionTracks[track].style, ids = captionTracks[track].cues.map(\.id)
            captionTracks[track].style = style
            captionTracks[track].templateID = template
            // (behind the person: the clips need to know where the person is)
            if old.behindSubject != style.behindSubject { wordsBehind(track, style.behindSubject) }
            if (old.lines, old.maxChars, old.punctuation, old.naturalBreaks) != (style.lines, style.maxChars, style.punctuation, style.naturalBreaks), !captionTracks[track].words.isEmpty {
                captionTracks[track].recut()
                for k in captionTracks[track].cues.indices { captionTracks[track].cues[k].id = UUID.made(from: ids.first?.uuidString ?? "", "recut", String(k)) }
            }

        case let .captionTrack(c, at):
            guard !c.cues.isEmpty else { throw EditError("these captions have no lines") }
            guard at == nil || captionTracks.indices.contains(at!) else { throw EditError("there are caption tracks 1 to \(captionTracks.count)") }
            guard !captionTracks.contains(where: { $0.cues.first?.id == c.cues[0].id }) else { throw EditError("these captions are already there") }
            lay(c, at: at)

        case let .deleteCaptionTrack(k):
            guard captionTracks.indices.contains(k) else { throw EditError(captionTracks.isEmpty ? "there are no captions" : "there are caption tracks 1 to \(captionTracks.count)") }
            captionTracks.remove(at: k)
            activeCaption = max(0, min(activeCaption, captionTracks.count - 1))

        case let .textStyle(id, style):
            guard let k = overlays.firstIndex(where: { $0.id == id }) else { throw EditError("the layer is not there any more") }
            guard case .text = overlays[k].kind else { throw EditError("this layer is not a text") }
            overlays[k].style = style

        case let .placeText(id, x, y):
            guard let k = overlays.firstIndex(where: { $0.id == id }) else { throw EditError("the layer is not there any more") }
            guard case .text = overlays[k].kind else { throw EditError("this layer is not a text") }
            guard overlays[k].keys.isEmpty else { throw EditError("this text moves by keyframes, those stay as they are") }
            try between(x, 0, 1, "x"); try between(y, 0, 1, "y")
            (overlays[k].transform.x, overlays[k].transform.y) = (x - 0.5, y - 0.5)

        case let .mix(state): mix(state)
        case let .tempo(t):
            if let t { try between(t.bpm, ProjectTempo.range.lowerBound, ProjectTempo.range.upperBound, "bpm") }
            tempo = t
        case let .audioFX(id, chain, tune):
            for f in chain where f.kind != nil { try between(f.amount, 0, 1, "amount"); try between(f.second, 0, 1, "second") }
            func tuned(_ s: SpeechFX?) -> SpeechFX? { var f = s ?? SpeechFX(); f.autotune = tune; return f.isActive ? f : nil }
            let list = chain.isEmpty ? nil : chain
            if let k = audio.firstIndex(where: { $0.id == id }) { (audio[k].audioFX, audio[k].speech) = (list, tuned(audio[k].speech)); break }
            if let k = overlays.firstIndex(where: { $0.id == id }) {
                guard overlays[k].kind.isVideo else { throw EditError("only a video has a sound") }
                if var c = overlays[k].asClip(canvas: canvas.aspect) {
                    (c.audioFX, c.speech) = (list, tuned(c.speech))
                    overlays[k] = .of(c, at: overlays[k].start, canvas: canvas.aspect, was: overlays[k])
                } else { (overlays[k].audioFX, overlays[k].speech) = (list, tuned(overlays[k].speech)) }
                break
            }
            let i = try clipAt(id)
            guard !clips[i].still else { throw EditError("a picture has no sound") }
            (clips[i].audioFX, clips[i].speech) = (list, tuned(clips[i].speech))
        case let .beats(id, note):
            let k = try soundAt(id)
            guard note.map(BeatGrid.notes.contains) ?? true else { throw EditError("marks are 1, 2, 4, 8 or 16") }
            (audio[k].beatsOn, audio[k].beatNote) = (note == nil ? nil : true, note == 4 ? nil : note)
        case let .canvas(c):
            guard c.ratioW > 0, c.ratioH > 0 else { throw EditError("the shape has to be like 9:16") }
            // (names keep their edge and their look in the new shape)
            let dress = nameDress
            canvas = c
            if let dress { dressNames(dress) }
        case let .size(side, fps):
            guard side.map({ VideoSize.sides.contains($0) }) ?? true else { throw EditError("the size is \(VideoSize.sides.map { "\($0)p" }.joined(separator: ", ")) or auto") }
            if let fps { try between(fps, 10, 120, "fps") }
            pick(size: side, fps: fps)

        default: return false
        }
        return true
    }

    /// An adjustment layer wears a look like a clip.
    private func coatAt(_ id: UUID) -> Int? { overlays.firstIndex { $0.id == id && $0.isAdjustment } }

    /// A clip on a higher track wears it the same way. False: it isn't one.
    private mutating func upper(_ id: UUID, _ body: (inout Clip) -> Void) -> Bool {
        guard overlays.contains(where: { $0.id == id && $0.asClip(canvas: canvas.aspect) != nil }) else { return false }
        editClips([id], body)
        return true
    }

    private func soundAt(_ id: UUID) throws -> Int {
        guard let i = audio.firstIndex(where: { $0.id == id }) else { throw EditError("the sound is not there any more") }
        return i
    }

    /// This second of a clip's footage on the timeline.
    private func moment(_ clip: UUID, _ at: Double) throws -> Double {
        let i = try clipAt(clip), c = clips[i]
        guard at >= c.inPoint - 0.001, at <= c.outPoint + 0.001 else { throw EditError("the clip plays \(c.span), not \(at.short)") }
        return clipStarts[i] + (at >= c.outPoint - 0.001 ? c.duration : c.retime.local(atSource: at))
    }

    private mutating func settle(_ k: Int, _ s: EditCommand.SoundSet) throws {
        let a = audio[k]
        guard s.volume.isFinite, s.volume >= 0, s.volume <= 4 else { throw EditError("the volume goes from 0 (silent) through 1 (as recorded) to 4") }
        guard s.from >= -1e-6, s.length >= 0.1, s.from + s.length * a.speed <= a.sourceDuration + 0.02 else {
            throw EditError("\"\(a.name)\" is \(a.sourceDuration.short) s long, it can't play \(s.length.short) s from \(s.from.short)")
        }
        guard s.fadeIn >= 0, s.fadeOut >= 0, s.fadeIn <= 30, s.fadeOut <= 30 else { throw EditError("a fade is 0 to 30 s long") }
        audio[k].inPoint = max(0, s.from)
        audio[k].duration = s.length
        audio[k].volume = s.volume
        audio[k].fadeIn = s.fadeIn > 0 ? s.fadeIn : nil
        audio[k].fadeOut = s.fadeOut > 0 ? s.fadeOut : nil
    }

    /// Volumes and ducks from what was measured. Muted sounds stay muted.
    private mutating func mix(_ state: AutoMixState) {
        var st = state
        // only a part: what was mixed before stays, the new levels fit in among it
        if let only = st.only {
            let there = Set(clips.map(\.id) + audio.map(\.id) + ears.map(\.id))
            if let old = autoMix { st.sources = old.sources.filter { !only.contains($0.id) && there.contains($0.id) } + st.sources }
            st.only = nil
        }
        var volumes = AutoMixPlan.volumes(st.sources, st.settings)
        // Music that mostly plays alone is the main thing there: as loud as the voice, and deeper under it when someone
        // talks (the plan for the phone keeps it 4 dB lower all the time).
        for s in st.sources where !s.isClip && s.category == .music {
            let under = AutoMixPlan.ducks(st.sources, st.settings).first { $0.audioID == s.id }?.spans.reduce(0) { $0 + $1.end - $1.start } ?? 0
            if under < (s.span.end - s.span.start) * 0.6, let v = volumes[s.id] { volumes[s.id] = v * pow(10, 4 / 20) }
        }
        let top = volumes.values.max() ?? 1
        if top > 1 { volumes = volumes.mapValues { $0 / top } }
        let mine = volumes.filter { state.only?.contains($0.key) ?? true }
        if st.part != nil { volumes = asLoud(mine, st.sources) } else { volumes = mine }
        for (id, v) in volumes {
            if let i = clips.firstIndex(where: { $0.id == id }), clips[i].volume > 0.001 { clips[i].volume = v }
            if let i = audio.firstIndex(where: { $0.id == id }), audio[i].volume > 0.001 { audio[i].volume = v }
        }
        level(ears: volumes)
        st.ducks = AutoMixPlan.ducks(st.sources, st.settings)
        autoMix = st
    }

    /// A mix of a part has no loudness of the whole video to reach: its voices get even around the loudness they had, so
    /// the part doesn't come out quieter than what is next to it.
    private func asLoud(_ new: [UUID: Double], _ sources: [AutoMixSource]) -> [UUID: Double] {
        let mics = Dictionary(ears.map { ($0.id, $0.pieces[0].volume) }, uniquingKeysWith: { a, _ in a })
        func now(_ id: UUID) -> Double { clips.first { $0.id == id }?.volume ?? audio.first { $0.id == id }?.volume ?? mics[id] ?? 1 }
        let mine = sources.filter { new[$0.id] != nil && now($0.id) > 0.001 }, voices = mine.filter { $0.category == .dialogue }
        var long = 0.0, off = 0.0
        for s in voices.isEmpty ? mine : voices {
            let l = max(0.1, s.span.end - s.span.start)
            long += l
            off += l * 20 * log10(now(s.id) / new[s.id]!)
        }
        guard long > 0, let top = new.values.max(), top > 0 else { return new }
        let k = min(pow(10, off / long / 20), 4 / top)
        return new.mapValues { $0 * k }
    }

    /// The mix was measured on other sounds than those that play now.
    var mixIsOld: Bool {
        guard let m = autoMix else { return false }
        // (cutting doesn't change how loud a microphone is)
        let now = mixed(by: m), was = Dictionary(m.sources.map { ($0.id, $0.span) }, uniquingKeysWith: { a, _ in a })
        let mine = m.part == nil ? ears : ears.filter { was[$0.id] != nil }
        return now.count + mine.count != m.sources.count || !mine.allSatisfy { was[$0.id] != nil } || !now.allSatisfy { i in
            was[i.id].map { abs($0.start - i.timelineStart) < 0.01 && abs($0.end - i.timelineEnd) < 0.01 } ?? false
        }
    }
}

extension EditCommand.CaptionPlan {
    /// The words where they are heard on the timeline, cut into lines.
    func track(for p: Project) -> Captions {
        let (said, cuts) = p.said(words, only: clips)
        var t = Captions(language: language, words: said, cues: CaptionCutter.cues(from: said, style: style, cuts: cuts), style: style, templateID: template, cuts: cuts)
        for k in t.cues.indices {
            t.cues[k].id = UUID.made(from: seed.uuidString, "line", String(k))
            t.cues[k].end = min(t.cues[k].end, p.duration)
        }
        return t
    }
}

/// A saved thing with some of its values changed, from what a model writes: {"bloom": 0.4}. An unknown name is refused
/// with the names there are.
enum Patch {
    static func apply<T: Codable>(_ values: [String: Any], to thing: T, known: [String]? = nil, _ what: String) throws -> T {
        guard var d = try JSONSerialization.jsonObject(with: ProjectCoder.encode(thing)) as? [String: Any] else { throw EditError("\(what) can't be changed") }
        for (k, v) in values {
            guard d[k] != nil || known?.contains(k) == true else { throw EditError("\(what) has no \"\(k)\", only \(Set(d.keys).union(known ?? []).sorted().joined(separator: ", "))") }
            if let new = v as? [String: Any], let old = d[k] as? [String: Any] { d[k] = old.merging(new) { $1 } } else { d[k] = v }
        }
        do { return try ProjectCoder.decode(T.self, from: JSONSerialization.data(withJSONObject: d)) } catch {
            // which one, and what it looks like now
            let was = try? JSONSerialization.jsonObject(with: ProjectCoder.encode(thing)) as? [String: Any]
            let wrong = values.count == 1 ? Array(values.keys) : values.keys.sorted().filter { (try? apply([$0: values[$0]!], to: thing, known: known, what)) == nil }
            func now(_ k: String) -> String {
                guard let v = was?[k], let d = try? JSONSerialization.data(withJSONObject: v, options: [.fragmentsAllowed, .sortedKeys]) else { return "" }
                return ", now it is " + String(decoding: d, as: UTF8.self)
            }
            throw EditError("a value of \(what) is not right: " + (wrong.isEmpty ? values.keys.sorted() : wrong).map { "\"\($0)\"\(now($0))" }.joined(separator: "; "))
        }
    }
}
