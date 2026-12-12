import AVFoundation
import Foundation
import Combine
import SwiftUI
import os
@preconcurrency import FluidAudio

/// The speech model: Parakeet Ultra (a more accurate re-training of NVIDIA Parakeet TDT v3; 25 European languages incl. Czech, Slovak, English) via FluidAudio.
/// It times every word piece itself, loads in seconds and transcribes many times faster than real time.
enum SpeechModel: String, CaseIterable {
    case parakeet = "parakeet-ultra"

    static let version: AsrModelVersion = .ultra

    var title: String { loc("Automatic Captions") }
    var sizeLabel: String { loc("about 650 MB") }

    static func needed(for languages: Set<String>) -> SpeechModel { .parakeet }
    @MainActor static func needed(forLanguage l: String, accurate: Bool = true) -> SpeechModel { .parakeet }

    var folder: URL { AsrModels.defaultCacheDirectory(for: Self.version) }
}

enum Prefs {
    /// Caption languages picked on first launch.
    static var languages: Set<String> {
        get { Set((UserDefaults.standard.string(forKey: "captionLanguages") ?? CaptionLanguage.suggested).split(separator: ",").map(String.init)) }
        set { UserDefaults.standard.set(newValue.sorted().joined(separator: ","), forKey: "captionLanguages") }
    }
}

/// Downloads and tracks the speech model (Application Support, excluded from iCloud backup).
@MainActor
final class SpeechModels: ObservableObject {
    static let shared = SpeechModels()

    enum State: Equatable {
        case missing
        case downloading(Double)
        case paused(Double)
        case ready(URL)
        case failed(String)
    }

    @Published private(set) var states: [SpeechModel: State] = [:]
    /// No network right now: the download picks up by itself once it's back.
    @Published private(set) var waitingForNetwork = false
    private var watch: AnyCancellable?

    /// Where the old Whisper models lived (removed: Parakeet replaced them).
    static let base: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("FluidAudio", isDirectory: true)

    init() {
        refresh()
        // free the space taken by the earlier Whisper models
        let old = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SpeechModels", isDirectory: true)
        if FileManager.default.fileExists(atPath: old.path) {
            Task.detached(priority: .background) { try? FileManager.default.removeItem(at: old) }
        }
        // the download's progress, pause and trouble show up as this model's state
        let d = ModelDownload.shared
        watch = d.$phase.combineLatest(d.$fraction).receive(on: RunLoop.main).sink { [weak self] phase, f in
            self?.follow(phase, f)
        }
    }

    private func follow(_ phase: ModelDownload.Phase, _ f: Double) {
        let m = SpeechModel.parakeet
        waitingForNetwork = phase == .waitingForNetwork
        switch phase {
        case .idle:
            if case .ready = state(m) { return }
            states[m] = Self.complete(m) ? .ready(m.folder) : .missing
        case .listing, .running, .waitingForNetwork, .finishing: states[m] = .downloading(f)
        case .paused: states[m] = .paused(f)
        case .done: states[m] = .ready(m.folder)
        case .failed(let e): states[m] = .failed(e)
        }
    }

    private func refresh() {
        for m in SpeechModel.allCases {
            states[m] = Self.complete(m) ? .ready(m.folder) : .missing
        }
    }

    /// The whole model is on the phone: its files are there and no download of it is unfinished.
    /// (A download the app was closed in the middle of shows as paused or downloading once it picks up.)
    static func complete(_ m: SpeechModel) -> Bool {
        !ModelDownload.unfinished && AsrModels.modelsExist(at: m.folder, version: SpeechModel.version)
    }

    func state(_ m: SpeechModel) -> State { states[m] ?? .missing }

    func isReady(_ m: SpeechModel) -> Bool {
        if case .ready = state(m) { return true }
        return false
    }

    /// Downloading or paused part way: the folder is a download in progress, not leftovers.
    func inProgress(_ m: SpeechModel) -> Bool {
        switch state(m) {
        case .downloading, .paused: return true
        default: return false
        }
    }

    @discardableResult
    func ensure(_ m: SpeechModel) async throws -> URL {
        if case .ready(let url) = state(m) { return url }
        try await ModelDownload.shared.run()
        var base = Self.base
        var v = URLResourceValues()
        v.isExcludedFromBackup = true
        try? base.setResourceValues(v)
        states[m] = .ready(m.folder)
        SpeechEngine.warm(m.folder)
        return m.folder
    }

    func startDownload(_ m: SpeechModel) {
        if case .paused = state(m) { ModelDownload.shared.resume(); return }
        Task { try? await ensure(m) }
    }

    func pause(_ m: SpeechModel) { ModelDownload.shared.pause() }
    func resume(_ m: SpeechModel) { ModelDownload.shared.resume() }

    func delete(_ m: SpeechModel) {
        ModelDownload.shared.discard()
        try? FileManager.default.removeItem(at: m.folder)
        states[m] = .missing
    }
}

/// Turns the timeline's audio into timed words.
enum Transcriber {
    enum Phase: Equatable {
        case downloading(Double)
        case preparingAudio
        case loadingModel
        case listening(Double)
    }

    @MainActor
    /// `range`: listen to just this stretch of the timeline (one caption line heard again); word times stay
    /// timeline seconds.
    /// `raw`: the words as the model wrote them (no name or spelling fixes), for matching sounds.
    static func run(project: Project, language: String, names: String, accurate: Bool = false,
                    range: ClosedRange<Double>? = nil, raw: Bool = false,
                    phase: @escaping @MainActor (Phase) -> Void) async throws -> [CaptionWord] {
        let model = SpeechModel.parakeet
        let models = SpeechModels.shared
        if !models.isReady(model) {
            phase(.downloading(0))
            let watcher = Task { @MainActor in
                while !Task.isCancelled {
                    switch models.state(model) {
                    case .downloading(let f), .paused(let f): phase(.downloading(f))
                    default: break
                    }
                    try? await Task.sleep(for: .milliseconds(300))
                }
            }
            defer { watcher.cancel() }
            try await models.ensure(model)
        }

        phase(.preparingAudio)
        // a stretch of the timeline (one clip, one line): silence around it, so a clip of half a second is still
        // long enough for the model (it needs a second at least) and a word right at the start isn't cut short
        let pad = range == nil ? 0 : Self.rangePad
        let audio = try await exportAudio(project, range: range, pad: pad)
        defer { try? FileManager.default.removeItem(at: audio) }

        phase(.loadingModel)
        // room for the model first (filmstrip frames come back from disk), or a clear message instead of a crash
        try await SpeechMemory.makeRoom(loaded: await SpeechEngine.shared.isLoaded)
        if !(await SpeechEngine.shared.isLoaded) { SpeechEngine.warm(model.folder) }
        while SpeechStatus.shared.warming {
            try await Task.sleep(for: .milliseconds(200))
        }
        if !(await SpeechEngine.shared.isLoaded), let e = SpeechStatus.shared.error { throw CompositionBuilder.err(e) }
        phase(.listening(0.1))
        let duration = (try? await AVURLAsset(url: audio).load(.duration).seconds) ?? 0
        SpeechMemory.listening(true)
        defer {
            SpeechMemory.listening(false)
            // small phones: the model leaves memory again, the editor needs it more (it loads again in seconds)
            if SpeechMemory.smallPhone { Task { await SpeechEngine.shared.unload() } }
        }
        var words = try await SpeechMemory.guarded {
            try await SpeechEngine.shared.transcribe(audio, duration: duration, language: language)
        }
        SpeechMemory.closedLastTime = false
        if let range {
            let shift = range.lowerBound - pad
            words = words.map { w in var q = w; q.start += shift; q.end += shift; return q }
            // nothing is heard outside the stretch: a word stamped a little early or late is pulled inside it
            words = CaptionFit.words(words, into: [range])
        }
        if raw { return words }
        let typed = names.split(whereSeparator: { " ,;\n".contains($0) }).map(String.init)
        words = SpellCheck.applyNames(words, typed)
        // Polish / Slovak spellings back to Czech first, then the usual second look at unsure words
        if language == "cs" { words = SpellCheck.czech(words, keep: Set(typed.map { $0.lowercased() })) }
        // Czech: no dictionary swap, it turned spoken Czech into the written kind ("takovej" -> "takový");
        // captions keep the words the way they were said
        if language != "cs" { words = SpellCheck.fix(words, language: language, keep: Set(typed.map { $0.lowercased() })) }
        return words
    }

    /// The project as the speech model should hear it. Robo songs never (they are only for cutting to, and
    /// 8-bit music is not speech). `only`: listening to these clips; the other clips are silent, and so is the
    /// sound lane, except sounds under a picked clip that has no sound of its own: that is the clip's voice
    /// taken out onto the lane (Sound from video) or a voiceover on top of it.
    static func heard(_ project: Project, only: Set<UUID>? = nil) -> Project {
        var p = project
        p.audio.removeAll { $0.isRobo }
        guard let only else { return p }
        let starts = p.clipStarts
        var silent: [ClosedRange<Double>] = []
        for i in p.clips.indices {
            if !only.contains(p.clips[i].id) {
                p.clips[i].volume = 0
            } else if p.clips[i].isOff || p.clips[i].volume <= 0.001 {
                silent.append(starts[i]...(starts[i] + p.clips[i].duration))
            }
        }
        p.audio.removeAll { a in
            a.isOff || !silent.contains { min($0.upperBound, a.end) - max($0.lowerBound, a.start) > 0.05 }
        }
        return p
    }

    /// Mixes the timeline's audio (trims, speed, volume included) into a temporary 16 kHz mono wav, the way the
    /// speech model hears it. Read with AVAssetReader, not AVAssetExportSession: an export session waits in a
    /// queue behind any other export the app runs (the playback copies of 4K clips are made in the background
    /// right after a project opens), so on the first captions of a project "Reading the audio" could sit there
    /// for minutes and looked stuck. The reader starts at once, stops when the captions are cancelled, and gives
    /// up with a message after a time limit.
    /// Silence before and after a stretch of the timeline read on its own (seconds).
    nonisolated static let rangePad: Double = 1.0

    static func exportAudio(_ project: Project, range: ClosedRange<Double>? = nil, pad: Double = 0) async throws -> URL {
        let built = try await CompositionBuilder.build(project: heard(project), renderSize: CGSize(width: 16, height: 16), fps: 30, tracks: false)
        // nothing to hear (a muted clip, its sound left out): say what is going on instead of an empty file
        let tracks = (try? await built.composition.loadTracks(withMediaType: .audio)) ?? []
        guard !tracks.isEmpty else { throw CompositionBuilder.err("There is no sound to listen to: the clips here are muted.") }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("captions-\(UUID().uuidString).wav")
        let reader: AVAssetReader
        do { reader = try AVAssetReader(asset: built.composition) } catch { throw CompositionBuilder.err("Could not read the audio.") }
        if let range {
            reader.timeRange = CMTimeRange(start: CMTime(seconds: range.lowerBound, preferredTimescale: 600),
                                           end: CMTime(seconds: range.upperBound, preferredTimescale: 600))
        }
        let out = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: monoSettings)
        out.audioMix = built.audioMix
        out.audioTimePitchAlgorithm = .spectral
        guard reader.canAdd(out) else { throw CompositionBuilder.err("Could not read the audio.") }
        reader.add(out)
        let length = range.map { $0.upperBound - $0.lowerBound } ?? project.duration
        let read = Task.detached(priority: .userInitiated) { () throws -> URL in
            try readMono(reader, out, to: url, pad: pad)
        }
        // stopping has to reach the reader itself: a reader waiting inside copyNextSampleBuffer never sees its
        // task cancelled, so "Reading the audio" could hang for good; cancelReading makes it return at once
        nonisolated(unsafe) let stopper = reader
        let stop: @Sendable () -> Void = { stopper.cancelReading(); read.cancel() }
        // the reader runs many times faster than real time; far past that, something is wrong: stop with a message
        let limit = readLimit(seconds: length)
        let watchdog = Task.detached {
            try? await Task.sleep(for: .seconds(limit))
            if !Task.isCancelled { stop() }
        }
        defer { watchdog.cancel() }
        do {
            return try await withTaskCancellationHandler {
                try await read.value
            } onCancel: { stop() }
        } catch {
            try? FileManager.default.removeItem(at: url)
            if Task.isCancelled { throw CancellationError() }
            if error is CancellationError { throw CompositionBuilder.err("Reading the audio took too long. Try again.") }
            throw error
        }
    }

    /// How long reading the audio may take before it counts as stuck: half a minute plus half the length.
    nonisolated static func readLimit(seconds: Double) -> Double { 30 + max(0, seconds) * 0.5 }

    /// 16 kHz mono float, what the speech model listens to.
    nonisolated static let monoSettings: [String: Any] = [
        AVFormatIDKey: kAudioFormatLinearPCM,
        AVSampleRateKey: 16_000,
        AVNumberOfChannelsKey: 1,
        AVLinearPCMBitDepthKey: 32,
        AVLinearPCMIsFloatKey: true,
        AVLinearPCMIsBigEndianKey: false,
        AVLinearPCMIsNonInterleaved: false,
    ]

    /// Reads all of `out` into a 16-bit wav at `url`, with `pad` seconds of silence before and after.
    /// Stops (CancellationError) when its task is cancelled.
    nonisolated private static func readMono(_ reader: AVAssetReader, _ out: AVAssetReaderOutput, to url: URL,
                                             pad: Double = 0) throws -> URL {
        guard reader.startReading() else { throw CompositionBuilder.err("Could not read the audio.") }
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false) else {
            reader.cancelReading()
            throw CompositionBuilder.err("Could not read the audio.")
        }
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
        ], commonFormat: .pcmFormatFloat32, interleaved: false)
        let silence = AVAudioFrameCount(max(0, pad) * 16_000)
        func writeSilence() throws {
            guard silence > 0, let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: silence) else { return }
            buf.frameLength = silence   // a new buffer is all zeros
            if let dst = buf.floatChannelData?[0] { dst.update(repeating: 0, count: Int(silence)) }
            try file.write(from: buf)
        }
        try writeSilence()
        while let sb = out.copyNextSampleBuffer() {
            if Task.isCancelled { reader.cancelReading(); throw CancellationError() }
            guard let block = CMSampleBufferGetDataBuffer(sb) else { continue }
            let n = CMBlockBufferGetDataLength(block) / MemoryLayout<Float>.size
            guard n > 0, let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n)),
                  let dst = buf.floatChannelData?[0] else { continue }
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: n * MemoryLayout<Float>.size, destination: dst)
            buf.frameLength = AVAudioFrameCount(n)
            try file.write(from: buf)
        }
        if Task.isCancelled || reader.status == .cancelled { throw CancellationError() }
        guard reader.status == .completed else {
            throw reader.error ?? CompositionBuilder.err("Could not read the audio.")
        }
        try writeSilence()
        return url
    }

    /// Word pieces -> words. A piece starting with a space (or SentencePiece's "▁") begins a new word;
    /// punctuation pieces stick to the word before. Times come straight from the model.
    static func words(from tokens: [TokenTiming], duration: Double) -> [CaptionWord] {
        var out: [CaptionWord] = []
        var conf: [Double] = []
        let limit = duration > 0 ? duration : .greatestFiniteMagnitude
        // a space can come as a piece of its own (the model does it before numbers): the next piece starts a word
        var spaced = false
        for t in tokens {
            var piece = t.token.replacingOccurrences(of: "▁", with: " ")
            var startsWord = piece.hasPrefix(" ") || out.isEmpty || spaced
            piece = piece.trimmingCharacters(in: .whitespaces)
            if piece.isEmpty { spaced = spaced || !t.token.isEmpty; continue }
            spaced = false
            // a number right after a word is its own word ("necelých 10", never "necelých10"); "MP3" stays whole
            if !startsWord, piece.first?.isNumber == true, let prev = out.last?.text,
               prev.count >= 3, prev.last?.isLowercase == true {
                startsWord = true
            }
            let s = min(max(t.startTime, 0), limit), e = min(max(t.endTime, t.startTime), limit)
            let punct = piece.allSatisfy { ".,!?…;:\"'«»„“”()-–".contains($0) }
            if startsWord && !(punct && !out.isEmpty) {
                out.append(CaptionWord(text: piece, start: s, end: max(e, s + 0.04), confidence: Double(t.confidence)))
                conf.append(Double(t.confidence))
            } else if let i = out.indices.last {
                out[i].text += piece
                if !punct { out[i].end = max(out[i].end, e) }
                conf[i] = min(conf[i], Double(t.confidence))
                out[i].confidence = conf[i]
            }
        }
        // never overlapping, never past the end
        for i in out.indices.dropLast() where out[i].end > out[i + 1].start {
            out[i].end = max(out[i].start + 0.02, out[i + 1].start)
        }
        return out
    }
}

/// Keeps the speech model loaded between caption runs and warms it up in the background
/// when the app opens, so "Generate" starts right away.
actor SpeechEngine {
    static let shared = SpeechEngine()
    private var asr: AsrManager?
    private var loading: Task<AsrManager, Error>?

    var isLoaded: Bool { asr != nil }

    /// How many windows of a long recording (over 15 s) the model reads at once. FluidAudio's default is 4, each
    /// with its own encoder working memory on top of the shared model: fine on 8 GB iPhones, but a 4 GB one
    /// (iPhone 13) ran out of memory and iOS closed the app on captions for videos over about 20 s. Below 6.5 GiB
    /// of memory it reads one window at a time: slower, the same captions.
    nonisolated static func chunkWorkers(memory: UInt64 = ProcessInfo.processInfo.physicalMemory) -> Int {
        SpeechMemory.isSmall(memory) ? 1 : 4
    }

    nonisolated static var config: ASRConfig { ASRConfig(parallelChunkConcurrency: chunkWorkers()) }

    func manager(_ folder: URL, progress: ProgressHandler? = nil) async throws -> AsrManager {
        if let asr { return asr }
        if let loading { return try await loading.value }
        let t = Task<AsrManager, Error> {
            let models = try await AsrModels.load(from: folder, version: SpeechModel.version, progressHandler: progress)
            let m = AsrManager(config: SpeechEngine.config)
            try await m.loadModels(models)
            return m
        }
        loading = t
        do {
            let m = try await t.value
            asr = m
            loading = nil
            return m
        } catch {
            loading = nil
            throw error
        }
    }

    func transcribe(_ audio: URL, duration: Double, language: String? = nil) async throws -> [CaptionWord] {
        let m = try await manager(SpeechModel.parakeet.folder)
        var state = TdtDecoderState.make(decoderLayers: await m.decoderLayerCount)
        // the language hint keeps the decoder in the right alphabet (no Cyrillic in Czech, no Latin in
        // Ukrainian, ...); Parakeet has no stronger "speak only this language" switch
        let hint = language.flatMap { Language(rawValue: $0) }
        let r = try await m.transcribe(audio, decoderState: &state, language: hint)
        return Transcriber.words(from: r.tokenTimings ?? [], duration: duration)
    }

    func unload() {
        asr = nil
    }

    func reset() {
        loading = nil
        asr = nil
    }

    /// Set while the model loads, cleared when the load ends (well or with an error). Still set at launch means
    /// the app died while loading it: that launch skips the warm-up, so a broken model can never stop BOMBOCUT
    /// from opening (it then loads when captions are generated).
    /// (A file, not a setting: settings reach the disk a little later, and a crash would lose it.)
    private static let loadingMark = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("voice-model-loading")

    private static func markLoading(_ on: Bool) {
        if on {
            try? FileManager.default.createDirectory(at: loadingMark.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: loadingMark.path, contents: Data())
        } else {
            try? FileManager.default.removeItem(at: loadingMark)
        }
    }

    /// Called at launch: loads the model if it is on the phone. Not on 4 to 6 GB phones: there the model would
    /// sit in memory the whole time next to the editor (iPhone XS, big project: iOS closed the app); it loads when
    /// captions are made instead.
    @MainActor
    static func warmUp() {
        // the app was closed while captions were being made: say so in the captions panel, and don't load the
        // model now either
        if SpeechMemory.closedWhileListening() { return }
        if FileManager.default.fileExists(atPath: loadingMark.path) {
            markLoading(false)
            SpeechMemory.closedLastTime = true
            return
        }
        guard !SpeechMemory.smallPhone else { return }
        guard let url = preferredFolder else { return }
        warm(url)
    }

    /// Loads the model in the background; the editor pill shows what is happening.
    @MainActor
    static func warm(_ url: URL) {
        let st = SpeechStatus.shared
        guard !st.warming, SpeechModels.shared.isReady(.parakeet) else { return }
        let key = "warmed.parakeet"
        st.begin(first: !UserDefaults.standard.bool(forKey: key), model: "parakeet")
        markLoading(true)
        let bg = UIApplication.shared.beginBackgroundTask(withName: "voice-model")
        Task.detached(priority: .userInitiated) {
            var failed: String?
            do {
                _ = try await SpeechEngine.shared.manager(url) { p in
                    Task { @MainActor in st.progress(p) }
                }
            } catch { failed = error.localizedDescription }
            let result = failed
            await MainActor.run {
                markLoading(false)
                if result == nil { UserDefaults.standard.set(true, forKey: key) }
                st.end(error: result)
                UIApplication.shared.endBackgroundTask(bg)
            }
        }
    }

    /// The user tapped "retry" on a load that looks stuck.
    @MainActor
    static func retry(_ url: URL) {
        SpeechStatus.shared.end(error: nil)
        Task {
            await SpeechEngine.shared.reset()
            await MainActor.run { warm(url) }
        }
    }

    @MainActor
    static var preferredFolder: URL? {
        SpeechModels.shared.isReady(.parakeet) ? SpeechModel.parakeet.folder : nil
    }
}

/// Captions and the phone's memory. The speech model needs a lot of it, and when an app runs out iOS closes it
/// without a word (iPhone XS, 4 GB, a big project: captions closed the app on every try). Here: room is made
/// before the model loads, captions stop with a message when memory runs low while they are made, and if the app
/// was closed anyway the captions panel says so the next time.
enum SpeechMemory {
    nonisolated static let smallLimit: UInt64 = 6_979_321_856

    /// 4 to 6 GB of memory (iPhone XS to 15): the model only stays loaded while captions are made.
    nonisolated static func isSmall(_ memory: UInt64) -> Bool { memory < smallLimit }
    nonisolated static var smallPhone: Bool { isSmall(ProcessInfo.processInfo.physicalMemory) }

    /// Free memory the model needs before it loads (it reads in about 600 MB), and before it listens once loaded.
    nonisolated static let needToLoad = 520 * 1024 * 1024
    nonisolated static let needToListen = 200 * 1024 * 1024
    /// Below this while listening, captions stop themselves (iOS would close the app soon after).
    nonisolated static let floor = 120 * 1024 * 1024

    /// Enough free memory to go on. 0 means iOS didn't say (Simulator, Mac): go on.
    nonisolated static func enough(free: Int, loaded: Bool) -> Bool {
        free <= 0 || free >= (loaded ? needToListen : needToLoad)
    }

    nonisolated static func tooLow(free: Int) -> Bool { free > 0 && free < floor }

    nonisolated static var freeNow: Int { Int(os_proc_available_memory()) }

    struct LowMemory: LocalizedError {
        var errorDescription: String? {
            loc("Your iPhone ran short of memory for captions, so they stopped before the app could crash. Restart the iPhone and try again, or caption a few clips at a time (Listen to: Selected clips).")
        }
    }

    /// Frees what the app can let go of, then checks there is room for the model.
    @MainActor
    static func makeRoom(loaded: Bool) async throws {
        if enough(free: freeNow, loaded: loaded) { return }
        ThumbnailCache.shared.trim()
        URLCache.shared.removeAllCachedResponses()
        // a moment for the freed memory to count
        try await Task.sleep(for: .milliseconds(300))
        guard enough(free: freeNow, loaded: loaded) else { throw LowMemory() }
    }

    /// Runs the listening and stops it (with LowMemory) if free memory runs out meanwhile.
    static func guarded<T: Sendable>(_ work: @escaping @Sendable () async throws -> T) async throws -> T {
        let low = Flag()
        let job = Task { try await work() }
        let watch = Task.detached {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                if tooLow(free: freeNow) {
                    low.set()
                    job.cancel()
                    return
                }
            }
        }
        defer { watch.cancel() }
        do {
            let v = try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
            return v
        } catch {
            if low.isSet {
                await SpeechEngine.shared.unload()
                throw LowMemory()
            }
            throw error
        }
    }

    private final class Flag: @unchecked Sendable {
        private let lock = OSAllocatedUnfairLock(initialState: false)
        func set() { lock.withLock { $0 = true } }
        var isSet: Bool { lock.withLock { $0 } }
    }

    // MARK: Closed by iOS anyway

    /// A file, not a setting: settings reach the disk a little later, and the app being closed would lose it.
    private static let listeningMark = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("captions-listening")

    static func listening(_ on: Bool) {
        if on {
            try? FileManager.default.createDirectory(at: listeningMark.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: listeningMark.path, contents: Data())
        } else {
            try? FileManager.default.removeItem(at: listeningMark)
        }
    }

    /// At launch: the mark is still there, so the app was closed while captions were made.
    static func closedWhileListening() -> Bool {
        guard FileManager.default.fileExists(atPath: listeningMark.path) else { return false }
        listening(false)
        closedLastTime = true
        return true
    }

    /// The app was closed while captions were made (or the model loaded): the captions panel says what to try.
    /// Cleared by the next captions that work.
    nonisolated static var closedLastTime: Bool {
        get { UserDefaults.standard.bool(forKey: "captionsClosedApp") }
        set { UserDefaults.standard.set(newValue, forKey: "captionsClosedApp") }
    }
}

/// What the voice model is doing right now, for the status pill.
@MainActor
final class SpeechStatus: ObservableObject {
    static let shared = SpeechStatus()
    @Published private(set) var warming = false
    @Published private(set) var stepIndex = 0
    @Published private(set) var stepCount = 1
    @Published private(set) var stepName = ""
    @Published private(set) var started = Date()
    @Published private(set) var stepStarted = Date()
    @Published private(set) var firstTime = false
    @Published private(set) var error: String?
    @Published private(set) var reported: Double = 0

    func begin(first: Bool, model: String) {
        warming = true
        firstTime = first
        error = nil
        started = Date()
        stepStarted = Date()
        stepIndex = 0
        stepCount = 1
        reported = 0
    }

    /// Progress from the model loader (compiling each part for this iPhone's chip).
    func progress(_ p: DownloadProgress) {
        reported = max(reported, p.fractionCompleted)
        if case .compiling(let name) = p.phase, name != stepName {
            stepName = name
            stepIndex += 1
            stepCount = max(stepCount, stepIndex)
            stepStarted = Date()
        }
    }

    func end(error: String?) {
        warming = false
        self.error = error
    }

    func fraction(now: Date) -> Double {
        let byTime = min(now.timeIntervalSince(started) / (firstTime ? 40 : 6), 0.9)
        return min(0.98, max(reported, byTime))
    }

    func looksStuck(now: Date) -> Bool {
        now.timeIntervalSince(stepStarted) > (firstTime ? 180 : 60)
    }
}

/// Second look at uncertain words: when the model wrote something that is not a word in the chosen language,
/// swap in the closest real word from the iPhone's own dictionary (names you typed are left alone).
@MainActor
enum SpellCheck {
    static func fix(_ words: [CaptionWord], language: String, keep: Set<String>) -> [CaptionWord] {
        guard let lang = UITextChecker.availableLanguages.first(where: { $0.hasPrefix(language) }) else { return words }
        let checker = UITextChecker()
        return words.map { w in
            guard (w.confidence ?? 0.5) < 0.72 else { return w }
            let core = w.text.trimmingCharacters(in: .punctuationCharacters.union(.symbols))
            guard core.count >= 4, core.allSatisfy({ $0.isLetter }), !keep.contains(core.lowercased()) else { return w }
            let range = NSRange(location: 0, length: (core as NSString).length)
            let bad = checker.rangeOfMisspelledWord(in: core, range: range, startingAt: 0, wrap: false, language: lang)
            guard bad.location != NSNotFound,
                  let guesses = checker.guesses(forWordRange: range, in: core, language: lang), !guesses.isEmpty else { return w }
            let limit = core.count >= 7 ? 3 : 2
            let f = fold(core)
            var best: (String, Int)?
            for g in guesses where !g.contains(" ") && !g.contains("-") {
                let d = distance(f, fold(g))
                if d <= limit, d < (best?.1 ?? Int.max) { best = (g, d) }
            }
            guard let g = best?.0 else { return w }
            var out = w
            out.text = w.text.replacingOccurrences(of: core, with: sameCase(g, as: core))
            return out
        }
    }

    /// Czech picked, but the model (it has no "only this language" switch) now and then writes a word the Polish
    /// or Slovak way ("najdesz", "môžeš"). A word the Czech dictionary doesn't know is spelled again the Czech way
    /// (sz -> š, cz -> č, rz -> ř, ł -> l, ô -> ů, ...) and swapped only when that gives a real Czech word.
    static func czech(_ words: [CaptionWord], keep: Set<String>) -> [CaptionWord] {
        guard let lang = UITextChecker.availableLanguages.first(where: { $0.hasPrefix("cs") }) else { return words }
        let checker = UITextChecker()
        func known(_ w: String) -> Bool {
            let r = NSRange(location: 0, length: (w as NSString).length)
            return checker.rangeOfMisspelledWord(in: w, range: r, startingAt: 0, wrap: false, language: lang).location == NSNotFound
        }
        return words.map { w in
            let core = w.text.trimmingCharacters(in: .punctuationCharacters.union(.symbols))
            guard core.count >= 2, core.allSatisfy({ $0.isLetter }), !keep.contains(core.lowercased()),
                  !known(core) else { return w }
            for c in czechSpellings(core.lowercased()) where c != core.lowercased() && known(c) {
                var out = w
                out.text = w.text.replacingOccurrences(of: core, with: sameCase(c, as: core))
                return out
            }
            return w
        }
    }

    /// Polish and Slovak spellings of a sound, written the Czech way.
    static let czechRules: [(String, String)] = [
        ("sz", "š"), ("cz", "č"), ("rz", "ř"), ("ł", "l"), ("ś", "š"), ("ć", "č"), ("ź", "ž"), ("ż", "ž"),
        ("ń", "ň"), ("ó", "ů"), ("ę", "e"), ("ą", "a"), ("w", "v"),
        ("ä", "e"), ("ô", "ů"), ("ľ", "l"), ("ĺ", "l"), ("ŕ", "r"), ("ia", "ie"),
    ]

    /// Every rule at once first, then each one on its own (a word can need just one of them).
    static func czechSpellings(_ w: String) -> [String] {
        let rules = czechRules.filter { w.contains($0.0) && $0.0 != $0.1 }
        guard !rules.isEmpty else { return [] }
        var all = w
        for (a, b) in rules { all = all.replacingOccurrences(of: a, with: b) }
        var out = [all]
        for (a, b) in rules where rules.count > 1 { out.append(w.replacingOccurrences(of: a, with: b)) }
        return out
    }

    /// Names and slang you typed win over what Whisper heard when they sound alike ("Krištof" -> "Kryštof").
    static func applyNames(_ words: [CaptionWord], _ names: [String]) -> [CaptionWord] {
        let list = names.filter { $0.count >= 3 }.map { ($0, fold($0)) }
        guard !list.isEmpty else { return words }
        return words.map { w in
            let core = w.text.trimmingCharacters(in: .punctuationCharacters.union(.symbols))
            guard core.count >= 3 else { return w }
            let f = fold(core)
            var best: (String, Int)?
            for (name, nf) in list {
                let d = distance(f, nf)
                if d <= max(1, nf.count / 4), d < (best?.1 ?? Int.max) { best = (name, d) }
            }
            guard let name = best?.0, name != core else { return w }
            var out = w
            out.text = w.text.replacingOccurrences(of: core, with: name)
            return out
        }
    }

    private static func fold(_ s: String) -> [Character] {
        Array(s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil))
    }

    private static func sameCase(_ g: String, as w: String) -> String {
        guard let f = w.first, f.isUppercase else { return g }
        if w.count > 1 && w.allSatisfy({ !$0.isLetter || $0.isUppercase }) { return g.uppercased() }
        return g.prefix(1).uppercased() + g.dropFirst()
    }

    /// Edit distance (insert, delete, substitute).
    private static func distance(_ a: [Character], _ b: [Character]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var prev = Array(0...b.count)
        var cur = prev
        for i in 1...a.count {
            cur[0] = i
            for j in 1...b.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            prev = cur
        }
        return prev[b.count]
    }
}
