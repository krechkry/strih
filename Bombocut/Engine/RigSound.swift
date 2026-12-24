@preconcurrency import AVFoundation
import Foundation

/// The microphones of a podcast. After hundreds of cuts a sound is hundreds of pieces: every microphone plays them from
/// one track of the composition, not each from its own. Only for projects with more cameras or microphones (`Rig`), all
/// others are put together as they always were.
enum RigSound {
    /// The voice goes down and up again this fast where something was cut out, so the cut doesn't click.
    static let soft = 0.006
    /// A clock that runs wrong is put right once it is this much off. Playing the sound a hair faster instead would be
    /// thousands of slightly different speeds, and the system's player stops for good on them.
    static let slip = 0.005

    private struct Key: Hashable { var url: URL, lane: Int, gain: Double }

    /// A stretch of a sound that is played as it was recorded.
    struct Bit: Equatable { var start: Double, end: Double, inPoint: Double, up: Bool, down: Bool }

    /// One sound as stretches between its quiet moments, each right in its middle. `up`, `down`: it starts and ends
    /// where something else is (always true at the ends of the sound).
    static func bits(_ a: AudioItem, _ rests: [Double]?) -> [Bit] {
        let drift = abs(a.speed - 1), long = a.duration * a.speed
        var cuts: [Double] = []
        if drift * long > slip {
            let mine = (rests ?? []).filter { $0 > a.inPoint + 0.5 && $0 < a.inPoint + long - 0.5 }
            // (nobody listened for the quiet ones: evenly)
            cuts = rests != nil ? mine : (1..<max(2, Int((drift * long / slip).rounded(.up)))).map { a.inPoint + long * Double($0) / (drift * long / slip).rounded(.up) }
        }
        let edges = [a.inPoint] + cuts + [a.inPoint + long]
        return zip(edges, edges.dropFirst()).enumerated().map { k, e in
            let from = a.start + (e.0 - a.inPoint) / a.speed, to = a.start + (e.1 - a.inPoint) / a.speed
            return Bit(start: from, end: to, inPoint: max(0, (e.0 + e.1) / 2 - (to - from) / 2), up: k == 0, down: k == edges.count - 2)
        }
    }

    static func put(_ project: Project, into comp: AVMutableComposition, until end: Double, opened: (URL) -> AVURLAsset) async -> (done: Set<UUID>, params: [AVMutableAudioMixInputParameters]) {
        guard project.isRigged, let rig = project.rig else { return ([], []) }
        let by = Dictionary(rig.parts.map { ($0.file, $0) }, uniquingKeysWith: { a, _ in a }), ducked = Set((project.autoMix?.ducks ?? []).map(\.audioID))
        var rows: [Key: [AudioItem]] = [:]
        // (another speed than its clock's is the person's own, that goes the way of any other sound)
        // (nor is one with effects: their sound is a file of its own for each piece)
        func plain(_ a: AudioItem) -> Bool { (a.audioFX ?? []).allSatisfy(\.idle) }
        for a in project.audio where !a.isOff && a.volume > 0.001 && a.start < end - 0.02 && !ducked.contains(a.id) && plain(a) {
            guard let p = by[a.file], abs(a.speed - p.rate) < 1e-6 else { continue }
            rows[Key(url: SpeechCleanup.readyURL(a) ?? Paths.mediaURL(a.file), lane: a.lane ?? 1, gain: GainTap.split(a.volume).1), default: []].append(a)
        }
        var done: Set<UUID> = [], params: [AVMutableAudioMixInputParameters] = []
        for (key, row) in rows.sorted(by: { ($0.key.lane, $0.key.url.path, $0.key.gain) < ($1.key.lane, $1.key.url.path, $1.key.gain) }) {
            let asset = opened(key.url)   // (a track doesn't keep its file open)
            defer { withExtendedLifetime(asset) {} }
            guard let src = await AudioPick.track(asset), let (range, scale) = try? await src.load(.timeRange, .naturalTimeScale) else { continue }
            // whole samples of the file: a piece that starts between two of them is a sample late, a thousand pieces a frame
            func at(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: scale > 7000 ? scale : 48_000) }
            var tracks: [(track: AVMutableCompositionTrack, p: AVMutableAudioMixInputParameters, end: CMTime)] = []
            let some = row.sorted { $0.start < $1.start }
            // where it goes on as it was recorded nothing changes
            func follows(_ x: AudioItem, _ y: AudioItem) -> Bool { abs(x.end - y.start) < 0.001 && abs(x.inPoint + x.duration * x.speed - y.inPoint) < 0.002 }
            for (k, a) in some.enumerated() {
                done.insert(a.id)
                let start = at(a.start)
                // two pieces over each other: the second one gets a track of its own
                var i = tracks.firstIndex { $0.end <= start + at(0.0005) }
                if i == nil {
                    guard let t = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
                    let p = AVMutableAudioMixInputParameters(track: t)
                    p.audioTapProcessor = GainTap.make(gain: key.gain)
                    p.setVolume(0, at: .zero)
                    params.append(p)
                    tracks.append((t, p, .zero))
                    i = tracks.count - 1
                }
                let t = tracks[i!].track, p = tracks[i!].p, vol = GainTap.split(a.volume).0, f = a.fades
                let before = k > 0 && follows(some[k - 1], a), after = k + 1 < some.count && follows(a, some[k + 1])
                for b in bits(a, by[a.file]?.rests) {
                    let ended = tracks[i!].end, begins = at(b.start)
                    // (right after the one before: a sample of silence between them would add up too)
                    let from = begins - ended < at(0.002) ? ended : begins, stop = at(min(b.end, end))
                    guard stop - from > at(0.001) else { continue }
                    let r = CMTimeRange(start: at(b.inPoint + (from - begins).seconds), duration: stop - from).intersection(range)
                    if ended < from { t.insertEmptyTimeRange(CMTimeRange(start: ended, end: from)) }
                    guard r.duration.seconds > 0.001, (try? t.insertTimeRange(r, of: src, at: from)) != nil else { continue }
                    let last = from + r.duration, half = at(r.duration.seconds / 2)
                    tracks[i!].end = last
                    let up = b.up && before && f.in < 0.01 ? .zero : min(half, at(max(soft, b.up ? f.in : 0)))
                    let down = b.down && after && f.out < 0.01 ? .zero : min(half, at(max(soft, b.down ? f.out : 0)))
                    if up > .zero { p.setVolumeRamp(fromStartVolume: 0, toEndVolume: vol, timeRange: CMTimeRange(start: from, duration: up)) } else { p.setVolume(vol, at: from) }
                    if down > .zero { p.setVolumeRamp(fromStartVolume: vol, toEndVolume: 0, timeRange: CMTimeRange(start: last - down, end: last)) }
                }
            }
        }
        return (done, params)
    }
}
