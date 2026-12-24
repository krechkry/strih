import Foundation

// A podcast filmed by more cameras and microphones, on the timeline: every camera has its picture track, every microphone
// its sound track, all of them play the same moment at the same time. What is cut out goes from all of them at once.
//
// Camera 1 lies on V1 and is always on. The higher ones are cut only where the picture changes: the piece that is seen is
// on, the rest is switched off and waits there. So a change of the camera is one edge on the timeline, and whoever wants
// another camera somewhere just switches a piece on.

extension Project {
    /// A stretch of the timeline and the second of the common clock it starts with.
    struct RigSpan: Equatable {
        var from: Double, to: Double, clock: Double
        var length: Double { to - from }
    }
    /// Which camera is seen from when.
    struct RigShot: Equatable {
        var from: Double, to: Double, camera: Int
        var length: Double { to - from }
    }

    /// Times are kept on the ticks the player counts in, so thousands of cuts add up to nothing.
    static func tick(_ t: Double) -> Double { (t * 60_000).rounded() / 60_000 }
    /// Shorter than this nothing is worth keeping (half a frame of a fast video).
    static let rigMin = 1.0 / 120

    // MARK: What is where

    /// What moment of the talk plays at every place of the timeline.
    var rigSpans: [RigSpan] {
        guard let rig else { return [] }
        let by = Dictionary(rig.parts.filter { $0.at != nil }.map { ($0.file, $0) }, uniquingKeysWith: { a, _ in a })
        var some: [RigSpan] = []
        for (c, start) in zip(clips, clipStarts) { if let p = by[c.mediaFile] { some.append(RigSpan(from: start, to: start + c.duration, clock: p.clock(c.inPoint))) } }
        for a in audio { if let p = by[a.file] { some.append(RigSpan(from: a.start, to: a.end, clock: p.clock(a.inPoint))) } }
        for o in overlays { if let c = o.clip?.clip, let p = by[c.mediaFile] { some.append(RigSpan(from: o.start, to: o.end, clock: p.clock(c.inPoint))) } }
        some.sort { ($0.from, -$0.to) < ($1.from, -$1.to) }
        var out: [RigSpan] = []
        for var s in some {
            if let l = out.last {
                if s.to <= l.to + Self.rigMin { continue }
                if s.from < l.to { s.clock += l.to - s.from; s.from = l.to }
                if abs(s.from - l.to) < Self.rigMin, abs(s.clock - (l.clock + l.length)) < 0.005 { out[out.count - 1].to = s.to; continue }
            }
            out.append(s)
        }
        return out
    }

    /// Do all cameras and microphones still play the same moment at the same time?
    var isInStep: Bool {
        guard let rig else { return true }
        let by = Dictionary(rig.parts.filter { $0.at != nil }.map { ($0.file, $0) }, uniquingKeysWith: { a, _ in a })
        let files = cameraFiles, lanes = rigLanes
        var some: [RigSpan] = []
        /// false: it doesn't run at its own speed any more
        func add(_ c: Clip, _ start: Double) -> Bool {
            guard let p = by[c.mediaFile] else { return true }
            guard c.reversed == nil, !c.still, abs(c.duration * p.rate - (c.outPoint - c.inPoint)) < 0.03 else { return false }
            some.append(RigSpan(from: start, to: start + c.duration, clock: p.clock(c.inPoint)))
            return true
        }
        for (c, start) in zip(clips, clipStarts) where files[c.mediaFile] == 1 && !add(c, start) { return false }
        for o in overlays where isRigLayer(o, files, lanes) != nil { if let c = o.clip?.clip, !add(c, o.start) { return false } }
        for a in audio {
            guard let p = by[a.file] else { continue }
            guard abs(a.speed - p.rate) < 0.001 else { return false }
            some.append(RigSpan(from: a.start, to: a.end, clock: p.clock(a.inPoint)))
        }
        some.sort { $0.from < $1.from }
        var last: RigSpan?
        for s in some {
            guard let l = last else { last = s; continue }
            if l.to - s.from > 0.03, abs(l.clock + s.from - l.from - s.clock) > 0.03 { return false }
            if s.to > l.to { last = s }
        }
        return true
    }

    /// The camera a layer is, by its track: a piece of the same recording put somewhere else by hand is a picture like
    /// any other.
    private func isRigLayer(_ o: Overlay, _ files: [String: Int], _ lanes: [Int: Int]) -> Int? {
        guard let f = o.clip?.clip.mediaFile, let n = files[f], n > 1, o.lane == lanes[n] else { return nil }
        return n
    }
    /// The picture track of every camera: where most of its pieces lie.
    var rigLanes: [Int: Int] {
        let files = cameraFiles
        var many: [Int: [Int: Int]] = [:]
        for o in overlays { if let f = o.clip?.clip.mediaFile, let n = files[f], n > 1, let l = o.lane { many[n, default: [:]][l, default: 0] += 1 } }
        return many.compactMapValues { by in by.max { ($0.value, -$0.key) < ($1.value, -$1.key) }?.key }.merging([1: 1]) { a, _ in a }
    }
    func rigCamera(_ o: Overlay, _ lanes: [Int: Int]) -> Int? { isRigLayer(o, cameraFiles, lanes) }
    /// The camera this thing on the timeline is a piece of.
    func rigCamera(_ id: UUID) -> Int? {
        let files = cameraFiles
        if let c = clips.first(where: { $0.id == id }) { return files[c.mediaFile] == 1 ? 1 : nil }
        return overlays.first { $0.id == id }.flatMap { isRigLayer($0, files, rigLanes) }
    }
    private var cameraFiles: [String: Int] { Dictionary((rig?.parts ?? []).filter { !$0.isMic && $0.at != nil }.map { ($0.file, $0.number) }, uniquingKeysWith: { a, _ in a }) }

    /// Which camera is seen when, as the timeline is now. Where camera 1 has nothing and no other is on, nothing is.
    var rigShots: [RigShot] {
        let files = cameraFiles, lanes = rigLanes
        guard !files.isEmpty else { return [] }
        var edges: [(t: Double, n: Int, on: Bool)] = []
        for (c, start) in zip(clips, clipStarts) where files[c.mediaFile] == 1 && !c.isOff { edges += [(start, 1, true), (start + c.duration, 1, false)] }
        for o in overlays where !o.isOff { if let n = isRigLayer(o, files, lanes) { edges += [(o.start, n, true), (o.end, n, false)] } }
        edges.sort { $0.t < $1.t }
        var on: [Int: Int] = [:], out: [RigShot] = [], k = 0
        while k < edges.count {
            let t = edges[k].t
            while k < edges.count, edges[k].t < t + Self.rigMin { on[edges[k].n, default: 0] += edges[k].on ? 1 : -1; k += 1 }
            guard k < edges.count, let n = on.filter({ $0.value > 0 }).keys.max() else { continue }
            if let l = out.last, l.camera == n, abs(l.to - t) < Self.rigMin { out[out.count - 1].to = edges[k].t } else { out.append(RigShot(from: t, to: edges[k].t, camera: n)) }
        }
        return out
    }

    // MARK: Laying it down

    /// From when to when the talk goes: where a camera and a microphone both ran. A minute without one of them at an edge
    /// is somebody walking around the room, more than that is kept.
    static func rigRange(_ parts: [Rig.Part]) -> ClosedRange<Double>? {
        let there = parts.filter { $0.at != nil }, cams = there.filter { !$0.isMic }, ears = there.filter(\.heard)
        guard let a = cams.compactMap(\.at).min(), let b = cams.compactMap(\.end).max() else { return nil }
        let c = ears.compactMap(\.at).min() ?? a, d = ears.compactMap(\.end).max() ?? b
        let from = c > a && c - a < 60 ? c : a, to = d < b && b - d < 60 ? d : b
        return to - from > 1 ? from...to : nil
    }

    /// Every camera and microphone on its track, camera 1 is seen. What was on the timeline goes, the footage of the
    /// podcast is all of it. `made`: a clip as the project makes them from this file.
    mutating func layRig(_ parts: [Rig.Part], made: [String: Clip]) {
        rig = Rig(Rig.podcast, parts)
        guard let r = Self.rigRange(parts) else { return }
        let whole = [RigSpan(from: 0, to: Self.tick(r.upperBound - r.lowerBound), clock: r.lowerBound)]
        clips = []
        overlays = []
        audio = []
        for n in rig!.cameras { layCamera(n, whole, made) }
        laySounds(whole)
        rigEnd(whole)
        coverRig()
    }
    /// Where camera 1 didn't run another one is seen, if any did.
    private mutating func coverRig() {
        guard let first = rig?.cameras.first, clips.contains(where: \.isGap), rig!.cameras.count > 1 else { return }
        let files = cameraFiles, lanes = rigLanes, shots = rigShots
        var wants: [RigShot] = []
        for (c, start) in zip(clips, clipStarts) where c.isGap {
            var holes = [start...(start + c.duration)]
            for x in shots where x.to > start && x.from < start + c.duration { holes = holes.flatMap { Self.less($0, x.from...x.to) } }
            for o in overlays.sorted(by: { ($0.lane ?? 0, $0.start) < ($1.lane ?? 0, $1.start) }) where !holes.isEmpty {
                guard let n = isRigLayer(o, files, lanes), n != first else { continue }
                for h in holes where min(h.upperBound, o.end) - max(h.lowerBound, o.start) > Self.rigMin {
                    wants.append(RigShot(from: max(h.lowerBound, o.start), to: min(h.upperBound, o.end), camera: n))
                }
                holes = holes.flatMap { Self.less($0, o.start...o.end) }
            }
        }
        if !wants.isEmpty { put(wants) }
    }

    /// One camera on its track over the stretches of the timeline, switched off (camera 1 is on).
    mutating func layCamera(_ n: Int, _ spans: [RigSpan], _ made: [String: Clip]) {
        guard let rig else { return }
        var some: [(clip: Clip, start: Double)] = []
        for p in rig.camera(n) {
            for s in spans {
                let a = max(s.clock, p.at!), b = min(s.clock + s.length, p.end!)
                guard b - a > Self.rigMin else { continue }
                let start = Self.tick(s.from + a - s.clock), end = Self.tick(s.from + b - s.clock)
                var c = made[p.file] ?? Clip(mediaFile: p.file, sourceDuration: p.length)
                c.id = .made(from: p.file, "camera", String(n), String(start))
                c.volume = 0
                // (a clock runs at most a few seconds a day wrong: nobody sees it, but after an hour lips are late)
                c.speed = p.rate
                c.inPoint = max(0, p.own(s.clock + start - s.from))
                c.outPoint = min(p.length, c.inPoint + (end - start) * p.rate)
                if canvas.aspect > 1, (c.aspect ?? 1.78) < 1 { c.fill = false }
                some.append((c, start))
            }
        }
        some.sort { $0.start < $1.start }
        // a file often runs a few frames into the next one of the same camera
        for k in some.indices.dropLast() where some[k].start + some[k].clip.duration > some[k + 1].start {
            if let c = some[k].clip.rigPart(0, some[k + 1].start - some[k].start) { some[k].clip = c }
        }
        if n == 1 { return laySpine(some, long: spans.last?.to ?? 0) }
        // (under pictures somebody already put over it there is no room, the camera goes above)
        let taken = Set(overlays.compactMap(\.lane)), lane = taken.contains(n) ? taken.max()! + 1 : n
        for (c, start) in some {
            var c = c
            c.disabled = true
            var o = Overlay.of(c, at: start, canvas: canvas.aspect)
            o.lane = lane
            overlays.append(o)
        }
        settleRows()
    }

    /// Camera 1 one after another, with empty places where it didn't run.
    private mutating func laySpine(_ some: [(clip: Clip, start: Double)], long: Double) {
        var at = 0.0
        clips = []
        for (c, start) in some {
            if start - at > Self.rigMin { clips.append(.rigHole(start - at, "\(c.id)")); at = start }
            clips.append(c)
            at += c.duration
        }
        if long - at > Self.rigMin { clips.append(.rigHole(long - at, "end \(id)")) }
    }

    /// The microphones that are heard, each on its own track from A1 on, and the best camera where none of them ran.
    mutating func laySounds(_ spans: [RigSpan]) {
        guard let rig else { return }
        let ears = rig.parts.filter { $0.heard && $0.at != nil }.sorted { ($0.isMic ? 0 : 1, $0.number, $0.at!) < ($1.isMic ? 0 : 1, $1.number, $1.at!) }
        let numbers = ears.map { [$0.isMic ? 0 : 1, $0.number] }, lanes = numbers.reduce(into: [[Int]]()) { if !$0.contains($1) { $0.append($1) } }
        for (p, n) in zip(ears, numbers) { sound(p, spans, lane: lanes.firstIndex(of: n)! + 1) }
        guard !ears.isEmpty else { return }
        // nobody's microphone ran here
        let spare = rig.parts.filter { !$0.isMic && !$0.heard && $0.at != nil }.sorted { $0.sure > $1.sure }
        for s in spans {
            var holes = [s.clock...(s.clock + s.length)]
            for p in ears { holes = holes.flatMap { Self.less($0, p.at!...p.end!) } }
            for h in holes where h.upperBound - h.lowerBound > 0.5 {
                guard let p = spare.first(where: { $0.at! <= h.lowerBound + 0.1 && $0.end! >= h.upperBound - 0.1 }) else { continue }
                sound(p, [RigSpan(from: s.from + h.lowerBound - s.clock, to: s.from + h.upperBound - s.clock, clock: h.lowerBound)], lane: 1)
            }
        }
    }
    private static func less(_ a: ClosedRange<Double>, _ b: ClosedRange<Double>) -> [ClosedRange<Double>] {
        guard b.lowerBound < a.upperBound, b.upperBound > a.lowerBound else { return [a] }
        return [(a.lowerBound, b.lowerBound), (b.upperBound, a.upperBound)].filter { $0.1 > $0.0 }.map { $0.0...$0.1 }
    }
    private mutating func sound(_ p: Rig.Part, _ spans: [RigSpan], lane: Int) {
        for s in spans {
            let a = max(s.clock, p.at!), b = min(s.clock + s.length, p.end!)
            guard b - a > Self.rigMin else { continue }
            let start = Self.tick(s.from + a - s.clock), end = Self.tick(s.from + b - s.clock)
            var x = AudioItem(file: p.file, name: p.name, sourceDuration: p.length, start: start, duration: end - start)
            x.id = .made(from: p.file, "sound", String(start))
            x.inPoint = max(0, p.own(s.clock + start - s.from))
            x.duration = min(x.duration, (p.length - x.inPoint) / p.rate)
            x.speed = p.rate
            x.lane = lane
            audio.append(x)
        }
    }

    /// More cameras or microphones to a podcast that may be cut already: they play the same moments as what is there.
    /// `parts`: all of it. A camera that has its place keeps it, the sounds are laid anew.
    mutating func joinRig(_ parts: [Rig.Part], made: [String: Clip]) {
        let was = Set(rig?.cameras ?? []), heard = earFiles
        rig?.parts = parts
        let spans = rigSpans
        guard !spans.isEmpty else { return layRig(parts, made: made) }
        let files = Set(parts.map(\.file))
        for k in clips.indices where files.contains(clips[k].mediaFile) { clips[k].volume = 0 }
        for n in rig!.cameras where !was.contains(n) { layCamera(n, spans, made) }
        rigSounds(spans, before: heard)
        coverRig()
    }
    /// The sounds of the podcast as `heard` of its parts says, as loud as each was. What was heard `before` stays as it
    /// is, also where the person took a cough out of it.
    private mutating func rigSounds(_ spans: [RigSpan], before: Set<String>) {
        let files = Set((rig?.parts ?? []).map(\.file)), was = Dictionary(grouping: audio.filter { files.contains($0.file) }, by: \.file)
        audio.removeAll { files.contains($0.file) }
        laySounds(spans)
        for (f, old) in was {
            guard let k = audio.firstIndex(where: { $0.file == f }) else { continue }
            if before.contains(f), earFiles.contains(f) {
                let lane = audio[k].lane
                audio.removeAll { $0.file == f }
                audio += old.map { var a = $0; a.lane = lane; return a }
            } else { for i in audio.indices where audio[i].file == f { (audio[i].volume, audio[i].speech) = (old[0].volume, old[0].speech) } }
        }
    }
    private var earFiles: Set<String> { Set((rig?.parts ?? []).filter { $0.heard && $0.at != nil }.map(\.file)) }
    /// This recording is heard, or not.
    mutating func hear(_ file: String, _ on: Bool) {
        guard let k = rig?.parts.firstIndex(where: { $0.file == file }), rig!.parts[k].heard != on else { return }
        let was = earFiles
        rig!.parts[k].heard = on
        rigSounds(rigSpans, before: was)
    }

    /// What new cameras and microphones are laid to: the podcast as it is, or the one camera it began with. nil: there
    /// is nothing yet, or something that is no podcast.
    func rigBase(_ name: (String) -> String) -> [Rig.Part]? {
        if let p = rig?.parts, p.contains(where: { $0.at != nil }) { return p }
        let on = clips.filter { !$0.isGap }
        guard rig?.kind != Rig.vlog, let c = on.first, on.allSatisfy({ $0.mediaFile == c.mediaFile && !$0.still && $0.reversed == nil }) else { return nil }
        var p = Rig.Part(file: c.mediaFile, name: name(c.mediaFile), length: c.sourceDuration)
        (p.at, p.how, p.sure, p.heard) = (0, Rig.Part.sound, 1, true)
        return [p]
    }

    // MARK: By hand

    /// A recording that couldn't be laid by its sound, on a track of its own from `t` on, seen and heard: the person
    /// moves it where it belongs.
    mutating func tryOut(_ file: String, at t: Double, made: Clip?) {
        guard let p = rig?.parts.first(where: { $0.file == file }), p.at == nil else { return }
        guard !p.isMic else {
            var a = AudioItem(file: p.file, name: p.name, sourceDuration: p.length, start: t, duration: p.length)
            a.id = .made(from: p.file, "by hand")
            a.lane = (audio.compactMap(\.lane).max() ?? 0) + 1
            return audio.append(a)
        }
        var c = made ?? Clip(mediaFile: p.file, sourceDuration: p.length)
        c.id = .made(from: p.file, "by hand")
        var o = Overlay.of(c, at: t, canvas: canvas.aspect)
        o.lane = max(1, overlays.compactMap(\.lane).max() ?? 1) + 1
        overlays.append(o)
        settleRows()
    }
    func isTriedOut(_ file: String) -> Bool { let id = UUID.made(from: file, "by hand"); return overlays.contains { $0.id == id } || audio.contains { $0.id == id } }
    /// Where the common clock is at a time of the timeline.
    func rigClock(_ t: Double) -> Double? { rigSpans.min { abs($0.from - t) - ($0.to > t && $0.from <= t ? 1e9 : 0) < abs($1.from - t) - ($1.to > t && $1.from <= t ? 1e9 : 0) }.map { $0.clock + t - $0.from } }
    /// The second of the common clock a recording begins with where the person put it.
    func triedOut(_ file: String) -> Double? {
        let id = UUID.made(from: file, "by hand")
        if let o = overlays.first(where: { $0.id == id }), let c = o.clip?.clip { return rigClock(o.start).map { $0 - c.inPoint } }
        return audio.first { $0.id == id }.flatMap { a in rigClock(a.start).map { $0 - a.inPoint } }
    }
    /// It stays there: one of the cameras or microphones from now on.
    mutating func settle(_ file: String, at: Double, rate: Double = 1, rests: [Double]? = nil, how: String = Rig.Part.hand, made: Clip?) {
        let id = UUID.made(from: file, "by hand")
        overlays.removeAll { $0.id == id }
        audio.removeAll { $0.id == id }
        guard var parts = rig?.parts, let k = parts.firstIndex(where: { $0.file == file }) else { return }
        (parts[k].at, parts[k].rate, parts[k].how, parts[k].sure) = (at, rate, how, 1)
        parts[k].rests = rests
        parts[k].number = (parts.filter { $0.isMic == parts[k].isMic && $0.at != nil && $0.file != file }.map(\.number).max() ?? 0) + 1
        if parts[k].isMic {
            // (a microphone is what the podcast is recorded with: the sound of the cameras goes)
            for j in parts.indices where !parts[j].isMic { parts[j].heard = false }
            parts[k].heard = true
        }
        joinRig(parts, made: made.map { [file: $0] } ?? [:])
    }

    /// The video lasts as long as the last camera or sound of it.
    private mutating func rigEnd(_ spans: [RigSpan]) {
        let end = spans.last?.to ?? 0, now = duration
        if end - now > Self.rigMin { clips.append(.rigHole(end - now, "end \(id)")) }
        settleRows()
    }
    /// Rows of the layers by their tracks: the higher track has the lower number.
    private mutating func settleRows() {
        let lanes = Set(overlays.compactMap(\.lane)).sorted(by: >)
        guard overlays.allSatisfy({ $0.lane != nil }) else { return normalizeOverlays() }
        for k in overlays.indices { overlays[k].track = lanes.firstIndex(of: overlays[k].lane!) }
        overlays.sort { ($0.track ?? 0, $0.start) > ($1.track ?? 0, $1.start) }
        overlays = Dictionary(grouping: overlays) { $0.track ?? 0 }.sorted { $0.key > $1.key }.flatMap { $0.value.sorted { $0.start < $1.start } }
    }

    // MARK: Which camera is seen

    /// This camera from here to there, on every track. Pieces that say the same after it are one again.
    mutating func show(camera n: Int, _ r: ClosedRange<Double>) { show([RigShot(from: r.lowerBound, to: r.upperBound, camera: n)]) }

    /// The cameras as the list says; where it says nothing they stay.
    mutating func show(_ list: [RigShot]) { put(list); coverRig() }
    private mutating func put(_ list: [RigShot]) {
        let files = cameraFiles, lanes = rigLanes, A = canvas.aspect
        let list = list.map { RigShot(from: Self.tick($0.from), to: Self.tick($0.to), camera: $0.camera) }.filter { $0.length > Self.rigMin }.sorted { $0.from < $1.from }
        guard !list.isEmpty else { return }
        var rest: [Overlay] = [], rows: [Int: [Overlay]] = [:]
        for o in overlays { if let n = isRigLayer(o, files, lanes) { rows[n, default: []].append(o) } else { rest.append(o) } }
        for (n, row) in rows {
            var out: [Overlay] = [], k = 0
            for o in row.sorted(by: { $0.start < $1.start }) {
                // the moments inside it where something may change
                while k < list.count, list[k].to <= o.start + Self.rigMin { k += 1 }
                var j = k, cuts = [o.start], says: [Bool] = []
                while j < list.count, list[j].from < o.end - Self.rigMin {
                    let a = max(o.start, list[j].from), b = min(o.end, list[j].to)
                    if a - cuts.last! > Self.rigMin { says.append(!o.isOff); cuts.append(a) }
                    if b - cuts.last! > Self.rigMin { says.append(list[j].camera == n); cuts.append(b) }
                    j += 1
                }
                if o.end - cuts.last! > Self.rigMin { says.append(!o.isOff); cuts.append(o.end) } else { cuts[cuts.count - 1] = o.end }
                guard cuts.count > 1 else { out.append(o); continue }
                var named = false
                for i in says.indices {
                    let off = !says[i], a = cuts[i], b = cuts[i + 1]
                    if i > 0, let l = out.last, l.isOff == off, abs(l.end - a) < Self.rigMin, let j = l.rigJoined(o, to: b, A) { out[out.count - 1] = j; continue }
                    if i == 0, let l = out.last, l.isOff == off, abs(l.end - a) < 1e-4, let j = l.rigJoined(o, to: b, A) { out[out.count - 1] = j; continue }
                    guard var x = says.count == 1 ? o : o.rigPart(a, b, A) else { continue }
                    // (the first piece that stays its own keeps the name, whatever became of the start)
                    if named { x.id = .made(from: o.id.uuidString, "from", String(a)) } else { x.id = o.id }
                    named = true
                    x.rigOff(off)
                    out.append(x)
                }
            }
            rows[n] = out
        }
        overlays = rest + rows.values.flatMap { $0 }
        if overlays.allSatisfy({ $0.lane != nil }) { settleRows() } else { normalizeOverlays() }
    }

    /// The change of the camera at `t` goes to `to`: what was seen before it is seen longer, or what comes after sooner.
    mutating func moveSwitch(at t: Double, to: Double) {
        let shots = rigShots
        guard let k = shots.indices.dropFirst().first(where: { abs(shots[$0].from - t) < Self.rigMin * 2 }), abs(to - t) > 1e-6 else { return }
        let before = shots[k - 1], after = shots[k]
        let to = min(max(to, before.from + 0.1), after.to - 0.1)
        if to > t { show(camera: before.camera, t...to) } else if to < t { show(camera: after.camera, to...t) }
    }

    /// One row of clips, the camera that is seen, for a short clip out of the podcast. Its sounds stay on their tracks.
    mutating func flattenRig() {
        guard isRigged else { rig = nil; return }
        let shots = rigShots, files = cameraFiles, lanes = rigLanes, starts = clipStarts, A = canvas.aspect
        var some: [(clip: Clip, start: Double)] = []
        for s in shots {
            var here: [(Clip, Double)] = []
            if s.camera == 1 { here = Array(zip(clips, starts)) } else {
                here = overlays.filter { isRigLayer($0, files, lanes) == s.camera && $0.end > s.from && $0.start < s.to }.compactMap { o in o.asClip(canvas: A).map { ($0, o.start) } }
            }
            for (c, start) in here where !c.isGap && start < s.to - Self.rigMin && start + c.duration > s.from + Self.rigMin {
                let a = max(s.from, start), b = min(s.to, start + c.duration)
                guard var x = c.rigPart(a - start, b - start) else { continue }
                if some.contains(where: { $0.clip.id == x.id }) { x.id = .made(from: x.id.uuidString, "seen", String(a)) }
                x.disabled = nil
                some.append((x, a))
            }
        }
        some.sort { $0.start < $1.start }
        overlays = overlays.filter { isRigLayer($0, files, lanes) == nil }
        laySpine(some, long: duration)
        rig = nil
    }

    // MARK: Cutting everything at once

    /// Stretches of the timeline out of every track, and the rest closes up. Cameras, microphones, titles and captions
    /// stay together to the tick, however many stretches there are.
    mutating func cutThrough(_ list: [ClosedRange<Double>]) {
        let starts = clipStarts, long = duration
        // an edge a hair from a cut would leave a sliver there: it goes to the cut
        let cuts = starts + [long]
        // (and what stays between two cuts for a frame or two is a flash, not a word)
        func near(_ t: Double, _ way: Int) -> Double {
            var lo = 0, hi = cuts.count
            while lo < hi { let m = (lo + hi) / 2; if cuts[m] < t { lo = m + 1 } else { hi = m } }
            for k in [lo - 1, lo] where cuts.indices.contains(k) && abs(cuts[k] - t) < ((k < lo) == (way < 0) ? Self.sliver : Self.rigMin) { return cuts[k] }
            return Self.tick(t)
        }
        var out: [ClosedRange<Double>] = []
        for r in Cleaning.merged(list.map { r in let a = near(max(0, r.lowerBound), -1); return a...max(a, near(max(0, min(long, r.upperBound)), 1)) }) where r.upperBound - r.lowerBound > Self.rigMin {
            if let l = out.last, r.lowerBound - l.upperBound < Self.sliver { out[out.count - 1] = l.lowerBound...r.upperBound } else { out.append(r) }
        }
        guard !out.isEmpty else { return }
        let time = Closing(out), A = canvas.aspect

        clips = zip(clips, starts).flatMap { c, start -> [Clip] in
            let some = time.left(start, start + c.duration)
            guard some.count != 1 || some[0] != (start, start + c.duration) else { return [c] }
            return some.enumerated().compactMap { i, r in
                guard var x = c.rigPart(r.0 - start, r.1 - start) else { return nil }
                if i > 0 { x.id = .made(from: c.id.uuidString, "from", String(x.inPoint)) }
                return x
            }
        }
        if !clips.isEmpty { clips[0].cut = nil }
        overlays = overlays.flatMap { o -> [Overlay] in
            guard time.touches(o.start, o.end) else { var x = o; x.start = time(o.start); return [x] }
            if o.clip != nil {
                return time.left(o.start, o.end).enumerated().compactMap { i, r in
                    guard var x = o.rigPart(r.0, r.1, A) else { return nil }
                    if i > 0 { x.id = .made(from: o.id.uuidString, "from", String(r.0)) }
                    x.start = time(r.0)
                    return x
                }
            }
            // a title over a cut stays one title, shorter
            var x = o
            (x.start, x.duration) = (time(o.start), time(o.end) - time(o.start))
            return x.duration > 0.1 ? [x] : []
        }
        let mine = Set((rig?.parts ?? []).map(\.file))
        audio = audio.flatMap { a -> [AudioItem] in
            var x = a
            x.start = time(a.start)
            // music plays on over the cuts, it only starts where it did
            guard mine.contains(a.file), time.touches(a.start, a.end) else { return [x] }
            return time.left(a.start, a.end).enumerated().map { i, r in
                var x = a
                if i > 0 { x.id = .made(from: a.id.uuidString, "from", String(r.0)) }
                (x.start, x.duration, x.inPoint) = (time(r.0), r.1 - r.0, a.inPoint + (r.0 - a.start) * a.speed)
                if r.0 > a.start { x.fadeIn = nil }
                if r.1 < a.end { x.fadeOut = nil }
                return x
            }
        }
        captionTracks = captionTracks.map { $0.without(time) }
        if let l = parts, !l.isEmpty {
            let moved = l.map { x in var x = x; x.start = time(x.start); return x }
            setParts(moved.indices.filter { $0 == moved.count - 1 || moved[$0 + 1].start - moved[$0].start > 0.001 }.map { moved[$0] })
        }
        tidyRig()
        noFlashes(at: out.map { time($0.lowerBound) })
    }
    private static let sliver = 0.07, flash = 0.4

    /// A camera that is left for a blink next to a place where something was cut out gives way to the one before it.
    private mutating func noFlashes(at places: [Double]) {
        let shots = rigShots
        guard shots.count > 1 else { return }
        var wants: [RigShot] = [], k = 0, last = shots[0].camera
        for (i, s) in shots.enumerated() {
            while k < places.count, places[k] < s.from - 0.02 { k += 1 }
            if s.length < Self.flash, k < places.count, places[k] < s.to + 0.02 {
                let to = i > 0 ? last : shots[1].camera
                if to != s.camera { wants.append(RigShot(from: s.from, to: s.to, camera: to)) }
                last = to
            } else { last = s.camera }
        }
        if !wants.isEmpty { show(wants) }
    }

    /// Where these pieces of cameras and microphones lie, when there is nothing else among them: to delete one and close
    /// the gap is to cut that passage out of all of them.
    func rigPlaces(_ ids: Set<UUID>) -> [ClosedRange<Double>]? {
        guard isRigged, !ids.isEmpty else { return nil }
        let files = Set(rig!.parts.filter { $0.at != nil }.map(\.file))
        var out: [ClosedRange<Double>] = []
        for (c, start) in zip(clips, clipStarts) where ids.contains(c.id) { out.append(start...(start + c.duration)) }
        for o in overlays where ids.contains(o.id) { guard let f = o.clip?.clip.mediaFile, files.contains(f) else { return nil }; out.append(o.start...o.end) }
        for a in audio where ids.contains(a.id) { guard files.contains(a.file) else { return nil }; out.append(a.start...a.end) }
        return out.isEmpty ? nil : out
    }

    /// What to delete means here. Camera 1 is the talk itself: a piece of it goes out of everything. A piece of another
    /// camera is only its picture, a piece of a microphone only its sound.
    struct RigDelete: Equatable { var talk: [ClosedRange<Double>] = [], pictures: [RigShot] = [], hidden = 0, sounds: Set<UUID> = [], rest: Set<UUID> = [] }
    func rigDelete(_ ids: Set<UUID>) -> RigDelete {
        let files = cameraFiles, lanes = rigLanes, mics = Set(rig?.parts.filter { $0.at != nil }.map(\.file) ?? [])
        var d = RigDelete()
        for (c, start) in zip(clips, clipStarts) where ids.contains(c.id) { if files[c.mediaFile] == 1 { d.talk.append(start...(start + c.duration)) } else { d.rest.insert(c.id) } }
        for o in overlays where ids.contains(o.id) {
            guard let n = isRigLayer(o, files, lanes) else { d.rest.insert(o.id); continue }
            if o.isOff { d.hidden += 1 } else { d.pictures.append(RigShot(from: o.start, to: o.end, camera: n)) }
        }
        for a in audio where ids.contains(a.id) { if mics.contains(a.file) { d.sounds.insert(a.id) } else { d.rest.insert(a.id) } }
        d.rest.formUnion(ids.subtracting(clips.map(\.id)).subtracting(overlays.map(\.id)).subtracting(audio.map(\.id)))
        return d
    }
    /// A microphone that has nothing left isn't heard any more.
    mutating func quietRig() {
        let left = Set(audio.map(\.file))
        for k in rig?.parts.indices ?? 0..<0 where rig!.parts[k].heard && !left.contains(rig!.parts[k].file) { rig!.parts[k].heard = false }
    }

    /// Only this part of the timeline stays.
    mutating func leaveRig(only r: ClosedRange<Double>) {
        cutThrough([(0, r.lowerBound), (r.upperBound, duration)].filter { $0.0 < $0.1 }.map { $0.0...$0.1 })
    }

    /// Empty places next to each other are one, one at the very end that nothing plays over goes.
    private mutating func tidyRig() {
        var out: [Clip] = []
        for c in clips {
            if c.isGap, let l = out.last, l.isGap { out[out.count - 1].outPoint += c.duration } else { out.append(c) }
        }
        clips = out
        if let l = clips.last, l.isGap {
            let need = max(overlays.map(\.end).max() ?? 0, audio.map(\.end).max() ?? 0), start = duration - l.duration
            if need <= start + Self.rigMin { clips.removeLast() } else if need < duration - Self.rigMin { clips[clips.count - 1].outPoint -= duration - need }
        }
    }

    /// A time of the timeline after stretches of it are gone.
    struct Closing {
        let out: [ClosedRange<Double>]
        private var before: [Double] = []

        init(_ list: [ClosedRange<Double>]) {
            out = list
            var sum = 0.0
            for r in list { before.append(sum); sum += r.upperBound - r.lowerBound }
        }
        /// The first stretch that ends after `t`.
        private func first(after t: Double) -> Int {
            var lo = 0, hi = out.count
            while lo < hi { let m = (lo + hi) / 2; if out[m].upperBound <= t { lo = m + 1 } else { hi = m } }
            return lo
        }
        func callAsFunction(_ t: Double) -> Double {
            let k = first(after: t)
            guard k < out.count else { return t - (before.last ?? 0) - (out.last.map { $0.upperBound - $0.lowerBound } ?? 0) }
            return min(t, out[k].lowerBound) - before[k]
        }
        func isGone(_ t: Double) -> Bool { let k = first(after: t); return k < out.count && out[k].lowerBound <= t }
        func touches(_ a: Double, _ b: Double) -> Bool { let k = first(after: a); return k < out.count && out[k].lowerBound < b }
        /// What of `a` to `b` stays.
        func left(_ a: Double, _ b: Double) -> [(Double, Double)] {
            var at = a, some: [(Double, Double)] = [], k = first(after: a)
            while k < out.count, out[k].lowerBound < b {
                if out[k].lowerBound - at > Project.rigMin { some.append((at, out[k].lowerBound)) }
                at = max(at, out[k].upperBound)
                k += 1
            }
            if b - at > Project.rigMin { some.append((at, b)) }
            return some
        }
    }
}

extension Clip {
    /// An empty place on V1.
    static func rigHole(_ length: Double, _ seed: String) -> Clip {
        var c = Clip(mediaFile: gapFile, sourceDuration: 36_000)
        c.id = .made(from: "hole", seed)
        c.outPoint = min(length, 36_000)
        c.disabled = true
        c.still = true
        c.volume = 0
        return c
    }
    /// The part of it between two times counted from its start.
    func rigPart(_ a: Double, _ b: Double) -> Clip? {
        let long = duration
        guard b - a > Project.rigMin / 2 else { return nil }
        if a < 1e-6, b > long - 1e-6 { return self }
        if hasCurve { return rigCurved(a, b) }
        var c = self
        c.inPoint = inPoint + a * rate
        c.outPoint = b > long - 1e-6 ? outPoint : inPoint + b * rate
        c.rigEdges(a > 1e-6, b < long - 1e-6)
        return c
    }
    private func rigCurved(_ a: Double, _ b: Double) -> Clip? {
        var c = self
        if b < duration - 1e-6 { c = c.trimmed(toLength: b, leading: false) }
        if a > 1e-6 { c = c.trimmed(toLength: b - a, leading: true) }
        c.rigEdges(a > 1e-6, b < duration - 1e-6)
        return c
    }
    /// What belonged to an end that was cut away goes with it.
    private mutating func rigEdges(_ head: Bool, _ tail: Bool) {
        if head { cut = nil; anim.inAnim = .none; fadeIn = 0 }
        if tail { anim.outAnim = .none; fadeOut = 0 }
    }
}

extension Overlay {
    /// The part of a camera's piece between two times of the timeline.
    func rigPart(_ a: Double, _ b: Double, _ canvas: Double) -> Overlay? {
        guard let c = asClip(canvas: canvas)?.rigPart(a - start, b - start) else { return nil }
        var o = Overlay.of(c, at: a, canvas: canvas, was: self)
        o.disabled = disabled
        return o
    }
    /// This one and the part of the next piece of the same recording up to `to` as one. nil: they don't follow.
    func rigJoined(_ next: Overlay, to: Double, _ canvas: Double) -> Overlay? {
        guard var c = asClip(canvas: canvas), let n = next.asClip(canvas: canvas), !c.hasCurve, !n.hasCurve, c.mediaFile == n.mediaFile, n.cut == nil else { return nil }
        let at = n.inPoint + (end - next.start) * n.rate
        guard abs(at - c.outPoint) < 0.002 else { return nil }
        // pieces somebody made different stay two
        var (x, y) = (c, n)
        for k in [\Clip.inPoint, \Clip.outPoint] { x[keyPath: k] = 0; y[keyPath: k] = 0 }
        (x.id, x.disabled, x.cut) = (y.id, y.disabled, y.cut)
        guard x == y else { return nil }
        c.outPoint = min(n.sourceDuration, c.inPoint + (to - start) * c.rate)
        var o = Overlay.of(c, at: start, canvas: canvas, was: self)
        o.disabled = disabled
        return o
    }
    mutating func rigOff(_ off: Bool) {
        disabled = off ? true : nil
        clip?.clip.disabled = disabled
    }
}

extension Captions {
    /// Without what was said in the stretches that are gone.
    func without(_ time: Project.Closing) -> Captions {
        func moved(_ w: CaptionWord) -> CaptionWord? {
            guard !time.isGone((w.start + w.end) / 2) else { return nil }
            var n = w
            n.start = time(w.start)
            n.end = max(n.start + 0.02, time(w.end))
            return n
        }
        var c = self
        c.words = words.compactMap(moved)
        c.cues = cues.compactMap { q in
            guard time.touches(q.start, q.end) || q.words.contains(where: { time.touches($0.start, $0.end) }) else {
                var n = q
                let d = time(q.start) - q.start
                (n.start, n.end) = (q.start + d, q.end + d)
                for k in n.words.indices { n.words[k].start += d; n.words[k].end += d }
                return n
            }
            if q.words.isEmpty { if time.isGone((q.start + q.end) / 2) { return nil } }
            let kept = q.words.indices.filter { !time.isGone((q.words[$0].start + q.words[$0].end) / 2) }
            guard q.words.isEmpty || !kept.isEmpty else { return nil }
            var n = q
            n.words = kept.compactMap { moved(q.words[$0]) }
            n.text = q.text(keeping: kept)
            n.start = time(q.start)
            n.end = max(time(q.end), n.words.last?.end ?? 0, n.start + 0.04)
            if let f = n.words.first, !time.isGone(q.start) || f.start < n.start { n.start = min(n.start, f.start) }
            return n
        }
        return c
    }
}
