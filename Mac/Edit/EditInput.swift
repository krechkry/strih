import AVFoundation
import Foundation

/// Edits as a model writes them: short names, word numbers, seconds in the footage. Turned into `EditCommand`s with
/// real ids at once, so what the person decides about later can't mean something else by then. What has to be measured
/// first (beats, loudness) is measured here, the commands only carry the result.
@MainActor
struct EditInput {
    let doc: ProjectDoc
    /// The project after the edits read so far.
    private(set) var now: Project
    private(set) var steps: [Step] = []
    /// Names the edits give to what they make themselves ("as": "x").
    private(set) var own: [String: UUID] = [:]
    /// What the app did on the way that the author should know.
    var notes: [String] = []

    struct Step {
        /// Which of the edits as written (from 1, 0: the app's own, it keeps the music and the mix in step).
        var edit: Int
        var why: String
        var command: EditCommand
        /// One of many clips the same step is done to: when one can't be done, the others still are.
        var loose = false
    }

    /// What the person has marked with In and Out, by the footage at its ends: earlier edits of a list move it along.
    private let marked: EditCommand.Stretch?
    /// The stretches that were worked on because the person marked them, said once.
    private var told = false

    init(_ doc: ProjectDoc, marked: ClosedRange<Double>? = nil) {
        self.doc = doc
        now = doc.project
        self.marked = Scope.rule(picked: [], marked: marked, in: now).part.flatMap(now.named)
    }

    /// What an edit without names of clips works on. One rule for the window and for a model (see `Scope`): "part" when
    /// it is said, otherwise what the person has marked. nil: everything.
    private mutating func part(_ x: [String: Any]) throws -> ClosedRange<Double>? {
        switch x["part"] {
        case nil:
            guard let m = marked, let r = try? now.stretch(m) else { return nil }
            if !told { notes.append("the person has \(r.lowerBound.short)-\(r.upperBound.short) s of the timeline marked, so edits without names of clips worked only there. \"part\":\"all\" is for the whole video") }
            told = true
            return r
        case let s as String where s == "all": return nil
        case let s as String where s == "marked":
            guard let m = marked else { throw EditError("the person has no part of the timeline marked. \"part\" can also be [from, to] in seconds of the timeline") }
            return try now.stretch(m)
        case let l as [Any]:
            let n = l.compactMap { ($0 as? NSNumber)?.doubleValue }
            guard n.count == 2, l.count == 2, n[0] < n[1], let r = doc.project.marked(n[0]...n[1]), let s = doc.project.named(r) else { throw EditError("\"part\" is [from, to] in seconds of the timeline, which is \(doc.project.duration.short) s long") }
            return try now.stretch(s)
        default: throw EditError("\"part\" is \"marked\", \"all\" or [from, to] in seconds of the timeline")
        }
    }

    /// What wears a look: the named clips, or for a part of the video an adjustment layer over it, so nothing is cut.
    private mutating func wearers(_ x: [String: Any]) async throws -> (first: [EditCommand], ids: [UUID]) {
        guard x["clip"] == nil || x["clip"] as? String == "all", let r = try part(x) else { return ([], try await clips(x)) }
        if let o = now.layer(over: r) { return ([], [o.id]) }
        guard let s = now.named(r) else { throw EditError("there is nothing on the timeline yet") }
        let id = try newID(x)
        return ([.layer(new: id, over: s)], [id])
    }
    /// The look something has now. A new layer has none.
    private func worn(_ id: UUID) -> (effects: Effects, fxs: [ClipFX]) {
        now.clips.first { $0.id == id }.map { ($0.effects, $0.fxs) } ?? now.overlays.first { $0.id == id }.map { ($0.effects, $0.fxs) } ?? (Effects(), [])
    }

    /// The edges of these words moved to the quietest moment between them and the words next to them. Word times are
    /// never exact, the loudness is. `out`: the words go, otherwise they come.
    private static func calm(_ s: Spoken, _ f: Int, _ t: Int, _ r: (from: Double, to: Double), out: Bool) async -> (from: Double, to: Double) {
        let levels = await Footage.levels(s), a = s.words[f - 1], b = s.words[t - 1]
        guard !levels.isEmpty else { return r }
        var (x, y) = r
        if f > 1 { x = Edges.quiet(levels, near: x, max(s.words[f - 2].to - 0.015, a.from - 0.4), a.from + 0.015) } else if !out { x = Edges.quiet(levels, near: max(0, x), max(0, a.from - 0.3), a.from) }
        if t < s.words.count { y = Edges.quiet(levels, near: y, b.to - 0.015, min(max(s.words[t].from + 0.015, b.to), b.to + (out ? 60 : 0.4))) } else if !out { y = Edges.quiet(levels, near: y, b.to, b.to + 0.4) }
        return (x, max(y, x + EditCommand.shortest))
    }

    /// Reads all of them, or says what is wrong with each. `why`: every edit has to say why (the person decides by it).
    /// `marked`: what the person has marked in the window.
    static func read(_ list: [[String: Any]], _ doc: ProjectDoc, marked: ClosedRange<Double>? = nil, why: Bool) async throws -> EditInput {
        var input = EditInput(doc, marked: marked), wrong: [String] = []
        for (k, x) in list.enumerated() {
            do { try await input.add(x, k + 1, why: why) } catch { wrong.append("edit \(k + 1): \((error as? EditError)?.text ?? error.localizedDescription)") }
        }
        guard wrong.isEmpty else { throw EditError(wrong.joined(separator: "; ")) }
        if !why { try await input.keepSound() }
        return input
    }

    private mutating func add(_ x: [String: Any], _ k: Int, why: Bool) async throws {
        let because = (x["why"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let commands = try await parse(try placed(x))
        guard !because.isEmpty || !why else { throw EditError("\"why\" is missing, the person decides by it") }
        // (what clips are like can fit a single one: it is still a step on many)
        let many = commands.count > 1 || x["clip"] is [String: Any] || ["clip", "layer", "track"].contains { x[$0] as? String == "all" }
        for c in commands {
            // (of many clips the ones that can't be changed are left out, but what was asked to be put in has to be there)
            var loose = many
            switch c {
            case .insert, .captions, .lowerThird, .layer, .addPicture: loose = false
            default: break
            }
            try did(c, k, because, loose: loose)
        }
    }

    /// "of" a recording of a podcast "at" its second (or "word" its number): the clip that lies there, as the other edits
    /// want it.
    private func placed(_ x: [String: Any]) throws -> [String: Any] {
        if let l = x["parts"] as? [[String: Any]] { var x = x; x["parts"] = try l.map(placed); return x }
        guard let of = x["of"] as? String else { return x }
        guard now.isRigged else { throw EditError("\"of\" is for a podcast with more cameras or microphones, say \"clip\"") }
        let s = try doc.file(of), at: Double
        if let n = x["word"] as? Int {
            guard s.words.indices.contains(n - 1) else { throw EditError("\(of) has words 1 to \(s.words.count)") }
            at = s.words[n - 1].from
        } else {
            guard let t = x["at"] as? NSNumber, CFGetTypeID(t) != CFBooleanGetTypeID() else { throw EditError("\"at\" (a second of \(of)) or \"word\" is missing") }
            at = t.doubleValue
        }
        guard let t = try now.rigTimes(s.media, at, at + 0.1).first?.lowerBound, let k = now.clips.indices.last(where: { now.clipStarts[$0] <= t + 0.0005 }) else { throw EditError("\(at.short) of \(of) is not on the timeline, it was cut out") }
        var x = x
        x["clip"] = now.clips[k].id.uuidString
        x["at"] = now.clips[k].retime.source(atLocal: max(0, t - now.clipStarts[k]))
        return x
    }

    private mutating func did(_ c: EditCommand, _ edit: Int, _ why: String, loose: Bool) throws {
        var n = now
        do { try n.apply(c); now = n } catch { if !loose { throw error } }
        steps.append(Step(edit: edit, why: why, command: c, loose: loose))
    }

    static let help = """
    Each edit is an object with "do" and, for a proposal, "why" (one short sentence for the person, in their language). \
    Names (c12, t5, l3, s1, A1) come from look and words. Times are seconds in the footage, not on the timeline. "as" names \
    a new thing, so later edits of the same list can use it.
    CUTTING {"do":"insert","src":"A4","from":3.2,"to":5.0,"after":"c2","as":"x"} puts footage on the timeline ("after":"start": to \
    the very start; a photo the same way from 0); with "beats":4 instead of "to" it lasts so many beats of the song that plays there and ends on a beat; \
    {"do":"card","text":"Kitchen","length":2.5,"after":"c2","color":"#222222","as":"k"} a plain picture with a title, for the start, the end or between parts \
    ("text" may be missing; the title is called "k text" in the same list); \
    {"do":"insert_words","src":"A1","from":3,"to":9,"after":"x"} the same by word numbers, with a short breath around; \
    {"do":"cut_words","src":"A1","from":12,"to":15} takes these words out and closes the gap; \
    {"do":"cut","src":"A1","from":3.2,"to":4.1} takes a stretch of footage out (best for silence listed by words); \
    {"do":"trim","clip":"c3","side":"start|end","to":7.4}; {"do":"range","clip":"c3","from":2.0,"to":3.5} another part of the same \
    footage; {"do":"split","clip":"c3","at":7.4,"as":"y"}; {"do":"delete","clip":"c3"}; {"do":"move","clip":"c3","after":"c7"}; \
    {"do":"to_beat","clip":["c4","c5"],"every":2} moves the ends of these clips to the beats (each 1st, 2nd, 4th) of the song under them.
    SOUND {"do":"music","src":"M1","clip":"c2","at":"start|end|seconds","from":32.1,"as":"song"} a song that begins at this clip, played from \
    this second of the song (moved to the nearest bar line), to the end of the video ("length" for less, "fade_in","fade_out","volume"); \
    {"do":"sound","sound":"s1","from":40,"length":20,"volume":0.5,"fade_out":2} changes it, with "clip" and "at" it moves there; {"do":"delete_sound","sound":"s1"}; \
    {"do":"tempo"} a grid of beats on the person's timeline by the music there ("sound":"s1" by this one, or "bpm":120 with "first":2.4, the second of the timeline where a bar begins; "bar":3 beats in a bar, "marks":8 how dense, "on":false), \
    {"do":"beats","sound":"s1","marks":4} only marks on the beats of a sound (1 every bar, 4 every beat, 16; "on":false). Things the person drags catch at both; \
    {"do":"volume","clip":"c3","to":0} (0 mutes); {"do":"fades","clip":"c3","in":0.2,"out":0.5}; \
    {"do":"voice","clip":"c1","clean":0.8} cleans the noise from a voice (0 to 1), "restore":0.5 also repairs a bad recording; \
    {"do":"audio_fx","clip":"c1","effect":"echo","amount":0.5} an effect on the sound of a clip ("sound":"s1" or "layer":"l2" for those), more of them play in the order they were put on: \
    autotune, mosquito, buzzer, fried, echo, reverb, pitch (amount 0 an octave down, 0.5 as it is, 1 an octave up), phone, megaphone, underwater, wall, robot, tape, orbit, fan, stutter, brake (stops at the end); \
    "amount" and "second" 0 to 1, "on":false takes one off, "effect":"none" all of them; \
    {"do":"mix","target":"instagram","background":["c5"],"duck":14} measures all sounds and sets the volumes: speech level and on top, music \
    down under it ("duck" in dB), "background" sounds just under the voice, the whole as loud as the platform wants (instagram, tiktok, youtube, facebook, \
    podcast, tv, none). Mute what is only noise first. Later changes are mixed again by themselves.
    LOOK {"do":"filter","clip":"all","filter":"sLog3Neutral","strength":1} a filter or an imported LUT by name, or "none"; \
    {"do":"adjust","clip":"c3","set":{"exposure":0.1,"contrast":0.1,"saturation":0.1,"temperature":0,"highlights":0,"shadows":0,"glow":0.3,"grain":0.1,"vignette":0.2}} \
    (-1 to 1, only what you name changes; a glow is easy to see from 0.6 up); {"do":"effect","clip":"c3","effect":"dadcam","set":{"strength":0.7}}; {"do":"remove_effect","clip":"c3","effect":"dadcam|all"}; \
    {"do":"copy_look","from":"c3","clip":{"night":true},"what":["filter","adjust","effects"]}; \
    {"do":"frame","clip":"c3","fill":true,"zoom":1.1,"x":0,"y":0} (x and y: parts of the picture to the right and down), \
    {"do":"frame","clip":"c3","on":"face"} a wide picture in a tall video goes to the one who talks (new clips do it by themselves); \
    {"do":"composite","layer":"l2","mode":"screen","opacity":0.6} how much of a clip, a picture or a text is seen and how it mixes with what is under it \
    (normal, screen, multiply, overlay, softLight, add, lighten, darken, difference); "clip" instead of "layer" for clips on the first track, they mix with the background; \
    {"do":"stack","things":["c1","c2","l1"],"as":"intro"} holds clips (with all between them) and layers over them together as one clip, it is called g1; {"do":"unstack","stack":"g1"}; \
    {"do":"stack_look","stack":"g1","opacity":0.8,"zoom":1.1,"x":0,"y":0,"volume":0.5,"speed":2,"filter":"none","adjust":{"exposure":0.1},"effect":"vhs","fade_in":0.5,"fade_out":1} over the whole of it, name only what changes; \
    {"do":"transition","clip":"c4","kind":"fade","length":0.4} into c4 (none, fade, smooth, zoomIn, zoomOut, slideLeft, slideRight, slideUp, slideDown, pop, flash, shake, lightLeak, glitch); \
    {"do":"in_out","clip":"c1","in":"fade","in_length":0.8} how a clip, a picture or a text ("layer":"l2") or a whole Stack ("stack":"g1") comes and goes ("in" and "out": \(MotionAnim.animations.map(\.rawValue).joined(separator: ", "))): fade on the first clip is a start from black, "out":"fade" on the last one an end in black; \
    {"do":"speed","clip":"c3","to":1.5}; {"do":"off","clip":"c3"}; {"do":"on","clip":"c3"}; {"do":"canvas","to":"9:16"}; \
    {"do":"size","to":"1080p","fps":25} what the finished video of this timeline is made in, only when the person asks (720p, 1080p, 1440p, 2160p or "auto", the usual one, mostly 1080p; "fps":"auto" as it was shot); \
    {"do":"tidy"} sorts the timeline into tracks by what things are, from the top: texts and GIFs, adjustments, b-roll, video, then voice, music, sounds. The picture and the sound stay the same. New things find their track by themselves; \
    {"do":"parts","parts":[{"name":"Intro","clip":"c1"},{"name":"Interview","clip":"c4","at":12.5,"color":"violet"}]} the parts of the video, a colored strip over the tracks: all of them anew, each from the start of a clip or from "at" (seconds in its footage) to the next one. They move along with their clips. YouTube chapters are made of them (write, chapters).
    \(shapeHelp)
    TEXT {"do":"captions","preset":"Cinematic","language":"cs"} captions from everything that is heard ("clip": only in these clips, the other lines stay); \
    {"do":"caption_style","preset":"Brainrot","set":{"y":0.7}}; {"do":"caption","line":"t5","text":"one row / another row"}; {"do":"delete_caption","line":"t5"}; \
    {"do":"translate","to":"en","track":1} these captions in another language on a track of their own, a line above, both at once ("instead":true: only the translation stays), {"do":"delete_captions","track":2} takes a whole track away; \
    {"do":"text","clip":"c3","at":7.4,"length":2,"text":"..."} in the middle of the picture; {"do":"text_style","layer":"all","like":"l3"}, or "preset" and "set"; {"do":"delete_layer","layer":"l1"}; \
    {"do":"gif","name":"arrow","clip":"c3","at":7.4,"length":2,"x":0.6,"y":0.4,"size":0.3,"turn":90,"color":"#e4ff5a"} an arrow, a circle or the app's green guy over the picture, or one of the person's own \
    things (T1: a logo, a GIF, a picture), names are in library; x and y say where its middle is (0.5 the middle), arrows point to the right and "turn" is in degrees clockwise. Look at the frame before you point at something and after. To change one, delete the layer and put it in again. \
    {"do":"gif","src":"A3","from":2,"to":4.5,"cut":"person","clip":"c3","at":7.4,"size":0.4} makes one of footage: up to 5 s that go round, with the person cut out ("subject": the main thing, "none": the whole picture). \
    The person's own videos and sounds go in with insert and music, "src":"T2"; \
    {"do":"lower_third","name":"Jana Nová","title":"ředitelka","clip":"c3","at":7.4,"length":4.5,"as":"jana"} somebody's name and under it who they are, at the first moment they are well seen and speak \
    ("title", "at" and "length" may be missing, "side":"right" when somebody else's name is on the left; with "layer":"jana" instead of "clip" it changes the words of one that is there). \
    All names of a project look the same: {"do":"name_style","look":"plain|box|color","color":"#e4ff5a","scale":1.1,"side":"left|center|right","y":0.85,"in":"slideRight","out":"fade","set":{"fontName":"..."}} \
    changes all of them and the next ones, only what you name. A name comes only from what is said, from the brief or from a sign in the picture, never from a face: when you don't know it, ask the person and show them a picture. \
    Both styles take "scale":1.3 (1.3 times bigger) and in "set": size (a part of the shorter side of the picture, usually 0.05 to 0.12), y (0 top, 1 bottom, the middle of the text), x, \
    fontName, fontWeight (100 to 900), text, highlight and boxColor ({"r":1,"g":0.9,"b":0,"a":1}), box, stroke and strokeWidth, shadow, caps, lines (rows at most), maxChars (letters in a row), \
    punctuation. look says the size and place they have now. "like" between a text and "captions" takes the look and leaves size, place and rows. \
    Rows are cut anew when lines, maxChars or punctuation change. A text that is too long gets smaller, break it into rows.
    TALK {"do":"clean","pauses":1,"fillers":true,"again":false} takes out all silences longer than "pauses" seconds (false: none), every "um", and with "again" sentences \
    said more times (the last whole one stays; in a conversation the same words are often an answer, read them first).
    PODCAST {"do":"line_up"} lays all cameras and microphones of the project over each other by what they heard, the microphones are heard and the cameras are silent ("src":["A1","A4"]: only these; more of them can come later). \
    From then on cut_words, cut and clean with any of them take the passage out of all of them. {"do":"cameras","pace":"calm|normal|lively"} changes the cameras by who speaks; \
    {"do":"on_camera","camera":2,"who":"A4|v1|everybody|nobody"} says who is there when the app can't tell (their microphone or voice), do cameras after it; \
    {"do":"camera","src":"A4","show":2,"from":61.2,"to":68} or "words":[120,151] another camera at one place; {"do":"hear","src":"A4","on":false}. \
    Where an edit takes a "clip" with "at", a podcast takes "of":"A4" with "at" (its second) or "word" (its number): names, texts, parts, shots over it, music. \
    Clean and cut first, then cameras, and cameras once more after bigger cuts. No camera for less than 2 to 3 s, no change for a "yes", everybody now and then and when two talk at once, a look at who listens in a long answer. \
    Change with the first word of somebody or in a breath, never inside a word. Leave a pause that says something. In the end mix with the target podcast, parts by topics, and chapters with write.
    VLOG {"do":"vlog"} on an empty timeline lays everybody who talks to the camera by the time it was filmed, from the first word to the last one ("src": only these). \
    {"do":"over","src":"A3","from":2,"to":5.5,"clip":"c4","at":7.4} a silent shot over the talk, which goes on under it (without a place, or with "src":"all", the app finds the places, "length" of each). delete_layer takes it away. \
    The talk holds a vlog together: the first sentence says why to watch, so what doesn't lead anywhere goes out. The face comes first, a shot over it begins with a sentence and shows what is just said, 2 to 5 s, \
    then the face comes back, and the strongest sentences stay on the face. Some places can live without words, with their own sound (insert). Music is low under speech (mix, youtube).
    A PART OF THE VIDEO: when the person has a part marked (look says "marked 12-20 s"), edits that name no clip or say "all" work only there, as every tool \
    in their window does, and the answer says so. "part":"all" is for the whole video anyway, "part":[12,20] for another part (seconds of the timeline, as look shows them). \
    {"do":"captions","part":[12,20]} makes only the lines there again, the others stay with their corrections; filter, adjust and effect put an adjustment layer exactly over the part (no clip is cut); \
    transition goes on the cuts inside it; mix sets the volumes only of what lies in it (always of whole clips) and leaves the loudness of the rest; volume, speed, voice, off and the like take the whole clips that lie in it; \
    music and text without "clip" begin where it begins and last as long. What the person has selected goes before the marked part: "this clip" is the selected one, so name it.
    MANY CLIPS AT ONCE: "clip" can be a name, a list, "all", or what the clips are like, all of it true: \
    {"src":"A3","night":true,"talk":false,"words":false,"only_noise":true,"log":true,"faces":true,"tag":"forest","shot_after":"18:00","shot_before":"20:30"}. \
    "faces" are faces that can be seen: someone from behind, or only their hands, has none, so for clips with or without people look at them and list them. \
    Cards are never meant by what clips are like. A clip where it can't be done is left out and named.
    """

    private mutating func parse(_ x: [String: Any]) async throws -> [EditCommand] {
        guard let what = x["do"] as? String else { throw EditError("\"do\" is missing") }
        let own = own, doc = doc, now = now
        // (these have to be told where, the marked stretch is one way to say it)
        let stay = ["music", "text", "gif"].contains(x["do"] as? String ?? "") && x["clip"] == nil ? try part(x) : nil, there = stay.flatMap(now.named)
        func text(_ k: String) throws -> String {
            guard let s = x[k] as? String else { throw EditError("\"\(k)\" is missing in \(what)") }
            return s
        }
        func number(_ k: String) throws -> Double {
            // (true and false arrive as numbers too)
            guard let n = x[k] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { throw EditError("\"\(k)\" has to be a number in \(what)") }
            return n.doubleValue
        }
        func maybe(_ k: String) throws -> Double? { x[k] == nil ? nil : try number(k) }
        func yes(_ k: String) throws -> Bool? {
            guard let v = x[k] else { return nil }
            guard let b = v as? Bool else { throw EditError("\"\(k)\" is true or false in \(what)") }
            return b
        }
        func values() throws -> [String: Any] {
            guard let v = x["set"] else { return [:] }
            guard let d = v as? [String: Any] else { throw EditError("\"set\" has to be an object like {\"contrast\":0.1}") }
            return d
        }
        func whole(_ k: String) throws -> Int {
            let d = try number(k)
            guard d == d.rounded(), abs(d) < 1e9 else { throw EditError("\"\(k)\" has to be a word number in \(what)") }
            return Int(d)
        }
        func named(_ s: String) throws -> UUID { try own[s] ?? UUID(uuidString: s) ?? doc.id(s) }
        func thing(_ k: String) throws -> UUID { try named(try text(k)) }
        func clip(_ id: UUID) throws -> Clip {
            guard let c = now.clips.first(where: { $0.id == id }) else { throw EditError("the clip is not on the timeline any more") }
            return c
        }
        func names(_ v: Any?) -> [String]? { v as? [String] ?? (v as? String).map { [$0] } }
        func place() throws -> UUID? { try text("after") == "start" ? nil : thing("after") }
        /// Where something begins on the clip "clip": a second of its footage, its start or its end.
        func moment() throws -> (UUID, Double) {
            if x["clip"] == nil, let s = there { return (s.first, s.from) }
            let id = try thing("clip"), c = try clip(id)
            switch x["at"] as? String {
            case "start": return (id, c.inPoint)
            case "end": return (id, c.outPoint)
            default: return (id, x["at"] == nil ? c.inPoint : try number("at"))
            }
        }

        switch what {
        case "cut_words":
            let s = try doc.file(try text("src")), (f, t) = (try whole("from"), try whole("to"))
            let r = await Self.calm(s, f, t, try s.range(f, t, length: try length(of: s)), out: true)
            return [.cut(media: s.media, from: r.from, to: r.to)]
        case "cut": return [.cut(media: try doc.file(try text("src")).media, from: try number("from"), to: try number("to"))]
        case "trim":
            guard let side = EditCommand.Side(rawValue: try text("side")) else { throw EditError("\"side\" is start or end") }
            return [.trim(clip: try thing("clip"), side: side, to: try number("to"))]
        case "range": return [.range(clip: try thing("clip"), from: try number("from"), to: try number("to"))]
        case "split": return [.split(clip: try thing("clip"), at: try number("at"), new: try newID(x))]
        case "delete": return try await clips(x).map { .delete(clip: $0) }
        case "move": return [.move(clip: try thing("clip"), after: try place())]

        case "insert_words":
            let s = try doc.file(try text("src")), length = try length(of: s)
            let (f, t) = (try whole("from"), try whole("to"))
            let r = await Self.calm(s, f, t, try s.around(f, t, length: length), out: false)
            let new = try newID(x), put = EditCommand.insert(media: s.media, from: r.from, to: r.to, length: length, after: try place(), new: new, like: try await like(s))
            return [put] + (await reframe(new, s, r.from, r.to, after: put))
        case "insert":
            let s = try file(try text("src")), length = try length(of: s), after = try place()
            if s.name.hasPrefix("T"), Clip.isClear(s.media) || OwnThing.find(s.name, in: OwnThing.load())?.clip?.loop != nil {
                throw EditError("\(s.name) lies over the picture, it isn't a shot: {\"do\":\"gif\",\"name\":\"\(s.name)\",\"clip\":\"c1\",\"at\":1.5}")
            }
            var from = try number("from"), to: Double
            if x["beats"] != nil {
                let n = try number("beats"), start = after.flatMap { id in now.clips.firstIndex { $0.id == id } }.map { now.clipStarts[$0] + now.clips[$0].duration } ?? 0
                guard n >= 0.5, n <= 64 else { throw EditError("\"beats\" goes from 0.5 to 64") }
                guard let g = await SongGrid.at(start + 0.01, in: now) else { throw EditError("no song plays at \(start.short) s of the timeline, so there are no beats. Put the music in first, or say \"to\"") }
                let end = g.nearest(start + n * g.beat, step: n < 1 ? 0.5 : 1), long = end - start
                guard long <= length else { throw EditError("\(s.name) is \(length.short) s long, that is \(Int(length / g.beat)) beats at most") }
                if from + long > length { from = length - long }
                to = from + long
            } else { to = try number("to") }
            let new = try newID(x), put = EditCommand.insert(media: s.media, from: from, to: to, length: length, after: after, new: new, like: try await like(s))
            // a song that began where the new shot comes begins with the shot, it isn't pushed behind it
            let here = after.flatMap { id in now.clips.firstIndex { $0.id == id } }.map { now.clipStarts[$0] + now.clips[$0].duration } ?? 0
            let songs = now.audio.filter { abs($0.start - here) < 0.02 && $0.duration > 8 }.map { EditCommand.moveSound($0.id, clip: new, at: from) }
            return [put] + (await reframe(new, s, from, to, after: put)) + songs
        case "card":
            // a plain picture made here, so nobody has to look for one or put it next to the footage
            let after = try place(), length = try maybe("length") ?? 2.5
            guard length >= 0.3, length <= StillVideo.length else { throw EditError("a card lasts 0.3 to \(Int(StillVideo.length)) s") }
            let media = try await Footage.card(x["color"] as? String ?? "#222222", shape: now.canvas), new = try newID(x)
            var label = x
            label["as"] = (x["as"] as? String).map { $0 + " text" }
            let here = after.flatMap { id in now.clips.firstIndex { $0.id == id } }.map { now.clipStarts[$0] + now.clips[$0].duration } ?? 0
            let songs = now.audio.filter { abs($0.start - here) < 0.02 && $0.duration > 8 }.map { EditCommand.moveSound($0.id, clip: new, at: 0) }
            let put = EditCommand.insert(media: media, from: 0, to: length, length: StillVideo.length, after: after, new: new, like: EditCommand.NewClip(aspect: now.canvas.aspect, still: true, fill: true))
            return [put] + (x["text"] == nil ? [] : [.addText(new: try newID(label), text: Self.rows(try text("text")), clip: new, at: 0, length: length)]) + songs
        case "to_beat": return try await toBeat(Set(try await clips(x)), every: Int(try maybe("every") ?? 1), listed: x["clip"] is [String])

        case "volume":
            let v = try number("to")
            return try await clips(x).map { .volume(clip: $0, to: v) }
        case "speed":
            let v = try number("to")
            return try await clips(x).map { .speed(clip: $0, to: v) }
        case "off", "on": return try await clips(x).map { .off(clip: $0, what == "off") }
        case "fades":
            let (a, b) = (try maybe("in"), try maybe("out"))
            return try await clips(x).map { let c = try clip($0); return .fades(clip: $0, in: a ?? c.fadeIn, out: b ?? c.fadeOut) }

        case "music":
            let s = try file(try text("src")), url = Paths.mediaURL(try await bring(s)), (id, at) = try moment()
            let known = try await Footage.measure(url, words: true)
            guard known.length > 0, known.hasSound else { throw EditError("\(s.name) has no sound") }
            var from = try maybe("from") ?? 0
            if let song = known.song, song.sure > 0.3 {
                let bar = 60 / song.bpm * Double(song.beats), near = song.bar + ((from - song.bar) / bar).rounded() * bar
                let line = near < 0 ? near + bar : near
                if abs(line - from) > 0.002, line < known.length - 1 { notes.append("the song plays from its bar line at \(line.short)"); from = line }
            }
            var a = AudioItem(file: url.lastPathComponent, name: s.title ?? s.name, sourceDuration: known.length, start: 0, duration: try maybe("length") ?? stay.map { min($0.long, known.length - from) } ?? known.length - from)
            a.id = try newID(x)
            a.inPoint = from
            a.volume = try maybe("volume") ?? 1
            (a.fadeIn, a.fadeOut) = (try maybe("fade_in"), try maybe("fade_out"))
            if known.song != nil { a.said = .music }
            return [.addSound(a, clip: id, at: at)]
        case "sound":
            let id = try thing("sound")
            guard let a = now.audio.first(where: { $0.id == id }) else { throw EditError("the sound is not there any more") }
            let moved: [EditCommand] = x["clip"] == nil ? [] : [try moment()].map { .moveSound(id, clip: $0.0, at: $0.1) }
            guard moved.isEmpty || !Set(x.keys).isDisjoint(with: ["from", "length", "volume", "fade_in", "fade_out"]) else { return moved }
            return moved + [.sound(id, EditCommand.SoundSet(from: try maybe("from") ?? a.inPoint, length: try maybe("length") ?? a.duration, volume: try maybe("volume") ?? a.volume,
                                                    fadeIn: try maybe("fade_in") ?? a.fadeIn ?? 0, fadeOut: try maybe("fade_out") ?? a.fadeOut ?? 0))]
        case "delete_sound": return [.deleteSound(try thing("sound"))]
        case "audio_fx":
            let what = try text("effect"), on = try yes("on") ?? true, amount = try maybe("amount"), second = try maybe("second")
            let ids = x["sound"] != nil ? [try thing("sound")] : x["layer"] != nil ? [try thing("layer")] : try await clips(x)
            var out: [EditCommand] = [], found: MusicKey?
            // (one key for all of them: they may be pieces of one voice)
            if what == "autotune", on, let s = now.keySource(Set(ids)) { found = s.music ? await KeyDetect.key(ofMusicFile: s.url, from: s.from, seconds: s.long) : await KeyDetect.key(ofVoiceFile: s.url, from: s.from, seconds: s.long) }
            for id in ids {
                let was = now.soundLook(id)
                var chain = was?.chain ?? [], tune = was?.speech?.autotune
                if what == "none" { chain.removeAll { $0.kind != nil }; tune = nil } else if what == "autotune" {
                    if !on { tune = nil } else {
                        var t = tune ?? AutotuneFX()
                        if t.found == nil { t.found = found }
                        t.vocoder = min(1, max(0, amount ?? t.vocoder))
                        t.robo = min(1, max(0, second ?? t.robo))
                        tune = t
                    }
                } else {
                    guard let k = AudioFXKind(rawValue: what) else { throw EditError("there is no effect \"\(what)\", only autotune, \(AudioFXKind.allCases.map(\.rawValue).joined(separator: ", ")), or none") }
                    if !on { chain.removeAll { $0.kind == k } } else {
                        var f = chain.first { $0.kind == k } ?? AudioFXItem(k)
                        (f.amount, f.second) = (amount ?? f.amount, second ?? f.second)
                        if let i = chain.firstIndex(where: { $0.kind == k }) { chain[i] = f } else { chain.append(f) }
                    }
                }
                out.append(.audioFX(of: id, chain, tune))
            }
            return out
        case "beats":
            let id = try thing("sound")
            if try yes("on") == false { return [.beats(id, nil)] }
            if let a = now.audio.first(where: { $0.id == id }) { _ = await BeatCache.shared.found(a.file) }
            return [.beats(id, Int(try maybe("marks") ?? 4))]
        case "tempo":
            if try yes("on") == false { return [.tempo(now.tempo.map { var t = $0; t.on = false; return t })] }
            var t = now.tempo ?? ProjectTempo(bpm: 120)
            let bpm = try maybe("bpm")
            if x["sound"] != nil || bpm == nil && now.tempo == nil {
                let id = x["sound"] == nil ? nil : try thing("sound")
                guard let a = await MainActor.run(body: { now.songs(id.map { [$0] } ?? []) }).first(where: { id == nil || $0.id == id }) else { throw EditError(id == nil ? "there is no music to take the tempo from, say \"bpm\"" : "this sound is switched off or plays backwards, say \"bpm\"") }
                let b = await BeatCache.shared.found(a.file)
                guard b.count >= 4 else { throw EditError("no steady beat was found in \(a.name), say \"bpm\"") }
                t = .on(Project.tempo(of: a, b, bar: Project.bar(of: a.file)), like: t)
            }
            t.on = true
            if let bpm { t.bpm = bpm }
            if let n = try maybe("bar") { guard [2, 3, 4, 6].contains(n) else { throw EditError("\"bar\" is 2, 3, 4 or 6 beats") }; t.beatsPerBar = Int(n) }
            if let n = try maybe("marks") { guard BeatGrid.notes.contains(Int(n)) else { throw EditError("\"marks\" are 1, 2, 4, 8 or 16") }; t.note = n == 4 ? nil : Int(n) }
            if let at = try maybe("first") { t.offset = ProjectTempo.tidyOffset(at, bpm: ProjectTempo.clamped(t.bpm), beatsPerBar: t.beatsPerBar) }
            return [.tempo(t)]
        case "voice":
            let (clean, restore) = (try maybe("clean"), try maybe("restore"))
            guard clean != nil || restore != nil else { throw EditError("say how much: \"clean\" or \"restore\", 0 to 1") }
            return try await clips(x).map { id in
                var fx = try clip(id).speech ?? SpeechFX()
                fx.denoise = clean ?? fx.denoise
                fx.restore = restore ?? fx.restore
                return .voice(clip: id, fx.isActive ? fx : nil)
            }
        case "line_up": return try await lineUp(x["src"])
        case "camera":
            guard now.isRigged else { throw EditError("only a podcast with more cameras has them, line_up makes one") }
            let s = try doc.file(try text("src")), n = try whole("show")
            guard x["words"] == nil else {
                guard let w = x["words"] as? [Int], w.count == 2 else { throw EditError("\"words\" is the first and the last word, like [12, 40]") }
                let r = try s.range(w[0], w[1], length: try length(of: s))
                return [.show(media: s.media, [.init(camera: n, from: r.from, to: r.to)])]
            }
            return [.show(media: s.media, [.init(camera: n, from: try number("from"), to: try number("to"))])]
        case "hear": return [.hear(media: try doc.file(try text("src")).media, try yes("on") ?? true)]
        case "on_camera": return [try onCamera(try whole("camera"), try text("who"))]
        case "cameras":
            let (out, say) = try await cameras(x["pace"] as? String)
            notes += say
            return out
        case "clean":
            let off = (try? yes("pauses")) == false
            let r = try part(x)
            let (c, say) = try await clean(in: r, pause: off ? nil : x["pauses"] is NSNumber && (try? yes("pauses")) == nil ? try number("pauses") : 1, fillers: try yes("fillers") ?? true, again: try yes("again") ?? false)
            notes.append(say)
            return c.map { [$0] } ?? []
        case "vlog":
            let (out, say) = try await vlog(names(x["src"]))
            notes += say
            return out
        case "over":
            let place = x["clip"] == nil ? nil : try moment()
            let (out, say) = try await over(x["src"] as? String == "all" ? nil : names(x["src"]), from: try maybe("from"), to: try maybe("to"), long: try maybe("length"), place: place, x)
            notes += say
            return out

        case "mix":
            var set = AutoMixSettings()
            if let t = x["target"] as? String {
                guard let l = LoudnessTarget(rawValue: t) else { throw EditError("\"target\" is one of \(LoudnessTarget.allCases.map(\.rawValue).joined(separator: ", "))") }
                set.target = l
            }
            set.duckDB = try maybe("duck") ?? 14
            guard set.duckDB >= 0, set.duckDB <= 40 else { throw EditError("\"duck\" is 0 to 40 dB") }
            let back = x["background"] == nil || (x["background"] as? [Any])?.isEmpty == true ? [] : try await clips(["clip": x["background"]!, "part": "all"])
            if let r = try part(x) {
                guard now.sounds(in: r) else { throw EditError("nothing sounds in this part") }
                return [.mix(try await Mixing.measure(now, set, background: Set(back), spoken: doc.spoken, in: r))]
            }
            return [.mix(try await Mixing.measure(now, set, background: Set(back), spoken: doc.spoken))]

        case "filter":
            let name = try text("filter"), strength = try maybe("strength") ?? 1, f = try Self.filter(name)
            let to = try await wearers(x)
            return to.first + to.ids.map { .filter(clip: $0, f.map { LookFilter(id: $0, strength: strength) }) }
        case "adjust":
            var set = try values()
            guard !set.isEmpty else { throw EditError("\"set\" is missing, like {\"exposure\":0.1}") }
            for (a, b) in [("glow", "bloom"), ("glow_size", "bloomSize"), ("glow_threshold", "bloomThreshold")] { if let v = set.removeValue(forKey: a) { set[b] = v } }
            let to = try await wearers(x)
            return try to.first + to.ids.map { .adjust(clip: $0, try Patch.apply(set, to: worn($0).effects, "the picture")) }
        case "effect":
            let name = try text("effect"), set = try values()
            guard let kind = FXKind.allCases.first(where: { $0.rawValue.lowercased() == name.lowercased() || $0.title.lowercased() == name.lowercased() || "\($0)" == name }) else {
                throw EditError("there is no effect \"\(name)\", only \(FXKind.allCases.map { "\($0)" }.joined(separator: ", ")); glow is in adjust")
            }
            let to = try await wearers(x)
            return try to.first + to.ids.map { id in
                var list = worn(id).fxs, fx = list.first { $0.kind == kind } ?? ClipFX.factory(kind)
                if !set.isEmpty { fx = try Self.patched(fx, set, "the effect \(name)") }
                if let k = list.firstIndex(where: { $0.kind == kind }) { list[k] = fx } else { list.append(fx) }
                return .effects(clip: id, list)
            }
        case "remove_effect":
            let name = try text("effect").lowercased()
            // (off the layer over the part when there is one, otherwise off the clips that lie in it)
            var from = try await clips(x)
            if x["clip"] == nil || x["clip"] as? String == "all", let r = try part(x), let o = now.layer(over: r) { from = [o.id] }
            return from.map { id in .effects(clip: id, name == "all" ? [] : worn(id).fxs.filter { $0.kind.rawValue.lowercased() != name && "\($0.kind)".lowercased() != name && $0.kind.title.lowercased() != name }) }
        case "stack":
            guard let some = names(x["things"]) else { throw EditError("\"things\" is a list of clips and layers, like [\"c1\",\"c2\",\"l1\"]") }
            return [.stack(new: try newID(x), of: try some.map { try named($0) })]
        case "unstack": return [.unstack(try thing("stack"))]
        case "stack_look":
            let id = try thing("stack")
            guard let was = now.stack(named: id) else { throw EditError("that is not a Stack") }
            var s = EditCommand.StackSet(opacity: try maybe("opacity"), zoom: try maybe("zoom"), x: try maybe("x"), y: try maybe("y"), volume: try maybe("volume"), speed: try maybe("speed"), fadeIn: try maybe("fade_in"), fadeOut: try maybe("fade_out"))
            if let f = x["filter"] as? String { if let n = try Self.filter(f) { s.filter = LookFilter(id: n, strength: try maybe("strength") ?? 1) } else { s.bare = true } }
            if let a = x["adjust"] as? [String: Any] { s.effects = try Patch.apply(a, to: was.look.effects, "the picture") }
            if let n = x["effect"] as? String {
                if n.lowercased() == "none" { s.fxs = [] } else {
                    guard let k = FXKind.allCases.first(where: { "\($0)".lowercased() == n.lowercased() || $0.title.lowercased() == n.lowercased() }) else { throw EditError("there is no effect \"\(n)\"") }
                    if !was.fxs.contains(where: { $0.kind == k }) { s.fxs = was.fxs + [ClipFX.factory(k)] }
                }
            }
            return [.stackLook(id, s)]
        case "copy_look":
            let from = try clip(try thing("from")), parts = x["what"] as? [String] ?? ["filter", "adjust", "effects"]
            guard !parts.isEmpty, Set(parts).isSubset(of: ["filter", "adjust", "effects"]) else { throw EditError("\"what\" is a list of filter, adjust, effects") }
            return try await clips(x).filter { $0 != from.id }.flatMap { id in
                parts.map { p -> EditCommand in p == "filter" ? .filter(clip: id, from.filter) : p == "adjust" ? .adjust(clip: id, from.effects) : .effects(clip: id, from.fxs) }
            }
        case "frame":
            let (fill, zoom, dx, dy) = (try yes("fill"), try maybe("zoom"), try maybe("x"), try maybe("y"))
            let face = x["on"] as? String == "face"
            if x["on"] != nil, !face { throw EditError("\"on\" is face") }
            var out: [EditCommand] = []
            for id in try await clips(x) {
                let c = try clip(id)
                var t = c.transform
                (t.scale, t.x, t.y) = (zoom ?? t.scale, dx ?? t.x, dy ?? t.y)
                if face, let s = doc.spoken.first(where: { $0.media == c.mediaFile }) { await Footage.glimpse(s, c.inPoint, c.outPoint) }
                if face { t.x = await facts(c).flatMap { Self.onSpeaker($0, c.inPoint, c.outPoint, zoom: t.scale, canvas: now.canvas.aspect) } ?? t.x }
                out.append(.frame(clip: id, fill: face ? true : fill ?? c.fill, t))
            }
            return out
        case "composite":
            let see = try maybe("opacity"), word = x["mode"] as? String
            guard see != nil || word != nil else { throw EditError("say \"opacity\" (0 to 1), \"mode\" or both") }
            let mode = word.map { BlendMode(rawValue: $0) }
            if let word, mode == .some(nil) { throw EditError("there is no mode \"\(word)\", only \(BlendMode.allCases.map(\.rawValue).joined(separator: ", "))") }
            let ids = x["layer"] == nil ? try await clips(x) : [try thing("layer")], first = Set(now.clips.map(\.id))
            if let m = mode ?? nil, m != .normal, ids.contains(where: first.contains) { notes.append("a clip on the first track mixes with the background of the video, there is nothing else under it") }
            return ids.map { id in
                let had = now.overlays.first { $0.id == id }?.blend ?? now.clips.first { $0.id == id }?.blend ?? .normal
                return .composite(of: id, opacity: see, (mode ?? nil) ?? had)
            }
        case "in_out":
            func way(_ k: String) throws -> MotionAnim? {
                guard let v = x[k] else { return nil }
                guard let a = (v as? String).flatMap(MotionAnim.init), MotionAnim.animations.contains(a) else { throw EditError("\"\(k)\" is \(MotionAnim.animations.map(\.rawValue).joined(separator: ", "))") }
                return a
            }
            let a = try way("in"), b = try way("out"), (la, lb) = (try maybe("in_length"), try maybe("out_length"))
            guard a != nil || b != nil || la != nil || lb != nil else { throw EditError("say \"in\", \"out\" or both") }
            let whole = x["stack"] != nil ? "stack" : x["layer"] != nil ? "layer" : nil
            return try (whole == nil ? await clips(x) : [thing(whole!)]).map { id in
                var n = now.stacks.first { $0.id == id }?.anim ?? now.overlays.first { $0.id == id }?.anim ?? now.clips.first { $0.id == id }?.anim ?? AnimPair()
                (n.inAnim, n.outAnim, n.inDur, n.outDur) = (a ?? n.inAnim, b ?? n.outAnim, la ?? n.inDur, lb ?? n.outDur)
                return .moves(of: id, n)
            }
        case "transition":
            let kind = try text("kind"), long = try maybe("length") ?? 0.4
            var cut: CutTransition?
            if kind != "none" {
                cut = CutTransition()
                cut!.duration = long
                if let k = MotionAnim(rawValue: kind) { cut!.kind = k } else if let k = CutStyleKind(rawValue: kind) { cut!.style = CutStyle(kind: k) } else {
                    throw EditError("there is no transition \"\(kind)\", only \((MotionAnim.transitions.map(\.rawValue) + CutStyleKind.allCases.map(\.rawValue)).joined(separator: ", "))")
                }
            }
            return try await clips(x).map { .transition(clip: $0, cut) }
        case "tidy":
            let did = now.tidied().did
            notes.append(did.words + (marked != nil && !did.isNothing ? ". Tracks go through the whole video, so it was done for all of it, not only the marked part" : ""))
            return did.isNothing ? [] : [.tidy]
        case "parts":
            guard let list = x["parts"] as? [[String: Any]] else { throw EditError("\"parts\" is a list like [{\"name\":\"Intro\",\"clip\":\"c1\"}], an empty one takes them away") }
            let seed = UUID()
            return [.parts(try list.enumerated().map { k, l in
                guard let name = l["name"] as? String, let c = l["clip"] as? String else { throw EditError("every part needs \"name\" and \"clip\"") }
                let id = try named(c), clip = try clip(id)
                var color: Int?
                if let w = l["color"] as? String {
                    guard let n = VideoPart.colorNames.firstIndex(of: w) else { throw EditError("\"color\" is \(VideoPart.colorNames.joined(separator: ", "))") }
                    color = n
                }
                return EditCommand.NewPart(id: .made(from: seed.uuidString, "part", String(k)), name: name, color: color, clip: id, at: (l["at"] as? NSNumber)?.doubleValue ?? clip.inPoint)
            })]
        case "canvas":
            let p = try text("to").split(separator: ":").compactMap { Double($0) }
            guard p.count == 2, p[0] > 0, p[1] > 0, p[0] / p[1] < 10, p[1] / p[0] < 10 else { throw EditError("the shape has to be like 9:16") }
            return [.canvas(Canvas(ratioW: p[0], ratioH: p[1]))]

        case "size":
            guard x["to"] != nil || x["fps"] != nil else { throw EditError("size needs \"to\" (1080p) or \"fps\" (25)") }
            var side = now.videoSize?.side, fps = now.videoSize?.fps
            if let to = x["to"] {
                let word = "\(to)".lowercased()
                side = word == "auto" ? nil : word == "4k" ? 2160 : Int(word.hasSuffix("p") ? String(word.dropLast()) : word) ?? 0
            }
            if let f = x["fps"] { fps = "\(f)".lowercased() == "auto" ? nil : (f as? NSNumber)?.doubleValue ?? Double("\(f)") ?? 0 }
            return [.size(side: side, fps: fps)]

        case "captions":
            let t = try Self.preset(x["preset"] as? String), only = x["clip"] == nil ? nil : Set(try await clips(x))
            let words = await words()
            let r = only == nil ? try part(x).flatMap(now.named) : nil
            return [.captions(EditCommand.CaptionPlan(language: x["language"] as? String ?? now.captionTracks.first?.language ?? "cs", style: try Patch.apply(try values(), to: t.style, known: Self.styleKeys, "the caption style"),
                                                      template: t.id, words: words, clips: only, part: r, seed: UUID()))]
        case "caption_style":
            let all = x["track"] as? String == "all", k = all ? 0 : Int(try maybe("track") ?? 1) - 1
            guard now.captionTracks.indices.contains(k) else { throw EditError(now.captionTracks.isEmpty ? "there are no captions yet" : "there are caption tracks 1 to \(now.captionTracks.count)") }
            let t = try (x["preset"] as? String).map { try Self.preset($0) }, like = try (x["like"] as? String).map { try style(of: $0) }, set = try values(), scale = try maybe("scale")
            return try (all ? Array(now.captionTracks.indices) : [k]).map { k in
                let c = now.captionTracks[k], new = try Self.look(set, scale, on: like.map { Self.dressed(c.style, as: $0) } ?? t?.style ?? c.style, "the caption style")
                if (c.style.lines, c.style.maxChars, c.style.punctuation, c.style.naturalBreaks) != (new.lines, new.maxChars, new.punctuation, new.naturalBreaks) {
                    notes.append("this look has other lines, so they were cut anew and have new names: read them with look before you correct texts, in another call")
                }
                return .captionStyle(track: k, new, template: like != nil ? nil : t?.id ?? c.templateID)
            }
        case "translate": return [try await translate(x, track: Int(try maybe("track") ?? 1) - 1, instead: try yes("instead") ?? false)]
        case "delete_captions": return [.deleteCaptionTrack(Int(try maybe("track") ?? 1) - 1)]
        case "text_style":
            let texts = now.overlays.filter { if case .text = $0.kind { true } else { false } }
            let ids = x["layer"] as? String == "all" ? texts.map(\.id) : try (x["layer"] as? [String] ?? [try text("layer")]).map { try named($0) }
            let like = x["like"] as? String, base = try like.map { try style(of: $0) } ?? (x["preset"] as? String).map { try Self.preset($0).style }
            var set = try values()
            // (a text has its place on the layer, not in its look)
            let place = (x: set.removeValue(forKey: "x"), y: set.removeValue(forKey: "y")), scale = try maybe("scale"), look = set
            for v in [place.x, place.y] where v != nil && !(v is NSNumber) { throw EditError("\"x\" and \"y\" are parts of the picture from the left top, 0.5 is the middle") }
            return try ids.flatMap { id -> [EditCommand] in
                guard let o = texts.first(where: { $0.id == id }) else { throw EditError("\(doc.name(id)) is not a text") }
                let new = try Self.look(look, scale, on: base.map { like == "captions" ? Self.dressed(o.style, as: $0) : $0 } ?? o.style, "the text style")
                let (px, py) = ((place.x as? NSNumber)?.doubleValue, (place.y as? NSNumber)?.doubleValue)
                return (new == o.style && (px != nil || py != nil) ? [] : [.textStyle(layer: id, new)]) + (px == nil && py == nil ? [] : [.placeText(layer: id, x: px ?? o.transform.x + 0.5, y: py ?? o.transform.y + 0.5)])
            }
        case "caption": return [.caption(line: try thing("line"), text: Self.rows(try text("text")))]
        case "delete_caption": return [.deleteCaption(line: try thing("line"))]
        case "text":
            let (id, at) = try moment()
            return [.addText(new: try newID(x), text: Self.rows(try text("text")), clip: id, at: at, length: try maybe("length") ?? stay?.long ?? number("length"))]
        case "gif": return [try await gif(x, at: try moment(), long: try maybe("length") ?? stay?.long, place: (try maybe("x"), try maybe("y")), size: try maybe("size"), turn: try maybe("turn"))]
        case "delete_layer":
            let id = try thing("layer"), under = now.overlays.first { $0.tag?.title == true && $0.tag?.group == id && $0.id != id }
            return [.deleteLayer(id)] + (under.map { [.deleteLayer($0.id)] } ?? [])
        case "lower_third": return try await lowerThird(x)
        case "name_style":
            let old = now.nameDress
            guard var d = old else { throw EditError("there are no names on the picture yet. Add one with lower_third, then name_style changes how all of them look") }
            let color = try (x["color"] as? String).map { try Self.color($0) }
            if let l = x["look"] {
                guard let look = (l as? String).flatMap(LowerThird.Look.init) else { throw EditError("\"look\" is \(LowerThird.Look.allCases.map(\.rawValue).joined(separator: ", "))") }
                let new = LowerThird.dress(look, color, for: now.canvas)
                (d.name, d.title) = (new.name, new.title)
            } else if let color {
                // the color belongs to whatever has one in this look
                if !d.name.box { d.title.text = color } else if d.title.box, d.title.boxOpacity > 0.95 { (d.title.boxColor, d.title.text) = (color, LowerThird.ink(color)) } else { (d.name.boxColor, d.name.text) = (color, LowerThird.ink(color)) }
            }
            if let s = try maybe("scale") {
                guard s > 0.3, s < 4 else { throw EditError("\"scale\" is how many times bigger, like 1.2") }
                (d.name.size, d.title.size) = (d.name.size * s, d.title.size * s)
            }
            var set = try values()
            for k in ["size", "x", "y"] where set.removeValue(forKey: k) != nil { throw EditError("names have \"scale\", \"side\" and \"y\" next to \"set\", not \"\(k)\" in it") }
            (d.name, d.title) = (try Self.look(set, nil, on: d.name, "the look of names"), try Self.look(set, nil, on: d.title, "the look of names"))
            for (key, path) in [("in", \AnimPair.inAnim), ("out", \AnimPair.outAnim)] where x[key] != nil {
                guard let a = (x[key] as? String).flatMap(MotionAnim.init), MotionAnim.animations.contains(a) else { throw EditError("\"\(key)\" is \(MotionAnim.animations.map(\.rawValue).joined(separator: ", "))") }
                d.anim[keyPath: path] = a
            }
            if let y = try maybe("y") {
                guard y > 0.1, y <= 1 else { throw EditError("\"y\" is where the names end, 0.1 to 1 of the height") }
                d.bottom = y
            } else if let old, now.namesAreFree(old) { d.bottom = await bestSpot(now, d) }
            return [.nameStyle(d, side: try Self.side(x))]
        case _ where Self.shapes.contains(what): return try await shape(x, what)
        default: throw EditError("there is no edit \"\(what)\". " + Self.help)
        }
    }

    private static func side(_ x: [String: Any]) throws -> NameTag.Side? {
        guard let s = x["side"] else { return nil }
        guard let side = (s as? String).flatMap(NameTag.Side.init) else { throw EditError("\"side\" is left, center or right") }
        return side
    }

    private static func color(_ s: String) throws -> RGBA {
        let hex = s.hasPrefix("#") ? s.dropFirst() : s[...]
        guard hex.count == 6, let v = Int(hex, radix: 16) else { throw EditError("\"color\" is like #e4ff5a") }
        return RGBA(r: Double(v >> 16) / 255, g: Double(v >> 8 & 255) / 255, b: Double(v & 255) / 255)
    }

    /// Footage of the project, or one of the person's own things (T1), by its short name.
    private func file(_ name: String) throws -> Spoken { try OwnThing.find(name, in: OwnThing.load())?.spoken ?? doc.file(name) }

    /// A GIF of the app or one of the person's own things over the picture.
    private mutating func gif(_ x: [String: Any], at m: (clip: UUID, at: Double), long: Double?, place: (x: Double?, y: Double?), size: Double?, turn: Double?) async throws -> EditCommand {
        let made = x["src"] as? String
        guard let name = made ?? x["name"] as? String else { throw EditError("\"name\" is missing: \(GifItem.app.map(\.call).joined(separator: ", ")), or one of the person's own things like T1 (see library)") }
        for v in [place.x, place.y].compactMap({ $0 }) where !(0...1).contains(v) { throw EditError("\"x\" and \"y\" are parts of the picture from the left top, 0.5 is the middle") }
        if let size, !(0.02...4).contains(size) { throw EditError("\"size\" is a part of the picture, 0.02 to 4") }
        let color = try (x["color"] as? String).map { try Self.color($0) }, id = try newID(x)
        let from = now.clips.firstIndex { $0.id == m.clip }.map { now.clipStarts[$0] + now.clips[$0].retime.local(atSource: m.at) } ?? 0
        let room = max(0.5, now.duration - from)
        func pose(_ t: inout ClipTransform) {
            if let v = place.x { t.x = v - 0.5 }
            if let v = place.y { t.y = v - 0.5 }
            if let turn { t.rotation = turn * .pi / 180 }
        }
        var o: Overlay
        if let made {
            var c = try await ownGif(made, x).asMark(on: now.canvas.aspect)
            // (it goes round as long as it is there)
            c.outPoint = min(c.sourceDuration, c.inPoint + (long ?? GifLoop.startLength(loop: c.loop ?? 1, atLeast: min(Defaults.layerLength, room), most: room)))
            if let size { c.transform.scale = size }
            pose(&c.transform)
            o = Overlay.of(c, at: 0, canvas: now.canvas.aspect)
        } else if let g = GifItem.app.first(where: { $0.call.lowercased() == name.lowercased() }) {
            if case .dance(let d) = g { o = try await d.danced(long, room: room, tempo: now.tempo) } else { o = g.drawn(long ?? Defaults.layerLength, color: color ?? .lime)! }
            if let size { o.transform.scale = size / Overlay.fresh }
            pose(&o.transform)
        } else if let t = OwnThing.find(name, in: OwnThing.load()) {
            guard t.kind != .sound else { throw EditError("\(name) is a sound, put it in with music") }
            guard FileManager.default.fileExists(atPath: Paths.mediaURL(t.file).path) else { throw EditError("the file of \(name) is missing") }
            var c = t.layer(on: now.canvas.aspect)
            if let long { c.outPoint = min(c.sourceDuration, c.inPoint + long) }
            if let size { c.transform.scale = size }
            pose(&c.transform)
            o = Overlay.of(c, at: 0, canvas: now.canvas.aspect)
        } else {
            throw EditError("there is no GIF \"\(name)\", only \(GifItem.app.map(\.call).joined(separator: ", ")), and the person's own things: \(OwnThing.said(OwnThing.load()))")
        }
        o.id = id
        return .addPicture(o, clip: m.clip, at: m.at)
    }

    /// Somebody's name on a clip, dressed like the ones that are there already.
    private mutating func lowerThird(_ x: [String: Any]) async throws -> [EditCommand] {
        func words(_ k: String) throws -> String? {
            guard let v = x[k] else { return nil }
            guard let s = v as? String else { throw EditError("\"\(k)\" is a text") }
            let t = s.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
            guard t.count <= 80 else { throw EditError("\"\(k)\" is one short row, 80 letters at most") }
            return t
        }
        var name = try words("name"), title = try words("title"), side = try Self.side(x), gone: [EditCommand] = []
        let i: Int, start: Double
        func number(_ k: String) throws -> Double? {
            guard let v = x[k], v as? String != "start" else { return nil }
            guard let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { throw EditError("\"\(k)\" has to be a number in lower_third") }
            return n.doubleValue
        }
        var length = try number("length")
        if let l = x["layer"] as? String {
            let id = try own[l] ?? doc.id(l)
            guard let g = now.overlays.first(where: { $0.id == id })?.tag?.group, let pair = now.names.first(where: { now.overlays[$0.name].tag?.group == g }) else { throw EditError("\(l) is not a name, that is what lower_third adds") }
            let old = now.overlays[pair.name], under = pair.title.map { now.overlays[$0] }
            (name, title, side, length) = (name ?? old.words, title ?? under?.words, side ?? old.tag?.side, length ?? old.duration)
            gone = [.deleteLayer(old.id)] + (under.map { [.deleteLayer($0.id)] } ?? [])
            guard let k = now.clips.indices.last(where: { now.clipStarts[$0] <= old.start + 0.001 }) else { throw EditError("no clip plays under \(l)") }
            (i, start) = (k, old.start)
        } else {
            guard let c = x["clip"] as? String else { throw EditError("\"clip\" is missing in lower_third") }
            let id = try own[c] ?? UUID(uuidString: c) ?? doc.id(c)
            guard let k = now.clips.firstIndex(where: { $0.id == id }) else { throw EditError("the clip is not on the timeline any more") }
            let clip = now.clips[k]
            if let at = try number("at") {
                guard at >= clip.inPoint - 0.001, at < clip.outPoint else { throw EditError("\(c) plays \(clip.span), not \(at.short)") }
                start = now.clipStarts[k] + clip.retime.local(atSource: at)
            } else { start = now.clipStarts[k] + (clip.duration > 3 ? 0.4 : 0) }
            i = k
        }
        guard let name, !name.isEmpty else { throw EditError("\"name\" is missing in lower_third") }
        // the name stays while the same footage goes on, also over cuts in it, and is gone before somebody else comes
        var last = i
        while last + 1 < now.clips.count, now.clips[last + 1].mediaFile == now.clips[i].mediaFile { last += 1 }
        let room = now.clipStarts[last] + now.clips[last].duration - start
        guard room >= 1 else { throw EditError("only \(room.short) s of this footage are left there, a name needs 1 s at least and 3 s to be read well. Begin sooner or take a longer clip") }
        let want = length ?? 4.5, long = min(want, room)
        guard want >= 1, want <= 60 else { throw EditError("a name shows for 1 to 60 s") }
        if long < want - 0.05, length != nil || long < 2.5 { notes.append("the name \(name) shows only for \(long.short) s, then other footage comes") }
        let others = now.names.map { now.overlays[$0.name] }.filter { o in !gone.contains(.deleteLayer(o.id)) && o.start < start + long - 0.05 && o.end > start + 0.05 }
        let at = side ?? now.names.last.flatMap { now.overlays[$0.name].tag?.side } ?? .left
        if let o = others.first(where: { $0.tag?.side == at || $0.tag?.side == .center || at == .center }) {
            throw EditError("the name \(o.words) is there from \(o.start.short) to \(o.end.short) s of the timeline. Say \"side\":\"\(o.tag?.side == .left ? "right" : "left")\", or another time")
        }
        var dress = now.nameDress ?? LowerThird.dress(.plain, for: now.canvas)
        let clip = now.clips[i], new = try newID(x)
        func made() -> LowerThird { LowerThird(new: new, name: name, title: title ?? "", clip: clip.id, at: clip.retime.source(atLocal: start - now.clipStarts[i]), length: long, side: at, dress: dress) }
        // all names on the line that is the best for all of them, unless somebody chose another
        var with = now
        for g in gone { try with.apply(g) }
        let alone = with.names.isEmpty
        try with.apply(.lowerThird(made()))
        guard alone || now.namesAreFree(dress) else { return gone + [.lowerThird(made())] }
        let best = await bestSpot(with, dress)
        guard abs(best - dress.bottom) > 0.001 else { return gone + [.lowerThird(made())] }
        dress.bottom = best
        notes.append(Self.moved(best, now.canvas))
        return gone + [.lowerThird(made())] + (alone ? [] : [.nameStyle(dress, side: nil)])
    }

    /// The best line for the names of a project, by the captions and by the faces that were measured.
    private func bestSpot(_ p: Project, _ d: LowerThird.Dress) async -> Double {
        let spoken = doc.spoken
        for n in p.names { for (c, start) in zip(p.clips, p.clipStarts) where !c.isGap && c.reversed == nil {
            let o = p.overlays[n.name], a = max(o.start, start) - start, b = min(o.end, start + c.duration) - start
            guard b > a, let s = spoken.first(where: { $0.media == c.mediaFile }) else { continue }
            await Footage.glimpse(s, c.retime.source(atLocal: a), c.retime.source(atLocal: b))
        } }
        return p.bestSpot(d) { o in p.faces(during: o) { m in spoken.first { $0.media == m }.flatMap(Footage.known) } }
    }
    private static func moved(_ y: Double, _ c: Canvas) -> String { "the names are \(y < 0.4 ? "at the top" : "at y \(y.short)"), where they lie neither over the captions nor over a face. name_style with \"y\" puts them elsewhere" }

    /// The way look shows a new row (" / ") means one here too.
    private static func rows(_ s: String) -> String { s.replacingOccurrences(of: " / ", with: "\n") }

    /// Dressed like another text, and still the size, the place and the rows it had: a title over the picture and a
    /// line under it wear the same thing, they don't become each other.
    private static func dressed(_ s: CaptionStyle, as other: CaptionStyle) -> CaptionStyle {
        var n = other
        (n.size, n.x, n.y, n.rotation) = (s.size, s.x, s.y, s.rotation)
        (n.lines, n.maxChars, n.punctuation, n.naturalBreaks, n.anim) = (s.lines, s.maxChars, s.punctuation, s.naturalBreaks, s.anim)
        return n
    }

    /// Some values of a text's look changed, and nonsense refused: a size of 50 was once taken as it was and nobody saw it.
    private static func look(_ set: [String: Any], _ scale: Double?, on s: CaptionStyle, _ what: String) throws -> CaptionStyle {
        var n = try Patch.apply(set, to: s, known: styleKeys, what)
        if let scale {
            guard scale > 0.1, scale < 10 else { throw EditError("\"scale\" is how many times bigger, like 1.3") }
            n.size *= scale
        }
        func within(_ key: String, _ v: Double, _ a: Double, _ b: Double, _ why: String) throws {
            guard set[key] == nil && (key != "size" || scale == nil) || (v >= a && v <= b) else { throw EditError("\"\(key)\" of \(v.short3) can't be right: it is \(why)") }
        }
        try within("size", n.size, 0.015, 0.3, "a part of the shorter side of the picture, usually 0.05 to 0.12 (now \(s.size.short3)). \"scale\":1.3 next to \"set\" makes it 1.3 times bigger")
        try within("y", n.y, 0, 1, "0 at the top, 1 at the bottom")
        try within("x", n.x, -1, 1, "how far from the middle, a part of the width")
        try within("lines", Double(n.lines), 1, 6, "how many rows at most")
        try within("maxChars", Double(n.maxChars), 4, 80, "how many letters in a row at most")
        return n
    }

    /// The look of a text, or of the captions.
    private func style(of name: String) throws -> CaptionStyle {
        if name == "captions" {
            guard let c = now.captionTracks.first else { throw EditError("there are no captions yet") }
            return c.style
        }
        let id = try own[name] ?? doc.id(name)
        guard let o = now.overlays.first(where: { $0.id == id }), case .text = o.kind else { throw EditError("\(name) is not a text") }
        return o.style
    }

    mutating func newID(_ x: [String: Any]) throws -> UUID {
        let id = UUID()
        if let name = x["as"] as? String {
            guard own[name] == nil, (try? doc.id(name)) == nil, (try? doc.file(name)) == nil else { throw EditError("the name \(name) is taken") }
            own[name] = id
        }
        return id
    }

    // MARK: Footage

    private func length(of s: Spoken) throws -> Double {
        if let l = s.length, l > 0 { return l }
        guard let c = now.clips.first(where: { $0.mediaFile == s.media }) ?? doc.project.clips.first(where: { $0.mediaFile == s.media }) else { throw EditError("\(s.name) is not on the timeline any more") }
        return c.sourceDuration
    }

    /// The file in the Media folder: footage of a folder comes in when it is used the first time.
    func bring(_ s: Spoken) async throws -> String {
        guard !FileManager.default.fileExists(atPath: Paths.mediaURL(s.media).path) else { return s.media }
        guard let path = s.path, let key = s.key else { throw EditError("the file of \(s.name) is missing") }
        guard FileManager.default.fileExists(atPath: path) else { throw EditError("\(s.name) is not in its folder any more (\(path))") }
        return try await Footage.copyIn(URL(fileURLWithPath: path), key: key, link: doc.linked)
    }

    /// The cameras and microphones of a podcast found on one clock by their sound.
    private mutating func lineUp(_ src: Any?) async throws -> [EditCommand] {
        let names = src as? [String] ?? (src as? String).map { [$0] }
        var some = try names?.map { try doc.file($0) } ?? Assistant.offered(doc).filter { $0.still != true }
        let base = now.rigBase { m in doc.spoken.first { $0.media == m }?.title ?? m }
        guard base != nil || now.clips.allSatisfy(\.isGap) else { throw EditError("line_up needs an empty timeline or a podcast. Start a new project for it") }
        some.removeAll { s in base?.contains { $0.file == s.media && $0.at != nil } == true }
        guard some.count + (base?.count ?? 0) > 0 else { throw EditError("there is no recording to line up") }
        if base == nil, some.count == 1 {
            // one camera with its own sound is a podcast too
            let s = some[0], l = try await like(s), long = try await length(of: s, Paths.mediaURL(s.media))
            return [.kind(Rig.podcast), .insert(media: s.media, from: 0, to: long, length: long, after: nil, new: UUID(), like: l)]
        }
        var files: [RigAlign.File] = [], made: [String: Clip] = [:]
        for s in some {
            guard s.still != true else { throw EditError("\(s.name) is a photo") }
            let url = Paths.mediaURL(try await bring(s))
            let sound = Footage.kind(url) == .sound, length = try await length(of: s, url)
            var c = Clip(mediaFile: s.media, sourceDuration: length)
            if !sound, let l = try await like(s) { (c.aspect, c.fill, c.filter) = (l.aspect, l.fill, l.filter.map { LookFilter(id: $0) }); c.log = LogCurve.of(c.filter, file: nil) }
            c.motionBlurOn = false
            made[s.media] = c
            files.append(.init(file: s.media, name: s.title ?? s.name, isSound: sound, length: length, aspect: c.aspect, taken: s.taken))
        }
        let meter = Patience.meter
        let parts = try await RigAlign.align(files, known: base ?? [], url: { Paths.mediaURL($0) }) { step in
            Task { @MainActor in
                switch step {
                case .listening(let f): meter?.tell(f * 0.7, "listening")
                case .laying(let k, let n): meter?.tell(0.7 + 0.3 * Double(k) / Double(max(1, n)), "lining up")
                }
            }
        }
        func name(_ f: String) -> String { doc.spoken.first { $0.media == f }?.name ?? f }
        for p in parts where files.contains(where: { $0.file == p.file }) {
            if p.at == nil { notes.append("\(name(p.file)) \(p.name): its sound has nothing in common with the others, it is not on the timeline. Tell the person, they can lay it by hand in the window") }
            else if p.torn { notes.append("\(name(p.file)) was stopped on the way, only a part of it lies right") }
        }
        return [.cameras(parts, made: made, fresh: base == nil)]
    }
    private func length(of s: Spoken, _ url: URL) async throws -> Double {
        if let l = s.length, l > 0 { return l }
        return try await AVURLAsset(url: url).load(.duration).seconds
    }

    /// How a file nobody used yet goes on the timeline: log footage in normal colors, filling the picture.
    mutating func like(_ s: Spoken) async throws -> EditCommand.NewClip? {
        _ = try await bring(s)
        guard !now.clips.contains(where: { $0.mediaFile == s.media }) else { return nil }
        let f: FootageFile
        if let k = Footage.known(s) { f = k } else { f = try await Footage.quick(Paths.mediaURL(s.media)) }
        guard f.kind != .sound else { throw EditError("\(s.name) is a sound, put it in with music") }
        if let p = f.problem { throw EditError("\(s.name) can't be used: \(p)") }
        let aspect = f.height > 0 ? Double(f.width) / Double(f.height) : nil
        return EditCommand.NewClip(aspect: aspect, still: f.kind == .photo || s.still == true, fill: aspect.map { abs($0 / now.canvas.aspect - 1) > 0.01 } ?? false, filter: f.filter)
    }

    /// A wide picture in a tall video follows the one who talks: how far to the side it has to go.
    static func onSpeaker(_ f: FootageFile, _ from: Double, _ to: Double, zoom: Double, canvas: Double) -> Double? {
        guard f.height > 0, let x = f.speaker(from, to) else { return nil }
        let wide = max(1, Double(f.width) / Double(f.height) / canvas) * zoom
        // (never past the edge of the picture)
        return min(max((0.5 - x) * wide, -(wide - 1) / 2), (wide - 1) / 2)
    }

    private func reframe(_ id: UUID, _ s: Spoken, _ from: Double, _ to: Double, after put: EditCommand) async -> [EditCommand] {
        var p = now
        if let f = Footage.known(s), f.unseen == true, Double(f.width) / Double(max(1, f.height)) > now.canvas.aspect * 1.2 { await Footage.glimpse(s, from, to) }
        guard let f = Footage.known(s), f.height > 0, Double(f.width) / Double(f.height) > now.canvas.aspect * 1.2, (try? p.apply(put)) != nil,
              let c = p.clips.first(where: { $0.id == id }), c.fill, var t = Optional(c.transform), let x = Self.onSpeaker(f, from, to, zoom: t.scale, canvas: p.canvas.aspect), abs(x - t.x) > 0.01 else { return [] }
        t.x = x
        return [.frame(clip: id, fill: true, t)]
    }

    /// What is known about the footage of a clip.
    private func facts(_ c: Clip) async -> FootageFile? {
        if let f = doc.spoken.first(where: { $0.media == c.mediaFile }).flatMap(Footage.known) { return f }
        return try? await Footage.measure(Paths.mediaURL(c.mediaFile), words: true)
    }

    /// The clips an edit is about, in their order on the timeline: a name, a list, all, or what they are like.
    mutating func clips(_ x: [String: Any]) async throws -> [UUID] {
        if let s = x["clip"] as? String, s != "all" { return [try own[s] ?? UUID(uuidString: s) ?? doc.id(s)] }
        // (everything, or what something is like: only as far as the part goes. Named clips are what was meant)
        let r = x["clip"] is [String] ? nil : try part(x), some = r.map { inPart($0, x["do"] as? String ?? "") } ?? now.clips
        if x["clip"] as? String == "all" { return some.map(\.id) }
        if let list = x["clip"] as? [String] {
            guard !list.isEmpty else { throw EditError("\"clip\" is an empty list") }
            return try list.map { try own[$0] ?? doc.id($0) }
        }
        guard let like = x["clip"] as? [String: Any], !like.isEmpty else { throw EditError("\"clip\" is missing: a name, a list, \"all\" or what the clips are like") }
        let known: Set<String> = ["src", "night", "talk", "words", "only_noise", "log", "faces", "tag", "shot_after", "shot_before"]
        if let no = like.keys.first(where: { !known.contains($0) }) { throw EditError("clips can't be chosen by \"\(no)\", only by \(known.sorted().joined(separator: ", "))") }
        func minutes(_ k: String) throws -> Int? {
            guard let v = like[k] else { return nil }
            let p = (v as? String)?.split(separator: ":").compactMap { Int($0) } ?? []
            guard p.count == 2, (0..<24).contains(p[0]), (0..<60).contains(p[1]) else { throw EditError("\"\(k)\" is a time like 18:30") }
            return p[0] * 60 + p[1]
        }
        let after = try minutes("shot_after"), before = try minutes("shot_before")
        let src = try (like["src"] as? [String] ?? (like["src"] as? String).map { [$0] })?.map { try doc.file($0).media }
        var out: [UUID] = [], tips: [String] = []
        func name(_ id: UUID) -> String { own.first { $0.value == id }?.key ?? doc.name(id) }
        for c in some {
            if let src, !src.contains(c.mediaFile) { continue }
            // (a plain card is no footage: "without faces" doesn't mean it)
            if src == nil, c.mediaFile.hasPrefix(Footage.cardName) { continue }
            guard let f = await facts(c) else { continue }
            func inside(_ a: Double, _ b: Double) -> Bool { a < c.outPoint - 0.05 && b > c.inPoint + 0.05 }
            let is_: [String: Bool] = [
                "night": f.night == true, "log": f.log?.contains("Log") == true, "faces": f.moments.contains { $0.faces > 0 && $0.at >= c.inPoint && $0.at <= c.outPoint },
                "talk": f.talk.contains { inside($0.from, $0.to) }, "words": f.words.contains { inside($0.from, $0.to) },
                "only_noise": !f.hasSound || f.noise(c.inPoint, c.outPoint),
            ]
            if let odd = is_.keys.first(where: { like[$0] != nil && !(like[$0] is Bool) }) { throw EditError("\"\(odd)\" is true or false") }
            guard is_.allSatisfy({ k, v in (like[k] as? Bool).map { $0 == v } ?? true }) else { continue }
            if let t = like["tag"] as? String, !f.tags.contains(where: { $0.contains(t.lowercased()) }) { continue }
            if after != nil || before != nil {
                guard let d = f.shot else { continue }
                let t = Calendar.current.component(.hour, from: d) * 60 + Calendar.current.component(.minute, from: d)
                if let after, t < after { continue }
                if let before, t >= before { continue }
            }
            out.append(c.id)
            if like["only_noise"] as? Bool == true, let s = f.sounds.first(where: { inside($0.from, $0.to) }) { tips.append("\(name(c.id)) may have \(s.name) in it (\(Int(s.sure * 100)) % sure)") }
        }
        // (nothing to mute is no reason to refuse the rest of the job)
        let said = like.keys.sorted().map { k in "\(k) \((like[k] as? Bool).map { "\($0)" } ?? "\(like[k]!)")" }.joined(separator: ", "), what = x["do"] as? String ?? ""
        notes.append(out.isEmpty ? "no clip is like \(said), so nothing was done with \"\(what)\"" : "\(what) with \(said): \(out.map(name).joined(separator: ", "))\(tips.isEmpty ? "" : ". " + tips.joined(separator: ", "))")
        return out
    }

    /// Clips that lie in a part. A transition belongs to a cut inside it, and only a clip that lies in it whole is deleted.
    private func inPart(_ r: ClosedRange<Double>, _ what: String) -> [Clip] {
        zip(now.clips, now.clipStarts).filter { c, a in
            let b = a + c.duration
            switch what {
            case "transition": return a > r.lowerBound + 0.02 && a < r.upperBound - 0.02
            case "delete": return a > r.lowerBound - 0.05 && b < r.upperBound + 0.05
            default: return !c.isGap && Project.lies(a, b, in: r)
            }
        }.map(\.0)
    }

    // MARK: Looks by name

    /// "none" is nil. An imported LUT goes by the name of its file.
    static func filter(_ name: String) throws -> String? {
        if name == "none" { return nil }
        let n = name.lowercased(), all = FilterLibrary.builtIn + FilterLibrary.appleLog + FilterLibrary.sonyLog, luts = LUTLibrary.files()
        if let f = all.first(where: { $0.id.lowercased() == n || $0.name.lowercased() == n }) { return f.id }
        if let l = luts.first(where: { [$0.lowercased(), ($0 as NSString).deletingPathExtension.lowercased(), LUTLibrary.title($0).lowercased(), "lut:" + $0.lowercased()].contains(n) }) { return "lut:" + l }
        throw EditError("there is no filter or LUT \"\(name)\". Filters: \(all.map(\.id).joined(separator: ", ")). Imported LUTs: \(luts.isEmpty ? "none" : luts.map(LUTLibrary.title).joined(separator: ", "))")
    }

    /// Everything that can be named: the person's own first.
    static func library() -> String {
        let own = Set(CaptionTemplate.builtIns.map(\.name)), mine = TemplateStore.load().filter { !own.contains($0.name) }, luts = LUTLibrary.files().map(LUTLibrary.title)
        return """
        caption presets of the person: \(mine.isEmpty ? "none" : mine.map(\.name).joined(separator: ", "))
        caption presets of the app: \(CaptionTemplate.builtIns.map(\.name).joined(separator: ", "))
        imported LUTs: \(luts.isEmpty ? "none" : luts.joined(separator: ", "))
        filters: \(FilterLibrary.builtIn.map { "\($0.id) (\($0.name))" }.joined(separator: ", "))
        log to normal colors: \((FilterLibrary.appleLog + FilterLibrary.sonyLog).map(\.id).joined(separator: ", "))
        effects: \(FXKind.allCases.map { "\($0)" }.joined(separator: ", ")) (glow, halation, grain, vignette are in adjust)
        transitions: \((MotionAnim.transitions.map(\.rawValue) + CutStyleKind.allCases.map(\.rawValue)).joined(separator: ", "))
        \(always())
        """
    }
    /// The two folders the person has in every project.
    static func always() -> String {
        """
        GIFs and arrows, in every project (edit "gif"): to point at something: \(GifItem.pointing.map(\.call).joined(separator: ", ")); the app's green guy and his friends: \(GifItem.bombo.map(\.call).joined(separator: ", "))
        the person's own things, in every project: \(OwnThing.said(OwnThing.load()))
        """
    }

    static func preset(_ name: String?) throws -> CaptionTemplate {
        let all = TemplateStore.load() + CaptionTemplate.builtIns
        guard let name else { return all[0] }
        guard let t = all.first(where: { $0.name.lowercased() == name.lowercased() }) else {
            throw EditError("there is no caption preset \"\(name)\", only \(all.map(\.name).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator: ", "))")
        }
        return t
    }

    private static let styleKeys = ["fontName", "fontWeight", "wordColors", "shadowColor", "boxRadius", "wordBox", "mixFontName", "mixFontWeight", "boxTight", "activeColors", "boxPadX", "boxPadY", "stacked", "wordBoxSlide", "vhs", "rules"]

    /// An effect with some values changed. Its values lie one level deeper than its kind.
    private static func patched(_ fx: ClipFX, _ set: [String: Any], _ what: String) throws -> ClipFX {
        guard let d = try JSONSerialization.jsonObject(with: JSONEncoder().encode(fx)) as? [String: Any], let k = d.keys.first(where: { $0 != "kind" }), let old = d[k] as? [String: Any] else { throw EditError("\(what) has nothing to set") }
        if let no = set.keys.first(where: { old[$0] == nil }) { throw EditError("\(what) has no \"\(no)\", only \(old.keys.sorted().joined(separator: ", "))") }
        return try Patch.apply([k: set], to: fx, what)
    }

    // MARK: Beats and sound

    /// The ends of these clips on the beats of the song under them. Speech is never cut for a beat, unless the clip was
    /// named.
    private mutating func toBeat(_ ids: Set<UUID>, every n: Int, listed: Bool) async throws -> [EditCommand] {
        guard n >= 1, n <= 16 else { throw EditError("\"every\" is 1 to 16 beats") }
        var p = now, out: [EditCommand] = [], left: [String] = [], met = false
        for id in now.clips.map(\.id) where ids.contains(id) {
            guard let i = p.clips.firstIndex(where: { $0.id == id }) else { continue }
            let c = p.clips[i], start = p.clipStarts[i], end = start + c.duration
            guard !c.hasCurve, let g = await SongGrid.at(max(start, end - 0.05), in: p) else { continue }
            met = true
            if !listed, c.volume > 0.001, let f = await facts(c), f.words.contains(where: { $0.from < c.outPoint && $0.to > c.inPoint }) { continue }
            var t = g.nearest(end, step: Double(n))
            if t - start < g.beat * 0.9 { t = g.nearest(start + g.beat * Double(n), step: 1) }
            var to = c.inPoint + (t - start) * c.rate
            while to > c.sourceDuration + 0.001, to - c.inPoint > g.beat { to -= g.beat * c.rate }
            guard to <= c.sourceDuration + 0.001, to - c.inPoint >= 0.1 else { left.append(doc.name(id)); continue }
            guard abs(to - c.outPoint) > 0.002 else { continue }
            let e = EditCommand.range(clip: id, from: c.inPoint, to: min(to, c.sourceDuration))
            try p.apply(e)
            out.append(e)
        }
        guard met else { throw EditError("no song plays under these clips") }
        if !left.isEmpty { notes.append("no footage left to reach a beat: \(left.joined(separator: ", "))") }
        if out.isEmpty { notes.append("these clips end on beats already") }
        return out
    }

    /// Music goes to the end of the video and not past it, and a mixed project stays mixed.
    private mutating func keepSound() async throws {
        guard !steps.isEmpty else { return }
        // captions that came under the names, or another shape of the video: all names go where they are not in the way
        let moves = steps.contains { s in switch s.command { case .captions, .captionStyle, .canvas: true; default: false } }
        if moves, var d = now.nameDress, now.namesAreFree(d) || doc.project.nameDress.map(doc.project.namesAreFree) == true {
            let best = await bestSpot(now, d)
            if abs(best - d.bottom) > 0.001 {
                d.bottom = best
                try did(.nameStyle(d, side: nil), 0, "", loose: true)
                notes.append(Self.moved(best, now.canvas))
            }
        }
        // (a microphone of a podcast is no song: its pieces lie where the talk is)
        let end = now.duration, was = doc.project, talk = now.isRigged ? Set(now.rig!.parts.map(\.file)) : []
        for a in now.audio where end > a.start + 0.1 && a.reverse == nil && !talk.contains(a.file) {
            var s = EditCommand.SoundSet(from: a.inPoint, length: a.duration, volume: a.volume, fadeIn: a.fadeIn ?? 0, fadeOut: a.fadeOut ?? 0)
            let ran = was.audio.first { $0.id == a.id }.map { abs($0.end - was.duration) < 0.05 } ?? false
            if a.end > end + 0.02 { s.length = end - a.start } else if ran, a.end < end - 0.02 { s.length = min(end - a.start, (a.sourceDuration - a.inPoint) / a.speed) } else { continue }
            if s.length > 6, s.fadeOut < 0.01 { s.fadeOut = 1.5 }
            try did(.sound(a.id, s), 0, "", loose: true)
        }
        if now.mixIsOld, let m = now.autoMix {
            try did(.mix(try await Mixing.again(now, m, spoken: doc.spoken)), 0, "", loose: true)
        }
    }
}

/// The beats of the song that plays at some moment, in timeline seconds.
struct SongGrid {
    let item: AudioItem, song: FootageFile.Song
    var beat: Double { 60 / song.bpm / item.speed }

    /// The line nearest to `t`, lines every `step` beats from a bar line.
    func nearest(_ t: Double, step: Double) -> Double {
        let bar = item.start + (song.bar - item.inPoint) / item.speed, s = beat * step
        return bar + ((t - bar) / s).rounded() * s
    }

    @MainActor
    static func at(_ t: Double, in p: Project) async -> SongGrid? {
        for a in p.audio where !a.isOff && a.reverse == nil && t >= a.start - 0.02 && t < a.start + max(a.duration, (a.sourceDuration - a.inPoint) / a.speed) {
            if let f = try? await Footage.measure(Paths.mediaURL(a.file)), let s = f.song, s.sure > 0.3 { return SongGrid(item: a, song: s) }
        }
        return nil
    }
}

/// Listens to everything that plays in a project, for the mix.
@MainActor
enum Mixing {
    /// The same part of the same file sounds the same.
    private static var heard: [String: AutoMixSource] = [:]

    /// The mix a project has, measured again: for what it was made for.
    static func again(_ p: Project, _ m: AutoMixState, _ settings: AutoMixSettings? = nil, spoken: [Spoken]) async throws -> AutoMixState {
        let back = Set(m.sources.filter { $0.isClip && $0.category == .effects && $0.guessed != .effects }.map(\.id))
        var new = try await measure(p, settings ?? m.settings, background: back, spoken: spoken, part: m.part)
        new.whole = m.whole
        return new
    }

    /// Only what lies in a stretch of the timeline. Volumes belong to whole clips, so those that lie in it get theirs
    /// whole; music goes down only under what is said in the stretch (and where it did before).
    static func measure(_ p: Project, _ settings: AutoMixSettings, background: Set<UUID>, spoken: [Spoken], in r: ClosedRange<Double>) async throws -> AutoMixState {
        let ids = p.things(in: r).union(p.ears.filter { $0.pieces.contains { Project.lies($0.start, $0.end, in: r) } }.map(\.id)), new = p.mixParts(in: r)
        let part = p.autoMix == nil ? new : p.autoMix?.part.map { AutoMixPart.merged($0 + new) }
        var m = try await measure(p, settings, background: background, spoken: spoken, part: part, of: ids)
        m.only = ids
        m.whole = p.autoMix?.whole
        return m
    }

    static func measure(_ p: Project, _ settings: AutoMixSettings, background: Set<UUID>, spoken: [Spoken], part: [AutoMixPart]? = nil, of ids: Set<UUID>? = nil) async throws -> AutoMixState {
        await SpeechCleanup.shared.prepare(p)
        var sources: [AutoMixSource] = [], state = AutoMixState(settings: settings, sources: [], ducks: [])
        state.part = part
        for i in p.mixed(by: state) where ids?.contains(i.id) ?? true {
            let key = "\(i.url.path)|\(i.sourceStart.short)|\(i.sourceEnd.short)|\((i.timelineEnd - i.timelineStart).short)"
            guard var s = heard[key] else {
                guard let s = await AutoMixAnalyzer.measure(i) else { continue }
                heard[key] = s
                sources.append(sorted(s, i))
                continue
            }
            s.id = i.id
            sources.append(sorted(s, i))
        }
        for e in p.ears where ids?.contains(e.id) ?? true { if let s = await measure(e, in: p) { sources.append(s) } }
        guard !sources.isEmpty else { throw EditError("there is no sound to mix yet") }

        /// The measured sound at its place now.
        func sorted(_ s: AutoMixSource, _ i: AutoMixAnalyzer.Input) -> AutoMixSource {
            var s = s
            let by = i.timelineStart - s.span.start
            s.name = i.name
            // (the volume from before the first mix, to go back to)
            let was = p.autoMix?.sources.first { $0.id == i.id }
            s.before = was?.before ?? i.volume
            s.span = TimeSpan(start: i.timelineStart, end: i.timelineEnd)
            s.speech = s.speech.map { TimeSpan(start: $0.start + by, end: $0.end + by) }
            // a short sentence is easily heard as a noise, the words in it say what it is
            if i.isClip, s.category != .dialogue, let c = p.clips.first(where: { $0.id == i.id }), let t = talk(c, spoken, share: s.category == .music ? 0.5 : 0.3) {
                s.guessed = .dialogue
                s.category = .dialogue
                if s.speech.isEmpty { s.speech = AutoMixPlan.merge(t.map { TimeSpan(start: i.timelineStart + $0.start, end: i.timelineStart + $0.end) }, gap: 0.4) }
            }
            // (what is said past the part the mix is for lets the music be)
            if let part {
                let places = p.heard(i.id, part)
                s.speech = s.speech.flatMap { x in (x.start...max(x.start, x.end)).within(places).map { TimeSpan(start: $0.lowerBound, end: $0.upperBound) } }
            }
            // the person's own word is what they said it is
            if background.contains(i.id) { s.category = .effects } else if !i.isClip, i.timelineEnd - i.timelineStart > 8, s.category != .dialogue { (s.guessed, s.category) = (.music, .music) }
            if let was, was.category != was.guessed { s.category = was.category }
            return s
        }
        state.sources = sources
        return state
    }

    /// The words heard in a clip, from its start on the timeline, when they fill at least a `share` of it.
    static func talk(_ c: Clip, _ spoken: [Spoken], share: Double) -> [TimeSpan]? {
        guard let w = spoken.first(where: { $0.media == c.mediaFile })?.words else { return nil }
        let r = c.retime
        let said = w.compactMap { x -> TimeSpan? in
            let a = max(x.from, c.inPoint), b = min(x.to, c.outPoint)
            return b - a > (x.to - x.from) * 0.5 ? TimeSpan(start: r.local(atSource: a), end: r.local(atSource: b)) : nil
        }
        let filled = AutoMixPlan.merge(said, gap: 0.3).reduce(0) { $0 + $1.end - $1.start }
        return said.count > 1 && filled >= share * c.duration ? said : nil
    }
}
