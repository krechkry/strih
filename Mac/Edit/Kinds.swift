import Foundation

/// What a thing on the timeline is there for. The one rule of the whole app: tracks are named and colored by it, Tidy
/// sorts by it, new things find their track by it and a model reads the same names the person sees.
enum TrackKind: Int, CaseIterable, Comparable, Hashable {
    // the picture from the bottom up
    case video, pictures, changes, texts, titles
    // the sound from the top down
    case voice, music, sounds

    static func < (a: TrackKind, b: TrackKind) -> Bool { a.rawValue < b.rawValue }

    var name: String {
        switch self {
        case .video: L("Video", "Video")
        case .pictures: L("B-roll", "Ilustrační")
        case .changes: L("Adjustments", "Vrstvy úprav")
        case .texts: L("Texts and GIFs", "Texty a GIFy")
        case .titles: L("Captions", "Titulky")
        case .voice: L("Voice", "Komentář")
        case .music: L("Music", "Hudba")
        case .sounds: L("Sounds", "Zvuky")
        }
    }

    /// What a file sounds like, when somebody listened to it already: a voice, music or other sounds. nil: nobody knows.
    /// Asked for every sound at every look at the timeline, so it has to be quick.
    nonisolated(unsafe) static var heard: (String) -> TrackKind? = { file in
        Thread.isMainThread ? MainActor.assumeIsolated { Footage.heard(file) } : nil
    }
}

extension AudioItem {
    /// What whoever put it in said it is ("voice", "music", "sounds"). Text in the file, so a newer kind is kept.
    var said: TrackKind? {
        get { switch role { case "voice": .voice; case "music": .music; case "sounds": .sounds; default: nil } }
        set { role = newValue.map { switch $0 { case .voice: "voice"; case .music: "music"; default: "sounds" } } }
    }

    /// A sound nobody knows anything about is music from this length on.
    static let songLength = 20.0
}

extension Overlay {
    /// A picture so small that it is a mark on the video (a logo, an arrow), not a shot.
    func isSmall(_ canvas: Double) -> Bool {
        guard clip == nil, case .image = kind, let a = aspect, a > 0, canvas > 0 else { return false }
        let w = min(1, a / canvas), h = min(1, canvas / a)
        return max(w, h) * transform.scale < 0.5
    }
}

/// What everything on the timeline is, and what the tracks are called by it.
struct Sorts: Equatable {
    var of: [UUID: TrackKind] = [:]
    /// GIFs, arrows and logos among the texts, photos among the illustrations.
    var gifs: Set<UUID> = [], photos: Set<UUID> = []
    /// Tracks with only GIFs and logos on them ("V2").
    var marks: Set<String> = []
    /// Tracks with only one kind of things on them, by their number.
    var pictures: [Int: TrackKind] = [1: .video]
    var sounds: [Int: TrackKind] = [:]
    /// What takes the most of a track, also of one with different things.
    var most: [String: TrackKind] = ["V1": .video]
    /// What stands at the heads of the tracks. By what is on them, or as the person wrote it.
    var names: [String: String] = [:]

    func kind(_ lane: Int, sound: Bool = false) -> TrackKind? { (sound ? sounds : pictures)[lane] }

    /// "B-roll", the next one up "B-roll 2" (sounds: the next one down). An empty one has no kind to be called by.
    func name(_ lane: Int, sound: Bool = false) -> String {
        names[Project.name(lane, sound: sound)] ?? (lane > 1 ? L("Empty", "Prázdná") : sound ? L("Sound", "Zvuk") : TrackKind.video.name)
    }
}

extension Project {
    /// The kind of every thing on the timeline and of the tracks.
    /// `lanes`, `ear`: where everything lies, when it is known already.
    func sorts(lanes: [UUID: Int]? = nil, ear: [UUID: Int]? = nil) -> Sorts {
        var s = Sorts()
        let lane = lanes ?? overlayLanes, ear = ear ?? soundLanes
        for c in clips { s.of[c.id] = .video }
        let up = layerKinds(lane)
        s.of.merge(up) { _, b in b }
        for (l, some) in Dictionary(grouping: overlays, by: { lane[$0.id] ?? 2 }) where l != 1 {
            let k = Set(some.map { up[$0.id]! })
            if k.count == 1 { s.pictures[l] = k.first }
        }
        let heard = soundKinds
        s.of.merge(heard) { _, b in b }
        for (l, some) in Dictionary(grouping: audio, by: { ear[$0.id] ?? 1 }) {
            let k = Set(some.map { heard[$0.id]! })
            if k.count == 1 { s.sounds[l] = k.first }
        }
        for o in overlays {
            switch o.kind {
            case .text, .adjustment: break
            // (a photo put in here is a held picture in a video file)
            case .image where s.of[o.id] == .pictures, .video where s.of[o.id] == .pictures && o.clip?.clip.still == true: s.photos.insert(o.id)
            default: if s.of[o.id] == .texts { s.gifs.insert(o.id) }
            }
        }
        name(&s, lane, ear)
        return s
    }

    /// What takes the most time on a track gives it its name (only a move to another track or a real change of what is
    /// there changes it, not a move along). Two the same are numbered from the line between pictures and sounds.
    private func name(_ s: inout Sorts, _ lane: [UUID: Int], _ ear: [UUID: Int]) {
        var on: [String: [(id: UUID, long: Double)]] = [:], order = ["V1"]
        for o in overlays { on[Self.name(lane[o.id] ?? 2), default: []].append((o.id, o.duration)) }
        for a in audio { on[Self.name(ear[a.id] ?? 1, sound: true), default: []].append((a.id, a.duration)) }
        order += Set(lane.values).subtracting([1]).sorted().map { Self.name($0) } + Set(ear.values).sorted().map { Self.name($0, sound: true) }
        let own = tracks?.names ?? [:], logos = Set(overlays.filter { o in
            if case .image = o.kind { return true }
            return o.kind.mediaFile.map(Clip.isClear) ?? false
        }.map(\.id))
        let talk = rigTracks
        // (names by hand and of cameras are taken, whatever the others are: a number tells them apart. V1 is always the video)
        var taken = Set((Array(own.values) + Array(talk.values)).map { $0.lowercased() })
        for t in order {
            let some = on[t] ?? []
            var sum: [TrackKind: Double] = [:]
            for x in some { sum[s.of[x.id] ?? .video, default: 0] += x.long }
            let k = t == "V1" ? TrackKind.video : sum.max { ($0.value, $1.key.rawValue) < ($1.value, $0.key.rawValue) }?.key ?? .video
            s.most[t] = k
            if let n = own[t] ?? talk[t] {
                if k == .texts, Set(some.filter { s.of[$0.id] == k }.map(\.id)).isSubset(of: s.gifs) { s.marks.insert(t) }
                s.names[t] = n
                continue
            }
            let mine = some.filter { s.of[$0.id] == k }.map(\.id), few = Set(mine)
            var n = k.name
            if k == .texts, few.isSubset(of: s.gifs) {
                s.marks.insert(t)
                n = few.isSubset(of: logos) ? L("Logos", "Loga") : few.isDisjoint(with: logos) ? L("GIFs", "GIFy") : L("GIFs and logos", "GIFy a loga")
            } else if k == .texts, few.isDisjoint(with: s.gifs) { n = L("Texts", "Texty") }
            if k == .pictures, few.isSubset(of: s.photos) { n = L("Photos", "Fotky") }
            if t != "V1", taken.contains(n.lowercased()) { n = (2...).lazy.map { "\(n) \($0)" }.first { !taken.contains($0.lowercased()) } ?? n }
            taken.insert(n.lowercased())
            s.names[t] = n
        }
        for (t, n) in own where s.names[t] == nil { s.names[t] = n }
    }

    /// The cameras and microphones of a podcast are called what they are in its steps.
    private var rigTracks: [String: String] {
        guard isRigged, let rig else { return [:] }
        var out: [String: String] = [:]
        if rig.cameras.count > 1 { for (n, l) in rigLanes { out[Self.name(l)] = L("Camera \(n)", "Kamera \(n)") } }
        let mics = Dictionary(rig.parts.filter(\.isMic).map { ($0.file, $0.number) }, uniquingKeysWith: { a, _ in a }), more = Set(mics.values).count > 1
        for a in audio { if let l = a.lane, let n = mics[a.file] { out[Self.name(l, sound: true)] = more ? L("Microphone \(n)", "Mikrofon \(n)") : L("Microphone", "Mikrofon") } }
        return out
    }

    /// What the person sees at the head of a track.
    func trackName(_ lane: Int, sound: Bool = false) -> String { sorts().name(lane, sound: sound) }

    /// Titles, stickers, GIFs and small pictures are one kind, adjustment layers another. A shot over the video is an
    /// illustration. It is the video itself when nothing plays under it and somebody talks in it, when the first track is
    /// empty altogether, and when it is another camera of a podcast.
    private func layerKinds(_ lane: [UUID: Int]) -> [UUID: TrackKind] {
        guard !overlays.isEmpty else { return [:] }
        let A = canvas.aspect, base = placedClips.map { $0.start...max($0.start, $0.end) }, loud = tracks?.volumes ?? [:]
        let cameras = isPodcast ? Set((rig?.parts ?? []).filter { !$0.isMic }.map(\.file)) : []
        var out: [UUID: TrackKind] = [:], shots: [Overlay] = []
        for o in overlays {
            switch o.kind {
            case .text, .sticker: out[o.id] = .texts
            case .adjustment: out[o.id] = .changes
            case .image where o.isSmall(A): out[o.id] = .texts
            case .video where o.loop != nil: out[o.id] = .texts
            // a logo or another picture with see-through parts is a mark on the video too, so it stays over the shots
            case .video(let f, _, _) where Clip.isClear(f): out[o.id] = .texts
            case .image, .video:
                out[o.id] = .pictures
                shots.append(o)
            }
        }
        func over(_ o: Overlay, _ r: ClosedRange<Double>) -> Bool { min(o.end, r.upperBound) - max(o.start, r.lowerBound) > 0.1 }
        for (k, o) in shots.enumerated() {
            if lane[o.id] == 1 || o.kind.mediaFile.map(cameras.contains) == true { out[o.id] = .video; continue }
            // (`overlays` is in the order they are drawn: what comes before lies under it)
            guard !base.contains(where: { over(o, $0) }), !shots[..<k].contains(where: { over(o, $0.start...max($0.start, $0.end)) }) else { continue }
            let talks = { (loud[o.id.uuidString] ?? o.volume) > 0.01 && o.kind.mediaFile.map { TrackKind.heard($0) == .voice } == true }
            if base.isEmpty || talks() { out[o.id] = .video }
        }
        // clips with transitions between them stay together on one track, so they are one kind
        for some in Dictionary(grouping: shots, by: { $0.track ?? 0 }).values where some.contains(where: \.cutsIn) {
            for run in Self.chains(some) where run.count > 1 {
                let main = run.filter { out[$0.id] == .video }.reduce(0) { $0 + $1.duration }, all = run.reduce(0) { $0 + $1.duration }
                for o in run { out[o.id] = main * 2 > all ? .video : .pictures }
            }
        }
        return out
    }

    /// Things of one track in the order of time, those a transition joins together.
    static func chains(_ some: [Overlay]) -> [[Overlay]] {
        var out: [[Overlay]] = []
        for o in some.sorted(by: { ($0.start, $0.end) < ($1.start, $1.end) }) {
            if o.cutsIn, let last = out.last?.last, abs(o.start - last.end) < gapMin, last.kind.isVideo { out[out.count - 1].append(o) } else { out.append([o]) }
        }
        return out
    }

    /// What was said about a sound counts first (by whoever put it in, by the person in the mix), then what is heard in
    /// it, and when nobody listened to it yet, its length.
    private var soundKinds: [UUID: TrackKind] {
        guard !audio.isEmpty else { return [:] }
        let mixed = Dictionary((autoMix?.sources ?? []).filter { !$0.isClip }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let films = Set(clips.map(\.mediaFile)).union(overlays.compactMap { $0.kind.isVideo ? $0.kind.mediaFile : nil })
        let people = Set((rig?.parts ?? []).filter { $0.isMic || isPodcast }.map(\.file))
        func kind(_ c: MixCategory) -> TrackKind { switch c { case .dialogue: .voice; case .music: .music; case .effects, .ambience: .sounds } }
        return Dictionary(audio.map { a -> (UUID, TrackKind) in
            if let m = mixed[a.id], m.category != m.guessed { return (a.id, kind(m.category)) }
            if let k = a.said { return (a.id, k) }
            if a.file.hasPrefix("voiceover-") || people.contains(a.file) { return (a.id, .voice) }
            if a.isRobo { return (a.id, .music) }
            if let k = TrackKind.heard(a.file) { return (a.id, k) }
            if let m = mixed[a.id] { return (a.id, kind(m.category)) }
            // (the sound of a shot is no song, however long it is)
            return (a.id, a.duration > AudioItem.songLength && !films.contains(a.file) ? .music : .sounds)
        }, uniquingKeysWith: { a, _ in a })
    }
}

extension Overlay {
    /// A transition into it is set (it plays when another clip touches it from the left on its track).
    var cutsIn: Bool { clip?.clip.cut.map { $0.kind != .none } ?? false }
}

extension Footage {
    private static var sortsOf: [String: (kind: TrackKind?, until: Date)] = [:]

    /// What a file sounds like, once it was measured. A song has a grid, somebody who talks has words.
    static func heard(_ file: String) -> TrackKind? {
        if let e = sortsOf[file], e.until > Date() { return e.kind }
        var k: TrackKind?
        if let f = known(Spoken(name: "", media: file, words: [])) {
            k = f.song != nil ? .music : f.words.count > 2 || f.unheard == true ? .voice : f.hasSound ? .sounds : nil
        }
        // (somebody may listen to it any moment now)
        sortsOf[file] = (k, k == nil ? Date(timeIntervalSinceNow: 2) : .distantFuture)
        return k
    }
}
