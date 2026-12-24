import AVFoundation
import CoreAudio
import CoreMedia

// The Mac's way of recording a voice while the video plays. (The iPhone's, Engine/Voiceover.swift, stands on its audio
// session, which the Mac doesn't have.) Where a take goes on the timeline is counted by the same VoiceoverTiming.

/// Something that gives sound as it comes: a microphone, or one made up for tests.
protocol VoiceSource: AnyObject {
    /// A piece of sound and when its first sample was heard, in seconds of the Mac's own clock. On any thread, in order.
    var heard: ((AVAudioPCMBuffer, Double) -> Void)? { get set }
    /// It stopped by itself (unplugged).
    var lost: (() -> Void)? { get set }
    func start() throws
    func stop()
}

/// One microphone. A capture session and not the audio engine: any of them can be picked without changing the one the
/// whole Mac uses, and every piece of sound says when it was heard.
final class Microphone: NSObject, VoiceSource, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    struct Known: Hashable, Identifiable { var id: String, name: String, wireless = false }

    static var all: [Known] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified).devices.map { d in
            Known(id: d.uniqueID, name: d.localizedName, wireless: [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE].contains(UInt32(bitPattern: d.transportType)))
        }
    }
    /// The one the Mac itself uses.
    static var usual: String? { AVCaptureDevice.default(for: .audio)?.uniqueID }

    var heard: ((AVAudioPCMBuffer, Double) -> Void)?
    var lost: (() -> Void)?
    private let device: AVCaptureDevice, session = AVCaptureSession(), queue = DispatchQueue(label: "bombocut.voice", qos: .userInteractive)
    private var watching: [NSObjectProtocol] = []

    init?(_ id: String) {
        guard let d = AVCaptureDevice(uniqueID: id) else { return nil }
        device = d
        super.init()
    }

    func start() throws {
        let input = try AVCaptureDeviceInput(device: device), output = AVCaptureAudioDataOutput()
        // (48 kHz from all of them: a studio card may run at 192, and AAC can't take that)
        output.audioSettings = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVLinearPCMIsFloatKey: true, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsNonInterleaved: true, AVLinearPCMIsBigEndianKey: false]
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddInput(input), session.canAddOutput(output) else { throw VoiceInput.Failure.noInput }
        session.addInput(input)
        session.addOutput(output)
        let nc = NotificationCenter.default, id = device.uniqueID
        watching = [
            nc.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification, object: nil, queue: nil) { [weak self] n in if (n.object as? AVCaptureDevice)?.uniqueID == id { self?.lost?() } },
            nc.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil) { [weak self] _ in self?.lost?() },
        ]
        session.startRunning()
        guard session.isRunning else { throw VoiceInput.Failure.noInput }
    }

    func stop() {
        for o in watching { NotificationCenter.default.removeObserver(o) }
        watching = []
        session.stopRunning()
        // (what was heard and is still on its way is handed over first)
        queue.sync {}
    }

    func captureOutput(_ o: AVCaptureOutput, didOutput s: CMSampleBuffer, from c: AVCaptureConnection) {
        let n = CMSampleBufferGetNumSamples(s), at = CMSampleBufferGetPresentationTimeStamp(s)
        guard n > 0, let f = CMSampleBufferGetFormatDescription(s), at.isNumeric else { return }
        let format = AVAudioFormat(cmAudioFormatDescription: f)
        guard let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n)) else { return }
        b.frameLength = AVAudioFrameCount(n)
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(s, at: 0, frameCount: Int32(n), into: b.mutableAudioBufferList) == noErr else { return }
        let host = session.synchronizationClock.map { CMSyncConvertTime(at, from: $0, to: CMClockGetHostTimeClock()) } ?? at
        heard?(b, host.seconds)
    }
}

/// The voice as it is heard: how loud it is all the time, and a file of it from `arm()` to `finish()`.
final class VoiceInput: @unchecked Sendable {
    enum Failure: Error { case noInput, cantWrite }
    struct Take {
        let url: URL, duration: Double
        /// When its first sample was heard, in seconds of the Mac's own clock.
        let firstHeard: Double
        /// The loudest sample, 1 is as loud as it can be.
        let peak: Float
    }

    private let source: VoiceSource, lock = NSLock()
    private var file: AVAudioFile?, url: URL?, writing = false, failed = false
    private var frames: AVAudioFramePosition = 0, rate = 48_000.0, first: Double?, peak: Float = 0
    /// How much of every channel goes into the voice, and how loud each of them has been so far.
    private var mix: [Float] = [], loud: [Float] = []
    /// How loud it is (0 to 1 as on the iPhone's meter) and the loudest sample, on the main thread.
    var onLevel: (@MainActor (Float, Float) -> Void)?
    var onLost: (@MainActor () -> Void)?

    init(_ source: VoiceSource) {
        self.source = source
        source.heard = { [weak self] b, t in self?.take(b, t) }
        source.lost = { [weak self] in DispatchQueue.main.async { MainActor.assumeIsolated { self?.onLost?() } } }
    }
    func start() throws { try source.start() }
    func stop() { source.stop(); if let u = close()?.url { try? FileManager.default.removeItem(at: u) } }

    /// From now on it goes into a file. (It begins a moment before the picture does, that moment is skipped later.)
    func arm() {
        lock.withLock {
            Paths.ensure()
            // (kept apart by its name: the mix knows a voice by it, as on the iPhone)
            (file, url, writing, failed) = (nil, Paths.mediaURL("voiceover-" + UUID().uuidString + ".m4a"), true, false)
            (frames, first, peak) = (0, nil, 0)
            mix = Self.weights(loud)
        }
    }
    /// The file is closed. nil: nothing was heard.
    func finish() throws -> Take? {
        // (sound comes in pieces: the last one is still on its way)
        let broken = lock.withLock { failed }, t = close()
        if broken { if let t { try? FileManager.default.removeItem(at: t.url) }; throw Failure.cantWrite }
        return t
    }
    func cancel() { if let t = close() { try? FileManager.default.removeItem(at: t.url) } }

    private func close() -> Take? {
        lock.withLock {
            guard writing else { return nil }
            writing = false
            file = nil   // closes it
            guard let url else { return nil }
            guard frames > 0, let first else { try? FileManager.default.removeItem(at: url); return nil }
            return Take(url: url, duration: Double(frames) / rate, firstHeard: first, peak: peak)
        }
    }

    /// A sound card gives all its sockets at once and the voice comes from one of them: the channels that are as loud as
    /// the loudest one make the voice, the silent ones would only make it quieter. Nobody has spoken yet: all of them.
    static func weights(_ loud: [Float]) -> [Float] {
        guard let top = loud.max(), loud.count > 1 else { return loud.map { _ in 1 } }
        let on: [Bool] = top < 0.004 ? loud.map { _ in true } : loud.map { $0 > top * 0.25 }
        let share = 1 / Float(on.filter { $0 }.count)
        return on.map { $0 ? share : 0 }
    }

    /// AAC takes only so many bits for how fine the sound is. A headset over Bluetooth is a quarter of a real microphone.
    static func settings(_ rate: Double) -> [String: Any] {
        var all: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1]
        if rate > 48_000 { all[AVFormatIDKey] = kAudioFormatAppleLossless; return all }   // (AAC ends there)
        all[AVEncoderBitRateKey] = rate >= 44_000 ? 128_000 : rate >= 32_000 ? 96_000 : rate >= 22_000 ? 64_000 : rate >= 16_000 ? 48_000 : 24_000
        return all
    }

    private func take(_ b: AVAudioPCMBuffer, _ at: Double) {
        guard let src = b.floatChannelData, b.frameLength > 0 else { return }
        let n = Int(b.frameLength), channels = Int(b.format.channelCount), step = b.stride
        var tops: [Float] = [], squares: Float = 0
        for c in 0..<channels {
            var top: Float = 0, sum: Float = 0
            let p = src[c]
            for i in 0..<n { let v = p[i * step]; top = max(top, abs(v)); sum += v * v }
            tops.append(top)
            squares = max(squares, sum / Float(n))
        }
        let db = 20 * log10(max(squares.squareRoot(), 1e-6)), level = max(0, min(1, (db + 50) / 50)), top = tops.max() ?? 0
        DispatchQueue.main.async { MainActor.assumeIsolated { self.onLevel?(level, top) } }
        lock.lock()
        defer { lock.unlock() }
        if loud.count != channels { loud = tops; if writing, frames == 0 { mix = Self.weights(tops) } } else { for c in 0..<channels { loud[c] = max(loud[c] * 0.995, tops[c]) } }
        guard writing, !failed, let url, let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: b.format.sampleRate, channels: 1, interleaved: false),
              let out = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: b.frameLength), let dst = out.floatChannelData?[0] else { return }
        // (another microphone took over in the middle: what is written stays, the rest would play at another speed)
        if frames > 0, b.format.sampleRate != rate { return }
        if mix.count != channels { mix = Self.weights(loud) }
        for i in 0..<n { dst[i] = 0 }
        for c in 0..<channels where mix[c] > 0 { let p = src[c], w = mix[c]; for i in 0..<n { dst[i] += p[i * step] * w } }
        out.frameLength = b.frameLength
        do {
            if file == nil { file = try AVAudioFile(forWriting: url, settings: Self.settings(mono.sampleRate), commonFormat: .pcmFormatFloat32, interleaved: false) }
            try file!.write(from: out)
        } catch { failed = true; return }
        if first == nil { (first, rate) = (at, mono.sampleRate) }
        for i in 0..<n { peak = max(peak, abs(dst[i])) }
        frames += AVAudioFramePosition(n)
    }
}

/// What the sound of the Mac goes to.
enum SoundOut {
    /// Headphones, so the video can play without coming back through the microphone. As on the iPhone a USB or a
    /// Bluetooth one counts too.
    static var headphones: Bool {
        guard let d: AudioDeviceID = get(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice), let kind: UInt32 = get(d, kAudioDevicePropertyTransportType) else { return false }
        if [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE, kAudioDeviceTransportTypeUSB].contains(kind) { return true }
        // (the socket for headphones is the same device as the speakers, only its source says which)
        guard kind == kAudioDeviceTransportTypeBuiltIn, let from: UInt32 = get(d, kAudioDevicePropertyDataSource, kAudioDevicePropertyScopeOutput) else { return false }
        return from == 0x6864_706E   // 'hdpn'
    }
    private static func get<T: BinaryInteger>(_ o: AudioObjectID, _ what: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> T? {
        var a = AudioObjectPropertyAddress(mSelector: what, mScope: scope, mElement: kAudioObjectPropertyElementMain), v = T.zero, size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(o, &a, 0, nil, &size, &v) == noErr ? v : nil
    }
}

extension VoiceoverTiming {
    /// The player's clock at one moment. nil while it isn't moving.
    static func anchor(_ i: AVPlayerItem?) -> (item: Double, clock: Double, rate: Double)? {
        guard let tb = i?.timebase else { return nil }
        let rate = CMTimebaseGetRate(tb), t = CMTimebaseGetTime(tb), now = CMClockGetTime(CMClockGetHostTimeClock())
        return rate > 0.01 && t.isNumeric && now.isNumeric ? (t.seconds, now.seconds, rate) : nil
    }
}
