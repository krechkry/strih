import Foundation

// Keyframes by function (iOS 1.6 11, Krystof 2026-12-26: "keyframes should only ever be about what you are changing").
// Until 1.5.2 one keyframe held everything about a clip: placement, Adjust and crop. A mask with one keyframe then had a
// keyframe on every other one too. Now each function has keyframes of its own: own times, own easing, own deleting.
//
// In memory: one flat list, sorted by time, every keyframe says what it is about (`KeyGroup`). A group without
// keyframes is the clip's (layer's, Stack's) fixed value. Times are what they always were: source seconds on a clip,
// seconds from the start on a layer and on a Stack.
//
// In the file there are two lists:
// - `keyframes` (layers: `keys`): the shared keyframes older versions, Android and the Mac read. Always written: all the
//   groups together, eased as close as one easing can (`SharedKeyframe.merge`).
// - `groupKeys`: the keyframes as they are here. Written only when the shared list can't say the same, so a project
//   that doesn't use it has the same file as before. Older versions carry it along unread (KeepUnknown). When somebody
//   changed the shared list there, the two no longer agree and the shared one wins: what was done there counts.
//
// Room to grow: an item of `groupKeys` is {of, t, ease, easeDir, value}. Splitting further (only x, only the rotation)
// is another `of` with a smaller value. A version that doesn't know an `of` opens the project to look at only (`ReadLog`),
// and unknown fields of a keyframe (handles of a curve) are kept in `extra`.

/// What a keyframe is about: the parts of a look that move on their own.
enum KeyGroup: String, Codable, Hashable, CaseIterable {
    /// Transform: place, size, turn, stretch, anchor, 3D.
    case move
    /// Adjust: light, color, film effects and Opacity (it is set there).
    case adjust
    /// Crop: the rectangle, ellipse or curve, its soft edge.
    case crop

    fileprivate var rank: Int { self == .move ? 0 : self == .adjust ? 1 : 2 }
}

/// What the Adjust panel sets. On a layer only the opacity is keyframed, its effects are for the whole layer.
struct AdjustLook: Codable, Hashable {
    var extra = Extra()
    var effects = Effects()
    var opacity = 1.0

    init(effects: Effects = Effects(), opacity: Double = 1) { self.effects = effects; self.opacity = opacity }

    enum CodingKeys: String, CodingKey { case extra, effects, opacity }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        effects = try c.decodeIfPresent(Effects.self, forKey: .effects) ?? Effects()
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? 1
        extra = try c.decode(Extra.self, forKey: .extra)
    }
}

enum KeyValue: Hashable {
    case move(ClipTransform)
    case adjust(AdjustLook)
    case crop(CropRect)

    var group: KeyGroup {
        switch self {
        case .move: return .move
        case .adjust: return .adjust
        case .crop: return .crop
        }
    }

    static func lerp(_ a: KeyValue, _ b: KeyValue, _ f: Double) -> KeyValue {
        switch (a, b) {
        case (.move(let x), .move(let y)): return .move(ClipTransform.lerp(x, y, f))
        case (.adjust(let x), .adjust(let y)):
            var v = AdjustLook(effects: Effects.lerp(x.effects, y.effects, f), opacity: x.opacity + (y.opacity - x.opacity) * f)
            v.extra = f < 0.5 ? x.extra : y.extra
            return .adjust(v)
        case (.crop(let x), .crop(let y)): return .crop(CropRect.lerp(x, y, f))
        default: return a
        }
    }
}

/// One keyframe of one function.
struct Keyframe: Codable, Hashable, Identifiable {
    var extra = Extra()
    var id = UUID()
    var t: Double            // source seconds on a clip (trims and speed keep it on its frame), else from the start
    var value: KeyValue
    var ease: Ease = .smooth // easing towards the next keyframe of the same group
    var easeDir: EaseDir?    // nil = both
    /// Unknown fields of the shared keyframe's `look` it came from (see `SharedKeyframe`).
    var lookExtra = Extra()

    var group: KeyGroup { value.group }

    init(id: UUID = UUID(), t: Double, _ value: KeyValue, ease: Ease = .smooth, easeDir: EaseDir? = nil) {
        self.id = id
        self.t = t
        self.value = value
        self.ease = ease
        self.easeDir = easeDir
    }

    /// Another easing. A curve of its own from a newer version (`curve`, planned for 1.7) was for the old one: it goes,
    /// or that version would still play it.
    mutating func setEase(_ e: Ease, _ dir: EaseDir?) {
        ease = e
        easeDir = dir == .both ? nil : dir
        extra.drop("curve")
    }

    /// The placement, when it is about that (setting it on another keyframe does nothing).
    var transform: ClipTransform? {
        get { if case .move(let v) = value { return v }; return nil }
        set { if let v = newValue, group == .move { value = .move(v) } }
    }
    var adjust: AdjustLook? {
        get { if case .adjust(let v) = value { return v }; return nil }
        set { if let v = newValue, group == .adjust { value = .adjust(v) } }
    }
    var crop: CropRect? {
        get { if case .crop(let v) = value { return v }; return nil }
        set { if let v = newValue, group == .crop { value = .crop(v) } }
    }

    enum CodingKeys: String, CodingKey { case extra, of, id, t, value, ease, easeDir, look }

    private struct Only: Codable { var extra = Extra() }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        t = try c.decode(Double.self, forKey: .t)
        switch try c.decode(KeyGroup.self, forKey: .of) {
        case .move: value = .move(try c.decode(ClipTransform.self, forKey: .value))
        case .adjust: value = .adjust(try c.decode(AdjustLook.self, forKey: .value))
        case .crop: value = .crop(try c.decode(CropRect.self, forKey: .value))
        }
        ease = (try? c.decodeIfPresent(Ease.self, forKey: .ease)) ?? .smooth
        easeDir = try? c.decodeIfPresent(EaseDir.self, forKey: .easeDir)
        lookExtra = (try? c.decodeIfPresent(Only.self, forKey: .look))?.extra ?? Extra()
        extra = try c.decode(Extra.self, forKey: .extra)
    }

    func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode(extra, forKey: .extra)
        try c.encode(group, forKey: .of)
        try c.encode(id, forKey: .id)
        try c.encode(t, forKey: .t)
        switch value {
        case .move(let v): try c.encode(v, forKey: .value)
        case .adjust(let v): try c.encode(v, forKey: .value)
        case .crop(let v): try c.encode(v, forKey: .value)
        }
        try c.encode(ease, forKey: .ease)
        try c.encodeIfPresent(easeDir, forKey: .easeDir)
        if !lookExtra.isEmpty { try c.encode(Only(extra: lookExtra), forKey: .look) }
    }
}

// MARK: Reading and changing a list of keyframes

extension Array where Element == Keyframe {
    func has(_ g: KeyGroup) -> Bool { contains { $0.group == g } }
    func of(_ g: KeyGroup) -> [Keyframe] { filter { $0.group == g } }

    /// The group's keyframes around time `s`: the one before it and the one at or after it.
    private func around(_ g: KeyGroup, _ s: Double) -> (before: Int?, after: Int?) {
        var before: Int?
        for k in indices where self[k].group == g {
            if self[k].t >= s { return (before, k) }
            before = k
        }
        return (before, nil)
    }

    /// The group's value at time `s` (nil: it has no keyframes).
    func value(_ g: KeyGroup, at s: Double) -> KeyValue? {
        let (a, b) = around(g, s)
        guard let b else { return a.map { self[$0].value } }
        guard let a, self[b].t > s else { return self[b].value }
        let f = (s - self[a].t) / Swift.max(self[b].t - self[a].t, 1e-9)
        return KeyValue.lerp(self[a].value, self[b].value, self[a].ease.apply(Swift.min(Swift.max(f, 0), 1), self[a].easeDir ?? .both))
    }

    func transform(at s: Double) -> ClipTransform? {
        if case .move(let v)? = value(.move, at: s) { return v }
        return nil
    }
    func adjust(at s: Double) -> AdjustLook? {
        if case .adjust(let v)? = value(.adjust, at: s) { return v }
        return nil
    }
    func crop(at s: Double) -> CropRect? {
        if case .crop(let v)? = value(.crop, at: s) { return v }
        return nil
    }

    /// `look` with what is keyframed as it is at time `s`.
    func look(_ look: Look, at s: Double) -> Look {
        guard !isEmpty else { return look }
        var l = look
        if let t = transform(at: s) { l.transform = t }
        if let a = adjust(at: s) { l.effects = a.effects; l.opacity = a.opacity }
        return l
    }

    /// The crop at time `s`: its keyframes', or the fixed one.
    func crop(_ fixed: CropRect?, at s: Double) -> CropRect? {
        guard let c = crop(at: s) else { return fixed }
        // (a curve with too few points yet still is what the Crop panel shows and adds to, inbox 2026-12-23)
        return c == CropRect() ? nil : c
    }

    mutating func insert(_ k: Keyframe) {
        append(k)
        sortByTime()
    }

    mutating func sortByTime() { sort { $0.t != $1.t ? $0.t < $1.t : $0.group.rank < $1.group.rank } }

    /// The value on the group's keyframe where `isHere`, or on a new one at `s`.
    mutating func set(_ v: KeyValue, at s: Double, isHere: (Double) -> Bool) {
        if let k = firstIndex(where: { $0.group == v.group && isHere($0.t) }) { self[k].value = v } else { insert(Keyframe(t: s, v)) }
    }

    mutating func drop(_ g: KeyGroup) { removeAll { $0.group == g } }

    /// Copies with ids of their own (a copy never moves with what it was copied from).
    var renewed: [Keyframe] { map { var k = $0; k.id = UUID(); return k } }

    /// Every placement changed the same way (the other groups stay as they are).
    mutating func editTransforms(_ change: (inout ClipTransform) -> Void) {
        for k in indices { if var t = self[k].transform { change(&t); self[k].transform = t } }
    }
    mutating func editAdjusts(_ change: (inout AdjustLook) -> Void) {
        for k in indices { if var a = self[k].adjust { change(&a); self[k].adjust = a } }
    }

    /// Cut in two at time `s`: each half keeps its keyframes, and every group that has some gets one at the cut in both,
    /// so nothing jumps.
    func halves(at s: Double) -> (first: [Keyframe], second: [Keyframe]) {
        (filter { $0.t < s - 0.001 } + held(at: s), held(at: s) + filter { $0.t > s + 0.001 })
    }

    /// New keyframes at time `s` holding what shows there, for every group that has some.
    func held(at s: Double) -> [Keyframe] { KeyGroup.allCases.compactMap { g in value(g, at: s).map { Keyframe(t: s, $0) } } }

    /// Moved in time.
    func shifted(_ dt: Double) -> [Keyframe] { map { var k = $0; k.t += dt; return k } }
}

/// Something with keyframes: a clip, a layer, a Stack.
protocol Keyframed {
    var keyframes: [Keyframe] { get set }
    var transform: ClipTransform { get set }
    var opacity: Double { get set }
    var effects: Effects { get set }
    var crop: CropRect? { get set }
    /// Its Adjust effects are keyframed with the opacity (a layer's are for the whole layer).
    static var keysEffects: Bool { get }
    /// Which keyframe times count as the same place as time `s` (within about a frame on the timeline).
    func isHere(_ s: Double) -> (Double) -> Bool
    /// An old shared keyframe that changes nothing: whose it is now.
    var restGroup: KeyGroup { get }
    /// Its placement keyframes stay though they are all the same (see `Overlay`).
    func keepsStill(_ t: ClipTransform) -> Bool
}

extension Keyframed {
    var restGroup: KeyGroup { .move }
    func keepsStill(_ t: ClipTransform) -> Bool { false }

    /// The value the group has without keyframes.
    func fixed(_ g: KeyGroup) -> KeyValue {
        switch g {
        case .move: return .move(transform)
        case .adjust: return .adjust(AdjustLook(effects: Self.keysEffects ? effects : Effects(), opacity: opacity))
        case .crop: return .crop(crop ?? CropRect())
        }
    }

    mutating func setFixed(_ v: KeyValue) {
        switch v {
        case .move(let t): transform = t
        case .adjust(let a):
            if Self.keysEffects { effects = a.effects }
            opacity = a.opacity
        case .crop(let c): crop = c == CropRect() ? nil : c
        }
    }

    /// The group's value at time `s`: its keyframes', or the fixed one.
    func value(_ g: KeyGroup, at s: Double) -> KeyValue { keyframes.value(g, at: s) ?? fixed(g) }

    /// What an edit at time `s` starts from: the keyframe that is there, else what shows.
    func editedValue(_ g: KeyGroup, at s: Double) -> KeyValue {
        keyframe(g, at: s).map { keyframes[$0].value } ?? value(g, at: s)
    }

    /// Index of the group's keyframe at time `s`.
    func keyframe(_ g: KeyGroup, at s: Double) -> Int? {
        guard keyframes.has(g) else { return nil }
        let here = isHere(s)
        return keyframes.firstIndex { $0.group == g && here($0.t) }
    }

    /// The group's value at time `s` set: the fixed one, on the keyframe there, or on a new one. No other group's
    /// keyframes change.
    mutating func set(_ v: KeyValue, at s: Double) {
        if keyframes.has(v.group) { keyframes.set(v, at: s, isHere: isHere(s)) } else { setFixed(v) }
    }

    /// The placement and Adjust at time `s` changed. Only what really changed is written, each into its own group.
    mutating func editLook(at s: Double, _ change: (inout Look) -> Void) {
        guard case .move(let t) = editedValue(.move, at: s), case .adjust(let a) = editedValue(.adjust, at: s) else { return }
        let was = Look(transform: t, opacity: a.opacity, effects: a.effects)
        var l = was
        change(&l)
        if l.transform != was.transform { set(.move(l.transform), at: s) }
        if l.opacity != was.opacity || l.effects != was.effects {
            var n = a
            n.opacity = l.opacity
            n.effects = l.effects
            set(.adjust(n), at: s)
        }
    }

    mutating func editCrop(at s: Double, _ change: (inout CropRect) -> Void) {
        guard case .crop(var c) = editedValue(.crop, at: s) else { return }
        change(&c)
        // (without keyframes a crop with nothing in it stays one while the panel works on it)
        if keyframes.has(.crop) { set(.crop(c), at: s) } else { crop = c }
    }

    /// The group stops moving: `v` all the time.
    mutating func hold(_ v: KeyValue) {
        keyframes.drop(v.group)
        setFixed(v)
    }

    /// The diamond: a keyframe of the group at time `s` holding what shows there.
    mutating func addKeyframe(_ g: KeyGroup, at s: Double) { keyframes.insert(Keyframe(t: s, value(g, at: s))) }

    /// Takes keyframe `k` out. The group's last one gone: the picture stays as it was on it.
    mutating func removeKeyframe(_ k: Int) {
        let gone = keyframes.remove(at: k)
        if !keyframes.has(gone.group) { setFixed(gone.value) }
    }

    // MARK: The shared keyframes of the file

    /// The keyframes as older versions have them, everything in one. Setting them sorts them into the groups.
    var sharedKeyframes: [SharedKeyframe] {
        get { SharedKeyframe.merge(keyframes, look: Look(transform: transform, opacity: opacity, effects: Self.keysEffects ? effects : Effects())) }
        set {
            var fixed = Look(transform: transform, opacity: opacity, effects: Self.keysEffects ? effects : Effects())
            let still = newValue.first.map { keepsStill($0.look.transform) } ?? false
            keyframes = SharedKeyframe.split(newValue, look: &fixed, crop: &crop, rest: restGroup, keepMove: still)
            transform = fixed.transform
            opacity = fixed.opacity
            if Self.keysEffects { effects = fixed.effects }
        }
    }

    /// After reading: `own` when it still says the same as the shared keyframes (nobody changed those since).
    mutating func takeKeyframes(shared: [SharedKeyframe], own: [Keyframe]?) {
        if let own, !own.isEmpty {
            keyframes = own
            keyframes.sortByTime()
            let mine = sharedKeyframes
            if mine.count == shared.count, zip(mine, shared).allSatisfy({ $0.isClose(to: $1, crop) }) { return }
        }
        sharedKeyframes = shared
    }

    /// The groups' own keyframes for the file: nil when the shared ones say all of it.
    func ownKeyframes(_ shared: [SharedKeyframe]) -> [Keyframe]? {
        guard !keyframes.isEmpty else { return nil }
        var read = self
        read.sharedKeyframes = shared
        let same = read.keyframes == keyframes && KeyGroup.allCases.allSatisfy { keyframes.has($0) || read.fixed($0) == fixed($0) }
        return same ? nil : keyframes
    }
}

// MARK: The shared keyframes older versions and Android have

/// One keyframe about everything, the way it is in the file.
struct SharedKeyframe: Codable, Hashable, Identifiable {
    var extra = Extra()
    var id = UUID()
    var t: Double
    var look: Look
    var ease: Ease = .smooth
    var easeDir: EaseDir?
    /// nil: the fixed crop (always so before crops had keyframes).
    var crop: CropRect?
}

extension SharedKeyframe {
    /// The shared keyframes sorted into the groups. A group that is the same on all of them gets none, it becomes the
    /// fixed value. When nothing changes at all (a single keyframe), they stay with `rest`.
    static func split(_ shared: [SharedKeyframe], look: inout Look, crop: inout CropRect?, rest: KeyGroup = .move,
                      keepMove: Bool = false) -> [Keyframe] {
        guard let first = shared.first else { return [] }
        let cropped = shared.contains { $0.crop != nil }
        let crops = shared.map { $0.crop ?? crop ?? CropRect() }
        var groups: [KeyGroup] = []
        if keepMove || shared.contains(where: { $0.look.transform != first.look.transform }) { groups.append(.move) }
        if shared.contains(where: { $0.look.effects != first.look.effects || $0.look.opacity != first.look.opacity }) { groups.append(.adjust) }
        if cropped, crops.contains(where: { $0 != crops[0] }) { groups.append(.crop) }
        if groups.isEmpty { groups = [rest] }

        if !groups.contains(.move) { look.transform = first.look.transform }
        if !groups.contains(.adjust) { look.effects = first.look.effects; look.opacity = first.look.opacity }
        if cropped, !groups.contains(.crop) { crop = crops[0] == CropRect() ? nil : crops[0] }

        var out: [Keyframe] = []
        for (k, s) in shared.enumerated() {
            for (n, g) in groups.enumerated() {
                let v: KeyValue
                switch g {
                case .move: v = .move(s.look.transform)
                case .adjust: v = .adjust(AdjustLook(effects: s.look.effects, opacity: s.look.opacity))
                case .crop: v = .crop(crops[k])
                }
                var key = Keyframe(id: n == 0 ? s.id : s.id.other(g.rank), t: s.t, v, ease: s.ease, easeDir: s.easeDir)
                if n == 0 { key.extra = s.extra; key.lookExtra = s.look.extra }
                out.append(key)
            }
        }
        out.sortByTime()
        return out
    }

    /// All the groups in one list: a keyframe wherever any of them has one. `look`: the fixed values.
    /// Between two of them there is only one easing. Where the groups are eased differently (or a keyframe of one cuts
    /// a move of another) the closest one is used, and where it would be off by more than a bit, one more keyframe goes
    /// in between.
    static func merge(_ keys: [Keyframe], look: Look) -> [SharedKeyframe] {
        let groups = KeyGroup.allCases.filter(keys.has)
        guard let only = groups.first else { return [] }
        func shared(_ t: Double, _ k: Keyframe?) -> SharedKeyframe {
            var l = keys.look(look, at: t)
            l.extra = k?.lookExtra ?? Extra()
            var s = SharedKeyframe(t: t, look: l)
            if let k { s.extra = k.extra; s.id = k.id; s.ease = k.ease; s.easeDir = k.easeDir }
            if groups.contains(.crop) { s.crop = keys.crop(at: t) }
            return s
        }
        func put(_ v: KeyValue, _ s: inout SharedKeyframe) {
            switch v {
            case .move(let t): s.look.transform = t
            case .adjust(let a): s.look.effects = a.effects; s.look.opacity = a.opacity
            case .crop(let c): s.crop = c
            }
        }
        if groups.count == 1 {
            return keys.map { k in
                var s = shared(k.t, k)
                put(k.value, &s)   // (its own, also when two sit on the same time)
                return s
            }
        }
        let lists = groups.map { keys.of($0) }
        var times: [Double] = []
        for k in keys where times.last.map({ k.t - $0 > 1e-6 }) ?? true { times.append(k.t) }
        /// Fits the easing of each stretch, with keyframes in between where one easing isn't enough.
        func fitted(_ a: Double, _ b: Double, _ depth: Int) -> [(t: Double, ease: Ease, dir: EaseDir?)] {
            let parts = lists.compactMap { Part($0, a, b) }
            let (ease, dir, off) = Part.fit(parts)
            guard off > 0.02, depth > 0, b - a > 0.1 else { return [(a, ease, dir)] }
            let m = (a + b) / 2
            return fitted(a, m, depth - 1) + fitted(m, b, depth - 1)
        }
        var out: [SharedKeyframe] = []
        for (n, t) in times.enumerated() {
            let here = keys.first { abs($0.t - t) <= 1e-6 && $0.group == only } ?? keys.first { abs($0.t - t) <= 1e-6 }
            var s = shared(t, here)
            // two keyframes of one group on the same time (a jump): what it jumps to goes on a keyframe of its own
            let jumps = lists.compactMap { list -> KeyValue? in
                let same = list.filter { abs($0.t - t) <= 1e-6 }
                return same.count > 1 ? same.last?.value : nil
            }
            if !jumps.isEmpty {
                out.append(s)
                s.id = s.id.other(14)
                for v in jumps { put(v, &s) }
            }
            guard n + 1 < times.count else {
                out.append(s)
                break
            }
            for (k, f) in fitted(t, times[n + 1], 2).enumerated() {
                if k > 0 {
                    s = shared(f.t, nil)
                    // the same one every time the project is written
                    if let here { s.id = here.id.other(15 + k) }
                }
                s.ease = f.ease
                s.easeDir = f.dir
                out.append(s)
            }
        }
        return out
    }

    /// One group's stretch between two shared keyframes: which part of its own easing plays there.
    private struct Part {
        let ease: Ease, dir: EaseDir?
        let from: Double, to: Double   // of the way between its own two keyframes
        let moves: Bool

        init?(_ keys: [Keyframe], _ a: Double, _ b: Double) {
            guard let k = keys.lastIndex(where: { $0.t <= a + 1e-6 }), k + 1 < keys.count else { return nil }
            let p = keys[k], q = keys[k + 1], long = max(q.t - p.t, 1e-9)
            (ease, dir) = (p.ease, p.easeDir)
            (from, to) = (max(0, (a - p.t) / long), min(1, (b - p.t) / long))
            moves = p.value != q.value
        }

        var whole: Bool { from < 1e-5 && to > 1 - 1e-5 }

        /// How far one easing over the stretch is from this part (of the whole way between its two keyframes).
        func off(_ e: Ease, _ d: EaseDir) -> Double {
            let f0 = ease.apply(from, dir ?? .both), f1 = ease.apply(to, dir ?? .both)
            var most = 0.0
            for n in 1...7 {
                let u = Double(n) / 8
                let real = ease.apply(from + (to - from) * u, dir ?? .both)
                most = max(most, abs(f0 + (f1 - f0) * e.apply(u, d) - real))
            }
            return most
        }

        static func fit(_ all: [Part]) -> (Ease, EaseDir?, Double) {
            let moving = all.filter(\.moves)
            // whole stretches eased the same: exactly that
            let look = moving.isEmpty ? all : moving
            guard let first = look.first else { return (.smooth, nil, 0) }
            if look.allSatisfy({ $0.whole && $0.ease == first.ease && $0.dir == first.dir }) { return (first.ease, first.dir, 0) }
            if moving.isEmpty { return (.smooth, nil, 0) }
            var best: (Ease, EaseDir?, Double) = (.linear, nil, .infinity)
            for e in Ease.allCases {
                for d in e == .linear ? [EaseDir.both] : EaseDir.allCases {
                    let off = moving.reduce(0) { max($0, $1.off(e, d)) }
                    if off < best.2 - 1e-9 { best = (e, d == .both ? nil : d, off) }
                }
            }
            return best
        }
    }

    /// The same keyframe, give or take rounding (another app read it and wrote it again).
    func isClose(to o: SharedKeyframe, _ fixed: CropRect?) -> Bool {
        func same(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-6 }
        func same(_ a: [Double], _ b: [Double]) -> Bool { a.count == b.count && zip(a, b).allSatisfy { same($0, $1) } }
        guard same(t, o.t), ease == o.ease, (easeDir ?? .both) == (o.easeDir ?? .both), same(look.opacity, o.look.opacity) else { return false }
        func numbers(_ t: ClipTransform) -> [Double] {
            [t.x, t.y, t.scale, t.rotation, t.stretchX, t.stretchY, t.anchorX, t.anchorY,
             t.tiltX, t.tiltY, t.roll, t.perspective, t.depth, t.hideBack ? 1 : 0]
        }
        guard same(numbers(look.transform), numbers(o.look.transform)) else { return false }
        let (a, b) = (look.effects, o.look.effects)
        guard LookParam.allCases.allSatisfy({ same($0.get(look), $0.get(o.look)) }),
              same(a.curve, b.curve), same(a.curveR, b.curveR), same(a.curveG, b.curveG), same(a.curveB, b.curveB),
              same(a.hslHue, b.hslHue), same(a.hslSat, b.hslSat), same(a.hslLum, b.hslLum),
              same(a.wheels, b.wheels) else { return false }
        func numbers(_ c: CropRect) -> [Double] {
            var n: [Double] = [c.left, c.top, c.right, c.bottom, c.softness, c.radius, c.feather, c.growth]
            n += [c.invert, c.choppy, c.closed, c.flipX, c.flipY].map { $0 ? 1 : 0 }
            if let e = c.ellipse { n += [e.cx, e.cy, e.rx, e.ry] }
            for s in c.shapes { n += [Double(s.points.count), s.closed ? 1 : 0, s.isHole ? 1 : 0] + s.points.flatMap { [$0.x, $0.y, $0.isCorner ? 1 : 0] } }
            return n
        }
        let (c, d) = (crop ?? fixed ?? CropRect(), o.crop ?? fixed ?? CropRect())
        return c.kind == d.kind && same(numbers(c), numbers(d))
    }
}

private extension UUID {
    /// Another id made from this one, the same every time.
    func other(_ n: Int) -> UUID {
        var b = uuid
        b.15 ^= UInt8(truncatingIfNeeded: 0x51 + n)
        b.14 ^= 0xA7
        return UUID(uuid: b)
    }
}

// MARK: One way of counting Adjust (see LogCurve.swift)

extension Effects {
    static func settle(_ fixed: inout Effects, _ keys: inout [Keyframe]) {
        let old = fixed.countsOldWay || keys.contains { $0.adjust?.effects.countsOldWay == true }
        func math(_ e: Effects) -> Int { old ? 1 : max(e.math, newestMath) }
        if fixed.math != math(fixed) { fixed.math = math(fixed) }
        for i in keys.indices {
            guard var a = keys[i].adjust, a.effects.math != math(a.effects) else { continue }
            a.effects.math = math(a.effects)
            keys[i].adjust = a
        }
    }
}
