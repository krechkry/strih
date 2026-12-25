import XCTest
@testable import Bombocut

/// Audio FX (AUD-00): every effect keeps the loudness and the length, never goes over the ceiling, starts and ends
/// without a click, survives empty and tiny sounds, and a split clip sounds like one piece.
final class AudioFXTests: XCTestCase {
    private let rate = 48_000.0

    /// Something like speech: a buzzing tone through two formants, in syllables, with an "s" now and then.
    private func speech(seconds: Double, hz: Double = 130, level: Double = 0.05) -> [Float] {
        let n = Int(seconds * rate)
        var out = [Float](repeating: 0, count: n)
        var phase = 0.0
        var noise = FXNoise(77)
        var hiss = Biquad.high(5000, rate: rate)
        for i in 0..<n {
            let t = Double(i) / rate
            let f = hz * pow(2, 0.25 * sin(2 * .pi * 0.7 * t))
            phase += f / rate
            var s = 0.0
            for h in 1...20 {
                let fh = Double(h) * f
                s += (1 / (1 + pow((fh - 600) / 250, 2)) + 0.6 / (1 + pow((fh - 1300) / 300, 2)) + 0.2 / Double(h)) * sin(2 * .pi * Double(h) * phase)
            }
            // four syllables a second, a pause every second, an "s" before it
            let beat = (t * 4).truncatingRemainder(dividingBy: 1), bar = t.truncatingRemainder(dividingBy: 1)
            let open = bar > 0.78 ? 0 : min(1, beat * 12, (1 - beat) * 6)
            let s1 = bar > 0.70 && bar < 0.78 ? hiss.run(noise.next()) * 0.8 : 0
            out[i] = Float((s * open + s1) * level)
        }
        return out
    }

    private func finite(_ s: FXSound) -> Bool { s.l.allSatisfy(\.isFinite) && s.r.allSatisfy(\.isFinite) }

    private func middlePitch(_ x: [Float]) -> Double { VoiceShift.middle(Autotune.pitch(x, rate: rate)) ?? 0 }

    // MARK: Loudness and peaks

    func testEveryEffectKeepsTheLoudness() {
        let l = speech(seconds: 3), r = speech(seconds: 3, level: 0.04)
        let before = Loudness.of(l, r)!
        for kind in AudioFXKind.allCases where kind != .brake {
            for amount in [0.2, kind.defaults.amount, 1.0] {
                for second in [0.0, kind.defaults.second, 1.0] {
                    let y = AudioFX.render(l, r, rate: rate, chain: [AudioFXItem(kind, amount: amount, second: second)])
                    let now = Loudness.of(y) ?? -99
                    XCTAssertEqual(now, before, accuracy: 0.5, "\(kind) \(amount) \(second)")
                    XCTAssertLessThanOrEqual(y.peak, AudioFX.ceiling + 1e-4, "\(kind) \(amount) \(second)")
                    XCTAssertTrue(finite(y), "\(kind)")
                }
            }
        }
    }

    /// Already at the top: nothing goes over 0 dB.
    func testLoudSoundNeverClips() {
        // as loud as a mastered song (about -9 LUFS), its peaks cut off at 0 dB
        let x = speech(seconds: 3, level: 0.2).map { max(-1, min(1, $0)) }
        XCTAssertGreaterThan(Loudness.of(x, x)!, -10)
        for kind in AudioFXKind.allCases {
            let y = AudioFX.render(x, x, rate: rate, chain: [AudioFXItem(kind, amount: 1, second: 1)])
            XCTAssertLessThanOrEqual(y.peak, AudioFX.ceiling + 1e-4, "\(kind)")
            XCTAssertGreaterThan(Loudness.of(y) ?? -99, Loudness.of(x, x)! - 4, "\(kind)")
        }
    }

    /// Fried is burnt, not loud: the same loudness, and its loudest samples are lower than the voice's own.
    func testFriedIsNotLoud() {
        let x = speech(seconds: 5)
        let y = AudioFX.render(x, x, rate: rate, chain: [AudioFXItem(.fried, amount: 1, second: 1)])
        XCTAssertEqual(Loudness.of(y)!, Loudness.of(x, x)!, accuracy: 0.3)
        XCTAssertLessThan(y.peak, FXSound(l: x, r: x, body: x.count).peak)
        // a quiet recording fries as much as a loud one
        let q = x.map { $0 * 0.05 }
        let z = AudioFX.render(q, q, rate: rate, chain: [AudioFXItem(.fried, amount: 1, second: 1)])
        let k = Float(y.peak / z.peak)
        for i in stride(from: 24_000, to: 200_000, by: 997) { XCTAssertEqual(z.l[i] * k, y.l[i], accuracy: 0.02) }
    }

    func testSeveralEffectsAfterEachOther() {
        let x = speech(seconds: 4)
        let chain = [AudioFXItem(.pitch, amount: 0.7), AudioFXItem(.fried), AudioFXItem(.phone), AudioFXItem(.echo), AudioFXItem(.reverb, second: 1), AudioFXItem(.orbit)]
        let y = AudioFX.render(x, x, rate: rate, chain: chain)
        XCTAssertEqual(y.body, x.count)
        XCTAssertEqual(Loudness.of(y)!, Loudness.of(x, x)!, accuracy: 0.5)
        XCTAssertLessThanOrEqual(y.peak, AudioFX.ceiling + 1e-4)
        XCTAssertLessThanOrEqual(Double(y.count - y.body) / rate, AudioFX.longestTail + 0.01)
        let other = AudioFX.render(x, x, rate: rate, chain: [chain[1], chain[0]])
        let one = AudioFX.render(x, x, rate: rate, chain: [chain[0], chain[1]])
        XCTAssertNotEqual(other.l, one.l, "the order matters")
        XCTAssertEqual(AudioFX.render(x, x, rate: rate, chain: chain).l, y.l, "the same every time")
    }

    // MARK: Length, tail, edges

    func testLengthStaysAndTheTailComesAfter() {
        let x = speech(seconds: 3)
        for kind in AudioFXKind.allCases {
            let item = AudioFXItem(kind)
            let y = AudioFX.render(x, x, rate: rate, chain: [item], range: 20_000..<110_000)
            XCTAssertEqual(y.body, 90_000, "\(kind)")
            XCTAssertEqual(y.l.count, y.r.count)
            let tail = Double(y.count - y.body) / rate
            XCTAssertLessThanOrEqual(tail, AudioFX.tail([item]) + AudioFX.edge + 0.001, "\(kind)")
            if [.echo, .reverb].contains(kind) { XCTAssertGreaterThan(tail, 0.3, "\(kind) rings on") }
        }
        XCTAssertGreaterThan(AudioFX.tail([AudioFXItem(.reverb, second: 1)]), AudioFX.tail([AudioFXItem(.reverb, second: 0)]) * 4)
    }

    func testNoEffectChangesNothing() {
        let x = speech(seconds: 1), r = speech(seconds: 1, hz: 200)
        XCTAssertEqual(AudioFX.render(x, r, rate: rate, chain: []).l, x)
        let idle = AudioFXKind.allCases.map { AudioFXItem($0, amount: $0.rest) }
        let y = AudioFX.render(x, r, rate: rate, chain: idle, range: 1000..<9000)
        XCTAssertEqual(y.l, Array(x[1000..<9000]))
        XCTAssertEqual(y.r, Array(r[1000..<9000]))
        XCTAssertEqual(AudioFX.tail(idle), 0)
    }

    /// A tone cut out in the middle of a wave: it must not start or stop with a jump, but rise and sink in 5 ms.
    func testNoClickAtTheEdges() {
        let x = (0..<96_000).map { Float(0.4 * sin(2 * .pi * 220 * Double($0) / rate)) }
        let soft = AudioFX.edge * rate
        for kind in AudioFXKind.allCases {
            for range in [10_055..<70_055, 0..<96_000] {
                let y = AudioFX.render(x, x, rate: rate, chain: [AudioFXItem(kind)], range: range)
                let top = Float(y.peak)
                for k in 0..<120 {
                    // (the limiter turns the middle down and leaves the edge, so the ramp may be a little steeper)
                    let most = top * (2 * Float(Double(k + 1) / soft) + 0.01)
                    XCTAssertLessThanOrEqual(abs(y.l[k]), most, "\(kind) start \(k)")
                    XCTAssertLessThanOrEqual(abs(y.l[y.count - 1 - k]), most, "\(kind) end \(k)")
                }
            }
        }
    }

    /// The biggest corner in a sound: a click is far over what a smooth tone has.
    private func corner(_ x: [Float]) -> Float {
        var m: Float = 0
        for i in 2..<x.count { m = max(m, abs(x[i] - 2 * x[i - 1] + x[i - 2])) }
        return m
    }

    /// A smooth tone stays smooth all the way, over the end of the clip into the tail too.
    func testNoClicksInside() {
        let x = (0..<96_000).map { Float(0.3 * sin(2 * .pi * 220 * Double($0) / rate)) }
        for kind in [AudioFXKind.echo, .reverb, .pitch, .underwater, .wall, .tape, .orbit, .fan, .brake, .pan] {
            // no hiss: only the tone
            let second = kind == .tape ? 0 : kind.defaults.second
            let y = AudioFX.render(x, x, rate: rate, chain: [AudioFXItem(kind, second: second)], range: 9_055..<70_055)
            XCTAssertLessThan(corner(y.l), 0.012, "\(kind)")
            XCTAssertLessThan(corner(y.r), 0.012, "\(kind)")
        }
        // words made of a tone, for the stutter: the repeats join without a click
        let words = x.indices.map { i -> Float in
            let t = (Double(i) / rate).truncatingRemainder(dividingBy: 1)
            return x[i] * Float(max(0, min(1, (t - 0.2) * 40, (0.9 - t) * 20)))
        }
        let long = words + words + words
        let y = AudioFX.render(long, long, rate: rate, chain: [AudioFXItem(.stutter, amount: 1)])
        XCTAssertNotEqual(y.l, long)
        XCTAssertLessThan(corner(y.l), 0.012, "stutter")
    }

    /// A clip split in two sounds like it did in one piece: the tail of the first half lies over the second one.
    func testSplitClipHasNoSeam() {
        let x = speech(seconds: 4, level: 0.02), n = x.count, cut = 90_123
        for kind in AudioFXKind.allCases where kind != .brake {
            let item = [AudioFXItem(kind)]
            let whole = AudioFX.render(x, x, rate: rate, chain: item)
            let a = AudioFX.render(x, x, rate: rate, chain: item, range: 0..<cut)
            let b = AudioFX.render(x, x, rate: rate, chain: item, range: cut..<n)
            // no limiter at work here, it looks at each half on its own
            XCTAssertLessThan(whole.peak, AudioFX.ceiling * 0.98, "\(kind)")
            var most: Float = 0
            for i in (cut - 500)..<(cut + 20_000) {
                let v = (i < a.count ? a.l[i] : 0) + (i >= cut ? b.l[i - cut] : 0)
                most = max(most, abs(v - whole.l[i]))
            }
            XCTAssertLessThan(most, Float(whole.peak) * 0.01, "\(kind)")
        }
    }

    /// Echo and reverb only hear the clip's own stretch, not a word that was cut away before it.
    func testCutAwayWordDoesNotRingIn() {
        var x = speech(seconds: 3)
        for i in 96_000..<x.count { x[i] = 0 }
        for kind in [AudioFXKind.echo, .reverb, .wall] {
            let y = AudioFX.render(x, x, rate: rate, chain: [AudioFXItem(kind)], range: 96_000..<x.count)
            XCTAssertLessThan(y.peak, 1e-9, "\(kind)")
        }
    }

    // MARK: Long sounds

    /// A long sound goes through piece by piece. Every effect that does the same thing each time comes out as if it
    /// had gone through at once, the others (a voice put together again, noise) as loud, as long and without a click.
    func testLongSoundInPiecesIsTheSameSound() {
        let l = speech(seconds: 52, level: 0.03), r = speech(seconds: 52, hz: 131, level: 0.025)
        let same: Set<AudioFXKind> = [.fried, .echo, .reverb, .phone, .megaphone, .underwater, .wall, .orbit, .fan, .stutter, .brake, .pan]
        for kind in AudioFXKind.allCases {
            let item = AudioFXItem(kind)
            FXTape.whole = 1000
            let once = AudioFX.render(l, r, rate: rate, chain: [item])
            FXTape.whole = 24
            let y = AudioFX.render(l, r, rate: rate, chain: [item])
            XCTAssertEqual(y.body, once.body, "\(kind)")
            XCTAssertEqual(Double(y.count), Double(once.count), accuracy: 200, "\(kind)")
            XCTAssertEqual(Loudness.of(y) ?? -99, Loudness.of(once) ?? 99, accuracy: 0.2, "\(kind)")
            XCTAssertNotEqual(y.l, l, "\(kind)")
            guard same.contains(kind) else { continue }
            var most: Float = 0
            for i in 0..<min(y.count, once.count) { most = max(most, abs(y.l[i] - once.l[i]), abs(y.r[i] - once.r[i])) }
            XCTAssertLessThan(most, Float(once.peak) * 0.004, "\(kind)")
        }
        FXTape.whole = 24
    }

    /// Where two pieces meet there is no click, not even in a tone that never pauses.
    func testNoClickBetweenThePieces() {
        let x = (0..<Int(52 * rate)).map { Float(0.3 * sin(2 * .pi * 220 * Double($0) / rate)) }
        for kind in [AudioFXKind.echo, .reverb, .pitch, .underwater, .wall, .tape, .orbit, .fan, .pan] {
            let y = AudioFX.render(x, x, rate: rate, chain: [AudioFXItem(kind, second: kind == .tape ? 0 : nil)])
            XCTAssertLessThan(corner(y.l), 0.012, "\(kind)")
            XCTAssertLessThan(corner(y.r), 0.012, "\(kind)")
        }
    }

    /// A clip out of a long file: only its own stretch comes back, with its tail, and a stop is heard.
    func testClipOutOfALongSound() throws {
        let x = speech(seconds: 45)
        let cut = Int(30 * rate)..<Int(38 * rate)
        let chain = [AudioFXItem(.robot), AudioFXItem(.echo), AudioFXItem(.brake)]
        let y = AudioFX.render(x, x, rate: rate, chain: chain, range: cut)
        XCTAssertEqual(y.body, cut.count)
        XCTAssertEqual(y.start, cut.lowerBound)
        XCTAssertTrue(finite(y))
        let tape = FXTape(FXSound(l: x, r: x, body: x.count), rate: rate)
        var heard: [Double] = []
        XCTAssertThrowsError(try AudioFX.run(tape, chain: chain, range: cut) { f in
            heard.append(f)
            if f > 0.3 { throw CancellationError() }
        })
        XCTAssertEqual(heard, heard.sorted())
        XCTAssertLessThan(heard.last ?? 1, 0.8)
    }

    /// The tape itself: what goes in comes out, from memory and from the disk.
    func testTapeKeepsItsSamples() throws {
        for seconds in [2.0, 40.0] {
            let n = Int(seconds * rate)
            let t = try FXTape(rate: rate, room: n, body: n, start: 7)
            let x = (0..<n).map { Float($0 % 1000) / 1000 }
            var i = 0
            while i < n {
                let e = min(n, i + 77_777)
                try t.append(x[i..<e], x[i..<e])
                i = e
            }
            t.turn(0.5)
            let s = try t.sound(-10..<20)
            XCTAssertEqual(s.count, 30)
            XCTAssertEqual(s.l[9], 0)
            XCTAssertEqual(s.l[29], 0.0095, accuracy: 1e-6)
            XCTAssertEqual(try t.sound((n - 5)..<(n + 5)).l[4], x[n - 1] * 0.5, accuracy: 1e-6)
            XCTAssertEqual(try t.sound((n - 5)..<(n + 5)).l[5], 0)
            try t.put(FXSound(l: [0.25, 0.5], r: [0.25, 0.5], body: 2), at: 1000)
            XCTAssertEqual(try t.sound(1000..<1002).r, [0.25, 0.5])
            t.cut(to: n - 100)
            XCTAssertEqual(t.count, n - 100)
            XCTAssertEqual(try t.peak(), 0.4995, accuracy: 1e-3)
        }
    }

    // MARK: Nothing, silence, a blink

    func testEmptySilentAndTinySounds() {
        for kind in AudioFXKind.allCases {
            let item = [AudioFXItem(kind, amount: 1, second: 1)]
            XCTAssertEqual(AudioFX.render([], [], rate: rate, chain: item).count, 0)
            let quiet = AudioFX.render([Float](repeating: 0, count: 30_000), [Float](repeating: 0, count: 30_000), rate: rate, chain: item)
            XCTAssertEqual(quiet.body, 30_000)
            XCTAssertEqual(quiet.peak, 0, "\(kind): silence stays silence")
            let x = speech(seconds: 0.4)
            for n in [1, 2, 7, 64, 241, 1000, 5000, 15_000] {
                let y = AudioFX.render(Array(x[2000..<(2000 + n)]), Array(x[2000..<(2000 + n)]), rate: rate, chain: item)
                XCTAssertEqual(y.body, n, "\(kind) \(n)")
                XCTAssertTrue(finite(y), "\(kind) \(n)")
                XCTAssertLessThanOrEqual(y.peak, AudioFX.ceiling + 1e-4, "\(kind) \(n)")
            }
            // the two sides can differ in length by a sample (some decoders)
            XCTAssertEqual(AudioFX.render(x, Array(x.dropLast()), rate: rate, chain: item).body, x.count - 1)
        }
    }

    func testNoEffectSwallowsTheSound() {
        let x = speech(seconds: 4)
        for kind in AudioFXKind.allCases {
            let y = AudioFX.render(x, x, rate: rate, chain: [AudioFXItem(kind, amount: 1)])
            // every second of it still has sound (the brake ends in silence, that is the point)
            for s in 0..<(kind == .brake ? 1 : 4) {
                // (Panning all the way over: only the right ear hears it)
                let part = Array((kind == .pan ? y.r : y.l)[(s * 48_000)..<((s + 1) * 48_000)])
                XCTAssertGreaterThan(Loudness.of(part, part) ?? -99, -45, "\(kind) second \(s)")
            }
        }
    }

    // MARK: What each one does

    func testPitchGoesUpAndDownAndTheLengthStays() {
        let x = speech(seconds: 3, hz: 160)
        let was = middlePitch(x)
        for (st, natural) in [(12.0, 0.0), (7, 0), (7, 1), (-7, 0), (-5, 1)] {
            let y = AudioFX.render(x, x, rate: rate, chain: [AudioFXItem(.pitch, amount: 0.5 + st / 24, second: natural)])
            XCTAssertEqual(y.body, x.count)
            XCTAssertEqual(middlePitch(y.l) / was, pow(2, st / 12), accuracy: 0.05 * pow(2, st / 12), "\(st) semitones")
        }
    }

    func testMosquitoAndBuzzerBuzzHigh() {
        let x = speech(seconds: 4, hz: 120)
        for kind in [AudioFXKind.mosquito, .buzzer] {
            let y = AudioFX.render(x, x, rate: rate, chain: [AudioFXItem(kind)])
            XCTAssertGreaterThan(middlePitch(y.l), 260, "\(kind)")
        }
    }

    /// The robot is the Robo of Autotune, the same sound (only the loudness may differ).
    func testRobotIsAutotunesRobo() {
        var x = speech(seconds: 2)
        for i in 0..<240 { x[i] *= Float(i) / 240 }            // the soft start every effect gets
        let old = Autotune.process(x, x, rate: rate, fx: AutotuneFX(robo: 0.8)).0
        let new = AudioFX.render(x, x, rate: rate, chain: [AudioFXItem(.robot, amount: 0.8, second: 0)]).l
        let k = new[40_000..<60_000].map { abs($0) }.max()! / old[40_000..<60_000].map { abs($0) }.max()!
        for i in 5000..<90_000 { XCTAssertEqual(old[i] * k, new[i], accuracy: 0.003, "\(i)") }
    }

    func testEchoRepeatsAtItsTime() {
        var x = [Float](repeating: 0, count: 96_000)
        for i in 0..<480 { x[4800 + i] = Float(0.5 * sin(2 * .pi * 1000 * Double(i) / rate)) }
        let y = AudioFX.render(x, x, rate: rate, chain: [AudioFXItem(.echo, amount: 0.6, second: 0.5)])
        let gap = Int(Echo.gap(0.5) * rate)
        func level(_ at: Int) -> Float { (at..<(at + 480)).map { abs(y.l[$0]) + abs(y.r[$0]) }.max()! }
        XCTAssertGreaterThan(level(4800 + gap), 0.05)
        XCTAssertGreaterThan(level(4800 + 2 * gap), 0.01)
        XCTAssertLessThan(level(4800 + gap / 2), 0.001)
        XCTAssertLessThan(level(4800 + 2 * gap), level(4800 + gap))
    }

    /// 8D goes from one ear to the other and back.
    func testOrbitGoesAround() {
        let x = speech(seconds: 8)
        let y = AudioFX.render(x, x, rate: rate, chain: [AudioFXItem(.orbit, amount: 1, second: 0.6)])
        let circle = Orbit.circle(0.6)
        func side(_ t: Double) -> Double {
            var l = 0.0, r = 0.0
            for i in Int((t - 0.3) * rate)..<Int((t + 0.3) * rate) { l += Double(y.l[i] * y.l[i]); r += Double(y.r[i] * y.r[i]) }
            return 10 * log10(r / l)
        }
        XCTAssertGreaterThan(side(circle * 0.25), 4, "right after a quarter")
        XCTAssertLessThan(side(circle * 0.75), -4, "left after three quarters")
    }

    /// How much louder the right side is than the left one, in dB.
    private func right(_ s: FXSound) -> Double {
        func power(_ x: [Float]) -> Double { x[0..<s.body].reduce(0.0) { $0 + Double($1) * Double($1) } + 1e-12 }
        return 10 * log10(power(s.r) / power(s.l))
    }

    /// Panning: a mono sound goes to the side the slider says, all the way over only one ear hears it, and the middle
    /// is the sound as it is.
    func testPanningGoesToItsSide() {
        let x = speech(seconds: 3)
        func at(_ amount: Double) -> FXSound { AudioFX.render(x, x, rate: rate, chain: [AudioFXItem(.pan, amount: amount)]) }
        XCTAssertGreaterThan(right(at(AudioFXKind.pan.defaults.amount)), 9, "heard at once after a tap")
        XCTAssertEqual(right(at(0.2)), -right(at(0.8)), accuracy: 0.05, "both sides alike")
        XCTAssertGreaterThan(right(at(0.9)), right(at(0.7)) + 3)
        let l = at(0)
        XCTAssertGreaterThan(Loudness.of(l)!, Loudness.of(x, x)! - 0.3)
        XCTAssertLessThan(l.r.map { abs($0) }.max()!, 1e-6)
        XCTAssertEqual(at(0.5).l, x)
    }

    /// In a stereo sound nothing gets lost: what was only on the left is heard on the right.
    func testPanningKeepsBothSidesOfAStereoSound() {
        let n = 96_000
        let low = (0..<n).map { Float(0.2 * sin(2 * .pi * 300 * Double($0) / rate)) }
        let high = (0..<n).map { Float(0.2 * sin(2 * .pi * 1900 * Double($0) / rate)) }
        let y = AudioFX.render(low, high, rate: rate, chain: [AudioFXItem(.pan, amount: 1)])
        func tone(_ x: [Float], _ hz: Double) -> Double {
            var a = 0.0, b = 0.0
            for i in 20_000..<68_000 { a += Double(x[i]) * sin(2 * .pi * hz * Double(i) / rate); b += Double(x[i]) * cos(2 * .pi * hz * Double(i) / rate) }
            return (a * a + b * b).squareRoot() / 24_000
        }
        XCTAssertEqual(tone(y.r, 300), tone(y.r, 1900), accuracy: 0.01)
        XCTAssertGreaterThan(tone(y.r, 300), 0.15)
        XCTAssertLessThan(tone(y.l, 1900), 1e-4)
    }

    /// Panning with every other effect, before it and after it: the sound stays on its side (a phone or a megaphone
    /// alone would put it back in the middle).
    func testPanningWorksInAnyOrder() {
        let x = speech(seconds: 6, level: 0.03)
        let pan = AudioFXItem(.pan, amount: 0.95)
        for kind in AudioFXKind.allCases where kind != .pan {
            let alone = right(AudioFX.render(x, x, rate: rate, chain: [AudioFXItem(kind)]))
            for chain in [[pan, AudioFXItem(kind)], [AudioFXItem(kind), pan]] {
                let y = AudioFX.render(x, x, rate: rate, chain: chain)
                XCTAssertGreaterThan(right(y) - alone, 5, "\(chain.map(\.name))")
                XCTAssertEqual(Loudness.of(y)!, Loudness.of(x, x)!, accuracy: kind == .brake ? 2 : 0.6, "\(chain.map(\.name))")
            }
        }
        // the other effects keep the order they were put in
        let chain = [AudioFXItem(.echo), pan, AudioFXItem(.reverb), AudioFXItem(.phone), AudioFXItem(.wall)]
        XCTAssertEqual(AudioFX.panned(chain).map(\.name), ["echo", "reverb", "phone", "pan", "wall"])
        let calm = [pan, AudioFXItem(.wall)]
        XCTAssertEqual(AudioFX.panned(calm), calm)
    }

    /// Power cut at the end is what the first 1.6 build made; at the start it is the same thing the other way round.
    func testPowerCutAtTheStart() {
        let x = speech(seconds: 4), n = x.count
        func cut(_ x: [Float], _ place: Brake.Place) -> FXSound {
            AudioFX.render(x, x, rate: rate, chain: [AudioFXItem(.brake, amount: 0.5, second: place.rawValue)])
        }
        let end = cut(x, .end), start = cut(x, .start), both = cut(x, .both)
        let d = Int(Brake.seconds(0.5) * rate)
        for i in stride(from: 300, to: n - d, by: 101) { XCTAssertEqual(end.l[i], x[i], accuracy: 1e-6) }
        for i in stride(from: d, to: n - 300, by: 101) { XCTAssertEqual(start.l[i], x[i], accuracy: 1e-6) }
        for i in stride(from: 0, to: d, by: 7) { XCTAssertEqual(both.l[i], start.l[i], accuracy: 1e-6) }
        for i in stride(from: d, to: n, by: 101) { XCTAssertEqual(both.l[i], end.l[i], accuracy: 1e-6) }
        // the mirror: a sound played backwards, stopped at its end and turned round again
        let back = cut([0] + x.dropFirst().reversed(), .end).l
        for i in stride(from: 300, to: d, by: 7) { XCTAssertEqual(start.l[i], back[n - i], accuracy: 1e-5, "\(i)") }
        XCTAssertLessThan(start.l[0..<200].map { abs($0) }.max()!, 0.01, "from silence")
        XCTAssertLessThan(end.l[(n - 200)..<n].map { abs($0) }.max()!, 0.01, "to silence")
        // a clip shorter than both of them together, and one out of a long file
        let short = AudioFX.render(x, x, rate: rate, chain: [AudioFXItem(.brake, amount: 1, second: 1)], range: 10_000..<60_000)
        XCTAssertEqual(short.body, 50_000)
        XCTAssertTrue(finite(short))
        XCTAssertGreaterThan(short.peak, 0.05)
        let long = speech(seconds: 45, level: 0.03)
        let y = AudioFX.render(long, long, rate: rate, chain: [AudioFXItem(.brake, second: 1)])
        XCTAssertEqual(y.body, long.count)
        XCTAssertEqual(y.l[20 * 48_000], long[20 * 48_000], accuracy: 1e-6)
    }

    /// What the first 1.6 build saved: One note was a slider, Underwater had bubbles, Power cut only the end.
    func testSettingsOfTheFirstBuild() throws {
        let file = Data(#"[{"kind":"robot","amount":0.8,"second":0.6},{"kind":"robot","amount":0.8,"second":0.5},{"kind":"underwater","amount":0.7,"second":0.4},{"kind":"brake","amount":0.5,"second":0},{"kind":"brake","amount":0.5}]"#.utf8)
        let old = try ProjectCoder.decode([AudioFXItem].self, from: file)
        XCTAssertEqual(old.map(\.b), [1, 0, 0, 0, 0])
        XCTAssertEqual(old.suffix(2).map { Brake.Place($0.b) }, [.end, .end])
        for p in Brake.Place.allCases { XCTAssertEqual(Brake.Place(AudioFXItem(.brake, second: p.rawValue).b), p) }
        let x = speech(seconds: 2)
        XCTAssertEqual(AudioFX.render(x, x, rate: rate, chain: [old[2]]).l,
                       AudioFX.render(x, x, rate: rate, chain: [AudioFXItem(.underwater, amount: 0.7, second: 0)]).l, "no bubbles")
    }

    func testStutterLosesNoSync() {
        let x = speech(seconds: 6)
        let y = AudioFX.render(x, x, rate: rate, chain: [AudioFXItem(.stutter)])
        XCTAssertNotEqual(y.l, x)
        // the last second is the sound itself again
        XCTAssertEqual(y.body, x.count)
        let spots = Stutter.onsets(Stutter.levels(x, rate: rate), hop: 480)
        XCTAssertGreaterThan(spots.count, 2)
    }

    func testItemSavesAndOpens() throws {
        var item = AudioFXItem(.tape, amount: 0.3, second: 0.9)
        let data = try JSONEncoder().encode(item)
        XCTAssertEqual(try JSONDecoder().decode(AudioFXItem.self, from: data).kind, .tape)
        item.amount = .nan
        XCTAssertTrue(item.idle, "a broken number is no effect")
        item.amount = 7
        XCTAssertEqual(item.a, 1)
    }

    /// An effect from a newer app: it stays with everything it says, plays nothing and is written back.
    func testUnknownEffectIsKept() throws {
        let file = Data(#"[{"kind":"echo","amount":0.4,"second":0.2},{"kind":"zzz","amount":0.7,"second":0.1,"third":[1,2]}]"#.utf8)
        let chain = try ProjectCoder.decode([AudioFXItem].self, from: file)
        XCTAssertEqual(chain.map(\.name), ["echo", "zzz"])
        XCTAssertNil(chain[1].kind)
        XCTAssertTrue(chain[1].idle)
        let back = try JSONDecoder().decode(JSONValue.self, from: ProjectCoder.encode(chain))
        XCTAssertEqual(back, try JSONDecoder().decode(JSONValue.self, from: file))
        let x = speech(seconds: 1)
        XCTAssertEqual(AudioFX.render(x, x, rate: rate, chain: [chain[1]]).l, x)
    }
}
