// THROWAWAY: how exact are the word times of the offline Czech transcript? A synthetic voice says where each word starts.
import AVFoundation
@testable import BomboCore

@MainActor func wordsBench() async throws {
    let text = """
    Ahoj, já jsem Petr a dneska ti ukážu... ehm, počkej, znovu. Ahoj, já jsem Petr a dneska ti ukážu tři triky, jak vypadat líp na kameře jenom s jedním světlem. První věc je okno, posaďte... ne ne, to řeknu líp. První věc je okno. Posaďte člověka tak, aby na něj světlo šlo ze strany. Druhá věc je ehm zvuk. Mikrofon dejte co nejblíž k puse. Jo a ten ten odkaz na mikrofon dám dolů pod video. Třetí věc je pozadí. Čím dál je od člověka, tím líp vypadá, a tím víc se rozostří. Pokud nemáte velkou místnost, otočte stůl a natáčejte přes roh. Kameru dejte do výšky očí, ne níž. A hlavně to nepřehánějte, světlo zepředu udělá placatý obličej. Tak a to je všechno, napište mi do komentářů, co chcete příště. Čau.
    """
    let syn = AVSpeechSynthesizer(); let url = FileManager.default.temporaryDirectory.appendingPathComponent("say.wav"); try? FileManager.default.removeItem(at: url)
    var samples: [Float] = []; var rate = 22050.0; var truth: [(String, Double)] = []; var onset: [Int: Double] = [:]   // first word of a sentence: where sound really starts
    // one sentence at a time, half a second of quiet between them
    let parts = text.replacingOccurrences(of: "...", with: "…").split(whereSeparator: { ".?…".contains($0) }).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    for part in parts {
        let u = AVSpeechUtterance(string: part); u.voice = AVSpeechSynthesisVoice(language: "cs-CZ"); u.rate = 0.52
        var one: [Float] = [], marks: [(NSRange, Int)] = []
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in var done = false
            syn.write(u, toBufferCallback: { b in guard let p = b as? AVAudioPCMBuffer else { return }
                if p.frameLength == 0 { if !done { done = true; DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { c.resume() } }; return }
                rate = p.format.sampleRate
                if let f = p.floatChannelData?[0] { one += UnsafeBufferPointer(start: f, count: Int(p.frameLength)) } else if let s = p.int16ChannelData?[0] { one += UnsafeBufferPointer(start: s, count: Int(p.frameLength)).map { Float($0) / 32768 } }
            }, toMarkerCallback: { ms in for m in ms where m.mark == .word { marks.append((m.textRange, Int(m.byteSampleOffset))) } })
        }
        let per = (marks.last?.1 ?? 0) > one.count ? 4 : 1
        let pk = one.map(abs).max() ?? 1; if let k = one.firstIndex(where: { abs($0) > pk * 0.05 }) { onset[truth.count] = Double(samples.count + k) / rate }
        for m in marks { truth.append(((part as NSString).substring(with: m.0), Double(samples.count + m.1 / per) / rate)) }
        samples += one + [Float](repeating: 0, count: Int(rate / 2))
    }
    for k in samples.indices { samples[k] += Float.random(in: -0.0006...0.0006) }   // a little room noise
    let fmt = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!, buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(samples.count))!
    buf.frameLength = buf.frameCapacity; for k in samples.indices { buf.floatChannelData![0][k] = samples[k] }
    do { let f = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16]); try f.write(from: buf) }
    let dur = Double(samples.count) / rate
    print("synthetic Czech voice, \(truth.count) words, \(String(format: "%.1f", dur)) s, rate \(Int(rate)), last mark \(truth.last!)")
    _ = try await SpeechEngine.shared.transcribe(url, duration: dur, language: "cs")
    let a = CFAbsoluteTimeGetCurrent(); let got = try await SpeechEngine.shared.transcribe(url, duration: dur, language: "cs"); let took = CFAbsoluteTimeGetCurrent() - a
    let norm = { (s: String) in s.lowercased().filter { $0.isLetter } }
    // align the two word lists (longest common run)
    let A = truth.map { norm($0.0) }, B = got.map { norm($0.text) }; var T = [[Int]](repeating: [Int](repeating: 0, count: B.count + 1), count: A.count + 1)
    for i in stride(from: A.count - 1, through: 0, by: -1) { for j in stride(from: B.count - 1, through: 0, by: -1) { T[i][j] = A[i] == B[j] ? T[i + 1][j + 1] + 1 : max(T[i + 1][j], T[i][j + 1]) } }
    var i = 0, j = 0, pairs: [(Int, Int)] = []; while i < A.count, j < B.count { if A[i] == B[j] { pairs.append((i, j)); i += 1; j += 1 } else if T[i + 1][j] >= T[i][j + 1] { i += 1 } else { j += 1 } }
    let err = pairs.map { (got[$0.1].start - truth[$0.0].1) * 1000 }, s = err.map(abs).sorted()
    print("found \(pairs.count) of \(A.count) words, \(String(format: "%.0f", dur / took))x faster than real time")
    print(String(format: "word start: median off by %.0f ms, 95th %.0f ms, worst %.0f ms; average shift %.0f ms", s[s.count / 2], s[Int(Double(s.count) * 0.95)], s.last!, err.reduce(0, +) / Double(err.count)))
    func rms(_ t: Double) -> Float { let k = Int(t * rate), n = Int(rate / 100); guard k >= 0, k + n < samples.count else { return 0 }; return sqrt(samples[k..<k + n].reduce(0) { $0 + $1 * $1 } / Float(n)) }
    let on = pairs.filter { onset[$0.0] != nil }
    let mk = on.map { (truth[$0.0].1 - onset[$0.0]!) * 1000 }, tr = on.map { (got[$0.1].start - onset[$0.0]!) * 1000 }
    print("first words of sentences against the real start of the sound, ms. voice marks:", mk.map { Int($0) }, " transcript:", tr.map { Int($0) })
    let mean = err.reduce(0, +) / Double(err.count), res = err.map { abs($0 - mean) }.sorted()
    print(String(format: "after taking away the constant shift: median off by %.0f ms, 95th %.0f ms, worst %.0f", res[res.count / 2], res[Int(Double(res.count) * 0.95)], res.last!))
    // the same with a search for the real gap: the last quiet spot before the word, looking from the corrected time
    let fix = pairs.map { p -> Double in let g = got[p.1].start - mean / 1000; let best = stride(from: g - 0.09, through: g + 0.09, by: 0.005).min { rms($0) + Float(abs($0 - g)) * 0.05 < rms($1) + Float(abs($1 - g)) * 0.05 }!; return (best - truth[p.0].1) * 1000 }.map(abs).sorted()
    print(String(format: "corrected and moved to quiet: median %.0f ms, 95th %.0f ms", fix[fix.count / 2], fix[Int(Double(fix.count) * 0.95)]))
    // second try: a word that the transcript starts in silence starts where the sound comes back; the others get their own usual shift
    let pk = samples.map(abs).max()!, quietLevel = pk * 0.02
    var inSil: [(Int, Double)] = [], inTalk: [(Int, Double)] = []
    for p in pairs { let g = got[p.1].start, end = p.1 + 1 < got.count ? got[p.1 + 1].start : dur
        var t = g - 0.02, sil: Double? = nil; while t < min(end, g + 0.5) { if rms(t) < quietLevel { sil = t } else if let q = sil, t - q < 0.02 { if rms(t + 0.02) > quietLevel { break } }; t += 0.005 }
        if let q = sil, rms(g) < quietLevel || q - g < 0.25 { inSil.append((p.0, q + 0.01)) } else { inTalk.append((p.0, g)) } }
    let sh = inTalk.map { $0.1 - truth[$0.0].1 }.sorted(); let mid = sh.isEmpty ? 0 : sh[sh.count / 2]
    let e1 = inSil.map { abs($0.1 - truth[$0.0].1) * 1000 }, e2 = inTalk.map { abs($0.1 - mid - truth[$0.0].1) * 1000 }, all = (e1 + e2).sorted()
    print(String(format: "second pass over the sound: %d words after a quiet moment median %.0f ms, 95th %.0f; %d words inside running speech median %.0f ms, 95th %.0f; together within one frame (40 ms) %.0f %%, within two %.0f %%", e1.count, pct(e1, 0.5), pct(e1, 0.95), e2.count, pct(e2, 0.5), pct(e2, 0.95), 100 * Double(all.filter { $0 <= 40 }.count) / Double(all.count), 100 * Double(all.filter { $0 <= 80 }.count) / Double(all.count)))
    let raw = err.map(abs); print(String(format: "without it: within one frame %.0f %%, within two %.0f %%", 100 * Double(raw.filter { $0 <= 40 }.count) / Double(raw.count), 100 * Double(raw.filter { $0 <= 80 }.count) / Double(raw.count)))
    print("fillers in the transcript:", got.filter { norm($0.text).hasPrefix("eh") || norm($0.text) == "ehm" }.map(\.text), " transcript:", got.map(\.text).joined(separator: " "))
    // a cut just before a word: the quietest 10 ms near the given start
    let snapped = pairs.map { p -> Double in let g = got[p.1].start; let best = stride(from: g - 0.12, through: g + 0.06, by: 0.005).min { rms($0) < rms($1) }!; return (best - truth[p.0].1) * 1000 }
    let q = snapped.map(abs).sorted(); let loud = pairs.map { rms(got[$0.1].start) }, quiet = pairs.map { p in stride(from: got[p.1].start - 0.12, through: got[p.1].start + 0.06, by: 0.005).map(rms).min()! }
    print(String(format: "moved to the quietest spot nearby: median off by %.0f ms, 95th %.0f ms; loudness at the cut %.4f before, %.4f after (speech average %.4f)", q[q.count / 2], q[Int(Double(q.count) * 0.95)], loud.reduce(0, +) / Float(loud.count), quiet.reduce(0, +) / Float(quiet.count), sqrt(samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count))))
}
