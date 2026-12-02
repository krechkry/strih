import UIKit

/// Debug builds only (block 28): measures how smooth the timeline is while the project plays and the timeline zooms
/// (Krystof 2026-12-02: "zoom timeline při přehrávání se strašně seká"). `-demo zoombench` with
/// `BOMBO_BENCH=/path/out.txt`: makes the demo project long (36 clips, 6 video layers), then
///   1. plays 3 s without zooming, 2. plays 5 s zooming in and out every frame (like the wheel), 3. the same paused.
/// Writes frame times per part (average fps, frames over 25 ms and 50 ms, the longest) and how many times the
/// timeline's views were drawn, then quits. `scripts/zoom-bench.sh` builds and runs it.
@MainActor
enum ZoomBench {
    #if DEBUG
    static var counts: [String: Int] = [:]
    static var on = false
    #endif

    /// Counts a view's body (only while the bench runs).
    static func count(_ name: String) {
        #if DEBUG
        if on { counts[name, default: 0] += 1 }
        #endif
    }

    static func run(_ model: EditorModel) async {
        #if DEBUG
        guard let out = ProcessInfo.processInfo.environment["BOMBO_BENCH"] else { return }
        makeLong(model)
        model.pxPerSec = 60
        try? await Task.sleep(for: .seconds(4))   // frames and waveforms made
        var report = "zoombench \(Date())\n"
        report += await part("1 hraje, bez zoomu", seconds: 3, play: true, zoom: false, model)
        report += await part("2 hraje + zoom", seconds: 5, play: true, zoom: true, model)
        report += await part("3 stoji + zoom", seconds: 5, play: false, zoom: true, model)
        try? report.write(toFile: out, atomically: true, encoding: .utf8)
        exit(0)
        #endif
    }

    /// A long project: the three demo videos over and over (36 clips), a few of them again as video layers in two
    /// rows. Also `-demo canvas` for pictures of the timeline (block 28).
    static func makeLong(_ model: EditorModel) {
        let base = model.project.clips
        guard !base.isEmpty else { return }
        model.mutate { p in
            var cs: [Clip] = []
            for k in 0..<36 {
                var c = base[k % base.count]
                c.id = UUID()
                let len = min(3.0 + Double(k % 4), c.sourceDuration)
                c.inPoint = 0; c.outPoint = len
                cs.append(c)
            }
            p.clips = cs
            var t = 2.0
            for k in 0..<6 {
                let c = base[k % base.count]
                var o = Overlay(kind: .video(file: c.mediaFile, sourceDuration: c.sourceDuration, inPoint: 0),
                                start: t, duration: min(4, c.sourceDuration))
                o.track = k % 2
                p.overlays.append(o)
                t += 9
            }
        }
    }

    #if DEBUG
    private final class Ticker: NSObject {
        var stamps: [CFTimeInterval] = []
        var onTick: (CFTimeInterval) -> Void = { _ in }
        @objc func tick(_ l: CADisplayLink) {
            stamps.append(l.timestamp)
            onTick(l.timestamp)
        }
    }

    private static func part(_ name: String, seconds: Double, play: Bool, zoom: Bool, _ model: EditorModel) async -> String {
        model.scrub(to: 5)
        model.pxPerSec = 60
        try? await Task.sleep(for: .milliseconds(500))
        if play && !model.isPlaying { model.togglePlay() }
        try? await Task.sleep(for: .milliseconds(300))
        counts = [:]
        on = true
        let ticker = Ticker()
        var t0: CFTimeInterval?
        ticker.onTick = { ts in
            guard zoom else { return }
            let s = ts - (t0 ?? ts)
            if t0 == nil { t0 = ts }
            // in and out between about 18 and 200 points per second, twice a second and a bit
            model.pxPerSec = 60 * CGFloat(exp(sin(s * 4.5) * 1.2))
        }
        let link = CADisplayLink(target: ticker, selector: #selector(Ticker.tick))
        link.add(to: .main, forMode: .common)
        try? await Task.sleep(for: .seconds(seconds))
        link.invalidate()
        on = false
        if play { model.pause() }
        let gaps = zip(ticker.stamps.dropFirst(), ticker.stamps).map { ($0 - $1) * 1000 }
        guard !gaps.isEmpty else { return "\(name): no frames\n" }
        let total = gaps.reduce(0, +)
        let fps = Double(gaps.count) / (total / 1000)
        let over25 = gaps.filter { $0 > 25 }.count, over50 = gaps.filter { $0 > 50 }.count
        let views = counts.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
        return String(format: "%@: %.1f fps, snimku %d, nad 25 ms %d, nad 50 ms %d, nejdelsi %.0f ms | %@\n",
                      name, fps, gaps.count, over25, over50, gaps.max() ?? 0, views)
    }
    #endif
}
