import Foundation

// What a command does to a podcast with more cameras or microphones. Everything on its tracks plays the same moment, so
// what changes the time goes through all of them, and what would move one alone is refused with the way around.

extension Project {
    /// true: the command is done here, everything is where it belongs.
    mutating func changeRig(_ command: EditCommand) throws -> Bool {
        switch command {
        case let .cameras(new, made, fresh):
            guard new.contains(where: { !$0.isMic && $0.at != nil }) else { throw EditError("no camera is among these recordings") }
            if fresh {
                guard clips.allSatisfy(\.isGap), overlays.isEmpty else { throw EditError("the timeline has to be empty for this. Start a new project") }
                layRig(new, made: made)
                if canvas.aspect < 1 { canvas = Canvas(ratioW: 16, ratioH: 9) }
            } else {
                if rig == nil { rig = Rig(Rig.podcast) }
                if rig!.parts.isEmpty { rig!.parts = new.filter { x in clips.contains { $0.mediaFile == x.file } } }
                joinRig(new, made: made)
            }
            return true
        default: break
        }
        guard isRigged else { return false }
        switch command {
        case let .show(media, list):
            let has = Set(rig!.cameras)
            if let n = list.first(where: { !has.contains($0.camera) }) { throw EditError("there is no camera \(n.camera), there are \(has.sorted().map(String.init).joined(separator: ", "))") }
            var shots: [RigShot] = []
            for x in list {
                let r = try rigTimes(media, x.from, x.to)
                shots += r.map { RigShot(from: $0.lowerBound, to: $0.upperBound, camera: x.camera) }
            }
            guard !shots.isEmpty else { throw EditError("nothing of that is on the timeline") }
            show(shots)
        case let .hear(media, on):
            guard rig![media]?.at != nil else { throw EditError("this recording is not in the podcast") }
            hear(media, on)
            guard ears.isEmpty == false else { throw EditError("then nothing would be heard") }
        case let .onCamera(n, voice, wide):
            guard rig!.cameras.contains(n) else { throw EditError("there is no camera \(n), there are \(rig!.cameras.map(String.init).joined(separator: ", "))") }
            rig!.put(voice, wide: wide, on: n)
        case let .over(shot): try put(shot)
        case let .clean(list):
            let spans = rigSpans, r = Cleaning.merged(try list.flatMap { try rigTimes($0.media, $0.from, $0.to, spans) })
            guard !r.isEmpty else { throw EditError("nothing of this is on the timeline any more") }
            guard Cleaning.length(r) < duration - 0.1 else { throw EditError("nothing would be left") }
            cutThrough(r)
        case let .cut(media, from, to):
            guard to - from >= EditCommand.shortest - 1e-9 else { throw EditError("a cut has to be at least 0.05 s long") }
            let r = try rigTimes(media, from, to)
            guard !r.isEmpty else { throw EditError("this stretch doesn't play anywhere") }
            guard r.reduce(0, { $0 + $1.upperBound - $1.lowerBound }) < duration - 0.1 else { throw EditError("nothing would be left") }
            cutThrough(r)
        case let .delete(id):
            guard let r = rigPlaces([id]) else { return false }
            guard clips.count > 1 else { throw EditError("nothing would be left") }
            cutThrough(r)
        case let .off(id, _):
            guard let n = rigCamera(id), n > 1 else { return false }
            throw EditError(Self.rigged)
        case .split, .trim, .range, .move, .insert, .speed: throw EditError(Self.rigged)
        default: return false
        }
        return true
    }
    private static let rigged = "in a podcast with more cameras everything plays at the same time, one piece can't move or change alone. Take things out with cut_words or cut (they go from all cameras and microphones), change the picture with camera"

    /// Where a stretch of one of its recordings plays now. A file that isn't in the podcast: nothing of it can be cut here.
    func rigTimes(_ media: String, _ from: Double, _ to: Double, _ spans: [RigSpan]? = nil) throws -> [ClosedRange<Double>] {
        guard let p = rig?[media], p.at != nil else { throw EditError("this file is not one of the cameras and microphones of the podcast") }
        let a = p.clock(from), b = p.clock(to)
        return (spans ?? rigSpans).compactMap { s in
            let x = max(a, s.clock), y = min(b, s.clock + s.length)
            return y - x > Self.rigMin ? (s.from + x - s.clock)...(s.from + y - s.clock) : nil
        }
    }
}
