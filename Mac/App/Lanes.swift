import CoreGraphics
import Foundation
@testable import Bombocut

/// How high the tracks are and where the line between pictures and sounds is. Pictures grow up from the line, sounds
/// down from it, and each side scrolls by itself. Until somebody sets the heights the tracks fit themselves to the room.
struct Lanes: Equatable {
    /// `least`: a thin band of color with the name of the clip, still good to take hold of.
    static let least = 18.0, most = 220.0, words = 24.0, between = 4.0
    /// From the line to the first track on either side.
    static let gap = 5.0
    /// The least room above the highest track, to carry things to a new one, and under the last one.
    static let over = 26.0, under = 9.0
    /// What tracks have when nobody set anything and there is room for it. With less room they get lower together, down
    /// to a thin band, so all of them are seen.
    static let pic = 64.0, sound = 44.0
    /// The video doesn't go under this by itself. `lowest`: a height set for all tracks that makes a band also of it.
    static let mainLow = 44.0, lowest = 8.0
    /// The most a track grows by itself to fill its side.
    static let fill = 150.0
    /// The line never closes a side completely.
    static let leastSide = 34.0

    /// One side: its tracks from the line outwards. `common`: a height set for all of them, `own`: for one, `thin`:
    /// those with nothing that needs height (texts, an empty one), they make room for the others first. `main`: the
    /// video itself, it stays readable the longest.
    struct Side: Equatable {
        var lanes: [Int], common: Double? = nil, own: [Int: Double] = [:], thin: Set<Int> = [], main: Int? = nil, usual = Lanes.pic
        /// How much of the side isn't tracks: rows of captions, room for a new track. `spare`: what of it the tracks get
        /// when they wouldn't fit.
        var rest: Double, spare = 0.0
        /// The lowest `common`: all of them are thin bands then.
        var low: Double { main == nil ? Lanes.least : Lanes.lowest }
        /// How high a track is when the side is at `all`.
        func high(_ lane: Int, _ all: Double) -> Double {
            min(Lanes.most, max(Lanes.least, own[lane] ?? shaped(lane, common ?? all))).rounded()
        }
        private func shaped(_ lane: Int, _ h: Double) -> Double {
            guard h < usual else { return h }
            if thin.contains(lane) { return 2 * h - usual }
            guard lane == main else { return h }
            // slowly down to where a transition still fits on it, and only when all the others are bands the rest
            if h >= Lanes.least {
                let part: Double = (usual - h) / (usual - Lanes.least)
                return usual - part * (usual - Lanes.mainLow)
            }
            let part: Double = max(0, h - Lanes.lowest) / (Lanes.least - Lanes.lowest)
            return Lanes.least + part * (Lanes.mainLow - Lanes.least)
        }
        var isSet: Bool { common != nil || lanes.contains { own[$0] != nil } }
        func needs(_ auto: Double) -> Double { lanes.reduce(rest + Lanes.gap) { $0 + high($1, auto) + Lanes.between } }
        /// The most they can have in a room, at least a thin band. One with a height of its own changes nothing for the others.
        func filling(_ room: Double) -> Double {
            let all = plain
            return stride(from: Lanes.fill, to: Lanes.least, by: -1).first { all.needs($0) - spare <= room } ?? Lanes.least
        }
        /// By themselves they had `high` in the room `from`, now the side has `room`. What it got goes to its tracks, what
        /// it lost is taken from what was empty first. So the line can be moved by a hair and nothing jumps.
        func held(_ high: Double, from: Double, _ room: Double) -> Double {
            let more = max(0, room - from) / Double(max(1, lanes.count))
            return min(filling(room), high + more.rounded(.down))
        }
        /// The same tracks before anybody touched them.
        var plain: Side { .init(lanes: lanes, thin: thin, main: main, usual: usual, rest: rest, spare: spare) }
    }

    /// Where the line is, and how high tracks without a height of their own are. `home`: where the line would be by itself.
    var line = 0.0, pic = Lanes.pic, sound = Lanes.sound, home = 0.0

    /// `top`: under the ruler, `bottom`: of the window. `part`: the line where the person put it, 0 to 1 of the room.
    /// `kept`: where it was by itself: it moves only as much as both sides need, so nothing jumps as tracks come and go.
    init(top: Double, bottom: Double, pics: Side, sounds: Side, part: Double? = nil, kept: Double? = nil) {
        // (a window that isn't on the screen yet has no height)
        let room = max(2 * Self.leastSide, bottom - top), ends = Self.leastSide...room - Self.leastSide
        // as high as usual, lower when there are more of them than fit
        let a = pics.plain, b = sounds.plain, steps = Int(Self.pic - Self.least)
        func high(_ n: Int) -> (Double, Double) {
            let f = Double(n) / Double(steps), low = f * (Self.sound - Self.least)
            return (Self.least + Double(n), (Self.least + low).rounded(.down))
        }
        let n = stride(from: steps, to: 0, by: -1).first { let h = high($0); return a.needs(h.0) - a.spare + b.needs(h.1) <= room } ?? 0
        let (h, l) = high(n)
        // (heights set by hand don't move the line, their side scrolls)
        let down = b.needs(l), least = a.needs(h) - a.spare, up = min(a.needs(h), max(room - down, least)), free = room - up - down
        var own = (room * 0.55).rounded()
        if free >= 0, let kept {
            own = min(room - down, max(up, kept - top))
        } else if free >= 0 {
            // some of the room above for the next track, the rest under the sounds
            let next = min((free + Self.over) / 2, h + Self.between) - Self.over
            own = up + min(free, max(0, next)).rounded()
        } else if up <= room / 2 {
            own = up   // (more than fits even as thin bands)
        } else if down <= room / 2 {
            own = room - down
        }
        let mine = ends.clamp(own)
        let now = part.map { ends.clamp((room * $0).rounded()) } ?? mine
        (home, line) = (top + mine, top + now)
        pic = pics.common.map((pics.low...Self.most).clamp) ?? (part == nil ? h : pics.held(h, from: mine, now))
        sound = sounds.common.map((sounds.low...Self.most).clamp) ?? (part == nil ? l : sounds.held(l, from: room - mine, room - now))
    }

    /// All tracks of a side higher or lower at once. Those with a height of their own keep their proportion to the others,
    /// also when some of them are at the end already: it goes on until all are.
    static func grown(_ common: Double, _ own: [String: Double], by f: Double, low: Double = least) -> (common: Double, own: [String: Double]) {
        let ends = f < 1 ? [low / common] + own.values.map { Self.least / $0 } : [Self.most / common] + own.values.map { Self.most / $0 }
        let f = f < 1 ? max(f, min(1, ends.min()!)) : min(f, max(1, ends.max()!))
        return (common * f, own.mapValues { $0 * f })
    }

    /// Heights by hand belong to what is on the track: they go with it to another one and end when the track does.
    /// `was`, `now`: what lies on the tracks, by their names inside.
    static func follow(_ own: [String: Double], was: [UUID: String], now: [UUID: String], tracks: Set<String>) -> [String: Double] {
        guard !own.isEmpty, was != now else { return own }
        // from where to where how many things went
        var went: [String: [String: Int]] = [:], came: [String: [String: Int]] = [:]
        for (id, a) in was { if let b = now[id] { went[a, default: [:]][b, default: 0] += 1; came[b, default: [:]][a, default: 0] += 1 } }
        /// Where most of a track is now, it itself when that is as much as anywhere else.
        func home(_ t: String) -> String {
            guard let c = went[t], let n = c.values.max(), c[t] != n else { return t }
            return c.filter { $0.value == n }.keys.min() ?? t
        }
        // (things put among others don't change the track they come to: at least as much has to come as was there)
        func leads(_ t: String, _ to: String) -> Bool { let c = came[to] ?? [:]; return c[t, default: 0] >= c.values.max() ?? 0 }
        var out: [String: Double] = [:]
        for (t, h) in own.sorted(by: { $0.key < $1.key }) {
            let to = home(t)
            if to != t, leads(t, to) { if out[to] == nil { out[to] = h } } else if tracks.contains(t), leads(t, t) { out[t] = h }
        }
        return out
    }

    // MARK: What fits on a track

    /// Room for pictures, a wave and a name, not only for the name.
    static func isLow(_ h: Double) -> Bool { h < 30 }
    /// Diamonds of the keyframes, transitions and the curve of the speed are only where they don't lie over each other
    /// and over the name: diamonds need the least room, the curve goes through the middle of the pictures (`film`).
    static func hasKeys(_ h: Double) -> Bool { h >= 40 }
    static func hasJoins(_ h: Double) -> Bool { h >= mainLow }
    static func hasCurve(film: Double) -> Bool { film >= 40 }
    /// How high a transition is drawn: under the name and over the diamonds.
    static func join(_ h: Double) -> Double { min(18, h - 38) }
    /// The sound under the pictures of a clip, more of it where there are none.
    static func wave(_ h: Double, pictures: Bool = true) -> Double { h < 34 ? 0 : min(90, max(13, (h * (pictures ? 0.3125 : 0.42)).rounded())) }
}
