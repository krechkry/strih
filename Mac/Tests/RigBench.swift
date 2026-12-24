import AVFoundation
import XCTest
@testable import Bombocut

/// A long podcast measured: `TEST_RUNNER_BOMBOCUT_POD=folder` with cameras (mov) and microphones (wav, caf, m4a), and
/// who really speaks when in `turns.json`. Without it nothing runs.
final class RigBench: XCTestCase {
    private func memory() -> Double {
        var i = task_vm_info_data_t(), n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &i) { p in p.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }
        return Double(i.phys_footprint) / 1e6
    }
    private func timed<T>(_ what: String, _ body: () throws -> T) rethrows -> T {
        let t = Date(), x = try body()
        print(String(format: "BENCH %@: %.0f ms, %.0f MB", what, Date().timeIntervalSince(t) * 1000, memory()))
        return x
    }

    @MainActor func testLongPodcast() async throws {
        guard let f = ProcessInfo.processInfo.environment["BOMBOCUT_POD"] else { throw XCTSkip("no footage") }
        let folder = URL(fileURLWithPath: f), all = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { ["mov", "wav", "caf", "m4a"].contains($0.pathExtension) }
        var files: [RigAlign.File] = [], made: [String: Clip] = [:]
        for u in all {
            let long = try await AVURLAsset(url: u).load(.duration).seconds, name = u.lastPathComponent
            files.append(.init(file: name, name: name, isSound: u.pathExtension != "mov", length: long, aspect: 16.0 / 9))
            var c = Clip(mediaFile: name, sourceDuration: long)
            c.aspect = 16.0 / 9
            made[name] = c
        }
        let url: @Sendable (String) -> URL = { folder.appendingPathComponent($0) }
        var t = Date()
        let parts = try await RigAlign.align(files, url: url)
        print(String(format: "BENCH align %d files: %.1f s, %.0f MB", files.count, Date().timeIntervalSince(t), memory()))
        for p in parts { print("BENCH part", p.name, p.isMic ? "mic" : "camera", p.number, p.at.map { String(format: "at %.3f rate %.6f", $0, p.rate) } ?? "LOST", p.how ?? "") }
        // `truth.json`: when each recording began and how much its clock runs wrong (millionths), against the first microphone
        if let d = try? Data(contentsOf: folder.appendingPathComponent("truth.json")), let truth = try JSONSerialization.jsonObject(with: d) as? [String: [Double]] {
            func off(_ p: Rig.Part, _ own: Double) -> Double { p.clock(own) - (truth[p.name]![0] + own / (1 + truth[p.name]![1] / 1e6)) }
            for p in parts where p.at != nil && truth[p.name] != nil {
                let e = [off(p, 0), off(p, p.length)]
                print(String(format: "BENCH off %@: %.1f ms at the start, %.1f ms at the end", p.name, e[0] * 1000, e[1] * 1000))
                XCTAssertLessThan(max(abs(e[0]), abs(e[1])), 0.02, p.name)
            }
        }
        var p = Project(name: "Podcast")
        p.canvas = Canvas(ratioW: 16, ratioH: 9)
        timed("lay") { p.layRig(parts, made: made) }

        // who speaks, compared with the truth
        t = Date()
        guard let talk = try await RigTalk.byMics(p.rig!, url: url) else { return XCTFail("the microphones say nothing") }
        print(String(format: "BENCH who speaks: %.1f s, %d turns, ", Date().timeIntervalSince(t), talk.said.count), talk.voices.map { "\($0.name) \(Int($0.seconds)) s" })
        if let d = try? Data(contentsOf: folder.appendingPathComponent("turns.json")), let raw = try JSONSerialization.jsonObject(with: d) as? [[Any]] {
            let truth = raw.map { (who: ($0[0] as! NSNumber).intValue, from: ($0[1] as! NSNumber).doubleValue, to: ($0[2] as! NSNumber).doubleValue) }
            // (the common clock begins somewhere else than the talk: the shift that fits best)
            func score(_ shift: Double, _ step: Double) -> (Double, [String: Int]) {
                var right = 0, all = 0, best: [String: Int] = [:]
                for swap in [0, 1] {
                    var r = 0, n = 0, k = 0, j = 0, s = 0.0
                    while s < truth.last!.to {
                        while k < truth.count, truth[k].to < s { k += 1 }
                        while j < talk.said.count, talk.said[j].to < s + shift { j += 1 }
                        if k < truth.count, truth[k].from <= s, k + 1 >= truth.count || truth[k + 1].from > s, j < talk.said.count, talk.said[j].from <= s + shift {
                            n += 1
                            if (talk.said[j].who == talk.voices[0].id) == (truth[k].who == swap) { r += 1 }
                        }
                        s += step
                    }
                    if r > right { (right, all, best) = (r, n, [talk.voices[0].id: swap]) }
                }
                return (Double(right) / Double(max(1, all)), best)
            }
            let shift = stride(from: -40.0, through: 40, by: 1).max { score($0, 5).0 < score($1, 5).0 }!
            let fine = stride(from: shift - 1, through: shift + 1, by: 0.2).max { score($0, 0.5).0 < score($1, 0.5).0 }!
            print(String(format: "BENCH right voice %.2f %% (shift %.1f)", score(fine, 0.1).0 * 100, fine))
        }
        // a cut every few seconds, as after cleaning
        let cuts = stride(from: 20.0, to: p.duration - 20, by: 9).map { $0...($0 + 0.9) }
        timed("clean, \(cuts.count) cuts") { p.cutThrough(cuts) }
        print("BENCH clips", p.clips.count, "layers", p.overlays.count, "sounds", p.audio.count)
        for (k, c) in p.rig!.cameras.enumerated() { p.rig!.put(k < 2 ? talk.voices[k].id : nil, wide: k == 2, on: c) }
        timed("switch") { XCTAssertTrue(p.switchCameras(talk.said, pace: .normal)) }
        let shots = p.rigShots, long = shots.map(\.length).sorted()
        print(String(format: "BENCH shots %d, shortest %.2f s, median %.1f s, longest %.1f s, clips %d layers %d", shots.count, long[0], long[long.count / 2], long.last!, p.clips.count, p.overlays.count))
        let was = p
        try timed("one more cut") { try p.edit(settled: true) { $0.cutThrough([3000...3004]) } }
        try timed("a command") { try p.apply(.show(media: p.audio[0].file, [.init(camera: 2, from: 5000, to: 5010)])) }
        _ = timed("touches") { p.touches(since: was).count }
        let data = try timed("write") { try JSONEncoder().encode(p) }
        print(String(format: "BENCH json %.1f MB", Double(data.count) / 1e6))
        _ = try timed("read") { try JSONDecoder().decode(Project.self, from: data) }
        for u in all { try? FileManager.default.linkItem(at: u, to: Paths.mediaURL(u.lastPathComponent)) }
        defer { for u in all { try? FileManager.default.removeItem(at: Paths.mediaURL(u.lastPathComponent)) } }
        t = Date()
        let built = try await CompositionBuilder.build(project: p, renderSize: CGSize(width: 1280, height: 720), fps: 25, preview: true)
        print(String(format: "BENCH build: %.1f s, %.0f MB, %.0f s long", Date().timeIntervalSince(t), memory(), built.composition.duration.seconds))
    }
}
