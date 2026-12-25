import Foundation

/// The project in words: short, exact, the same for every model, readable for a person in a terminal.
struct DocText {
    let doc: ProjectDoc

    func words(_ media: String, _ from: Double, _ to: Double, most: Int = 14) -> String {
        guard let s = doc.spoken.first(where: { $0.media == media }), !s.words.isEmpty else { return "" }
        let w = s.words.enumerated().filter { $0.element.to > from + 0.02 && $0.element.from < to - 0.02 }
        guard let a = w.first, let b = w.last else { return " (no words)" }
        let t = w.map(\.element.text)
        return " w\(a.offset + 1)-\(b.offset + 1) \"" + (t.count > most ? t.prefix(most / 2).joined(separator: " ") + " ... " + t.suffix(most / 2 - 1).joined(separator: " ") : t.joined(separator: " ")) + "\""
    }

    func timeline(_ p: Project, captions: Bool = false) -> String {
        if p.isRigged { return podcast(p, captions: captions) }
        let starts = p.clipStarts
        var out = ["\(p.canvas.label), \(p.duration.short) s, \(p.clips.count) clips. Clip, place on the timeline, footage and the part of it used, words:"]
        for (c, s) in zip(p.clips, starts) {
            if c.isGap { out.append("\(doc.name(c.id)) \(s.short)-\((s + c.duration).short) EMPTY, black and silent (delete closes it)"); continue }
            let src = doc.spoken.first { $0.media == c.mediaFile }?.name ?? c.mediaFile
            var l = "\(doc.name(c.id)) \(s.short)-\((s + c.duration).short) \(src) \(c.inPoint.short)-\(c.outPoint.short)"
            if c.hasCurve { l += " speed curve" } else if c.speed != 1 { l += " speed \(c.speed.short)" }
            if c.volume < 0.001 { l += " MUTED" } else if c.volume != 1 { l += " volume \(c.volume.short)" }
            if c.isOff { l += " OFF" }
            if c.still { l += " picture" }
            if let t = c.cut, t.kind != .none || t.style != nil { l += " transition \(t.style?.kind.rawValue ?? t.kind.rawValue)" }
            if let f = c.filter { l += " filter \(f.id)\(f.strength < 1 ? " \(f.strength.short)" : "")" }
            if c.effects != Effects() { l += " adjusted (\(Self.changed(c.effects)))" }
            if let t = c.stabilization { l += " stabilized (\((t.way ?? .auto).rawValue)\(t.way == .subject ? "" : t.gyroNote.map { ", " + $0 } ?? ""))" }
            if let t = c.tracking { l += " follows (\(t.mode.rawValue))" }
            if let r = c.crop, !r.keepsAll { l += " cropped (\(r.kind.rawValue))" }
            if !c.fxs.isEmpty { l += " effects \(c.fxs.map { "\($0.kind)" }.joined(separator: "+"))" }
            l += Self.mixing(c.keyframes.first?.look.opacity ?? c.opacity, moves: Set(c.keyframes.map(\.look.opacity)).count > 1, c.blend)
            if let v = c.speech, v.cleans { l += " voice cleaned" }
            l += Self.fx(c.audioFX, c.speech)
            if c.reversed == nil, c.stack == nil, !c.still { l += words(c.mediaFile, c.inPoint, c.outPoint) }
            out.append(l)
        }
        return (out + rest(p, captions: captions)).joined(separator: "\n")
    }

    /// More cameras and microphones: hundreds of pieces of each say the same, so they are told once.
    private func podcast(_ p: Project, captions: Bool) -> String {
        let rig = p.rig!, lanes = p.rigLanes, spans = p.rigSpans
        func f(_ m: String) -> String { doc.spoken.first { $0.media == m }?.name ?? m }
        var out = ["\(p.canvas.label), \(p.duration.short) s, a podcast: these recordings play the same moments, each on its track. A cut goes through all of them (cut_words and cut with any of them), camera says who is seen:"]
        for x in rig.parts {
            guard let at = x.at else { out.append("\(f(x.file)) \"\(x.name)\" \(x.how == Rig.Part.aside ? "left out by the person" : "not found by its sound, not on the timeline")"); continue }
            let what = x.isMic ? "microphone" : "camera \(x.number)\(x.wide ? ", everybody is in the picture" : x.voice.map { ", on it \(f($0))" } ?? "") on V\(x.number == rig.cameras.first ? 1 : lanes[x.number] ?? x.number)"
            out.append("\(f(x.file)) \"\(x.name)\" \(what), \(x.heard ? "heard" : "silent")")
        }
        let ears = rig.parts.filter { $0.heard && $0.at != nil }
        out.append("What plays, place on the timeline, footage and words:")
        for s in spans.prefix(400) {
            let l = ears.compactMap { e -> String? in
                let a = max(0, e.own(s.clock)), b = min(e.length, e.own(s.clock + s.length))
                return b - a > 0.05 ? "\(f(e.file)) \(a.short)-\(b.short)\(words(e.file, a, b))" : nil
            }
            out.append("\(s.from.short)-\(s.to.short) " + l.joined(separator: " | "))
        }
        if spans.count > 400 { out.append("and \(spans.count - 400) more pieces, words lists what is said in them") }
        let shots = p.rigShots
        if rig.cameras.count > 1 { out.append("cameras: " + shots.prefix(300).map { "\($0.from.short) \($0.camera)" }.joined(separator: ", ") + (shots.count > 300 ? " and \(shots.count - 300) more" : "") + " (second of the timeline, camera from there on)") }
        var q = p
        let mine = Set(rig.parts.filter { $0.at != nil }.map(\.file))
        q.overlays.removeAll { p.rigCamera($0, lanes) != nil }
        q.audio.removeAll { mine.contains($0.file) }
        return (out + rest(q, captions: captions, whole: p)).joined(separator: "\n")
    }

    /// Everything but the main track. `whole`: the project when only a part of it is told here.
    private func rest(_ p: Project, captions: Bool, whole: Project? = nil) -> [String] {
        var out: [String] = []
        let lane = p.overlayLanes, ear = p.soundLanes
        if !p.overlays.isEmpty || !p.audio.isEmpty { out.append(tracks(p, lane, ear)) }
        if p.parts != nil { out.append("parts of the video: " + p.partSpans.map { "\"\($0.part.name)\" \($0.part.start.short)-\($0.end.short) \($0.part.colorName)" }.joined(separator: ", ")) }
        for o in p.overlays.sorted(by: { $0.start < $1.start }) {
            let what: String
            switch o.kind {
            case let .text(t): what = "\(o.tag.map { $0.title ? "title under \(doc.name($0.group))" : "name" } ?? "text") \"\(t.replacingOccurrences(of: "\n", with: " / "))\""
            case .image: what = "picture"
            case .video: what = Self.what(o)
            case .adjustment: what = "adjustment"
            case .sticker: what = Self.what(o)
            }
            var place = ""
            if o.kind.isSticker || o.loop != nil || o.kind.mediaFile.map(Clip.isClear) == true { place = ", size \(o.markSize.short) at x \((o.transform.x + 0.5).short) y \((o.transform.y + 0.5).short)" }
            if case .text = o.kind { place = ", size \(o.style.size.short3)" + (o.keys.isEmpty ? " at x \((o.transform.x + 0.5).short) y \((o.transform.y + 0.5).short)" : ", moves") }
            if let a = o.area { place += ", works \(a.invert ? "outside of" : "only on") \(a.shape.rawValue)" + (a.shape.drawn ? " x \((o.transform.x + 0.5).short) y \((o.transform.y + 0.5).short) w \((o.transform.scale * o.transform.stretchX).short) h \((o.transform.scale * o.transform.stretchY).short)" : "") }
            if o.pin != nil { place += ", sticks to a place of the video" }
            if let t = o.clip?.clip.tracking { place += ", follows (\(t.mode.rawValue))" }
            out.append("\(doc.name(o.id)) \(o.start.short)-\(o.end.short) \(what)\(place)\(Self.mixing(o.keys.first?.opacity ?? o.opacity, moves: Set(o.keys.map(\.opacity)).count > 1, o.blend)) on \(Project.name(lane[o.id] ?? 2))")
        }
        out += doc.stackLines(p)
        for a in p.audio { out.append("\(doc.name(a.id)) \(a.start.short)-\(a.end.short) sound \(doc.spoken.first { $0.media == a.file }?.name ?? "") \"\(a.name)\" from \(a.inPoint.short) volume \(a.volume.short) on \(Project.name(ear[a.id] ?? 1, sound: true))\(a.beatsOn == true ? ", beats marked" : "")\(Self.fx(a.audioFX, a.speech))") }
        if let t = p.tempo { out.append("grid of the project: \(ProjectTempo.written(t.bpm)) BPM, \(t.beatsPerBar) beats in a bar, a bar begins at \(t.offset.short)\(t.on ? "" : " (switched off)")") }
        if let m = p.autoMix {
            let behind = m.sources.filter { $0.isClip && $0.category == .effects }.map { doc.name($0.id) }
            let some = m.part == nil ? "" : ", only a part of the video: \(p.mixed(by: m).map { doc.name($0.id) }.joined(separator: ", "))"
            out.append("mixed for \(m.settings.target.rawValue)\(some)\(m.ducks.first.map { ", music \($0.depthDB.short) dB lower under speech" } ?? "")\(behind.isEmpty ? "" : ", in the background \(behind.joined(separator: ", "))")\((whole ?? p).mixIsOld ? " (the sound changed since)" : "")")
        }
        for (k, t) in p.captionTracks.enumerated() {
            out.append("caption track \(k + 1)\((p.tracks?.names["T\(k + 1)"]).map { " \"\($0)\"" } ?? ""): \(t.language), \(t.cues.count) lines, size \(t.style.size.short3), y \(t.style.y.short), up to \(t.style.lines) rows of \(t.style.maxChars) letters. \" / \" is a new row")
            if captions { for q in t.cues { out.append("\(doc.name(q.id)) \(q.start.short)-\(q.end.short) \"\(q.text.replacingOccurrences(of: "\n", with: " / "))\"") } }
        }
        return out
    }

    /// A GIF of the app or one of the person's own things by the name it is put in with.
    static func what(_ o: Overlay) -> String {
        switch o.kind {
        case let .sticker(id, _): return "gif \(Sticker(id: id).map { GifItem.sticker($0).call } ?? id)"
        case let .video(f, _, _):
            if let d = BomboDance.of(f) { return "gif \(GifItem.dance(d).call)" }
            return OwnThing.load().first { $0.file == f }.map { "\($0.call) \"\($0.name)\"" } ?? "video"
        default: return "picture"
        }
    }

    /// Only what isn't the usual: seen whole, over what is under it.
    private static func mixing(_ opacity: Double, moves: Bool, _ mode: BlendMode?) -> String {
        (moves ? " opacity changes" : opacity < 0.999 ? " opacity \(opacity.short)" : "") + (mode.map { $0 == .normal ? "" : " mixes by \($0.rawValue)" } ?? "")
    }

    /// The tracks as the person sees them: from the top, with the names at their heads.
    private func tracks(_ p: Project, _ lane: [UUID: Int], _ ear: [UUID: Int]) -> String {
        let s = p.sorts(lanes: lane, ear: ear)
        func one(_ n: Int, _ sound: Bool) -> String {
            let id = Project.name(n, sound: sound), name = s.name(n, sound: sound)
            let on = [(Project.Switch.hidden, "hidden"), (.silent, "muted"), (.alone, "solo"), (.locked, "locked")].filter { p.isOn($0.0, id) }.map(\.1)
            return id + " \"\(name)\"" + (s.kind(n, sound: sound) == nil && s.most[id] != nil ? " (different things)" : "") + (on.isEmpty ? "" : " " + on.joined(separator: " "))
        }
        let up = Set(lane.values).union([1]).sorted(by: >).map { one($0, false) }, down = Set(ear.values).sorted().map { one($0, true) }
        return "tracks from the top, with the names the person sees: " + (up + down).joined(separator: ", ")
    }

    /// Only what differs from an untouched picture, by the names "adjust" takes.
    static func changed(_ e: Effects) -> String {
        func values(_ e: Effects) -> [String: NSObject] { (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(e))) as? [String: NSObject] ?? [:] }
        let was = values(Effects()), names = ["bloom": "glow", "bloomSize": "glow_size", "bloomThreshold": "glow_threshold"]
        return values(e).filter { was[$0.key] != $0.value && $0.key != "math" }.sorted { $0.key < $1.key }.map { k, v in (names[k] ?? k) + ((v as? NSNumber).map { " " + $0.doubleValue.short } ?? "") }.joined(separator: ", ")
    }

    func who(_ w: Who) -> String {
        switch w {
        case .person: "the person"
        case let .model(m): m
        case .elsewhere: "another device"
        }
    }

    func touched(_ t: Set<Touch>) -> String {
        let list = t.compactMap { x -> String? in
            switch x {
            case let .clip(id, part): doc.names[id].map { "\($0) \(part.rawValue)" }
            case let .footage(m, a, b): doc.spoken.first { $0.media == m }.map { "\($0.name) \(a.short)-\(b.short)" }
            case let .line(id), let .layer(id), let .sound(id): doc.names[id]
            case .project: "project settings"
            }
        }.sorted()
        return list.prefix(12).joined(separator: ", ") + (list.count > 12 ? " and \(list.count - 12) more" : "")
    }

    /// Footage that was put into another folder or named, and folders.
    private func tidied(_ t: Set<String>) -> String {
        let list = t.compactMap { x in doc.spoken.first { $0.media == x }?.name ?? doc.shelf.folders.first { $0.id.uuidString == x }.map { "folder \($0.name)" } }.sorted()
        return "in the list of footage: " + (list.isEmpty ? "folders" : list.prefix(20).joined(separator: ", ") + (list.count > 20 ? " and \(list.count - 20) more" : ""))
    }

    /// Which timeline this is, when there are more: "timeline "Short" (others: "Horizontal"), ".
    var row: String {
        guard doc.project.hasMoreTimelines else { return "" }
        return "timeline \"\(doc.project.timelineName)\" (the others: \(doc.project.tabs.filter { $0.id != doc.timeline }.map { "\"\($0.name)\"" }.joined(separator: ", "))), "
    }
    /// "on the timeline "Short", ".
    var place: String { doc.project.hasMoreTimelines ? "on the timeline \"\(doc.project.timelineName)\", " : "" }

    /// All of them, a line for each.
    func timelines(open: UUID? = nil) -> String {
        doc.project.tabs.enumerated().map { k, t in
            let v = doc.project.holding(t.id) ?? doc.project
            var l = "\(k + 1). \"\(t.name)\" \(v.canvas.label), \(v.duration.short) s, \(v.clips.filter { !$0.isGap }.count) clips"
            if let z = v.videoSize?.said { l += ", made in \(z)" }
            if t.id == doc.timeline { l += ", you work on this one" }
            if t.id == open { l += ", the person has it open" }
            if k == 0 { l += ", the one a phone shows" }
            return l
        }.joined(separator: "\n")
    }

    func log(since: Int) -> String {
        let l = doc.log.filter { $0.rev > since }
        func place(_ x: ProjectDoc.LogLine) -> String { doc.project.hasMoreTimelines ? doc.project.tab(x.on ?? doc.project.id).map { " on \"\($0.name)\"" } ?? " on a timeline that is gone" : "" }
        return l.isEmpty ? "nothing changed" : l.map { "revision \($0.rev), \(who($0.who))\(place($0)): \($0.what)\($0.undone ? " (taken back)" : "") [\([touched($0.touches), $0.tidied.map(tidied) ?? ""].filter { !$0.isEmpty }.joined(separator: ", "))]" }.joined(separator: "\n")
    }

    var versions: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return doc.versions.isEmpty ? "no versions yet" : doc.versions.map { "\($0.id)  \(f.string(from: $0.at))  revision \($0.rev)  \($0.name)" }.joined(separator: "\n")
    }

    func edit(_ e: ProjectDoc.Edit) -> String {
        "\(e.id) \(e.state.rawValue): \(describe(e.command)) (\(e.why))" + (e.with.isEmpty ? "" : " with \(e.with.joined(separator: ", "))") + (e.open && e.problem != nil ? " PROBLEM: \(e.problem!)" : "")
    }

    func proposal(_ p: ProjectDoc.Proposal) -> String {
        "\(p.id) \"\(p.title)\" by \(who(p.by)), made at revision \(p.base)\n" + p.edits.map { "  " + edit($0) }.joined(separator: "\n")
    }

    func describe(_ c: EditCommand) -> String {
        func n(_ id: UUID) -> String { doc.name(id) }
        func f(_ m: String) -> String { doc.spoken.first { $0.media == m }?.name ?? m }
        switch c {
        case let .cut(m, a, b): return "cut \(f(m)) \(a.short)-\(b.short)\(words(m, a, b))"
        case let .split(id, at, new): return "split \(n(id)) at \(at.short), the second part is \(n(new))"
        case let .trim(id, side, to): return "\(side.rawValue) of \(n(id)) to \(to.short)"
        case let .delete(id): return "delete \(n(id))"
        case let .move(id, after): return "move \(n(id)) \(after.map { "after \(n($0))" } ?? "to the start")"
        case let .insert(m, a, b, _, after, new, _): return "insert \(f(m)) \(a.short)-\(b.short)\(words(m, a, b)) \(after.map { "after \(n($0))" } ?? "at the start") as \(n(new))"
        case let .volume(id, v): return "volume of \(n(id)) to \(v.short)"
        case let .speed(id, v): return "speed of \(n(id)) to \(v.short)"
        case let .off(id, v): return "\(n(id)) \(v ? "off" : "on")"
        case let .caption(id, t): return "caption \(n(id)) to \"\(t.replacingOccurrences(of: "\n", with: " / "))\""
        case let .deleteCaption(id): return "delete caption \(n(id))"
        case let .addText(new, t, id, at, l): return "text \(n(new)) \"\(t)\" at \(at.short) of \(n(id)) for \(l.short) s"
        case let .addPicture(o, id, at): return "\(DocText.what(o)) \(n(o.id)) over the picture at \(at.short) of \(n(id)) for \(o.duration.short) s"
        case let .deleteLayer(id): return "delete layer \(n(id))"
        case let .lowerThird(t): return "name \(n(t.new)) \"\(t.name)\(t.title.isEmpty ? "" : " / \(t.title)")\" at \(t.at.short) of \(n(t.clip)) for \(t.length.short) s"
        case .nameStyle: return "the look of all names"
        case let .parts(l): return l.isEmpty ? "no parts of the video" : "parts of the video: " + l.map { "\"\($0.name)\" from \($0.at.short) of \(n($0.clip))" }.joined(separator: ", ")
        case .tidy: return "sort everything into tracks by what it is, the picture and the sound stay the same"
        case let .range(id, a, b): return "\(n(id)) plays \(a.short)-\(b.short)"
        case let .layer(new, over): return "adjustment layer \(n(new)) from \(over.from.short) of \(n(over.first)) to \(over.to.short) of \(n(over.last))"
        case let .filter(id, f): return "filter of \(n(id)): \(f?.id ?? "none")"
        case let .adjust(id, _): return "adjust \(n(id))"
        case let .effects(id, l): return "effects of \(n(id)): \(l.isEmpty ? "none" : l.map { "\($0.kind)" }.joined(separator: ", "))"
        case let .frame(id, fill, t): return "\(n(id)) \(fill ? "fills" : "fits in") the picture, zoom \(t.scale.short)"
        case let .moves(id, a): return "\(n(id)) comes \(a.inAnim.rawValue) and goes \(a.outAnim.rawValue)"
        case let .stack(_, of): return "holds \(of.map(n).joined(separator: ", ")) together as a Stack"
        case let .unstack(id): return "takes the Stack \(n(id)) apart"
        case let .stackLook(id, _): return "changes the look or the speed of the whole Stack \(n(id))"
        case let .composite(id, see, mode): return "\(n(id)) mixes \(mode == .normal ? "normally" : "by \(mode.rawValue)")" + (see.map { ", opacity \($0.short)" } ?? "")
        case let .track(id, t): return t == nil ? "\(n(id)) follows nothing" : "\(n(id)) follows what was marked in it, \(t!.mode.rawValue)"
        case let .steady(id, t): return "\(n(id)) \(t == nil ? "shakes as it was filmed" : "is stabilized, \(t!.steady.way.rawValue)")"
        case let .stick(id, t): return "\(n(id)) \(t == nil ? "lets go of the video" : "sticks to a place of the video")"
        case let .area(id, a, _): return "\(n(id)) works \(a.map { ($0.invert ? "outside of " : "only on ") + $0.shape.rawValue } ?? "on the whole picture")"
        case let .crop(id, c): return "\(n(id)) \(c == nil ? "isn't cropped" : "is cropped to a \(c!.kind.rawValue)")"
        case let .transition(id, t): return "transition into \(n(id)): \(t.map { $0.style?.kind.rawValue ?? $0.kind.rawValue } ?? "none")"
        case let .audioFX(id, c, t): return "sound of \(n(id)):" + (c.isEmpty && t == nil ? " no effects" : Self.fx(c, t.map { var f = SpeechFX(); f.autotune = $0; return f }))
        case let .voice(id, v): return "voice of \(n(id)): \(v == nil ? "as recorded" : "cleaned")"
        case let .fades(id, a, b): return "sound of \(n(id)) fades \(a.short) in, \(b.short) out"
        case let .addSound(a, id, at): return "\(n(a.id)) \"\(a.name)\" from \(a.inPoint.short) at \(at.short) of \(n(id))"
        case let .moveSound(id, c, at): return "\(n(id)) begins at \(at.short) of \(n(c))"
        case let .sound(id, s): return "\(n(id)) from \(s.from.short) for \(s.length.short) s, volume \(s.volume.short)"
        case let .deleteSound(id): return "delete sound \(n(id))"
        case let .captions(p): return "captions (\(p.language))" + (p.part.map { " from \($0.from.short) of \(n($0.first)) to \($0.to.short) of \(n($0.last))" } ?? "")
        case let .captionStyle(t, _, _): return "style of caption track \(t + 1)"
        case let .captionTrack(c, at): return "captions in \(c.language)" + (at.map { " instead of track \($0 + 1)" } ?? " on a track of their own")
        case let .deleteCaptionTrack(k): return "delete caption track \(k + 1)"
        case let .textStyle(id, _): return "style of \(n(id))"
        case let .placeText(id, x, y): return "\(n(id)) at x \(x.short), y \(y.short)"
        case let .cameras(p, _, _): return "line up by the sound: " + p.map { $0.at == nil ? "\(f($0.file)) not found" : "\(f($0.file)) \($0.isMic ? "microphone" : "camera") \($0.number)" }.joined(separator: ", ")
        case let .show(m, l): return "cameras: " + l.prefix(8).map { "\($0.camera) at \(f(m)) \($0.from.short)-\($0.to.short)" }.joined(separator: ", ") + (l.count > 8 ? " and \(l.count - 8) more" : "")
        case let .hear(m, on): return "\(f(m)) \(on ? "is heard" : "is muted")"
        case let .onCamera(k, v, wide): return "on camera \(k): \(wide ? "everybody" : v.map { m in doc.spoken.first { $0.media == m }?.name ?? m } ?? "nobody in particular")"
        case let .kind(k): return "this is a \(k)"
        case let .clean(l): return "take out \(l.count) stretches of the talk, \(l.reduce(0) { $0 + $1.to - $1.from }.short) s together"
        case let .over(x): return "\(f(x.media)) \(x.from.short)-\(x.to.short) silent over the talk at \(x.at.short) of \(n(x.clip)) as \(n(x.new))"
        case let .mix(m): return "mix for \(m.settings.target.rawValue)" + (m.only.map { " of \($0.map(n).sorted().joined(separator: ", "))" } ?? "")
        case let .canvas(c): return "canvas \(c.label)"
        case let .size(side, fps): return "made in \(side.map { "\($0)p" } ?? "the usual size"), \(fps.map { "\(VideoSize.rate($0)) fps" } ?? "fps of the footage")"
        case let .tempo(t): return t.map { "grid of \(ProjectTempo.written($0.bpm)) BPM\($0.on ? "" : " (off)")" } ?? "no grid of beats"
        case let .beats(id, note): return note == nil ? "no beat marks on \(n(id))" : "beat marks on \(n(id))"
        }
    }
}

extension DocText {
    /// The effects on a sound, for a line of the timeline.
    static func fx(_ chain: [AudioFXItem]?, _ speech: SpeechFX?) -> String {
        let all = (speech?.autotune != nil ? ["autotune"] : []) + (chain ?? []).known.map { "\($0.name) \($0.a.short)" }
        return all.isEmpty ? "" : " audio effects " + all.joined(separator: ", ")
    }
}
