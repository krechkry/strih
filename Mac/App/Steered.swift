import Foundation
@testable import Bombocut

/// A clip, or a whole Stack: something whose picture can be held still or follow somebody in it. `from` and `to` are
/// seconds of its footage, of a Stack its own time.
struct Steered {
    let id: UUID, source: Analyzer.Source, from: Double, to: Double, aspect: Double, cuts: [Double], isStack: Bool
    let tracking: Tracking?, stabilization: Stabilization?
    /// The clip itself, nil for a Stack: only footage straight from a camera has a gyro.
    let clip: Clip?
    private let start: Double, retime: Retime?, long: Double

    init(_ c: Clip, start: Double) {
        (id, source, from, to, aspect, cuts, isStack) = (c.id, .file(c.mediaFile), c.inPoint, c.outPoint, c.aspect ?? 16.0 / 9, [], false)
        (tracking, stabilization, self.start, retime, long) = (c.tracking, c.stabilization, start, c.retime, c.duration)
        clip = c
    }
    init(_ x: ClipStack, in p: Project, _ t: (start: Double, end: Double)) {
        (id, source, from, to, aspect, cuts, isStack) = (x.id, .stack(p, x.id), 0, t.end - t.start, p.canvas.aspect, Analyzer.stackCuts(p, x.id), true)
        (tracking, stabilization, start, retime, long) = (x.tracking, x.stabilization, t.start, nil, t.end - t.start)
        clip = nil
    }
    /// Between its own seconds and those of the video.
    func own(_ t: Double) -> Double { let l = min(max(0, t - start), long); return retime?.source(atLocal: l) ?? l }
    func seen(_ s: Double) -> Double { start + min(max(0, retime?.local(atSource: s) ?? s), max(0, long - 0.001)) }
    /// It holds something in its place instead of the camera's shake going.
    var holds: Bool { tracking.map { $0.mode == .inPlace && $0.noBorders == true } == true && stabilization.map { $0.way == .subject } ?? true }
}
extension Project {
    func steered(_ id: UUID) -> Steered? {
        if let x = stacks.first(where: { $0.id == id }) {
            guard !x.isLayersOnly, let t = stackTime(x), clips.contains(where: { x.clipIDs.contains($0.id) && !$0.still && !$0.isGap }) else { return nil }
            return Steered(x, in: self, t)
        }
        guard let c = clipAnywhere(id), !c.still, c.gifLoop == nil, let a = clipStart(id) else { return nil }
        return Steered(c, start: a)
    }
    mutating func steer(_ ids: Set<UUID>, _ body: (inout Stabilization?, inout Tracking?) -> Void) {
        if stacks.contains(where: { ids.contains($0.id) }) { editStacks(ids) { body(&$0.stabilization, &$0.tracking) } }
        editClips(ids) { body(&$0.stabilization, &$0.tracking) }
    }
}
extension Session {
    var steeredPicks: [Steered] { picked.isEmpty ? [] : picked.compactMap { p.steered($0) }.sorted { $0.seen($0.from) < $1.seen($1.from) } }
}
