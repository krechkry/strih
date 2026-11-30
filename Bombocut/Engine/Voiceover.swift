import AVFoundation
import CoreMedia

/// Live voiceover (AUD-02): the mic recorded into an .m4a in the Media folder while the video plays.
///
/// Sync: every mic buffer carries the host time it was captured at. The first written sample's host time (minus
/// the input latency) is compared with the player's timebase (which AVPlayer keeps in step with what is seen and
/// heard, Bluetooth delay included), so the take knows the exact timeline time of its first sample. The mic starts
/// a moment before the picture; that pre-roll is skipped with the sound item's in point, not cut from the file.
final class VoiceoverRecorder {
    struct Take {
        let url: URL
        let duration: Double
        /// Host time (seconds, host clock) at which the first sample was heard by the mic.
        let firstHeard: Double
    }

    enum Failure: Error { case noInput, cantWrite }

    private let engine = AVAudioEngine()
    private let lock = NSLock()
    private var file: AVAudioFile?
    private var monoFormat: AVAudioFormat?
    private var writing = false
    private var frames: AVAudioFramePosition = 0
    private var firstHost: UInt64?
    private var inputLatency: Double = 0
    let url: URL
    /// Loudness of each buffer (0...1), delivered on the main queue.
    var onLevel: ((Float) -> Void)?
    /// The engine stopped by itself (route change, lost input): delivered on the main queue.
    var onBroken: (() -> Void)?
    private var configObserver: NSObjectProtocol?

    init() {
        Paths.ensure()
        url = Paths.mediaURL("voiceover-" + UUID().uuidString + ".m4a")
    }

    deinit {
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
    }

    /// Starts the mic (the session must already be .playAndRecord and active). Nothing is written until `arm()`.
    func start() throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw Failure.noInput }
        guard let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: format.sampleRate,
                                       channels: 1, interleaved: false) else { throw Failure.cantWrite }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 128_000,
        ]
        do {
            file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        } catch {
            throw Failure.cantWrite
        }
        monoFormat = mono
        inputLatency = AVAudioSession.sharedInstance().inputLatency
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, when in
            self?.received(buffer, when)
        }
        configObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange,
                                                                object: engine, queue: .main) { [weak self] _ in
            // only when the change really stopped the mic (it can also come while everything keeps running)
            guard let self, !self.engine.isRunning else { return }
            self.onBroken?()
        }
        engine.prepare()
        try engine.start()
    }

    /// From now on every buffer goes into the file.
    func arm() {
        lock.lock(); writing = true; lock.unlock()
    }

    /// Stops the mic and closes the file. nil when nothing was recorded.
    func finish() -> Take? {
        lock.lock()
        writing = false
        lock.unlock()
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        lock.lock()
        let n = frames, host = firstHost, rate = monoFormat?.sampleRate ?? 48_000
        file = nil   // closes it
        lock.unlock()
        guard n > 0, let host else { try? FileManager.default.removeItem(at: url); return nil }
        let heard = AVAudioTime.seconds(forHostTime: host) - inputLatency
        return Take(url: url, duration: Double(n) / rate, firstHeard: heard)
    }

    /// Stops and throws the recording away.
    func cancel() {
        _ = finish()
        try? FileManager.default.removeItem(at: url)
    }

    // the tap's thread (not the real-time IO thread, so writing / encoding here is fine)
    private func received(_ buffer: AVAudioPCMBuffer, _ when: AVAudioTime) {
        let level = Self.level(buffer)
        if let onLevel { DispatchQueue.main.async { onLevel(level) } }
        lock.lock()
        defer { lock.unlock() }
        guard writing, let file, let mono = monoFormat, buffer.frameLength > 0,
              let src = buffer.floatChannelData,
              let out = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: buffer.frameLength),
              let dst = out.floatChannelData else { return }
        // first channel only: a voice is mono, and a stereo mic would only double the file
        dst[0].update(from: src[0], count: Int(buffer.frameLength))
        out.frameLength = buffer.frameLength
        do {
            try file.write(from: out)
        } catch {
            return
        }
        if firstHost == nil {
            firstHost = when.isHostTimeValid ? when.hostTime : mach_absolute_time()
        }
        frames += AVAudioFramePosition(buffer.frameLength)
    }

    /// RMS of the first channel as 0...1 on a dB scale (-50 dB = 0), for the live waveform.
    static func level(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let d = buffer.floatChannelData, buffer.frameLength > 0 else { return 0 }
        let n = Int(buffer.frameLength)
        var sum: Float = 0
        for i in 0..<n { sum += d[0][i] * d[0][i] }
        let rms = (sum / Float(n)).squareRoot()
        let db = 20 * log10(max(rms, 1e-6))
        return max(0, min(1, (db + 50) / 50))
    }
}

/// Where a take goes on the timeline (pure math, tested).
enum VoiceoverTiming {
    /// `firstTimeline`: the timeline time of the take's first sample. `from`: where the picture started playing.
    /// The pre-roll before `from` is skipped with the in point; nothing reaches past the video's end.
    static func place(firstTimeline: Double, from: Double, takeLength: Double, projectDuration: Double)
        -> (start: Double, inPoint: Double, duration: Double)? {
        let start = max(0, max(from, firstTimeline))
        let inPoint = max(0, start - firstTimeline)
        let duration = min(takeLength - inPoint, projectDuration - start)
        guard duration >= 0.3 else { return nil }
        return (start, inPoint, duration)
    }

    /// The timeline time at host time `heard` (seconds), from one reading of the player's clock: at host `clock`
    /// the item was at `item`, moving at `rate`.
    static func timeline(atHost heard: Double, anchorItem item: Double, anchorClock clock: Double, rate: Double) -> Double {
        item + (heard - clock) * rate
    }
}

/// The audio session for recording, and back.
enum VoiceoverSession {
    /// Play the video and record at once; the speaker stays the loud one (not the earpiece). Always the iPhone's
    /// own mic (Krystof, inbox 2026-11-29): a Bluetooth speaker without a mic (JBL Go) was picked and the mic
    /// failed to start, and headphones switched to the low quality headset mode. Headphones and Bluetooth only
    /// play the video, in full quality (A2DP, no headset mode).
    static func activate() throws {
        open = true
        let s = AVAudioSession.sharedInstance()
        try s.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothA2DP])
        try s.setActive(true)
        useBuiltInMic()
    }

    /// The iPhone's microphone, whatever else is plugged in or connected.
    static func useBuiltInMic() {
        let s = AVAudioSession.sharedInstance()
        guard let mic = (s.availableInputs ?? []).first(where: { $0.portType == .builtInMic }) else { return }
        try? s.setPreferredInput(mic)
    }

    /// The voiceover mode is open (the session records): the Helper then neither listens nor touches the session.
    private(set) static var open = false

    /// The editor's normal playback session again.
    static func deactivate() {
        open = false
        AudioMix.apply()
    }

    /// Headphones or a Bluetooth / USB output: the video's sound can play without leaking into the mic.
    static var headphones: Bool {
        let wired: Set<AVAudioSession.Port> = [.headphones, .bluetoothA2DP, .bluetoothHFP, .bluetoothLE, .usbAudio]
        return AVAudioSession.sharedInstance().currentRoute.outputs.contains { wired.contains($0.portType) }
    }

    /// Microphones to pick from (iPhone, AirPods, a USB / Lightning mic…).
    static var inputs: [AVAudioSessionPortDescription] {
        AVAudioSession.sharedInstance().availableInputs ?? []
    }

    static var currentInput: String? {
        AVAudioSession.sharedInstance().currentRoute.inputs.first?.uid
    }

    /// Asks once; true when the mic may be used.
    static func permission() async -> Bool {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return true
        case .denied: return false
        default: return await AVAudioApplication.requestRecordPermission()
        }
    }

    /// The player's clock at one moment: (item seconds, host clock seconds, rate). nil while it isn't moving.
    /// The two clocks are read right after each other (microseconds apart).
    static func anchor(_ item: AVPlayerItem?) -> (item: Double, clock: Double, rate: Double)? {
        guard let tb = item?.timebase else { return nil }
        let rate = CMTimebaseGetRate(tb)
        let itemTime = CMTimebaseGetTime(tb)
        let clockTime = CMClockGetTime(CMClockGetHostTimeClock())
        guard rate > 0.01, itemTime.isNumeric, clockTime.isNumeric else { return nil }
        return (itemTime.seconds, clockTime.seconds, rate)
    }
}
