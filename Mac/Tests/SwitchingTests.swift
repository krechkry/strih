import XCTest
@testable import Bombocut

/// Which camera of a podcast is seen when: by who speaks, without jerking.
final class SwitchingTests: XCTestCase {
    /// The same numbers every time.
    struct Dice: RandomNumberGenerator {
        var s: UInt64
        mutating func next() -> UInt64 { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return s }
    }
    /// A talk of two (or three): long turns, quick exchanges, "yes" in between, sometimes both at once.
    static func talk(_ long: Double, _ seed: UInt64, people: Int = 2) -> [Speaking] {
        var d = Dice(s: seed), t = 0.8, who = 0, out: [Speaking] = []
        while t < long {
            let quick = Double.random(in: 0...1, using: &d) < 0.3
            let l = quick ? Double.random(in: 0.4...3, using: &d) : Double.random(in: 5...90, using: &d), to = min(long, t + l)
            out.append(Speaking(who: "m\(who)", from: t, to: to))
            var x = t + 4
            while x < to - 4 {
                x += Double.random(in: 3...20, using: &d)
                if x < to - 2 { out.append(Speaking(who: "m\((who + 1) % people)", from: x, to: x + Double.random(in: 0.3...1.1, using: &d))) }
            }
            t = to + Double.random(in: -0.6...1.2, using: &d)
            who = (who + Int.random(in: 1...max(1, people - 1), using: &d)) % people
        }
        return out
    }
    private func whole(_ s: [Project.RigShot], _ long: Double, _ line: UInt = #line) {
        XCTAssertEqual(s.first?.from ?? -1, 0, accuracy: 1e-9, line: line)
        XCTAssertEqual(s.last?.to ?? -1, long, accuracy: 1e-9, line: line)
        for (a, b) in zip(s, s.dropFirst()) {
            XCTAssertEqual(a.to, b.from, accuracy: 1e-6, line: line)
            XCTAssertNotEqual(a.camera, b.camera, line: line)
        }
    }

    func testCalmWhateverTheySay() {
        for seed in 1...40 as ClosedRange<UInt64> {
            for pace in Switching.Pace.allCases {
                let long = 1800.0, said = Self.talk(long, seed), s = Switching.shots(.init(said: said, cameras: ["m0": 1, "m1": 2], wide: [3], length: long, pace: pace))
                whole(s, long)
                let short = s.filter { $0.length < pace.shortest * 0.69 }
                XCTAssertTrue(short.isEmpty, "\(pace) seed \(seed): \(short.prefix(3))")
                XCTAssertTrue(s.contains { $0.camera == 3 })
                XCTAssertLessThan(s.map(\.length).max()!, pace.breather * 1.5 + pace.breath + pace.shortest + 2)
                // whoever talks for long is seen
                let turns = Switching.main(said).filter { $0.length > 12 }
                var right = 0.0, all = 0.0
                for t in turns {
                    for x in s { let l = min(x.to, t.to) - max(x.from, t.from); if l > 0 { all += l; if x.camera == (t.who == "m0" ? 1 : 2) || x.camera == 3 { right += l } } }
                }
                XCTAssertGreaterThan(right / all, 0.9, "\(pace) seed \(seed)")
            }
        }
    }

    func testNoLookAwayForAYes() {
        let said = [Speaking(who: "a", from: 0.5, to: 12), .init(who: "b", from: 5, to: 5.8), .init(who: "b", from: 12.2, to: 13), .init(who: "a", from: 13.2, to: 25)]
        let s = Switching.shots(.init(said: said, cameras: ["a": 1, "b": 2], wide: [], length: 25))
        XCTAssertEqual(s, [.init(from: 0, to: 25, camera: 1)])
    }

    func testAQuickExchangeIsOnePicture() {
        var said = [Speaking(who: "a", from: 0, to: 20)], t = 20.2
        for k in 0..<8 { said.append(.init(who: k % 2 == 0 ? "b" : "a", from: t, to: t + 1.6)); t += 1.8 }
        said.append(.init(who: "b", from: t, to: t + 20))
        let s = Switching.shots(.init(said: said, cameras: ["a": 1, "b": 2], wide: [3], length: t + 20))
        XCTAssertLessThanOrEqual(s.count, 5, "\(s)")
        XCTAssertEqual(s.first { $0.from < 28 && $0.to > 28 }?.camera, 3)
        // the change comes with the first word, not after it
        let last = s.first { $0.camera == 2 && $0.length > 5 }
        XCTAssertEqual(last?.from ?? 0, t, accuracy: 1)
    }

    func testACameraThatDidNotRun() {
        let said = [Speaking(who: "a", from: 0, to: 30), .init(who: "b", from: 30.3, to: 60)]
        let s = Switching.shots(.init(said: said, cameras: ["a": 1, "b": 2], wide: [3], length: 60, runs: [1: [0...60], 2: [0...45], 3: [0...60]]))
        whole(s, 60)
        XCTAssertFalse(s.contains { $0.camera == 2 && $0.to > 45.01 })
    }

    /// Cameras started and stopped whenever: no flash of one of them is left, and nobody is shown where there is no picture.
    func testCamerasThatStopAnywhere() {
        for seed in 1...60 as ClosedRange<UInt64> {
            var d = Dice(s: seed &* 977)
            let long = 600.0, said = Self.talk(long, seed)
            var runs: [Int: [ClosedRange<Double>]] = [1: [0...long]]
            for c in 2...3 {
                let a = Double.random(in: 0...200, using: &d), b = Double.random(in: 210...400, using: &d), e = Double.random(in: 420...long, using: &d)
                runs[c] = [a...b, (b + Double.random(in: 0.3...9, using: &d))...e]
            }
            for pace in Switching.Pace.allCases {
                let s = Switching.shots(.init(said: said, cameras: ["m0": 2, "m1": 3], wide: [1], length: long, pace: pace, runs: runs))
                whole(s, long)
                XCTAssertGreaterThanOrEqual(s.map(\.length).min() ?? 0, min(pace.shortest, 2.9) * 0.69, "\(seed) \(pace)")
                for x in s { XCTAssertTrue(runs[x.camera]!.contains { $0.lowerBound <= x.from + 0.051 && $0.upperBound >= x.to - 0.051 }, "\(seed) \(pace) \(x)") }
            }
        }
    }

    func testOneCameraIsNoChoice() {
        XCTAssertTrue(Switching.shots(.init(said: [.init(who: "a", from: 0, to: 9)], cameras: ["a": 1], wide: [], length: 30)).isEmpty)
        XCTAssertTrue(Switching.shots(.init(said: [], cameras: ["a": 1, "b": 2], wide: [], length: 30)).isEmpty)
    }

    /// Everybody is loudest in their own microphone, though it hears the other one too and one is set louder.
    func testWhoSpeaksByTheMicrophones() throws {
        var d = Dice(s: 7)
        let long = 1200.0, said = Self.talk(long, 3)
        func levels(_ me: String, _ gain: Float) -> [Float] {
            (0..<Int(long * 10)).map { k in
                let t = (Double(k) + 0.5) / 10
                var v: Float = -62
                for s in said where t >= s.from && t < s.to { v = max(v, (s.who == me ? -22 : -36) + Float.random(in: -7...4, using: &d)) }
                return v + gain + Float.random(in: -2...2, using: &d)
            }
        }
        let mics = [Switching.Mic(id: "m0", bits: [.init(levels: levels("m0", 0), at: 0, rate: 1)]), .init(id: "m1", bits: [.init(levels: levels("m1", 9), at: 0, rate: 1)])]
        let heard = try XCTUnwrap(Switching.speaking(mics))
        var right = 0, all = 0
        for k in 0..<Int(long * 10) {
            let t = (Double(k) + 0.5) / 10, true_ = Set(said.filter { t >= $0.from && t < $0.to }.map(\.who))
            guard true_.count == 1 else { continue }
            all += 1
            if heard.contains(where: { t >= $0.from && t < $0.to && $0.who == true_.first! }) { right += 1 }
        }
        XCTAssertGreaterThan(Double(right) / Double(all), 0.93)
        // two microphones that hear the same say nothing about who speaks
        XCTAssertNil(Switching.speaking([mics[0], .init(id: "m1", bits: [.init(levels: mics[0].bits[0].levels.map { $0 + 6 }, at: 0, rate: 1)])]))
    }

    /// On the timeline of a podcast that was cut already.
    func testOnTheTimeline() {
        var p = RigTests.project()
        for k in p.rig!.parts.indices { p.rig!.parts[k].voice = ["c1": "m1", "c2": "m2"][p.rig!.parts[k].file]; p.rig!.parts[k].wide = p.rig!.parts[k].number == 3 && !p.rig!.parts[k].isMic }
        p.cutThrough([100...160])
        let said = Self.talk(600, 5).map { Speaking(who: $0.who == "m0" ? "m1" : "m2", from: $0.from, to: $0.to) }
        XCTAssertTrue(p.onTimeline(said).allSatisfy { $0.to <= p.duration + 0.01 })
        XCTAssertTrue(p.switchCameras(said, pace: .normal))
        XCTAssertGreaterThan(p.rigShots.count, 8)
        XCTAssertEqual(p.duration, 540, accuracy: 0.01)
        let once = p.rigShots
        XCTAssertTrue(p.switchCameras(said, pace: .normal))
        XCTAssertEqual(once, p.rigShots)
    }

    /// Voices from one recording: where it isn't sure who speaks the camera doesn't change.
    func testAnUnsureVoiceChangesNothing() {
        var mic = Rig.Part(file: "m.wav", name: "m", length: 100)
        mic.at = 2
        let turns: [FileVoices.Turn] = [
            .init(voice: 0, from: 0, to: 10, sure: true), .init(voice: 1, from: 10, to: 18, sure: false),
            .init(voice: 0, from: 18, to: 28, sure: true), .init(voice: 1, from: 28, to: 48, sure: true), .init(voice: 7, from: 48, to: 58, sure: true),
        ]
        let names = ["v1", "v2"]
        let said = RigTalk.heard(turns, on: mic) { names.indices.contains($0) ? names[$0] : nil }
        XCTAssertEqual(said.map(\.who), ["v1", "v1", "v2"], "the unsure one and a voice of nobody are left out")
        XCTAssertEqual(said.map(\.from), [2, 20, 30], "on the common clock")
        let shots = Switching.shots(.init(said: said, cameras: ["v1": 1, "v2": 2], wide: [], length: 50))
        XCTAssertEqual(shots.map(\.camera), [1, 2], "one change, where the other one surely speaks")
        XCTAssertEqual(shots.last?.from ?? 0, 30, accuracy: 1.5)
    }

    /// A change of the camera a few frames beside a cut would flash: it lies in the cut.
    func testNoFlashBesideACut() {
        var p = RigTests.project()
        for k in p.rig!.parts.indices { p.rig!.parts[k].voice = ["c1": "m1", "c2": "m2"][p.rig!.parts[k].file]; p.rig!.parts[k].wide = p.rig!.parts[k].number == 3 && !p.rig!.parts[k].isMic }
        let said = Self.talk(600, 5).map { Speaking(who: $0.who == "m0" ? "m1" : "m2", from: $0.from, to: $0.to) }
        // cut a moment beside where the cameras change
        var q = p
        XCTAssertTrue(q.switchCameras(said, pace: .normal))
        let changes = q.rigShots.dropFirst().map(\.from).filter { $0 > 20 && $0 < 580 }
        let gone: [ClosedRange<Double>] = stride(from: 0, to: changes.count, by: 3).map { k in
            let t = changes[k], beside = [0.04, 0.12, -0.08, 0.3][k / 3 % 4]
            return (t + beside - 2)...(t + beside)
        }
        XCTAssertGreaterThan(gone.count, 3)
        p.cutThrough(gone)
        XCTAssertTrue(p.switchCameras(said, pace: .normal))
        let cuts = p.rigSpans.map(\.from).filter { $0 > 0.01 }, shots = p.rigShots, runs = p.rigRuns
        var inside = 0
        for (a, b) in zip(shots, shots.dropFirst()) {
            let far = cuts.map { abs($0 - b.from) }.min()!
            if far < 0.02 { inside += 1 }
            let both = [a.camera, b.camera].allSatisfy { n in runs[n]!.contains { $0.lowerBound < b.from - 0.5 && $0.upperBound > b.from + 0.5 } }
            if both { XCTAssertFalse(far > 0.02 && far < Project.besideCut - 0.02, "a flash at \(b.from), \(far) from a cut") }
        }
        XCTAssertGreaterThan(inside, 2)
    }

    /// Who is on which camera, from how the mouths move and what the files are called.
    func testWhoIsOnWhichCamera() {
        let two = [RigTalk.Voice(id: "a", name: "Mikrofon Eva", seconds: 400), .init(id: "b", name: "Mikrofon Jan", seconds: 300)]
        func look(_ a: Double, _ b: Double, more: Double = 0) -> RigEyes.Look { .init(some: 1, more: more, mouth: ["a": a, "b": b]) }
        var g = RigEyes.guess([1: look(0.05, 0.01), 2: look(0.01, 0.06), 3: look(0.03, 0.03, more: 0.9)], two)
        XCTAssertEqual(g, .init(who: [1: "a", 2: "b"], wide: [3]))
        // one of them has a beard: the other one is known, so this one is too
        g = RigEyes.guess([1: look(0.02, 0.019), 2: look(0.01, 0.06)], two)
        XCTAssertEqual(g, .init(who: [1: "a", 2: "b"]))
        // nobody can tell
        g = RigEyes.guess([1: .init(), 2: .init()], two)
        XCTAssertEqual(g.unsure, [1, 2])
        XCTAssertTrue(g.who.isEmpty)
        // by name
        g = RigEyes.guess([1: .init(), 2: .init(), 3: .init()], two, names: [1: "Kamera Jan.mov", 2: "kamera eva 0001.mp4", 3: "Celek.mov"])
        XCTAssertEqual(g, .init(who: [1: "b", 2: "a"], wide: [3]))
        XCTAssertEqual(["Mikrofon Zuzana.wav", "MIC_Jan_01.wav", "ZOOM0012_Tr1.wav", "Jana Nová.wav"].map(RigEyes.person), ["Zuzana", "Jan", "ZOOM0012_Tr1", "Jana Nová"])
        // one person before two cameras
        g = RigEyes.guess([1: .init(some: 1, mouth: ["a": 0.05]), 2: .init(some: 1, mouth: ["a": 0.05])], [two[0]])
        XCTAssertEqual(g, .init(who: [1: "a"], wide: [2]))
        // the looks are spread over the whole talk, where only this one speaks
        let said = Self.talk(3600, 4).map { Speaking(who: $0.who == "m0" ? "m1" : "m2", from: $0.from, to: $0.to) }, parts = RigTests.parts().filter { $0.number == 1 && !$0.isMic }
        let m = RigEyes.moments(said, "m1", in: [Rig.Part(file: "x", name: "x", length: 3600)].map { p in var p = p; p.at = 0; return p })
        XCTAssertEqual(m.count, 6)
        XCTAssertGreaterThan(m.last!.from - m.first!.from, 1800)
        XCTAssertTrue(RigEyes.moments(said, "m1", in: parts).allSatisfy { $0.from >= 0 && $0.from < 620 })
    }

    func testLongTalkIsQuick() {
        let said = Self.talk(3 * 3600, 9, people: 3), from = Date()
        let s = Switching.shots(.init(said: said, cameras: ["m0": 1, "m1": 2, "m2": 3], wide: [4], length: 3 * 3600))
        XCTAssertGreaterThan(s.count, 200)
        XCTAssertLessThan(Date().timeIntervalSince(from), 2)
    }

    func testWhoSpeaksRightNow() {
        let t = RigTalk(said: [.init(who: "a", from: 0, to: 5), .init(who: "b", from: 5.4, to: 6), .init(who: "a", from: 5.5, to: 12), .init(who: "b", from: 20, to: 30)], voices: [], byMics: true)
        let at: [Double] = [-3, 2, 5.1, 5.35, 7, 12.5, 15, 19.5, 25, 40], who: [String?] = [nil, "a", "a", "b", "a", "a", nil, "b", "b", nil]
        XCTAssertEqual(at.map { t.who(at: $0) }, who)
    }
}
