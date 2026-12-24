import Accelerate
import AVFoundation

/// Recordings of one talk on one clock, by what they heard: cameras and recorders that were started at different moments,
/// each with a clock that runs a little differently. Nobody has to clap.
///
/// First roughly: from every recording a few dozen seconds are looked for in the whole other one, by how the loudness of
/// four bands goes up and down (that survives a bad microphone, an echo and noise). Places that agree on one line are
/// true, the rest is chance. Then finely: the sound itself around those places, to a fraction of a millisecond. The slope
/// of the line is how much faster one clock runs.
enum Aligning {
    /// How the loudness of a recording goes, a hundred times a second in four bands.
    struct Heard: Sendable {
        var bands: [[Float]] = []
        /// How loud it is, in dB, once a tenth of a second.
        var levels: [Float] = []
        var frames: Int { bands.first?.count ?? 0 }
        var length: Double { Double(frames) / Aligning.fps }
    }
    /// The second `t` of this recording is the second `at + t * slope` of the other one.
    struct Line: Equatable, Sendable {
        var at = 0.0, slope = 1.0
        /// How far from it the places it was made of lie, in seconds (half of them are closer).
        var spread = 0.0
        /// How many places agree, of how many that were tried.
        var places = 0, tried = 0
        /// Some of the recording sounds surely like another place: it was stopped and went on in one file.
        var torn = false
        /// 0 to 1.
        var sure = 0.0

        func callAsFunction(_ t: Double) -> Double { at + t * slope }
        var back: Line { var l = self; l.at = -at / slope; l.slope = 1 / slope; return l }
        /// This one first, then `next`.
        func then(_ next: Line) -> Line {
            var l = self
            (l.at, l.slope) = (next(at), slope * next.slope)
            (l.spread, l.sure, l.torn) = (max(spread, next.spread), min(sure, next.sure), torn || next.torn)
            return l
        }
    }

    static let fps = 100.0
    private static let low = 8000.0, high = 16000.0
    /// No two clocks differ more than this (a tenth of a per cent is a file with a wrongly written rate).
    static let skew = 0.0015

    // MARK: Reading

    /// The sound of a file as mono, in pieces with the second each starts at. It is read as fast as it was recorded and
    /// made slower here: the reader's own conversion adds a little to every piece of the file, which is up to half a
    /// second in three hours of a camera.
    static func read(_ url: URL, rate: Double, from: Double = 0, to: Double? = nil, _ each: ([Float], Double) -> Void) async throws {
        let asset = AVURLAsset(url: url)
        guard let track = await AudioPick.track(asset) else { return }
        let reader = try AVAssetReader(asset: asset)
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
        out.alwaysCopiesSampleData = false
        guard reader.canAdd(out) else { return }
        reader.add(out)
        if from > 0 || to != nil {
            let end = to.map { CMTime(seconds: $0, preferredTimescale: 48_000) } ?? .positiveInfinity
            reader.timeRange = CMTimeRange(start: CMTime(seconds: max(0, from), preferredTimescale: 48_000), end: end)
        }
        guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadUnknown) }
        defer { reader.cancelReading() }
        var slower: Slower?
        while let b = out.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let d = CMSampleBufferGetDataBuffer(b), let f = CMSampleBufferGetFormatDescription(b), let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(f) else { continue }
            let ch = max(1, Int(asbd.pointee.mChannelsPerFrame)), n = CMSampleBufferGetNumSamples(b), own = asbd.pointee.mSampleRate
            guard n > 0, own > 0 else { continue }
            var raw = [Float](repeating: 0, count: n * ch), mono = [Float](repeating: 0, count: n)
            let got = raw.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(d, atOffset: 0, dataLength: min(CMBlockBufferGetDataLength(d), $0.count), destination: $0.baseAddress!) }
            guard got == noErr else { continue }
            for c in 0..<ch { raw.withUnsafeBufferPointer { vDSP_vadd(mono, 1, $0.baseAddress! + c, vDSP_Stride(ch), &mono, 1, vDSP_Length(n)) } }
            if ch > 1 { mono = vDSP.divide(mono, Float(ch)) }
            let t = CMSampleBufferGetPresentationTimeStamp(b).seconds
            // (a hole in the file, or another rate from here on: a new row of samples)
            if let s = slower, s.own != own || abs(s.next - t) > 0.005 { slower!.end(each); slower = nil }
            if slower == nil { slower = Slower(own: own, rate: rate, start: t) }
            slower!.eat(mono, each)
        }
        if reader.status == .failed { throw reader.error ?? CocoaError(.fileReadUnknown) }
        slower?.end(each)
    }

    /// Sound with fewer samples a second. Every sample is counted from the first one, so nothing adds up over hours.
    struct Slower {
        let own: Double, rate: Double, start: Double
        private let step: Double, half: Int, low: [Float]
        /// The samples not needed up yet, the first of them is number `first`.
        private var some: [Float], first: Int
        private var came = 0, made = 0
        /// When the next sample has to come.
        var next: Double { start + Double(came) / own }

        init(own: Double, rate: Double, start: Double) {
            (self.own, self.rate, self.start) = (own, rate, start)
            step = own / rate
            // tones the slower sound can't hold have to go first
            half = step > 1 ? Int((8 * step).rounded(.up)) : 0
            let cut = 0.45 / step, n = half
            var h: [Float] = [1]
            if n > 0 {
                h = (-n...n).map { k in
                    let x = Double(k), wave = k == 0 ? 2 * cut : sin(2 * .pi * cut * x) / (.pi * x)
                    return Float(wave * (0.5 + 0.5 * cos(.pi * x / Double(n + 1))))
                }
                h = vDSP.divide(h, vDSP.sum(h))
            }
            low = h
            some = [Float](repeating: 0, count: n)
            first = -n
        }

        mutating func eat(_ x: [Float], _ each: ([Float], Double) -> Void) {
            some += x
            came += x.count
            // (in long pieces: most of the work is starting one)
            if some.count > 32_768 { make(each) }
        }
        mutating func end(_ each: ([Float], Double) -> Void) {
            let last = Int((Double(came) / step).rounded(.up))
            some += [Float](repeating: 0, count: half + 2)
            make(each, upTo: last)
        }

        private mutating func make(_ each: ([Float], Double) -> Void, upTo last: Int = .max) {
            // sample `k` lies at `k * step` of the fast ones and needs `half` of them around it
            let have = first + some.count - half - 2
            let n = min(last, Int((Double(have) / step).rounded(.down)) + 1) - made
            guard have >= 0, n > 0 else { return }
            let a = Int((Double(made) * step).rounded(.down)), b = Int((Double(made + n - 1) * step).rounded(.down)) + 1
            var out = [Float](repeating: 0, count: n)
            let even = step.rounded() == step, count = b - a + 1
            some.withUnsafeBufferPointer { p in
                let x = p.baseAddress! + (a - half - first)
                if even {
                    vDSP_desamp(x, vDSP_Stride(step), low, &out, vDSP_Length(n), vDSP_Length(low.count))
                } else {
                    var y = [Float](repeating: 0, count: count)
                    vDSP_conv(x, 1, low, 1, &y, 1, vDSP_Length(count), vDSP_Length(low.count))
                    for k in 0..<n {
                        let at = Double(made + k) * step - Double(a), i = Int(at), f = Float(at - Double(i))
                        out[k] = y[i] + (y[min(i + 1, count - 1)] - y[i]) * f
                    }
                }
            }
            let t = start + Double(made) / rate
            made += n
            let keep = Int((Double(made) * step).rounded(.down)) - half
            if keep > first { some.removeFirst(min(some.count, keep - first)); first = keep }
            each(out, t)
        }
    }

    /// Listens to a whole recording. `progress`: seconds of it read so far.
    static func listen(_ url: URL, progress: (Double) -> Void = { _ in }) async throws -> Heard {
        let size = 256, hop = Int(low / fps), half = size / 2
        let fft = vDSP.FFT(log2n: 8, radix: .radix2, ofType: DSPSplitComplex.self)!
        let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: size, isHalfWindow: false)
        // 250 to 500 to 1000 to 2000 to 3750 Hz
        let edges = [8, 16, 32, 64, 120]
        var power = [[Float]](repeating: [], count: 4)
        var rest: [Float] = [], at = 0   // `at`: the sample number `rest` starts with
        var re = [Float](repeating: 0, count: half), im = re, x = [Float](repeating: 0, count: size), mag = re
        var told = 0.0
        func eat() {
            var k = 0
            while k + size <= rest.count {
                rest.withUnsafeBufferPointer { vDSP_vmul($0.baseAddress! + k, 1, window, 1, &x, 1, vDSP_Length(size)) }
                re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { i in
                    var s = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                    x.withUnsafeBytes { vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &s, 1, vDSP_Length(half)) }
                    fft.forward(input: s, output: &s)
                    vDSP_zvmags(&s, 1, &mag, 1, vDSP_Length(half))
                } }
                for b in 0..<4 { power[b].append(vDSP.sum(mag[edges[b]..<edges[b + 1]])) }
                k += hop
            }
            rest.removeFirst(k)
            at += k
        }
        try await read(url, rate: low) { some, t in
            // (a hole in the file is silence, what comes twice is taken once)
            let want = Int((t * low).rounded()), have = at + rest.count
            if want > have + 40 { rest += [Float](repeating: 0, count: min(want - have, Int(low * 3600))) }
            rest += want < have - 40 ? some.dropFirst(have - want) : some[...]
            eat()
            if t > told + 5 { told = t; progress(t) }
        }
        rest += [Float](repeating: 0, count: size)
        eat()
        return shaped(power)
    }

    /// From the power of each band: its logarithm without slow changes, equally strong in every recording.
    static func shaped(_ power: [[Float]]) -> Heard {
        var out = Heard()
        let n = power[0].count
        guard n > 200 else { return out }
        var all = [Float](repeating: 0, count: n)
        for p in power { vDSP.add(all, p, result: &all) }
        out.levels = stride(from: 0, to: n - 9, by: 10).map { 10 * log10(vDSP.mean(all[$0..<($0 + 10)]) + 1e-9) }
        for p in power {
            var v = vDSP.add(vDSP.mean(p) * 0.001 + 1e-12, p)
            var count = Int32(n)
            vvlog10f(&v, v, &count)
            // without the average of the second around
            let wide = 50
            var sums = [Double](repeating: 0, count: n + 1)
            for k in 0..<n { sums[k + 1] = sums[k] + Double(v[k]) }
            var w = [Float](repeating: 0, count: n)
            for k in 0..<n { let a = max(0, k - wide), b = min(n, k + wide + 1); w[k] = v[k] - Float((sums[b] - sums[a]) / Double(b - a)) }
            let size = vDSP.rootMeanSquare(w)
            if size > 1e-6 { w = vDSP.divide(w, size) }
            // (one slam must not outweigh a minute of talk)
            out.bands.append(vDSP.clip(w, to: -3...3))
        }
        return out
    }

    // MARK: Roughly

    /// A long recording ready to be searched.
    final class Field: @unchecked Sendable {
        let frames: Int, log2n: vDSP_Length, size: Int
        private let setup: FFTSetup
        private var re: [[Float]], im: [[Float]]

        init(_ h: Heard, chunk: Int = Aligning.chunk) {
            frames = h.frames
            log2n = vDSP_Length(max(10, Int(ceil(log2(Double(h.frames + chunk + 1))))))
            size = 1 << Int(log2n)
            setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
            (re, im) = ([], [])
            for b in h.bands { let (r, i) = forward(b[...]); re.append(r); im.append(i) }
        }
        deinit { vDSP_destroy_fftsetup(setup) }

        private func forward(_ x: ArraySlice<Float>) -> ([Float], [Float]) {
            var r = [Float](repeating: 0, count: size / 2), i = r
            var full = [Float](repeating: 0, count: size)
            full.replaceSubrange(0..<x.count, with: x)
            r.withUnsafeMutableBufferPointer { rp in i.withUnsafeMutableBufferPointer { ip in
                var s = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                full.withUnsafeBytes { vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &s, 1, vDSP_Length(size / 2)) }
                vDSP_fft_zrip(setup, &s, 1, log2n, FFTDirection(FFT_FORWARD))
            } }
            return (r, i)
        }

        /// Where a piece of another recording lies in this one: the frame, and how much it stands out from everywhere else.
        func find(_ piece: [ArraySlice<Float>]) -> (frame: Double, stands: Double)? {
            let half = size / 2, long = piece.first?.count ?? 0
            var sr = [Float](repeating: 0, count: half), si = sr
            for (b, x) in piece.enumerated() where b < re.count {
                let (r, i) = forward(x)
                // this times the piece turned round; the first number holds two real ones
                let dc = re[b][0] * r[0], ny = im[b][0] * i[0]
                let (s0, t0) = (sr[0], si[0])
                vDSP_vma(re[b], 1, r, 1, sr, 1, &sr, 1, vDSP_Length(half))
                vDSP_vma(im[b], 1, i, 1, sr, 1, &sr, 1, vDSP_Length(half))
                vDSP_vma(im[b], 1, r, 1, si, 1, &si, 1, vDSP_Length(half))
                var minus = [Float](repeating: 0, count: half)
                vDSP_vmul(re[b], 1, i, 1, &minus, 1, vDSP_Length(half))
                vDSP_vsub(minus, 1, si, 1, &si, 1, vDSP_Length(half))
                (sr[0], si[0]) = (s0 + dc, t0 + ny)
            }
            var out = [Float](repeating: 0, count: size)
            sr.withUnsafeMutableBufferPointer { rp in si.withUnsafeMutableBufferPointer { ip in
                var s = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                vDSP_fft_zrip(setup, &s, 1, log2n, FFTDirection(FFT_INVERSE))
                out.withUnsafeMutableBytes { vDSP_ztoc(&s, 1, $0.bindMemory(to: DSPComplex.self).baseAddress!, 2, vDSP_Length(half)) }
            } }
            // the piece may stick out at the start (those places are at the end of the circle) and at the end by a half
            let lead = long / 2, last = max(1, frames - long / 2)
            var best = (v: -Float.infinity, k: 0), sum = 0.0, squares = 0.0
            func look(_ r: Range<Int>) {
                guard !r.isEmpty else { return }
                out.withUnsafeBufferPointer { p in
                    var v: Float = 0, k: vDSP_Length = 0, m: Float = 0, q: Float = 0
                    vDSP_maxvi(p.baseAddress! + r.lowerBound, 1, &v, &k, vDSP_Length(r.count))
                    if v > best.v { best = (v, r.lowerBound + Int(k)) }
                    vDSP_meanv(p.baseAddress! + r.lowerBound, 1, &m, vDSP_Length(r.count))
                    vDSP_measqv(p.baseAddress! + r.lowerBound, 1, &q, vDSP_Length(r.count))
                    sum += Double(m) * Double(r.count)
                    squares += Double(q) * Double(r.count)
                }
            }
            look(0..<min(last, size))
            look((size - lead)..<size)
            let n = Double(min(last, size) + lead), mean = sum / n, dev = max(1e-9, squares / n - mean * mean).squareRoot()
            // between two frames: the top of a parabola
            let l = out[(best.k + size - 1) % size], r = out[(best.k + 1) % size], bend = l - 2 * best.v + r
            let off = abs(bend) > 1e-9 ? Double(0.5 * (l - r) / bend) : 0
            let k = best.k >= size - lead ? best.k - size : best.k
            return (Double(k) + max(-0.5, min(0.5, off)), (Double(best.v) - mean) / dev)
        }
    }

    /// 41 seconds: long enough to be the only such place in three hours, short enough for a clock not to run away.
    static let chunk = 4096
    /// A place found by chance stands out about five times, a true one ten and more.
    static let chance = 6.5

    /// The line on which most places lie. Every place says: this second here is that second there.
    static func line(_ some: [(here: Double, there: Double, weight: Double)], near: Double) -> (Line, inside: [Int])? {
        var best: (score: Double, at: Double, slope: Double)?
        func count(_ at: Double, _ slope: Double) {
            var s = 0.0
            for p in some where abs(at + p.here * slope - p.there) < near { s += p.weight }
            if s > (best?.score ?? 0) + 1e-9 { best = (s, at, slope) }
        }
        for (i, p) in some.enumerated() {
            count(p.there - p.here, 1)
            for q in some[(i + 1)...] where abs(q.here - p.here) > 60 {
                let slope = (q.there - p.there) / (q.here - p.here)
                if abs(slope - 1) < skew { count(p.there - p.here * slope, slope) }
            }
        }
        guard let best else { return nil }
        var (at, slope) = (best.at, best.slope), mine: [Int] = []
        for _ in 0..<4 {
            mine = some.indices.filter { abs(at + some[$0].here * slope - some[$0].there) < near }
            guard let f = fit(mine.map { some[$0] }) else { break }
            (at, slope) = f
        }
        let off = mine.map { abs(at + some[$0].here * slope - some[$0].there) }.sorted()
        return (Line(at: at, slope: slope, spread: off.isEmpty ? 0 : off[off.count / 2], places: mine.count, tried: some.count), mine)
    }
    /// The straight line closest to the places. Those too near each other say nothing about the slope.
    private static func fit(_ p: [(here: Double, there: Double, weight: Double)]) -> (Double, Double)? {
        guard let first = p.map(\.here).min(), let last = p.map(\.here).max() else { return nil }
        let w = p.reduce(0) { $0 + $1.weight }, x = p.reduce(0) { $0 + $1.here * $1.weight } / w, y = p.reduce(0) { $0 + ($1.there - $1.here) * $1.weight } / w
        guard last - first > 90, p.count > 2 else { return (y, 1) }
        var a = 0.0, b = 0.0
        for q in p { let d = q.here - x; a += q.weight * d * (q.there - q.here - y); b += q.weight * d * d }
        let more = b > 0 ? max(-skew, min(skew, a / b)) : 0
        return (y - x * more, 1 + more)
    }

    /// Where `b` lies in `a`, roughly (some hundredths of a second). nil: they didn't hear the same thing.
    static func rough(_ b: Heard, in a: Heard, field: Field? = nil) -> Line? {
        guard min(a.frames, b.frames) > 300 else { return nil }
        let field = field ?? Field(a)
        // pieces spread over the whole recording, those where something is going on
        func pieces(_ h: Heard, _ n: Int) -> [Int] {
            guard h.frames > chunk else { return [0] }
            let step = Double(h.frames - chunk) / Double(max(1, n - 1))
            return (0..<n).map { Int(Double($0) * step) }
        }
        func places(_ h: Heard, _ f: Field, _ n: Int) -> [(here: Double, there: Double, weight: Double)] {
            pieces(h, n).compactMap { k in
                let r = k..<min(h.frames, k + chunk)
                guard let x = f.find(h.bands.map { $0[r] }), x.stands > chance else { return nil }
                return (Double(k) / fps, x.frame / fps, min(30, x.stands))
            }
        }
        func judged(_ some: [(here: Double, there: Double, weight: Double)], _ n: Int) -> Line? {
            guard var (l, mine) = line(some, near: 0.06) else { return nil }
            let top = mine.map { some[$0].weight }.max() ?? 0
            // one place alone has to be very clear
            guard mine.count >= 3 || mine.count == 2 && top > 8 || top > 11 else { return nil }
            let others = some.indices.filter { !mine.contains($0) && some[$0].weight > 11 }
            l.torn = others.count >= 2
            l.tried = n
            l.sure = min(1, mine.reduce(0) { $0 + some[$1].weight - 5 } / 40)
            return l
        }
        let n = min(24, max(3, b.frames / chunk + 1)), first = places(b, field, n)
        if let l = judged(first, n) { return l }
        // only a small part of it in common: more pieces, and pieces of the other one in it
        let more = min(80, 2 * b.frames / chunk + 3)
        if let l = judged(places(b, field, more), more) { return l }
        let m = min(80, 2 * a.frames / chunk + 3), turned = places(a, Field(b), m).map { (here: $0.there, there: $0.here, weight: $0.weight) }
        return judged(turned, m)
    }

    // MARK: Finely

    /// How much later `b` heard the same as `a`, in seconds (both at `high`, equally long). `reach`: at most this much.
    static func delay(_ a: [Float], _ b: [Float], reach: Double) -> (by: Double, stands: Double)? {
        let n = min(a.count, b.count)
        guard n > 4000 else { return nil }
        let log2n = vDSP_Length(ceil(log2(Double(2 * n)))), size = 1 << Int(log2n), half = size / 2
        guard let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else { return nil }
        defer { vDSP_destroy_fftsetup(setup) }
        func forward(_ x: [Float]) -> ([Float], [Float]) {
            var r = [Float](repeating: 0, count: half), i = r
            var full = [Float](repeating: 0, count: size)
            full.replaceSubrange(0..<n, with: x[0..<n])
            r.withUnsafeMutableBufferPointer { rp in i.withUnsafeMutableBufferPointer { ip in
                var s = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                full.withUnsafeBytes { vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &s, 1, vDSP_Length(half)) }
                vDSP_fft_zrip(setup, &s, 1, log2n, FFTDirection(FFT_FORWARD))
            } }
            return (r, i)
        }
        let (ar, ai) = forward(a), (br, bi) = forward(b)
        var sr = [Float](repeating: 0, count: half), si = sr
        // only the voice, every tone of it equally strong: an echo and another microphone change how loud the tones are,
        // not when they come
        let from = Int(150 / high * Double(size)), to = Int(6000 / high * Double(size))
        for k in max(1, from)..<min(half, to) {
            let r = ar[k] * br[k] + ai[k] * bi[k], i = ar[k] * bi[k] - ai[k] * br[k]
            let m = (r * r + i * i).squareRoot()
            if m > 1e-20 { (sr[k], si[k]) = (r / m, i / m) }
        }
        var out = [Float](repeating: 0, count: size)
        sr.withUnsafeMutableBufferPointer { rp in si.withUnsafeMutableBufferPointer { ip in
            var s = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
            vDSP_fft_zrip(setup, &s, 1, log2n, FFTDirection(FFT_INVERSE))
            out.withUnsafeMutableBytes { vDSP_ztoc(&s, 1, $0.bindMemory(to: DSPComplex.self).baseAddress!, 2, vDSP_Length(half)) }
        } }
        let far = Int(reach * high)
        var best = (v: -Float.infinity, k: 0), squares = 0.0
        for k in -far...far { let v = out[(k + size) % size]; squares += Double(v * v); if v > best.v { best = (v, k) } }
        let dev = (squares / Double(2 * far + 1)).squareRoot()
        let l = out[(best.k - 1 + size) % size], r = out[(best.k + 1 + size) % size], bend = l - 2 * best.v + r
        let off = abs(bend) > 1e-9 ? Double(0.5 * (l - r) / bend) : 0
        return ((Double(best.k) + max(-0.5, min(0.5, off))) / high, Double(best.v) / max(dev, 1e-12))
    }

    /// The rough line made exact by the sound itself at places spread over what the two have in common. nil: the sound
    /// says it was a chance (the same sentence or a jingle twice), nothing may be laid by it.
    static func fine(_ rough: Line, _ b: URL, _ hb: Heard, in a: URL, _ ha: Heard) async throws -> Line? {
        let long = 8.0, from = max(0, rough.back(0)), to = min(hb.length, rough.back(ha.length))
        // (without the sound the rough one stands only when most of the recording said the same)
        let alone = rough.places >= 3 && Double(rough.places) >= 0.4 * Double(rough.tried) ? rough : nil
        guard to - from > 3 else { return nil }
        let n = min(28, max(3, Int((to - from) / 20))), step = (to - from) / Double(n)
        var some: [(here: Double, there: Double, weight: Double)] = []
        for k in 0..<n {
            try Task.checkCancellation()
            // the liveliest part of each stretch
            let s0 = from + Double(k) * step, s1 = max(s0, min(s0 + step, to) - long)
            var t = s0, most = -Float.infinity, q = s0
            while q <= s1 {
                let i = Int(q * fps)..<min(hb.frames, Int((q + long) * fps))
                if !i.isEmpty { let v = hb.bands.reduce(Float(0)) { $0 + vDSP.rootMeanSquare($1[i]) }; if v > most { (most, t) = (v, q) } }
                q += 4
            }
            let there = rough(t), x = try await piece(b, t, long), y = try await piece(a, there, long)
            guard let d = delay(y, x, reach: 0.12), d.stands > 6 else { continue }
            // what `b` heard `by` later, it heard at `t + by`
            some.append((t + d.by, there, min(20, d.stands)))
        }
        guard some.count >= 2, var (l, mine) = line(some, near: 0.012) else { return alone }
        // a recorder that was stopped and went on agrees only in a part, but there in every place
        let share = Double(mine.count) / Double(n)
        guard mine.count >= 6 || mine.count >= 2 && share >= (n < 5 ? 0.6 : 0.3) else { return alone }
        (l.torn, l.tried, l.places) = (rough.torn, n, mine.count)
        l.sure = min(1, share / 0.7) * min(1, Double(mine.count + 1) / 5)
        // more of it is said by nobody: the fine line must not leave the rough one
        guard abs(l((from + to) / 2) - rough((from + to) / 2)) < 0.15 else { return alone }
        return l
    }
    /// `long` seconds of a file from `t` on, silence where it has none.
    private static func piece(_ url: URL, _ t: Double, _ long: Double) async throws -> [Float] {
        var out = [Float](repeating: 0, count: Int(long * high))
        try await read(url, rate: high, from: max(0, t - 0.05), to: t + long + 0.05) { some, at in
            let k = Int(((at - t) * high).rounded()), a = max(0, k), b = min(out.count, k + some.count)
            if b > a { out.replaceSubrange(a..<b, with: some[(a - k)..<(b - k)]) }
        }
        return out
    }
}
