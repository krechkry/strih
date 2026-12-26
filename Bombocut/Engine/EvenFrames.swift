import AVFoundation
import CoreImage

// Evening out the sharpness (iOS 1.6 01) in the video as it is put together: what of it is evened out at a moment, and how
// a part of it, or a paused frame, comes out the same as in the whole.

extension EvenPlan {
    /// What a plan was made for. The same one is made once.
    struct Key: Hashable {
        var id: UUID
        var source: EvenSource
        var from: Double, to: Double, frame: Double
        var shown: Shown
    }

    enum Shown: Hashable {
        case clip(Retime, FrameSteps?, fps: Double, smooth: Bool)
        case layer(from: Double, speed: Double, curve: Retime?, steps: FrameSteps?)
        case stack
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var made: [UUID: [(key: Key, plan: EvenPlan)]] = [:]

    private static func of(_ key: Key, _ show: @escaping (Double) -> (at: Double, between: Bool)) -> EvenPlan {
        lock.lock(); defer { lock.unlock() }
        if let p = made[key.id]?.last(where: { $0.key == key })?.plan { return p }
        let p = EvenPlan(key.source, from: key.from, to: key.to, frame: key.frame, show: show)
        // (the preview and an export have one each)
        made[key.id] = (made[key.id] ?? []).suffix(2) + [(key, p)]
        if made.count > 200 { made = [key.id: made[key.id]!] }
        return p
    }

    static func clip(_ i: ClipRenderInfo, _ s: EvenSource, frame: Double) -> EvenPlan {
        let key = Key(id: i.clipID, source: s, from: i.start, to: i.start + i.duration, frame: frame, shown: .clip(i.retime, i.steps, fps: i.srcFps, smooth: i.smoothSlowMo))
        return of(key) { t in
            let at = t - i.start, held = i.steps.map { $0.held(at) } ?? at, src = i.retime.source(atLocal: held)
            return (src, i.between(at: at, source: src) != nil)
        }
    }

    static func layer(_ o: Overlay, _ s: EvenSource, frame: Double) -> EvenPlan {
        let steps = o.shownFXs.steps
        let key = Key(id: o.id, source: s, from: o.start, to: o.end, frame: frame, shown: .layer(from: o.sourceTime(at: o.start), speed: o.speed, curve: o.curveRetime, steps: steps))
        return of(key) { t in (o.sourceTime(at: steps.map { o.start + $0.held(t - o.start) } ?? t), false) }
    }

    static func stack(_ l: StackStore.Layer, _ s: EvenSource, frame: Double) -> EvenPlan {
        let key = Key(id: l.id, source: s, from: l.start, to: l.start + l.duration, frame: frame, shown: .stack)
        return of(key) { t in (t - l.start, true) }
    }
}

extension ClipRenderInfo {
    /// Smooth slow motion: how far between two frames of the footage the picture at `at` clip seconds is; nil: it is a frame.
    func between(at local: Double, source: Double) -> Double? {
        guard smoothSlowMo, retime.speed(atLocal: local) < 0.95 else { return nil }
        let pos = source * srcFps, phase = pos - pos.rounded(.down)
        return phase > 0.04 && phase < 0.96 ? phase : nil
    }
}

extension ClipInstruction {
    /// Everything of it that is evened out at `t`, by what it is of. `over`: how many more there would be if there were room.
    func evened(at t: Double) -> (plans: [UUID: EvenPlan], over: Int) {
        guard even, let first = layers.first?.info, !first.bare else { return ([:], 0) }
        var found: [EvenFrames.Wanted] = []
        for l in layers where !l.info.off && !l.info.seeThrough {
            if let s = (LookStore.shared.state(l.info.clipID) ?? l.info.state).even { found.append(.init(id: l.info.clipID, plan: .clip(l.info, s, frame: frame), size: l.info.pixels)) }
        }
        for l in layers {
            guard let k = StackStore.shared.layer(l.info.clipID), let s = k.even, !found.contains(where: { $0.id == k.id }) else { continue }
            found.append(.init(id: k.id, plan: .stack(k, s, frame: frame), size: size))
        }
        for o in OverlayStore.shared.current.overlays where !o.isOff {
            guard let tr = overlayTracks[o.id], !tr.seeThrough, tr.shows(t), TimelineSnap.covers(t, start: o.start, end: o.end),
                  let s = OverlayStore.shared.motion(o.id)?.even else { continue }
            found.append(.init(id: o.id, plan: .layer(o, s, frame: frame), size: tr.pixels))
        }
        guard !found.isEmpty else { return ([:], 0) }
        let fit = EvenFrames.fitting(found, canvas: size, preview: first.preview)
        return (Dictionary(uniqueKeysWithValues: fit.map { ($0.id, $0.plan) }), found.count - fit.count)
    }

    /// The same one that draws nothing before `t`.
    fileprivate func quiet(until t: Double) -> ClipInstruction {
        let i = ClipInstruction(timeRange: timeRange, layers: layers, cut: cut, overlayTracks: overlayTracks, frame: frame, size: size, even: even)
        i.quietUntil = t
        return i
    }
}

enum EvenFrames {
    /// Something to be evened out, and how big its frames are.
    struct Wanted { var id: UUID; var plan: EvenPlan; var size: CGSize }

    /// Those there is room for at the same time. The ones that started first go before, whoever asks and from wherever, so a
    /// part of the video comes out like the whole of it.
    static func fitting(_ all: [Wanted], canvas: CGSize, preview: Bool) -> [Wanted] {
        var room = SteadyEvener.most(preview: preview)
        let long = preview ? max(canvas.width, canvas.height) : SteadyEvener.side
        return all.sorted { ($0.plan.begins, $0.id.uuidString) < ($1.plan.begins, $1.id.uuidString) }.filter {
            let k = min(1, long / max($0.size.width, $0.size.height, 1)), pixels = Int($0.size.width * k * $0.size.height * k)
            guard pixels <= room else { return false }
            room -= pixels
            return true
        }
    }

    /// When reading has to start for the frame at `t` to come out as in the whole video; nil: right there.
    static func lead(_ vc: AVVideoComposition, _ t: Double) -> Double? {
        guard let i = vc.instructions.lazy.compactMap({ $0 as? ClipInstruction }).first(where: { $0.timeRange.start.seconds <= t + 1e-6 && $0.timeRange.end.seconds > t + 1e-6 }) else { return nil }
        let first = i.evened(at: t).plans.values.map { $0.lead(t) }.min() ?? t
        return first < t - i.frame / 2 ? max(0, first) : nil
    }

    /// The video without the pictures before `t`: their frames only go into evening out the ones after them.
    static func quiet(_ vc: AVVideoComposition, until t: Double) -> AVVideoComposition {
        guard let out = vc.mutableCopy() as? AVMutableVideoComposition else { return vc }
        out.instructions = vc.instructions.map { ($0 as? ClipInstruction)?.quiet(until: t) ?? $0 }
        return out
    }

    /// Something in the project is evened out.
    static func used(in p: Project) -> Bool {
        p.clips.contains { !$0.isOff && $0.stabilization?.even != nil } || p.stacks.contains { $0.stabilization?.even != nil }
            || p.overlays.contains { !$0.isOff && $0.stabilization?.even != nil }
    }

    // MARK: A paused frame

    /// Has the preview the frame at `t` the way an export makes it? (True when nothing of it is evened out.)
    static func isThere(_ vc: AVVideoComposition, _ t: Double) -> Bool {
        guard let i = vc.instructions.lazy.compactMap({ $0 as? ClipInstruction }).first(where: { $0.timeRange.start.seconds <= t + 1e-6 && $0.timeRange.end.seconds > t + 1e-6 }) else { return true }
        return i.evened(at: t).plans.allSatisfy { id, plan in plan.step(at: t).map { SteadyEvener.preview.isThere(id, plan, step: $0) } ?? true }
    }

    /// Plays the last frames before `t` for the preview, seeing nothing, so the paused frame can be drawn like in the
    /// export. False: stopped, or there is nothing to do.
    static func fill(_ asset: AVAsset, _ vc: AVVideoComposition, _ t: Double) async -> Bool {
        guard !isThere(vc, t), let tracks = try? await asset.loadTracks(withMediaType: .video), !Task.isCancelled else { return false }
        let fd = vc.frameDuration, frame = fd.seconds, first = lead(vc, t) ?? t
        func grid(_ x: Double) -> CMTime { CMTimeMultiply(fd, multiplier: Int32((x / frame + 1e-4).rounded(.down))) }
        let from = grid(first), to = grid(t) + fd
        return await Task.detached(priority: .userInitiated) {
            guard let r = try? AVAssetReader(asset: asset) else { return false }
            r.timeRange = CMTimeRange(start: from, end: to)
            let o = AVAssetReaderVideoCompositionOutput(videoTracks: tracks, videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
            o.alwaysCopiesSampleData = false
            o.videoComposition = quiet(vc, until: .infinity)
            guard r.canAdd(o) else { return false }
            r.add(o)
            guard r.startReading() else { return false }
            while true {
                if Task.isCancelled { r.cancelReading(); return false }
                guard autoreleasepool(invoking: { o.copyNextSampleBuffer() != nil }) else { break }
            }
            // (too many of them at once, or no memory for it: it stays as it was shot, and nobody tries again and again)
            return r.status == .completed && isThere(vc, t)
        }.value
    }
}
