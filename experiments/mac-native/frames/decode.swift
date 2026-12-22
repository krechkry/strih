import AVFoundation
import VideoToolbox
let url = URL(fileURLWithPath: CommandLine.arguments[1])
let a = AVURLAsset(url: url)
let t = try await a.loadTracks(withMediaType: .video)[0]
let (sz, fps, f, d, rate, tf) = try await t.load(.naturalSize, .nominalFrameRate, .formatDescriptions, .timeRange, .estimatedDataRate, .preferredTransform)
print(url.lastPathComponent, sz, "fps", fps, "sec", d.duration.seconds, "Mbit/s", Int(rate / 1e6), "rot", tf.b)
let fd = f[0]; let st = CMFormatDescriptionGetMediaSubType(fd)
print("codec", String(format: "%c%c%c%c", (st >> 24) & 255, (st >> 16) & 255, (st >> 8) & 255, st & 255))
let e = CMFormatDescriptionGetExtensions(fd) as? [String: Any] ?? [:]
for k in e.keys.sorted() where k != "SampleDescriptionExtensionAtoms" { print(" ", k, e[k]!) }
if let atoms = e["SampleDescriptionExtensionAtoms"] as? [String: Any], let avcc = atoms["avcC"] as? Data { print("  avcC profile", avcc[1], "level", avcc[3]) }
print("audio", try await a.loadTracks(withMediaType: .audio).count, "meta", try await a.load(.metadata).count)
// decode speed through VideoToolbox, straight, one stream
func run(_ fmt: OSType?, _ name: String, streams: Int) async throws {
    let t0 = CFAbsoluteTimeGetCurrent(); 
    let n = try await withThrowingTaskGroup(of: Int.self) { g in
        for _ in 0..<streams { g.addTask {
            let a = AVURLAsset(url: url); let t = try await a.loadTracks(withMediaType: .video)[0]
            let r = try AVAssetReader(asset: a)
            r.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: 6, preferredTimescale: 600))
            let o = AVAssetReaderTrackOutput(track: t, outputSettings: fmt.map { [kCVPixelBufferPixelFormatTypeKey as String: $0, kCVPixelBufferMetalCompatibilityKey as String: true] } ?? [:])
            o.alwaysCopiesSampleData = false; r.add(o); r.startReading(); var n = 0
            while let s = o.copyNextSampleBuffer() { if CMSampleBufferGetImageBuffer(s) != nil { n += 1 } }
            if r.status == .failed { print("FAILED", r.error as Any) }
            return n } }
        return try await g.reduce(0, +)
    }
    let dt = CFAbsoluteTimeGetCurrent() - t0
    print(String(format: "decode %@ x%d: %d frames %.2f s = %.0f fps total, %.0f per stream", name, streams, n, dt, Double(n) / dt, Double(n) / dt / Double(streams)))
}
for s in [1, 3, 6] {
    try await run(kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange, "x422 10bit", streams: s)
    try await run(kCVPixelFormatType_32BGRA, "BGRA 8bit", streams: s)
}
// hardware?
var gen: AVAssetReader? = try AVAssetReader(asset: a)
var spec: [String: Any] = [kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder as String: true]
var sess: VTDecompressionSession?
let rc = VTDecompressionSessionCreate(allocator: nil, formatDescription: fd, decoderSpecification: spec as CFDictionary, imageBufferAttributes: nil, outputCallback: nil, decompressionSessionOut: &sess)
print("require hardware decoder:", rc == noErr ? "OK (hardware)" : "NOT AVAILABLE rc=\(rc)")
