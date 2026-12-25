import AVFoundation
import AppKit
@testable import Bombocut

/// Plays the project. The system player plays it, with the same drawing as the export.
///
/// There are two players on top of each other: after an edit the new timeline gets ready in the hidden one and comes to
/// the front when its picture is there, so the picture never goes black.
@MainActor @Observable
final class Stage {
    private(set) var time = 0.0
    private(set) var playing = false { didSet { if playing != oldValue { told() } } }
    private(set) var length = 0.0
    /// The new timeline is being put together.
    private(set) var building = false
    private(set) var problem: String?
    /// (a walk through the app by itself is silent: somebody may sleep next to the Mac)
    var volume: Float = SelfDrive.on ? 0 : UserDefaults.standard.object(forKey: "macVolume") as? Float ?? 1 {
        didSet { UserDefaults.standard.set(volume, forKey: "macVolume"); deck.forEach { $0.player.volume = volume } }
    }

    /// The time for who looks only now and then (reading `time` draws a view again on every frame).
    @ObservationIgnored private(set) var now = 0.0

    /// Told the time on every tick, for what draws itself (the timeline).
    @ObservationIgnored var ticks: [(Double) -> Void] = []
    /// Told when the picture under the playhead may look different.
    @ObservationIgnored var changes: [() -> Void] = []

    final class Deck {
        let player = AVPlayer()
        let layer = AVPlayerLayer()
        init() {
            layer.player = player
            layer.videoGravity = .resizeAspect
            layer.actions = ["hidden": NSNull(), "opacity": NSNull(), "bounds": NSNull(), "position": NSNull()]
            layer.opacity = 0
            player.actionAtItemEnd = .pause
            player.automaticallyWaitsToMinimizeStalling = false
        }
    }
    @ObservationIgnored let deck = [Deck(), Deck()]
    @ObservationIgnored private var front = 0
    @ObservationIgnored private var clock: Timer?
    @ObservationIgnored private var ends: NSObjectProtocol?
    @ObservationIgnored let files = OpenFiles()
    @ObservationIgnored private let damage = Damage()
    @ObservationIgnored private var fails: NSObjectProtocol?

    @ObservationIgnored private var shown: Project?
    @ObservationIgnored private var key: Key?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private(set) var built: BuiltComposition?
    @ObservationIgnored private(set) var frame = 1.0 / 30
    /// Which frame of the second it is, as ":07".
    var inSecond: String { let t = time + 0.0005; return String(format: ":%02d", Int((t - t.rounded(.down)) / frame)) }
    /// How long the last edit took from the change to its picture (milliseconds), for measuring.
    @ObservationIgnored private(set) var took = 0.0

    @ObservationIgnored private var rate: Float = 0
    @ObservationIgnored private var target: Double?
    @ObservationIgnored private var seeking = false

    var player: AVPlayer { deck[front].player }

    /// A damaged file was found: put together without it.
    func anew() {
        key = nil
        if let shown { show(shown) }
    }

    init() {
        damage.stage = self
        fails = NotificationCenter.default.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] n in
            nonisolated(unsafe) let item = n.object as? AVPlayerItem
            let error = n.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            MainActor.assumeIsolated {
                guard let self, item === self.player.currentItem, let p = self.shown else { return }
                self.pause()
                self.damage.stopped(error, p, at: self.time)
            }
        }
        ends = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] n in
            nonisolated(unsafe) let item = n.object as? AVPlayerItem
            MainActor.assumeIsolated {
                guard let self, item === self.player.currentItem else { return }
                self.pause()
                self.seek(self.lastFrame)
            }
        }
        for d in deck { d.player.volume = volume }
        Self.newest = self
        SmoothFrames.shared.ready = { [weak self] in Task { @MainActor in if let self, !self.playing, !self.moves, !self.held { self.redraw() } } }
        Task.detached(priority: .utility) { _ = SmoothFrames.hasQuick }   // (its GPU programs are put together once)
    }

    func close() {
        task?.cancel()
        pause()
        rest?.cancel()
        // (the next project may be open by now, what the drawing knows is about that one then)
        if Self.newest === self { SmoothFrames.shared.ready = nil; HeavyFX.shared.setPlaying(false) }
        for d in deck { d.player.replaceCurrentItem(with: nil) }
        for o in [ends, fails].compactMap({ $0 }) { NotificationCenter.default.removeObserver(o) }
        files.close()
        Proxies.shared.changed = nil
        ticks = []
        changes = []
        big = nil
    }

    // MARK: Light while it moves

    private static weak var newest: Stage?

    /// Somebody scrubs, trims or turns a slider: pictures come one after another and have to be there at once.
    @ObservationIgnored private(set) var moves = false
    @ObservationIgnored private var rest: Task<Void, Never>?

    /// As on the iPhone: heavy effects draw lighter while the picture moves, and what works in the background leaves the
    /// video decoders to the player.
    private func told() {
        ThumbnailCache.shared.playing = playing
        Proxies.shared.playing = playing
        let mask = CutStyleRenderer.live.setPlaying(playing)
        if playing { rest?.cancel(); moves = false; HeavyFX.shared.setPlaying(true) } else { stir(); exact = exact || mask }
    }
    @ObservationIgnored private var exact = false

    /// The picture moves now. Once it rests, the frame is drawn again the way the video will have it.
    func stir() {
        guard !playing, !held else { return }
        moves = true
        HeavyFX.shared.setPlaying(true)
        rest?.cancel()
        rest = Task {
            try? await Task.sleep(for: .milliseconds(150))
            while (building || seeking || drawing), !Task.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }
            guard !Task.isCancelled, !playing, !held else { return }
            moves = false
            let heavy = HeavyFX.shared.setPlaying(false), quick = SmoothFrames.shared.tookQuick()
            if heavy || quick || exact { exact = false; redraw() }
        }
    }

    // MARK: What it plays

    /// What the player's timeline is made of. Everything else (color, captions, texts, positions) is read while drawing,
    /// so changing it only draws the frame again.
    private struct Key: Equatable {
        struct C: Equatable {
            var id: UUID, file: String, a: Double, b: Double, speed: Double, curve: [SpeedPoint]?, volume: Double, off: Bool, pitch: Bool
            var at: Double, lane: Int, row: Int, still: Bool
            var cut: CutTransition?, fades: [Double], picture: String?, near: Bool, smooth: Bool, steps: FrameSteps?
        }
        struct V: Equatable { var id: UUID, kind: OverlayKind, start: Double, length: Double, speed: Double, volume: Double, off: Bool, curve: [SpeedPoint]?, picture: String?, steps: FrameSteps? }
        var clips: [C], layers: [V], sounds: [AudioItem], cleaned: [String?], stacks: [ClipStack], mix: AutoMixState?, size: CGSize, bad: [String: Reading]

        @MainActor init(_ p: Project, _ size: CGSize) {
            // a clip on a higher track is built from the same things
            func made(_ c: Clip, _ at: Double = 0, _ lane: Int = 1, _ row: Int = 0) -> C {
                C(id: c.id, file: c.mediaFile, a: c.inPoint, b: c.outPoint, speed: c.rate, curve: c.speedCurve, volume: c.volume, off: c.isOff, pitch: c.pitchCorrect,
                  at: at, lane: lane, row: row, still: c.still, cut: c.cut, fades: [c.fadeIn, c.fadeOut], picture: Proxies.ready(c.mediaFile)?.lastPathComponent,
                  near: c.needsNeighbours, smooth: c.smoothSlowMo, steps: c.fxs.steps)
            }
            clips = p.clips.map { made($0) }
            let A = p.canvas.aspect, lanes = p.overlays.contains { $0.clip != nil } ? p.overlayLanes : [:]
            for o in p.overlays where o.clip != nil { if let c = o.asClip(canvas: A) { clips.append(made(c, o.start, lanes[o.id] ?? 0, o.track ?? 0)) } }
            layers = p.overlays.filter { $0.kind.isVideo && $0.clip == nil }.map { o in
                V(id: o.id, kind: o.kind, start: o.start, length: o.duration, speed: o.speed, volume: o.volume, off: o.isOff, curve: o.speedCurve,
                  picture: o.kind.mediaFile.flatMap { Proxies.ready($0)?.lastPathComponent }, steps: o.shownFXs.steps)
            }
            sounds = p.audio.map { var a = $0; a.speech = nil; a.audioFX = nil; a.name = ""; return a }
            cleaned = p.soundSources.map { SpeechCleanup.sound($0)?.url.lastPathComponent }
            stacks = p.stacks
            mix = p.autoMix
            self.size = size
            // (looked at once for all of them, not asked of the disk with every change)
            let all = Grants.shared.bad
            bad = all.isEmpty ? [:] : { need in all.filter { need.contains($0.key) } }(p.neededFiles)
        }
    }

    /// The shared drawing reads one project at a time from here.
    static func put(_ p: Project) {
        LookStore.shared.update(p.clips)
        let up = p.overlays.filter { $0.clip?.clip.cut != nil }.compactMap { $0.asClip(canvas: p.canvas.aspect) }
        CutLive.shared.update(p.clips + up)
        StackStore.shared.update(p)
        CaptionStore.shared.update(p.captionTracks)
        OverlayStore.shared.update(p)
    }

    static func size(_ c: Canvas) -> CGSize { c.size(shortSide: 1080) }

    /// The project as it is now. `at`: where the playhead goes with it.
    func show(_ all: Project, at: Double? = nil) {
        let p = all.alone
        shown = p
        if held { heldAt = at ?? heldAt; return }
        stir()
        Self.put(p)
        length = p.duration
        if let at { place(at) }
        let k = Key(p, Self.size(p.canvas))
        for f in changes { f() }
        if k == key, !building {
            if at != nil { go(time) } else { redraw() }
            return
        }
        build(p, k)
    }

    /// Something made in the background is ready (a light copy, cleaned sound).
    func refresh() { if let shown { if playing { later = true } else { show(shown) } } }
    @ObservationIgnored private var later = false

    /// While a video is being made nothing else draws: the drawing reads one project at a time (see `put`).
    @ObservationIgnored private var held = false
    @ObservationIgnored private var heldAt: Double?
    func hold() {
        pause()
        rest?.cancel()
        moves = false
        HeavyFX.shared.setPlaying(false)
        held = true
    }
    func release() {
        held = false
        if let shown { show(shown, at: heldAt) }
        heldAt = nil
    }

    private func build(_ p: Project, _ k: Key) {
        task?.cancel()
        building = true
        problem = nil
        let began = CACurrentMediaTime()
        task = Task {
            guard p.clips.contains(where: { !$0.isGap }) || !p.clips.isEmpty else {
                player.replaceCurrentItem(with: nil)
                deck.forEach { $0.layer.opacity = 0 }
                (key, built, building, length) = (k, nil, false, 0)
                place(0)
                return
            }
            do {
                let b = try await CompositionBuilder.build(project: p, renderSize: k.size, fps: 30, preview: true, files: files)
                if Task.isCancelled { return }
                let item = AVPlayerItem(asset: b.composition)
                item.videoComposition = b.videoComposition
                item.audioMix = b.audioMix
                item.audioTimePitchAlgorithm = .spectral
                let back = deck[1 - front]
                back.player.replaceCurrentItem(with: item)
                back.player.volume = volume
                while item.status == .unknown, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(4)) }
                if Task.isCancelled { return }
                if item.status == .failed { throw item.error ?? EditError(L("The picture can't be shown.", "Obraz nejde ukázat.")) }
                let last = max(0, b.duration - 0.001)
                // where the playhead is by now, it may have been moved meanwhile
                var t = min(playing ? player.currentTime().seconds + 0.08 : time, last)
                await back.player.seek(to: cm(t), toleranceBefore: .zero, toleranceAfter: .zero)
                if Task.isCancelled { return }
                if !playing, abs(time - t) > 0.001 { t = min(time, last); await back.player.seek(to: cm(t), toleranceBefore: .zero, toleranceAfter: .zero) }
                // the picture has to be there before it comes to the front
                for _ in 0..<60 where !back.layer.isReadyForDisplay && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
                if Task.isCancelled { return }
                let old = player
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                deck[front].layer.opacity = 0
                front = 1 - front
                deck[front].layer.opacity = 1
                CATransaction.commit()
                if playing { player.rate = rate }
                old.pause()
                (key, built, building, length) = (k, b, false, b.duration)
                frame = b.videoComposition.frameDuration.seconds
                took = (CACurrentMediaTime() - began) * 1000
                damage.look(p)
                old.replaceCurrentItem(with: nil)
                if !playing, abs(time - min(time, last)) > 0.0001 { place(last) }
            } catch {
                if !Task.isCancelled { building = false; key = nil; problem = inWords(error); damage.stopped(error, p, at: time) }
            }
        }
    }

    /// Waits until the player shows the last edit (the walk-through tests).
    func settled() async { while building || seeking { try? await Task.sleep(for: .milliseconds(10)) } }

    /// The picture of the last wanted place is drawn.
    var isThere: Bool { !building && !seeking }
    /// And until the paused picture is the exact one.
    func rested() async { while building || seeking || moves || drawing { try? await Task.sleep(for: .milliseconds(10)) } }

    @ObservationIgnored private var drawing = false
    /// Draws the paused frame again with the looks as they are now.
    private func redraw() {
        guard !drawing, !playing else { return }
        drawing = true
        Task {
            try? await Task.sleep(for: .milliseconds(16))
            drawing = false
            guard !playing, let item = player.currentItem, let vc = item.videoComposition?.mutableCopy() as? AVVideoComposition else { return }
            item.videoComposition = vc
            go(time)
        }
    }

    // MARK: Playing

    var lastFrame: Double { max(0, length - frame) }

    func toggle() { playing ? pause() : play() }

    func play(_ r: Float = 1) {
        guard player.currentItem != nil, length > 0 else { return }
        if r > 0, time >= lastFrame - 0.001 { seek(0) }
        rate = r
        playing = true
        for f in changes { f() }
        if r > 0 {
            player.rate = r
            tick()
        } else {
            // backwards: the player can't with our drawing, so it steps
            player.pause()
            var last = CACurrentMediaTime()
            run { [weak self] in
                guard let self else { return }
                let now = CACurrentMediaTime(), t = self.time + (now - last) * Double(self.rate)
                last = now
                self.place(max(0, t))
                self.go(self.time)
                if t <= 0 { self.pause() }
            }
        }
    }

    private func tick() {
        run { [weak self] in
            guard let self, self.playing else { return }
            let t = self.player.currentTime().seconds
            if t.isFinite, !self.seeking { self.place(t) }
            if let stop = self.until, self.time >= stop { self.pause(); self.seek(stop) }
        }
    }
    /// Plays only up to here (a preview of a cut, a picked passage).
    @ObservationIgnored private var until: Double?

    func play(from a: Double, to b: Double) {
        seek(a)
        until = min(b, length)
        play()
    }

    private func run(_ body: @escaping @MainActor () -> Void) {
        clock?.invalidate()
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { _ in MainActor.assumeIsolated { body() } }
        RunLoop.main.add(t, forMode: .common)
        clock = t
    }

    func pause() {
        clock?.invalidate()
        clock = nil
        until = nil
        guard playing else { return }
        playing = false
        player.pause()
        rate = 0
        if player.currentItem != nil { seek((player.currentTime().seconds / frame).rounded() * frame) }
        if later { later = false; refresh() }
    }

    /// J, K, L: L faster and faster forward, J back, K stops.
    func shuttle(_ d: Int) {
        guard d != 0 else { return pause() }
        let now = playing ? rate : 0
        let next: Float = d > 0 ? (now < 1 ? 1 : min(8, now * 2)) : (now > -1 ? -1 : max(-8, now * 2))
        play(next)
    }

    // MARK: The playhead

    private func cm(_ t: Double) -> CMTime { CMTime(seconds: max(0, t), preferredTimescale: 60000) }

    private func place(_ t: Double) {
        guard t != time else { return }
        (time, now) = (t, t)
        for f in ticks { f(t) }
    }

    func seek(_ t: Double) {
        stir()
        place(min(max(0, t), max(0, length)))
        go(min(time, max(0, length - 0.001)))
    }

    /// The newest place wins: while one seek runs the others wait, so scrubbing never falls behind.
    private func go(_ t: Double) {
        target = t
        guard !seeking, player.currentItem != nil else { return }
        seeking = true
        Task {
            while let t = target {
                target = nil
                await player.seek(to: cm(t), toleranceBefore: .zero, toleranceAfter: .zero)
            }
            seeking = false
        }
    }

    func step(_ n: Int) {
        pause()
        seek(((time / frame).rounded() + Double(n)) * frame)
    }

    /// The nearest frame of the timeline.
    func grid(_ t: Double) -> Double { (t / frame).rounded() * frame }

    // MARK: Pictures

    @ObservationIgnored private var big: (key: Key, built: BuiltComposition)?
    /// The paused frame as the export would draw it, `side` pixels on its short side.
    func fine(side: Double) async -> CGImage? {
        guard let p = shown, !held else { return nil }
        let short = max(1080, (side / 270).rounded(.up) * 270)
        let k = Key(p, p.canvas.size(shortSide: Int(short))), t = time
        if big?.key != k {
            guard let b = try? await CompositionBuilder.build(project: p, renderSize: k.size, fps: (1 / frame).rounded(), preview: false) else { return nil }
            big = (k, b)
        }
        guard !Task.isCancelled, let b = big?.built else { return nil }
        let g = AVAssetImageGenerator(asset: b.composition)
        g.videoComposition = b.stills
        g.requestedTimeToleranceBefore = .zero
        g.requestedTimeToleranceAfter = .zero
        return try? await g.image(at: cm(min(t, max(0, b.duration - 0.02)))).image
    }

    /// The picture at a time as it plays, for the poster on the home screen and for the walk-through tests.
    func picture(at t: Double? = nil, side: CGFloat = 900) async -> CGImage? {
        guard let built else { return nil }
        let g = AVAssetImageGenerator(asset: built.composition)
        g.videoComposition = built.stills
        g.maximumSize = CGSize(width: side, height: side)
        g.requestedTimeToleranceBefore = .zero
        g.requestedTimeToleranceAfter = .zero
        return try? await g.image(at: cm(min(t ?? time, max(0, built.duration - 0.02)))).image
    }
}
