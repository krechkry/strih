import AVFoundation
import UIKit
import XCTest
@testable import Bombocut

/// Mac 1.5.2 01: what this Mac really does with video, in numbers (docs/mac.md, "Audit 1.5.2"). Only with
/// `BOMBOCUT_HW_BENCH` = a folder with test videos (h264-1080.mov, h264-4k.mov, hevc-4k.mov, hevc10-4k.mov,
/// prores-4k.mov, at least 45 s each, made outside git). `BOMBOCUT_HW_ONLY` = part of a line's name, only those run.
@MainActor
final class MacHardwareBenchTests: XCTestCase {
    private struct Line { var name: String; var text: String }

    private func folder() throws -> URL {
        guard let f = ProcessInfo.processInfo.environment["BOMBOCUT_HW_BENCH"] else {
            throw XCTSkip("No test videos (BOMBOCUT_HW_BENCH)")
        }
        Paths.ensure()
        return URL(fileURLWithPath: f)
    }

    private func wanted(_ name: String) -> Bool {
        guard let only = ProcessInfo.processInfo.environment["BOMBOCUT_HW_ONLY"], !only.isEmpty else { return true }
        return only.split(separator: ",").contains { name.contains($0) }
    }

    /// One clip and `layers - 1` smaller moving pictures over it, each with some color work.
    private func project(_ file: String, layers: Int, seconds: Double, fx: ClipFX? = nil) async throws -> Project {
        let total = try await AVURLAsset(url: Paths.mediaURL(file)).load(.duration).seconds
        var p = Project(name: "hw")
        p.canvas = Canvas(ratioW: 9, ratioH: 16)
        var c = Clip(mediaFile: file, sourceDuration: total)
        c.outPoint = min(total, seconds)
        c.effects.contrast = 0.2
        if let fx { c.fxs = [fx] }
        p.clips = [c]
        for k in 1..<max(1, layers) {
            var o = Overlay(kind: .video(file: file, sourceDuration: total, inPoint: Double(k) * 2), start: 0, duration: seconds - 0.5)
            o.aspect = 9.0 / 16
            o.transform.scale = 0.45
            o.transform.x = (k % 2 == 0 ? 0.22 : -0.22)
            o.transform.y = Double(k - 3) * 0.14
            o.effects.saturation = 0.3
            o.track = k
            p.overlays.append(o)
        }
        return p
    }

    private func copyIn(_ name: String) throws -> String {
        let file = "hwbench-" + name
        let to = Paths.mediaURL(file)
        if !FileManager.default.fileExists(atPath: to.path) {
            try FileManager.default.copyItem(at: try folder().appendingPathComponent(name), to: to)
        }
        return file
    }

    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &info) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) }
        }
        return Double(info.phys_footprint) / 1_048_576
    }

    static func cpuSeconds() -> Double {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
    }

    /// Plays 8 s in a real player on screen and counts the frames the compositor drew against what the preview's rate asks.
    private func play(_ name: String, _ p: Project, shortSide: Int = PowerSaver.previewShortSide) async throws {
        guard wanted("PLAY " + name) else { return }
        LookStore.shared.update(p.clips)
        StackStore.shared.update(p)
        CaptionStore.shared.update(p.shownCaptionTracks)
        OverlayStore.shared.update(p)
        let built = try await CompositionBuilder.build(project: p, renderSize: p.canvas.size(shortSide: shortSide), fps: 30, preview: true)
        let vc = built.videoComposition.mutableCopy() as! AVMutableVideoComposition
        vc.customVideoCompositorClass = BenchCompositor.self
        let item = AVPlayerItem(asset: built.composition)
        item.videoComposition = vc
        item.audioMix = built.audioMix
        let player = AVPlayer(playerItem: item)
        let layer = AVPlayerLayer(player: player)
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow ?? ($0 as? UIWindowScene)?.windows.first }.first
        layer.frame = CGRect(x: 40, y: 40, width: 540, height: 960)
        window?.layer.addSublayer(layer)
        defer { player.pause(); player.replaceCurrentItem(with: nil); layer.removeFromSuperlayer() }
        for _ in 0..<200 where item.status != .readyToPlay { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertEqual(item.status, .readyToPlay)
        player.play()
        try await Task.sleep(for: .seconds(1.5))
        BenchCompositor.reset()
        let cpu0 = Self.cpuSeconds(), t0 = CACurrentMediaTime(), m0 = player.currentTime().seconds
        try await Task.sleep(for: .seconds(8))
        let took = CACurrentMediaTime() - t0, media = player.currentTime().seconds - m0
        let cpu = Self.cpuSeconds() - cpu0
        let (times, ms) = BenchCompositor.result()
        let rate = 1 / vc.frameDuration.seconds
        let due = media * rate
        let drawn = Double(Set(times.map { Int(($0 * 600).rounded()) }).count)
        print(String(format: "HW PLAY %@: rate %.0f, clock %.2fx, drawn %.0f of %.0f (dropped %.0f %%), %.1f ms a frame (worst %.0f), CPU %.0f %%, memory %.0f MB",
                     name, rate, media / took, drawn, due, max(0, 100 * (1 - drawn / due)),
                     ms.reduce(0, +) / Double(max(1, ms.count)), ms.max() ?? 0, 100 * cpu / took, Self.footprintMB()))
    }

    private func export(_ name: String, _ p: Project, short: Int, fps: Double = 30, hevc: Bool, mbps: Double = 20) async throws {
        guard wanted("EXPORT " + name) else { return }
        let size = p.canvas.size(shortSide: short)
        let s = ExportSettings(width: Int(size.width), height: Int(size.height), fps: fps, bitrateMbps: mbps, hevc: hevc)
        let peak = Peak()
        let watch = Task.detached { while !Task.isCancelled { await peak.add(MacHardwareBenchTests.footprintMB()); try? await Task.sleep(for: .milliseconds(100)) } }
        let cpu0 = Self.cpuSeconds(), t0 = Date()
        let out = try await Exporter().export(project: p, settings: s) { _ in }
        let took = Date().timeIntervalSince(t0), cpu = Self.cpuSeconds() - cpu0
        watch.cancel()
        defer { try? FileManager.default.removeItem(at: out) }
        let d = try await AVURLAsset(url: out).load(.duration).seconds
        let top = await peak.top
        print(String(format: "HW EXPORT %@: %.0f s in %.1f s = %.1fx real time (%.0f fps), CPU %.0f %%, peak memory %.0f MB",
                     name, d, took, d / took, d * fps / took, 100 * cpu / took, top))
    }

    private actor Peak { var top = 0.0; func add(_ v: Double) { top = max(top, v) } }

    func testPlayback() async throws {
        _ = try folder()
        // the app removes media no project uses when it starts: the test videos come in after that
        try await Task.sleep(for: .seconds(5))
        for (label, src) in [("1080p H264", "h264-1080.mov"), ("4K H264", "h264-4k.mov"), ("4K HEVC", "hevc-4k.mov"),
                             ("4K HEVC 10bit", "hevc10-4k.mov"), ("4K ProRes", "prores-4k.mov")] {
            let f = try copyIn(src)
            for n in [1, 3, 6] {
                try await play("\(label) \(n) layers", try await project(f, layers: n, seconds: 14))
            }
        }
        let f = try copyIn("h264-4k.mov")
        for n in [1, 3, 6] {
            try await play("4K H264 \(n) layers, 4K preview", try await project(f, layers: n, seconds: 14), shortSide: 2160)
        }
    }

    /// How long the compositor takes per frame for a second of video, read as fast as it goes.
    private func drawMs(_ p: Project, short: Int, preview: Bool) async throws -> (avg: Double, worst: Double) {
        LookStore.shared.update(p.clips)
        StackStore.shared.update(p)
        CaptionStore.shared.update(p.shownCaptionTracks)
        OverlayStore.shared.update(p)
        let built = try await CompositionBuilder.build(project: p, renderSize: p.canvas.size(shortSide: short), fps: 30, preview: preview)
        let vc = built.videoComposition.mutableCopy() as! AVMutableVideoComposition
        vc.customVideoCompositorClass = BenchCompositor.self
        let r = try AVAssetReader(asset: built.composition)
        let o = AVAssetReaderVideoCompositionOutput(videoTracks: try await built.composition.loadTracks(withMediaType: .video),
                                                    videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        o.videoComposition = vc
        r.add(o)
        r.startReading()
        BenchCompositor.reset()
        while o.copyNextSampleBuffer() != nil {}
        let ms = BenchCompositor.result().1.dropFirst(5)   // the first frames compile their shaders
        return (ms.reduce(0, +) / Double(max(1, ms.count)), ms.max() ?? 0)
    }

    /// Every effect of the Effects panel, at the editor's paused quality and at the export's.
    func testEffects() async throws {
        _ = try folder()
        guard wanted("FX") else { return }
        try await Task.sleep(for: .seconds(5))
        let f = try copyIn("h264-4k.mov")
        for kind in FXKind.allCases {
            var line = "HW FX \(kind.rawValue):"
            for (short, preview) in [(1080, true), (2160, true), (2160, false)] {
                let p = try await project(f, layers: 1, seconds: 1.5, fx: ClipFX.factory(kind))
                let m = try await drawMs(p, short: short, preview: preview)
                line += String(format: " %@ %@ %.1f ms (worst %.0f)", short == 1080 ? "1080p" : "4K", preview ? "preview" : "export", m.avg, m.worst)
            }
            print(line)
        }
    }

    func testMachine() throws {
        _ = try folder()
        print("HW MACHINE os_proc_available_memory \(os_proc_available_memory()), Magic Mask guard would \(os_proc_available_memory() < 450_000_000 ? "stop it" : "let it run"), cores \(ProcessInfo.processInfo.activeProcessorCount), saver \(PowerSaver.on)")
    }

    func testExport() async throws {
        _ = try folder()
        // the app removes media no project uses when it starts: the test videos come in after that
        try await Task.sleep(for: .seconds(5))
        for (label, src) in [("1080p H264", "h264-1080.mov"), ("4K H264", "h264-4k.mov"), ("4K HEVC", "hevc-4k.mov"),
                             ("4K HEVC 10bit", "hevc10-4k.mov"), ("4K ProRes", "prores-4k.mov")] {
            let f = try copyIn(src)
            for n in [1, 3, 6] {
                let p = try await project(f, layers: n, seconds: 30)
                if label.hasPrefix("1080p") {
                    try await export("\(label) \(n) layers to 1080p H264", p, short: 1080, hevc: false)
                } else {
                    try await export("\(label) \(n) layers to 4K HEVC", p, short: 2160, hevc: true, mbps: 45)
                }
            }
        }
    }
}

/// The app's own compositor, timed.
final class BenchCompositor: FrameCompositor, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var times: [Double] = []
    nonisolated(unsafe) private static var ms: [Double] = []

    static func reset() { lock.lock(); times = []; ms = []; lock.unlock() }
    static func result() -> ([Double], [Double]) { lock.lock(); defer { lock.unlock() }; return (times, ms) }

    override func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        let t = request.compositionTime.seconds, a = CACurrentMediaTime()
        super.startRequest(request)
        let took = (CACurrentMediaTime() - a) * 1000
        Self.lock.lock(); Self.times.append(t); Self.ms.append(took); Self.lock.unlock()
    }
}
