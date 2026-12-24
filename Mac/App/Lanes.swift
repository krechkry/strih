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
    /// What tracks have when nobody set anything and there is room for it, and how low they go to fit by themselves.
    static let pic = 64.0, sound = 44.0, lowPic = 44.0, lowSound = 34.0
    /// The most a track grows by itself to fill its side.
    static let fill = 150.0
    /// The line never closes a side completely.
    static let leastSide = 34.0

    /// One side: its tracks from the line outwards. `common`: a height set for all of them, `own`: for one.
    struct Side: Equatable {
        var lanes: [Int], common: Double? = nil, own: [Int: Double] = [:]
        /// How much of the side isn't tracks: rows of captions, room for a new track. `spare`: what of it the tracks get
        /// when they wouldn't fit.
        var rest: Double, spare = 0.0
        func high(_ lane: Int, _ auto: Double) -> Double { min(Lanes.most, max(Lanes.least, own[lane] ?? common ?? auto)).rounded() }
        var isSet: Bool { common != nil || lanes.contains { own[$0] != nil } }
        func needs(_ auto: Double) -> Double { lanes.reduce(rest + Lanes.gap) { $0 + high($1, auto) + Lanes.between } }
        /// The height with which they fill the room. One with a height of its own doesn't change what the others have.
        func filling(_ room: Double) -> Double {
            min(Lanes.fill, max(Lanes.least, ((room - rest - Lanes.gap) / Double(max(1, lanes.count)) - Lanes.between).rounded(.down)))
        }
        /// The same tracks before anybody touched them.
        var plain: Side { .init(lanes: lanes, common: nil, rest: rest, spare: spare) }
    }

    /// Where the line is, and how high tracks without a height of their own are.
    var line = 0.0, pic = Lanes.pic, sound = Lanes.sound

    /// `top`: under the ruler, `bottom`: of the window. `part`: the line where the person put it, 0 to 1 of the room.
    /// `kept`: where it was by itself: it moves only as much as both sides need, so nothing jumps as tracks come and go.
    init(top: Double, bottom: Double, pics: Side, sounds: Side, part: Double? = nil, kept: Double? = nil) {
        // (a window that isn't on the screen yet has no height)
        let room = max(2 * Self.leastSide, bottom - top)
        if let part {
            let up = min(room - Self.leastSide, max(Self.leastSide, (room * part).rounded()))
            line = top + up
            pic = pics.common ?? pics.filling(up)
            sound = sounds.common ?? sounds.filling(room - up)
            return
        }
        // as high as usual, lower when there are more of them than fit
        let up0 = pics.plain, down0 = sounds.plain, fixed = up0.needs(0) + down0.needs(0) - Self.sum(up0, 0) - Self.sum(down0, 0)
        let fits = (room - fixed + up0.spare) / max(1, Self.sum(up0, Self.pic) + Self.sum(down0, Self.sound))
        let high = min(Self.pic, max(Self.lowPic, (Self.pic * fits).rounded(.down))), low = min(Self.sound, max(Self.lowSound, (Self.sound * fits).rounded(.down)))
        pic = pics.common ?? high
        sound = sounds.common ?? low
        let ends = top + Self.leastSide...max(top + Self.leastSide, bottom - Self.leastSide)
        if let kept, pics.isSet || sounds.isSet {
            // heights set by hand don't move the line, their side scrolls
            let down = down0.needs(low), up = min(up0.needs(high), max(room - down, up0.needs(high) - up0.spare))
            line = ends.clamp(up + down <= room ? min(bottom - down, max(top + up, kept)) : kept)
            return
        }
        let down = sounds.needs(sound), up = min(pics.needs(pic), max(room - down, pics.needs(pic) - pics.spare)), spare = room - up - down
        if let kept, spare >= 0 { line = min(bottom - down, max(top + up, kept)); return }
        if spare >= 0 {
            // some of the room above for the next track, the rest under the sounds
            line = top + up + min(spare, max(0, min((spare + Self.over) / 2, pic + Self.between) - Self.over)).rounded()
        } else if up <= room / 2 { line = top + up } else if down <= room / 2 { line = bottom - down } else { line = top + (room * 0.55).rounded() }
        line = ends.clamp(line)
    }
    private static func sum(_ s: Side, _ auto: Double) -> Double { s.lanes.reduce(0) { $0 + s.high($1, auto) } }

    // MARK: What fits on a track

    /// Room for pictures, a wave and a name, not only for the name.
    static func isLow(_ h: Double) -> Bool { h < 30 }
    /// Diamonds of the keyframes, the curve of the speed and transitions are only where they don't lie over each other.
    static func hasMarks(_ h: Double) -> Bool { h >= 44 }
    /// The sound under the pictures of a clip, more of it where there are none.
    static func wave(_ h: Double, pictures: Bool = true) -> Double { h < 34 ? 0 : min(90, max(13, (h * (pictures ? 0.3125 : 0.42)).rounded())) }
}
