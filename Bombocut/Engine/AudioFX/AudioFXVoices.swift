import Foundation

// Effects that change who is speaking: the mosquito, the buzzer, higher and lower, the robot.

/// A voice like a mosquito at your ear: high, thin, nasal, buzzing, snapped hard onto the notes of its own key.
/// Two effects made of the same parts, both picked by Krystof (2026-12-24): the mosquito is still a voice, the buzzer a machine.
enum Mosquito {
    /// The key and the pitch of the voice.
    nonisolated private static func listen(_ mono: [Float], rate: Double, known: FXKnown?) -> (track: Autotune.PitchTrack, key: MusicKey, middle: Double)? {
        let track = Autotune.pitch(mono, rate: rate)
        guard let middle = known == nil ? VoiceShift.middle(track) : known?.middle else { return nil }
        let key = known == nil ? KeyDetect.key(fromPitch: track) : known?.key
        return (VoiceShift.filled(track, mono: mono, rate: rate), key ?? MusicKey(tonic: 0, minor: false), middle)
    }

    nonisolated private static func midi(_ hz: Double) -> Double { 69 + 12 * log2(hz / 440) }
    nonisolated private static func hz(_ midi: Double) -> Double { 440 * pow(2, (midi - 69) / 12) }

    /// The notes the voice buzzes on: lifted so its middle lands on `target` Hz, every one snapped onto the key.
    /// The melody of the speech is made a little wider, so the steps between the notes are heard, but it never drops
    /// back into a normal voice.
    nonisolated private static func notes(_ v: (track: Autotune.PitchTrack, key: MusicKey, middle: Double), target: Double) -> [Double] {
        let mid = midi(v.middle), to = midi(max(target, v.middle * 1.12))
        var last: Double?
        return v.track.f0.map { f in
            guard f > 0 else { last = nil; return 0 }
            let m = to + min(max((midi(f) - mid) * 1.25, -5), 9)
            let note = Autotune.snap(m, notes: v.key.notes, last: last)
            last = note
            return hz(note)
        }
    }

    /// Everything below the nose taken out, the nose turned up.
    nonisolated private static func nasal(_ s: inout FXSound, rate: Double, low: Double, amount a: Double, top: Double) {
        let bank: [Biquad] = [
            .high(low, q: 0.541, rate: rate), .high(low, q: 1.307, rate: rate),
            .peak(750, db: -5 * a, q: 1.2, rate: rate),
            .peak(1350, db: 8 * a, q: 1.6, rate: rate),
            .peak(3100, db: 7 * a, q: 1.4, rate: rate),
            .low(top, rate: rate),
        ]
        FilterBank.apply(bank, to: &s.l)
        FilterBank.apply(bank, to: &s.r)
    }

    /// Overtones from a lopsided bend: the buzz of the wings. Works on the level of the moment, so quiet words buzz too.
    nonisolated private static func buzz(_ x: inout [Float], rate: Double, drive: Double) {
        var env = Follower(up: 0.002, down: 0.06, rate: rate)
        var dc = Biquad.high(200, rate: rate)
        for i in x.indices {
            let v = Double(x[i])
            let e = env.run(v) + 0.004
            let u = v / e * drive
            let bent = tanh(u + 0.35) - 0.336
            x[i] = Float(dc.run(bent * e))
        }
    }

    /// Mosquito: the voice itself, far up and hard tuned, with a small head.
    nonisolated static func apply(_ s: inout FXSound, rate: Double, amount a: Double, height b: Double) {
        let mono = FXMath.mono(s)
        if let v = listen(mono, rate: rate, known: s.known) {
            let to = notes(v, target: v.middle * pow(FXMath.glide(300, 560, b) / v.middle, 0.35 + 0.65 * a))
            let ratio = zip(v.track.f0, to).map { $0 > 0 ? $1 / $0 : 1 }
            (s.l, s.r) = VoiceShift.run(s, mono: mono, rate: rate, track: v.track, ratio: ratio, throat: 1 + 0.32 * a)
        }
        nasal(&s, rate: rate, low: 200 + 220 * a, amount: a, top: 9500)
        buzz(&s.l, rate: rate, drive: 0.8 + 1.6 * a)
        buzz(&s.r, rate: rate, drive: 0.8 + 1.6 * a)
    }

    /// Buzzer: a saw synth in the place of the vocal cords, shaped into words by the voice (vocoder).
    nonisolated static func buzzer(_ s: inout FXSound, rate: Double, amount a: Double, height b: Double) {
        let n = s.count
        var mono = FXMath.mono(s)
        guard let v = listen(mono, rate: rate, known: s.known) else {
            nasal(&s, rate: rate, low: 200 + 220 * a, amount: a, top: 9500)
            return
        }
        // a small head for the words
        let ones = [Double](repeating: 1, count: v.track.f0.count)
        let dry = s
        mono = VoiceShift.run(FXSound(l: mono, r: mono, body: n), mono: mono, rate: rate, track: v.track, ratio: ones, throat: 1.22).l
        let to = notes(v, target: FXMath.glide(300, 560, b))
        // it flies: slides between the notes, trembles, drifts a little nearer and further
        let hop = Double(v.track.hop) / rate
        let glide = 1 - exp(-hop / 0.012)
        var at = 0.0
        var fly = [Double](repeating: 0, count: to.count)
        for i in to.indices where to[i] > 0 {
            let m = midi(to[i])
            at = at == 0 || i == 0 || to[i - 1] <= 0 ? m : at + (m - at) * glide
            let t = Double(i) * hop + Double(s.start) / rate
            fly[i] = hz(at + 0.22 * sin(2 * .pi * 6.5 * t) + 0.3 * sin(2 * .pi * 0.45 * t))
        }
        // the synth is already playing when the sound starts (it fades over from hiss, that would be a hiss at the start)
        let early = 12
        let warm = [Double](repeating: fly.first ?? 0, count: early) + fly
        let quiet = [Float](repeating: 0, count: early * v.track.hop)
        let saw = Vocoder.layer(quiet + mono, rate: rate, notes: Autotune.PitchTrack(hop: v.track.hop, f0: warm)).dropFirst(quiet.count)
        let wet = Float(min(1, a * 1.25)), keep = 1 - wet
        for i in 0..<n {
            s.l[i] = saw[quiet.count + i] * wet + dry.l[i] * keep
            s.r[i] = saw[quiet.count + i] * wet + dry.r[i] * keep
        }
        nasal(&s, rate: rate, low: 200 + 220 * a, amount: a, top: 10_500)
        buzz(&s.l, rate: rate, drive: 0.5 + 0.8 * a)
        buzz(&s.r, rate: rate, drive: 0.5 + 0.8 * a)
    }
}

/// Higher or lower, same length. Works on anything, not only on one voice. `natural` 0: the size of the speaker
/// changes too (chipmunk, giant), 1: the same person, only higher or lower.
enum PitchFX {
    nonisolated static func apply(_ s: inout FXSound, rate: Double, semitones: Double, natural: Double) {
        let p = pow(2, semitones / 12)
        let n = s.count
        let long = Int((Double(n) * p).rounded(.up)) + 8
        let dry = s
        let (l, r) = s.l.withUnsafeBufferPointer { l in
            s.r.withUnsafeBufferPointer { r in Stretch.run(l, r, from: 0, length: n, out: long, rate: rate) }
        }
        let same = s.same
        s.l = Stretch.resample(l, speed: p, out: n)
        s.r = same ? s.l : Stretch.resample(r, speed: p, out: n)
        VoiceColor.restore(&s, like: dry, rate: rate, amount: natural)
    }
}

/// The robot from Autotune (tuned voice, metal ring, tin can), the very same sound. `oneNote` pulls the melody of
/// the speech flat, up to a robot that says everything on one note.
enum RobotFX {
    nonisolated static func apply(_ s: inout FXSound, rate: Double, amount: Double, oneNote: Double) {
        guard oneNote > 0.005 else {
            var tune = AutotuneFX(robo: amount)
            tune.found = s.known?.key
            (s.l, s.r) = Autotune.process(s.l, s.r, rate: rate, fx: tune)
            return
        }
        let mono = FXMath.mono(s)
        let heard = Autotune.pitch(mono, rate: rate)
        if let middle = s.known == nil ? VoiceShift.middle(heard) : s.known?.middle {
            let key = (s.known == nil ? KeyDetect.key(fromPitch: heard) : s.known?.key) ?? MusicKey(tonic: 0, minor: false)
            let track = VoiceShift.filled(heard, mono: mono, rate: rate)
            func midi(_ hz: Double) -> Double { 69 + 12 * log2(hz / 440) }
            let flat = Autotune.snap(midi(middle), notes: key.notes, last: nil)
            var last: Double?
            let ratio: [Double] = track.f0.map { f in
                guard f > 0 else { last = nil; return 1 }
                let note = Autotune.snap(midi(f), notes: key.notes, last: last)
                last = note
                return pow(2, (FXMath.mix(note, flat, oneNote) - midi(f)) / 12)
            }
            (s.l, s.r) = VoiceShift.run(s, mono: mono, rate: rate, track: track, ratio: ratio, throat: 1)
        }
        let same = s.same
        s.l = Robo.apply(s.l, rate: rate, amount: amount)
        s.r = same ? s.l : Robo.apply(s.r, rate: rate, amount: amount)
    }
}
