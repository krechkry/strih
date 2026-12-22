// THROWAWAY: own mixer pulled by the sound card. Speed is done in the mixer, the card always runs at 1x. Muted.
import AVFoundation
setvbuf(stdout, nil, _IOLBF, 0)
final class Mix: @unchecked Sendable { var playing = false, rate = 1.0, pos = 0.0, askedAt = 0.0, firstAt = 0.0, host = 0.0, late = 0, last = 0.0, worst = 0.0, gaps = 0, snap = (0.0, 0.0); let lock = NSLock() }
let m = Mix(); let eng = AVAudioEngine(); let sr = eng.outputNode.outputFormat(forBus: 0).sampleRate
var tb = mach_timebase_info(); mach_timebase_info(&tb); func sec(_ h: UInt64) -> Double { Double(h) * Double(tb.numer) / Double(tb.denom) / 1e9 }
let tone = (0..<Int(sr * 30)).map { Float(sin(Double($0) * 0.03)) * 0.1 }
let node = AVAudioSourceNode(format: AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2)!) { _, ts, n, abl in
    let t0 = CACurrentMediaTime(); let l = UnsafeMutableAudioBufferListPointer(abl)
    let h = sec(ts.pointee.mHostTime); if m.last > 0, abs(h - m.last) > 0.002 { m.gaps += 1 }; m.last = h + Double(n) / sr
    if m.playing { if m.firstAt == 0 { m.firstAt = sec(ts.pointee.mHostTime) }
        for c in l { let p = c.mData!.assumingMemoryBound(to: Float.self); for i in 0..<Int(n) { p[i] = 0; for tr in 0..<16 { p[i] += tone[Int(m.pos + Double(i) * m.rate + Double(tr * 999)) % tone.count] } } }
        m.pos += Double(n) * m.rate; m.host = h + Double(n) / sr; m.lock.lock(); m.snap = (m.host, m.pos); m.lock.unlock() } else { for c in l { memset(c.mData!, 0, Int(c.mDataByteSize)) } }
    m.worst = max(m.worst, CACurrentMediaTime() - t0); return noErr }
eng.attach(node); eng.connect(node, to: eng.mainMixerNode, format: nil); eng.mainMixerNode.outputVolume = 0; try eng.start(); usleep(500_000)
print("card \(Int(sr)) Hz, output latency \(Int(eng.outputNode.presentationLatency * 1000)) ms")
for (r, len) in [(1.0, 2), (1.0, 8), (1.0, 30), (2.0, 30)] { var starts: [Double] = []
    for _ in 0..<20 { m.playing = false; usleep(40_000 + UInt32.random(in: 0...20_000)); m.pos = sr * 1000; m.rate = r; m.firstAt = 0; let a = CACurrentMediaTime(); m.playing = true; while m.firstAt == 0 { usleep(100) }; starts.append((m.firstAt - a) * 1000) }
    usleep(200_000); m.gaps = 0; m.lock.lock(); let (h0, p0) = m.snap; m.lock.unlock(); sleep(UInt32(len)); m.lock.lock(); let (h1, p1) = m.snap; m.lock.unlock(); let g = m.gaps; starts.sort()
    print("\(len) s: " + String(format: "speed %.1f: start median %.0f ms, worst %.0f ms; clock off by %.2f ms, card skipped %d times", r, starts[10], starts[19], ((p1 - p0) / sr / r - (h1 - h0)) * 1000, g)) }
print(String(format: "mixing 16 tracks: worst block %.2f ms", m.worst * 1000))
