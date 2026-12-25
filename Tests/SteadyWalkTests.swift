import XCTest
@testable import Bombocut

/// The stabilizer on a walk (Krystof's first shots with 1.6, 25 December 2026): the trees swam over the road, the wobble
/// wasn't found, and it was far too calm by default.
final class SteadyWalkTests: XCTestCase {
    private let w = 270, h = 480
    private var aspect: Double { Double(w) / Double(h) }

    /// Numbers that only look random: the same every time.
    private struct Dice {
        var s: UInt64
        init(s: UInt64) {
            self.s = s &* 0x9E37_79B9_7F4A_7C15 | 1
            for _ in 0..<20 { _ = roll() }
        }

        mutating func roll() -> Double {
            s ^= s << 13; s ^= s >> 7; s ^= s << 17
            let part = Double(s % 2_000_001)
            return part / 1_000_000 - 1
        }
    }

    /// A big wall of soft dots.
    private func wall(_ side: Int) -> [Float] {
        var dice = Dice(s: 88_172_645_463_325_252)
        var out = [Float](repeating: 0, count: side * side)
        for (cell, weight) in [(6, Float(46)), (17, Float(38)), (48, Float(26))] {
            let g = side / cell + 2
            var dots = [Float](repeating: 0, count: g * g)
            for i in dots.indices { dots[i] = Float(dice.roll()) }
            for y in 0..<side { for x in 0..<side {
                let fx: Float = Float(x) / Float(cell), fy: Float = Float(y) / Float(cell)
                let i = Int(fx), j = Int(fy)
                let u: Float = fx - Float(i), v: Float = fy - Float(j)
                let a: Float = dots[j * g + i] * (1 - u) + dots[j * g + i + 1] * u
                let b: Float = dots[(j + 1) * g + i] * (1 - u) + dots[(j + 1) * g + i + 1] * u
                let both: Float = a * (1 - v) + b * v
                out[y * side + x] += weight * both
            } }
        }
        return out
    }

    /// Pixels the picture is moved by on frame k: the shake of the hand.
    private func hand(_ k: Int) -> (x: Double, y: Double) {
        let t = Double(k) / 30
        let x: Double = 5 * sin(t * 12) + 2 * sin(t * 21 + 1)
        let y: Double = 5 * cos(t * 10) + 2 * sin(t * 17)
        return (x, y)
    }

    /// Measures frames where each place of the picture shows the wall moved by `move` (pixels, y down).
    private func measure(_ n: Int, _ move: (Int, Int, Int) -> (x: Double, y: Double)) throws -> StabMotion {
        let side = 700, wall = wall(side), m = SteadyMeasure(w: w, h: h)
        for k in 0..<n {
            m.add(Double(k) / 30) { px in
                for y in 0..<h { for x in 0..<w {
                    let d = move(k, x, y)
                    let fx = Float(Double(x) + 200 + d.x), fy = Float(Double(y) + 100 + d.y)
                    let i = Int(fx), j = Int(fy)
                    let u: Float = fx - Float(i), v: Float = fy - Float(j)
                    let o = j * side + i
                    let a: Float = wall[o] * (1 - u) + wall[o + 1] * u
                    let b: Float = wall[o + side] * (1 - u) + wall[o + side + 1] * u
                    px[y * w + x] = min(max(a * (1 - v) + b * v + 125, 0), 255)
                } }
            }
        }
        return m.finish()
    }

    /// How far (rms, pixels) what is at a place of the picture still swings when the camera is held by the measured moves.
    private func swing(_ motion: StabMotion, at x: Double, _ y: Double, _ move: (Int, Int, Int) -> (x: Double, y: Double)) throws -> Double {
        let f = try XCTUnwrap(motion.frames), basis = StabBasis(aspect: aspect)
        let px = Int((x * Double(h) + Double(w) / 2).rounded()), py = Int((Double(h) / 2 - y * Double(h)).rounded())
        var path: [SIMD2<Double>] = [.zero], at = SIMD2<Double>.zero
        for k in 1..<f.moves.count {
            let a = move(k - 1, px, py), b = move(k, px, py)
            // what is there goes the other way than the window over the wall
            let real = SIMD2<Double>(a.x - b.x, a.y - b.y)
            let q = basis.move(f.moves[k]).apply(x, y)
            let told = SIMD2<Double>((q.x - x) * Double(h), (y - q.y) * Double(h))
            at += real - told
            path.append(at)
        }
        var mean = SIMD2<Double>.zero
        for p in path { mean += p }
        mean /= Double(path.count)
        var e = 0.0
        for p in path { let d = p - mean; e += d.x * d.x + d.y * d.y }
        return (e / Double(path.count)).squareRoot()
    }

    /// Walking: with each step the near trees in the upper part move against the road. One plane alone (the road) isn't
    /// the whole picture.
    func testTheTreesDoNotSwimOverTheRoad() throws {
        let trees = 150
        func move(_ k: Int, _ x: Int, _ y: Int) -> (x: Double, y: Double) {
            let d = hand(k), t = Double(k) / 30
            return (d.x, d.y + (y < trees ? 3 * sin(t * 12) : 0))
        }
        let m = try measure(75, move)
        let full = 3 / 2.0.squareRoot()     // what the trees would do over a road that stands still
        let top = try swing(m, at: 0, 0.38, move), road = try swing(m, at: 0, -0.25, move)
        XCTAssertLessThan(top, full * 0.35)
        XCTAssertLessThan(road, full * 0.35)
    }

    /// Somebody walks through: the camera is still measured by what stands.
    func testSomebodyWalkingDoesNotPullThePicture() throws {
        func move(_ k: Int, _ x: Int, _ y: Int) -> (x: Double, y: Double) {
            let d = hand(k), t = Double(k) / 30
            let there = x > 60 && x < 150 && y > 120 && y < 440
            return there ? (d.x - 45 * t, d.y + 7 * sin(t * 12)) : d
        }
        let m = try measure(75, move)
        for (x, y) in [(0.2, 0.3), (0.2, -0.3), (-0.2, 0.3)] {
            let left = try swing(m, at: x, y, move)
            XCTAssertLessThan(left, 0.6, "\(x), \(y)")
        }
    }

    // MARK: Wobble

    /// Hand-held moves with the leaning a readout of `r` adds, and noise in the leaning. `past`: how much the picture leans
    /// slowly by itself, from walking past things.
    private func leaning(_ r: (x: Double, y: Double), noise: Double, seed: UInt64, past: Double = 0) -> [StabVec] {
        let n = 300, basis = StabBasis(aspect: aspect), lines = StabReadout(basis, rx: r.x, ry: r.y)
        var dice = Dice(s: seed)
        func speed(_ i: Int) -> StabVec {
            let t = Double(i) / 30
            var v = StabVec()
            v[0] = 0.10 * sin(t * 14) + 0.05 * sin(t * 25 + 1)
            v[1] = 0.12 * cos(t * 12) + 0.06 * sin(t * 22)
            return v
        }
        var out = [StabVec()]
        for i in 1..<n {
            let now = lines.adds(speed: speed(i), bend: StabVec()), before = lines.adds(speed: speed(i - 1), bend: StabVec())
            var v = speed(i).times(1.0 / 30).plus(now).minus(before)
            v[4] += noise * dice.roll()
            v[5] += noise * dice.roll()
            let t = Double(i) / 30
            v[4] += past * sin(t * 6 + Double(seed % 5))
            v[5] += past * cos(t * 7.3 + Double(seed % 7))
            out.append(v)
        }
        return out
    }

    private func found(_ m: [StabVec]) -> (found: [Double]?, guess: [Double]) {
        var t: [Double] = []
        for i in m.indices { t.append(Double(i) / 30) }
        return SteadyMeasure.lines(m, sure: [Double](repeating: 1, count: m.count), t: t, cuts: [], basis: StabBasis(aspect: aspect))
    }

    /// The phone's real 8 ms under a lot of noise, like on the walk.
    func testWobbleIsFoundUnderTheNoiseOfAWalk() throws {
        for seed in [UInt64(11), 222, 3333, 44_444] {
            let r = try XCTUnwrap(found(leaning((x: -0.008, y: 0), noise: 0.0002, seed: seed)).found, "seed \(seed)")
            XCTAssertEqual(r[0], -0.008, accuracy: 0.004, "seed \(seed)")
            XCTAssertEqual(r[1], 0)
        }
    }

    /// Walking past trees the picture leans slowly by itself, much more than from the lines: only what is quick tells
    /// (a walk through a wood, first build of 1.6: "no wobble found").
    func testWobbleIsFoundWalkingPastThings() throws {
        for seed in [UInt64(1), 12, 123, 1234, 12_345] {
            let r = try XCTUnwrap(found(leaning((x: -0.0085, y: 0), noise: 0.00015, seed: seed, past: 0.0008)).found, "seed \(seed)")
            XCTAssertEqual(r[0], -0.0085, accuracy: 0.0035, "seed \(seed)")
            XCTAssertNil(found(leaning((x: 0, y: 0), noise: 0.00015, seed: seed, past: 0.0008)).found, "none there, seed \(seed)")
        }
    }

    func testNoWobbleIsMadeUp() {
        var wrong = 0
        for seed in 1...200 {
            let r = found(leaning((x: 0, y: 0), noise: 0.0004, seed: UInt64(seed)))
            if r.found != nil { wrong += 1 }
            XCTAssertEqual(r.guess[1], 0, "a phone held upright is read across")
        }
        XCTAssertLessThanOrEqual(wrong, 1, "of 200")
    }

    /// Not found: it can still be switched on by hand. A composed picture (a Stack) has nothing to straighten.
    func testWobbleByHand() throws {
        let moves = leaning((x: 0, y: 0), noise: 0.002, seed: 7)
        var t: [Double] = []
        for i in moves.indices { t.append(Double(i) / 30) }
        let sure = [Double](repeating: 1, count: moves.count)
        var st = Stabilization(StabMotion(aspect: aspect, t: t, moves: moves, sure: sure, cuts: [], readout: [0, 0], guess: [-0.009, 0]))
        let m = try XCTUnwrap(st.motion)
        XCTAssertFalse(m.wobbles)
        XCTAssertEqual(m.byHand, [-0.009, 0])
        XCTAssertEqual(try XCTUnwrap(m.curve(st.steady)).warp(at: 2).terms.count, 1)
        st.motion?.readout = [-0.009, 0]
        XCTAssertGreaterThan(try XCTUnwrap(st.motion?.curve(st.steady)).warp(at: 2).terms.count, 1, "its lines are straightened")
        let back = try ProjectCoder.decode(Stabilization.self, from: ProjectCoder.encode(st))
        XCTAssertEqual(back, st)

        // analyzed by the first build of 1.6, without a guess
        let first = StabMotion(aspect: aspect, t: t, moves: moves, sure: sure, cuts: [], readout: [0, 0])
        XCTAssertEqual(first.byHand, StabMotion.usualReadout(aspect))
        let stack = StabMotion(aspect: aspect, t: t, moves: moves, sure: sure, cuts: [], readout: [0, 0], guess: [0, 0])
        XCTAssertNil(stack.byHand)
    }

    // MARK: How calm

    /// 15 for what is analyzed from now on. What a project has saved stays, also when it is analyzed again.
    func testCalmnessStartsAtFifteen() throws {
        XCTAssertEqual(SteadySettings().calm, 0.15)
        let moves = leaning((x: 0, y: 0), noise: 0.0004, seed: 3)
        var t: [Double] = []
        for i in moves.indices { t.append(Double(i) / 30) }
        let m = StabMotion(aspect: aspect, t: t, moves: moves, sure: [Double](repeating: 1, count: moves.count), cuts: [], readout: [0, 0])
        XCTAssertEqual(Stabilization(m).steady.calm, 0.15)
        var saved = Stabilization(m)
        saved.steady.calm = 0.5
        let back = try ProjectCoder.decode(Stabilization.self, from: ProjectCoder.encode(saved))
        XCTAssertEqual(back.steady.calm, 0.5)
        XCTAssertEqual(Stabilization(m, like: back).steady.calm, 0.5)
    }
}
