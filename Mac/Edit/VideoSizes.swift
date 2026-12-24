import Foundation

/// The shorter side of the picture and frames a second.
typealias Facts = (short: Int, fps: Double)

/// What a timeline is made in: what the person picked for it, the rest by its footage.
extension VideoSize {
    static let sides = [720, 1080, 1440, 2160]
    static let rates: [Double] = [24, 25, 30, 50, 60]

    /// As big as the footage, but no less than Full HD and no more than 4K.
    static func most(_ short: Int) -> Int { min(2160, max(1080, short)) }

    /// The files the size and the frame rate go by.
    static func files(_ p: Project) -> Set<String> { Set(p.clips.filter { !$0.still && !$0.isGap }.map(\.mediaFile)) }

    /// The biggest footage on the first track, and the frame rate most of the video was shot in.
    static func facts(_ p: Project, _ seen: [String: Facts]) -> Facts {
        var short = 0, played: [Double: Double] = [:]
        for c in p.clips where !c.still && !c.isGap {
            guard let f = seen[c.mediaFile] else { continue }
            short = max(short, f.short)
            played[plays(f.fps), default: 0] += c.duration
        }
        let most = played.max { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value }
        return (short == 0 ? 1080 : short, most?.key ?? 30)
    }
    /// 50 and 60 fps are there to be slowed down, the video itself runs at half of it.
    private static func plays(_ f: Double) -> Double {
        if f > 100 { return f.truncatingRemainder(dividingBy: 25) < 1 ? 25 : 30 }
        if f > 40 { return abs(f - 50) < 2 ? 25 : 30 }
        return [23.976, 24, 25, 29.97, 30].min { abs($0 - f) < abs($1 - f) }!
    }

    /// "25", "23.98", in Czech "23,98".
    static func rate(_ f: Double, czech: Bool = false) -> String {
        abs(f - f.rounded()) < 0.005 ? "\(Int(f.rounded()))" : String(format: "%.2f", locale: Locale(identifier: czech ? "cs" : "en"), f)
    }
    /// What was picked: "2160p, 50 fps".
    var said: String? {
        let all: [String] = [side.map { "\($0)p" }, fps.map { "\(Self.rate($0)) fps" }].compactMap { $0 }
        return all.isEmpty ? nil : all.joined(separator: ", ")
    }
}

extension Project {
    mutating func pick(size side: Int?, fps: Double?) {
        guard var v = videoSize else { videoSize = VideoSize(side: side, fps: fps); return }
        (v.side, v.fps) = (side, fps)
        videoSize = side == nil && fps == nil && v.extra == Extra() ? nil : v
    }
}
