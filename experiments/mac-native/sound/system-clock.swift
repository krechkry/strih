// THROWAWAY: is there a sound clock an own player can follow? Own mixed PCM -> AVSampleBufferAudioRenderer + synchronizer.
import AVFoundation
setvbuf(stdout, nil, _IOLBF, 0)
let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 2, interleaved: true)!
let ren = AVSampleBufferAudioRenderer(), sync = AVSampleBufferRenderSynchronizer(); ren.volume = 0; sync.addRenderer(ren); ren.audioTimePitchAlgorithm = .timeDomain
final class Feed: @unchecked Sendable { var at: Int64 = 0 }
let feed = Feed(); let q = DispatchQueue(label: "mix")
func block() -> CMSampleBuffer { let n = 1024; let b = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 1024)!; b.frameLength = 1024
    let p = b.floatChannelData![0]; for i in 0..<n * 2 { p[i] = Float(sin(Double(feed.at * 2 + Int64(i)) * 0.02)) * 0.1 }
    var sb: CMSampleBuffer!; var ti = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 48000), presentationTimeStamp: CMTime(value: feed.at, timescale: 48000), decodeTimeStamp: .invalid)
    CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil, formatDescription: fmt.formatDescription, sampleCount: n, sampleTimingEntryCount: 1, sampleTimingArray: &ti, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sb)
    CMSampleBufferSetDataBufferFromAudioBufferList(sb, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, bufferList: b.audioBufferList); feed.at += Int64(n); return sb }
func start(_ t: Double, _ rate: Float) async -> (Double, Double) {
    sync.rate = 0; ren.stopRequestingMediaData(); ren.flush(); feed.at = Int64(t * 48000)
    let a = CACurrentMediaTime(); ren.requestMediaDataWhenReady(on: q) { while ren.isReadyForMoreMediaData { ren.enqueue(block()) } }
    sync.setRate(rate, time: CMTime(seconds: t, preferredTimescale: 48000))
    while sync.currentTime().seconds <= t + 0.0005 { usleep(200) }
    let s = (CACurrentMediaTime() - a) * 1000
    let h0 = CACurrentMediaTime(), m0 = sync.currentTime().seconds; try? await Task.sleep(for: .seconds(6)); let h1 = CACurrentMediaTime(), m1 = sync.currentTime().seconds
    return (s, ((m1 - m0) / Double(rate) - (h1 - h0)) * 1000) }
for a in [AVAudioTimePitchAlgorithm.varispeed, .spectral, .timeDomain] { ren.audioTimePitchAlgorithm = a; for r: Float in [2, 4] { let (s, d) = await start(10, r); print(a.rawValue, String(format: "rate %.1f: clock starts after %.0f ms, off by %.1f ms after 6 s", r, s, d)) } }
var st: [Double] = []; for k in 0..<10 { sync.rate = 0; ren.stopRequestingMediaData(); ren.flush(); feed.at = Int64(k * 48000); let a = CACurrentMediaTime(); ren.requestMediaDataWhenReady(on: q) { while ren.isReadyForMoreMediaData { ren.enqueue(block()) } }; sync.setRate(1, time: CMTime(seconds: Double(k), preferredTimescale: 48000)); while sync.currentTime().seconds <= Double(k) + 0.0005 { usleep(200) }; st.append((CACurrentMediaTime() - a) * 1000); usleep(200_000) }
print("start and restart ms:", st.map { Int($0) })
