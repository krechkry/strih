import AVFoundation
import SwiftUI
@testable import Bombocut

/// The two frames at a cut, while one of its edges is dragged.
struct Peek: Equatable {
    struct Side: Equatable {
        var clip: Clip
        var at: Double          // seconds in the footage
        var name: String
        var moves: Bool
    }
    var left: Side?
    var right: Side?
    /// Both are of one clip: how it will start and how it will end (Slip).
    var whole = false
}

/// Draws single frames of a clip with its look, without touching the player: for trimming, and for pictures of a shot.
/// The newest wanted frame wins, so a quick hand never waits for the frames it went past.
@MainActor @Observable
final class PeekFrames {
    private(set) var left: CGImage?
    private(set) var right: CGImage?
    @ObservationIgnored private var want: [Bool: Peek.Side] = [:]
    @ObservationIgnored private var busy: Set<Bool> = []
    @ObservationIgnored private var made: [String: AVAssetImageGenerator] = [:]
    @ObservationIgnored private var lead: [String: Double] = [:]
    @ObservationIgnored private var shown: [Bool: String] = [:]
    /// Milliseconds from a wish to its picture, for measuring.
    @ObservationIgnored private(set) var times: [Double] = []

    func show(_ k: Peek?, canvas: Canvas) {
        guard let k else { want = [:]; left = nil; right = nil; shown = [:]; made = [:]; lead = [:]; return }
        for (isLeft, side) in [(true, k.left), (false, k.right)] {
            guard let side else { if isLeft { left = nil } else { right = nil }; continue }
            want[isLeft] = side
            guard !busy.contains(isLeft) else { continue }
            busy.insert(isLeft)
            Task { await run(isLeft, canvas) }
        }
    }

    private func run(_ isLeft: Bool, _ canvas: Canvas) async {
        while let w = want[isLeft] {
            want[isLeft] = nil
            let key = "\(w.clip.id)\((w.at * 120).rounded())"
            if shown[isLeft] == key { continue }
            let t0 = CACurrentMediaTime()
            guard let g = await generator(w.clip, canvas) else { continue }
            let at = CMTime(seconds: max(0, w.at - (lead["\(w.clip.id)"] ?? 0)), preferredTimescale: 60000)
            guard let i = try? await g.image(at: at).image else { continue }
            times.append((CACurrentMediaTime() - t0) * 1000)
            shown[isLeft] = key
            if isLeft { left = i } else { right = i }
        }
        busy.remove(isLeft)
    }

    /// The clip alone, all of its footage at its own speed, drawn by the same code as the player and the export.
    private func generator(_ c: Clip, _ canvas: Canvas) async -> AVAssetImageGenerator? {
        let key = "\(c.id)"
        if let g = made[key] { return g }
        var one = c
        one.disabled = nil
        one.speed = 1
        one.speedCurve = nil
        one.cut = nil
        one.anim = AnimPair()
        // a long file: only what is near
        one.inPoint = max(0, c.inPoint - 120)
        one.outPoint = min(c.sourceDuration, c.outPoint + 120)
        var p = Project(name: "")
        p.canvas = canvas
        p.clips = [one]
        let s = canvas.size(shortSide: 540)
        guard let b = try? await CompositionBuilder.build(project: p, renderSize: s, fps: 60, preview: true) else { return nil }
        let g = AVAssetImageGenerator(asset: b.composition)
        g.videoComposition = b.videoComposition
        g.requestedTimeToleranceBefore = .zero
        g.requestedTimeToleranceAfter = .zero
        made[key] = g
        lead[key] = one.inPoint
        return g
    }
}

/// Pictures of footage that is not on the timeline (the panel, the reel question).
@MainActor @Observable
final class ShotFrames {
    static let shared = ShotFrames()
    private(set) var ready = 0
    @ObservationIgnored private var bag: Any?
    init() { bag = ThumbnailCache.shared.objectWillChange.sink { [weak self] in DispatchQueue.main.async { MainActor.assumeIsolated { self?.ready += 1 } } } }
    func image(_ file: String, _ t: Double) -> NSImage? { _ = ready; return ThumbnailCache.shared.image(file: file, at: t) }
}

struct ShotPicture: View {
    let shot: Shot
    var at: Double
    var body: some View {
        // (an overlay: a picture that fills would push its neighbours away)
        // (black and white both are seen on the grey behind a logo, in the light and the dark look)
        (shot.isClear ? Color(white: 0.5) : Ink.control).overlay {
            if shot.kind == .sound { Image(systemName: "waveform").font(.system(size: 20)).foregroundStyle(Ink.soft) }
            else if let i = ShotFrames.shared.image(shot.file, at) { Image(nsImage: i).resizable().aspectRatio(contentMode: shot.isWhole ? .fit : .fill).padding(shot.isWhole ? 4 : 0) }
        }.clipped()
    }
}
